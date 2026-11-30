extends Node3D

const Rules := preload("res://scripts/combat/combat_rules.gd")
const CombatWorld := preload("res://scripts/world/world.gd")
const CombatForces := preload("res://scripts/actors/forces.gd")
const CombatStructures := preload("res://scripts/combat/structures.gd")
const ENEMY_COLORS := {"soldier": Color("cd7665"), "medium": Color("dc9459"), "heavy": Color("ed6152"),
	"ranged": Color("dc6baa"), "sapper": Color("caa967"), "boss": Color("d45438"), "demon": Color("aa69dd")}
const TOWER_COLORS := {"form.basic": Color("76b8b3"), "form.shotgun": Color("cf9064"), "form.extractor": Color("d9ae64"),
	"form.lookout": Color("9cad71"), "form.gatling": Color("9bd2d5"), "form.sniper": Color("927bb2")}
const ELEMENT_COLORS := {"gold": Color("e9b958"), "wood": Color("79c889"), "water": Color("55c9df"), "fire": Color("e87d5b"), "earth": Color("a88766")}
const MAX_FX := 72
const MAX_TEXT := 18
const MAX_FX_SIZE := 0.38
const SLEEP_TINT := Color("776450")
const STATUS_SLEEP := Color("8d9ba8")
const STATUS_WINDUP := Color("ffc36e")
const STATUS_ANGER := Color("ff8c4c")
const STATUS_FRENZY := Color("df6390")
const STATUS_FIRE := Color("e8834c")
const STATUS_SLOW := Color("79d5df")
const STATUS_FEAR := Color("87c8ae")
const STATUS_CARRY := Color("f7d393")
const HEALTH_TINT := Color("e9a55b")
const HIGHLAND_TINT := Color("b8d3e0")


class EnemyAppearance:
	var mesh: MultiMesh
	var basis: Basis
	var ring_basis: Basis
	var offset: Vector3
	var tint: Color
	var windup_tint: Color
	var windup_ticks: float
	var raised_windup: bool
	var origins := PackedVector3Array()
	var colors := PackedColorArray()
	var count := 0
	var previous_count := 0


class BuildingView:
	var structure: Dictionary
	var position: Vector3

	func _init(building: Dictionary, location: Vector3) -> void:
		structure = building
		position = location


var game
var world: CombatWorld
var forces: CombatForces
var structures: CombatStructures
var enemy_appearances: Dictionary = {}
var appearance_list: Array[EnemyAppearance] = []
var sleeping_windup_tint := SLEEP_TINT.lightened(0.27)
var actor_mask := PackedByteArray()
var previous_visible_cells := PackedInt32Array()
var actor_visibility := -1
var ring_transforms: Array[Transform3D] = []
var ring_colors := PackedColorArray()
var previous_ring_count := 0
var building_views: Array[BuildingView] = []
var camp_visible := false
var building_visibility := -1
var building_terrain := -1
var nodes: Dictionary = {}
var materials: Dictionary = {}
var floaters: Dictionary = {}
var effects: Array[Dictionary] = []
var projectiles: Dictionary = {}
var effect_pool: Array[MeshInstance3D] = []
var label_pool: Array[Label3D] = []
var box: BoxMesh
var ring: TorusMesh
var state_mesh: MultiMeshInstance3D
var last_tick := -1
var last_visibility := -1
var restore_marks: Array[Dictionary] = []


func setup(owner) -> void:
	game = owner
	world = owner.world
	forces = owner.forces
	structures = owner.structures
	actor_mask.resize(world.width * world.height)
	ring_transforms.resize(Rules.LIVING_LIMIT)
	ring_colors.resize(Rules.LIVING_LIMIT)
	box = BoxMesh.new()
	ring = TorusMesh.new()
	ring.inner_radius = 0.455
	ring.outer_radius = 0.5
	ring.rings = 18
	ring.ring_segments = 5
	for role: String in ENEMY_COLORS:
		var shape: PrimitiveMesh
		match role:
			"soldier", "boss":
				var capsule := CapsuleMesh.new()
				capsule.radius = 0.5
				capsule.height = 1.5
				capsule.radial_segments = 8
				capsule.rings = 3
				shape = capsule
			"heavy", "sapper": shape = box
			"medium", "ranged", "demon":
				var cone := CylinderMesh.new()
				cone.top_radius = 0.08 if role == "demon" else (0.4 if role == "medium" else 0.26)
				cone.bottom_radius = 0.5
				cone.height = 1.0
				cone.radial_segments = 6 if role == "medium" else 4
				shape = cone
		var appearance := EnemyAppearance.new()
		appearance.mesh = make_batch(shape).multimesh
		var spec: Dictionary = Rules.ENEMIES[role]
		var radius := float(spec["radius"])
		var height := float(spec["height"])
		var scale := Vector3(radius * 2.17, height, radius * 2.17)
		if role in ["soldier", "boss"]:
			scale.y /= 1.5
		var orientation := PI / 4.0 if role in ["heavy", "sapper", "ranged", "demon"] else 0.0
		var size := radius * 2.7 + 0.14
		appearance.basis = Basis(Vector3.UP, orientation).scaled(scale)
		appearance.ring_basis = Basis.from_scale(Vector3(size, 0.17, size))
		appearance.offset = Vector3.UP * height * 0.50
		appearance.tint = ENEMY_COLORS[role]
		appearance.windup_tint = appearance.tint.lightened(0.27)
		appearance.windup_ticks = float(spec["windup"])
		appearance.raised_windup = role not in ["boss", "demon"]
		appearance.colors.resize(Rules.LIVING_LIMIT)
		appearance.origins.resize(Rules.LIVING_LIMIT)
		enemy_appearances[role] = appearance
		appearance_list.append(appearance)
	state_mesh = make_batch(ring)


func make_batch(shape: Mesh) -> MultiMeshInstance3D:
	var mesh := MultiMesh.new()
	mesh.transform_format = MultiMesh.TRANSFORM_3D
	mesh.use_colors = true
	mesh.mesh = shape
	mesh.instance_count = Rules.LIVING_LIMIT
	mesh.visible_instance_count = 0
	var group := MultiMeshInstance3D.new()
	group.name = "CombatBatch"
	group.multimesh = mesh
	group.material_override = material(Color.WHITE, true)
	group.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(group)
	return group


func prepare_effects() -> void:
	# The first volley can require several tracers and damage labels in the
	# same frame. Reuse their actual meshes, font and material paths on entry.
	for index: int in 12:
		var node := new_effect()
		node.hide()
		effect_pool.append(node)
	var preview := SubViewport.new()
	preview.size = Vector2i(208, 64)
	preview.own_world_3d = true
	preview.render_target_update_mode = SubViewport.UPDATE_ONCE
	add_child(preview)
	var camera := Camera3D.new()
	camera.projection = Camera3D.PROJECTION_ORTHOGONAL
	camera.size = 2.4
	camera.position.z = 3.0
	preview.add_child(camera)
	var glyphs := new_damage_label()
	glyphs.font_size = game.float_font()
	glyphs.text = "0123456789.-"
	preview.add_child(glyphs)
	var marker := MeshInstance3D.new()
	marker.mesh = ring
	marker.scale = Vector3.ONE * .4
	marker.rotation.x = PI * .5
	marker.position.x = 1.05
	marker.material_override = material(Rules.IMPACT_TINT)
	preview.add_child(marker)
	RenderingServer.frame_post_draw.connect(finish_effect_preparation.bind(preview, glyphs), CONNECT_ONE_SHOT)


func finish_effect_preparation(preview: SubViewport, glyphs: Label3D) -> void:
	glyphs.hide()
	glyphs.reparent(self, false)
	label_pool.append(glyphs)
	preview.queue_free()


func new_effect() -> MeshInstance3D:
	var node := MeshInstance3D.new()
	node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(node)
	game.record_metric("transient_meshes_created")
	return node


func new_damage_label() -> Label3D:
	var label := Label3D.new()
	label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	label.outline_size = 4
	label.pixel_size = 0.0095
	return label


func material(color: Color, vertex: bool = false) -> Material:
	var key := color.to_html() + str(vertex)
	if materials.has(key):
		return materials[key]
	var mat := StandardMaterial3D.new()
	mat.albedo_color = color
	mat.vertex_color_use_as_albedo = vertex
	mat.roughness = 0.83
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	materials[key] = mat
	return mat


func display_box(owner: Node3D, color: Color, position: Vector3, size: Vector3, rotation_y: float = 0.0) -> MeshInstance3D:
	var node := MeshInstance3D.new()
	node.mesh = box
	node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	node.material_override = material(color)
	owner.add_child(node)
	node.position = position
	node.scale = size
	node.rotation.y = rotation_y
	return node


func field_visible(position: Vector3) -> bool:
	if not is_instance_valid(world):
		return false
	return world.is_cell_visible(world.cell_at(position))


func _process(_delta: float) -> void:
	if not is_instance_valid(world):
		return
	var visibility := world.visibility_revision
	if last_tick == game.tick and last_visibility == visibility and restore_marks.is_empty():
		return
	last_tick = game.tick
	last_visibility = visibility
	recover_marks()
	var mark := Time.get_ticks_usec() if game.profile_timing else 0
	render_living()
	mark = game.record_phase("actors_visual_us", mark)
	render_structures()
	render_projectiles()
	advance_effects()
	game.record_phase("fx_visual_us", mark)


func render_living() -> void:
	# Actors are already indexed by their authoritative current cell. Refresh the fog
	# mask only when the world changes it while keeping the original drawing order.
	if actor_visibility != world.visibility_revision:
		for cell_index: int in previous_visible_cells:
			actor_mask[cell_index] = 0
		previous_visible_cells = world.visible_indices()
		for cell_index: int in previous_visible_cells:
			actor_mask[cell_index] = 1
		actor_visibility = world.visibility_revision
	for appearance: EnemyAppearance in appearance_list:
		appearance.count = 0
	var tick: int = game.tick
	var low_flash: bool = game.reduce_flash()
	var lookout_active := not structures.lookout_fields.is_empty()
	var world_width := world.width
	var rings := state_mesh.multimesh
	var ring_count := 0
	for unit: Dictionary in forces.units.values():
		var cell: Vector2i = unit["cell"]
		if actor_mask[cell.y * world_width + cell.x] == 0:
			continue
		var point: Vector3 = unit["position"]
		var appearance: EnemyAppearance = enemy_appearances[unit["kind"]]
		var tint := SLEEP_TINT if unit["sleeping"] else appearance.tint
		var offset := appearance.offset
		var swing: Dictionary = unit["swing"]
		if not swing.is_empty() and appearance.raised_windup:
			var cadence := float(swing["at"] - tick) / appearance.windup_ticks
			offset.y += 0.09 * maxf(0.0, 1.0 - cadence)
			if not low_flash:
				tint = sleeping_windup_tint if unit["sleeping"] else appearance.windup_tint
		var index := appearance.count
		var origin := point + offset
		if index >= appearance.previous_count or appearance.origins[index] != origin:
			appearance.mesh.set_instance_transform(index, Transform3D(appearance.basis, origin))
			appearance.origins[index] = origin
		if index >= appearance.previous_count or appearance.colors[index] != tint:
			appearance.mesh.set_instance_color(index, tint)
			appearance.colors[index] = tint
		appearance.count += 1
		var mark := status_color(unit, tick, swing, point, lookout_active)
		if mark.a > 0.01 and ring_count < Rules.LIVING_LIMIT:
			var pose := Transform3D(appearance.ring_basis, point + Vector3.UP * 0.045)
			if ring_count >= previous_ring_count or ring_transforms[ring_count] != pose:
				rings.set_instance_transform(ring_count, pose)
				ring_transforms[ring_count] = pose
			if ring_count >= previous_ring_count or ring_colors[ring_count] != mark:
				rings.set_instance_color(ring_count, mark)
				ring_colors[ring_count] = mark
			ring_count += 1
	for appearance: EnemyAppearance in appearance_list:
		if appearance.count != appearance.previous_count:
			appearance.mesh.visible_instance_count = appearance.count
			appearance.previous_count = appearance.count
	if ring_count != previous_ring_count:
		rings.visible_instance_count = ring_count
		previous_ring_count = ring_count


func status_color(unit: Dictionary, tick: int, swing: Dictionary, point: Vector3, lookout_active: bool) -> Color:
	if unit["sleeping"]: return STATUS_SLEEP
	if unit["phase"] == "charge" or not swing.is_empty(): return STATUS_WINDUP
	if unit["anger"]: return STATUS_ANGER
	if unit["boosted"]: return STATUS_FRENZY
	if int(unit["fire_until"]) >= tick: return STATUS_FIRE
	if int(unit["slow_until"]) > tick: return STATUS_SLOW
	if int(unit.get("fear_until", 0)) > tick or (lookout_active and structures.feared(point)): return STATUS_FEAR
	if unit["duty"] == "carrying": return STATUS_CARRY
	return Color.TRANSPARENT


func render_structures() -> void:
	if building_visibility != world.visibility_revision or building_terrain != world.terrain_revision:
		refresh_structure_views()
		return
	if camp_visible:
		render_camp()
	for view: BuildingView in building_views:
		render_building(view.structure, view.position)


func refresh_structure_views() -> void:
	building_visibility = world.visibility_revision
	building_terrain = world.terrain_revision
	building_views.clear()
	var shown: Dictionary = {}
	camp_visible = false
	if forces.camp_alive():
		camp_visible = world.is_cell_visible(forces.camp["cell"])
		shown["camp"] = true
		if camp_visible:
			render_camp()
		elif nodes.has("camp"):
			nodes["camp"]["node"].visible = false
	for structure: Dictionary in structures.by_id.values():
		var cell: Vector2i = structure["cell"]
		var id: String = structure["id"]
		shown[id] = true
		if not world.is_cell_visible(cell):
			if nodes.has(id):
				nodes[id]["node"].visible = false
			continue
		var location := world.surface_center(cell) if structure["support"] == "soil" else world.center(cell)
		building_views.append(BuildingView.new(structure, location))
		render_building(structure, location)
	for module: Dictionary in structures.modules.values():
		var cell: Vector2i = module["cell"]
		var id: String = module["id"]
		shown[id] = true
		if not world.is_cell_visible(cell):
			if nodes.has(id):
				nodes[id]["node"].visible = false
			continue
		var location := world.surface_center(cell) if world.cell_kind(cell) == "soil" else world.center(cell)
		update_structure(id, "module", String(module["element"]), location, 1.0, false)
	for id: String in nodes.keys():
		if not shown.has(id):
			nodes[id]["node"].queue_free()
			nodes.erase(id)


func render_camp() -> void:
	var camp := forces.camp
	update_structure("camp", "camp", "camp", camp["position"], float(camp["hp"]) / float(camp["max_hp"]), bool(camp["frenzy"]))


func render_building(structure: Dictionary, location: Vector3) -> void:
	var kind: String = structure["kind"]
	var type: String = structure["form"] if kind == "tower" else structure["door"]
	var health := float(structure["hp"]) / float(structure["max_hp"])
	update_structure(structure["id"], kind, type, location, health, bool(structure["highland"]) and float(structure["high_hp"]) > 0.0)


func update_structure(id: String, kind: String, type: String, location: Vector3, health: float, highlight: bool) -> void:
	var result: Variant = nodes.get(id)
	if result != null and (result["kind"] != kind or result["type"] != type):
		result["node"].queue_free()
		nodes.erase(id)
		result = null
	if result == null:
		result = make_structure(kind, type)
		nodes[id] = result
	var node: Node3D = result["node"]
	if node.position != location:
		node.position = location
	if not node.visible:
		node.visible = true
	if result.get("displayed_health", -1.0) == health and result.get("displayed_highlight") == highlight:
		return
	result["displayed_health"] = health
	result["displayed_highlight"] = highlight
	var bar: MeshInstance3D = result["bar"]
	bar.visible = health < 0.999 or highlight
	bar.scale.x = maxf(0.001, health * 0.55)
	bar.material_override = material(HIGHLAND_TINT if highlight else HEALTH_TINT)


func make_structure(kind: String, type: String) -> Dictionary:
	var owner := Node3D.new()
	add_child(owner)
	var height := 0.74
	match kind:
		"tower":
			var color: Color = TOWER_COLORS.get(type, TOWER_COLORS["form.basic"])
			display_box(owner, Color("385257"), Vector3(0, 0.095, 0), Vector3(0.56, 0.18, 0.56), PI / 4.0)
			display_box(owner, color, Vector3(0, 0.36, 0), Vector3(0.37, 0.43, 0.37), PI / 4.0)
			var length := 0.52 if type == "form.sniper" else (0.45 if type == "form.gatling" else 0.34)
			display_box(owner, color.lightened(0.23), Vector3(0, 0.54, -0.17), Vector3(0.13, 0.13, length))
			if type in ["form.gatling", "form.shotgun"]:
				display_box(owner, color, Vector3(0.17, 0.51, -0.16), Vector3(0.11, 0.11, length))
			if type in ["form.lookout", "form.extractor"]:
				display_box(owner, color.lightened(0.3), Vector3(0, 0.67, 0), Vector3(0.17, 0.17, 0.17), PI / 4.0)
		"wall":
			var color := Color("98a5aa") if type == "closed" else (Color("b7ad83") if type == "closing" else Color("6b948e"))
			var wall_height := 0.64 if type == "closed" else 0.10
			display_box(owner, color, Vector3.UP * wall_height * 0.5, Vector3(0.95, wall_height, 0.95))
			display_box(owner, color.lightened(0.15), Vector3.UP * wall_height, Vector3(0.88, 0.09, 0.88))
			height = wall_height + 0.13
		"base":
			display_box(owner, Color("45585d"), Vector3(0, 0.28, 0), Vector3(0.82, 0.56, 0.76))
			display_box(owner, Color("94a781"), Vector3(0, 0.56, 0), Vector3(0.88, 0.09, 0.81))
			display_box(owner, Color("cfb56e"), Vector3(0.24, 0.72, -0.19), Vector3(0.055, 0.42, 0.055))
			height = 0.99
		"camp":
			display_box(owner, Color("8b4644"), Vector3(0, 0.31, 0), Vector3(0.91, 0.62, 0.89))
			display_box(owner, Color("cf674e"), Vector3(0, 0.67, 0), Vector3(0.81, 0.22, 0.80), PI / 4.0)
			display_box(owner, Color("f3ad69"), Vector3(-0.255, 1.47, 0.0), Vector3(0.06, 1.67, 0.065))
			display_box(owner, Color("f38b62"), Rules.CAMP_FLAG_OFFSET, Rules.CAMP_FLAG_SIZE)
			height = Rules.CAMP_FLAG_OFFSET.y + Rules.CAMP_FLAG_SIZE.y * 0.5 + 0.105
		"module":
			var color: Color = ELEMENT_COLORS.get(type, Color.WHITE)
			display_box(owner, color.darkened(0.38), Vector3(0, 0.05, 0), Vector3(0.55, 0.09, 0.55), PI / 4.0)
			display_box(owner, color, Vector3(0, 0.12, 0), Vector3(0.26, 0.16, 0.26), PI / 4.0)
	var bar := display_box(owner, HEALTH_TINT, Vector3(0, height, 0), Vector3(0.55, 0.043, 0.075))
	return {"node": owner, "bar": bar, "kind": kind, "type": type}


func tracer(from: Vector3, to: Vector3, color: Color, tick: int, duration: int, width: float = 0.026) -> void:
	if from.distance_squared_to(to) < 0.00001 or effects.size() >= MAX_FX or (game.reduce_flash() and duration <= 10):
		return
	var visible := visible_span(from, to)
	if visible.size() < 2:
		return
	from = visible[0]
	to = visible[1]
	var span := to - from
	if span.length_squared() < 0.00001:
		return
	var node := take_effect(box, color)
	node.transform = Transform3D(Basis(Quaternion(Vector3.BACK, span.normalized())) * Basis.from_scale(Vector3(width, width, span.length())), (from + to) * 0.5)
	effects.append({"node": node, "until": tick + duration})


func visible_span(from: Vector3, to: Vector3) -> PackedVector3Array:
	if field_visible(from) and field_visible(to):
		return PackedVector3Array([from, to])
	var steps := maxi(2, ceili(from.distance_to(to) * 4.0))
	var first := Vector3.INF
	var last := Vector3.INF
	for index: int in range(steps + 1):
		var sample := from.lerp(to, float(index) / float(steps))
		if field_visible(sample):
			if first == Vector3.INF:
				first = sample
			last = sample
		elif first != Vector3.INF:
			break
	return PackedVector3Array() if first == Vector3.INF else PackedVector3Array([first, last])


func pulse(position: Vector3, radius: float, color: Color, tick: int, duration: int) -> void:
	if effects.size() >= MAX_FX or not field_visible(position):
		return
	var node := take_effect(ring, color)
	var size := Vector3(radius * 2.0, minf(MAX_FX_SIZE, radius * 0.45), radius * 2.0)
	node.transform = Transform3D(Basis.from_scale(size), position + Vector3.UP * 0.055)
	effects.append({"node": node, "until": tick + duration})


func take_effect(shape: Mesh, color: Color) -> MeshInstance3D:
	var node: MeshInstance3D
	if effect_pool.is_empty():
		node = new_effect()
	else:
		node = effect_pool.pop_back()
		game.record_metric("transient_meshes_reused")
	node.mesh = shape
	node.material_override = material(color)
	node.show()
	return node


func recycle_effect(node: MeshInstance3D) -> void:
	node.hide()
	if effect_pool.size() < MAX_FX:
		effect_pool.append(node)
	else:
		node.queue_free()


func damage_text(position: Vector3, amount: float, tick: int, color: Color) -> void:
	if game.float_density() <= 0 or not field_visible(position):
		return
	var cell := world.cell_at(position)
	if floaters.has(cell):
		var active: Dictionary = floaters[cell]
		active["amount"] = float(active["amount"]) + amount
		active["node"].text = formatted_damage(float(active["amount"]))
		active["until"] = tick + 35
		return
	if floaters.size() >= mini(MAX_TEXT, game.float_density()):
		return
	var label: Label3D
	if label_pool.is_empty():
		label = new_damage_label()
		add_child(label)
	else:
		label = label_pool.pop_back()
	label.font_size = game.float_font()
	label.modulate = color
	label.text = formatted_damage(amount)
	label.position = position + Vector3.UP * 0.22
	label.show()
	floaters[cell] = {"node": label, "amount": amount, "from": position, "start": tick, "until": tick + 36}


func formatted_damage(amount: float) -> String:
	return str(roundi(amount)) if is_equal_approx(amount, float(roundi(amount))) else "%.1f" % amount


func restore_telegraphs(units: Dictionary) -> void:
	for unit: Dictionary in units.values():
		var swing: Dictionary = unit["swing"]
		if swing.get("kind") not in ["major", "ranged", "soil"] and not (swing.get("kind") == "structure" and unit["kind"] == "heavy"):
			continue
		var role: String = unit["kind"]
		var color := Color("d780f0") if role == "demon" else Color("fa8867")
		var origin: Vector3 = unit["position"]
		restore_marks.append({"origin": origin + Vector3.UP * 0.19, "point": swing["point"], "until": swing["at"],
			"radius": 0.61 if swing["kind"] == "major" else 0.35, "color": color, "tracer": swing["kind"] in ["major", "ranged"]})


func restore_reveals(fields: Array) -> void:
	for field: Dictionary in fields:
		restore_marks.append({"origin": field["center"], "point": field["center"], "until": field["until"],
			"radius": field["radius"], "color": Color("d7bb66"), "tracer": false})


func recover_marks() -> void:
	for index: int in range(restore_marks.size() - 1, -1, -1):
		var mark := restore_marks[index]
		var duration: int = int(mark["until"]) - int(game.tick)
		if duration <= 0:
			restore_marks.remove_at(index)
			continue
		if not field_visible(mark["point"]) and not field_visible(mark["origin"]):
			continue
		pulse(mark["point"], float(mark["radius"]), mark["color"], game.tick, duration)
		if bool(mark["tracer"]):
			tracer(mark["origin"], mark["point"], mark["color"], game.tick, duration, 0.18)
		restore_marks.remove_at(index)


func render_projectiles() -> void:
	var seen: Dictionary = {}
	for projectile: Dictionary in game.jobs:
		var id: String = projectile["id"]
		var p: Vector3 = game.projectile_position(projectile, game.tick)
		if not field_visible(p):
			continue
		if not projectiles.has(id):
			var tint := Color("f4ba66") if projectile["kind"] == "blast" else Color("fb7772")
			var size := 0.15 if projectile["kind"] == "blast" else 0.085
			var node := take_effect(box, tint)
			node.transform = Transform3D(Basis(Vector3.UP, PI / 4.0).scaled(Vector3.ONE * size), p)
			projectiles[id] = node
		projectiles[id].position = p
		seen[id] = true
	for id: String in projectiles.keys():
		if not seen.has(id):
			recycle_effect(projectiles[id])
			projectiles.erase(id)


func advance_effects() -> void:
	for index: int in range(effects.size() - 1, -1, -1):
		var effect := effects[index]
		if game.tick >= int(effect["until"]):
			recycle_effect(effect["node"])
			effects.remove_at(index)
	for cell: Vector2i in floaters.keys():
		var effect: Dictionary = floaters[cell]
		if game.tick >= int(effect["until"]) or not world.is_cell_visible(cell):
			var label: Label3D = effect["node"]
			label.hide()
			label_pool.append(label)
			floaters.erase(cell)
		else:
			var p: Vector3 = effect["from"]
			effect["node"].position = p + Vector3.UP * (0.18 + 0.006 * (game.tick - int(effect["start"])))
