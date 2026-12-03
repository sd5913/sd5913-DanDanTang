extends RefCounted
## Office models share the native structure transforms and use no physics nodes.

const Art := preload("res://scripts/core/art.gd")
const OfficeActorDetails := preload("res://scripts/core/office_actor_details.gd")
const PRINTER := preload("res://assets/isometric_office/stylized/props/printer.tscn")
# The B-01 reference uses the pack's single-seat upholstery mesh.
const SOFA := preload("res://assets/isometric_office/props/armchair.tscn")
const WALL_DESK := preload("res://assets/office_60s/props/wood_office_desk.tscn")
const DEVICE_PROPS := {
	"printer": preload("res://assets/isometric_office/props/printer.tscn"),
	"coffee": preload("res://assets/office_60s/props/coffee_maker.tscn"),
	"water": preload("res://assets/office_60s/props/water_dispenser.tscn"),
	"plant": preload("res://assets/office_60s/props/potted_plant.tscn"),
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
		extent: Vector2i = Vector2i.ZERO, device_id: String = "") -> ArrayMesh:
	if kind == "wall" and _is_wide_wall(extent):
		return _wide_wall_frame(type, extent)
	if kind == "tower" and not device_id.is_empty():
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
static func attach_primary_prop(owner: Node3D, turret: Node3D, kind: String, type: String, support: String,
		extent: Vector2i = Vector2i.ZERO, device_id: String = "") -> float:
	if kind == "wall" and _is_wide_wall(extent):
		if type != "closed":
			return WALL_LINE_HEIGHT
		var yaw := atan2(-float(extent.y), float(extent.x))
		return _mount_original(owner, WALL_DESK, &"WallFurniture", WIDE_WALL_SPAN, _wall_center(extent), yaw)
	if kind == "tower" and not device_id.is_empty():
		var device: PackedScene = DEVICE_PROPS.get(device_id)
		if device == null:
			return -1.0
		return _mount_original(owner, device, &"DeviceFurniture", DEVICE_SPAN, Vector3.ZERO, 0.0)
	if kind == "base":
		_mount_base_sofa(owner)
	elif kind == "tower" and type == "form.basic":
		var printer := PRINTER.instantiate() as Node3D
		var mount := owner if support == "soil" else turret
		mount.add_child(printer)
		printer.scale = Vector3(1.28, 1.25, 1.18)
		printer.position = Vector3(0, 0.429 if support == "soil" else -0.170, 0.012)
		var guide := Art.Geometry.new()
		if support == "ground":
			# The feed aperture is at the original turret pivot, the resolved bore.
			guide.block(Vector3(0, 0, -0.125), Vector3(0.19, 0.065, 0.25), DEEP_TEAL, 0.08)
			guide.block(Vector3(0, 0.039, -0.214), Vector3(0.132, 0.022, 0.17), PAPER, 0.05)
		else:
			# Ground-facing ports are still positioned by the native muzzles.
			guide.block(Vector3(0, 0.55, -0.259), Vector3(0.17, 0.033, 0.13), PAPER, 0.05)
		Art.mesh_model(mount, guide.mesh())
	return -1.0


static func has_device_prop(device_id: String) -> bool:
	return DEVICE_PROPS.has(device_id)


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
		floor_center: Vector3, yaw: float) -> float:
	var raw := prop.instantiate() as Node3D
	var mesh := raw.get_node(^"Mesh") as MeshInstance3D
	var bounds := (raw.transform * mesh.transform) * mesh.mesh.get_aabb()
	var fit := minf(1.0, minf(span.x / bounds.size.x, span.y / bounds.size.z))
	var bottom_center := bounds.get_center()
	bottom_center.y = bounds.position.y
	var basis := Basis(Vector3.UP, yaw).scaled(Vector3.ONE * fit)
	var mount := Node3D.new()
	mount.name = mount_name
	mount.transform = Transform3D(basis, floor_center - basis * bottom_center)
	owner.add_child(mount)
	mount.add_child(raw)
	return floor_center.y + bounds.size.y * fit


static func _mount_base_sofa(owner: Node3D) -> void:
	var sofa := SOFA.instantiate() as Node3D
	var mesh := sofa.get_node("Mesh") as MeshInstance3D
	var turned := Transform3D(Basis(Vector3.UP, PI * 0.5), Vector3.ZERO)
	var bounds := (turned * sofa.transform * mesh.transform) * mesh.mesh.get_aabb()
	var fit := BASE_SEAT_SPAN / maxf(bounds.size.x, bounds.size.z)
	var bottom_center := bounds.get_center()
	bottom_center.y = bounds.position.y
	var mount := Node3D.new()
	mount.name = "BaseFurniture"
	mount.transform = Transform3D(turned.basis.scaled(Vector3.ONE * fit),
		Vector3(0.0, BASE_SUPPORT_HEIGHT, 0.0) - bottom_center * fit)
	owner.add_child(mount)
	mount.add_child(sofa)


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
