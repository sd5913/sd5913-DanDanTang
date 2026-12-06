extends RefCounted

const OfficeText := preload("res://scripts/ui/office_text.gd")

const MODULES_PER_GROUP := 4

const Rules := preload("res://scripts/combat/combat_rules.gd")
const OfficeDevices := preload("res://scripts/combat/office_device_rules.gd")
const OfficeSkin := preload("res://scripts/combat/office_structure_skin.gd")
const Content := preload("res://scripts/progression/progression_content.gd")
const OFFICE_WALL_RAY_HEIGHT := 0.816
const DOOR_SWING_TICKS := 18
const DOOR_OCCUPIED_TEXT := "门口仍有单位，等待清空"
const BASE_PRODUCTION_RATES := [1, 2, 4, 6]
const PRODUCTION_UNITS_PER_FUND := 100
const LEGACY_BASE_PRODUCTION_TICKS := 300
const DOOR_SPANS: Array[Vector2i] = [Vector2i.RIGHT, Vector2i.DOWN, Vector2i.LEFT, Vector2i.UP]
const DAMAGE_ALERTS := {"wall": ["wall_under_attack", "围墙受击", "wall_breached", "围墙突破"],
	"base": ["base_under_attack", "基地受击", "base_lost", "基地停产"],
	"tower": ["tower_under_attack", "防御塔受击", "tower_lost", "防御塔损毁"]}

const FieldWorld = preload("res://scripts/world/world.gd")
const FieldForces = preload("res://scripts/actors/forces.gd")
const FieldStrategy := preload("res://scripts/actors/expedition_strategy.gd")
var world: FieldWorld
var forces: FieldForces
var game
var by_cell: Dictionary = {}
var by_id: Dictionary = {}
var modules: Dictionary = {}
var dormant_modules: Array[Dictionary] = []
var retired_cells: Dictionary = {}
var excavated_value: Dictionary = {}
var lookout_fields: Array = []
var last_revision: int = -1


func setup(owner) -> void:
	game = owner
	world = owner.world
	forces = owner.forces


func command(action: String, cell: Vector2i, run: Dictionary, extension: Vector2i = Vector2i.RIGHT) -> Dictionary:
	match action:
		"build_tower", "tower": return purchase("tower", cell, run)
		"build_wall", "wall": return purchase("wall", cell, run, extension)
		"build_base", "base": return purchase("base", cell, run)
		"toggle_door", "door": return toggle_door(cell, run)
		"recover", "salvage":
			if modules.has(cell):
				return detach_module(cell, run)
			return recover(cell, run)
		"lookout", "flare_tower": return illuminate(cell, game.aim_point(run), run)
		"interact":
			var structure: Dictionary = by_cell.get(cell, {})
			if structure.get("kind") == "wall":
				return toggle_door(cell, run)
			if structure.get("kind") == "base" and service_available(cell, run):
				return {"ok": true, "kind": "base", "id": structure["id"]}
			if structure.get("form") == "form.lookout":
				return illuminate(cell, game.aim_point(run), run)
	return Rules.result(false, OfficeText.line("这里没有可使用的建筑"))


func purchase(kind: String, cell: Vector2i, run: Dictionary, extension: Vector2i = Vector2i.RIGHT) -> Dictionary:
	var definition: Dictionary = Rules.BUILDINGS[kind]
	var validation := check_site(kind, cell, run, false, extension)
	if not validation["ok"]:
		return validation
	if float(run.get("gold", 0.0)) < int(definition["cost"]):
		return Rules.result(false, OfficeText.line("金币不足，需要 %s 金") % definition["cost"])
	var id: String = game.next_id("building")
	var structure := create_building(kind, cell, id, id, {}, run, validation["extent"], validation.get("door_axis", -1))
	game.spend(run, int(definition["cost"]), "building", "build." + kind)
	if kind in ["base", "tower"]:
		forces.report_paid_region(cell)
	return {"ok": true, "id": id, "kind": kind, "structure": structure}


func check_site(kind: String, cell: Vector2i, run: Dictionary, preview: bool = false,
		extension: Vector2i = Vector2i.RIGHT, form: String = "form.basic") -> Dictionary:
	var extent := Vector2i.ZERO
	if kind == "wall" and world.recipe_version() >= FieldWorld.Layout.OFFICE_RECIPE_VERSION:
		if extension not in Rules.DIRECTIONS:
			return Rules.result(false, OfficeText.line("此处暂无法布置"))
		if world.recipe_version() >= FieldWorld.Layout.OFFICE_SINGLE_DESK_RECIPE_VERSION:
			var door_axis := DOOR_SPANS.find(extension)
			var validation := check_footprint(kind, cell, run, preview, extent, form)
			if not validation["ok"]:
				return validation
			if not can_place_door_edge(cell, door_axis):
				return Rules.result(false, OfficeText.line("门边需要可见且未被占用"))
			validation["door_axis"] = door_axis
			return validation
		extent = extension
	return check_footprint(kind, cell, run, preview, extent, form)


func can_place_door_edge(cell: Vector2i, door_axis: int) -> bool:
	return world.door_edge_available(cell, door_axis) and world.is_cell_visible(cell + FieldWorld.DOOR_EDGE_NORMALS[door_axis])


func check_footprint(kind: String, cell: Vector2i, run: Dictionary, preview: bool, extent: Vector2i,
		form: String) -> Dictionary:
	var site := check_cell(kind, cell, run, preview)
	if not site["ok"]:
		return site
	if kind == "tower" and not OfficeDevices.allows(world, cell, form):
		return Rules.result(false, OfficeText.line("此处暂无法布置"))
	if extent != Vector2i.ZERO:
		var second := cell + extent
		if not world.is_cell_visible(second):
			return Rules.result(false, OfficeText.line("格子必须在当前视野内"))
		site = check_cell(kind, second, run, preview)
		if not site["ok"]:
			return site
		if not world.same_platform(cell, second):
			return Rules.result(false, OfficeText.line("这里需要可行走的空地"))
	site["extent"] = extent
	return site


func check_cell(kind: String, cell: Vector2i, run: Dictionary, preview: bool) -> Dictionary:
	if by_cell.has(cell) or modules.has(cell) or forces.campaign_cell(cell):
		return Rules.result(false, OfficeText.line("格子已被占用"))
	var placement := placement_check(cell, kind)
	if not placement["ok"]:
		return placement
	if kind == "wall" and not world.can_reach_near(game.player_point(run), cell):
		return Rules.result(false, OfficeText.line("围墙必须建在可接近的八邻格"))
	if int(retired_cells.get(cell, 0)) > game.tick:
		return Rules.result(false, OfficeText.line("该格仍在清理" if preview else "该格仍在清理，稍后重试"))
	if game.bodies_in_cell(cell, run, preview):
		var body_known: bool = preview or game.bodies_in_cell(cell, run, true)
		return Rules.result(false, OfficeText.line("格子里有单位") if body_known else OfficeText.line("此处暂无法布置"))
	return Rules.result(true)


func placement_check(cell: Vector2i, kind: String) -> Dictionary:
	match String(world.placement_reason(cell, kind)):
		"outside", "not_visible": return Rules.result(false, OfficeText.line("格子必须在当前视野内"))
		"reserved": return Rules.result(false, OfficeText.line("这里是任务区域，需要留出空地"))
		"occupied": return Rules.result(false, OfficeText.line("格子已被占用"))
		"terrain", "needs_ground": return Rules.result(false, OfficeText.line("需要可承载的空地或土台") if kind in ["tower", "module"] else OfficeText.line("这里需要可行走的空地"))
	return Rules.result(true)


func deploy_card(cell: Vector2i, card: Dictionary, run: Dictionary, extension := Vector2i.ZERO) -> Dictionary:
	var site := deployment_site(cell, card, run, false, extension)
	if not site["ok"]:
		return site
	var kind: String = site["kind"]
	var id: String = site["id"]
	create_building(kind, cell, id, String(card.get("source_id", id)), card.get("state", {}), run, site["extent"], site.get("door_axis", -1))
	if kind == "base" and _recovered_paid_hq(card):
		var region := str(FieldStrategy.region_at(cell))
		if not forces.strategy.signals.has(region):
			forces.report_paid_region(cell)
	return {"ok": true, "id": id, "kind": kind}


func _recovered_paid_hq(card: Dictionary) -> bool:
	var id: String = card.id
	var state: Dictionary = card.get("state", {})
	if card.get("source_id") != id or not state.has("produce_in") or not state.has("expedition_id"):
		return false
	# Purchase gives the physical structure the same ID and source. Recovery
	# preserves that ID and its production state in the card.
	var purchase := id.rsplit(".building.", true, 1)
	if purchase.size() != 2 or not purchase[1].is_valid_int():
		return false
	var origin_map := purchase[0].rsplit("/", true, 1)
	return origin_map.size() == 2 and origin_map[0].begins_with("expedition.") and origin_map[1].is_valid_int()


func deployment_site(cell: Vector2i, card: Dictionary, run: Dictionary, preview: bool = false,
		extension := Vector2i.ZERO) -> Dictionary:
	var kind: String = String(card.get("kind", ""))
	var id: String = String(card.get("id", ""))
	if not Rules.BUILDINGS.has(kind) or id.is_empty() or by_id.has(id):
		return Rules.result(false, OfficeText.line("这张建筑卡无法部署"))
	var state: Dictionary = card.get("state", {})
	var form := String(state.get("form", "form.basic"))
	if kind == "tower" and not meets_requirements(form, run):
		return Rules.result(false, OfficeText.line("当前远征的塔型研究等级不足"))
	if kind == "wall" and extension != Vector2i.ZERO:
		var adjusted := check_site(kind, cell, run, preview, extension)
		if adjusted.ok:
			adjusted.merge({"id": id, "kind": kind, "cell": cell, "form": form})
		return adjusted
	var extent := Vector2i.ZERO
	if state.has("extent"):
		var saved: Variant = state["extent"]
		if kind != "wall" or world.recipe_version() < FieldWorld.Layout.OFFICE_RECIPE_VERSION \
				or not saved is Array or saved.size() != 2 or saved[0] not in [-1, 0, 1] or saved[1] not in [-1, 0, 1]:
			return Rules.result(false, OfficeText.line("这张建筑卡无法部署"))
		extent = Rules.read_cell(saved)
		if extent not in Rules.DIRECTIONS:
			return Rules.result(false, OfficeText.line("这张建筑卡无法部署"))
	var validation := check_footprint(kind, cell, run, preview, extent, form)
	if not validation["ok"]:
		return validation
	var door_axis := -1
	if state.has("door_axis"):
		var saved_axis: Variant = state["door_axis"]
		if kind != "wall" or extent != Vector2i.ZERO or world.recipe_version() < FieldWorld.Layout.OFFICE_SINGLE_DESK_RECIPE_VERSION \
				or saved_axis not in [0, 1, 2, 3] or not can_place_door_edge(cell, int(saved_axis)):
			return Rules.result(false, OfficeText.line("这张建筑卡无法部署"))
		door_axis = int(saved_axis)
	return {"ok": true, "id": id, "kind": kind, "cell": cell, "form": form, "extent": extent, "door_axis": door_axis}


func create_building(kind: String, cell: Vector2i, id: String, source: String, state: Dictionary, run: Dictionary,
		extent: Vector2i = Vector2i.ZERO, door_axis: int = -1) -> Dictionary:
	var wall_base_hp := float(Rules.BUILDINGS.wall.hp)
	if kind == "wall" and not state.is_empty():
		wall_base_hp = float(state.get("wall_base_hp", Rules.LEGACY_WALL_HP))
	var max_hp := wall_health(wall_base_hp, run) if kind == "wall" else float(Rules.BUILDINGS[kind].hp)
	var high_max := max_hp * Rules.HIGHLAND_MULTIPLIER
	var old_hp := float(state.get("max_hp", max_hp))
	var old_high := float(state.get("high_max", high_max))
	var structure := {
		"id": id, "source_id": source, "kind": kind, "cell": cell, "form": String(state.get("form", "form.basic")),
		"hp": clampf(max_hp * float(state.get("hp", old_hp)) / maxf(0.01, old_hp), 0.001, max_hp), "max_hp": max_hp,
		"high_hp": clampf(high_max * float(state.get("high_hp", old_high)) / maxf(0.01, old_high), 0.0, high_max), "high_max": high_max,
		"highland": world.is_highland(cell), "support": world.floor_support(cell),
		"door": String(state.get("door", "closed")), "close_at": game.tick + int(state.get("close_in", 0)),
		"ready_at": game.tick + int(state.get("ready_in", 0)), "produce_at": game.tick + int(state.get("produce_in", LEGACY_BASE_PRODUCTION_TICKS)),
		"lookout_at": game.tick + int(state.get("lookout_in", 0)), "aura_at": game.tick + int(state.get("aura_in", 0)),
		"recover_at": -1, "reason": "", "groups": {}, "group_errors": {}, "muzzles": PackedVector3Array(),
		"expedition_id": String(run.get("expedition_id", "")),
	}
	if kind == "wall":
		structure["wall_base_hp"] = wall_base_hp
		if old_hp != max_hp and not state.is_empty() and state.get("expedition_id", "") == structure["expedition_id"]:
			structure["hp"] = clampf(max_hp - (old_hp - float(state.get("hp", old_hp))), 0.001, max_hp)
	if kind == "wall" and extent in Rules.DIRECTIONS:
		structure["extent"] = extent
	if kind == "wall" and door_axis >= 0 and door_axis < DOOR_SPANS.size():
		structure["door_axis"] = door_axis
	if kind == "tower":
		refresh_device(structure)
	by_id[id] = structure
	register(structure)
	invalidate_terrain()
	return structure


func cells_for(structure: Dictionary) -> Array[Vector2i]:
	var anchor: Vector2i = structure["cell"]
	var extent := Rules.read_cell(structure.get("extent", Vector2i.ZERO))
	var cells: Array[Vector2i] = [anchor]
	if extent != Vector2i.ZERO:
		cells.append(anchor + extent)
	return cells


func wall_cell_for_position(structure: Dictionary, point: Vector3) -> Vector2i:
	var anchor: Vector2i = structure["cell"]
	if not structure.has("extent"):
		return anchor
	var second := anchor + Rules.read_cell(structure["extent"])
	if Rules.planar_distance_squared(point, world.center(second)) < Rules.planar_distance_squared(point, world.center(anchor)):
		return second
	return anchor


func register(structure: Dictionary) -> void:
	var kind: String = structure["kind"]
	var closed_wall: bool = kind == "wall" and structure["door"] == "closed"
	for cell: Vector2i in cells_for(structure):
		by_cell[cell] = structure
		if structure.has("door_axis"):
			world.set_directional_door(cell, structure["id"], structure["door_axis"], closed_wall or structure["door"] == "opening")
		elif structure.has("extent"):
			world.set_building(cell, structure["id"], closed_wall, false, false, closed_wall, OFFICE_WALL_RAY_HEIGHT)
		else:
			world.set_building(cell, structure["id"], closed_wall, kind == "base", kind == "tower", closed_wall)


func service_available(cell: Vector2i, run: Dictionary) -> bool:
	var structure: Dictionary = by_cell.get(cell, {})
	return structure.get("kind") == "base" and int(structure.get("recover_at", -1)) < 0 and world.is_cell_visible(cell) and world.can_reach_near(game.player_point(run), cell)


func nearest_base(position: Vector3) -> Vector2i:
	var closest: Vector2i = Rules.NO_CELL
	var distance := INF
	for structure: Dictionary in by_id.values():
		if structure["kind"] != "base" or int(structure["recover_at"]) >= 0:
			continue
		var point: Vector3 = world.center(structure["cell"])
		var length: float = position.distance_squared_to(point)
		if length < distance:
			closest = structure["cell"]
			distance = length
	return closest


func pick_directional_door(ray_origin: Vector3, ray_direction: Vector3, occluding_surface: Vector3, run: Dictionary) -> Vector2i:
	var direction := ray_direction.normalized()
	var player_cell := world.cell_at(game.player_point(run))
	var nearest := Rules.NO_CELL
	var depth := clampf((occluding_surface - ray_origin).dot(direction), 0.0, 256.0) if occluding_surface.is_finite() else 256.0
	var ray_end := ray_origin + direction * depth
	for z in range(-1, 2):
		for x in range(-1, 2):
			var cell := player_cell + Vector2i(x, z)
			var door: Dictionary = by_cell.get(cell, {})
			if not door.has("door_axis") or not near(cell, run):
				continue
			var view: Dictionary = game.visuals.nodes.get(door.id, {})
			var node := view.get("node") as Node3D
			if not is_instance_valid(node) or not node.visible:
				continue
			var contact := OfficeSkin.directional_door_pointer_contact(node, ray_origin, ray_end)
			if contact.is_finite() and world.is_cell_visible(world.cell_at(contact)):
				nearest = cell
				ray_end = contact
	return nearest


func toggle_door(cell: Vector2i, run: Dictionary) -> Dictionary:
	var structure: Dictionary = by_cell.get(cell, {})
	if structure.get("kind") != "wall" or not near(cell, run):
		return Rules.result(false, OfficeText.line("靠近可见围墙才能开关门"))
	if int(structure["recover_at"]) >= 0:
		return Rules.result(false, OfficeText.line("围墙正在回收"))
	var closing: bool = structure["door"] == "open"
	if structure.has("door_axis"):
		if structure["door"] == "opening":
			return Rules.result(false, OfficeText.line("门正在打开"))
		if closing and game.bodies_over_door_edge(structure["cell"], structure["door_axis"], run):
			return Rules.result(false, OfficeText.line(DOOR_OCCUPIED_TEXT))
	structure["door"] = "closing" if closing else "open"
	var close_delay := DOOR_SWING_TICKS if structure.has("door_axis") else Rules.DOOR_TICKS
	structure["close_at"] = game.tick + close_delay if closing else 0
	structure["reason"] = ""
	if not closing and structure.has("door_axis") and world.directional_door_cell(cell, cell + FieldWorld.DOOR_EDGE_NORMALS[structure["door_axis"]]) == cell:
		structure["door"] = "opening"
		structure["close_at"] = game.tick + DOOR_SWING_TICKS
	register(structure)
	return {"ok": true, "door": structure["door"], "id": structure["id"]}


func recover(cell: Vector2i, run: Dictionary) -> Dictionary:
	var validation := recovery_check(cell, run)
	if not validation.ok:
		return validation
	var structure: Dictionary = by_cell.get(cell, {})
	structure["recover_at"] = game.tick + Rules.SALVAGE_TICKS
	return {"ok": true, "pending": true, "id": structure["id"]}


func recovery_check(cell: Vector2i, run: Dictionary, preview := false) -> Dictionary:
	var structure: Dictionary = by_cell.get(cell, {})
	if structure.is_empty() or not near(cell, run):
		return Rules.result(false, OfficeText.line("回收目标必须在可接近的可见八邻格"))
	if int(structure["recover_at"]) >= 0:
		return Rules.result(false, OfficeText.line("已经在回收"))
	if not attached_cells(String(structure["id"])).is_empty():
		return Rules.result(false, OfficeText.line("仍连接元素模块" if preview else "先拆下元素模块"))
	return Rules.result(true)


func near(cell: Vector2i, run: Dictionary) -> bool:
	return world.is_cell_visible(cell) and world.can_reach_near(game.player_point(run), cell)


func meets_requirements(form: String, run: Dictionary) -> bool:
	if not Rules.FORM_RESEARCH.has(form):
		return false
	var requirements: Dictionary = Rules.FORM_RESEARCH[form]
	for id: String in requirements:
		if game.level(run, id) < int(requirements[id]):
			return false
	return true


func apply_card(cell: Vector2i, card: Dictionary, run: Dictionary) -> Dictionary:
	var target := card_effect_site(cell, card, run)
	if not target["ok"]:
		return target
	var structure: Dictionary = target["host"]
	match String(card["kind"]):
		"repair":
			var repaired: float = target["repair_amount"]
			structure["hp"] = float(structure["hp"]) + repaired
			return {"ok": true, "repaired": repaired}
		"form":
			structure["form"] = target["form"]
			if world.recipe_version() >= FieldWorld.Layout.OFFICE_RECIPE_VERSION:
				refresh_device(structure)
				invalidate_terrain()
			return {"ok": true, "form": target["form"], "id": structure["id"]}
	return register_module(cell, card, target)


func card_target_preview(cell: Vector2i, card: Dictionary, run: Dictionary) -> Dictionary:
	var kind := String(card.get("kind", ""))
	if Rules.BUILDINGS.has(kind):
		return deployment_site(cell, card, run, true)
	var target := card_effect_site(cell, card, run)
	if target["ok"] and kind == "module":
		target.merge(module_preview(cell, target))
	return target


func card_effect_site(cell: Vector2i, card: Dictionary, run: Dictionary) -> Dictionary:
	if not world.inside(cell) or not world.is_cell_visible(cell):
		return Rules.result(false, OfficeText.line("目标必须在当前视野内"))
	var structure: Dictionary = by_cell.get(cell, {})
	match String(card.get("kind", "")):
		"repair":
			if structure.get("kind") != "wall" or int(structure.get("recover_at", -1)) >= 0:
				return Rules.result(false, OfficeText.line("修理卡只用于可见的受损墙"))
			var missing := float(structure["max_hp"]) - float(structure["hp"])
			if missing < 0.001:
				return Rules.result(false, OfficeText.line("围墙真实生命已满"))
			var repaired := minf(float(structure["max_hp"]) * Rules.WALL_REPAIR_FRACTION, missing)
			return {"ok": true, "kind": "repair", "cell": cell, "host": structure, "repair_amount": repaired}
		"form":
			var form: String = String(card.get("content_id", ""))
			if structure.get("kind") != "tower" or int(structure.get("recover_at", -1)) >= 0:
				return Rules.result(false, OfficeText.line("改造卡需要一座可用的塔"))
			if structure.get("form") == form or form == "form.basic" or not meets_requirements(form, run):
				return Rules.result(false, OfficeText.line("形态相同或当前研究未达门槛"))
			if not OfficeDevices.allows(world, cell, form):
				return Rules.result(false, OfficeText.line("此处暂无法布置"))
			if not Rules.FORMS[form]["modules"] and not attached_cells(String(structure["id"])).is_empty():
				return Rules.result(false, OfficeText.line("该塔型无法保留模块，请先拆下它们"))
			return {"ok": true, "kind": "form", "cell": cell, "host": structure, "form": form}
		"module": return module_site(cell, card)
	return Rules.result(false, OfficeText.line("这张卡无法使用在这里"))


func install_module(cell: Vector2i, card: Dictionary) -> Dictionary:
	var site := module_site(cell, card)
	if not site["ok"]:
		return site
	return register_module(cell, card, site)


func register_module(cell: Vector2i, card: Dictionary, site: Dictionary) -> Dictionary:
	if not Content.ELEMENTS_ENABLED:
		return Rules.result(false, OfficeText.line("不可用的操作。"))
	var host: Dictionary = site["host"]
	var id := String(card.get("id", ""))
	modules[cell] = {"id": id, "source_id": String(card.get("source_id", id)), "element": site["element"], "host": host["id"], "cell": cell}
	world.set_building(cell, id)
	refresh_groups(host)
	return {"ok": true, "host": host["id"], "groups": host["groups"].duplicate(), "inactive": host["group_errors"].duplicate()}


func module_placement_preview(cell: Vector2i, card: Dictionary) -> Dictionary:
	var site := module_site(cell, card)
	if not site["ok"]:
		return site
	return module_preview(cell, site)


func module_preview(cell: Vector2i, site: Dictionary) -> Dictionary:
	var host: Dictionary = site["host"]
	var element: String = site["element"]
	var cells: Array[Vector2i] = []
	for installed: Vector2i in attached_cells(String(host["id"])):
		if modules[installed]["element"] == element:
			cells.append(installed)
	cells.append(cell)
	return {"ok": true, "kind": "module", "cell": cell, "host_cell": host["cell"], "element": element,
		"cells": cells, "shape": group_shape(host["cell"], cells, element)}


func module_site(cell: Vector2i, card: Dictionary) -> Dictionary:
	if not Content.ELEMENTS_ENABLED:
		return Rules.result(false, OfficeText.line("不可用的操作。"))
	var id := String(card.get("id", ""))
	var label := String(card.get("content_id", "")).trim_prefix("module.").trim_prefix("element.")
	if id.is_empty() or label not in Rules.ELEMENTS or by_cell.has(cell) or modules.has(cell) or forces.campaign_cell(cell):
		return Rules.result(false, OfficeText.line("模块需要未占用的位置"))
	var placement := placement_check(cell, "module")
	if not placement["ok"]:
		return placement
	var forced_host := String(card.get("tower_id", ""))
	var specified_cell := Rules.read_cell(card.get("host", Rules.NO_CELL))
	if by_cell.has(specified_cell):
		forced_host = String(by_cell[specified_cell]["id"])
	var host: Dictionary = {}
	var nearest := 5
	for tower: Dictionary in by_id.values():
		if tower["kind"] != "tower" or int(tower["recover_at"]) >= 0 or not Rules.FORMS[tower["form"]]["modules"]:
			continue
		if not forced_host.is_empty() and tower["id"] != forced_host:
			continue
		var origin: Vector2i = tower["cell"]
		var distance := absi(cell.x - origin.x) + absi(cell.y - origin.y)
		if distance >= nearest or not shares_module_platform(origin, cell):
			continue
		var groups := groups_for(String(tower["id"]))
		if groups.has(label) and groups[label].size() >= MODULES_PER_GROUP:
			continue
		if not groups.has(label) and groups.size() >= 2:
			continue
		host = tower
		nearest = distance
	if host.is_empty():
		return Rules.result(false, OfficeText.line("同一平台附近没有可连接的塔或模块组已满"))
	return {"ok": true, "host": host, "element": label}


func shares_module_platform(origin: Vector2i, target: Vector2i) -> bool:
	var frontier: Array[Vector2i] = [origin]
	var distances := {origin: 0}
	var index := 0
	while index < frontier.size():
		var cell := frontier[index]
		index += 1
		if int(distances[cell]) == 4:
			continue
		for direction: Vector2i in Rules.DIRECTIONS:
			var next := cell + direction
			if distances.has(next) or not world.same_platform(cell, next):
				continue
			if next == target:
				return true
			distances[next] = int(distances[cell]) + 1
			frontier.append(next)
	return false


func detach_module(cell: Vector2i, run: Dictionary) -> Dictionary:
	if not Content.ELEMENTS_ENABLED:
		return Rules.result(false, OfficeText.line("不可用的操作。"))
	if not modules.has(cell) or not near(cell, run):
		return Rules.result(false, OfficeText.line("靠近可见模块才能拆下"))
	var module: Dictionary = modules[cell]
	world.clear_building(cell, module["id"])
	modules.erase(cell)
	var host: Dictionary = by_id.get(module["host"], {})
	if not host.is_empty():
		refresh_groups(host)
	var card := module_card(module, game.player_point(run))
	game.drop_card(run, card)
	return {"ok": true, "card": card, "queued_drop": true}


func module_card(module: Dictionary, preferred: Vector3 = Rules.DEFAULT_POSE) -> Dictionary:
	return {"id": module["id"], "source_id": module["source_id"], "kind": "module", "content_id": "module." + String(module["element"]),
		"position": Rules.write_position(game.drop_location(module["cell"], preferred)), "state": {}}


func attached_cells(host_id: String) -> Array[Vector2i]:
	var cells: Array[Vector2i] = []
	for cell: Vector2i in modules:
		if modules[cell]["host"] == host_id:
			cells.append(cell)
	return cells


func groups_for(host_id: String) -> Dictionary:
	var groups: Dictionary = {}
	for cell: Vector2i in attached_cells(host_id):
		var element: String = modules[cell]["element"]
		if not groups.has(element):
			groups[element] = []
		groups[element].append(cell)
	return groups


func refresh_groups(tower: Dictionary) -> void:
	game.record_metric("group_checks")
	var active: Dictionary = {}
	var inactive: Dictionary = {}
	if not Content.ELEMENTS_ENABLED:
		tower["groups"] = active
		tower["group_errors"] = inactive
		return
	var origin: Vector2i = tower["cell"]
	var groups := groups_for(String(tower["id"]))
	for element: String in groups:
		var shape := group_shape(origin, groups[element], element)
		if shape == "":
			inactive[element] = OfficeText.line("需要四个同元素模块在同一平台正交连通并接触塔")
		elif shape == "pattern":
			inactive[element] = OfficeText.line("需要 2×2 方阵或四格直线")
		else:
			active[element] = shape
	tower["groups"] = active
	tower["group_errors"] = inactive


func group_shape(origin: Vector2i, cells: Array, element: String) -> String:
	if cells.size() != MODULES_PER_GROUP:
		return ""
	var connected: Array[Vector2i] = []
	for offset: Vector2i in Rules.DIRECTIONS:
		var adjacent := origin + offset
		if adjacent in cells and world.same_platform(origin, adjacent):
			connected.append(adjacent)
			break
	var next := 0
	while next < connected.size():
		var from_cell := connected[next]
		next += 1
		for offset: Vector2i in Rules.DIRECTIONS:
			var adjacent := from_cell + offset
			if adjacent in cells and adjacent not in connected and world.same_platform(from_cell, adjacent):
				connected.append(adjacent)
	if connected.size() != MODULES_PER_GROUP:
		return ""
	if element == "wood" or element == "earth":
		return "connected"
	var bounds := Rect2i(connected[0], Vector2i.ONE)
	for cell: Vector2i in connected:
		bounds = bounds.merge(Rect2i(cell, Vector2i.ONE))
	if bounds.size == Vector2i(2, 2):
		return "square"
	if bounds.size == Vector2i(4, 1) or bounds.size == Vector2i(1, 4):
		return "line"
	return "pattern"


func invalidate_terrain() -> void:
	last_revision = -1


func refresh_device(tower: Dictionary) -> void:
	var device := OfficeDevices.device_for(world, tower["form"])
	if device.is_empty():
		tower.erase("device")
	else:
		tower["device"] = device


func refresh_terrain() -> void:
	if last_revision == int(world.terrain_revision):
		return
	last_revision = int(world.terrain_revision)
	for structure: Dictionary in by_id.values():
		if structure["kind"] == "tower":
			var cell: Vector2i = structure["cell"]
			structure["support"] = world.floor_support(cell)
			refresh_device(structure)
			structure["muzzles"] = OfficeDevices.muzzles(world, cell, structure["form"])
			refresh_groups(structure)


func wall_health(base_hp: float, run: Dictionary) -> float:
	return base_hp + game.level(run, "wall") * Rules.WALL_HP_PER_LEVEL


func base_production_rate(run: Dictionary) -> int:
	return BASE_PRODUCTION_RATES[clampi(game.level(run, "production"), 0, BASE_PRODUCTION_RATES.size() - 1)]


func step_base_production(run: Dictionary) -> void:
	# Legacy per-base deadlines are intentionally not credited during migration.
	var progress := int(run.get("production_progress", 0)) + base_production_rate(run)
	if progress >= PRODUCTION_UNITS_PER_FUND:
		progress -= PRODUCTION_UNITS_PER_FUND
		game.credit(run, 1.0, "production")
	run["production_progress"] = progress


func step(run: Dictionary) -> void:
	refresh_terrain()
	var t: int = game.tick
	var heals: Dictionary = {}
	var has_producing_base := false
	for structure: Dictionary in by_id.values():
		update_building(structure, run)
		if int(structure["recover_at"]) >= 0:
			continue
		match structure["kind"]:
			"base": has_producing_base = has_producing_base or float(structure["hp"]) > 0.0
			"tower": step_tower(structure, run, heals)
	if has_producing_base:
		step_base_production(run)
	for target: String in heals:
		var amount: float = heals[target] * Rules.TICK_SECONDS
		game.record_metric("heal_ticks")
		game.record_metric("heal_hp", amount)
		if target == "player":
			run["hp"] = minf(float(run["max_hp"]), float(run["hp"]) + amount)
		elif by_id.has(target):
			var building: Dictionary = by_id[target]
			building["hp"] = minf(float(building["max_hp"]), float(building["hp"]) + amount)
	if not lookout_fields.is_empty():
		lookout_fields = lookout_fields.filter(func(field: Dictionary) -> bool: return t < int(field["until"]))


func update_building(structure: Dictionary, run: Dictionary) -> void:
	if structure["kind"] != "wall":
		return
	var hp := wall_health(float(structure.get("wall_base_hp", Rules.LEGACY_WALL_HP)), run)
	var old_hp := float(structure["max_hp"])
	if hp != old_hp:
		var high_max := hp * Rules.HIGHLAND_MULTIPLIER
		structure["hp"] = clampf(float(structure["hp"]) + hp - old_hp, 0.001, hp)
		structure["high_hp"] = float(structure["high_hp"]) * high_max / float(structure["high_max"])
		structure["max_hp"] = hp
		structure["high_max"] = high_max
	if structure["door"] == "opening" and game.tick >= int(structure["close_at"]):
		structure["door"] = "open"
		structure["close_at"] = 0
		register(structure)
	elif structure["door"] == "closing":
		if structure.has("door_axis") and game.bodies_over_door_edge(structure["cell"], structure["door_axis"], run):
			structure["door"] = "open"
			structure["close_at"] = 0
			structure["reason"] = OfficeText.line(DOOR_OCCUPIED_TEXT)
			register(structure)
			return
		if game.tick < int(structure["close_at"]):
			return
		if not structure.has("door_axis"):
			for cell: Vector2i in cells_for(structure):
				if game.bodies_in_cell(cell, run):
					structure["reason"] = OfficeText.line(DOOR_OCCUPIED_TEXT)
					return
		structure["door"] = "closed"
		structure["reason"] = ""
		register(structure)


func complete_recoveries(run: Dictionary) -> void:
	for structure: Dictionary in by_id.values():
		var at := int(structure["recover_at"])
		if at < 0 or game.tick < at:
			continue
		var footprint := cells_for(structure)
		var reachable := false
		for cell: Vector2i in footprint:
			if near(cell, run):
				reachable = true
				break
		if float(run.get("hp", 0.0)) <= 0.0 or not reachable or not attached_cells(String(structure["id"])).is_empty():
			structure["recover_at"] = -1
			continue
		remove_building(structure)
		var card := card_for(structure, game.player_point(run))
		for cell: Vector2i in footprint:
			retired_cells[cell] = game.tick + Rules.REDEPLOY_TICKS
		game.drop_card(run, card)


func card_for(structure: Dictionary, preferred: Vector3 = Rules.DEFAULT_POSE) -> Dictionary:
	var t: int = game.tick
	var state := {
		"hp": structure["hp"], "max_hp": structure["max_hp"], "high_hp": structure["high_hp"], "high_max": structure["high_max"],
		"form": structure["form"], "expedition_id": structure["expedition_id"], "door": structure["door"],
		"ready_in": maxi(0, int(structure["ready_at"]) - t), "close_in": maxi(0, int(structure["close_at"]) - t),
		"produce_in": maxi(0, int(structure["produce_at"]) - t), "lookout_in": maxi(0, int(structure["lookout_at"]) - t),
		"aura_in": maxi(0, int(structure["aura_at"]) - t),
	}
	var drop_cell: Vector2i = structure["cell"]
	if structure["kind"] == "wall":
		state["wall_base_hp"] = structure["wall_base_hp"]
	if structure.has("door_axis"):
		state["door_axis"] = structure["door_axis"]
	if structure.has("extent"):
		var extent: Vector2i = structure["extent"]
		state["extent"] = [extent.x, extent.y]
		if preferred != Rules.DEFAULT_POSE:
			drop_cell = wall_cell_for_position(structure, preferred)
	return {"id": structure["id"], "source_id": structure["source_id"], "kind": structure["kind"], "state": state,
		"content_id": Rules.BUILDINGS[structure["kind"]]["id"], "position": Rules.write_position(game.drop_location(drop_cell, preferred))}


func damage(id: String, amount: float, run: Dictionary, cause: String = "", origin := Vector3.INF) -> void:
	var structure: Dictionary = by_id.get(id, {})
	if structure.is_empty() or amount <= 0.0:
		return
	if cause == "demon":
		game.record_metric("demon_hit_player_or_building")
	var before := float(structure["hp"]) + float(structure["high_hp"])
	if bool(structure["highland"]):
		var absorbed := minf(amount, float(structure["high_hp"]))
		structure["high_hp"] = float(structure["high_hp"]) - absorbed
		amount -= absorbed
	structure["hp"] = maxf(0.0, float(structure["hp"]) - amount)
	var at: Vector3 = world.center(structure["cell"])
	var messages: Array = DAMAGE_ALERTS[structure["kind"]]
	if structure["kind"] == "wall":
		game.record_metric("wall_hits")
	var effect_at: Vector3 = world.surface_center(structure["cell"]) if structure["support"] == "soil" else at
	if structure.has("door_axis") and world.is_cell_visible(structure["cell"]):
		var center: Vector3 = world.door_center(structure["cell"], int(structure["door_axis"]))
		effect_at = center.move_toward(at, 0.04)
	var destroyed := float(structure["hp"]) <= 0.0
	# 按材质区分的受击反馈：墙是木头、基地是布料、塔按装置形态。
	# 只有塔才有 form；墙与基地用 kind 本身。
	var form := String(structure["kind"])
	if structure["kind"] == "tower":
		form = String(structure.get("form", "form.basic"))
	# 剩余生命比例：低于 30% 时伤害数字转红，濒毁必须一眼可见。
	var health_ratio := 1.0
	var max_hp := float(structure.get("max_hp", 0.0))
	if max_hp > 0.0:
		health_ratio = float(structure["hp"]) / max_hp
	var taken := before - float(structure["hp"]) - float(structure["high_hp"])
	if taken > 0.0:
		game.visuals.structure_impact(String(structure["kind"]), form, effect_at + Vector3.UP * 0.28,
			origin, structure["cell"], id, taken, destroyed, game.tick, health_ratio)
	if float(structure["hp"]) > 0.0:
		game.alert(run, messages[0], at, messages[1])
		return
	if structure["kind"] == "wall" and not run.has("first_breach_tick"):
		run["first_breach_tick"] = game.tick
	if structure["kind"] == "wall":
		game.record_metric("wall_destroyed")
	game.record_run_event(run, "structure_losses", structure["kind"])
	game.alert(run, messages[2], at, messages[3])
	game.discard_deployed_item(run, id)
	for cell: Vector2i in attached_cells(id):
		game.drop_card(run, module_card(modules[cell]))
		world.clear_building(cell, modules[cell]["id"])
		modules.erase(cell)
	remove_building(structure)


func remove_building(structure: Dictionary) -> void:
	unregister(structure)
	by_id.erase(structure["id"])
	invalidate_terrain()


func unregister(structure: Dictionary) -> void:
	for cell: Vector2i in cells_for(structure):
		world.clear_building(cell, structure["id"])
		by_cell.erase(cell)


func tower_stats(tower: Dictionary, run: Dictionary) -> Dictionary:
	var form: String = tower["form"]
	var source: Dictionary = Rules.FORMS[form]
	var attack: int = game.level(run, "attack")
	var speed: int = game.level(run, "speed")
	var radius: int = game.level(run, "range")
	var cooldown := maxi(10, roundi(float(source["cooldown"]) - speed * float(source["cooldown_gain"])))
	if form == "form.basic":
		cooldown = int(Rules.TOWER_PERIODS[clampi(speed, 0, Rules.TOWER_PERIODS.size() - 1)])
	return {"damage": float(source["damage"]) + attack * float(source["attack_gain"]), "range": float(source["range"]) + radius * float(source["range_gain"]),
		"cooldown": cooldown, "base_damage": source["damage"], "base_range": source["range"], "base_cooldown": source["cooldown"],
		"research_attack": attack, "research_speed": speed, "research_range": radius,
		"highland_hp": float(tower["high_hp"]) if tower["highland"] else 0.0}


func step_tower(tower: Dictionary, run: Dictionary, heals: Dictionary) -> void:
	var muzzles: PackedVector3Array = tower["muzzles"]
	if muzzles.is_empty():
		tower["reason"] = OfficeText.line("没有暴露炮口")
		return
	var groups: Dictionary = tower["groups"]
	if Content.ELEMENTS_ENABLED and groups.has("wood"):
		gather_wood_heals(tower, run, heals)
	if Content.ELEMENTS_ENABLED and (groups.get("fire") == "square" or groups.get("water") == "square"):
		if game.tick >= int(tower["aura_at"]):
			apply_auras(tower)
			tower["aura_at"] = game.tick + Rules.AURA_INTERVAL
	if tower["form"] == "form.lookout":
		tower["reason"] = OfficeText.line("冷却中") if game.tick < int(tower["lookout_at"]) else OfficeText.line("可投射侦察照明")
		return
	if game.tick < int(tower["ready_at"]):
		tower["reason"] = OfficeText.line("冷却中")
		return
	var stats := tower_stats(tower, run)
	if tower["form"] == "form.extractor":
		if extract(tower, stats, run):
			tower["ready_at"] = game.tick + int(stats["cooldown"])
			game.record_run_event(run, "turret_forms_used", tower["form"])
		else:
			tower["ready_at"] = game.tick + 15
			tower["reason"] = OfficeText.line("射界内没有剩余可提取价值")
		return
	var primary := best_target(tower, float(stats["range"]))
	if primary.is_empty():
		tower["reason"] = OfficeText.line("无射界内可攻击目标")
		tower["ready_at"] = game.tick + 4
		return
	tower["reason"] = OfficeText.line("射击")
	tower["ready_at"] = game.tick + int(stats["cooldown"])
	game.record_metric("tower_shots")
	if game.profile_timing and game.profile_workload_detail:
		var tower_id: String = tower["id"]
		if not game.profile_tower_fires.has(tower_id):
			game.profile_tower_fires[tower_id] = int(game.tick)
	game.record_run_event(run, "turret_forms_used", tower["form"])
	strike(tower, primary, float(stats["damage"]), float(stats["range"]), run)


func find_muzzle(tower: Dictionary, target: Vector3, shot_range: float) -> Vector3:
	var closest := Rules.DEFAULT_POSE
	var best := shot_range * shot_range
	for muzzle: Vector3 in tower["muzzles"]:
		var length := muzzle.distance_squared_to(target)
		if length <= best and world.clear_ray(muzzle, target):
			best = length
			closest = muzzle
	return closest


func best_target(tower: Dictionary, attack_range: float) -> Dictionary:
	var origin: Vector3 = world.center(tower["cell"])
	var sniper: bool = tower["form"] == "form.sniper"
	if not sniper and tower["muzzles"].size() == 1:
		var muzzle: Vector3 = tower["muzzles"][0]
		var chosen := nearest_visible_target(origin, muzzle, attack_range)
		if not chosen.is_empty():
			return chosen
		return exposed_camp(tower, attack_range)
	var bodies := forces.nearby(origin, attack_range + 0.75)
	var chosen: Dictionary = {}
	for body: Dictionary in bodies:
		if not forces.targetable(body):
			continue
		var danger := 1 if body["kind"] in ["heavy", "ranged", "boss", "demon"] else 0
		var hp := float(body["hp"])
		var allowed := attack_range + 0.10
		if not chosen.is_empty():
			if sniper:
				if danger < int(chosen["danger"]) or (danger == int(chosen["danger"]) and hp < float(chosen["hp"]) and not is_equal_approx(hp, float(chosen["hp"]))):
					continue
			else:
				# A farther muzzle cannot improve a regular turret's current visible lock.
				allowed = minf(allowed, float(chosen["distance"]) + 0.0002)
		var target: Vector3 = forces.aim_position(body)
		var from := find_muzzle(tower, target, allowed)
		if from == Rules.DEFAULT_POSE:
			continue
		var distance := from.distance_to(target)
		var candidate := {"id": body["id"], "point": target, "from": from, "distance": distance, "hp": hp, "danger": danger}
		if chosen.is_empty() or precedes(candidate, chosen, sniper):
			chosen = candidate
	return exposed_camp(tower, attack_range) if chosen.is_empty() else chosen


func exposed_camp(tower: Dictionary, attack_range: float) -> Dictionary:
	if forces.camp_alive():
		var camp_point := forces.camp_point()
		var muzzle := find_muzzle(tower, camp_point, attack_range + 0.40)
		if muzzle != Rules.DEFAULT_POSE:
			return {"id": "camp", "point": camp_point, "from": muzzle, "distance": muzzle.distance_to(camp_point)}
	return {}


func nearest_visible_target(origin: Vector3, muzzle: Vector3, attack_range: float) -> Dictionary:
	var reach := attack_range + 0.10
	var maximum := reach * reach
	var best_distance := INF
	var winner: Dictionary = {}
	var winner_point: Vector3
	var winner_id := ""
	for body: Dictionary in forces.nearby(origin, attack_range + 0.75):
		if not forces.targetable(body):
			continue
		var target := forces.aim_position(body)
		if muzzle.distance_squared_to(target) > maximum:
			continue
		var id: String = body["id"]
		var distance := muzzle.distance_to(target)
		if not winner.is_empty():
			if is_equal_approx(distance, best_distance):
				if id >= winner_id:
					continue
			elif distance > best_distance:
				continue
		if not world.clear_ray(muzzle, target):
			continue
		winner = body
		winner_point = target
		winner_id = id
		best_distance = distance
		var allowed := minf(reach, best_distance + 0.0002)
		maximum = allowed * allowed
	if winner.is_empty():
		return {}
	return {"id": winner_id, "point": winner_point, "from": muzzle, "distance": best_distance,
		"hp": float(winner["hp"]), "danger": int(winner["kind"] in ["heavy", "ranged", "boss", "demon"])}


func precedes(a: Dictionary, b: Dictionary, sniper: bool) -> bool:
	if sniper:
		if int(a["danger"]) != int(b["danger"]):
			return int(a["danger"]) > int(b["danger"])
		if not is_equal_approx(float(a["hp"]), float(b["hp"])):
			return float(a["hp"]) > float(b["hp"])
		if not is_equal_approx(float(a["distance"]), float(b["distance"])):
			return float(a["distance"]) > float(b["distance"])
	elif not is_equal_approx(float(a["distance"]), float(b["distance"])):
		return float(a["distance"]) < float(b["distance"])
	return String(a["id"]) < String(b["id"])


func strike(tower: Dictionary, primary: Dictionary, damage: float, attack_range: float, run: Dictionary) -> void:
	var from: Vector3 = primary["from"]
	var impact: Vector3 = primary["point"]
	var id: String = primary["id"]
	var groups: Dictionary = tower["groups"]
	var gold: String = groups.get("gold", "") if Content.ELEMENTS_ENABLED else ""
	var hit: Dictionary = {id: damage}
	var shotgun: bool = tower["form"] == "form.shotgun"
	var end := impact
	if shotgun or gold == "square":
		var radius := Rules.GOLD_RADIUS
		if shotgun:
			radius = Rules.SHOTGUN_GOLD_COVERAGE if gold == "square" else Rules.SHOTGUN_COVERAGE
		for body: Dictionary in forces.nearby(impact, radius):
			var victim: Vector3 = forces.aim_position(body)
			if body["id"] != id and forces.targetable(body) and impact.distance_to(victim) <= radius and world.clear_ray(impact, victim):
				hit[body["id"]] = damage if shotgun else damage * Rules.GOLD_MULTIPLIER
		game.visuals.pulse(impact, radius, Rules.IMPACT_TINT, game.tick, 15)
	if gold == "line" and from != impact:
		end = from + (impact - from).normalized() * attack_range
		var blocked: Dictionary = world.trace_ray(from, end)
		var limit := float(blocked.get("fraction", 1.0))
		var choices: Array = []
		for body: Dictionary in forces.nearby(from, attack_range + 1.0):
			if hit.has(body["id"]) or not forces.targetable(body):
				continue
			var contact := Rules.body_contact(from, end, forces.aim_position(body), float(Rules.ENEMIES[body["kind"]]["radius"]) + 0.075)
			if contact <= limit:
				choices.append({"fraction": contact, "id": body["id"]})
		choices.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return float(a["fraction"]) < float(b["fraction"]) if a["fraction"] != b["fraction"] else String(a["id"]) < String(b["id"]))
		for index: int in mini(choices.size(), Rules.GOLD_PIERCE_TARGETS - 1):
			hit[choices[index]["id"]] = damage * Rules.GOLD_MULTIPLIER
		end = from.lerp(end, limit)
	game.visuals.tower_shot(tower["id"], from, end, game.tick)
	for target: String in hit:
		if target == "camp":
			forces.damage_camp(float(hit[target]), from, run, "tower", tower["id"])
		else:
			forces.damage_enemy(target, float(hit[target]), "tower", from, run, tower["id"])
			if Content.ELEMENTS_ENABLED:
				forces.apply_elements(target, groups.get("fire") == "line", groups.get("water") == "line")


func apply_auras(tower: Dictionary) -> void:
	var origin: Vector3 = world.center(tower["cell"])
	for body: Dictionary in forces.nearby(origin, Rules.AURA_RADIUS + 0.50):
		if forces.targetable(body) and find_muzzle(tower, forces.aim_position(body), Rules.AURA_RADIUS) != Rules.DEFAULT_POSE:
			forces.apply_elements(String(body["id"]), tower["groups"].get("fire") == "square", tower["groups"].get("water") == "square")


func gather_wood_heals(tower: Dictionary, run: Dictionary, heals: Dictionary) -> void:
	var candidates: Array = []
	for other: Dictionary in by_id.values():
		if other["id"] == tower["id"] or int(other["recover_at"]) >= 0:
			continue
		var aim: Vector3 = world.center(other["cell"]) + Vector3.UP * 0.43
		if other["kind"] == "tower" and other["support"] == "soil":
			var muzzles: PackedVector3Array = other["muzzles"]
			if muzzles.is_empty():
				continue
			aim = muzzles[0]
		append_heal(candidates, tower, String(other["id"]), float(other["hp"]), float(other["max_hp"]), aim)
	append_heal(candidates, tower, "player", float(run.get("hp", 0.0)), float(run.get("max_hp", 1.0)), game.player_point(run) + Vector3.UP * 0.38)
	candidates.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		if a["ratio"] != b["ratio"]: return float(a["ratio"]) < float(b["ratio"])
		if a["distance"] != b["distance"]: return float(a["distance"]) < float(b["distance"])
		return String(a["id"]) < String(b["id"]))
	var chosen := candidates.slice(0, 2)
	var count := 0
	for row: Dictionary in chosen:
		if row["id"] != "player":
			count += 1
	for row: Dictionary in chosen:
		var id: String = row["id"]
		var rate := 0.1 if id == "player" else 1.0 / float(maxi(1, count))
		heals[id] = maxf(rate, float(heals.get(id, 0.0)))
		if game.tick % 12 == 0:
			game.visuals.tracer(row["muzzle"], row["point"], Color(0.34, 0.87, 0.57), game.tick, 14)


func append_heal(candidates: Array, tower: Dictionary, id: String, hp: float, maximum: float, point: Vector3) -> void:
	if hp <= 0.0 or hp + 0.0001 >= maximum:
		return
	var from := find_muzzle(tower, point, Rules.SUPPORT_RADIUS)
	if from != Rules.DEFAULT_POSE:
		candidates.append({"id": id, "ratio": hp / maximum, "distance": from.distance_to(point), "muzzle": from, "point": point})


func mining_support(cell: Vector2i, origin: Vector3) -> float:
	if not Content.ELEMENTS_ENABLED:
		return 0.0
	refresh_terrain()
	for tower: Dictionary in by_id.values():
		if tower["kind"] != "tower" or not tower["groups"].has("earth") or int(tower["recover_at"]) >= 0:
			continue
		var target: Vector3 = world.center(cell)
		if find_muzzle(tower, origin, Rules.SUPPORT_RADIUS) == Rules.DEFAULT_POSE:
			continue
		for muzzle: Vector3 in tower["muzzles"]:
			if Rules.planar_distance(target, muzzle) <= Rules.SUPPORT_RADIUS and reaches_soil(muzzle, cell):
				return 1.0
	return 0.0


func reaches_soil(origin: Vector3, cell: Vector2i) -> bool:
	var target: Vector3 = world.center(cell) + Vector3.UP * 0.43
	var trace: Dictionary = world.trace_ray(origin, target)
	return trace.is_empty() or trace.get("cell") == cell


func extract(tower: Dictionary, stats: Dictionary, run: Dictionary) -> bool:
	var origin: Vector3 = world.center(tower["cell"])
	var reach := float(stats["range"])
	var shares := 2
	var removed := 0
	var receipts: Array[Dictionary] = []
	for body: Dictionary in forces.nearby(origin, reach + 0.7):
		if float(body["hp"]) <= 0.0 or int(body["value"]) <= 0 or body["kind"] == "demon" or bool(body["sleeping"]):
			continue
		var point: Vector3 = forces.aim_position(body)
		var muzzle := find_muzzle(tower, point, reach)
		if muzzle == Rules.DEFAULT_POSE:
			continue
		body["value"] = int(body["value"]) - 1
		removed += 1
		forces.extraction_alert(body, muzzle)
		receipts.append({"from": muzzle, "to": point, "body": true})
		if removed >= shares:
			break
	if removed < shares:
		var start: Vector2i = tower["cell"]
		for step_radius: int in range(1, ceili(reach) + 1):
			for z: int in range(-step_radius, step_radius + 1):
				for x: int in range(-step_radius, step_radius + 1):
					if maxi(absi(x), absi(z)) != step_radius or removed >= shares:
						continue
					var cell := start + Vector2i(x, z)
					if not world.inside(cell) or world.cell_kind(cell) != "soil" or excavated_value.has(cell):
						continue
					var point: Vector3 = world.center(cell)
					for muzzle: Vector3 in tower["muzzles"]:
						if Rules.planar_distance(point, muzzle) <= reach and reaches_soil(muzzle, cell):
							excavated_value[cell] = true
							removed += 1
							receipts.append({"from": muzzle, "to": point + Vector3.UP * 0.45, "body": false})
							forces.report_disturbance(point, muzzle)
							break
	if removed <= 0:
		return false
	game.credit(run, float(removed) * (1.0 + float(game.level(run, "extraction")) * Content.EXTRACTOR_YIELD_PER_LEVEL), "extraction")
	for receipt: Dictionary in receipts:
		game.visuals.extractor_recovery(tower["id"], receipt["from"], receipt["to"], game.tick, receipt["body"])
	tower["reason"] = OfficeText.line("提取：%d") % removed
	return true


func illuminate(cell: Vector2i, aim: Vector3, run: Dictionary) -> Dictionary:
	refresh_terrain()
	var tower: Dictionary = by_cell.get(cell, {})
	if tower.get("form") != "form.lookout" or not world.is_cell_visible(cell) or int(tower["recover_at"]) >= 0:
		return Rules.result(false, OfficeText.line("请选择视野内的瞭望塔"))
	if game.tick < int(tower["lookout_at"]):
		return Rules.result(false, OfficeText.line("照明仍在冷却"))
	var stats := tower_stats(tower, run)
	var point := aim + Vector3.UP * 0.42
	if find_muzzle(tower, point, float(stats["range"])) == Rules.DEFAULT_POSE:
		return Rules.result(false, OfficeText.line("照明落点超出射程或被遮挡"))
	var radius := Rules.LOOKOUT_RADIUS + float(game.level(run, "range")) / 5.0
	var field := {"center": aim, "radius": radius, "until": game.tick + Rules.LOOKOUT_TIME, "id": tower["id"]}
	lookout_fields.append(field)
	tower["lookout_at"] = game.tick + int(stats["cooldown"])
	game.register_reveal(field)
	game.record_run_event(run, "turret_forms_used", tower["form"])
	return {"ok": true, "at": Rules.write_position(aim), "until": field["until"]}


func feared(point: Vector3) -> bool:
	for area: Dictionary in lookout_fields:
		if game.tick < int(area["until"]) and Rules.planar_distance(point, area["center"]) <= float(area["radius"]):
			return true
	return false


func has_directional_doors() -> bool:
	for structure: Dictionary in by_id.values():
		if structure.has("door_axis"):
			return true
	return false


func has_extended_walls() -> bool:
	for structure: Dictionary in by_id.values():
		if structure.has("extent"):
			return true
	return false


func state() -> Dictionary:
	var buildings: Array = by_id.values()
	for index in buildings.size():
		var structure: Dictionary = buildings[index]
		if not structure.has("extent") and not structure.has("device"):
			continue
		var encoded := structure.duplicate()
		encoded.erase("device")
		if structure.has("extent"):
			var extent: Vector2i = structure["extent"]
			encoded["extent"] = [extent.x, extent.y]
		buildings[index] = encoded
	return {"buildings": buildings, "modules": modules.values() + dormant_modules, "retired": retired_cells,
		"extraction": excavated_value, "lookout_fields": lookout_fields}


func restore(data: Dictionary) -> void:
	for item: Dictionary in by_id.values():
		unregister(item)
	for item: Dictionary in modules.values():
		world.clear_building(item["cell"], item["id"])
	by_cell.clear()
	by_id.clear()
	modules.clear()
	dormant_modules.clear()
	for item: Dictionary in data.get("buildings", []):
		item["muzzles"] = PackedVector3Array()
		if item["kind"] == "wall" and not item.has("wall_base_hp"):
			item["wall_base_hp"] = Rules.LEGACY_WALL_HP
		if item.has("extent"):
			item["extent"] = Rules.read_cell(item["extent"])
		by_id[item["id"]] = item
		register(item)
	for item: Dictionary in data.get("modules", []):
		var cell: Vector2i = item["cell"]
		var host: Dictionary = by_id.get(item["host"], {})
		if not Content.ELEMENTS_ENABLED or host.get("kind") != "tower" or not Rules.FORMS[host["form"]]["modules"] \
				or by_cell.has(cell) or not world.floor_support(cell) in ["ground", "soil"] or world.is_landing_core(cell):
			dormant_modules.append(item)
			continue
		modules[cell] = item
		world.set_building(cell, item["id"])
	retired_cells = data.get("retired", {})
	excavated_value = data.get("extraction", {})
	lookout_fields = data.get("lookout_fields", [])
	game.visuals.restore_reveals(lookout_fields)
	invalidate_terrain()
	refresh_terrain()
