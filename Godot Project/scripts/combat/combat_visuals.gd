extends Node3D

signal sound_requested(id: String)

const Content := preload("res://scripts/progression/progression_content.gd")

const Art := preload("res://scripts/core/art.gd")
const Rules := preload("res://scripts/combat/combat_rules.gd")
const ShotFeel := preload("res://scripts/combat/shot_feel.gd")
const MuzzleFX := preload("res://scripts/combat/muzzle_fx.gd")
const StructureFX := preload("res://scripts/combat/structure_fx.gd")
const CombatWorld := preload("res://scripts/world/world.gd")
const SpeechFx := preload("res://scripts/combat/office_speech_fx.gd")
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
# 枪口特效有独立的池。它和"受击/曳光"的池分开：
# 枪口在枪身上，受击在目标身上，两者位置不同，不该互相挤占额度。
# 独立池也让枪口层数增加时不会破坏 MAX_FX 的既有契约。
const MAX_MUZZLE_FX := 24
const FLASH_LENGTH := 0.15
# 建筑受击特效的放大系数。
#
# 实战相机的视野宽 16.2m，而一栋墙只有约 0.8m 宽。
# 按真实尺寸生成的碎片在那个视距下只有几像素，等于没做。
# 所以这里统一放大，让受击反馈在实战视野里能一眼看见。
#
# 2.4 倍让碎片落在 0.3–0.6m —— 相当于墙上炸开一个手掌大的坑。
const STRUCTURE_FX_SCALE := 2.4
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
# 敌人受击的视觉签名：每类敌人有自己的碎裂方式与材质感。
# kind: burst 爆裂 / chunk 厚重崩裂 / shard 锐利细片 / dust 尘土 / ember 余烬
const ENEMY_IMPACT := {
	"soldier": {"chips": 4, "size": 1.00, "life": 18, "kind": "burst", "trail": 0.00, "ring": 0.00, "tint": "fff2d6"},
	"medium": {"chips": 5, "size": 1.15, "life": 20, "kind": "burst", "trail": 0.12, "ring": 0.00, "tint": "ffe6c4"},
	"heavy": {"chips": 6, "size": 1.45, "life": 26, "kind": "chunk", "trail": 0.00, "ring": 0.22, "tint": "f4d3ae"},
	"ranged": {"chips": 6, "size": 0.85, "life": 14, "kind": "shard", "trail": 0.00, "ring": 0.00, "tint": "f6e0f0"},
	"sapper": {"chips": 7, "size": 1.05, "life": 22, "kind": "dust", "trail": 0.00, "ring": 0.00, "tint": "d8bf88"},
	"boss": {"chips": 8, "size": 1.70, "life": 32, "kind": "chunk", "trail": 0.16, "ring": 0.42, "tint": "f7c6a0"},
	"demon": {"chips": 8, "size": 1.55, "life": 30, "kind": "ember", "trail": 0.10, "ring": 0.36, "tint": "c6a6e0"},
}
# 结构体受击的视觉签名：按材质区分。
const STRUCTURE_IMPACT := {
	"wall": {"chips": 6, "size": 1.00, "life": 20, "tint": "c9a06a", "kind": "wood", "sound": "structure_wood"},
	"base": {"chips": 7, "size": 1.15, "life": 22, "tint": "d8d2c0", "kind": "cloth", "sound": "structure_cloth"},
	"tower": {"chips": 5, "size": 1.00, "life": 18, "tint": "b6c1c5", "kind": "device", "sound": "structure_device"},
}
# 塔受击的视觉签名：按装置形态区分材质。
const TOWER_IMPACT := {
	"form.basic": {"tint": "f4efdc", "kind": "paper", "sound": "tower_paper"},
	"form.shotgun": {"tint": "9fd4e8", "kind": "water", "sound": "tower_water"},
	"form.extractor": {"tint": "6f4429", "kind": "coffee", "sound": "tower_coffee"},
	"form.lookout": {"tint": "d6ecf4", "kind": "glass", "sound": "tower_glass"},
	"form.gatling": {"tint": "e8b06a", "kind": "gear", "sound": "tower_gear"},
	"form.sniper": {"tint": "c9b6f0", "kind": "prism", "sound": "tower_prism"},
}
# 伤害数字样式表。
# scale 字号倍率 / pop 弹出起始缩放 / drift 水平散开幅度（米）/ life 存活 tick
const FLOAT_STYLES := {
	"normal": {"color": "ff9c52", "scale": 1.00, "pop": 1.30, "drift": 0.10, "life": 36},
	"critical": {"color": "ffe08a", "scale": 1.35, "pop": 1.55, "drift": 0.16, "life": 40},
	"kill": {"color": "fff4d6", "scale": 1.20, "pop": 1.60, "drift": 0.14, "life": 44},
	"structure": {"color": "8fb8d6", "scale": 1.00, "pop": 1.25, "drift": 0.08, "life": 34},
	"structure_critical": {"color": "e87562", "scale": 1.15, "pop": 1.45, "drift": 0.10, "life": 36},
	"player": {"color": "f68172", "scale": 1.15, "pop": 1.40, "drift": 0.12, "life": 34},
	"blocked": {"color": "9aa3a8", "scale": 0.90, "pop": 1.00, "drift": 0.00, "life": 28},
}
# 防御塔的开火音效。塔不能占用玩家的前景声道，所以走环境轮转声道。
const tower_shot_sounds := {
	"form.basic": "tower_basic",
	"form.shotgun": "tower_shotgun",
	"form.gatling": "tower_gatling",
	"form.sniper": "tower_sniper",
}
# 伤害数字的弹出与淡出阶段。
const FLOAT_POP_TICKS := 8
const FLOAT_FADE_TICKS := 16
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
# 枪口特效单独放一个数组 —— 它不占用 MAX_FX 的共享额度，
# 所以"共享池已满时不再新增接触反馈"的既有契约不受影响。
var muzzle_effects: Array[Dictionary] = []
var direct_impact_count := 0
var bolt_batch: MultiMesh
var blast_batch: MultiMesh
var bolt_basis := Basis(Vector3.UP, PI / 4.0).scaled(Vector3.ONE * 0.085)
var blast_basis := Basis(Vector3.UP, PI / 4.0).scaled(Vector3.ONE * 0.15)
var effect_pool: Array[MeshInstance3D] = []
var muzzle_pool: Array[MeshInstance3D] = []
# 当前活跃的枪口特效数量。独立于 effects.size()。
var muzzle_effect_count := 0
var label_pool: Array[Label3D] = []
var box: BoxMesh
var ring: TorusMesh
var rubble: ArrayMesh
var paper_pellet: ArrayMesh
var speech: SpeechFx
var impact_meshes: Dictionary = {}
# 受击碎屑模型的缓存。key 为 "kind:chips:tint"。
var chip_meshes: Dictionary = {}
# 枪口特效各层的模型缓存。
# key: "flash:star|lance|cone|dot" / "bloom" / "smoke" / "wisp" / "ring" / "embers:<weapon>"
var muzzle_meshes: Dictionary = {}
# 建筑受击特效的模型缓存。
# key: "spall:<kind>:<chips>" / "sparks:<count>" / "dust:<count>" / "glint" / "scorch"
var structure_fx_meshes: Dictionary = {}
var fall_marks: MultiMesh
var fall_positions := PackedVector3Array()
var fall_radii := PackedFloat32Array()
var fall_expiry := PackedInt32Array()
var fall_angles := PackedFloat32Array()
var fall_count := 0
var fall_tint := Color.WHITE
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
	speech = SpeechFx.new()
	speech.setup(world)
	add_child(speech)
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
	build_impact_chip_cache()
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
	speech.prepare_pool()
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
	var speech_glyphs := speech.warmup_label()
	speech_glyphs.position.y = -0.16
	speech_glyphs.scale = Vector3.ONE * 0.66
	preview.add_child(speech_glyphs)
	var impact_preview_x := -2.0
	for mesh: ArrayMesh in impact_meshes.values():
		prewarm_effect(preview, mesh, material(Color.WHITE, true), Vector3(impact_preview_x, 0.94, 0))
		impact_preview_x += 0.5
	# 枪口特效的各层也要预热，否则第一枪会有卡顿。
	for key: String in muzzle_meshes.keys():
		var mesh: ArrayMesh = muzzle_meshes[key]
		if key == "smoke" or key == "wisp":
			prewarm_effect(preview, mesh, new_smoke_material(), Vector3(impact_preview_x, 0.94, 0))
		else:
			prewarm_effect(preview, mesh, material(Color.WHITE, true), Vector3(impact_preview_x, 0.94, 0))
		impact_preview_x += 0.35
		if impact_preview_x > 2.4:
			impact_preview_x = -2.0
	# 建筑受击特效同样预热。
	for key: String in structure_fx_meshes.keys():
		var mesh: ArrayMesh = structure_fx_meshes[key]
		prewarm_effect(preview, mesh, material(Color.WHITE, true), Vector3(impact_preview_x, 0.94, 0))
		impact_preview_x += 0.35
		if impact_preview_x > 2.4:
			impact_preview_x = -2.0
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


func material(color: Color, vertex: bool = false, no_depth := false) -> Material:
	var key := color.to_html() + str(vertex) + str(no_depth)
	if materials.has(key):
		return materials[key]
	var mat := StandardMaterial3D.new()
	mat.albedo_color = color
	mat.vertex_color_use_as_albedo = vertex
	mat.roughness = 0.83
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.no_depth_test = no_depth
	materials[key] = mat
	return mat


## 枪口特效专用的材质。**关闭背面剔除**。
##
## 为什么必须关：枪口焰的方向是沿弹道（looking_at(direction)），
## 不是朝向相机。玩家从枪口斜后方看时，闪光片子的正面朝向另一边，
## 配合默认的 CULL_BACK 就会**整片消失** —— 表现为"换个视角特效就没了"。
##
## 背面剔除只对**薄片**才有意义。枪口焰本来就是发光体，
## 看到它的"里侧"完全正常，所以关掉剔除是最贴物理的。
func muzzle_material(color: Color, vertex := false) -> Material:
	var key := "muzzle:" + color.to_html() + str(vertex)
	if materials.has(key):
		return materials[key]
	var mat := StandardMaterial3D.new()
	mat.albedo_color = color
	mat.vertex_color_use_as_albedo = vertex
	mat.roughness = 0.83
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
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


## 预生成所有受击碎屑模型。碎片数与形态都是固定的，所以可以在启动时一次性建好。
func build_impact_chip_cache() -> void:
	for kind: String in ENEMY_IMPACT:
		var spec: Dictionary = ENEMY_IMPACT[kind]
		chip_meshes["enemy:" + kind] = impact_chip_model(String(spec["kind"]), int(spec["chips"]),
			Color(String(spec["tint"])))
	for kind: String in STRUCTURE_IMPACT:
		var spec: Dictionary = STRUCTURE_IMPACT[kind]
		chip_meshes["structure:" + kind] = impact_chip_model(String(spec["kind"]), int(spec["chips"]),
			Color(String(spec["tint"])))
	for form: String in TOWER_IMPACT:
		var spec: Dictionary = TOWER_IMPACT[form]
		chip_meshes["tower:" + form] = impact_chip_model(String(spec["kind"]), 5,
			Color(String(spec["tint"])))
	build_muzzle_mesh_cache()
	build_structure_fx_cache()


## 预生成枪口特效的各层模型。
##
## 每把武器的余烬数量与形状都写在 shot_feel.gd 里，所以按需建好即可。
func build_muzzle_mesh_cache() -> void:
	muzzle_meshes["bloom"] = MuzzleFX.muzzle_bloom_mesh(Color("fff3d2"))
	muzzle_meshes["smoke"] = MuzzleFX.muzzle_smoke_mesh(Color("d8cfc0"))
	muzzle_meshes["wisp"] = MuzzleFX.muzzle_wisp_mesh(Color("cfc6b8"))
	muzzle_meshes["ring"] = MuzzleFX.muzzle_ring_mesh(Color("ffe0a8"))
	# 防御塔的出口闪光。它比玩家的弱一档，但形状语言一致。
	muzzle_meshes["flash:tower"] = MuzzleFX.muzzle_flash_mesh("dot", Color("ffe9c0"), Color("fffaf0"))
	for weapon: String in ShotFeel.WEAPONS:
		var feel: Dictionary = ShotFeel.WEAPONS[weapon]
		# 每把武器的闪光用自己的颜色 —— 狙击是冷白，手枪是暖黄。
		# 颜色烧进网格里，所以需要按武器各建一份。
		var shape := String(feel.get("muzzle", "star"))
		muzzle_meshes["flash:" + weapon] = MuzzleFX.muzzle_flash_mesh(shape,
			Color(String(feel.get("muzzle_tint", "ffd9a0"))),
			Color(String(feel.get("muzzle_core", "fff6e2"))))
		var count := int(feel.get("muzzle_embers", 0))
		if count <= 0:
			continue
		muzzle_meshes["embers:" + weapon] = MuzzleFX.muzzle_ember_mesh(count,
			Color(String(feel.get("muzzle_tint", "ffc97b"))),
			Color(String(feel.get("muzzle_core", "fff6e2"))))
## 药烟的半透明材质。
##
## 每个烟团需要**独立**的一份材质，因为 alpha 是每帧单独淡出的，
## 共享材质会让所有烟团一起变透明。
func new_smoke_material() -> StandardMaterial3D:
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color("d8cfc0", 0.88)
	mat.vertex_color_use_as_albedo = true
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	return mat


## 预生成建筑受击特效的模型。
##
## 只按实际用到的 (kind, chips) 组合建，避免产生没人用的网格。
func build_structure_fx_cache() -> void:
	for key: String in ShotFeel.STRUCTURE_FEEL:
		var feel: Dictionary = ShotFeel.STRUCTURE_FEEL[key]
		var kind := String(feel["kind"])
		var chips := int(feel["chips"])
		var spall_key := "spall:" + kind + ":" + str(chips)
		if not structure_fx_meshes.has(spall_key):
			structure_fx_meshes[spall_key] = StructureFX.spall_mesh(kind, chips, Color(String(feel["tint"])))
		var sparks := int(feel["sparks"])
		if sparks > 0:
			var spark_key := "sparks:" + str(sparks)
			if not structure_fx_meshes.has(spark_key):
				structure_fx_meshes[spark_key] = StructureFX.spark_burst_mesh(sparks, Color("ffd27a"), Color("fff4d2"))
		var dust := int(feel["dust"])
		if dust > 0:
			var dust_key := "dust:" + str(dust)
			if not structure_fx_meshes.has(dust_key):
				structure_fx_meshes[dust_key] = StructureFX.dust_puff_mesh(dust, Color("b9ae9a"))
	if not structure_fx_meshes.has("glint"):
		structure_fx_meshes["glint"] = StructureFX.hit_glint_mesh(Color("fff0cc"))
	if not structure_fx_meshes.has("scorch"):
		structure_fx_meshes["scorch"] = StructureFX.scorch_mark_mesh(Color("6b5b49"))
	if not structure_fx_meshes.has("rubble"):
		structure_fx_meshes["rubble"] = StructureFX.rubble_dust_mesh(7, Color("a89c88"))



## 敌人/结构体受击的碎裂模型。kind 决定碎片的形状语言。
##
## burst 十字爆裂 / chunk 厚重块状 / shard 锐利细片 / dust 尘土上飘 / ember 余烬
## wood 木屑 / cloth 布料 / device 金属装置 / paper 纸屑 / water 水花
## coffee 咖啡液 / glass 玻璃 / gear 齿轮火花 / prism 棱镜
func impact_chip_model(kind: String, chips: int, tint: Color) -> ArrayMesh:
	var model := Art.Geometry.new()
	var ink := Color("38241d")
	for index in chips:
		var angle := TAU * float(index) / float(maxi(chips, 1)) + float(index) * 0.37
		var axis := Vector2.from_angle(angle)
		match kind:
			"chunk":
				# 厚重块状：短而宽，保留更久。
				impact_block_chip(model, axis * 0.20, angle, Vector2(0.15, 0.115), tint, ink)
			"shard":
				# 锐利细片：细长高速。
				impact_block_chip(model, axis * 0.24, angle, Vector2(0.26, 0.038), tint, ink)
			"dust":
				# 尘土：小而钝，向上飘。
				impact_block_chip(model, axis * 0.16, angle, Vector2(0.10, 0.085), tint, ink)
			"ember":
				# 余烬：小块，带向上偏移。
				impact_block_chip(model, axis * 0.22, angle, Vector2(0.12, 0.075), tint, ink)
			"wood":
				impact_block_chip(model, axis * 0.19, angle, Vector2(0.19, 0.052), tint, ink)
			"cloth":
				impact_block_chip(model, axis * 0.15, angle, Vector2(0.13, 0.10), tint, ink)
			"paper":
				impact_block_chip(model, axis * 0.20, angle, Vector2(0.20, 0.026), tint, ink)
			"water":
				impact_block_chip(model, axis * 0.18, angle, Vector2(0.13, 0.088), tint, ink)
			"coffee":
				impact_block_chip(model, axis * 0.17, angle, Vector2(0.12, 0.10), tint, ink)
			"glass":
				impact_block_chip(model, axis * 0.23, angle, Vector2(0.21, 0.030), tint, ink)
			"gear":
				impact_block_chip(model, axis * 0.20, angle, Vector2(0.14, 0.072), tint, ink)
			"prism":
				impact_block_chip(model, axis * 0.21, angle, Vector2(0.17, 0.055), tint, ink)
			_:
				# burst：默认的十字爆裂。
				impact_block_chip(model, axis * 0.22, angle, Vector2(0.19, 0.086), tint, ink)
	return model.mesh()


## 一片碎屑：外框用墨色勾边，内芯用亮色。
func impact_block_chip(model: Art.Geometry, center: Vector2, angle: float, size: Vector2, fill: Color, ink: Color) -> void:
	var direction := Vector2.from_angle(angle)
	var along := direction * size.x
	var across := Vector2(-direction.y, direction.x) * size.y
	impact_chip_quad(model, center, along, across, 0.0, ink)
	impact_chip_quad(model, center, along * 0.66, across * 0.58, 0.008, fill)


func impact_chip_quad(model: Art.Geometry, center: Vector2, along: Vector2, across: Vector2, depth: float, tint: Color) -> void:
	var tail := center - along * 0.5
	var crest := center - along * 0.08 + across * 0.5
	var tip := center + along * 0.5
	var lip := center - along * 0.08 - across * 0.5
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
	var impact: Vector3 = event["impact"]
	var tick: int = event["tick"]
	var weapon: String = event["weapon"]
	var pellet := int(event.get("pellet_index", 0))
	var terrain: Dictionary = event["terrain"]
	var terrain_point: Vector3 = terrain.get("position", Vector3.INF)
	var terrain_visible := not terrain.is_empty() and world.is_cell_visible(terrain["cell"]) and field_visible(terrain_point)
	var body_hit := not String(event["hit_id"]).is_empty()
	var fallback_visible := bool(event.get("hit_visible", false)) if body_hit else terrain_visible
	var contact_visible := bool(event.get("contact_visible", fallback_visible)) and field_visible(impact)
	# An actual player contact alone can grant feedback beyond scouting.
	var confirmed_contact := bool(event.get("contact_feedback", false)) and impact.is_finite() \
		and (body_hit or not terrain.is_empty())
	var show_contact := confirmed_contact or contact_visible
	var hidden_contact := confirmed_contact and not contact_visible
	var shown_impact: Vector3 = event["end"]
	if show_contact:
		shown_impact = impact
	elif terrain_visible:
		shown_impact = terrain_point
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
	event["speech_queued"] = false
	event["speech_impact_queued"] = false
	var reduced: bool = game.reduce_flash()
	# 枪口特效与飞行符号。
	#
	# 这一段曾经被"说话字形"改写整段替换掉了 —— 队友把表现层从
	# 枪口焰 + 曳光弹换成了飞行符号，于是**开火的手感整个消失**：
	# 只剩一个符号从枪口飞出去，枪口本身没有任何火光、烟、余烬。
	# 现在把枪口层接回来，与说话字形**并存**：
	#   说话字形 = 弹道（这颗子弹去哪）
	#   枪口特效 = 枪口（这一枪是从哪打出去的）
	# 两者回答不同的问题，所以不冲突。
	#
	# 枪口位置用 muzzle_origin（沿弹道推出枪管长度），
	# 而不是 pivot（角色中心）—— 否则火光会出现在角色肚子里。
	#
	# 注意：玩家射出的子弹**不再画曳光线**。符号本身就是弹道表现，
	# 再叠一条实心光线会变成"两只手都在开枪"，读起来是重复的。
	# 曳光线仍然用于防御塔射击、敌人瞄准预警等非玩家弹道。
	if pellet == 0:
		# 完整的枪口特效层：辉光 + 星芒焰 + 余烬 + 药烟 + 余烟 + 冲击环。
		event["flash_queued"] = muzzle_burst(muzzle_point(event), shown_impact, tick, weapon)
	var duration := 0
	if pellet == 0 or (not reduced and pellet in [3, 4, 7, 8]):
		# The shot supplies the mouth pose separately from its rule-ray origin.
		var mouth: Vector3 = event.get("speech_origin", event["origin"])
		var ray_origin: Vector3 = event.get("pivot", Vector3.INF)
		duration = speech.flight(mouth, shown_impact, tick, pellet, weapon, reduced, ray_origin, show_contact, confirmed_contact)
		event["speech_queued"] = duration > 0
		if duration > 0:
			record_first_render("first_visible_speech_tick")
	if pellet == 0 and not reduced and show_contact and not cue.is_empty():
		event["speech_impact_queued"] = speech.emphasis(impact, direction, tick, maxi(0, duration - 2), hidden_contact)
	if show_contact and IMPACT_TICKS.has(cue):
		var cell: Vector2i = forces.camp["cell"] if cue == "camp" else terrain.get("cell", Rules.NO_CELL)
		event["impact_fx_queued"] = surface_impact(cue, impact, direction, cell, tick, hidden_contact)
	elif hidden_contact and cue in ["body_hit", "kill"]:
		# A hidden employee gets a fixed mark at the touch, never a tracked body effect.
		event["impact_fx_queued"] = surface_impact("blind_body", impact, direction, world.cell_at(impact), tick, true)
	var actual_damage := float(event.get("contact_damage", 0.0))
	var soil_contact := String(event.get("kind", "")) == "soil"
	if actual_damage > 0.0 and (hidden_contact or (contact_visible and soil_contact)):
		var style := "structure" if soil_contact else ("kill" if cue == "kill" else "normal")
		var damage_cell: Vector2i = terrain.get("cell", world.cell_at(impact)) if soil_contact else world.cell_at(impact)
		damage_text(impact, actual_damage, tick, float_style_color(style), 0.0, style,
			damage_cell, str(event.get("contact_id", id)), hidden_contact)


## 枪口位置。
##
## 事件里已经带了 muzzle_origin（combat.gd 沿弹道推出枪管长度算好的）。
## 没有它就退回 pivot —— 宁可火光在枪管根部，也不能没有火光。
func muzzle_point(event: Dictionary) -> Vector3:
	var muzzle: Vector3 = event.get("muzzle_origin", Vector3.INF)
	if muzzle.is_finite():
		return muzzle
	return event.get("pivot", event["origin"])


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


func surface_impact(cue: String, point: Vector3, direction: Vector3, cell: Vector2i, tick: int,
		hidden_contact := false) -> bool:
	if direct_impact_count >= MAX_DIRECT_IMPACTS or effects.size() >= MAX_FX:
		return false
	if not hidden_contact and (not field_visible(point) or not world.is_cell_visible(cell)):
		return false
	var contact := point - direction * 0.006
	var pose: Transform3D
	if cue == "ground":
		pose = Transform3D(Basis.from_scale(Vector3(0.22, 0.0495, 0.22)), contact + Vector3.UP * 0.055)
	elif cue == "blind_body":
		var camera := get_viewport().get_camera_3d()
		var view := camera.global_basis.orthonormalized() if camera else Basis.IDENTITY
		pose = Transform3D(view.scaled_local(Vector3.ONE * 0.81), contact)
	else:
		var up := Vector3.BACK if absf(direction.y) > 0.94 else Vector3.UP
		pose = Transform3D(Basis.looking_at(direction, up), contact)
	var mesh_key := "body_hit_matte" if cue == "blind_body" else cue
	var node := take_effect(impact_meshes.get(mesh_key, ring), Color.WHITE, cue != "ground")
	var life := BODY_IMPACT_TICKS if cue == "blind_body" else int(IMPACT_TICKS[cue])
	var effect := {"node": node, "impact_cue": cue, "impact_pose": pose, "origin": point,
		"visibility_cell": cell, "start": tick, "until": tick + life, "hidden_contact": hidden_contact}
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
	var hidden_contact := bool(effect.get("hidden_contact", false))
	if effect["impact_cue"] == "ground":
		node.material_override = material(Color("a29282") if reduced else Color("c1a082"), false, hidden_contact)
		if reduced:
			pose.basis = pose.basis.scaled_local(Vector3.ONE * 0.82)
		node.transform = pose
		return
	var progress := float(tick - int(effect["start"])) / float(int(effect["until"]) - int(effect["start"]))
	var spread := lerpf(0.78, 1.13, minf(progress * 3.0, 1.0)) * lerpf(1.0, 0.22, progress * progress)
	if reduced:
		spread *= 0.82
	node.material_override = material(REDUCED_IMPACT_TINT if reduced else Color.WHITE, true, hidden_contact)
	pose.origin += pose.basis.z * (0.035 * progress)
	pose.basis = pose.basis.scaled_local(Vector3(spread, spread * lerpf(1.0, 0.44, progress), spread))
	node.transform = pose


func tower_shot(id: String, from: Vector3, to: Vector3, tick: int) -> void:
	var tower: Dictionary = structures.by_id.get(id, {})
	if not field_visible(from) or not field_visible(to):
		return
	var form := String(tower.get("form", ""))
	var start := visual_device_outlet(id, from, to)
	# 塔的开火反馈：出口闪光 + 形态火星 + 冲击环。塔没有"顶枪"，但有炮口后坐。
	tower_muzzle_feedback(form, start, to, tick)
	# 塔的开火音效。此前塔开火完全无声。
	if tower_shot_sounds.has(form):
		sound_requested.emit(String(tower_shot_sounds[form]))
	match form:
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


## 碎片的迸发动画。碎片从受击点向外飞散并缓缓下落。
##
## 方向由 chip_dir 给出 —— 这就是"方向性受击反馈"的来源：
## 碎片朝伤害来源的反方向飞溅，玩家一眼能看出是从哪个方向被打的。
func place_chip_burst(effect: Dictionary, tick: int) -> void:
	var node: MeshInstance3D = effect["node"]
	var span := int(effect["until"]) - int(effect["start"])
	if span <= 0:
		return
	var progress := clampf(float(tick - int(effect["start"])) / float(span), 0.0, 1.0)
	var size := float(effect.get("chip_size", 1.0))
	var direction: Vector3 = effect.get("chip_dir", Vector3.BACK)
	var fall := float(effect.get("chip_fall", 0.55))
	# 飞散：沿受击方向向外，最远 0.12m。
	var travel := direction * (0.12 * progress * (1.0 - progress * 0.4))
	# 下落：受重力影响。
	var drop := Vector3.DOWN * (fall * progress * progress)
	var camera := get_viewport().get_camera_3d()
	var view := camera.global_transform.basis if camera else Basis.IDENTITY
	var angle := Vector2(direction.dot(view.x), direction.dot(view.y)).angle()
	# 先胀后缩，像一次迸发。
	var scale := size * lerpf(0.62, 1.06, smoothstep(0.0, 0.30, progress)) * lerpf(1.0, 0.70, smoothstep(0.55, 1.0, progress))
	if effect.get("structure_layer", "") == "spall":
		scale *= 1.0 - smoothstep(0.66, 1.0, progress)
	node.transform = Transform3D((view * Basis(Vector3.BACK, angle)).scaled_local(Vector3.ONE * scale),
		effect["origin"] + travel + drop)


## 防御塔的开火反馈。塔没有"顶枪"，但有出口闪光、形态火星与冲击环。
##
## 形态决定火星的材质：纸屑 / 水花 / 咖啡液 / 玻璃 / 齿轮火花 / 棱镜。
func tower_muzzle_feedback(form: String, from: Vector3, to: Vector3, tick: int) -> void:
	var feel := ShotFeel.tower(form)
	var ring_radius := float(feel.get("ring", 0.0))
	if effects.size() >= SCUFF_LIMIT:
		return
	var heading := to - from
	var distance := heading.length()
	if distance < 0.004:
		return
	var direction := heading / distance
	var up := Vector3.BACK if absf(direction.y) > 0.94 else Vector3.UP
	var facing := Basis.looking_at(direction, up)
	# 出口闪光：塔的闪光比玩家小一号，且不受 low_flash 完全抑制（否则"塔开火了"就消失了）。
	# 用星芒形状而不是旧的一根锥管 —— 塔的喷口也要有"爆"的读法。
	var flash_size := 0.62
	var flash_ticks := 4
	if not game.reduce_flash():
		var node := take_muzzle_effect(muzzle_meshes["flash:tower"], Color.WHITE, true)
		if node != null:
			var depth := minf(flash_size, distance / FLASH_LENGTH)
			node.transform = Transform3D(facing.scaled_local(Vector3.ONE * depth), from)
			muzzle_effects.append({"node": node, "origin": from, "until": tick + flash_ticks, "muzzle_layer": "tower_flash"})
		# The water outlet uses the teammate's expanding cloud as a small mist accent.
		if form == "form.shotgun":
			var mist := take_muzzle_effect(muzzle_meshes["smoke"], Color.WHITE, true)
			if mist != null:
				mist.material_override = new_smoke_material()
				mist.transform = Transform3D(facing.scaled_local(Vector3.ONE * 0.28), from)
				muzzle_effects.append({"node": mist, "origin": from, "start": tick, "until": tick + 12,
					"muzzle_layer": "smoke", "smoke_scale": 0.14})
	# 形态火星：使用对应材质的碎屑模型。
	var mesh: Mesh = chip_meshes.get("tower:" + form)
	if mesh != null:
		var chips := take_effect(mesh, Color.WHITE, true)
		var camera := get_viewport().get_camera_3d()
		var view := camera.global_transform.basis if camera else Basis.IDENTITY
		var angle := Vector2(direction.dot(view.x), direction.dot(view.y)).angle()
		chips.transform = Transform3D((view * Basis(Vector3.BACK, angle)).scaled_local(Vector3.ONE * 0.72), from)
		effects.append({"node": chips, "origin": from, "start": tick, "until": tick + 10,
			"chip_size": 0.72, "chip_dir": direction, "chip_fall": 0.35})
	# 冲击环：轻量版。
	if ring_radius > 0.01 and effects.size() < SCUFF_LIMIT:
		pulse(from, ring_radius, Color(String(feel.get("color", "ffffff"))), tick, 9)
	# 创伤值震动：塔开火也要有震感，但比玩家轻。
	var trauma := float(feel.get("trauma", 0.0))
	if trauma > 0.0:
		game.add_shake(trauma * 0.25)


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


## 完整的枪口特效层。
##
## 一次开火会叠出 6 个层，按武器参数各自开关：
##   bloom  → 药饼辉光（极短的亮盘，火药点燃的瞬间）
##   flash  → 星芒/长矛/宽口焰（主视觉）
##   embers → 前向飞散的余烬火星
##   smoke  → 药烟（膨胀、上飘、淡出）
##   wisp   → 余烟（飘得更远更淡）
##   ring   → 空气冲击环（朝目标方向扩散）
##
## 所有层的模型都在启动时建好并缓存，运行时只改变换与缩放。
func muzzle_burst(from: Vector3, to: Vector3, tick: int, weapon: String) -> bool:
	var heading := to - from
	var distance := heading.length()
	if distance < 0.004 or not field_visible(from):
		return false
	var feel := ShotFeel.weapon(weapon)
	var direction := heading / distance
	var up := Vector3.BACK if absf(direction.y) > 0.94 else Vector3.UP
	var facing := Basis.looking_at(direction, up)
	var reduced: bool = game.reduce_flash()
	# 减少闪烁时保留 25% 幅度与 2 tick 的暗淡闪光，而不是完全删除。
	# 完全删除会让"我开火了"这件事消失，比"闪得太厉害"更糟。
	var flash_scale := float(feel.get("muzzle_flash_scale", 1.0)) * (0.25 if reduced else 1.0)
	var flash_ticks := mini(int(feel.get("muzzle_flash_ticks", 6)), 2) if reduced else int(feel.get("muzzle_flash_ticks", 6))
	var ring_scale := float(feel.get("muzzle_ring_scale", 1.0)) * (0.35 if reduced else 1.0)
	var ring_ticks := mini(int(feel.get("muzzle_ring_ticks", 8)), 4) if reduced else int(feel.get("muzzle_ring_ticks", 8))

	# 药饼辉光：贴在枪口的一枚亮盘。
	var bloom := float(feel.get("muzzle_bloom", 0.0))
	if bloom > 0.01:
		var bloom_ticks := mini(int(feel.get("muzzle_bloom_ticks", 3)), 2) if reduced else int(feel.get("muzzle_bloom_ticks", 3))
		var node := take_muzzle_effect(muzzle_meshes["bloom"], Color.WHITE, true)
		if node != null:
			node.transform = Transform3D(facing.scaled_local(Vector3.ONE * bloom * flash_scale), from)
			muzzle_effects.append({"node": node, "origin": from, "until": tick + bloom_ticks, "muzzle_layer": "bloom"})

	# 主闪光：形状由武器决定。
	if flash_scale > 0.01 and flash_ticks > 0:
		var node := take_muzzle_effect(muzzle_meshes["flash:" + weapon], Color.WHITE, true)
		if node != null:
			var depth := minf(flash_scale, maxf(0.25, distance / FLASH_LENGTH))
			node.transform = Transform3D(facing.scaled_local(Vector3.ONE * depth), from)
			muzzle_effects.append({"node": node, "origin": from, "until": tick + flash_ticks, "muzzle_layer": "flash"})
			record_first_render("first_visible_flash_tick")

	# 余烬火星：沿弹道前向散射。
	var embers := int(feel.get("muzzle_embers", 0))
	if embers > 0:
		var node := take_muzzle_effect(muzzle_meshes["embers:" + weapon], Color.WHITE, true)
		if node != null:
			var size := float(feel.get("muzzle_ember_scale", 1.0))
			node.transform = Transform3D(facing.scaled_local(Vector3.ONE * size), from)
			muzzle_effects.append({"node": node, "origin": from, "start": tick,
				"until": tick + int(feel.get("muzzle_ember_life", 8)), "chip_size": size,
				"chip_dir": direction, "chip_fall": 0.22, "muzzle_layer": "embers"})

	# 药烟：膨胀并向上飘。SMG/机枪关闭，否则连发时糊住画面。
	var smoke := float(feel.get("muzzle_smoke", 0.0))
	if smoke > 0.01:
		var smoke_ticks := mini(int(feel.get("muzzle_smoke_ticks", 14)), 5) if reduced else int(feel.get("muzzle_smoke_ticks", 14))
		var node := take_muzzle_effect(muzzle_meshes["smoke"], Color.WHITE, true)
		if node != null:
			node.material_override = new_smoke_material()
			node.transform = Transform3D(facing.scaled_local(Vector3.ONE * 0.5), from)
			muzzle_effects.append({"node": node, "origin": from, "start": tick, "until": tick + smoke_ticks,
				"muzzle_layer": "smoke", "smoke_scale": float(feel.get("muzzle_smoke_scale", 1.0))})

	# 余烟：比主烟飘得更远更淡。
	var wisp := float(feel.get("muzzle_wisp", 0.0))
	if wisp > 0.01:
		var wisp_ticks := mini(int(feel.get("muzzle_wisp_ticks", 22)), 8) if reduced else int(feel.get("muzzle_wisp_ticks", 22))
		var node := take_muzzle_effect(muzzle_meshes["wisp"], Color.WHITE, true)
		if node != null:
			node.material_override = new_smoke_material()
			node.transform = Transform3D(facing.scaled_local(Vector3.ONE * 0.6), from + direction * 0.12)
			muzzle_effects.append({"node": node, "origin": from + direction * 0.12, "start": tick,
				"until": tick + wisp_ticks, "muzzle_layer": "wisp"})

	# 空气冲击环：朝目标方向扩散的立环。
	if ring_scale > 0.01 and ring_ticks > 0:
		var node := take_muzzle_effect(muzzle_meshes["ring"], Color.WHITE, true)
		if node != null:
			node.transform = Transform3D(facing.scaled_local(Vector3.ONE * 0.6), from)
			muzzle_effects.append({"node": node, "origin": from, "start": tick, "until": tick + ring_ticks,
				"muzzle_layer": "ring", "ring_scale": ring_scale, "ring_dir": direction})
	return true


## 推进药烟层。药烟膨胀、上飘并淡出。
func place_muzzle_smoke(effect: Dictionary, tick: int) -> void:
	var node: MeshInstance3D = effect["node"]
	var span := int(effect["until"]) - int(effect["start"])
	if span <= 0:
		return
	var progress := clampf(float(tick - int(effect["start"])) / float(span), 0.0, 1.0)
	var base := float(effect.get("smoke_scale", 1.0))
	# 膨胀：先快后慢，像一团被吹开又散掉的烟。
	var grow := lerpf(0.70, 3.10, ease(progress, 0.42))
	var size := base * grow
	node.scale = Vector3(size, size, size * 0.85)
	# 上飘：烟靠热气流往上走，所以越到后期越靠上。
	node.position = effect["origin"] + Vector3.UP * (0.16 * progress * (1.0 - progress * 0.35))
	# 淡出：越到后期越透明。用材质实例自己的 albedo_color，
	# 所以每个烟团需要一份独立材质，不能共享。
	var tint: Color = node.material_override.albedo_color if node.material_override else Color("d8cfc0")
	tint.a = clampf(0.88 * (1.0 - progress), 0.0, 1.0)
	if node.material_override:
		node.material_override.albedo_color = tint


## 推进枪口冲击环。环朝目标方向快速扩张并淡出。
func place_muzzle_ring(effect: Dictionary, tick: int) -> void:
	var node: MeshInstance3D = effect["node"]
	var span := int(effect["until"]) - int(effect["start"])
	if span <= 0:
		return
	var progress := clampf(float(tick - int(effect["start"])) / float(span), 0.0, 1.0)
	var base := float(effect.get("ring_scale", 1.0))
	# 扩张幅度收敛：环是"一瞬间空气被推开"，
	# 扩到 3 倍会变成一个占满半屏的大圈，把枪口本身盖住。
	var grow := lerpf(0.40, 1.90, ease(progress, 0.34))
	var size := base * grow
	var direction: Vector3 = effect.get("ring_dir", Vector3.BACK)
	var up := Vector3.BACK if absf(direction.y) > 0.94 else Vector3.UP
	var facing := Basis.looking_at(direction, up)
	var depth := size * (1.0 - smoothstep(0.70, 1.0, progress))
	node.transform = Transform3D(facing.scaled_local(Vector3(size, size, depth)), effect["origin"])


func soil_feedback(cell: Vector2i, point: Vector3, tick: int, destroyed: bool, generated_sound := true) -> void:
	if not world.is_cell_visible(cell):
		return
	if generated_sound:
		sound_requested.emit("soil_break" if destroyed else "soil")
	scuff(point, tick, 0.74 if destroyed else 0.28, 23 if destroyed else 12, Color.WHITE)


## 结构体受击的完整反馈。按建筑 kind 或塔的 form 区分材质。
##
## 一共叠出 6 层：
##   glint  → 受击瞬间的高光亮点（让"打到了"无法被忽略）
##   spall  → 材质崩落碎片（木屑/布絮/掉漆片/玻璃）
##   sparks → 硬材质迸出的火星
##   dust   → 扬起的粉尘
##   scorch → 留在表面的弹着烧痕
##   groan  → 结构低鸣（听觉）
##
## origin 是伤害来源点，用于让碎片朝受击方向飞溅。Vector3.INF 表示来源未知。
func structure_impact(kind: String, form: String, point: Vector3, origin: Vector3,
		cell: Vector2i, target_id: String, amount: float, destroyed: bool, tick: int,
		health_ratio := 1.0) -> void:
	if not world.is_cell_visible(cell) or not field_visible(point):
		return
	# key 决定材质：塔用 form，建筑用 kind。
	var material_key := form if form.begins_with("form.") else kind
	var spec := ShotFeel.structure(material_key)
	var direction := Vector3.ZERO
	if origin != Vector3.INF:
		direction = point - origin
	var tier_name := ShotFeel.tier(amount, destroyed)
	var weight := impact_weight(tier_name)
	var tint := Color(String(spec.get("tint", "c9a06a")))
	spawn_structure_layers(material_key, spec, point, direction, tick, weight, destroyed, tint)
	# 材质专属音效。
	#
	# 音效 id 必须是完整键 `impact.xxx`，与 field_feedback 的 sound_bank 注册一致。
	# 之前这里发的是裸 id（"structure_wood"），play_sound 里 sounds.has(id) 找不到，
	# 结构体/塔的受击音**全部被静默丢弃**。
	var cue := String(spec.get("sound", "structure_device"))
	if not cue.begins_with("impact."):
		cue = "impact." + cue
	sound_requested.emit(cue if not destroyed else "breach")
	# 重击时叠加结构低鸣 —— 建筑被撼动的声音，与材质的清脆撞击音形成对比。
	if bool(spec.get("groan", false)) and (destroyed or tier_name in ["heavy", "critical", "kill"]):
		sound_requested.emit("impact.structure_groan")
	# 建筑受损也用创伤值震动 —— 玩家资产受损需要立刻被注意到。
	game.add_shake(float(ShotFeel.TRAUMA["structure"]) * weight)
	# 建筑伤害数字：冷蓝，与敌人的暖橙区分战损与战果。
	# 血量低于 30% 转红 —— 濒毁必须一眼可见。
	var style := "structure"
	if destroyed:
		style = "kill"
	elif health_ratio < 0.30:
		style = "structure_critical"
	damage_text(point + Vector3.UP * 0.34, amount, tick, float_style_color(style), 0.30, style, cell, target_id)


## 铺开建筑受击的各层特效。
func spawn_structure_layers(material_key: String, spec: Dictionary, point: Vector3,
		direction: Vector3, tick: int, weight: float, destroyed: bool, tint: Color) -> void:
	if effects.size() >= SCUFF_LIMIT:
		return
	var camera := get_viewport().get_camera_3d()
	var view := camera.global_transform.basis if camera else Basis.IDENTITY
	var heading := direction.normalized() if direction.length_squared() > 0.0001 else Vector3.BACK
	var angle := Vector2(heading.dot(view.x), heading.dot(view.y)).angle()
	var face := view * Basis(Vector3.BACK, angle)
	var reduced: bool = game.reduce_flash()
	var scale := STRUCTURE_FX_SCALE * weight

	# 高光亮点：一枚朝相机的小亮斑，寿命极短。
	var glint_strength := float(spec.get("glint", 0.0))
	if glint_strength > 0.01 and not reduced and effects.size() < SCUFF_LIMIT:
		var node := take_effect(structure_fx_meshes["glint"], Color.WHITE, true)
		node.transform = Transform3D(face.scaled_local(Vector3.ONE * glint_strength * scale), point)
		effects.append({"node": node, "origin": point, "start": tick, "until": tick + 4,
			"chip_size": glint_strength * scale, "structure_layer": "glint"})

	# 材质崩落碎片。
	var kind := String(spec.get("kind", "wood"))
	var chips := int(spec.get("chips", 5))
	var spall_key := "spall:" + kind + ":" + str(chips)
	var spall_mesh: Mesh = structure_fx_meshes.get(spall_key)
	if spall_mesh != null and effects.size() < SCUFF_LIMIT:
		# 注意：scale 里已经含了 weight，这里不要再乘一次 ——
		# 否则碎片会变成 weight²，连轻击都会放大。
		var size := scale
		var life := 18 + int(roundi(6.0 * weight))
		var node := take_effect(spall_mesh, Color.WHITE, true)
		node.transform = Transform3D(face.scaled_local(Vector3.ONE * size), point)
		effects.append({"node": node, "origin": point, "start": tick, "until": tick + life,
			"chip_size": size, "chip_dir": heading, "chip_fall": 0.52,
			"structure_layer": "spall"})

	# 硬材质迸出的火星：各向同性散射，所以没有 chip_dir —— 走自己的推进。
	var sparks := int(spec.get("sparks", 0))
	if sparks > 0 and not reduced and effects.size() < SCUFF_LIMIT:
		var spark_key := "sparks:" + str(sparks)
		var spark_mesh: Mesh = structure_fx_meshes.get(spark_key)
		if spark_mesh != null:
			var node := take_effect(spark_mesh, Color.WHITE, true)
			node.transform = Transform3D(face.scaled_local(Vector3.ONE * scale), point)
			effects.append({"node": node, "origin": point, "start": tick, "until": tick + 12,
				"structure_layer": "sparks", "chip_size": scale})

	# 扬起的粉尘：向上飘散并淡出。
	var dust := int(spec.get("dust", 0))
	if dust > 0 and effects.size() < SCUFF_LIMIT:
		var dust_key := "dust:" + str(dust)
		var dust_mesh: Mesh = structure_fx_meshes.get(dust_key)
		if dust_mesh != null:
			var node := take_effect(dust_mesh, Color.WHITE, true)
			node.transform = Transform3D(face.scaled_local(Vector3.ONE * scale), point)
			effects.append({"node": node, "origin": point, "start": tick, "until": tick + 16,
				"structure_layer": "dust", "chip_size": scale})

	# A short graphic mark at the observed hit position.
	if bool(spec.get("scorch", false)) and not reduced and not destroyed and effects.size() < SCUFF_LIMIT:
		var node := take_effect(structure_fx_meshes["scorch"], Color.WHITE, true)
		node.transform = Transform3D(face.scaled_local(Vector3.ONE * scale * 0.65), point)
		effects.append({"node": node, "origin": point, "start": tick, "until": tick + 18,
			"structure_layer": "scorch", "chip_size": scale * 0.65})

	# 结构崩解：扬起的建筑大尘。
	if destroyed and effects.size() < SCUFF_LIMIT:
		var node := take_effect(structure_fx_meshes["rubble"], Color.WHITE, true)
		node.transform = Transform3D(face.scaled_local(Vector3.ONE * scale * 1.35), point)
		effects.append({"node": node, "origin": point, "start": tick, "until": tick + 30,
			"structure_layer": "rubble", "chip_size": scale * 1.35})


## 推进建筑受击的各层特效。
##
## sparks / dust / rubble 向上飘散；scorch 贴在原地慢慢淡出。
## spall 的碎片飞散交给 place_chip_burst（它带 chip_dir，要朝受击方向散）。
func place_structure_fx(effect: Dictionary, tick: int) -> void:
	var node: MeshInstance3D = effect["node"]
	var layer := String(effect.get("structure_layer", ""))
	# start 必须用 get —— 某些层（如 glint）活得很短，字典里可能没有这个键。
	# 直接 effect["start"] 会在推进帧抛"Invalid access to property 'start'"，
	# 而且这个错误每帧刷一次，直接把打墙的报错刷屏。
	var start := int(effect.get("start", tick))
	var span := int(effect["until"]) - start
	if span <= 0:
		return
	var progress := clampf(float(tick - start) / float(span), 0.0, 1.0)
	var size := float(effect.get("chip_size", 1.0))
	match layer:
		"glint":
			node.scale = Vector3.ONE * size * (1.0 - progress)
		"sparks":
			# 火星：短促地向外飞，快速淡出。
			var spread := lerpf(0.55, 1.30, progress)
			node.scale = Vector3(size * spread, size * spread, size * spread)
			node.position = effect["origin"] + Vector3.UP * (0.09 * progress * progress)
		"dust":
			# 粉尘：膨胀并上飘。
			var grow := lerpf(0.6, 2.1, ease(progress, 0.45))
			node.scale = Vector3(size * grow, size * grow, size * grow)
			node.position = effect["origin"] + Vector3.UP * (0.13 * progress * (1.0 - progress * 0.4))
		"rubble":
			var grow := lerpf(0.7, 2.4, ease(progress, 0.40))
			node.scale = Vector3(size * grow, size * grow, size * grow)
			node.position = effect["origin"] + Vector3.UP * (0.22 * progress * (1.0 - progress * 0.35))
		"scorch":
			node.scale = Vector3.ONE * size * (1.0 - progress)
		_:
			pass


## 统一的命中反馈入口。
##
## 无论命中来自玩家武器、防御塔、爆炸还是敌方单位，都走这里。
## 玩家开火**不**走这里 —— 它已有 visuals.shot() 的精细路径（3 帧碎片 + 剪影闪白）。
##
## kind: "enemy" | "structure"
## tier: "light" | "heavy" | "critical" | "kill"
## direction: 受击方向（由 origin 指向受击点），用于让碎片朝受击方向飞溅。
func impact(kind: String, tier: String, point: Vector3, direction: Vector3,
		cell: Vector2i, target_id: String, form := "") -> void:
	if not field_visible(point):
		return
	# 建筑与塔走新的分层受击系统（glint + 崩落 + 火星 + 粉尘 + 烧痕）。
	# 敌人保留原有的碎屑路径 —— 那是另一套形状语言。
	if kind != "enemy" and not form.is_empty():
		var material_key := form if form.begins_with("form.") else form
		var spec := ShotFeel.structure(material_key)
		var weight := impact_weight(tier)
		spawn_structure_layers(material_key, spec, point, direction, int(game.tick), weight,
			tier == "kill", Color(String(spec.get("tint", "c9a06a"))))
		var trauma := ShotFeel.impact_trauma(tier)
		if trauma > 0.0:
			game.add_shake(trauma * weight)
		return
	var spec := impact_spec(kind, form)
	if spec.is_empty():
		return
	var key := impact_mesh_key(kind, form)
	var mesh: Mesh = chip_meshes.get(key)
	if mesh == null:
		return
	# 分档决定视觉权重：小事件几乎不晃、大事件很猛。
	var weight := impact_weight(tier)
	var tick := int(game.tick)
	if effects.size() < SCUFF_LIMIT:
		spawn_impact_chips(mesh, point, direction, tick, spec, weight)
	var ring_radius := float(spec.get("ring", 0.0)) * weight
	if ring_radius > 0.01:
		pulse(point, ring_radius, Color(String(spec.get("tint", "ffffff"))), tick, 12)
	# 创伤值震动。
	var trauma := ShotFeel.impact_trauma(tier)
	if trauma > 0.0:
		game.add_shake(trauma * weight)


## 取受击碎屑模型的缓存键。
func impact_mesh_key(kind: String, form: String) -> String:
	if kind == "enemy":
		return "enemy:" + form
	if form.begins_with("form."):
		return "tower:" + form
	return "structure:" + form


## 取受击的表现规格。kind 为 enemy 时 form 是敌人种类，structure 时是建筑 kind 或塔的 form。
func impact_spec(kind: String, form: String) -> Dictionary:
	if kind == "enemy":
		return ENEMY_IMPACT.get(form, ENEMY_IMPACT["soldier"])
	if form.begins_with("form."):
		return TOWER_IMPACT.get(form, TOWER_IMPACT["form.basic"])
	return STRUCTURE_IMPACT.get(form, STRUCTURE_IMPACT["wall"])


## 分档的视觉权重。
##
## L0 轻击：基础碎片，不震。
## L1 重击：碎片 ×1.35。
## L2 暴击：碎片 ×1.70。
func impact_weight(tier: String) -> float:
	match tier:
		"critical": return 1.70
		"kill": return 1.45
		"heavy": return 1.35
	return 1.0


## 迸发受击碎片。direction 决定碎片朝受击方向飞溅。
func spawn_impact_chips(mesh: Mesh, point: Vector3, direction: Vector3, tick: int,
		spec: Dictionary, weight: float) -> void:
	var node := take_effect(mesh, Color.WHITE, true)
	var camera := get_viewport().get_camera_3d()
	var view := camera.global_transform.basis if camera else Basis.IDENTITY
	var heading := direction.normalized() if direction.length_squared() > 0.0001 else Vector3.BACK
	# 碎片朝向受击方向，但保持面向相机以便看清。
	var angle := Vector2(heading.dot(view.x), heading.dot(view.y)).angle()
	var size := float(spec.get("size", 1.0)) * weight
	var life := int(roundi(float(spec.get("life", 20)) * lerpf(1.0, 1.25, clampf(weight - 1.0, 0.0, 1.0))))
	node.transform = Transform3D((view * Basis(Vector3.BACK, angle)).scaled_local(Vector3.ONE * size), point)
	effects.append({"node": node, "origin": point, "start": tick, "until": tick + life,
		"chip_size": size, "chip_dir": heading, "chip_fall": 0.55})


func scuff(point: Vector3, tick: int, size: float, duration: int, tint: Color) -> void:
	if effects.size() >= SCUFF_LIMIT or not field_visible(point):
		return
	var node := take_effect(rubble, tint, true)
	node.position = point
	node.rotation = Vector3(0, float(tick % 29) * TAU / 29.0, 0)
	node.scale = Vector3.ONE * size * 0.54
	effects.append({"node": node, "origin": point, "start": tick, "size": size, "until": tick + duration})
	record_first_render("first_visible_debris_tick")


func enemy_fall(point: Vector3, radius: float, tick: int, ordinal: int) -> void:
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
	# 减少闪烁时保留曳光 —— 它是细线而非大面积闪光，且是"我开火了"的关键确认。
	# 改为缩短持续时间，而不是完全删除。
	if from.distance_squared_to(to) < 0.00001 or effects.size() >= MAX_FX:
		return false
	if game.reduce_flash():
		duration = mini(duration, 6)
		width *= 0.75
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


## 取一个枪口特效节点。枪口用**独立**的池，不与受击/曳光抢额度。
##
## 返回空表示池满 —— 那一层就被跳过，枪口特效是"锦上添花"，不该挤掉别的反馈。
func take_muzzle_effect(shape: Mesh, color: Color, vertex := false) -> MeshInstance3D:
	if muzzle_effect_count >= MAX_MUZZLE_FX:
		return null
	var node: MeshInstance3D
	if muzzle_pool.is_empty():
		node = new_effect()
	else:
		node = muzzle_pool.pop_back()
		game.record_metric("transient_meshes_reused")
	node.mesh = shape
	# 用**关闭背面剔除**的材质 —— 枪口焰的朝向是沿弹道而非朝相机，
	# 单面片从斜后方看会整片消失。这里统一走 muzzle_material。
	node.material_override = muzzle_material(color, vertex)
	node.show()
	muzzle_effect_count += 1
	return node


func recycle_muzzle_effect(node: MeshInstance3D) -> void:
	node.hide()
	muzzle_effect_count = maxi(0, muzzle_effect_count - 1)
	if muzzle_pool.size() < MAX_MUZZLE_FX:
		muzzle_pool.append(node)
	else:
		node.queue_free()


func recycle_effect(node: MeshInstance3D) -> void:
	node.hide()
	if effect_pool.size() < MAX_FX:
		effect_pool.append(node)
	else:
		node.queue_free()


## 伤害数字。
##
## style 决定颜色、字号倍率、弹出缩放与散开幅度（见 FLOAT_STYLES）。
## group 区分合并来源：同 group 同格才合并累加，不同来源各自显示。
## cell 传入时按格归置，保证同一格内的不同来源互不覆盖。
func damage_text(position: Vector3, amount: float, tick: int, color: Color, body_radius := 0.0,
		style := "normal", cell := Vector2i(-1, -1), target_id := "", hidden_contact := false) -> void:
	if game.float_density() <= 0 or (not hidden_contact and not field_visible(position)):
		return
	var spec: Dictionary = FLOAT_STYLES.get(style, FLOAT_STYLES["normal"])
	var group := group_for_style(style)
	# 未指定格子时用世界坐标推导，保证浮字仍按位置归置。
	var key := cell if cell.x >= 0 else world.cell_at(position)
	var existing := floaters.get(key, {}) as Dictionary
	var same_visibility := bool(existing.get("hidden_contact", false)) == hidden_contact
	var same_contact := not hidden_contact or String(existing.get("target", "")) == target_id
	if not existing.is_empty() and String(existing.get("group", "")) == group and same_visibility and same_contact:
		# 同来源同格合并累加，避免连续命中刷屏。
		existing["amount"] = float(existing["amount"]) + amount
		existing["node"].text = formatted_damage(float(existing["amount"]))
		existing["until"] = tick + int(spec["life"])
		return
	if not existing.is_empty():
		# 不同来源或暴击/击杀独占：回收旧标签，避免泄漏。
		var stale_label: Label3D = existing["node"]
		stale_label.hide()
		label_pool.append(stale_label)
		floaters.erase(key)
	if floaters.size() >= mini(MAX_TEXT, game.float_density()):
		return
	var label: Label3D
	if label_pool.is_empty():
		label = new_damage_label()
		add_child(label)
	else:
		label = label_pool.pop_back()
	var font_size := maxi(8, roundi(float(game.float_font()) * float(spec["scale"])))
	label.font_size = font_size
	label.modulate = color
	label.no_depth_test = hidden_contact
	label.text = formatted_damage(amount)
	# Billboard offsets are in glyph pixels. Clear the body and half the glyph, even from above.
	label.offset.y = (body_radius + 0.12) / label.pixel_size + label.font_size * 0.5 if body_radius > 0.0 else 0.0
	# 水平散开沿相机右轴，避免俯视角下偏移方向随相机方位歪斜。
	var lateral := float_drift(tick, float(spec["drift"]))
	var base := position + Vector3.UP * 0.22 + camera_right() * lateral
	label.position = base
	label.scale = Vector3.ONE * float(spec["pop"])
	label.show()
	floaters[key] = {"node": label, "amount": amount, "from": position, "base": base,
		"start": tick, "until": tick + int(spec["life"]), "style": style, "group": group,
		"pop": float(spec["pop"]), "lateral": lateral, "hidden_contact": hidden_contact, "target": target_id}
	record_first_render("first_visible_damage_text_tick")


## 浮字的合并分组。普通伤害同组合并，暴击/击杀/建筑各自独立。
func group_for_style(style: String) -> String:
	match style:
		"normal": return "enemy"
		"critical": return "critical"
		"kill": return "kill"
		"structure": return "structure"
		"structure_critical": return "structure_critical"
		"player": return "player"
	return style


## 水平散开偏移。由 tick 派生，保证回放可复现。
func float_drift(tick: int, amount: float) -> float:
	if amount <= 0.0:
		return 0.0
	var unit := float((int(tick) * 37) % 100) / 100.0 - 0.5
	return unit * amount * 2.0


## 相机的右轴，用于屏幕水平方向的散开。
func camera_right() -> Vector3:
	var camera := get_viewport().get_camera_3d()
	if camera:
		return camera.global_transform.basis.x
	return Vector3.RIGHT


## 取样式的颜色。
func float_style_color(style: String) -> Color:
	var spec: Dictionary = FLOAT_STYLES.get(style, FLOAT_STYLES["normal"])
	return Color(String(spec["color"]))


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
	speech.advance(game.tick)
	if game.tick <= water_jet_until:
		water_jet_material.set_shader_parameter("t", fposmod(float(game.tick) * Rules.TICK_SECONDS, 1.0))
	advance_muzzle_effects(changed_visibility)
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
				expired = not bool(effect.get("hidden_contact", false)) \
					and (not field_visible(effect["origin"]) or not world.is_cell_visible(effect["visibility_cell"]))
			else:
				expired = not field_visible(effect.get("origin", node.position))
		if expired:
			remove_effect(index)
		elif not body.is_empty():
			place_body_impact(effect, body_contact, body, game.tick)
		elif direct_impact:
			place_surface_impact(effect, game.tick)
		elif effect.get("structure_layer", "") == "spall":
			# 崩落碎片带 chip_dir，要朝受击方向散开 + 受重力下落。
			# 它不能用 place_structure_fx —— 那条路没有散射逻辑。
			place_chip_burst(effect, game.tick)
		elif effect.has("structure_layer"):
			place_structure_fx(effect, game.tick)
		elif effect.has("chip_dir"):
			place_chip_burst(effect, game.tick)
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
		if game.tick >= int(effect["until"]) \
				or (not bool(effect.get("hidden_contact", false)) and not field_visible(effect["from"])):
			var label: Label3D = effect["node"]
			label.hide()
			label_pool.append(label)
			floaters.erase(cell)
			continue
		advance_float(effect)


## 推进枪口特效层。
##
## 枪口特效走**独立**的数组与池，不占用 MAX_FX 的共享额度。
## 这样"共享池满时不再新增接触反馈"的契约保持不变，
## 同时枪口可以自由叠出 6 层。
func advance_muzzle_effects(changed_visibility: bool) -> void:
	for index: int in range(muzzle_effects.size() - 1, -1, -1):
		var effect := muzzle_effects[index]
		var expired: bool = game.tick >= int(effect["until"])
		if not expired and changed_visibility and effect.has("origin"):
			expired = not field_visible(effect["origin"])
		if expired:
			remove_muzzle_effect(index)
			continue
		match String(effect.get("muzzle_layer", "")):
			"smoke", "wisp":
				place_muzzle_smoke(effect, game.tick)
			"ring":
				place_muzzle_ring(effect, game.tick)
			"embers":
				place_chip_burst(effect, game.tick)
			# "tower_flash" 与 "bloom" 都是静态闪光，只需等它过期。
			_:
				pass


func remove_muzzle_effect(index: int) -> void:
	var effect := muzzle_effects[index]
	recycle_muzzle_effect(effect["node"])
	muzzle_effects.remove_at(index)


## 推进伤害数字的动画：弹出缩放 → 上升 → 淡出。
##
## 只改 label.position / label.pixel_size / label.modulate，**绝不**改 label.offset.y ——
## offset.y 负责避开敌人剪影，是既有测试断言的契约。
## 缩放用 pixel_size 而不是 scale，避免拉伸字形破坏像素锐度。
func advance_float(effect: Dictionary) -> void:
	var node: Label3D = effect["node"]
	var age := float(game.tick - int(effect["start"]))
	var pop := float(effect.get("pop", 1.0))
	# 弹出：前 8 tick 从 pop 缩到 1.0，ease-out。
	var scale := 1.0
	if age < float(FLOAT_POP_TICKS):
		scale = lerpf(pop, 1.0, ease(age / float(FLOAT_POP_TICKS), 0.35))
	node.scale = Vector3.ONE * scale
	# 上升：0–8 tick 快速上移，8–20 tick 减缓，20 tick 后基本停住。
	var rise := 0.0
	if age < 8.0:
		rise += 0.006 * age
	else:
		rise += 0.048 + 0.004 * minf(age - 8.0, 12.0)
	var base: Vector3 = effect.get("base", effect["from"])
	# 略微向远离镜头的方向飘，增强空间感。
	var camera := get_viewport().get_camera_3d()
	var away := Vector3.ZERO
	if camera:
		away = camera.global_transform.basis.z * (0.0016 * age)
	node.position = base + Vector3.UP * rise + away
	# Aggregated hits extend the expiry without restarting the motion.
	var remaining := float(int(effect["until"]) - game.tick)
	var fade := clampf(remaining / float(FLOAT_FADE_TICKS), 0.0, 1.0)
	var base_color: Color = node.modulate
	base_color.a = fade
	node.modulate = base_color


func remove_effect(index: int) -> void:
	var effect := effects[index]
	recycle_effect(effect["node"])
	if effect.has("impact_cue"):
		direct_impact_count -= 1
	effects.remove_at(index)
