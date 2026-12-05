extends RefCounted
## Office models share the native structure transforms and use no physics nodes.

const Art := preload("res://scripts/core/art.gd")
const OfficeText := preload("res://scripts/ui/office_text.gd")
const OfficeActorDetails := preload("res://scripts/core/office_actor_details.gd")
const WALL_DESK := preload("res://assets/office_60s/props/wood_office_desk.tscn")
const DOOR := preload("res://assets/isometric_office/props/door_with_frame.tscn")
const MUG := preload("res://assets/office_60s/props/mug.tscn")
const TOWER_SCENES := {
	"form.basic": preload("res://assets/isometric_office/props/printer.tscn"),
	"form.shotgun": preload("res://assets/office_60s/props/water_dispenser.tscn"),
	"form.extractor": preload("res://assets/office_60s/props/coffee_maker.tscn"),
	"form.lookout": preload("res://assets/isometric_office/props/computer_monitor.tscn"),
	"form.gatling": preload("res://assets/office_60s/props/typewriter.tscn"),
	"form.sniper": preload("res://assets/isometric_office/props/projector.tscn"),
}
const DEVICE_PIGMENTS := {
	"form.basic": Color(0.47, 0.75, 0.72, 0.46),
	"form.shotgun": Color(0.36, 0.68, 0.77, 0.54),
	"form.extractor": Color(0.83, 0.54, 0.33, 0.53),
	"form.lookout": Color(0.52, 0.58, 0.79, 0.45),
	"form.gatling": Color(0.68, 0.44, 0.48, 0.46),
	"form.sniper": Color(0.79, 0.68, 0.40, 0.51),
}
const BASE_SEATS := [
	preload("res://assets/isometric_office/props/red_office_chair.tscn"),
	preload("res://assets/isometric_office/props/meeting_chair.tscn"),
	preload("res://assets/office_60s/props/armless_swivel_chair.tscn"),
	preload("res://assets/office_60s/props/armrest_office_chair.tscn"),
	preload("res://assets/isometric_office/props/armchair.tscn"),
	preload("res://assets/isometric_office/props/sofa.tscn"),
]
const DOOR_NORMALS := [Vector2i.DOWN, Vector2i.LEFT, Vector2i.UP, Vector2i.RIGHT]
const DOOR_OPEN_ANGLE := PI * 0.5
const DOOR_CLOSE_ANIMATION_TICKS := 18.0
const SOFA_LEVEL_GROWTH := 0.11
# Openings are in fitted model space. Rotation affects presentation alone.
const DEVICE_OPENINGS := {
	"form.basic": Vector2(0.75, 0.92),
	"form.shotgun": Vector2(0.61, 0.96),
	"form.extractor": Vector2(0.48, 0.88),
	"form.gatling": Vector2(0.84, 0.79),
	"form.sniper": Vector2(0.56, 0.96),
}
const FORM_NAMES := {
	"form.basic": "打印机防御塔",
	"form.shotgun": "饮水机霰弹塔",
	"form.extractor": "咖啡机提取塔",
	"form.lookout": "显示器瞭望塔",
	"form.gatling": "打字机连射塔",
	"form.sniper": "投影仪狙击塔",
}
const BUILD_DESCRIPTIONS := {
	"form.basic": "积压了三个季度的文件，终于派上用场。\n自动发射纸张，攻击射界内的目标。",
	"form.shotgun": "请同事先冷静一下，字面意义上的。\n近距离喷水，对命中点周围无遮挡的敌人造成伤害。",
	"form.extractor": "经费申请有时只缺一杯咖啡。\n从有价值的敌人和可拆家具回收经费，不造成伤害。",
	"form.lookout": "假装认真工作是入门，提前看见来巡视的人才是本事。\n手动投射侦察照明，揭示一片区域。",
	"form.gatling": "打字太快，连纸都追不上了。\n快速连续发射纸张，攻击近处目标。",
	"form.sniper": "演示文稿没人看？直接投到他们身上。\n用长程射线攻击，优先瞄准高威胁目标。",
	"wall": "公司提倡开放式办公，你仍然可以关门。\n关闭后封住横穿门口的路线；可开门放行。",
	"base": "先给自己找个舒服的座位，再请公司买单。\n定期获得部门拨款，靠近后可研究和制造。",
}
const WIDE_WALL_SPAN := Vector2(1.96, 0.96)
const WALL_LINE_HEIGHT := 0.014
const DEVICE_SPAN := Vector2(0.94, 0.94)
const BASE_SEAT_SPAN := 0.94
const BASE_SUPPORT_HEIGHT := 0.12
const MINT := Color("#65d3b0")
const DEEP_TEAL := Color("#225452")
const AMBER := Color("#f4c467")
const PAPER := Color("#fff4d3")


# The extent is the cardinal cell delta from the anchor. Zero selects a legacy wall.
static func building_frame(kind: String, type: String, support: String,
		extent: Vector2i = Vector2i.ZERO, _device_id: String = "", door_axis: int = -1) -> ArrayMesh:
	if kind == "wall" and door_axis >= 0:
		return null
	if kind == "wall" and _is_wide_wall(extent):
		return _wide_wall_frame(type, extent)
	if kind == "tower" and TOWER_SCENES.has(type):
		return null
	var model := Art.Geometry.new(false)
	match kind:
		"tower":
			var on_soil := support == "soil"
			model.block(Vector3(0, 0.055, 0), Vector3(0.89, 0.11, 0.89), DEEP_TEAL, 0.11)
			model.block(Vector3(0, 0.118, 0), Vector3(0.72, 0.035, 0.72), MINT, 0.10)
			model.block(Vector3(0, 0.245 if on_soil else 0.27, 0), Vector3(0.51, 0.26 if on_soil else 0.30, 0.47), DEEP_TEAL, 0.12)
			model.block(Vector3(0, 0.392 if on_soil else 0.45, 0), Vector3(0.60, 0.075, 0.54), MINT, 0.09)
			model.block(Vector3(0, 0.19, 0.24), Vector3(0.27, 0.055, 0.024), AMBER, 0.10)
		"base":
			model.block(Vector3(0, 0.051, 0), Vector3(BASE_SEAT_SPAN, 0.10, BASE_SEAT_SPAN), DEEP_TEAL, 0.12)
			model.block(Vector3(0, BASE_SUPPORT_HEIGHT - 0.015, 0), Vector3(0.89, 0.03, 0.88), MINT, 0.12)
		"wall":
			var closed := type == "closed"
			var partial := type == "closing"
			var rise := 0.64 if closed else (0.31 if partial else 0.11)
			model.block(Vector3(0, 0.043, 0), Vector3(0.96, 0.085, 0.94), DEEP_TEAL, 0.09)
			for post: float in [-0.37, 0.37]:
				model.block(Vector3(post, 0.14, 0), Vector3(0.16, 0.26, 0.81), DEEP_TEAL, 0.11)
				model.block(Vector3(post, 0.275, 0), Vector3(0.13, 0.043, 0.66), MINT, 0.10)
			model.block(Vector3(0, rise * 0.5 + 0.05, 0), Vector3(0.73, rise, 0.58 if not closed else 0.70), Color("#b47746"), 0.08)
			if closed or partial:
				model.block(Vector3(0, rise + 0.069, 0.05), Vector3(0.86, 0.045, 0.27), DEEP_TEAL, 0.07)
				for stripe: float in [-0.31, 0, 0.31]:
					model.block(Vector3(stripe, rise + 0.092, 0.05), Vector3(0.12, 0.014, 0.23), AMBER, 0.04)
				for leg: float in [-0.30, 0.30]:
					model.tube(Vector3(leg, rise - 0.02, 0.27), Vector3(leg, 0.09, 0.43), 0.034, DEEP_TEAL)
	return model.mesh()


# The owner stays at the anchor or the validated device support point.
# Return the new attachment height relative to the owner; legacy views retain their own height.
static func attach_primary_prop(owner: Node3D, turret: Node3D, kind: String, type: String, _support: String,
		extent: Vector2i = Vector2i.ZERO, _device_id: String = "", door_axis: int = -1,
		base_level: int = 1) -> float:
	if kind == "wall" and door_axis >= 0:
		return _mount_directional_door(owner, door_axis, type)
	if kind == "wall" and _is_wide_wall(extent):
		if type != "closed":
			return WALL_LINE_HEIGHT
		var yaw := atan2(-float(extent.y), float(extent.x))
		return _mount_original(owner, WALL_DESK, &"WallFurniture", WIDE_WALL_SPAN, _wall_center(extent), yaw)
	if kind == "tower" and TOWER_SCENES.has(type):
		var mount := turret if is_instance_valid(turret) else owner
		return _mount_tower(mount, type)
	if kind == "base":
		return _mount_base_seat(owner, base_level)
	return -1.0


static func form_name(form: String) -> String:
	return OfficeText.line(FORM_NAMES.get(form, "基础防御塔"))


static func building_description(kind: String, form: String = "") -> String:
	return OfficeText.line(BUILD_DESCRIPTIONS.get(form if kind == "tower" else kind, ""))


static func has_form_prop(form: String) -> bool:
	return TOWER_SCENES.has(form)


static func _mount_tower(owner: Node3D, form: String) -> float:
	var source: PackedScene = TOWER_SCENES[form]
	# The printer's source tray points along +X; the aim mount's forward is -Z.
	var yaw := PI * 0.5 if form == "form.basic" else 0.0
	var maximum_height := 0.92 if form == "form.shotgun" else 0.94
	var height := _mount_original(owner, source, &"DeviceFurniture", DEVICE_SPAN, Vector3.ZERO, yaw,
		false, maximum_height)
	var device_mesh := owner.get_node(^"DeviceFurniture").get_child(0).get_node(^"Mesh") as MeshInstance3D
	Art.style_office_device(device_mesh)
	device_mesh.set_instance_shader_parameter(&"office_device_accent", DEVICE_PIGMENTS[form])
	Art.OfficeOutline.draw_on(device_mesh, &"device")
	if DEVICE_OPENINGS.has(form):
		var opening := Marker3D.new()
		opening.name = "DeviceOutlet"
		var style: Vector2 = DEVICE_OPENINGS[form]
		var bounds: AABB = owner.get_node(^"DeviceFurniture").get_meta(&"office_bounds")
		opening.position = Vector3(0.0, height * style.x, lerpf(bounds.end.z, bounds.position.z, style.y))
		owner.add_child(opening)
	return height


static func _mount_directional_door(owner: Node3D, axis: int, state: String) -> float:
	var raw := DOOR.instantiate() as Node3D
	var frame := raw.get_node(^"Frame") as MeshInstance3D
	var leaf := raw.get_node(^"Door") as MeshInstance3D
	Art.style_office_device(frame)
	Art.style_office_device(leaf)
	leaf.set_instance_shader_parameter(&"office_wooden_leaf", true)
	Art.OfficeOutline.draw_on(frame, &"door")
	Art.OfficeOutline.draw_on(leaf, &"door")
	var bounds := frame.transform * frame.mesh.get_aabb()
	var leaf_bounds := leaf.transform * leaf.mesh.get_aabb()
	var fit := 0.98 / bounds.size.x
	var normal: Vector2i = DOOR_NORMALS[posmod(axis, DOOR_NORMALS.size())]
	var mount := Node3D.new()
	mount.name = "DoorFurniture"
	mount.position = Vector3(float(normal.x), 0.0, float(normal.y)) * 0.5
	mount.rotation.y = -float(axis) * PI * 0.5
	owner.add_child(mount)
	raw.scale = Vector3.ONE * fit
	raw.position = -Vector3(bounds.get_center().x, bounds.position.y, bounds.get_center().z) * fit
	mount.add_child(raw)
	# The handle is on the left of the authored leaf. Keep its right edge fixed.
	var hinge := Node3D.new()
	hinge.name = "Hinge"
	hinge.position = Vector3(leaf_bounds.end.x, leaf_bounds.position.y, leaf_bounds.get_center().z)
	raw.add_child(hinge)
	var closed_pose := leaf.position - hinge.position
	raw.remove_child(leaf)
	hinge.add_child(leaf)
	leaf.position = closed_pose
	hinge.rotation.y = DOOR_OPEN_ANGLE if state in ["open", "closing"] else 0.0
	mount.set_meta(&"office_hinge", hinge)
	mount.set_meta(&"office_frame_mesh", frame)
	mount.set_meta(&"office_leaf_mesh", leaf)
	return bounds.size.y * fit


static func directional_door_pointer_contact(owner: Node3D, ray_from: Vector3, ray_to: Vector3) -> Vector3:
	var mount := owner.get_node_or_null(^"DoorFurniture")
	if mount == null:
		return Vector3.INF
	var nearest := Vector3.INF
	var distance := ray_from.distance_squared_to(ray_to)
	for key: StringName in [&"office_frame_mesh", &"office_leaf_mesh"]:
		var part: MeshInstance3D = mount.get_meta(key)
		var inverse := part.global_transform.affine_inverse()
		var local_from := inverse * ray_from
		var local_to := inverse * ray_to
		if part.mesh.get_aabb().intersects_segment(local_from, local_to) == null:
			continue
		# The frame mesh has an empty aperture. Its bounding box is only a fast rejection.
		var faces := part.mesh.get_faces()
		for i in range(0, faces.size(), 3):
			var hit: Variant = Geometry3D.segment_intersects_triangle(local_from, local_to, faces[i], faces[i + 1], faces[i + 2])
			if hit == null:
				continue
			var point: Vector3 = part.global_transform * hit
			var hit_distance := ray_from.distance_squared_to(point)
			if hit_distance < distance:
				nearest = point
				distance = hit_distance
	return nearest


static func update_directional_door(owner: Node3D, state: String, close_at: int, tick: int, blocked: bool) -> void:
	var mount := owner.get_node_or_null(^"DoorFurniture")
	if mount == null:
		return
	var hinge: Node3D = mount.get_meta(&"office_hinge")
	var target := DOOR_OPEN_ANGLE
	var progress := clampf(1.0 - float(close_at - tick) / DOOR_CLOSE_ANIMATION_TICKS, 0.0, 1.0)
	match state:
		"closed":
			target = 0.0
		"opening":
			target *= smoothstep(0.0, 1.0, progress)
		"closing":
			if not blocked and tick < close_at:
				target *= 1.0 - smoothstep(0.0, 1.0, progress)
	hinge.rotation.y = target


static func mini_prop(scene: PackedScene, size: float, path: NodePath = ^"Mesh") -> Dictionary:
	var raw := scene.instantiate() as Node3D
	var prop := raw.get_node(path) as MeshInstance3D
	var shape := prop.mesh
	var bounds := shape.get_aabb()
	var fit := size / maxf(maxf(bounds.size.x, bounds.size.y), bounds.size.z)
	var transform := Transform3D(Basis.from_scale(Vector3.ONE * fit), -bounds.get_center() * fit)
	raw.free()
	return {"mesh": shape, "transform": transform}


static func _is_wide_wall(extent: Vector2i) -> bool:
	return absi(extent.x) + absi(extent.y) == 1


static func _wall_center(extent: Vector2i) -> Vector3:
	return Vector3(extent.x, 0, extent.y) * 0.5


static func _wide_wall_frame(type: String, extent: Vector2i) -> ArrayMesh:
	var model := Art.Geometry.new(false)
	var across := Vector3.RIGHT if extent.x == 0 else Vector3.BACK
	var span := Vector3(0.032, WALL_LINE_HEIGHT, 1.94) if extent.x == 0 else Vector3(1.94, WALL_LINE_HEIGHT, 0.032)
	var tint := DEEP_TEAL
	if type == "open":
		tint = MINT
	elif type == "closing":
		tint = AMBER
	var center := _wall_center(extent) + Vector3.UP * (WALL_LINE_HEIGHT * 0.5)
	for side: float in [-1.0, 1.0]:
		model.block(center + across * (0.451 * side), span, tint, 0.10)
	return model.mesh()


static func _mount_original(owner: Node3D, prop: PackedScene, mount_name: StringName, span: Vector2,
		floor_center: Vector3, yaw: float, expand := false, max_height := INF) -> float:
	var raw := prop.instantiate() as Node3D
	var mesh := raw.get_node(^"Mesh") as MeshInstance3D
	var bounds := (raw.transform * mesh.transform) * mesh.mesh.get_aabb()
	var fit := minf(minf(span.x / bounds.size.x, span.y / bounds.size.z), max_height / bounds.size.y)
	if not expand:
		fit = minf(1.0, fit)
	var bottom_center := bounds.get_center()
	bottom_center.y = bounds.position.y
	var basis := Basis(Vector3.UP, yaw).scaled(Vector3.ONE * fit)
	var mount := Node3D.new()
	mount.name = mount_name
	mount.transform = Transform3D(basis, floor_center - basis * bottom_center)
	owner.add_child(mount)
	mount.add_child(raw)
	mount.set_meta(&"office_bounds", mount.transform * bounds)
	return floor_center.y + bounds.size.y * fit


static func _mount_base_seat(owner: Node3D, level: int) -> float:
	var seat: PackedScene = BASE_SEATS[clampi(level - 1, 0, BASE_SEATS.size() - 1)]
	var span := BASE_SEAT_SPAN * (1.0 + SOFA_LEVEL_GROWTH * maxi(0, level - BASE_SEATS.size()))
	return _mount_original(owner, seat, &"BaseFurniture", Vector2.ONE * span,
		Vector3.UP * BASE_SUPPORT_HEIGHT, PI * 0.5, true)


static func update_sofa_cutaway(owner: Node3D, player: Vector3) -> void:
	var mount := owner.get_node_or_null(^"BaseFurniture") as Node3D
	if mount == null:
		return
	var bounds: AABB = mount.get_meta(&"office_bounds")
	var feet := owner.to_local(player)
	var covered := bounds.grow(0.035).has_point(feet + Vector3.UP * 0.35)
	if bool(mount.get_meta(&"office_faded", false)) == covered:
		return
	var sofa := mount.get_child(0).get_node(^"Mesh") as MeshInstance3D
	mount.set_meta(&"office_faded", covered)
	sofa.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF if covered else GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	for surface in sofa.mesh.get_surface_count():
		var faded: StandardMaterial3D
		if covered:
			var original := sofa.mesh.surface_get_material(surface) as StandardMaterial3D
			if original != null:
				var key := StringName("office_faded_material_%d" % surface)
				faded = mount.get_meta(key) if mount.has_meta(key) else null
				if faded == null:
					faded = original.duplicate()
					faded.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA_HASH
					faded.albedo_color.a = 0.28
					mount.set_meta(key, faded)
		sofa.set_surface_override_material(surface, faded)


static func paper_pellet() -> ArrayMesh:
	var model := Art.Geometry.new()
	model.block(Vector3(0, -0.008, 0), Vector3(0.141, 0.103, 0.129), PAPER, 0.22, 0.68)
	model.block(Vector3(-0.027, 0.035, -0.018), Vector3(0.089, 0.060, 0.090), Color("#e5d9b4"), 0.21, 0.72)
	model.block(Vector3(0.028, 0.041, 0.023), Vector3(0.072, 0.037, 0.081), Color("#fffdf0"), 0.19, 0.70)
	return model.mesh()


static func filing_debris(destroyed: bool) -> ArrayMesh:
	var model := Art.Geometry.new()
	model.block(Vector3(0, 0.024, 0.036), Vector3(0.16, 0.053, 0.105), AMBER, 0.16)
	model.block(Vector3(-0.086, 0.056, 0.118), Vector3(0.094, 0.021, 0.14), PAPER, 0.09)
	model.block(Vector3(0.067, 0.031, 0.147), Vector3(0.055, 0.039, 0.068), DEEP_TEAL, 0.16)
	if destroyed:
		model.block(Vector3(-0.19, 0.121, 0.198), Vector3(0.105, 0.018, 0.124), Color("#d4eff1"), 0.05)
		model.block(Vector3(0.162, 0.091, 0.208), Vector3(0.094, 0.016, 0.135), PAPER, 0.12)
		model.block(Vector3(0.025, 0.062, 0.258), Vector3(0.043, 0.045, 0.058), AMBER, 0.17)
		model.block(Vector3(0.071, -0.033, 0.165), Vector3(0.155, 0.056, 0.071), Color("#b17c53"), 0.18)
	return model.mesh()


static func manager(role: String, jacket: Color) -> ArrayMesh:
	var model := Art.Geometry.new(false)
	var width := 0.70 if role in ["heavy", "boss", "demon"] else 0.57
	var trousers := Color("#392e49")
	var shirt := Color("#ede2cb")
	var face := Color("#ca967d")
	var badge := Color("#f5b655")
	model.block(Vector3(0, 0.49, 0.014), Vector3(width, 0.46, 0.50), jacket, 0.15, 0.94)
	model.block(Vector3(0, 0.51, -0.25), Vector3(width * 0.47, 0.31, 0.040), shirt, 0.14)
	model.block(Vector3(0, 0.493, -0.28), Vector3(0.094, 0.225, 0.035), Color("#a23c59"), 0.22, 0.80)
	model.block(Vector3(0, 0.785, -0.04), Vector3(0.50, 0.30, 0.49), face, 0.19, 0.85)
	model.block(Vector3(0, 0.927, -0.025), Vector3(0.51, 0.10, 0.51), trousers, 0.15, 0.86)
	model.block(Vector3(0, 0.793, -0.288), Vector3(0.38, 0.075, 0.047), trousers, 0.13)
	for side: float in [-1.0, 1.0]:
		model.block(Vector3(side * 0.16, 0.16, -0.024), Vector3(0.23, 0.32, 0.32), trousers, 0.10)
		model.block(Vector3(side * 0.17, 0.051, -0.072), Vector3(0.25, 0.104, 0.40), Color("#24252e"), 0.10)
		model.block(Vector3(side * width * 0.54, 0.47, -0.075), Vector3(0.19, 0.34, 0.28), jacket.darkened(0.18), 0.15)
	model.block(Vector3(0.25, 0.44, -0.286), Vector3(0.26, 0.27, 0.082), badge, 0.09)
	model.block(Vector3(0.25, 0.449, -0.338), Vector3(0.205, 0.195, 0.019), shirt, 0.05)
	if role in ["boss", "heavy", "demon"]:
		model.block(Vector3(-0.25, 0.60, -0.245), Vector3(0.13, 0.081, 0.04), badge, 0.09)
	OfficeActorDetails.append_enemy(model, role, width)
	return model.mesh()


static func specialist_frame(type: String, support: String, accent: Color) -> ArrayMesh:
	var model := Art.Geometry.new(false)
	var side_mount := support == "soil"
	var casing := Color("#d5d0b9")
	var seam := Color("#364248")
	var tray := Color("#b2b7a5")
	model.block(Vector3(0, 0.054, 0), Vector3(0.78, 0.105, 0.77), seam, 0.12)
	model.block(Vector3(0, 0.239, 0.025), Vector3(0.61, 0.28, 0.57), casing, 0.11)
	model.block(Vector3(0, 0.377, 0.014), Vector3(0.65, 0.078, 0.62), seam, 0.09)
	model.block(Vector3(0.161, 0.293, -0.269), Vector3(0.16, 0.063, 0.022), accent, 0.07)
	model.block(Vector3(-0.102, 0.20, -0.268), Vector3(0.31, 0.087, 0.021), tray, 0.10)
	model.block(Vector3(0, 0.438, 0), Vector3(0.43, 0.071, 0.41), accent, 0.10)
	match type:
		"form.lookout":
			# Switchboard with a raised receiver and a clearly elevated status light.
			model.block(Vector3(0, 0.52, 0.02), Vector3(0.48, 0.13, 0.41), seam, 0.13)
			model.block(Vector3(-0.152, 0.67, -0.021), Vector3(0.114, 0.10, 0.36), casing, 0.15)
			for key: int in range(3):
				model.block(Vector3(0.045 + key * 0.061, 0.594, -0.086), Vector3(0.039, 0.024, 0.079), accent.lightened(0.20), 0.09)
			model.tube(Vector3(0.165, 0.56, 0.164), Vector3(0.165, 0.81, 0.164), 0.019, seam, 5)
			model.block(Vector3(0.165, 0.842, 0.164), Vector3(0.121, 0.065, 0.105), accent.lightened(0.28), 0.16)
		"form.extractor":
			# The two rollers flank an open shredder throat with paper visible below.
			model.block(Vector3(0, 0.524, 0.026), Vector3(0.49, 0.14, 0.46), seam, 0.11)
			for side: float in [-1.0, 1.0]:
				model.tube(Vector3(-0.235, 0.65, side * 0.116), Vector3(0.235, 0.65, side * 0.116), 0.084, accent, 6)
			model.block(Vector3(0.035, 0.479, -0.283), Vector3(0.27, 0.034, 0.17), PAPER, 0.05)
		_:
			# Floor units retain the rotating head at the native bore. Soil units use the native side ports.
			model.tube(Vector3(0, 0.46, 0), Vector3(0, 0.592, 0), 0.196, seam, 8)
			if side_mount:
				model.block(Vector3(0, 0.648, 0), Vector3(0.49, 0.20, 0.48), casing, 0.12)
				model.block(Vector3(0, 0.766, 0.058), Vector3(0.35, 0.065, 0.29), accent, 0.11)
				model.block(Vector3(0, 0.802, 0.058), Vector3(0.239, 0.017, 0.169), PAPER, 0.05)
	return model.mesh()


static func specialist_head(type: String, accent: Color) -> ArrayMesh:
	var model := Art.Geometry.new(false)
	var casing := Color("#d5d0b9")
	var seam := Color("#364248")
	match type:
		"form.shotgun":
			# A broad copier slot lines up with the center of the spread.
			model.block(Vector3(0, 0.005, 0.19), Vector3(0.45, 0.232, 0.30), casing, 0.11)
			model.block(Vector3(0, 0.033, -0.013), Vector3(0.35, 0.095, 0.102), seam, 0.09)
			model.block(Vector3(0, 0.146, 0.201), Vector3(0.38, 0.058, 0.24), accent, 0.11)
			model.block(Vector3(0, -0.042, -0.075), Vector3(0.23, 0.031, 0.11), PAPER, 0.05)
		"form.gatling":
			# Continuous-feed copier has three visible paper reels, centered on its real aim line.
			model.block(Vector3(0, -0.005, 0.168), Vector3(0.34, 0.17, 0.29), casing, 0.12)
			for rail: int in [-1, 0, 1]:
				var x := rail * 0.095
				model.tube(Vector3(x, 0.083, 0.278), Vector3(x, 0.083, 0.051), 0.036, accent, 6)
			model.block(Vector3(0, -0.017, 0), Vector3(0.247, 0.081, 0.081), seam, 0.11)
		_:
			# Stapler-shaped long-range unit has one narrow front aperture.
			model.block(Vector3(0, 0.015, 0.188), Vector3(0.245, 0.18, 0.41), casing, 0.16)
			model.block(Vector3(0, 0.13, 0.145), Vector3(0.17, 0.077, 0.35), accent, 0.14)
			model.tube(Vector3(0, 0.009, 0.10), Vector3(0, 0.009, -0.028), 0.043, seam, 6)
			model.block(Vector3(-0.061, 0.172, 0.216), Vector3(0.046, 0.020, 0.159), PAPER, 0.10)
	return model.mesh()
