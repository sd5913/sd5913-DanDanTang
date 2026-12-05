extends Node3D

const OfficeText := preload("res://scripts/ui/office_text.gd")

signal funds_changed(source: String, delta: int)

signal shot_fired(origin: Vector3, impact: Vector3)
signal player_shot_resolved(shot: Dictionary)
signal player_soil_hit(cell: Vector2i, destroyed: bool)
signal player_wood_broken(position: Vector3)
signal enemy_died(position: Vector3, source: String)
signal player_damaged(remaining_hp: float)
signal shake_requested(amount: float)

const Rules := preload("res://scripts/combat/combat_rules.gd")
const ShotFeel := preload("res://scripts/combat/shot_feel.gd")
const Structures := preload("res://scripts/combat/structures.gd")
const Forces := preload("res://scripts/actors/forces.gd")
const Visuals := preload("res://scripts/combat/combat_visuals.gd")
const Growth := preload("res://scripts/progression/progression.gd")
const Content := preload("res://scripts/progression/progression_content.gd")
const SaveState := preload("res://scripts/combat/combat_snapshot.gd")
const AlertQueue := preload("res://scripts/combat/alerts.gd")
const Art := preload("res://scripts/core/art.gd")
const FieldWorld := preload("res://scripts/world/world.gd")
const MUZZLE_CLEARANCE := 0.012
const AIM_INSET := 0.008
const PLAYER_HIT_PADDING := 0.075

var world
var run_ref: Dictionary
var structures = Structures.new()
var forces = Forces.new()
var visuals: Node3D
var growth = Growth.new()
var alerts := AlertQueue.new()
var tick: int = 0
var serial: int = 0
var drop_rng: int = 0
var jobs: Array[Dictionary] = []
var fallback_weapons: Dictionary = {}
var options: Dictionary = {}
var profile_timing: bool = false
var profile_workload_detail := false
var profile_tower_fires: Dictionary[String, int] = {}
var largest_player_hit_radius := PLAYER_HIT_PADDING
var metrics: Dictionary = {"demon_vs_enemy_hits": 0, "enemy_vs_demon_hits": 0, "demon_hit_player_or_building": 0}


func setup(field: Node3D, run: Dictionary) -> void:
	world = field
	run_ref = run
	tick = int(run.get("tick", 0))
	drop_rng = (int(run.get("map_seed", run.get("seed", 12))) ^ 0x45535449) & 0xffffffff
	if not run.has("combat_drops"):
		run["combat_drops"] = []
	if not run.has("gold"):
		run["gold"] = 0
	for definition: Dictionary in Rules.ENEMIES.values():
		largest_player_hit_radius = maxf(largest_player_hit_radius, float(definition["radius"]) + PLAYER_HIT_PADDING)
	visuals = Visuals.new()
	visuals.name = "CombatVisuals"
	add_child(visuals)
	visuals.setup(self)
	structures.setup(self)
	forces.setup(self, run)


func command(action: String, cell: Vector2i, run: Dictionary, extension := Vector2i.RIGHT) -> Dictionary:
	if float(run.get("hp", 0.0)) <= 0.0:
		return Rules.result(false, OfficeText.line("本次战斗已经结束"))
	match action:
		"activate_boss": return forces.activate_boss(cell, run)
		"throw_explosive":
			return consume_explosive(cell, bag_explosive_id(run), run)
		"interact":
			if not forces.boss_site.is_empty() and cell == forces.boss_site["cell"] and forces.units.has(forces.boss_site.get("unit", "")):
				return forces.activate_boss(cell, run)
	return structures.command(action, cell, run, extension)


func use_item(action: String, payload: Dictionary, run: Dictionary, profile: Dictionary) -> Dictionary:
	var cell := Rules.read_cell(payload.get("cell", Rules.NO_CELL))
	if action == "item_detach":
		return detach_module(cell, run)
	var id := String(payload.get("id", payload.get("item_id", "")))
	if float(run.get("hp", 0.0)) <= 0.0 or not growth.item_available(run, id):
		return Rules.result(false, OfficeText.line("这件物品需要在当前背包内"))
	var card: Dictionary = growth.get_item(run, id)
	var kind: String = card["kind"]
	if kind == "explosive":
		return consume_explosive(cell, id, run)
	if Rules.BUILDINGS.has(kind):
		var form := String(card.get("state", {}).get("form", "form.basic"))
		if kind == "tower" and not growth.form_eligible(form, run, profile):
			return Rules.result(false, OfficeText.line("当前远征的蓝图识读或研究不满足该塔型"))
		var extension: Vector2i = payload.get("build_extension", Vector2i.ZERO)
		var deployment := deploy_card(cell, card, run, extension)
		if deployment["ok"]:
			growth.mark_deployed(run, id)
		return deployment
	if kind == "form" and not growth.form_eligible(String(card["content_id"]), run, profile):
		return Rules.result(false, OfficeText.line("当前远征的蓝图识读或研究不满足该塔型"))
	var effect := apply_card(cell, card, run)
	if effect["ok"]:
		if kind == "module":
			growth.mark_deployed(run, id)
		else:
			growth.consume(run, id)
	return effect


func deploy_card(cell: Vector2i, card: Dictionary, run: Dictionary, extension := Vector2i.ZERO) -> Dictionary:
	return structures.deploy_card(cell, card, run, extension)


func apply_card(cell: Vector2i, card: Dictionary, run: Dictionary) -> Dictionary:
	return structures.apply_card(cell, card, run)


func detach_module(cell: Vector2i, run: Dictionary) -> Dictionary:
	return structures.detach_module(cell, run)


func nearest_base(location: Vector3) -> Vector2i:
	return structures.nearest_base(location)


func occupies(cell: Vector2i) -> bool:
	return structures.by_cell.has(cell) or structures.modules.has(cell) or forces.campaign_cell(cell)


func structure_at(cell: Vector2i) -> Dictionary:
	var stored: Dictionary = structures.by_cell.get(cell, {})
	return stored.duplicate(true)


func building_summary(cell: Vector2i) -> Dictionary:
	var building := structure_at(cell)
	if building.is_empty() and structures.modules.has(cell):
		var module: Dictionary = structures.modules[cell]
		var owner: Dictionary = structures.by_id.get(module["host"], {})
		var item := module.duplicate(true)
		item["kind"] = "module"
		item["display_id"] = "module." + String(item["element"])
		item["shape"] = owner.get("groups", {}).get(module["element"], "")
		item["reason"] = owner.get("group_errors", {}).get(module["element"], "")
		return item
	if building.get("kind") == "tower":
		building["stats"] = structures.tower_stats(building, run_ref)
		building["display_id"] = building["form"]
		var ready := int(building["lookout_at"]) if building["form"] == "form.lookout" else int(building["ready_at"])
		building["cooldown_remaining"] = maxi(0, ready - tick)
	elif not building.is_empty():
		building["display_id"] = Rules.BUILDINGS[building["kind"]]["id"]
		building.erase("form")
	if not building.is_empty():
		building["active_high_hp"] = float(building["high_hp"]) if building["highland"] else 0.0
	return building


func tactical_snapshot() -> Dictionary:
	var known: Array[Dictionary] = []
	var contacts: Array[Vector2i] = []
	for unit: Dictionary in forces.units.values():
		if world.is_position_visible(unit["position"]):
			contacts.append(unit["cell"])
	for structure: Dictionary in structures.by_id.values():
		known.append({"cell": structure["cell"], "kind": structure["kind"]})
	if forces.camp_alive() and world.is_explored(forces.camp["cell"]):
		known.append({"cell": forces.camp["cell"], "kind": "camp"})
	return {"structures": known, "contacts": contacts}


func summary() -> Dictionary:
	return run_ref.get("combat_status", {}).duplicate(true)


func step(run: Dictionary, input: Dictionary) -> void:
	run_ref = run
	tick = int(run.get("tick", tick + 1))
	var mark := Time.get_ticks_usec() if profile_timing else 0
	step_jobs(run)
	if float(run.get("hp", 0.0)) <= 0.0:
		return
	step_weapon(run, input)
	mark = record_phase("weapons_us", mark)
	structures.step(run)
	mark = record_phase("structures_us", mark)
	forces.step(run)
	mark = record_phase("forces_us", mark)
	structures.complete_recoveries(run)
	record_phase("recoveries_us", mark)


func record_metric(key: String, amount: float = 1.0) -> void:
	metrics[key] = float(metrics.get(key, 0.0)) + amount


func record_first_metric_tick(key: String) -> void:
	if not metrics.has(key):
		metrics[key] = tick


func record_run_event(run: Dictionary, category: String, id: String) -> void:
	if not run.has(category):
		run[category] = {}
	var counts: Dictionary = run[category]
	counts[id] = int(counts.get(id, 0)) + 1


func record_phase(key: String, start: int) -> int:
	if start == 0:
		return 0
	var done := Time.get_ticks_usec()
	record_metric(key, float(done - start))
	return done


func metrics_snapshot() -> Dictionary:
	var result := metrics.duplicate()
	result.merge(forces.living_counts(), true)
	result["last_release"] = int(forces.camp.get("last_release", 0))
	return result


func spawn_wave(kind: String, count: int, origin: Vector3) -> void:
	forces.spawn_wave(kind, count, origin)


func release_garrison(target: Vector3) -> int:
	return forces.release_garrison(target)


func wave_status(kind: String) -> Dictionary:
	var wave: Dictionary = forces.waves.get(kind, {})
	if wave.is_empty():
		return {}
	var entries: Array = wave["entries"]
	var requested: Vector2i = entries[0] if not entries.is_empty() else Rules.NO_CELL
	return {"id": wave["id"], "spawned": int(wave["spawned"]), "queued": int(wave["count"]) - int(wave["spawned"]),
		"killed": int(wave["killed"]), "reason": wave["block_reason"], "cell": wave.get("spawn_cell", requested),
		"next_at": int(wave["next_at"])}


func redirect_demon(origin: Vector3, earliest_tick: int) -> bool:
	return forces.redirect_demon(origin, earliest_tick)


func player_point(run: Dictionary) -> Vector3:
	return Rules.read_position(run.get("player", []))


func aim_point(run: Dictionary) -> Vector3:
	return Rules.read_position(run.get("aim", []), player_point(run))


func level(run: Dictionary, stat: String) -> int:
	return int(run.get("stats", {}).get(stat, 0))


func next_id(category: String) -> String:
	serial += 1
	return "%s.%s.%d" % [String(run_ref.get("map_instance_id", "map.local")), category, serial]


func credit(run: Dictionary, amount: float, reason: String) -> void:
	if amount <= 0.0:
		return
	var value := amount
	if reason == "extraction":
		value += float(run.get("extraction_remainder", 0.0))
		run["extraction_remainder"] = value - floorf(value)
	var whole := floori(value)
	if whole <= 0:
		return
	run["gold"] = int(run.get("gold", 0)) + whole
	if not run.has("ledger"):
		run["ledger"] = {}
	run["ledger"]["gain." + reason] = int(run["ledger"].get("gain." + reason, 0)) + whole
	var description := OfficeText.line("金币已入账")
	match reason:
		"mining": description = OfficeText.line("开采金币已入账")
		"production": description = OfficeText.line("基地生产已入账")
		"extraction": description = OfficeText.line("提取收益已入账")
		"kills": description = OfficeText.line("战斗收益已入账")
		"camp": description = OfficeText.line("敌营奖励已入账")
	alert(run, "gain", player_point(run), description)
	funds_changed.emit(reason, whole)


func spend(run: Dictionary, amount: int, reason: String, presentation_source: String = "") -> void:
	run["gold"] = int(run.get("gold", 0)) - amount
	if not run.has("ledger"):
		run["ledger"] = {}
	run["ledger"]["spend." + reason] = int(run["ledger"].get("spend." + reason, 0)) + amount
	funds_changed.emit(presentation_source, -amount)


func alert(run: Dictionary, kind: String, location: Vector3, message: String) -> void:
	var player := player_point(run)
	var delta := location - player
	var bearing := ""
	if delta.x * delta.x + delta.z * delta.z > 0.09:
		if absf(delta.x) > absf(delta.z):
			bearing = OfficeText.line("东") if delta.x >= 0.0 else OfficeText.line("西")
		else:
			bearing = OfficeText.line("南") if delta.z >= 0.0 else OfficeText.line("北")
	var site := player if kind in ["player_low", "gain"] else location
	alerts.post(kind, world.cell_at(site), tick, message, bearing)


func pop_alert(minimum_priority: int = 0) -> Dictionary:
	if float(run_ref.get("hp", 0.0)) > 3.0:
		alerts.clear_kind("player_low")
	return alerts.pop(tick, minimum_priority)


func blocks_movement(from: Vector3, to: Vector3) -> bool:
	for unit: Dictionary in forces.nearby(to, 0.75):
		var point: Vector3 = unit["position"]
		var radius := float(Rules.ENEMIES[unit["kind"]]["radius"]) * 0.72 + Rules.PLAYER_RADIUS
		var dist := Rules.planar_distance(to, point)
		if absf(to.y - point.y) < 0.42 and dist < radius and dist < Rules.planar_distance(from, point):
			return true
	return false


func body_overlaps_door(point: Vector3, radius: float, center: Vector3, normal: Vector2i) -> bool:
	if absf(point.y - center.y) > 0.53:
		return false
	var offset := point - center
	var lateral := absf(offset.x * float(normal.y) - offset.z * float(normal.x))
	var depth := offset.x * float(normal.x) + offset.z * float(normal.y)
	return Vector2(depth, maxf(0.0, lateral - 0.5)).length_squared() < radius * radius


func bodies_over_door_edge(cell: Vector2i, door_axis: int, run: Dictionary) -> bool:
	var center: Vector3 = world.door_center(cell, door_axis)
	var normal: Vector2i = FieldWorld.DOOR_EDGE_NORMALS[door_axis]
	if float(run.get("hp", 0.0)) > 0.0 and body_overlaps_door(player_point(run), Rules.PLAYER_RADIUS, center, normal):
		return true
	for unit: Dictionary in forces.nearby(center, 1.5):
		var radius := float(Rules.ENEMIES[unit["kind"]]["radius"])
		if body_overlaps_door(unit["position"], radius, center, normal):
			return true
	return false


func bodies_in_cell(cell: Vector2i, run: Dictionary, scouted_only: bool = false) -> bool:
	var center: Vector3 = world.center(cell)
	if body_touches_cell(player_point(run), Rules.PLAYER_RADIUS, center):
		return true
	for unit: Dictionary in forces.nearby(center, 1.3):
		var position: Vector3 = unit["position"]
		if (not scouted_only or world.is_position_visible(position)) \
				and body_touches_cell(position, float(Rules.ENEMIES[unit["kind"]]["radius"]), center):
			return true
	return false


func body_touches_cell(point: Vector3, radius: float, center: Vector3) -> bool:
	if absf(point.y - center.y) > 0.47:
		return false
	var direction := Vector2(maxf(absf(point.x - center.x) - 0.48, 0.0), maxf(absf(point.z - center.z) - 0.48, 0.0))
	return direction.length_squared() < radius * radius


func weapon_record(run: Dictionary) -> Dictionary:
	var number := String.num_int64(int(run.get("weapon_slot", 1)))
	return run.get("items", {}).get(run.get("equipped", {}).get(number, ""), {})


func equipped_weapon_id(run: Dictionary, record: Dictionary) -> String:
	var id := String(record.get("content_id", run.get("weapon", "weapon.pistol")))
	if id == "pistol" or id == "smg":
		id = "weapon." + id
	return id if Rules.WEAPONS.has(id) else "weapon.pistol"


func weapon_data(run: Dictionary) -> Dictionary:
	var record := weapon_record(run)
	var id := equipped_weapon_id(run, record)
	if not record.is_empty():
		return {"id": id, "state": record["state"]}
	if not fallback_weapons.has(id):
		fallback_weapons[id] = {"ammo": Rules.WEAPONS[id]["magazine"], "reserve": Rules.WEAPONS[id]["reserve"],
			"reload_until": 0, "shot_until": 0, "heat": 0.0}
	return {"id": id, "state": fallback_weapons[id]}


func step_weapon(run: Dictionary, input: Dictionary) -> void:
	var equipped := weapon_data(run)
	var id: String = equipped["id"]
	var state: Dictionary = equipped["state"]
	var rule: Dictionary = Rules.WEAPONS[id]
	var magazine := int(rule["magazine"])
	var is_pistol := id == "weapon.pistol"
	var fire := bool(input.get("fire", false))
	var reload := bool(input.get("reload", false))
	run["weapon"] = id
	if not is_pistol:
		var due := int(state.get("reload_until", 0))
		if due > 0 and tick >= due:
			var missing := maxi(0, magazine - int(state["ammo"]))
			var reserve := int(state["reserve"])
			var amount := missing if reserve < 0 else mini(missing, reserve)
			state["ammo"] = int(state["ammo"]) + amount
			if reserve >= 0:
				state["reserve"] = reserve - amount
			state["reload_until"] = 0
		if (reload or (fire and int(state["ammo"]) == 0)) and int(state["reload_until"]) == 0 and int(state["ammo"]) < magazine and int(state["reserve"]) != 0:
			var multiplier := 1.0 - 0.05 * clampi(level(run, "reload"), 0, 5)
			state["reload_until"] = tick + roundi(float(rule["reload_ticks"]) * multiplier)
		if int(state["reload_until"]) > 0 or int(state["ammo"]) <= 0:
			return
	if not fire or tick < int(state.get("shot_until", 0)):
		return
	var legacy := not input.has("aim_world")
	var target := aim_point(run) if legacy else Rules.read_position(input["aim_world"], Vector3.INF)
	var mining := bool(input.get("aim_mining", false))
	if legacy:
		if not target.is_finite() or not world.inside(world.cell_at(target)):
			return
		mining = world.cell_kind(world.cell_at(target)) == "soil"
		if not mining:
			target.y += Art.PLAYER_BORE_HEIGHT
	var shot := player_shot_path(run, target, id, float(input.get("aim_yaw", 0.0)), mining, legacy)
	if shot.is_empty() or (legacy and shot["near_pivot"]):
		return
	shot["tick"] = tick
	shot["input_usec"] = int(input.get("input_usec", 0))
	shot["aim_scouted"] = bool(input.get("aim_scouted", false))
	shot["accepted_usec"] = Time.get_ticks_usec()
	shot["physics_frame"] = Engine.get_physics_frames()
	shot["process_frame"] = Engine.get_process_frames()
	state["shot_until"] = tick + int(rule["cooldown_ticks"])
	if not is_pistol:
		state["ammo"] = int(state["ammo"]) - 1
	fire_ray(shot, rule, run, legacy)


static func player_can_hit_body(unit: Dictionary) -> bool:
	# A waiting reserve is still a physical target for the player's gun.
	return float(unit["hp"]) > 0.0 and not bool(unit["sleeping"])


func _player_body_contact(from: Vector3, to: Vector3, unit: Dictionary) -> Vector2:
	var spec: Dictionary = Rules.ENEMIES[unit["kind"]]
	var radius := float(spec["radius"])
	var upper: Vector3 = forces.aim_position(unit)
	var upper_entry := Rules.body_contact(from, to, upper, radius + PLAYER_HIT_PADDING)
	# The office model has legs below the old upper-body sphere. Keep this
	# contact narrow so a shot alongside an employee can still pass.
	var height := float(spec["height"])
	var lower: Vector3 = unit["position"] + Vector3.UP * (height * 0.21)
	var lower_entry := Rules.body_contact(from, to, lower, minf(radius * 0.67, height * 0.20))
	if lower_entry < upper_entry:
		return Vector2(lower_entry, Rules.closest_segment_parameter(from, to, lower))
	return Vector2(upper_entry, Rules.closest_segment_parameter(from, to, upper) if upper_entry != INF else 0.0)


func pick_fire_target(ray_origin: Vector3, ray_direction: Vector3, max_distance: float, terrain_hit: Vector3) -> Vector3:
	var direction := ray_direction.normalized()
	var distance := max_distance
	if terrain_hit.is_finite():
		distance = minf(distance, (terrain_hit - ray_origin).dot(direction))
	if distance <= 0.0 or direction.is_zero_approx():
		return Vector3.INF
	var end := ray_origin + direction * distance
	var candidates: Array
	if terrain_hit.is_finite():
		# Every sphere intersecting the ray is within its horizontal half-span plus the largest radius.
		var extent := Rules.planar_distance(ray_origin, end) * 0.5 + largest_player_hit_radius + AIM_INSET
		candidates = forces.nearby(ray_origin.lerp(end, 0.5), extent)
	else:
		candidates = forces.units.values()
	var nearest := 1.0
	var target := Vector3.INF
	for unit: Dictionary in candidates:
		if not world.is_position_visible(unit["position"]) or not player_can_hit_body(unit):
			continue
		var contact := _player_body_contact(ray_origin, end, unit)
		if contact.x < nearest:
			nearest = contact.x
			# Inset along the same screen ray, within the proxy that was picked.
			target = ray_origin.lerp(end, contact.x + minf(AIM_INSET / distance, maxf(0.0, contact.y - contact.x)))
	return target


func preview_player_shot(run: Dictionary, target: Vector3, yaw: float = 0.0, mining: bool = false) -> Dictionary:
	return player_shot_path(run, target, equipped_weapon_id(run, weapon_record(run)), yaw, mining)


func player_shot_path(run: Dictionary, picked: Vector3, weapon: String, yaw: float, mining: bool, legacy: bool = false) -> Dictionary:
	if not picked.is_finite():
		return {}
	var target := picked
	var cell: Vector2i = world.cell_at(target)
	var soil_pick: bool = mining and world.cell_kind(cell) == "soil"
	if soil_pick and (legacy or not world.has_furniture_contacts(cell)):
		var floor: float = world.center(cell).y if legacy else world.height_at(target)
		target.y = clampf(target.y, floor + 0.21, floor + 0.49)
	var pivot := player_point(run) + Vector3.UP * Art.PLAYER_BORE_HEIGHT
	var aim := target - pivot
	var distance := aim.length()
	var near_pivot := distance < 0.01
	var direction := Vector3(-sin(yaw), 0.0, -cos(yaw)) if near_pivot else aim / distance
	var shot := _trace_player_shot(pivot, target, direction, weapon, soil_pick, near_pivot, legacy)
	var range_m: float = shot["range_m"]
	# Preserve the raw target and muzzle path for real shots. The display
	# alone uses the same 3D endpoint when the picked point is farther away.
	const RANGE_TOLERANCE := 0.0001
	var reach: Vector3 = shot["end"] if distance > range_m else target
	var terrain: Dictionary = shot["terrain"]
	var impact: Vector3 = shot["impact"]
	var picked_soil: bool = soil_pick and terrain.get("kind") == "soil" and terrain.get("cell") == cell
	shot["aim_reach"] = reach
	shot["range_ratio"] = minf(distance / range_m, 1.0)
	shot["range_clamped"] = distance > range_m + RANGE_TOLERANCE
	shot["aim_blocked"] = bool(shot["muzzle_blocked"]) or (not terrain.is_empty() and not picked_soil
		and direction.dot(reach - impact) > RANGE_TOLERANCE)
	return shot


func _trace_player_shot(pivot: Vector3, target: Vector3, direction: Vector3, weapon: String,
		soil_pick: bool, near_pivot: bool, legacy: bool) -> Dictionary:
	var travel := minf(Art.weapon_muzzle_length(weapon), maxf(0.0, pivot.distance_to(target) - MUZZLE_CLEARANCE))
	# Floor-space aim commands from existing replays retain their original starting point.
	if legacy:
		travel = 0.0
	# Use the full bore line for every contact. The authored barrel tip can
	# offset feedback and hearing, but cannot skip a body or solid close by.
	var range_m := float(Rules.WEAPONS[weapon]["range"])
	var end := pivot + direction * range_m
	var terrain: Dictionary = world.trace_player_ray(pivot, end)
	var impact: Vector3 = terrain.get("position", end)
	var muzzle_blocked := travel > 0.0 and not terrain.is_empty() and pivot.distance_to(impact) <= travel
	if muzzle_blocked:
		travel = maxf(0.0, pivot.distance_to(impact) - MUZZLE_CLEARANCE)
	var muzzle_origin := pivot + direction * travel
	var aligned_soil: bool = soil_pick and terrain.get("cell") == world.cell_at(target)
	var blocked := muzzle_blocked or (not terrain.is_empty() and not aligned_soil and direction.dot(target - impact) > MUZZLE_CLEARANCE)
	return {
		"weapon": weapon, "target": target, "pivot": pivot, "origin": pivot, "muzzle_origin": muzzle_origin,
		"direction": direction,
		"end": end, "range_m": range_m, "impact": impact, "travel": travel, "near_pivot": near_pivot, "terrain": terrain,
		"kind": terrain.get("kind", "miss"), "blocked": blocked, "muzzle_blocked": muzzle_blocked,
	}


func fire_ray(shot: Dictionary, rule: Dictionary, run: Dictionary, legacy: bool = false) -> void:
	var from: Vector3 = shot["origin"]
	forces.hear_player_shot(shot["muzzle_origin"])
	var candidates: Array[Dictionary] = forces.nearby(shot["pivot"], float(rule["range"]) + 0.55)
	if int(rule.get("pellets", 1)) <= 1:
		_find_player_contact(shot, candidates)
		_apply_player_contact(shot, rule, run, 1)
		_draw_player_ray(shot)
	else:
		_fire_pellet_fan(shot, rule, run, candidates, legacy)
	player_shot_resolved.emit(shot)
	shot_fired.emit(from, shot["impact"])


func _find_player_contact(shot: Dictionary, candidates: Array[Dictionary]) -> void:
	var from: Vector3 = shot["origin"]
	var to: Vector3 = shot["end"]
	var terrain: Dictionary = shot["terrain"]
	var fraction := float(terrain.get("fraction", INF))
	var target := ""
	for unit: Dictionary in candidates:
		if not player_can_hit_body(unit):
			continue
		var touch := _player_body_contact(from, to, unit).x
		if touch < fraction or (touch == fraction and not target.is_empty() and String(unit["id"]) < target):
			fraction = touch
			target = unit["id"]
	if forces.camp_alive():
		var touch := Rules.body_contact(from, to, forces.camp_point(), 0.50)
		if touch < fraction:
			fraction = touch
			target = "camp"
	fraction = minf(fraction, 1.0)
	var impact := from.lerp(to, fraction)
	shot["impact"] = impact
	shot["contact_fraction"] = fraction
	shot["hit_id"] = target
	shot["blocked"] = shot["blocked"] and target.is_empty()
	shot["impact_cue"] = ""
	shot["contact_id"] = target
	shot["contact_damage"] = 0.0
	shot["hard_blocker"] = false
	shot["contact_feedback"] = not target.is_empty() or not terrain.is_empty()
	var object_visible := false
	if target == "camp":
		object_visible = world.is_cell_visible(forces.camp["cell"])
	elif not target.is_empty():
		object_visible = world.is_position_visible(forces.units[target]["position"])
	elif not terrain.is_empty():
		var cell: Vector2i = terrain["cell"]
		object_visible = world.is_cell_visible(cell)
		shot["contact_id"] = terrain.get("building_id", "")
		if terrain["kind"] == "soil":
			shot["contact_id"] = world.furniture_at(cell).get("id", "")
		shot["hard_blocker"] = terrain["kind"] in ["rock", "building"]
	shot["contact_visible"] = object_visible and world.is_position_visible(impact)
	shot["hit_visible"] = shot["contact_visible"] and not target.is_empty()


func _apply_player_contact(shot: Dictionary, rule: Dictionary, run: Dictionary, pellet_hits: int) -> void:
	var pivot: Vector3 = shot["pivot"]
	var terrain: Dictionary = shot["terrain"]
	var impact: Vector3 = shot["impact"]
	var target: String = shot["hit_id"]
	var impact_cue := ""
	var usually_visible := bool(shot["contact_visible"])
	shot["one_shot_replaces_impact"] = false
	if target == "camp":
		var hp := float(forces.camp["hp"])
		forces.damage_camp(float(rule["damage"]) * pellet_hits, pivot, run, "player", "", usually_visible)
		shot["contact_hp_before"] = hp
		shot["contact_hp_remaining"] = float(forces.camp["hp"])
		shot["contact_damage"] = maxf(0.0, hp - float(shot["contact_hp_remaining"]))
		shot["kind"] = "camp"
		if shot["contact_damage"] > 0.0:
			impact_cue = "camp"
	elif not target.is_empty():
		var enemy: Dictionary = forces.units.get(target, {})
		var damage := float(rule["damage"]) * pellet_hits
		var hp := float(enemy.get("hp", 0.0))
		var taken := minf(hp, damage)
		forces.damage_enemy(target, damage, "player", pivot, run, "", usually_visible)
		shot["contact_hp_before"] = hp
		shot["contact_hp_remaining"] = float(enemy.get("hp", 0.0))
		shot["contact_damage"] = taken
		shot["kind"] = "enemy"
		shot["killed"] = not forces.units.has(target)
		shot["one_shot_replaces_impact"] = shot["killed"]
		if taken > 0.0:
			impact_cue = "kill" if shot["killed"] else "body_hit"
			if impact_cue == "body_hit":
				shot["impact_audio_variant"] = ShotFeel.enemy_audio(taken, String(enemy.get("kind", "")))
	elif terrain.get("kind") == "soil":
		var cell: Vector2i = terrain["cell"]
		var soil := float(rule["soil"]) + level(run, "mining") + structures.mining_support(cell, pivot)
		var hp: float = world.soil_hp(cell)
		var result := damage_soil(cell, soil, "player", run, true)
		shot["soil_damaged"] = result.get("ok", false)
		shot["soil_destroyed"] = result.get("destroyed", false)
		shot["one_shot_replaces_impact"] = result.get("wood_one_shot", false)
		shot["contact_damage"] = maxf(0.0, hp - float(result["hp"])) if shot["soil_damaged"] else 0.0
		shot["hard_blocker"] = result.get("reason") == "tower_foundation"
		if shot["soil_damaged"]:
			shot["contact_hp_before"] = hp
			shot["contact_hp_remaining"] = float(result["hp"])
			impact_cue = "soil_break" if shot["soil_destroyed"] else "soil"
		elif shot["hard_blocker"]:
			impact_cue = "wall"
	elif not terrain.is_empty():
		if terrain["kind"] == "rock":
			impact_cue = "rock"
		elif terrain["kind"] == "building":
			impact_cue = "wall"
		elif terrain["kind"] in ["ground", "water"]:
			impact_cue = "ground"
	shot["impact_cue"] = impact_cue


func _fire_pellet_fan(shot: Dictionary, rule: Dictionary, run: Dictionary,
		candidates: Array[Dictionary], legacy: bool) -> void:
	var count := int(rule["pellets"])
	var half_angle := deg_to_rad(float(rule["spread_degrees"]) * 0.5)
	var midpoint := float(count - 1) * 0.5
	var first_sample := (count - 1) >> 1
	var pivot: Vector3 = shot["pivot"]
	var center_direction: Vector3 = shot["direction"]
	var distance := pivot.distance_to(shot["target"])
	var rays: Array[Dictionary] = []
	shot["pellet_count"] = count
	for index in count:
		# Visit the middle first, then alternate outwards through the evenly spaced fan.
		var step := (index + 1) >> 1
		var sample := first_sample + (step if index % 2 == 1 else -step)
		var offset := half_angle * (float(sample) - midpoint) / midpoint
		var ray := shot
		if index > 0 or not is_zero_approx(offset):
			var direction := center_direction.rotated(Vector3.UP, offset)
			ray = _trace_player_shot(pivot, pivot + direction * distance, direction, shot["weapon"],
				false, shot["near_pivot"], legacy)
			if index == 0:
				shot.merge(ray, true)
				ray = shot
		ray["tick"] = shot["tick"]
		ray["pellet_index"] = index
		rays.append(ray)

	var groups := {}
	for ray: Dictionary in rays:
		_find_player_contact(ray, candidates)
		var target: String = ray["hit_id"]
		var terrain: Dictionary = ray["terrain"]
		if not target.is_empty():
			ray["kind"] = "camp" if target == "camp" else "enemy"
		var group: Variant = _pellet_contact_group(target, terrain)
		if group == null:
			_apply_player_contact(ray, rule, run, 1)
		elif groups.has(group):
			groups[group]["hits"] += 1
		else:
			groups[group] = {"ray": ray, "hits": 1}

	# All rays have fixed first contacts before one pellet can kill a body or open a path.
	# Enemy hits stack. Each furniture object takes one base hit and one mining bonus.
	for contact: Dictionary in groups.values():
		_apply_player_contact(contact["ray"], rule, run, contact["hits"])

	var cue := ""
	var audio_variant := ""
	var replaces_impact := false
	var contacts: Array[Dictionary] = []
	for ray: Dictionary in rays:
		var ray_cue: String = ray["impact_cue"]
		if _impact_priority(ray_cue) > _impact_priority(cue):
			cue = ray_cue
			audio_variant = String(ray.get("impact_audio_variant", ""))
			replaces_impact = bool(ray.get("one_shot_replaces_impact", false))
		_draw_player_ray(ray)
		contacts.append({"id": ray["contact_id"], "kind": ray["kind"], "impact": Rules.write_position(ray["impact"]),
			"fraction": ray["contact_fraction"], "damage": ray["contact_damage"], "hard_blocker": ray["hard_blocker"],
			"visible": ray["contact_visible"]})
	shot["pellet_contacts"] = contacts
	shot["feedback_cue"] = cue
	shot["impact_audio_variant"] = audio_variant
	shot["one_shot_replaces_impact"] = replaces_impact


func _pellet_contact_group(target: String, terrain: Dictionary) -> Variant:
	if not target.is_empty():
		return target
	if terrain.get("kind") == "soil":
		var cell: Vector2i = terrain["cell"]
		var furniture: Dictionary = world.furniture_at(cell)
		return furniture["id"] if furniture.has("id") else cell
	return null


static func _impact_priority(cue: String) -> int:
	match cue:
		"kill": return 6
		"soil_break": return 5
		"body_hit": return 4
		"camp": return 3
		"rock", "wall": return 2
		"soil", "ground": return 1
	return 0


func _draw_player_ray(shot: Dictionary) -> void:
	shot["impact_usec"] = Time.get_ticks_usec()
	shot["speech_origin"] = Art.speech_origin(shot["pivot"], shot["direction"])
	visuals.shot(shot)
	shot["visuals_usec"] = Time.get_ticks_usec()


func soil_shot_preview(cell: Vector2i, run: Dictionary) -> Dictionary:
	if not world.inside(cell) or world.cell_kind(cell) != "soil":
		return {}
	var weapon := weapon_data(run)
	var hp: float = world.soil_hp(cell)
	var damage := float(Rules.WEAPONS[weapon["id"]]["soil"]) + level(run, "mining") + structures.mining_support(cell, player_point(run) + Vector3.UP * Art.PLAYER_BORE_HEIGHT)
	return {"hp": hp, "damage": damage, "shots": ceili(hp / damage)}


func damage_soil(cell: Vector2i, amount: float, source: String, run: Dictionary, from_player_shot := false) -> Dictionary:
	var player_source := source in ["player", "explosive"]
	var danger: int = int(world.soil_grade(cell)) if player_source else 0
	var previous_hp: float = world.soil_hp(cell) if profile_timing else 0.0
	var wood_origin := _wood_break_origin(cell) if player_source else Vector3.INF
	var result: Dictionary = world.dig(cell, amount, source)
	if not result.get("ok", false):
		return result
	record_metric("soil_hits")
	var point: Vector3 = result.get("impact", world.center(cell))
	var destroyed := bool(result.get("destroyed", false))
	if profile_timing:
		record_metric(source + "_soil_hits")
		record_metric(source + "_soil_damage", previous_hp - float(result.hp))
		record_first_metric_tick(source + "_first_soil_hit_tick")
		if destroyed:
			record_metric(source + "_soil_destroyed")
			record_first_metric_tick(source + "_first_soil_destroyed_tick")
	if destroyed:
		record_metric("soil_destroyed")
		if wood_origin.is_finite():
			result["wood_one_shot"] = true
			player_wood_broken.emit(wood_origin)
		if not from_player_shot:
			visuals.soil_feedback(cell, point + Vector3.UP * 0.12, tick, true, not wood_origin.is_finite())
		structures.invalidate_terrain()
		if player_source:
			credit(run, float(result.get("reward", 0)) + level(run, "mining_reward"), "mining")
			if roll_drop() < 0.035:
				var footprint: Array = result.get("cells", [cell])
				var anchor: Vector2i = footprint[0]
				drop_fragment(run, point, "form.blueprint", "soil.%d.%d" % [anchor.x, anchor.y], danger)
	elif source == "player" and not from_player_shot:
		visuals.soil_feedback(cell, point + Vector3.UP * 0.4, tick, false)
	if source == "player":
		player_soil_hit.emit(cell, destroyed)
	return result


func _wood_break_origin(cell: Vector2i) -> Vector3:
	var furniture: Dictionary = world.furniture_at(cell)
	var kind: String = furniture.get("kind", "")
	if not kind.begins_with("table_") and not kind.begins_with("desk_"):
		return Vector3.INF
	var footprint: Array = furniture["cells"]
	if footprint.size() == 1:
		return world.tower_support_point(cell)
	var center := Vector3.ZERO
	for member: Vector2i in footprint:
		center += world.center(member)
	return center / float(footprint.size()) + Vector3.UP * float(furniture["surface_height"])


func damage_player(amount: float, origin: Vector3, run: Dictionary, cause: String) -> void:
	var previous := int(run.get("hit_tick", -1))
	var previous_hp := float(run.get("hp", 0.0))
	if amount <= 0.0 or previous_hp <= 0.0 or (previous >= 0 and tick - previous < Rules.HIT_GRACE):
		return
	run["hit_tick"] = tick
	run["hp"] = maxf(0.0, previous_hp - amount)
	if float(run["hp"]) < previous_hp:
		player_damaged.emit(float(run["hp"]))
	run["last_damage_source"] = cause
	if cause == "demon":
		record_metric("demon_hit_player_or_building")
	if float(run["hp"]) <= 3.0:
		alert(run, "player_low", origin, OfficeText.line("生命濒危"))
	visuals.damage_text(player_point(run) + Vector3.UP * 0.50, amount, tick,
		visuals.float_style_color("player"), 0.0, "player")


func damage_structure(id: String, amount: float, run: Dictionary, cause: String = "", origin := Vector3.INF) -> void:
	if profile_timing and amount > 0.0 and structures.by_id.get(id, {}).get("kind") == "wall":
		record_first_metric_tick("first_wall_hit_tick")
	structures.damage(id, amount, run, cause, origin)


func consume_explosive(cell: Vector2i, id: String, run: Dictionary) -> Dictionary:
	if not growth.item_available(run, id) or growth.get_item(run, id).get("content_id") != "item.explosive":
		return Rules.result(false, OfficeText.line("背包里没有炸药，可到基地制造"))
	var toss := throw_explosive(cell, run)
	if toss["ok"]:
		growth.consume(run, id)
	return toss


func bag_explosive_id(run: Dictionary) -> String:
	for item: Dictionary in run.get("items", {}).values():
		if item.get("content_id") == "item.explosive" and item.get("location") == "bag":
			return String(item["id"])
	return ""


func throw_explosive(cell: Vector2i, run: Dictionary) -> Dictionary:
	var result := blast_payload(cell, run)
	if not result["ok"]:
		return result
	var payload: Dictionary = result["job"]
	payload["id"] = next_id("blast")
	jobs.append(payload)
	visuals.pulse(payload["to"], float(Rules.BLAST["radius"]), Color("f5bc61"), tick, int(Rules.BLAST["flight"]))
	return {"ok": true, "message": OfficeText.line("炸药已投掷"), "id": payload["id"]}


func explosive_preview(cell: Vector2i, run: Dictionary) -> Dictionary:
	if bag_explosive_id(run).is_empty():
		return Rules.result(false, OfficeText.line("背包里没有炸药，可到基地制造"))
	var result := blast_payload(cell, run)
	if not result["ok"]:
		return result
	var job: Dictionary = result["job"]
	var previous: Vector3 = job["from"]
	var path := PackedVector3Array([previous])
	for time: int in range(int(job["start"]) + 1, int(job["until"]) + 1):
		var next := projectile_position(job, time)
		var contact: Vector3 = world.trace_observed_position(previous, next)
		previous = contact if contact.is_finite() else next
		path.append(previous)
		if contact.is_finite():
			break
	return {"ok": true, "path": path, "impact": previous, "radius": float(Rules.BLAST["radius"])}


func blast_payload(cell: Vector2i, run: Dictionary) -> Dictionary:
	if float(run.get("hp", 0.0)) <= 0.0:
		return Rules.result(false, OfficeText.line("本次战斗已经结束"))
	if not world.inside(cell) or not world.is_explored(cell):
		return Rules.result(false, OfficeText.line("投掷落点必须已经探索"))
	var from := player_point(run) + Vector3.UP * 0.49
	var target: Vector3 = world.observed_surface_center(cell) + Vector3.UP * 0.11
	if Rules.planar_distance(from, target) > float(Rules.BLAST["range"]) or absf(from.y - target.y) > 1.9:
		return Rules.result(false, OfficeText.line("落点超出炸药的五格投掷范围"))
	if world.cell_kind(cell) == "water":
		return Rules.result(false, OfficeText.line("请选择有地面支撑的落点"))
	return {"ok": true, "job": {"kind": "blast", "from": from, "to": target, "start": tick,
		"until": tick + int(Rules.BLAST["flight"]), "last": from}}


func launch_ranged(from: Vector3, aim: Vector3, target: String, damage: float, shooter: String) -> void:
	var span := from.distance_to(aim)
	var duration := maxi(10, ceili(span * 100.0 / Rules.RANGED_SPEED))
	jobs.append({"id": next_id("bolt"), "kind": "bolt", "from": from, "to": aim, "damage": damage, "target": target,
		"source": shooter, "start": tick, "until": tick + duration, "last": from})


func projectile_position(projectile: Dictionary, time: int) -> Vector3:
	var from: Vector3 = projectile["from"]
	var to: Vector3 = projectile["to"]
	var fraction := clampf(float(time - int(projectile["start"])) / maxf(1.0, float(projectile["until"] - projectile["start"])), 0.0, 1.0)
	var position := from.lerp(to, fraction)
	if projectile["kind"] == "blast":
		position.y += 4.0 * float(Rules.BLAST["height"]) * fraction * (1.0 - fraction)
	return position


func blast_segment(job: Dictionary, previous: Vector3, time: int) -> Dictionary:
	var point := projectile_position(job, time)
	var block: Dictionary = world.trace_ray(previous, point)
	return {"position": block.get("position", point), "landed": not block.is_empty() or time >= int(job["until"])}


func step_jobs(run: Dictionary) -> void:
	for index: int in range(jobs.size() - 1, -1, -1):
		var job := jobs[index]
		var previous: Vector3 = job["last"]
		if job["kind"] == "blast":
			var sample := blast_segment(job, previous, tick)
			if sample["landed"]:
				resolve_blast(sample["position"], run)
				jobs.remove_at(index)
			else:
				job["last"] = sample["position"]
			continue
		var aim := projectile_position(job, tick)
		var block: Dictionary = world.trace_hostile_ray(previous, aim)
		var collision := float(block.get("fraction", INF))
		var finished := tick >= int(job["until"])
		if resolve_bolt(job, previous, aim, block, finished, run) or finished or collision < INF:
			jobs.remove_at(index)
			continue
		job["last"] = aim


func resolve_blast(point: Vector3, run: Dictionary) -> void:
	var radius := float(Rules.BLAST["radius"])
	visuals.pulse(point, radius, Rules.IMPACT_TINT, tick, 28)
	var center: Vector2i = world.cell_at(point)
	var damaged_furniture := {}
	for z: int in range(-2, 3):
		for x: int in range(-2, 3):
			var cell := center + Vector2i(x, z)
			if not world.inside(cell) or world.cell_kind(cell) != "soil":
				continue
			var target: Vector3 = world.center(cell)
			var closest := Vector3(clampf(point.x, target.x - 0.43, target.x + 0.43), target.y + 0.38, clampf(point.z, target.z - 0.43, target.z + 0.43))
			if point.distance_to(closest) <= radius and structures.reaches_soil(point, cell):
				var furniture: Dictionary = world.furniture_at(cell)
				var id: int = furniture.get("id", -1)
				if id >= 0 and damaged_furniture.has(id):
					continue
				var result := damage_soil(cell, float(Rules.BLAST["soil_damage"]), "explosive", run)
				if id >= 0 and result.get("ok", false):
					damaged_furniture[id] = true
	for enemy: Dictionary in forces.nearby(point, radius + 0.35):
		var body: Vector3 = forces.aim_position(enemy)
		if point.distance_to(body) <= radius and world.clear_ray(point, body):
			forces.damage_enemy(String(enemy["id"]), float(Rules.BLAST["enemy_damage"]), "explosive", point, run)
	if forces.camp_alive() and point.distance_to(forces.camp_point()) <= radius and world.clear_ray(point, forces.camp_point()):
		forces.damage_camp(float(Rules.BLAST["enemy_damage"]), point, run, "explosive")


func resolve_bolt(job: Dictionary, previous: Vector3, aim: Vector3, block: Dictionary, finished: bool, run: Dictionary) -> bool:
	var id: String = job["target"]
	var damage := float(job["damage"])
	var limit := float(block.get("fraction", INF))
	var body := player_point(run) + Vector3.UP * 0.43
	if id == "player":
		var t := Rules.body_contact(previous, aim, body, Rules.PLAYER_RADIUS + 0.05)
		if t < limit:
			var before := float(run.hp)
			damage_player(damage, job["from"], run, "ranged")
			record_metric("enemy_bolt_hit_player" if float(run.hp) < before else "enemy_bolt_contact_protected")
			return true
		if not block.is_empty():
			record_metric("enemy_bolt_blocked")
		elif finished:
			record_metric("enemy_bolt_missed")
		return false
	var target: Dictionary = structures.by_id.get(id, {})
	if not target.is_empty():
		var trace_cell: Vector2i = block.get("cell", Rules.NO_CELL)
		var contact: bool = block.get("kind") == "building" and world.building_at(trace_cell) == id
		if (finished and block.is_empty()) or contact:
			damage_structure(id, damage, run, "", job["from"])
			return true
	var enemy: Dictionary = forces.units.get(id, {})
	if not enemy.is_empty():
		var t := Rules.body_contact(previous, aim, forces.aim_position(enemy), float(Rules.ENEMIES[enemy["kind"]]["radius"]) + 0.05)
		if t < limit:
			forces.damage_enemy(id, damage, "enemy", job["from"], run)
			return true
	return false


func discard_deployed_item(run: Dictionary, id: String) -> void:
	var items: Dictionary = run.get("items", {})
	if items.get(id, {}).get("location") == "deployed":
		items.erase(id)


func drop_card(run: Dictionary, card: Dictionary) -> void:
	if not run.has("combat_drops"):
		run["combat_drops"] = []
	run["combat_drops"].append(card)


func drop_location(cell: Vector2i, preferred: Vector3 = Rules.DEFAULT_POSE) -> Vector3:
	if world.floor_support(cell) == "ground" and world.is_walkable(cell):
		return world.center(cell)
	if preferred != Rules.DEFAULT_POSE and world.can_reach_near(preferred, cell):
		return preferred
	for shift: Vector2i in Rules.DIRECTIONS:
		var near := cell + shift
		if world.is_walkable(near) and world.same_platform(cell, near):
			return world.center(near)
	return world.surface_center(cell)


func roll_drop() -> float:
	drop_rng = (1664525 * drop_rng + 1013904223) & 0xffffffff
	return float(drop_rng) / 4294967296.0


func drop_fragment(run: Dictionary, position: Vector3, kind: String, source: String, danger: int = 1) -> void:
	if kind == "boss.reward":
		drop_boss_reward(run, position, source)
		return
	var forms := Content.FORMS.keys()
	var selection := mini(forms.size() - 1, floori(roll_drop() * forms.size()))
	var form: String = forms[selection]
	drop_card(run, {"kind": "blueprint", "content_id": form, "source_id": "%s.combat.%s.0" % [run.get("map_instance_id", "map.local"), source],
		"position": Rules.write_position(position), "rarity": Content.reward_rarity(form, danger)})


func drop_boss_reward(run: Dictionary, position: Vector3, source: String) -> void:
	var site_id := String(forces.boss_site.get("id", "red.siege"))
	var rewards: Array = forces.boss_site.get("reward_ids", []).duplicate()
	rewards.append("item.title.warden")
	var first_component := rewards.size()
	rewards.append_array(Content.component_rewards_for_site(site_id))
	for index: int in rewards.size():
		var id: String = rewards[index]
		var kind := "title" if id == "item.title.warden" else Content.kind_for(id)
		if kind.is_empty():
			continue
		var reward := {"kind": kind, "content_id": id, "source_id": "%s.combat.%s.%d" % [run.get("map_instance_id", "map.local"), source, index],
			"position": Rules.write_position(position + Vector3(float(index) * 0.11, 0.0, 0.0)), "rarity": Content.reward_rarity(id, 4)}
		if index >= first_component:
			reward["requires_unarchived_part"] = true
		drop_card(run, reward)
	if not run.has("consumed_sites"):
		run["consumed_sites"] = {}
	run["consumed_sites"][site_id] = true
	world.set_poi_consumed(site_id, true)
	run["warden_defeated"] = true


func register_reveal(area: Dictionary) -> void:
	if world.has_method("reveal_area"):
		world.reveal_area(area["center"], float(area["radius"]), int(area["until"]))
	visuals.pulse(area["center"], float(area["radius"]), Color("d7bb66"), tick, maxi(1, int(area["until"]) - tick))


func reduce_flash() -> bool:
	return bool(options.get("low_flash", false))


## 累加一次镜头震动。amount 为 0..1 的创伤值。
##
## 由主场景连接 shake_requested 信号转接到创伤值累加器。
## 没有连接时（例如单元测试）不产生任何效果。
func add_shake(amount: float) -> void:
	if amount <= 0.0:
		return
	shake_requested.emit(amount)


func float_density() -> int:
	return int(options.get("float_density", 12))


func float_font() -> int:
	return int(options.get("float_font", 27))


func snapshot() -> Dictionary:
	return pack(snapshot_data())


func snapshot_data() -> Dictionary:
	var version := SaveState.LEGACY_VERSION
	if structures.has_directional_doors():
		version = SaveState.DIRECTIONAL_DOOR_VERSION
	elif structures.has_extended_walls():
		version = SaveState.EXTENDED_WALL_VERSION
	return {"version": version, "serial": serial, "tick": tick, "drop_rng": drop_rng,
		"structures": structures.state(), "forces": forces.state(), "jobs": jobs, "fallback_weapons": fallback_weapons}


static func validate_snapshot(encoded: Variant) -> bool:
	return SaveState.validate(encoded)


func restore(encoded: Dictionary) -> bool:
	if not validate_snapshot(encoded):
		return false
	var state: Dictionary = unpack(encoded)
	if not compatible_with_world(state):
		return false
	var previous_structures := structures.state().duplicate(true)
	var previous_tick := tick
	world.clear_building(forces.camp["cell"], "camp")
	structures.restore(state["structures"])
	tick = int(state.get("tick", run_ref.get("tick", 0)))
	if not forces.restore(state["forces"]):
		tick = previous_tick
		structures.restore(previous_structures)
		forces.register_camp()
		return false
	serial = int(state.get("serial", 0))
	drop_rng = int(state.get("drop_rng", drop_rng))
	jobs.assign(state.get("jobs", []))
	fallback_weapons = state.get("fallback_weapons", {})
	visuals.restore_telegraphs(forces.units)
	return true


func compatible_with_world(data: Dictionary) -> bool:
	var camp: Dictionary = data["forces"]["camp"]
	if camp["cell"] != world.cell_at(world.camp_position()) or int(data["tick"]) != int(run_ref.get("tick", data["tick"])):
		return false
	if not (camp["position"] as Vector3).is_equal_approx(world.camp_position()):
		return false
	for building: Dictionary in data["structures"]["buildings"]:
		var cells: Array[Vector2i] = structures.cells_for(building)
		if building.has("door_axis") and world.recipe_version() < FieldWorld.Layout.OFFICE_SINGLE_DESK_RECIPE_VERSION:
			return false
		if cells.size() > 1 and (world.recipe_version() < 5 or not world.same_platform(cells[0], cells[1])):
			return false
		for cell: Vector2i in cells:
			var support: String = world.floor_support(cell)
			if support not in ["ground", "soil"] or (building["kind"] != "tower" and support != "ground") or (camp["phase"] != "destroyed" and cell == camp["cell"]):
				return false
			if world.is_landing_core(cell):
				return false
	for module: Dictionary in data["structures"]["modules"]:
		if String(world.floor_support(module["cell"])) not in ["ground", "soil"] or world.is_landing_core(module["cell"]):
			return false
	return true


static func pack(value: Variant) -> Variant:
	if value is Vector2i:
		return {"@cell": [value.x, value.y]}
	if value is Vector3:
		return {"@position": Rules.write_position(value)}
	if value is Dictionary:
		var mapped := {}
		for key: Variant in value:
			var storage_key := "@cell/%d/%d" % [key.x, key.y] if key is Vector2i else String(key)
			if storage_key == "muzzles":
				continue
			mapped[storage_key] = pack(value[key])
		return mapped
	if value is Array:
		var result: Array = []
		for entry: Variant in value:
			result.append(pack(entry))
		return result
	return value


func unpack(value: Variant) -> Variant:
	if value is Dictionary:
		if value.has("@cell"):
			return Rules.read_cell(value["@cell"])
		if value.has("@position"):
			return Rules.read_position(value["@position"])
		var result := {}
		for key: String in value:
			var decoded: Variant = key
			if key.begins_with("@cell/"):
				decoded = Vector2i(int(key.get_slice("/", 1)), int(key.get_slice("/", 2)))
			result[decoded] = unpack(value[key])
		return result
	if value is Array:
		var result: Array = []
		for entry: Variant in value:
			result.append(unpack(entry))
		return result
	return value
