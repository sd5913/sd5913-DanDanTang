extends Node3D

signal sound_requested(id: String)

const Content := preload("res://scripts/progression/progression_content.gd")

const Art := preload("res://scripts/core/art.gd")
const Rules := preload("res://scripts/combat/combat_rules.gd")
const CombatWorld := preload("res://scripts/world/world.gd")
const CombatForces := preload("res://scripts/actors/forces.gd")
const OfficeSkin := preload("res://scripts/combat/office_structure_skin.gd")
const WaterJetShader := preload("res://scripts/combat/office_water_jet.gdshader")
const WATER_RAMP := [Color("#0a1630"), Color("#123063"), Color("#1b5596"), Color("#2a7fc4"),
	Color("#45a9e3"), Color("#86d3f5"), Color("#cdf1ff"), Color.WHITE]
const CombatStructures := preload("res://scripts/combat/structures.gd")
const ENEMY_COLORS := {"soldier": Color("bc705b"), "medium": Color("d6955d"), "heavy": Color("a85850"),
	"ranged": Color("ba809e"), "sapper": Color("c7a258"), "boss": Color("a55e59"), "demon": Color("8d6fa6")}
const TOWER_COLORS := {"form.basic": Color("76b8b3"), "form.shotgun": Color("cf9064"), "form.extractor": Color("d9ae64"),
	"form.lookout": Color("9cad71"), "form.gatling": Color("9bd2d5"), "form.sniper": Color("927bb2")}
const ELEMENT_COLORS := {"gold": Color("e9b958"), "wood": Color("79c889"), "water": Color("55c9df"), "fire": Color("e87d5b"), "earth": Color("a88766")}
const MAX_FX := 72
const MAX_DIRECT_IMPACTS := 4
const SCUFF_LIMIT := 54
const MAX_TEXT := 18
const MAX_FX_SIZE := 0.38
const PROJECTILE_LIMIT := Rules.LIVING_LIMIT * 4
const FALL_LIMIT := Rules.LIVING_LIMIT * 2
const PLAYER_REACTION_TICKS := 20
const PLAYER_REACTION_HOLD := 5
const PLAYER_REACTION_TRAVEL := 0.04
const PLAYER_REACTION_COMPRESSION := 0.36
const PLAYER_REACTION_TILT := 0.48
const ENEMY_BODY_SHADER := preload("res://scripts/combat/enemy_body.gdshader")
const OfficeOutline := preload("res://scripts/world/office_outline.gd")
const BODY_IMPACT_TICKS := 18
const BODY_IMPACT_FRAMES := ["body_hit", "body_hit_spread", "body_hit_tail"]
const BODY_IMPACT_INK := Color("38241d")
const REDUCED_IMPACT_TINT := Color("ada397")
const IMPACT_TICKS := {"soil": 12, "soil_break": 21, "rock": 8, "wall": 8, "camp": 9, "ground": 8}
const FLASH_LENGTH := 0.15
const BOLT_TINT := Color("fb7772")
const BLAST_TINT := Color("f4ba66")
const SLEEP_TINT := Color("aa9f8a")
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
	var scouting_height: float
	var reaction_scale: float
	var poses: Array[Transform3D] = []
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
var scout_badges: MultiMesh
var scout_badge_transforms: Array[Transform3D] = []
var ring_transforms: Array[Transform3D] = []
var ring_colors := PackedColorArray()
var previous_ring_count := 0
var building_views: Array[BuildingView] = []
var camp_visible := false
var building_visibility := -1
var building_terrain := -1
var nodes: Dictionary = {}
var materials: Dictionary = {}
var structure_models: Dictionary = {}
var floaters: Dictionary = {}
var effects: Array[Dictionary] = []
var direct_impact_count := 0
var bolt_batch: MultiMesh
var blast_batch: MultiMesh
var bolt_basis := Basis(Vector3.UP, PI / 4.0).scaled(Vector3.ONE * 0.085)
var blast_basis := Basis(Vector3.UP, PI / 4.0).scaled(Vector3.ONE * 0.15)
var effect_pool: Array[MeshInstance3D] = []
var label_pool: Array[Label3D] = []
var box: BoxMesh
var ring: TorusMesh
var rubble: ArrayMesh
var paper_pellet: ArrayMesh
var flash: ArrayMesh
var impact_meshes: Dictionary = {}
var fall_marks: MultiMesh
var fall_positions := PackedVector3Array()
var fall_radii := PackedFloat32Array()
var fall_expiry := PackedInt32Array()
var fall_angles := PackedFloat32Array()
var fall_count := 0
var fall_tint := Color.WHITE
var last_kill_tone := -100
var player_reactions: Dictionary = {}
var body_material := ShaderMaterial.new()
var state_mesh: MultiMeshInstance3D
var last_tick := -1
var office_paper_sheet: ArrayMesh
var extractor_mug: Dictionary
var water_jet_mesh := QuadMesh.new()
var water_jet_material := ShaderMaterial.new()
var water_jet_until := -1
var last_visibility := -1
var restore_marks: Array[Dictionary] = []


func setup(owner) -> void:
	game = owner
	world = owner.world
	forces = owner.forces
	structures = owner.structures
	ring_transforms.resize(Rules.LIVING_LIMIT)
	ring_colors.resize(Rules.LIVING_LIMIT)
	scout_badge_transforms.resize(Rules.LIVING_LIMIT)
	box = BoxMesh.new()
	ring = TorusMesh.new()
	ring.inner_radius = 0.455
	ring.outer_radius = 0.5
	ring.rings = 18
	ring.ring_segments = 5
	body_material.shader = ENEMY_BODY_SHADER
	for role: String in ENEMY_COLORS:
		var appearance := EnemyAppearance.new()
		var batch := make_batch(enemy_model(role))
		batch.material_override = body_material
		OfficeOutline.draw_on(batch, &"employee")
		appearance.mesh = batch.multimesh
		var spec: Dictionary = Rules.ENEMIES[role]
		var radius := float(spec["radius"])
		var height := float(spec["height"])
		var scale := Vector3(radius * 2.04, height, radius * 2.04)
		var orientation := -PI / 5.0 if role in ["heavy", "sapper", "ranged", "demon"] else PI / 7.0
		var size := radius * 2.7 + 0.14
		appearance.basis = Basis(Vector3.UP, orientation).scaled(scale)
		appearance.ring_basis = Basis.from_scale(Vector3(size, 0.17, size))
		appearance.offset = Vector3.ZERO
		appearance.tint = Color("dddad2")
		appearance.windup_tint = Color.WHITE
		appearance.windup_ticks = float(spec["windup"])
		appearance.raised_windup = role not in ["boss", "demon"]
		appearance.scouting_height = height + 0.12
		appearance.reaction_scale = 0.5 if role in ["heavy", "boss", "demon"] else 1.0
		appearance.colors.resize(Rules.LIVING_LIMIT)
		appearance.poses.resize(Rules.LIVING_LIMIT)
		enemy_appearances[role] = appearance
		appearance_list.append(appearance)
	state_mesh = make_batch(ring)
	var badges := make_batch(Art.scouting_badge(false))
	badges.material_override = Art.scouting_badge_material(Color("#f4a388"))
	scout_badges = badges.multimesh
	rubble = rubble_model()
	paper_pellet = OfficeSkin.paper_pellet()
	var folded_sheet := Art.Geometry.new()
	folded_sheet.block(Vector3.ZERO, Vector3(0.13, 0.014, 0.19), Color("#fff0ca"), 0.0)
	folded_sheet.block(Vector3(-0.04, 0.01, -0.02), Vector3(0.04, 0.008, 0.12), Color("#d8cead"), 0.0)
	office_paper_sheet = folded_sheet.mesh()
	extractor_mug = OfficeSkin.mini_prop(OfficeSkin.MUG, 0.21)
	water_jet_material.shader = WaterJetShader
	var water_palette := PackedVector4Array()
	for color: Color in WATER_RAMP:
		water_palette.append(Vector4(color.r, color.g, color.b, 1.0))
	water_jet_material.set_shader_parameter("pal", water_palette)
	flash = flash_model()
	impact_meshes = {
		"body_hit": body_impact_model(0),
		"body_hit_spread": body_impact_model(1),
		"body_hit_tail": body_impact_model(2),
		"body_hit_matte": matte_body_impact_model(),
		"soil": soil_impact_model(false),
		"soil_break": soil_impact_model(true),
		"rock": spark_impact_model(Color("e7d5ba"), Color("a9c3ce"), 1.0, 0.91, 0.08),
		"wall": spark_impact_model(Color("eed6a8"), Color("d4ad74"), 0.68, 1.24, -0.41),
		"camp": spark_impact_model(Color("ebbb81"), Color("bc835a"), 1.12, 0.72, 0.57),
	}
	fall_marks = make_batch(fall_model(), FALL_LIMIT).multimesh
	fall_positions.resize(FALL_LIMIT)
	fall_radii.resize(FALL_LIMIT)
	fall_expiry.resize(FALL_LIMIT)
	fall_angles.resize(FALL_LIMIT)
	var bolts := make_batch(box, PROJECTILE_LIMIT)
	bolts.material_override = material(BOLT_TINT)
	bolt_batch = bolts.multimesh
	var blasts := make_batch(box, PROJECTILE_LIMIT)
	blasts.material_override = material(BLAST_TINT)
	blast_batch = blasts.multimesh


func enemy_model(role: String) -> ArrayMesh:
	var uniform: Color = ENEMY_COLORS[role]
	return OfficeSkin.manager(role, uniform)


func make_batch(shape: Mesh, capacity := Rules.LIVING_LIMIT) -> MultiMeshInstance3D:
	var mesh := MultiMesh.new()
	mesh.transform_format = MultiMesh.TRANSFORM_3D
	mesh.use_colors = true
	mesh.mesh = shape
	mesh.instance_count = capacity
	mesh.visible_instance_count = 0
	var group := MultiMeshInstance3D.new()
	group.name = "CombatBatch"
	group.multimesh = mesh
	group.material_override = material(Color.WHITE, true)
	group.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(group)
	return group


func prepare_effects(scene_markers: Array[MeshInstance3D] = []) -> void:
	# The first volley can require several tracers and damage labels in the
	# same frame. Reuse their actual meshes, font and material paths on entry.
	for index: int in MAX_FX:
		var node := new_effect()
		node.hide()
		effect_pool.append(node)
	for index: int in range(MAX_TEXT - 1):
		var label := new_damage_label()
		add_child(label)
		label.hide()
		label_pool.append(label)
	prepare_structure_meshes()
	var preview := SubViewport.new()
	preview.size = Vector2i(256, 128)
	preview.own_world_3d = true
	preview.render_target_update_mode = SubViewport.UPDATE_ONCE
	add_child(preview)
	var camera := Camera3D.new()
	camera.projection = Camera3D.PROJECTION_ORTHOGONAL
	camera.size = 2.4
	camera.position.z = 3.0
	preview.add_child(camera)
	camera.current = true
	var glyphs := new_damage_label()
	glyphs.font_size = game.float_font()
	glyphs.text = "0123456789.-"
	glyphs.position.y = 0.27
	preview.add_child(glyphs)
	prewarm_effect(preview, ring, material(Rules.IMPACT_TINT), Vector3(1.05, 0.58, 0))
	prewarm_effect(preview, box, material(Color("ffe2a4")), Vector3(1.54, 0.58, 0))
	prewarm_effect(preview, rubble, material(Color.WHITE, true), Vector3(-1.05, 0.58, 0))
	prewarm_effect(preview, flash, material(Color.WHITE, true), Vector3(-1.54, 0.58, 0))
	var impact_preview_x := -2.0
	for mesh: ArrayMesh in impact_meshes.values():
		prewarm_effect(preview, mesh, material(Color.WHITE, true), Vector3(impact_preview_x, 0.94, 0))
		impact_preview_x += 0.5
	# A regular mesh does not exercise the Compatibility instancing variant.
	prewarm_batch(preview, bolt_batch, material(BOLT_TINT), Vector3(-1.48, -0.56, 0))
	prewarm_batch(preview, blast_batch, material(BLAST_TINT), Vector3(-0.78, -0.56, 0))
	prewarm_batch(preview, fall_marks, material(Color.WHITE, true), Vector3(0.68, -0.56, 0))
	prewarm_batch(preview, state_mesh.multimesh, material(Color.WHITE, true), Vector3(1.40, -0.56, 0))
	prewarm_batch(preview, appearance_list[0].mesh, body_material, Vector3(0.0, 0.58, 0))
	var stand := Node3D.new()
	preview.add_child(stand)
	stand.scale = Vector3.ONE * 0.34
	stand.position = Vector3(0, -0.76, 0)
	OfficeSkin.attach_primary_prop(stand, null, "tower", "form.basic", "ground")
	prewarm_effect(preview, office_paper_sheet, material(Color.WHITE, true), Vector3(0, 0.22, 0))
	prewarm_effect(preview, extractor_mug["mesh"], null, Vector3(0.4, 0.22, 0))
	prewarm_effect(preview, water_jet_mesh, water_jet_material, Vector3(-0.45, 0.22, 0))
	for index in scene_markers.size():
		var marker := scene_markers[index]
		if not is_instance_valid(marker) or marker.mesh == null:
			continue
		var center_x := -2.0 + 4.0 * (float(index) + 0.5) / scene_markers.size()
		prewarm_scene_marker(preview, marker, Vector3(center_x, -0.035, 0))
	RenderingServer.frame_post_draw.connect(finish_effect_preparation.bind(preview, glyphs), CONNECT_ONE_SHOT)


func finish_effect_preparation(preview: SubViewport, glyphs: Label3D) -> void:
	if game.profile_timing:
		var draws := preview.get_render_info(Viewport.RENDER_INFO_TYPE_VISIBLE, Viewport.RENDER_INFO_DRAW_CALLS_IN_FRAME)
		game.record_metric("prewarmed_variant_draw_calls", float(draws))
	glyphs.hide()
	glyphs.reparent(self, false)
	label_pool.append(glyphs)
	preview.queue_free()


func prewarm_effect(preview: SubViewport, mesh: Mesh, coating: Material, position: Vector3) -> void:
	var proxy := MeshInstance3D.new()
	proxy.mesh = mesh
	proxy.material_override = coating
	proxy.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	proxy.scale = Vector3.ONE * 0.36
	proxy.rotation.x = PI / 5.0
	proxy.position = position
	preview.add_child(proxy)


func prewarm_batch(preview: SubViewport, source: MultiMesh, coating: Material, position: Vector3) -> void:
	var mesh := MultiMesh.new()
	mesh.transform_format = source.transform_format
	mesh.use_colors = source.use_colors
	mesh.use_custom_data = source.use_custom_data
	mesh.mesh = source.mesh
	mesh.instance_count = 1
	mesh.visible_instance_count = 1
	mesh.set_instance_transform(0, Transform3D(Basis(Vector3.RIGHT, PI / 5.0).scaled(Vector3.ONE * 0.36), Vector3.ZERO))
	if mesh.use_colors:
		mesh.set_instance_color(0, Color.WHITE)
	var proxy := MultiMeshInstance3D.new()
	proxy.multimesh = mesh
	proxy.material_override = coating
	proxy.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	proxy.position = position
	preview.add_child(proxy)


func prewarm_scene_marker(preview: SubViewport, source: MeshInstance3D, position: Vector3) -> void:
	var proxy := MeshInstance3D.new()
	proxy.mesh = source.mesh
	proxy.material_override = source.material_override
	proxy.material_overlay = source.material_overlay
	proxy.cast_shadow = source.cast_shadow
	proxy.transparency = source.transparency
	for surface in source.get_surface_override_material_count():
		proxy.set_surface_override_material(surface, source.get_surface_override_material(surface))
	var bounds := source.mesh.get_aabb()
	var extent := maxf(bounds.size.x, maxf(bounds.size.y, bounds.size.z))
	proxy.rotation.x = PI / 3.0
	proxy.scale = Vector3.ONE * (0.40 / maxf(0.05, extent))
	proxy.position = position - proxy.basis * bounds.get_center()
	preview.add_child(proxy)


func record_first_render(key: String) -> void:
	if game.profile_timing and not game.metrics.has(key):
		game.record_metric(key, float(game.tick))


func prepare_structure_meshes() -> void:
	for form: String in Rules.FORMS:
		for support: String in ["soil", "ground"]:
			structure_mesh("tower", form, support)
		if form not in ["form.lookout", "form.extractor"]:
			turret_mesh(form)
	for door: String in ["open", "closing", "closed"]:
		structure_mesh("wall", door, "ground")
	structure_mesh("base", "closed", "ground")
	structure_mesh("camp", "camp", "")
	if Content.ELEMENTS_ENABLED:
		for element: String in ELEMENT_COLORS:
			for status: String in ["pending", "active"]:
				structure_mesh("module", element, status)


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
	return world.is_position_visible(position)


func _process(_delta: float) -> void:
	if not is_instance_valid(world):
		return
	var visibility := world.scouting_revision
	if last_tick == game.tick and last_visibility == visibility and restore_marks.is_empty():
		return
	var changed_visibility := last_visibility != visibility
	last_tick = game.tick
	last_visibility = visibility
	recover_marks()
	var mark := Time.get_ticks_usec() if game.profile_timing else 0
	render_living()
	mark = game.record_phase("actors_visual_us", mark)
	render_structures()
	render_projectiles()
	advance_effects(changed_visibility)
	render_falls()
	game.record_phase("fx_visual_us", mark)


var occlusion_targets := PackedVector3Array()


func render_living() -> void:
	occlusion_targets.clear()
	for appearance: EnemyAppearance in appearance_list:
		appearance.count = 0
	var tick: int = game.tick
	for id: String in player_reactions.keys():
		var unit: Variant = forces.units.get(id)
		if int(player_reactions[id]["until"]) <= tick or unit == null \
				or not field_visible(unit["position"]) or (unit["kind"] == "boss" and is_winding_up(unit)):
			player_reactions.erase(id)
	var low_flash: bool = game.reduce_flash()
	var lookout_active := not structures.lookout_fields.is_empty()
	var rings := state_mesh.multimesh
	var ring_count := 0
	var badge_count := 0
	var camera := get_viewport().get_camera_3d()
	var badge_basis := camera.global_transform.basis if camera else Basis.IDENTITY
	var previous_badge_count := scout_badges.visible_instance_count
	for unit: Dictionary in scouted_actors():
		var point: Vector3 = unit["position"]
		occlusion_targets.append(point)
		var appearance: EnemyAppearance = enemy_appearances[unit["kind"]]
		if camera:
			# Authorized contacts stay readable when actual terrain covers the body.
			var badge := Transform3D(badge_basis, point + Vector3.UP * appearance.scouting_height)
			if badge_count >= previous_badge_count or scout_badge_transforms[badge_count] != badge:
				scout_badges.set_instance_transform(badge_count, badge)
				scout_badge_transforms[badge_count] = badge
			badge_count += 1
		var tint := SLEEP_TINT if unit["sleeping"] else appearance.tint
		var offset := appearance.offset
		var swing: Dictionary = unit["swing"]
		if not swing.is_empty() and appearance.raised_windup:
			var cadence := float(swing["at"] - tick) / appearance.windup_ticks
			offset.y += 0.09 * maxf(0.0, 1.0 - cadence)
			if not low_flash:
				tint = sleeping_windup_tint if unit["sleeping"] else appearance.windup_tint
		var index := appearance.count
		var pose := Transform3D(appearance.basis, point + offset)
		if not player_reactions.is_empty():
			var reaction: Variant = player_reactions.get(unit["id"])
			if reaction != null:
				var direction: Vector3 = reaction["direction"]
				var elapsed := tick - int(reaction["start"])
				var release := float(elapsed - PLAYER_REACTION_HOLD) / (PLAYER_REACTION_TICKS - PLAYER_REACTION_HOLD)
				var recoil := lerpf(1.0, -0.23, smoothstep(0.0, 0.63, release)) * (1.0 - smoothstep(0.63, 1.0, release))
				var strength := appearance.reaction_scale * recoil
				var compression := direction * (strength * PLAYER_REACTION_COMPRESSION)
				var squeeze := Basis(Vector3.RIGHT - compression * direction.x,
					Vector3.UP - compression * direction.y, Vector3.BACK - compression * direction.z)
				var tilt := Basis.from_euler(Vector3.UP.cross(direction) * (strength * PLAYER_REACTION_TILT))
				pose.basis = tilt * squeeze * pose.basis
				pose.origin += direction * (strength * PLAYER_REACTION_TRAVEL)
				if not low_flash and not is_winding_up(unit):
					# Mix the entire struck silhouette toward ivory, including dark armor and boots.
					tint.a = 1.0 - maxf(0.0, recoil) * (0.64 + 0.26 * appearance.reaction_scale)
		if index >= appearance.previous_count or appearance.poses[index] != pose:
			appearance.mesh.set_instance_transform(index, pose)
			appearance.poses[index] = pose
		if index >= appearance.previous_count or appearance.colors[index] != tint:
			appearance.mesh.set_instance_color(index, tint)
			appearance.colors[index] = tint
		appearance.count += 1
		var mark := status_color(unit, tick, swing, point, lookout_active)
		if mark.a > 0.01 and ring_count < Rules.LIVING_LIMIT:
			var ring_pose := Transform3D(appearance.ring_basis, point + Vector3.UP * 0.045)
			if ring_count >= previous_ring_count or ring_transforms[ring_count] != ring_pose:
				rings.set_instance_transform(ring_count, ring_pose)
				ring_transforms[ring_count] = ring_pose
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
	if badge_count != previous_badge_count:
		scout_badges.visible_instance_count = badge_count


func scouted_actors() -> Array[Dictionary]:
	var actors: Array[Dictionary] = []
	for index: int in world.scouting_candidate_indices():
		var occupants: Variant = forces.buckets.get(Vector2i(index % world.width, index / world.width))
		if occupants == null:
			continue
		for id: String in occupants:
			var unit: Variant = forces.units.get(id)
			if unit != null and world.is_position_visible(unit["position"]):
				actors.append(unit)
	return actors


func status_color(unit: Dictionary, tick: int, swing: Dictionary, point: Vector3, lookout_active: bool) -> Color:
	if unit["sleeping"]: return STATUS_SLEEP
	if unit["phase"] == "charge" or not swing.is_empty(): return STATUS_WINDUP
	if unit["anger"]: return STATUS_ANGER
	if unit["boosted"]: return STATUS_FRENZY
	if Content.ELEMENTS_ENABLED:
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
		var extent: Vector2i = structure.get("extent", Vector2i.ZERO)
		if not world.is_cell_visible(cell) or (extent != Vector2i.ZERO and not world.is_cell_visible(cell + extent)):
			if nodes.has(id):
				nodes[id]["node"].visible = false
			continue
		var location := world.tower_support_point(cell) if structure["kind"] == "tower" else world.center(cell)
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
		var host: Dictionary = structures.by_id.get(module["host"], {})
		var element: String = module["element"]
		var status := "active" if host.get("groups", {}).has(element) else "pending"
		update_structure(id, "module", element, location, 1.0, false, status)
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
	update_structure(structure["id"], kind, type, location, health,
		bool(structure["highland"]) and float(structure["high_hp"]) > 0.0, structure["support"], structure["muzzles"],
		structure.get("extent", Vector2i.ZERO), structure.get("device", ""), int(structure.get("door_axis", -1)),
		1 + game.level(game.run_ref, "production") if kind == "base" else 1, int(structure.get("close_at", 0)),
		not String(structure.get("reason", "")).is_empty())


func update_structure(id: String, kind: String, type: String, location: Vector3, health: float, highlight: bool,
		support: String = "", muzzles := PackedVector3Array(), extent := Vector2i.ZERO, device := "",
		door_axis := -1, base_level := 1, close_at := 0, door_blocked := false) -> void:
	var result: Variant = nodes.get(id)
	if result != null and (result["kind"] != kind or (result["type"] != type and door_axis < 0) or result["support"] != support
			or result["extent"] != extent or result["device"] != device or result["door_axis"] != door_axis
			or result["base_level"] != base_level):
		result["node"].queue_free()
		nodes.erase(id)
		result = null
	if result == null:
		result = make_structure(kind, type, support, extent, device, door_axis, base_level)
		nodes[id] = result
	var node: Node3D = result["node"]
	if node.position != location:
		node.position = location
	if not node.visible:
		node.visible = true
	if door_axis >= 0:
		OfficeSkin.update_directional_door(node, type, close_at, game.tick, door_blocked)
	elif kind == "base" and base_level > OfficeSkin.BASE_SEATS.size():
		OfficeSkin.update_sofa_cutaway(node, game.player_point(game.run_ref))
	if kind == "tower" and support == "soil" and result["ports"] != null and result["muzzles"] != muzzles:
		result["muzzles"] = muzzles
		sync_ports(result["ports"], location, muzzles, type)
	if result.get("displayed_health", -1.0) == health and result.get("displayed_highlight") == highlight:
		return
	result["displayed_health"] = health
	result["displayed_highlight"] = highlight
	var bar: MeshInstance3D = result["bar"]
	bar.visible = health < 0.999 or highlight
	bar.scale.x = maxf(0.001, health * 0.55)
	bar.material_override = material(HIGHLAND_TINT if highlight else HEALTH_TINT)


func make_structure(kind: String, type: String, support: String, extent := Vector2i.ZERO,
		device := "", door_axis := -1, base_level := 1) -> Dictionary:
	var owner := Node3D.new()
	add_child(owner)
	var frame := structure_mesh(kind, type, support, extent, device, door_axis)
	if frame != null and frame.get_surface_count() > 0:
		var lit := kind == "tower" or kind == "wall" or kind == "base"
		var frame_view := Art.mesh_model(owner, frame, lit)
		if lit:
			frame_view.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	var turret: Node3D
	var ports: Node3D
	var height := 0.74
	if kind == "tower":
		height = 0.91
		if OfficeSkin.has_form_prop(type):
			if type != "form.lookout":
				turret = Node3D.new()
				turret.name = "DeviceAim"
				owner.add_child(turret)
		elif support == "soil":
			ports = Node3D.new()
			owner.add_child(ports)
	elif kind == "wall":
		height = 0.76 if type == "closed" else 0.49
	elif kind == "base":
		height = 1.04
	elif kind == "camp":
		height = Rules.CAMP_FLAG_OFFSET.y + Rules.CAMP_FLAG_SIZE.y * 0.5 + 0.105
	var prop_height := OfficeSkin.attach_primary_prop(owner, turret, kind, type, support, extent, device, door_axis, base_level)
	height = maxf(height, prop_height + 0.07)
	var bar_center := Vector3(extent.x * 0.5, height, extent.y * 0.5)
	if door_axis >= 0:
		var normal: Vector2i = OfficeSkin.DOOR_NORMALS[door_axis]
		bar_center += Vector3(normal.x * 0.5, 0.0, normal.y * 0.5)
	var bar := display_box(owner, HEALTH_TINT, bar_center, Vector3(0.55, 0.043, 0.075))
	return {"node": owner, "bar": bar, "kind": kind, "type": type, "support": support, "turret": turret,
		"ports": ports, "muzzles": PackedVector3Array(), "extent": extent, "device": device,
		"door_axis": door_axis, "base_level": base_level}


func structure_mesh(kind: String, type: String, support: String, extent := Vector2i.ZERO,
		device := "", door_axis := -1) -> Mesh:
	var key := kind + "/" + type + "/" + support + "/" + str(extent) + "/" + device + "/" + str(door_axis)
	if not structure_models.has(key):
		if extent != Vector2i.ZERO or door_axis >= 0 or OfficeSkin.has_form_prop(type):
			structure_models[key] = OfficeSkin.building_frame(kind, type, support, extent, device, door_axis)
		else:
			structure_models[key] = structure_model(kind, type, support)
	return structure_models[key]


func turret_mesh(type: String) -> Mesh:
	var key := "turret/" + type
	if not structure_models.has(key):
		structure_models[key] = turret_model(type)
	return structure_models[key]


func structure_model(kind: String, type: String, support: String) -> ArrayMesh:
	if kind == "base" or kind == "wall" or (kind == "tower" and type == "form.basic"):
		return OfficeSkin.building_frame(kind, type, support)
	var model := Art.Geometry.new()
	match kind:
		"tower":
			return OfficeSkin.specialist_frame(type, support, TOWER_COLORS.get(type, TOWER_COLORS["form.basic"]))
		"camp":
			model.block(Vector3(0, 0.065, 0), Vector3(0.94, 0.13, 0.92), Art.INK, 0.16)
			model.block(Vector3(0, 0.373, 0), Vector3(0.83, 0.53, 0.85), Color("85534d"), 0.16, 0.88)
			model.block(Vector3(0, 0.688, 0), Vector3(0.85, 0.25, 0.84), Color("b86550"), 0.15, 0.64)
			model.block(Vector3(0, 0.33, 0.43), Vector3(0.33, 0.36, 0.061), Art.INK, 0.14)
			model.block(Vector3(-0.255, 1.47, 0), Vector3(0.06, 1.67, 0.065), Art.CREAM)
			model.block(Rules.CAMP_FLAG_OFFSET, Rules.CAMP_FLAG_SIZE, Color("d37e60"))
		"module":
			var color: Color = ELEMENT_COLORS.get(type, Color.WHITE)
			model.block(Vector3(0, 0.055, 0), Vector3(0.49, 0.11, 0.49), Art.INK, 0.22)
			var live_plate := Art.CREAM if support == "active" else Art.STEEL
			model.block(Vector3(0, 0.113, 0.192), Vector3(0.20, 0.038, 0.052), live_plate, 0.13)
			match type:
				"gold":
					model.block(Vector3(0, 0.143, 0), Vector3(0.34, 0.13, 0.19), color, 0.16, 0.7)
					model.block(Vector3(0, 0.217, -0.024), Vector3(0.19, 0.036, 0.045), color.lightened(0.31))
				"wood":
					model.tube(Vector3(0, 0.09, 0.05), Vector3(0, 0.30, -0.06), 0.052, color, 5, 0.64)
					for side: float in [-1.0, 1.0]:
						model.tube(Vector3(0, 0.18, 0.01), Vector3(side * 0.15, 0.26, -0.06), 0.071, color, 4, 0.27)
				"water":
					model.tube(Vector3(0, 0.10, 0.024), Vector3(0, 0.21, 0), 0.137, color, 7)
					model.tube(Vector3(0, 0.19, 0), Vector3(0, 0.31, -0.065), 0.137, color.lightened(0.13), 7, 0.11)
				"fire":
					model.tube(Vector3(0, 0.086, 0.026), Vector3(0.02, 0.34, -0.057), 0.15, color, 3, 0.05)
					model.tube(Vector3(0.11, 0.11, 0.06), Vector3(0.15, 0.23, 0.04), 0.065, color, 3, 0.08)
				"earth":
					model.block(Vector3(0, 0.135, 0.015), Vector3(0.31, 0.13, 0.28), color, 0.18, 0.88)
					model.block(Vector3(-0.068, 0.216, -0.015), Vector3(0.17, 0.11, 0.19), color.lightened(0.19), 0.16, 0.78)
	return model.mesh()


func turret_model(type: String) -> ArrayMesh:
	return OfficeSkin.specialist_head(type, TOWER_COLORS.get(type, TOWER_COLORS["form.basic"]))


func sync_ports(ports: Node3D, location: Vector3, muzzles: PackedVector3Array, type: String) -> void:
	for child in ports.get_children():
		child.queue_free()
	var key := "side_port/" + type
	if not structure_models.has(key):
		var model := Art.Geometry.new()
		var width := 0.079 if type == "form.shotgun" else 0.060
		model.tube(Vector3(0, 0, 0.055), Vector3(0, 0, -0.009), width, Art.AMBER)
		model.tube(Vector3(0, 0, 0.005), Vector3(0, 0, -0.012), width * 0.65, Art.INK)
		if type in ["form.shotgun", "form.gatling"]:
			for side: float in [-1.0, 1.0]:
				model.tube(Vector3(side * 0.072, 0, 0.039), Vector3(side * 0.072, 0, -0.006), 0.026, Art.STEEL)
		structure_models[key] = model.mesh()
	for at in muzzles:
		var port := Art.mesh_model(ports, structure_models[key])
		port.position = at - location
		port.rotation.y = atan2(-port.position.x, -port.position.z)


func rubble_model() -> ArrayMesh:
	var model := Art.Geometry.new()
	model.block(Vector3(-0.22, 0.21, -0.12), Vector3(0.21, 0.19, 0.17), Color("d0b587"), 0.19, 0.55)
	model.block(Vector3(0.22, 0.13, 0.05), Vector3(0.23, 0.24, 0.20), Color("a88961"), 0.19, 0.74)
	model.block(Vector3(0.15, 0.26, -0.23), Vector3(0.15, 0.17, 0.15), Color("f1d2a0"), 0.18, 0.82)
	model.block(Vector3(-0.05, 0.08, 0.26), Vector3(0.22, 0.16, 0.18), Color("8b735c"), 0.16, 0.64)
	model.block(Vector3(-0.31, 0.14, 0.21), Vector3(0.13, 0.15, 0.14), Color("dbc198"), 0.16, 0.72)
	return model.mesh()


func flash_model() -> ArrayMesh:
	var model := Art.Geometry.new()
	model.tube(Vector3.ZERO, Vector3(0, 0, -FLASH_LENGTH), 0.063, Color("ffe3a7"), 4, 0.09)
	model.tube(Vector3(0, 0, 0.014), Vector3(0, 0, -0.029), 0.036, Color("f0a74d"), 4)
	return model.mesh()


func soil_impact_model(destroyed: bool) -> ArrayMesh:
	return OfficeSkin.filing_debris(destroyed)


func spark_impact_model(core: Color, edge: Color, width: float, length: float, angle: float) -> ArrayMesh:
	var model := Art.Geometry.new()
	var basis := Basis(Vector3.BACK, angle).scaled_local(Vector3(width, width, length))
	model.tube(Vector3.ZERO, basis * Vector3(0.021, 0.021, 0.160), 0.019, core, 4, 0.08)
	for tip: Vector3 in [Vector3(-0.128, 0.065, 0.13), Vector3(0.093, -0.042, 0.17), Vector3(0.012, 0.112, 0.094)]:
		var end := basis * tip
		model.tube(end * 0.29, end, 0.011, edge, 4, 0.13)
	return model.mesh()


func body_impact_model(frame: int) -> ArrayMesh:
	var model := Art.Geometry.new()
	# Leave the center open: even a small soldier's brightened torso and lean must be visible.
	var distance: float = [0.31, 0.38, 0.44][frame]
	var length: float = [0.22, 0.18, 0.10][frame]
	var thickness: float = [0.098, 0.081, 0.054][frame]
	var tint := Color("fff2d6") if frame < 2 else Color("e5b58b")
	for arm in 4:
		var angle := PI * 0.25 + arm * PI * 0.5
		var axis := Vector2.from_angle(angle)
		var center := axis * distance + Vector2.RIGHT * frame * 0.036
		body_impact_chip(model, center, angle, Vector2(length, thickness), tint)
	return model.mesh()


func matte_body_impact_model() -> ArrayMesh:
	var model := Art.Geometry.new()
	for side: float in [-1.0, 1.0]:
		var angle := side * 0.62
		body_impact_chip(model, Vector2.from_angle(angle) * 0.29, angle,
			Vector2(0.19, 0.081), Color("caa27c"))
	return model.mesh()


func body_impact_chip(model: Art.Geometry, center: Vector2, angle: float, size: Vector2, fill: Color) -> void:
	var direction := Vector2.from_angle(angle)
	var along := direction * size.x
	var across := Vector2(-direction.y, direction.x) * size.y
	body_impact_facet(model, center, along, across, 0.0, BODY_IMPACT_INK)
	body_impact_facet(model, center, along * 0.71, across * 0.65, 0.006, fill)


func body_impact_facet(model: Art.Geometry, center: Vector2, along: Vector2, across: Vector2, depth: float, tint: Color) -> void:
	var tail := center - along * 0.45
	var crest := center - along * 0.11 + across * 0.50
	var tip := center + along * 0.55
	var lip := center + along * 0.03 - across * 0.50
	model.quad(Vector3(tail.x, tail.y, depth), Vector3(crest.x, crest.y, depth),
		Vector3(tip.x, tip.y, depth), Vector3(lip.x, lip.y, depth), tint)


func fall_model() -> ArrayMesh:
	var model := Art.Geometry.new()
	model.block(Vector3(0, 0, -0.32), Vector3(0.49, 0.031, 0.087), Color("f1c590"), 0.18)
	model.block(Vector3(0, 0, 0.32), Vector3(0.49, 0.031, 0.087), Color("f1c590"), 0.18)
	model.block(Vector3(-0.33, 0, 0), Vector3(0.084, 0.031, 0.33), Color("c8865e"), 0.18)
	model.block(Vector3(0.33, 0, 0), Vector3(0.084, 0.031, 0.33), Color("c8865e"), 0.18)
	return model.mesh()


func shot(event: Dictionary) -> void:
	var from: Vector3 = event["origin"]
	var impact: Vector3 = event["impact"]
	var tick: int = event["tick"]
	var weapon: String = event["weapon"]
	var pellet := int(event.get("pellet_index", 0))
	var terrain: Dictionary = event["terrain"]
	var terrain_visible := not terrain.is_empty() and world.is_cell_visible(terrain["cell"])
	var body_hit := not String(event["hit_id"]).is_empty()
	var contact_visible := bool(event.get("hit_visible", false)) if body_hit else terrain_visible
	var shown_impact: Vector3 = impact if contact_visible else event["end"]
	if body_hit and not contact_visible and terrain_visible:
		shown_impact = terrain["position"]
	event["impact_fx_queued"] = false
	event["reaction_queued"] = false
	var cue := String(event.get("impact_cue", ""))
	var id: String = event["hit_id"]
	var direction: Vector3 = event["direction"]
	if cue == "body_hit" and contact_visible and field_visible(impact) and not direction.is_zero_approx():
		var unit: Dictionary = forces.units.get(id, {})
		if not unit.is_empty() and field_visible(unit["position"]):
			var heading := direction.normalized()
			event["reaction_queued"] = start_player_reaction(unit, heading, tick)
			event["impact_fx_queued"] = body_impact(unit, impact, heading, tick)
	elif cue == "kill":
		player_reactions.erase(id)
		for index in effects.size():
			if effects[index].get("body_id", "") == id:
				remove_effect(index)
				break
	event["flash_queued"] = false
	event["tracer_queued"] = false
	if pellet == 0:
		var trace_color := Color("ffc97b")
		var trace_ticks := 7
		var trace_width := 0.031
		var flash_size := 1.0
		var flash_ticks := 6
		match weapon:
			"weapon.smg":
				trace_color = Color("fff4c9")
				trace_ticks = 5
				trace_width = 0.019
				flash_size = 0.66
				flash_ticks = 4
			"weapon.shotgun":
				trace_color = Color("ffcc96")
				trace_ticks = 6
				trace_width = 0.027
				flash_size = 1.12
				flash_ticks = 5
			"weapon.sniper_rifle":
				trace_color = Color("d8edff")
				trace_ticks = 10
				trace_width = 0.026
				flash_size = 0.90
				flash_ticks = 6
			"weapon.machine_gun":
				trace_color = Color("f6d694")
				trace_ticks = 5
				trace_width = 0.023
				flash_size = 0.76
				flash_ticks = 4
		event["flash_queued"] = muzzle_flash(from, shown_impact, tick, flash_size, flash_ticks)
		event["tracer_queued"] = tracer(from, shown_impact, trace_color, tick, trace_ticks, trace_width)
	elif pellet in [3, 4, 7, 8]:
		# Show two symmetric pairs of real paths without a flash per pellet.
		event["tracer_queued"] = tracer(from, shown_impact, Color("f0b686"), tick, 5, 0.018)
	if IMPACT_TICKS.has(cue):
		var cell: Vector2i = forces.camp["cell"] if cue == "camp" else terrain.get("cell", Rules.NO_CELL)
		event["impact_fx_queued"] = surface_impact(cue, impact, direction, cell, tick)


func is_winding_up(unit: Dictionary) -> bool:
	return unit["phase"] == "charge" or not unit["swing"].is_empty()


func start_player_reaction(unit: Dictionary, direction: Vector3, tick: int) -> bool:
	if unit["kind"] == "boss" and is_winding_up(unit):
		return false
	player_reactions[unit["id"]] = {"direction": direction, "start": tick, "until": tick + PLAYER_REACTION_TICKS}
	return true


func body_impact(unit: Dictionary, point: Vector3, direction: Vector3, tick: int) -> bool:
	var direct_full := direct_impact_count >= MAX_DIRECT_IMPACTS
	var pool_full := effects.size() >= MAX_FX
	var replacement := -1
	for index in effects.size():
		var active := effects[index]
		if active.get("body_id", "") == unit["id"]:
			replacement = index
			break
		var replace_direct := (direct_full or pool_full) and active.has("impact_cue")
		var replace_tower := pool_full and not direct_full and active.has("tower_shot")
		if replacement < 0 and (replace_direct or replace_tower):
			replacement = index
	if replacement >= 0:
		remove_effect(replacement)
	elif direct_full or pool_full:
		return false
	var at: Vector3 = unit["position"]
	var node := take_effect(impact_meshes["body_hit"], Color.WHITE, true)
	var effect := {"node": node, "impact_cue": "body_hit", "origin": point, "start": tick,
		"until": tick + BODY_IMPACT_TICKS, "body_id": unit["id"], "body_offset": point - at, "direction": direction}
	place_body_impact(effect, point, unit, tick)
	effects.append(effect)
	direct_impact_count += 1
	return true


func place_body_impact(effect: Dictionary, point: Vector3, unit: Dictionary, tick: int) -> void:
	var node: MeshInstance3D = effect["node"]
	var matte: bool = game.reduce_flash() or (unit["kind"] == "boss" and is_winding_up(unit))
	var elapsed := tick - int(effect["start"])
	var frame := mini(BODY_IMPACT_FRAMES.size() - 1, elapsed * BODY_IMPACT_FRAMES.size() / BODY_IMPACT_TICKS)
	var mesh: Mesh = impact_meshes["body_hit_matte" if matte else BODY_IMPACT_FRAMES[frame]]
	if node.mesh != mesh:
		node.mesh = mesh
	var camera := get_viewport().get_camera_3d()
	var view := camera.global_transform.basis if camera else Basis.IDENTITY
	var direction: Vector3 = effect["direction"]
	var angle := Vector2(direction.dot(view.x), direction.dot(view.y)).angle()
	var spec: Dictionary = Rules.ENEMIES[unit["kind"]]
	var radius := float(spec["radius"])
	if camera:
		# Keep the ray contact's screen position while clearing the actor's own depth.
		var top: Vector3 = unit["position"] + Vector3.UP * float(spec["height"])
		var front := (top - point).dot(view.z) + radius * Vector2(view.z.x, view.z.z).length()
		point += view.z * maxf(0.014, front + 0.014)
	var size := 0.86 + radius * 1.15
	if not matte:
		var age := float(elapsed) / BODY_IMPACT_TICKS
		size = (0.78 + radius * 1.30) * lerpf(0.94, 1.07, smoothstep(0.0, 0.34, age)) * lerpf(1.0, 0.77, smoothstep(0.68, 1.0, age))
	node.transform = Transform3D((view * Basis(Vector3.BACK, angle)).scaled_local(Vector3.ONE * size), point)


func surface_impact(cue: String, point: Vector3, direction: Vector3, cell: Vector2i, tick: int) -> bool:
	if direct_impact_count >= MAX_DIRECT_IMPACTS or effects.size() >= MAX_FX:
		return false
	if not field_visible(point) or not world.is_cell_visible(cell):
		return false
	var contact := point - direction * 0.006
	var pose: Transform3D
	if cue == "ground":
		pose = Transform3D(Basis.from_scale(Vector3(0.22, 0.0495, 0.22)), contact + Vector3.UP * 0.055)
	else:
		var up := Vector3.BACK if absf(direction.y) > 0.94 else Vector3.UP
		pose = Transform3D(Basis.looking_at(direction, up), contact)
	var node := take_effect(impact_meshes.get(cue, ring), Color.WHITE, cue != "ground")
	var effect := {"node": node, "impact_cue": cue, "impact_pose": pose, "origin": point,
		"visibility_cell": cell, "start": tick, "until": tick + int(IMPACT_TICKS[cue])}
	place_surface_impact(effect, tick)
	effects.append(effect)
	direct_impact_count += 1
	if cue in ["soil", "soil_break"]:
		record_first_render("first_visible_debris_tick")
	elif cue == "ground":
		record_first_render("first_visible_pulse_tick")
	return true


func place_surface_impact(effect: Dictionary, tick: int) -> void:
	var node: MeshInstance3D = effect["node"]
	var pose: Transform3D = effect["impact_pose"]
	var reduced: bool = game.reduce_flash()
	if effect["impact_cue"] == "ground":
		node.material_override = material(Color("a29282") if reduced else Color("c1a082"))
		if reduced:
			pose.basis = pose.basis.scaled_local(Vector3.ONE * 0.82)
		node.transform = pose
		return
	var progress := float(tick - int(effect["start"])) / float(int(effect["until"]) - int(effect["start"]))
	var spread := lerpf(0.78, 1.13, minf(progress * 3.0, 1.0)) * lerpf(1.0, 0.22, progress * progress)
	if reduced:
		spread *= 0.82
	node.material_override = material(REDUCED_IMPACT_TINT if reduced else Color.WHITE, true)
	pose.origin += pose.basis.z * (0.035 * progress)
	pose.basis = pose.basis.scaled_local(Vector3(spread, spread * lerpf(1.0, 0.44, progress), spread))
	node.transform = pose


func tower_shot(id: String, from: Vector3, to: Vector3, tick: int) -> void:
	var tower: Dictionary = structures.by_id.get(id, {})
	if not field_visible(from) or not field_visible(to):
		return
	var start := visual_device_outlet(id, from, to)
	match String(tower.get("form", "")):
		"form.basic":
			office_flight(office_paper_sheet, Color.WHITE, start, to, tick, 11, true, Transform3D.IDENTITY)
		"form.gatling":
			var scale := Transform3D(Basis.from_scale(Vector3.ONE * 0.72), Vector3.ZERO)
			office_flight(office_paper_sheet, Color.WHITE, start, to, tick, 7, true, scale)
		"form.shotgun":
			water_fan(start, to, tick)
		"form.sniper":
			if tracer(start, to, Color("#c7e4ff"), tick, 13, 0.035):
				effects.back()["tower_shot"] = true
		_:
			if tracer(start, to, Color("#f6e6a5"), tick, 8, 0.018):
				effects.back()["tower_shot"] = true


func visual_device_outlet(id: String, from: Vector3, to: Vector3) -> Vector3:
	if not nodes.has(id):
		return from
	var turret: Node3D = nodes[id]["turret"]
	if not is_instance_valid(turret):
		return from
	var direction := to - turret.global_position
	direction.y = 0.0
	if direction.length_squared() <= 0.0001:
		return from
	turret.look_at(turret.global_position + direction, Vector3.UP)
	var outlet := turret.get_node_or_null(^"DeviceOutlet") as Marker3D
	if outlet == null:
		return from
	var visual_origin := outlet.global_position
	if field_visible(visual_origin) and world.clear_ray(visual_origin, to):
		return visual_origin
	return from


func extractor_recovery(id: String, from: Vector3, to: Vector3, tick: int, has_body: bool) -> void:
	if not field_visible(from) or not field_visible(to):
		return
	var start := visual_device_outlet(id, from, to)
	if has_body:
		office_flight(extractor_mug["mesh"], Color.WHITE, start, to, tick, 22, false, extractor_mug["transform"])
	else:
		# Convert recovered supplies at the machine. No co-worker is inserted as a target.
		pulse(to, 0.25, Color("#a78a59"), tick, 16)
		office_flight(extractor_mug["mesh"], Color.WHITE, start, start + Vector3.UP * 0.34,
			tick, 18, false, extractor_mug["transform"])


func water_fan(from: Vector3, impact: Vector3, tick: int) -> void:
	var heading := impact - from
	heading.y = 0.0
	if heading.length_squared() < 0.0001:
		return
	var side := heading.normalized().cross(Vector3.UP)
	# Splash lives around the confirmed impact, like the actual damage radius.
	water_stream(from, impact, tick, 0.37)
	for ray: int in [-1, 1]:
		var near := from.lerp(impact, 0.72) + side * float(ray) * 0.025
		var target := impact + side * float(ray) * Rules.SHOTGUN_COVERAGE * 0.58
		if world.clear_ray(impact, target) and world.clear_ray(near, target):
			water_stream(near, target, tick, 0.27)


func water_stream(from: Vector3, to: Vector3, tick: int, width: float) -> void:
	if effects.size() >= SCUFF_LIMIT:
		return
	var span := visible_span(from, to)
	if span.size() < 2 or span[0].distance_squared_to(span[1]) < 0.0001:
		return
	var node := take_effect(water_jet_mesh, Color.WHITE)
	node.material_override = water_jet_material
	place_water_stream(node, span[0], span[1], width)
	water_jet_until = maxi(water_jet_until, tick + 10)
	effects.append({"node": node, "origin": span[0], "water_from": from, "water_to": to,
		"width": width, "until": tick + 10, "tower_shot": true})


func place_water_stream(node: MeshInstance3D, from: Vector3, to: Vector3, width: float) -> void:
	var length_axis := to - from
	var along := length_axis.normalized()
	var cross := along.cross(Vector3.UP).normalized()
	node.transform = Transform3D(Basis(length_axis, cross * width, along.cross(cross)), (from + to) * 0.5)


func office_flight(shape: Mesh, tint: Color, from: Vector3, to: Vector3, tick: int,
		duration: int, paper: bool, local: Transform3D) -> void:
	if effects.size() >= MAX_FX:
		return
	var span := visible_span(from, to)
	if span.size() < 2 or span[0].distance_squared_to(span[1]) < 0.0001:
		return
	var node := take_effect(shape, tint, paper)
	if not paper:
		node.material_override = null
	var effect := {"node": node, "flight_from": span[0], "flight_to": span[1],
		"flight_local": local, "flight_paper": paper, "origin": span[0], "start": tick,
		"until": tick + duration, "tower_shot": true}
	place_office_flight(effect, 0.0)
	effects.append(effect)


func place_office_flight(effect: Dictionary, progress: float) -> void:
	var from: Vector3 = effect["flight_from"]
	var to: Vector3 = effect["flight_to"]
	var paper: bool = effect["flight_paper"]
	var point := from.lerp(to, progress)
	var rise := (0.21 if paper else 0.32) * progress * (1.0 - progress)
	point.y += rise
	var heading := from.direction_to(to)
	var up := Vector3.BACK if absf(heading.y) > 0.94 else Vector3.UP
	var basis := Basis.looking_at(heading, up).rotated(heading, sin(progress * TAU * 1.4) * 0.25) if paper else Basis(Vector3.UP, progress * TAU)
	effect["node"].transform = Transform3D(basis, point) * effect["flight_local"]


func muzzle_flash(from: Vector3, to: Vector3, tick: int, size := 1.0, duration := 6) -> bool:
	var heading := to - from
	var distance := heading.length()
	if effects.size() >= SCUFF_LIMIT or game.reduce_flash() or distance < 0.004 or not field_visible(from):
		return false
	var direction := heading / distance
	var up := Vector3.BACK if absf(direction.y) > 0.94 else Vector3.UP
	var depth := minf(size, distance / FLASH_LENGTH)
	var width := minf(size, maxf(0.25, depth))
	var node := take_effect(flash, Color.WHITE, true)
	node.transform = Transform3D(Basis.looking_at(direction, up).scaled_local(Vector3(width, width, depth)), from)
	effects.append({"node": node, "until": tick + duration})
	record_first_render("first_visible_flash_tick")
	return true


func soil_feedback(cell: Vector2i, point: Vector3, tick: int, destroyed: bool) -> void:
	if not world.is_cell_visible(cell):
		return
	sound_requested.emit("soil_break" if destroyed else "soil")
	scuff(point, tick, 0.74 if destroyed else 0.28, 23 if destroyed else 12, Color.WHITE)


func structure_feedback(point: Vector3, tick: int, destroyed: bool) -> void:
	if not field_visible(point):
		return
	sound_requested.emit("breach" if destroyed else "wall")
	scuff(point, tick, 0.72 if destroyed else 0.24, 22 if destroyed else 10, Color("b6c1c5"))


func enemy_hit(point: Vector3, tick: int) -> void:
	if effects.size() < SCUFF_LIMIT and not game.reduce_flash():
		pulse(point, 0.10, Color("b78163"), tick, 8)


func scuff(point: Vector3, tick: int, size: float, duration: int, tint: Color) -> void:
	if effects.size() >= SCUFF_LIMIT or not field_visible(point):
		return
	var node := take_effect(rubble, tint, true)
	node.position = point
	node.rotation = Vector3(0, float(tick % 29) * TAU / 29.0, 0)
	node.scale = Vector3.ONE * size * 0.54
	effects.append({"node": node, "origin": point, "start": tick, "size": size, "until": tick + duration})
	record_first_render("first_visible_debris_tick")


func enemy_fall(point: Vector3, radius: float, tick: int, ordinal: int, player_shot := false) -> void:
	if not field_visible(point):
		return
	if fall_count >= FALL_LIMIT:
		if game.profile_timing: game.record_metric("visible_fall_overflow")
		return
	fall_positions[fall_count] = point
	fall_radii[fall_count] = radius
	fall_expiry[fall_count] = tick + 24
	fall_angles[fall_count] = float(ordinal % 13) * PI / 26.0
	fall_count += 1
	if game.profile_timing: game.record_metric("visible_fall_marks")
	if not player_shot and tick - last_kill_tone >= 12:
		last_kill_tone = tick
		sound_requested.emit("kill")


func render_falls() -> void:
	if fall_count == 0:
		if fall_marks.visible_instance_count != 0:
			fall_marks.visible_instance_count = 0
		return
	var count := 0
	var tick := int(game.tick)
	var color := Color("e0b891") if game.reduce_flash() else Color.WHITE
	var previous_count := fall_marks.visible_instance_count
	for index in fall_count:
		var at := fall_positions[index]
		var expiry := fall_expiry[index]
		var remaining := expiry - tick
		if remaining <= 0 or not field_visible(at):
			continue
		var radius := fall_radii[index]
		var spread := radius * 2.0 * (1.15 - float(remaining) * 0.018)
		var angle := fall_angles[index]
		var pose := Transform3D(Basis(Vector3.UP, angle).scaled(Vector3(spread, 0.6, spread)), at + Vector3.UP * 0.066)
		fall_marks.set_instance_transform(count, pose)
		if count >= previous_count or color != fall_tint:
			fall_marks.set_instance_color(count, color)
		if count != index:
			fall_positions[count] = at
			fall_radii[count] = radius
			fall_expiry[count] = expiry
			fall_angles[count] = angle
		count += 1
	fall_count = count
	fall_tint = color
	fall_marks.visible_instance_count = count
	if count > 0:
		record_first_render("first_visible_fall_tick")


func tracer(from: Vector3, to: Vector3, color: Color, tick: int, duration: int, width: float = 0.026) -> bool:
	if from.distance_squared_to(to) < 0.00001 or effects.size() >= MAX_FX or (game.reduce_flash() and duration <= 10):
		return false
	var visible := visible_span(from, to)
	if visible.size() < 2:
		return false
	if visible[0].distance_squared_to(visible[1]) < 0.00001:
		return false
	var node := take_effect(box, color)
	place_tracer(node, visible[0], visible[1], width)
	effects.append({"node": node, "until": tick + duration, "line_from": from, "line_to": to, "width": width})
	record_first_render("first_visible_tracer_tick")
	return true


func place_tracer(node: MeshInstance3D, from: Vector3, to: Vector3, width: float) -> void:
	var span := to - from
	node.transform = Transform3D(Basis(Quaternion(Vector3.BACK, span.normalized())) * Basis.from_scale(Vector3(width, width, span.length())), (from + to) * 0.5)


func visible_span(from: Vector3, to: Vector3) -> PackedVector3Array:
	var span := world.scouted_line_interval(from, to)
	if span.x < 0.0:
		return PackedVector3Array()
	return PackedVector3Array([from.lerp(to, span.x), from.lerp(to, span.y)])


func pulse(position: Vector3, radius: float, color: Color, tick: int, duration: int) -> void:
	if effects.size() >= MAX_FX or not field_visible(position):
		return
	var node := take_effect(ring, color)
	var size := Vector3(radius * 2.0, minf(MAX_FX_SIZE, radius * 0.45), radius * 2.0)
	node.transform = Transform3D(Basis.from_scale(size), position + Vector3.UP * 0.055)
	effects.append({"node": node, "until": tick + duration})
	record_first_render("first_visible_pulse_tick")


func take_effect(shape: Mesh, color: Color, vertex := false) -> MeshInstance3D:
	var node: MeshInstance3D
	if effect_pool.is_empty():
		node = new_effect()
	else:
		node = effect_pool.pop_back()
		game.record_metric("transient_meshes_reused")
	node.mesh = shape
	node.material_override = material(color, vertex)
	node.show()
	return node


func recycle_effect(node: MeshInstance3D) -> void:
	node.hide()
	if effect_pool.size() < MAX_FX:
		effect_pool.append(node)
	else:
		node.queue_free()


func damage_text(position: Vector3, amount: float, tick: int, color: Color, body_radius := 0.0) -> void:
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
	# Billboard offsets are in glyph pixels. Clear the body and half the glyph, even from above.
	label.offset.y = (body_radius + 0.12) / label.pixel_size + label.font_size * 0.5 if body_radius > 0.0 else 0.0
	label.position = position + Vector3.UP * 0.22
	label.show()
	floaters[cell] = {"node": label, "amount": amount, "from": position, "start": tick, "until": tick + 36}
	record_first_render("first_visible_damage_text_tick")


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
	var bolts := 0
	var blasts := 0
	for projectile: Dictionary in game.jobs:
		var p: Vector3 = game.projectile_position(projectile, game.tick)
		if not field_visible(p):
			continue
		if projectile["kind"] == "blast":
			if blasts < PROJECTILE_LIMIT:
				blast_batch.set_instance_transform(blasts, Transform3D(blast_basis, p))
				blasts += 1
		elif bolts < PROJECTILE_LIMIT:
			bolt_batch.set_instance_transform(bolts, Transform3D(bolt_basis, p))
			bolts += 1
	if bolt_batch.visible_instance_count != bolts:
		bolt_batch.visible_instance_count = bolts
		if bolts > 0:
			record_first_render("first_visible_bolt_tick")
	if blast_batch.visible_instance_count != blasts:
		blast_batch.visible_instance_count = blasts
		if blasts > 0:
			record_first_render("first_visible_blast_tick")


func advance_effects(changed_visibility: bool) -> void:
	if game.tick <= water_jet_until:
		water_jet_material.set_shader_parameter("t", fposmod(float(game.tick) * Rules.TICK_SECONDS, 1.0))
	for index: int in range(effects.size() - 1, -1, -1):
		var effect := effects[index]
		var node: MeshInstance3D = effect["node"]
		var direct_impact := effect.has("impact_cue")
		var expired: bool = game.tick >= int(effect["until"])
		var body: Dictionary = {}
		var body_contact := Vector3.ZERO
		if not expired and effect.has("body_id"):
			body = forces.units.get(effect["body_id"], {})
			if body.is_empty():
				expired = true
			else:
				var at: Vector3 = body["position"]
				body_contact = at + effect["body_offset"]
				expired = not field_visible(at) or not field_visible(body_contact)
		elif not expired and changed_visibility:
			if effect.has("line_from"):
				var clipped := visible_span(effect["line_from"], effect["line_to"])
				expired = clipped.size() < 2 or clipped[0].distance_squared_to(clipped[1]) < 0.00001
				if not expired:
					place_tracer(node, clipped[0], clipped[1], effect["width"])
			elif effect.has("water_from"):
				var clipped := visible_span(effect["water_from"], effect["water_to"])
				expired = clipped.size() < 2 or clipped[0].distance_squared_to(clipped[1]) < 0.00001
				if not expired:
					place_water_stream(node, clipped[0], clipped[1], effect["width"])
			elif direct_impact:
				expired = not field_visible(effect["origin"]) or not world.is_cell_visible(effect["visibility_cell"])
			else:
				expired = not field_visible(effect.get("origin", node.position))
		if expired:
			remove_effect(index)
		elif not body.is_empty():
			place_body_impact(effect, body_contact, body, game.tick)
		elif direct_impact:
			place_surface_impact(effect, game.tick)
		elif effect.has("flight_from"):
			var progress := float(game.tick - int(effect["start"])) / float(int(effect["until"]) - int(effect["start"]))
			place_office_flight(effect, progress)
			if not field_visible(node.global_position):
				remove_effect(index)
		elif effect.has("start"):
			var progress := float(game.tick - int(effect["start"])) / float(int(effect["until"]) - int(effect["start"]))
			var scale := float(effect["size"]) * lerpf(0.54, 1.12, progress)
			var point: Vector3 = effect["origin"]
			node.position = point + Vector3.UP * (0.55 * scale * progress * (1.0 - progress))
			node.scale = Vector3(scale, scale * (1.0 - progress * 0.75), scale)
	for cell: Vector2i in floaters.keys():
		var effect: Dictionary = floaters[cell]
		if game.tick >= int(effect["until"]) or not field_visible(effect["from"]):
			var label: Label3D = effect["node"]
			label.hide()
			label_pool.append(label)
			floaters.erase(cell)
		else:
			var p: Vector3 = effect["from"]
			effect["node"].position = p + Vector3.UP * (0.18 + 0.006 * (game.tick - int(effect["start"])))


func remove_effect(index: int) -> void:
	var effect := effects[index]
	recycle_effect(effect["node"])
	if effect.has("impact_cue"):
		direct_impact_count -= 1
	effects.remove_at(index)
