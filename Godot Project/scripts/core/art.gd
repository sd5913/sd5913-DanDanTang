extends RefCounted

const OfficeActorDetails := preload("res://scripts/core/office_actor_details.gd")
const OfficeActorInk := preload("res://scripts/core/office_actor_ink.gdshader")
const OfficeDeviceInk := preload("res://scripts/core/office_device_ink.gdshader")
const OfficeOutline := preload("res://scripts/world/office_outline.gd")

const INK := Color("#253b46")
const STEEL := Color("#50717a")
const CANVAS := Color("#548b82")
const CREAM := Color("#d8d1ad")
const AMBER := Color("#e7ad53")
const LEATHER := Color("#80604a")
const PLAYER_BORE_HEIGHT := 0.46
const PISTOL_BORE_LENGTH := 0.181
const SMG_BORE_LENGTH := 0.238
# Temporary held silhouettes stay within the existing SMG muzzle-clearance envelope.
const PLAYER_WEAPON_NODES := {
	"weapon.pistol": &"Pistol",
	"weapon.smg": &"SMG",
	"weapon.shotgun": &"Shotgun",
	"weapon.sniper_rifle": &"SniperRifle",
	"weapon.machine_gun": &"MachineGun",
}
const NEW_PLAYER_WEAPONS := ["weapon.shotgun", "weapon.sniper_rifle", "weapon.machine_gun"]
const NEW_WEAPON_RECOIL := {"weapon.shotgun": 0.069, "weapon.sniper_rifle": 0.061, "weapon.machine_gun": 0.039}

static var baked_material: StandardMaterial3D
static var lit_material: ShaderMaterial
static var _ink_device_materials: Dictionary[StandardMaterial3D, ShaderMaterial] = {}


class Geometry:
	const KEY_LIGHT := Vector3(-0.44, 0.77, 0.46)
	var vertices := PackedVector3Array()
	var normals := PackedVector3Array()
	var colors := PackedColorArray()
	var _bake_light: bool

	func _init(bake_light := true) -> void:
		_bake_light = bake_light

	func triangle(a: Vector3, b: Vector3, c: Vector3, tint: Color) -> void:
		var normal := (c - a).cross(b - a).normalized()
		var strength := 0.64 + 0.37 * maxf(0.0, normal.dot(KEY_LIGHT)) if _bake_light else 1.0
		var shaded := Color(tint.r * strength, tint.g * strength, tint.b * strength, tint.a)
		vertices.append(a)
		vertices.append(b)
		vertices.append(c)
		for index in 3:
			normals.append(normal)
			colors.append(shaded)

	func quad(a: Vector3, b: Vector3, c: Vector3, d: Vector3, tint: Color) -> void:
		triangle(a, b, c, tint)
		triangle(a, c, d, tint)

	func shell(lower: PackedVector3Array, upper: PackedVector3Array, tint: Color) -> void:
		for index in range(1, upper.size() - 1):
			triangle(upper[0], upper[index], upper[index + 1], tint)
			triangle(lower[0], lower[index + 1], lower[index], tint)
		for index in upper.size():
			var next := (index + 1) % upper.size()
			quad(upper[index], lower[index], lower[next], upper[next], tint)

	func block(center: Vector3, size: Vector3, tint: Color, corner := 0.0, top_scale := 1.0) -> void:
		var outline := PackedVector2Array([Vector2(-0.5, -0.5), Vector2(0.5, -0.5), Vector2(0.5, 0.5), Vector2(-0.5, 0.5)])
		if corner > 0.0:
			var inner := 0.5 - corner
			outline = PackedVector2Array([
				Vector2(-inner, -0.5), Vector2(inner, -0.5), Vector2(0.5, -inner), Vector2(0.5, inner),
				Vector2(inner, 0.5), Vector2(-inner, 0.5), Vector2(-0.5, inner), Vector2(-0.5, -inner),
			])
		var lower := PackedVector3Array()
		var upper := PackedVector3Array()
		for position in outline:
			var horizontal := Vector3(position.x * size.x, 0.0, position.y * size.z)
			lower.append(center + horizontal - Vector3.UP * size.y * 0.5)
			upper.append(center + horizontal * top_scale + Vector3.UP * size.y * 0.5)
		shell(lower, upper, tint)

	func tube(from: Vector3, to: Vector3, radius: float, tint: Color, segments := 6, end_scale := 1.0) -> void:
		var axis := (to - from).normalized()
		var side := axis.cross(Vector3.FORWARD).normalized()
		if side.length_squared() < 0.5:
			side = Vector3.RIGHT
		var across := side.cross(axis)
		var lower := PackedVector3Array()
		var upper := PackedVector3Array()
		for index in segments:
			var angle := TAU * float(index) / segments
			var radial := (side * cos(angle) + across * sin(angle)) * radius
			lower.append(from + radial)
			upper.append(to + radial * end_scale)
		shell(lower, upper, tint)

	func mesh() -> ArrayMesh:
		var arrays: Array = []
		arrays.resize(Mesh.ARRAY_MAX)
		arrays[Mesh.ARRAY_VERTEX] = vertices
		arrays[Mesh.ARRAY_NORMAL] = normals
		arrays[Mesh.ARRAY_COLOR] = colors
		var result := ArrayMesh.new()
		result.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
		return result


static func material(color: Color, emissive := false) -> StandardMaterial3D:
	var mat := StandardMaterial3D.new()
	mat.albedo_color = color
	mat.roughness = 0.86
	if emissive:
		mat.emission_enabled = true
		mat.emission = color
		mat.emission_energy_multiplier = 0.5
	return mat

static func box(parent: Node3D, dimensions: Vector3, offset: Vector3, mat: Material) -> MeshInstance3D:
	var surface := BoxMesh.new()
	surface.size = dimensions
	var instance := MeshInstance3D.new()
	instance.mesh = surface
	instance.material_override = mat
	parent.add_child(instance)
	instance.position = offset
	return instance


static func mesh_model(parent: Node3D, model: Mesh, receives_light := false) -> MeshInstance3D:
	if not is_instance_valid(baked_material):
		baked_material = material(Color.WHITE)
		baked_material.vertex_color_use_as_albedo = true
		baked_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	if receives_light and not is_instance_valid(lit_material):
		lit_material = ShaderMaterial.new()
		lit_material.shader = OfficeActorInk
	var view := MeshInstance3D.new()
	view.mesh = model
	view.material_override = lit_material if receives_light else baked_material
	if receives_light:
		OfficeOutline.draw_on(view, &"player")
	view.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	parent.add_child(view)
	return view


static func style_office_device(mesh: MeshInstance3D) -> void:
	for surface in mesh.mesh.get_surface_count():
		var source := mesh.get_active_material(surface) as StandardMaterial3D
		if source == null or source.transparency != BaseMaterial3D.TRANSPARENCY_DISABLED \
				or source.cull_mode != BaseMaterial3D.CULL_DISABLED or source.normal_enabled:
			continue
		mesh.set_surface_override_material(surface, _office_device_finish(source))


static func _office_device_finish(source: StandardMaterial3D) -> ShaderMaterial:
	if not _ink_device_materials.has(source):
		var finish := ShaderMaterial.new()
		finish.shader = OfficeDeviceInk
		finish.set_shader_parameter("source_color_value", source.albedo_color)
		finish.set_shader_parameter("source_texture", source.albedo_texture)
		finish.set_shader_parameter("use_source_texture", source.albedo_texture != null)
		finish.set_shader_parameter("use_source_vertex_color", source.vertex_color_use_as_albedo)
		finish.set_shader_parameter("source_uv_scale", Vector2(source.uv1_scale.x, source.uv1_scale.y))
		finish.set_shader_parameter("source_uv_offset", Vector2(source.uv1_offset.x, source.uv1_offset.y))
		finish.set_shader_parameter("source_emission", source.emission)
		finish.set_shader_parameter("source_emission_energy", source.emission_energy_multiplier if source.emission_enabled else 0.0)
		finish.set_shader_parameter("source_finish", Vector2(source.roughness, source.metallic))
		_ink_device_materials[source] = finish
	return _ink_device_materials[source]


static func explorer() -> Node3D:
	var actor := Node3D.new()
	actor.name = "Explorer"
	var suit := Geometry.new(false)
	suit.block(Vector3(0, 0.30, 0.0), Vector3(0.28, 0.29, 0.20), CANVAS, 0.16, 0.94)
	suit.block(Vector3(0, 0.43, 0.0), Vector3(0.26, 0.08, 0.22), CREAM, 0.16, 0.97)
	suit.block(Vector3(0, 0.54, -0.014), Vector3(0.22, 0.15, 0.21), LEATHER, 0.17)
	suit.block(Vector3(0, 0.635, -0.015), Vector3(0.29, 0.15, 0.27), CREAM, 0.21, 0.76)
	suit.block(Vector3(0.026, 0.414, -0.118), Vector3(0.10, 0.061, 0.021), AMBER, 0.12)
	suit.block(Vector3(0.021, 0.324, -0.110), Vector3(0.045, 0.150, 0.025), Color("#c76067"), 0.13)
	suit.block(Vector3(0, 0.578, -0.123), Vector3(0.23, 0.065, 0.075), INK, 0.16, 0.95)
	suit.block(Vector3(-0.066, 0.604, -0.161), Vector3(0.073, 0.035, 0.022), CREAM)
	suit.block(Vector3(0, 0.314, 0.145), Vector3(0.23, 0.28, 0.175), LEATHER, 0.17, 0.94)
	suit.block(Vector3(0, 0.274, 0.238), Vector3(0.18, 0.145, 0.025), AMBER, 0.13)
	for side: float in [-1.0, 1.0]:
		var leg := Geometry.new(false)
		leg.block(Vector3(side * 0.083, 0.12, 0), Vector3(0.097, 0.16, 0.13), INK)
		leg.block(Vector3(side * 0.09, 0.039, -0.026), Vector3(0.112, 0.078, 0.185), STEEL, 0.12)
		var foot := mesh_model(actor, leg.mesh(), true)
		foot.name = "LeftFoot" if side < 0.0 else "RightFoot"
		suit.block(Vector3(side * 0.149, 0.39, -0.044), Vector3(0.080, 0.142, 0.13), CANVAS, 0.12)
		suit.block(Vector3(side * 0.093, 0.412, -0.151), Vector3(0.076, 0.075, 0.12), CREAM)
	OfficeActorDetails.append_explorer(suit)
	var body := mesh_model(actor, suit.mesh(), true)
	body.set_instance_shader_parameter(&"office_player_pigment", true)
	body.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	var mount := Node3D.new()
	mount.name = "WeaponMount"
	mount.position.y = PLAYER_BORE_HEIGHT
	actor.add_child(mount)
	add_explorer_weapon(mount, "weapon.pistol")
	add_explorer_weapon(mount, "weapon.smg").hide()
	for id: String in NEW_PLAYER_WEAPONS:
		add_explorer_weapon(mount, id).hide()
	mount.set_meta(&"active_weapon", &"Pistol")
	explorer_shadow(actor)
	var locator := marker(Color("#95cfb9"), 0.37)
	var loop := locator.mesh as TorusMesh
	loop.inner_radius = 0.154
	locator.position.y = 0.035
	var locator_material := locator.material_override as StandardMaterial3D
	locator_material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	locator_material.no_depth_test = true
	locator_material.albedo_color = Color(0.55, 0.81, 0.70, 0.53)
	actor.add_child(locator)
	explorer_beacon(actor)
	return actor


static func explorer_shadow(actor: Node3D) -> void:
	var shadow_mesh := CylinderMesh.new()
	shadow_mesh.top_radius = 0.22
	shadow_mesh.bottom_radius = 0.22
	shadow_mesh.height = 0.006
	shadow_mesh.radial_segments = 12
	var shadow := MeshInstance3D.new()
	shadow.mesh = shadow_mesh
	shadow.position.y = 0.013
	shadow.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var shading := material(Color(0.11, 0.16, 0.15, 0.24))
	shading.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	shading.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	shadow.material_override = shading
	actor.add_child(shadow)


static func explorer_beacon(actor: Node3D) -> void:
	var arrow := Geometry.new()
	arrow.triangle(Vector3(-0.067, 0.032, 0), Vector3(0.067, 0.032, 0), Vector3(0, -0.040, 0), INK)
	arrow.triangle(Vector3(-0.046, 0.025, 0.001), Vector3(0.046, 0.025, 0.001), Vector3(0, -0.026, 0.001), Color("#b4e3c9"))
	var sign := mesh_model(actor, arrow.mesh())
	sign.position.y = 0.81
	var coating := material(Color(1.0, 1.0, 1.0, 0.90))
	coating.vertex_color_use_as_albedo = true
	coating.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	coating.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	coating.billboard_mode = BaseMaterial3D.BILLBOARD_ENABLED
	coating.no_depth_test = true
	sign.material_override = coating


static func weapon_muzzle_length(id: String) -> float:
	return SMG_BORE_LENGTH if id == "weapon.smg" or id in NEW_PLAYER_WEAPONS else PISTOL_BORE_LENGTH


static func add_explorer_weapon(mount: Node3D, id: String) -> Node3D:
	var smg := id == "weapon.smg"
	var weapon := Node3D.new()
	weapon.name = PLAYER_WEAPON_NODES.get(id, &"Pistol")
	mount.add_child(weapon)
	var muzzle := Marker3D.new()
	muzzle.name = "Muzzle"
	muzzle.position.z = -weapon_muzzle_length(id)
	weapon.add_child(muzzle)
	if id in NEW_PLAYER_WEAPONS:
		mesh_model(weapon, new_weapon_frame(id), true)
		var feed := Geometry.new(false)
		var accent := Color("#DA9D63") if id == "weapon.shotgun" else Color("#9B9FCF") if id == "weapon.sniper_rifle" else Color("#D6BE67")
		feed.block(Vector3(0, 0.055, -0.041), Vector3(0.064, 0.017, 0.059), accent, 0.10)
		mesh_model(weapon, feed.mesh(), true).name = "Slide"
		return weapon
	var frame := Geometry.new(false)
	var receiver_length := 0.21 if smg else 0.14
	frame.block(Vector3(0, -0.015, -0.045), Vector3(0.095, 0.09, receiver_length), INK, 0.12)
	frame.block(Vector3(0, -0.087, -0.078), Vector3(0.068, 0.105 if smg else 0.071, 0.063), LEATHER)
	var crown := muzzle.position + Vector3.BACK * 0.018
	frame.tube(Vector3(0, 0, -0.05), crown, 0.031, STEEL)
	frame.tube(crown, muzzle.position, 0.036, INK)
	if not smg:
		frame.block(Vector3(0, 0.002, -0.082), Vector3(0.084, 0.075, 0.16), Color("#c56554"), 0.23, 0.82)
		for pod: float in [-0.152, -0.021]:
			frame.block(Vector3(0, 0.015, pod), Vector3(0.136, 0.080, 0.058), CREAM, 0.20)
	OfficeActorDetails.append_weapon(frame, id)
	mesh_model(weapon, frame.mesh(), true)
	var action := Geometry.new(false)
	action.block(Vector3(0, 0.008, -0.064), Vector3(0.087, 0.04, receiver_length), STEEL)
	action.block(Vector3(0, 0.031, -receiver_length * 0.51), Vector3(0.034, 0.012, 0.033), CREAM if smg else AMBER)
	mesh_model(weapon, action.mesh(), true).name = "Slide"
	return weapon


static func new_weapon_frame(id: String) -> ArrayMesh:
	var model := Geometry.new(false)
	OfficeActorDetails.append_player_weapon(model, id, weapon_muzzle_length(id))
	return model.mesh()


static func set_weapon(actor: Node3D, id: String) -> void:
	var mount := actor.get_node(^"WeaponMount") as Node3D
	var active: StringName = PLAYER_WEAPON_NODES.get(id, &"Pistol")
	for child: Node3D in mount.get_children():
		child.visible = child.name == active
	mount.set_meta(&"active_weapon", active)


static func pose_weapon(actor: Node3D, direction: Vector3, travel: float = -1.0,
		recoil_pitch := 0.0, recoil_yaw := 0.0) -> void:
	# recoil_pitch / recoil_yaw 是顶枪偏置（度）。
	#
	# 顶枪必须作为**参数**而不是事后累加：`pose_weapon` 每帧都会被调用并硬写 mount.rotation，
	# 任何"加上再减去"的写法都会被下一帧的硬写抹掉 —— 表现为顶枪只闪现一帧，
	# 或者回位时把瞄准角一起减掉（枪口永久偏低）。
	#
	# 只改 WeaponMount 的局部旋转，**绝不**改弹道方向 —— 弹道由 shot.direction 决定，
	# 点击射击契约要求瞄准点与命中点一致。
	if direction.length_squared() <= 0.0001:
		return
	var mount := actor.get_node("WeaponMount") as Node3D
	var planar := Vector2(direction.x, direction.z)
	mount.rotation.x = atan2(direction.y, planar.length()) + deg_to_rad(recoil_pitch)
	if planar.length_squared() > 0.000001:
		mount.rotation.y = angle_difference(actor.rotation.y, atan2(-direction.x, -direction.z)) + deg_to_rad(recoil_yaw)
	var active: StringName = mount.get_meta(&"active_weapon", &"Pistol")
	var weapon := mount.get_node(NodePath(String(active))) as Node3D
	var muzzle := weapon.get_node(^"Muzzle") as Marker3D
	var length := -muzzle.position.z
	weapon.position.z = length - clampf(travel, 0.0, length) if travel >= 0.0 else 0.0


static func recoil_weapon(actor: Node3D, id: String, amount: float) -> void:
	var active: StringName = PLAYER_WEAPON_NODES.get(id, &"Pistol")
	var slide := actor.get_node(NodePath("WeaponMount/%s/Slide" % active)) as MeshInstance3D
	var fallback := 0.040 if id == "weapon.smg" else 0.064
	slide.position.z = amount * float(NEW_WEAPON_RECOIL.get(id, fallback))


static func kick_weapon(actor: Node3D, id: String, pitch: float, yaw: float) -> void:
	# 顶枪：武器在开火瞬间上抬并轻微偏摆。
	#
	# 只改 WeaponMount 的局部旋转，**绝不**改弹道方向 —— 弹道由 shot.direction 决定，
	# 点击射击契约要求瞄准点与命中点一致。
	var mount := actor.get_node_or_null(^"WeaponMount") as Node3D
	if mount == null:
		return
	mount.rotation.x += deg_to_rad(pitch)
	mount.rotation.y += deg_to_rad(yaw)


static func recover_weapon(actor: Node3D, id: String, pitch: float, yaw: float, amount: float) -> void:
	# 顶枪回位。amount 为 1..0 的回位比例。
	#
	# 已废弃：顶枪现在由 pose_weapon 的 recoil_pitch/recoil_yaw 参数实现。
	# 保留此函数仅为兼容旧调用点，新代码不应使用 —— 累加式的回位会被
	# pose_weapon 每帧的硬写抹掉，导致瞄准角被永久减掉。
	push_error("Art.recover_weapon is deprecated; use pose_weapon's recoil parameters.")
	var mount := actor.get_node_or_null(^"WeaponMount") as Node3D
	if mount == null:
		return
	mount.rotation.x -= deg_to_rad(pitch) * amount
	mount.rotation.y -= deg_to_rad(yaw) * amount


static func pose_movement(actor: Node3D, planar_velocity: Vector3, elapsed: float) -> void:
	var local := Basis(Vector3.UP, -actor.rotation.y) * planar_velocity
	var speed := Vector2(local.x, local.z).length()
	var effort := minf(1.0, speed / 5.0)
	var stride := sin(elapsed * TAU * 2.4)
	var step := Vector3(local.x, 0, local.z) / maxf(5.0, speed) * (stride * 0.064)
	var left := actor.get_node("LeftFoot") as MeshInstance3D
	var right := actor.get_node("RightFoot") as MeshInstance3D
	left.position = step + Vector3.UP * (maxf(0.0, stride) * effort * 0.042)
	right.position = -step + Vector3.UP * (maxf(0.0, -stride) * effort * 0.042)


static func scouting_badge(pickup: bool) -> ArrayMesh:
	var shape := Geometry.new()
	var left := Vector3(-0.077, 0.023, 0.0)
	var right := Vector3(0.077, 0.023, 0.0)
	var bottom := Vector3(0.0, -0.049, 0.0)
	shape.tube(left, bottom, 0.012, Color.WHITE, 4)
	shape.tube(bottom, right, 0.012, Color.WHITE, 4)
	if pickup:
		var top := Vector3(0.0, 0.095, 0.0)
		shape.tube(left, top, 0.012, Color.WHITE, 4)
		shape.tube(top, right, 0.012, Color.WHITE, 4)
	return shape.mesh()


static func scouting_badge_material(tint: Color) -> StandardMaterial3D:
	var badge := StandardMaterial3D.new()
	badge.albedo_color = tint
	badge.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	badge.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	badge.no_depth_test = true
	badge.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
	badge.render_priority = 1
	return badge


static func helicopter(parent: Node3D) -> Node3D:
	var aircraft := Node3D.new()
	aircraft.name = "EvacuationAircraft"
	parent.add_child(aircraft)
	var frame := Geometry.new()
	frame.block(Vector3(0, 0.98, -0.10), Vector3(0.81, 0.54, 1.43), AMBER, 0.24, 0.80)
	frame.block(Vector3(0, 1.19, -0.36), Vector3(0.63, 0.25, 0.53), INK, 0.19, 0.77)
	frame.block(Vector3(0, 1.05, 0.86), Vector3(0.19, 0.19, 1.10), STEEL, 0.15)
	frame.block(Vector3(0, 1.24, 1.35), Vector3(0.13, 0.49, 0.32), AMBER, 0.19, 0.67)
	frame.block(Vector3(0, 0.86, 1.18), Vector3(0.63, 0.12, 0.18), CREAM, 0.17)
	for side: float in [-1.0, 1.0]:
		frame.tube(Vector3(side * 0.33, 0.51, -0.62), Vector3(side * 0.33, 0.51, 0.56), 0.042, INK)
		frame.tube(Vector3(side * 0.33, 0.51, -0.28), Vector3(side * 0.26, 0.78, -0.28), 0.039, STEEL)
		frame.tube(Vector3(side * 0.33, 0.51, 0.29), Vector3(side * 0.26, 0.78, 0.29), 0.039, STEEL)
	mesh_model(aircraft, frame.mesh())
	var rotor := Node3D.new()
	rotor.name = "Rotor"
	rotor.position.y = 1.47
	aircraft.add_child(rotor)
	var blades := Geometry.new()
	blades.block(Vector3.ZERO, Vector3(2.80, 0.034, 0.12), INK, 0.10)
	blades.block(Vector3.ZERO, Vector3(0.12, 0.033, 2.38), INK, 0.10)
	for side: float in [-1.0, 1.0]:
		blades.block(Vector3(side * 1.27, 0.004, 0), Vector3(0.17, 0.032, 0.115), CREAM)
	mesh_model(rotor, blades.mesh())
	return aircraft


static func marker(tint:Color, diameter:float) -> MeshInstance3D:
	var ring := TorusMesh.new()
	ring.inner_radius = diameter * 0.45
	ring.outer_radius = diameter * 0.5
	ring.rings = 28
	ring.ring_segments = 4
	var mesh := MeshInstance3D.new()
	mesh.mesh = ring
	mesh.material_override = material(tint,true)
	mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	return mesh
