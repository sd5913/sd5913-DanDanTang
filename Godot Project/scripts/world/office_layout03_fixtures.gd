extends RefCounted
## Exact office meshes fitted into one logical obstacle cell. Original materials are
## carried into the shared terrain shader so lighting, fog, damage and shadows agree.

const RealAsset := preload("res://scripts/world/office_real_asset.gd")
const TABLES: Array[ArrayMesh] = [
	preload("res://assets/isometric_office/props/office_desk_mesh.res"),
	preload("res://assets/isometric_office/props/meeting_table_mesh.res"),
	preload("res://assets/office_60s/props/long_table_mesh.res"),
	preload("res://assets/isometric_office/props/executive_desk_mesh.res"),
]
const CHAIR := preload("res://assets/isometric_office/props/office_chair_mesh.res")
const LONG_TABLE_TEXTURE := preload("res://assets/office_60s/office_60s_props_Wood_desk.jpg")
const EXECUTIVE_TABLE_TEXTURE := preload("res://assets/isometric_office/isometric_office_simple_desk_Mat_Base_Color.png")
const EXECUTIVE_TABLE_ROUGHNESS := preload("res://assets/isometric_office/isometric_office_simple_desk_Mat_Roughness.png")

const TABLE_WIDTH := 0.94
const TABLE_OFFSET_Z := [-0.155, -0.175, -0.14, -0.15]
const CHAIR_OFFSET_Z := [0.260, 0.260, 0.231, 0.255]
const CHAIR_WIDTH := [0.350, 0.290, 0.360, 0.350]
const CHAIR_YAW := -PI * 0.25
const SOURCE_TABLE_START := 20
const SOURCE_CHAIR := 24
const WALL_HEIGHT := 4.15
const WALL_FACE := 0.148
const WALL_TAG := 3

const UPHOLSTERY := [
	Color("#a36760"), Color("#536f87"), Color("#697963"),
	Color("#81817d"), Color("#4d4d54"),
]
const CHAIR_BATCH_NAMES := ["DeskChairBrick", "DeskChairBlue", "DeskChairGreen", "DeskChairGrey", "DeskChairCharcoal"]

static var _fitted: Array[ArrayMesh] = []
static var _chair_width := 1.0


static func meshes() -> Array[ArrayMesh]:
	if not _fitted.is_empty():
		return _fitted
	for grade in TABLES.size():
		var model := _fit(TABLES[grade], TABLE_WIDTH, 0.0, grade + 2, SOURCE_TABLE_START + grade)
		_fitted.append(model.mesh)
	for color: Color in UPHOLSTERY:
		var mesh := CHAIR.duplicate() as ArrayMesh
		var seat := mesh.surface_get_material(0).duplicate() as BaseMaterial3D
		seat.albedo_color = color
		mesh.surface_set_material(0, seat)
		var model := _fit(mesh, 1.0, CHAIR_YAW, 2, SOURCE_CHAIR)
		_fitted.append(model.mesh)
	_chair_width = _fitted[TABLES.size()].get_aabb().size.x
	return _fitted


static func _fit(mesh: ArrayMesh, width: float, yaw: float, surface: int, tag: int) -> RealAsset.FittedModel:
	var holder := Node3D.new()
	var shape := MeshInstance3D.new()
	shape.mesh = mesh
	shape.rotation.y = yaw
	holder.add_child(shape)
	shape.owner = holder
	var source := PackedScene.new()
	source.pack(holder)
	holder.free()
	return RealAsset.fit(source, Vector3(width, 10.0, 10.0), surface, tag)


static func table_pose(pose: Transform3D, grade: int) -> Transform3D:
	return pose.translated_local(Vector3(0.0, 0.0, TABLE_OFFSET_Z[grade - 1]))


static func chair_pose(pose: Transform3D, grade: int) -> Transform3D:
	if _fitted.is_empty():
		meshes()
	var scale := float(CHAIR_WIDTH[grade - 1]) / _chair_width
	return pose * Transform3D(Basis.from_scale(Vector3.ONE * scale),
		Vector3(0.0, 0.0, CHAIR_OFFSET_Z[grade - 1]))


static func chair_color(cell_id: int, seed: int) -> int:
	return posmod(hash(Vector2i(cell_id, seed)), UPHOLSTERY.size())


static func table_source(grade: int) -> String:
	return TABLES[grade - 1].resource_path


static func configure_material(material: ShaderMaterial) -> void:
	material.set_shader_parameter("office_long_table_diffuse", LONG_TABLE_TEXTURE)
	material.set_shader_parameter("office_executive_desk_diffuse", EXECUTIVE_TABLE_TEXTURE)
	material.set_shader_parameter("office_executive_desk_surface", EXECUTIVE_TABLE_ROUGHNESS)
