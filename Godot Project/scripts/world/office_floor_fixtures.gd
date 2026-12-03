extends RefCounted
## Visual-only models centered on the native cell at local support height zero.

const Layout := preload("res://scripts/world/world_layout.gd")
const Art := preload("res://scripts/core/art.gd")
const RealAssets := preload("res://scripts/world/office_real_asset.gd")
const RED_TASK_CHAIR := preload("res://assets/isometric_office/props/red_office_chair.tscn")
const ORIGINAL_MEETING_CHAIR := preload("res://assets/isometric_office/props/meeting_chair.tscn")
const ARMLESS_CHAIR := preload("res://assets/office_60s/props/armless_swivel_chair.tscn")
const ORIGINAL_DESK := preload("res://assets/isometric_office/props/office_desk.tscn")
const ORIGINAL_MEETING_TABLE := preload("res://assets/isometric_office/props/meeting_table.tscn")
const EXECUTIVE_DESK := preload("res://assets/isometric_office/props/executive_desk.tscn")
const WIDE_FILING_CABINET := preload("res://assets/isometric_office/props/filing_cabinet.tscn")
const TALL_FILING_CABINET := preload("res://assets/office_60s/props/filing_cabinet.tscn")
const DESK := preload("res://assets/isometric_office/stylized/props/office_desk.tscn")
const TASK_CHAIR := preload("res://assets/isometric_office/stylized/props/office_chair.tscn")
const PRINTER := preload("res://assets/isometric_office/stylized/props/printer.tscn")
const MEETING_TABLE := preload("res://assets/isometric_office/stylized/props/meeting_table_compact.tscn")
const MEETING_CHAIR := preload("res://assets/isometric_office/stylized/props/meeting_chair.tscn")
const ARCHIVE_CABINET := preload("res://assets/isometric_office/stylized/props/storage_cabinet.tscn")
const FILING_CABINET := preload("res://assets/office_60s/stylized/props/filing_cabinet.tscn")
const REEL_CABINET := preload("res://assets/office_60s/stylized/props/reel_equipment_cabinet.tscn")

enum DeskDetail { STANDARD, PRINT, PANTRY, RECEPTION }

const FURNITURE_BATCH_COUNT := 4
const PRINT_BATCH := 8
const PANTRY_BATCH := 9
const RECEPTION_BATCH := 10
const COMPACT_MEETING_BATCH := 11
const COMPACT_IT_BATCH := 12
const STANDARD_IT_BATCH := 13
const ORIGINAL_BATCH_START := 14
const ORIGINAL_TAG_START := 10
const REAL_FURNITURE_KINDS := {
	"chair_1": 0, "chair_2": 1, "chair_3": 2,
	"desk_1": 3, "desk_2": 4, "desk_3": 5,
	"cabinet_1": 6, "cabinet_2": 7,
}
const REAL_FURNITURE_SCENES := [
	RED_TASK_CHAIR, ORIGINAL_MEETING_CHAIR, ARMLESS_CHAIR,
	ORIGINAL_DESK, ORIGINAL_MEETING_TABLE, EXECUTIVE_DESK,
	WIDE_FILING_CABINET, TALL_FILING_CABINET,
]
static var _fitted_furniture: Array[RealAssets.FittedModel] = []
const STRUCTURAL_PLINTH := 0.32
const TILE_SPAN := 0.994
const METAL := Color("#485953")
const METAL_DARK := Color("#34413f")
const PLASTER := Color("#aaa897")
const PLASTER_EDGE := Color("#c7bda5")
const BRASS := Color("#cba26c")
const WOOD := Color("#a6764e")
const FABRIC := Color("#79a99e")
const ARCHIVE := Color("#66858a")
const OXIDE := Color("#93684f")


class FixtureMesh:
	var _points := PackedVector3Array()
	var _normals := PackedVector3Array()
	var _colors := PackedColorArray()
	var _indices := PackedInt32Array()
	var _images: Dictionary = {}

	func append(source: Mesh, pose: Transform3D, tint: Color,
			appearance: MeshInstance3D = null, finish_bias: Color = Color.WHITE) -> void:
		var normal_basis := pose.basis.inverse().transposed()
		for surface in source.get_surface_count():
			var data := source.surface_get_arrays(surface)
			var points: PackedVector3Array = data[Mesh.ARRAY_VERTEX]
			var normals: Variant = data[Mesh.ARRAY_NORMAL]
			var uvs: Variant = data[Mesh.ARRAY_TEX_UV]
			var colors: Variant = data[Mesh.ARRAY_COLOR]
			var indices: Variant = data[Mesh.ARRAY_INDEX]
			var start := _points.size()
			var paint := tint
			var pixels: Image
			if appearance != null:
				var material := appearance.get_active_material(surface)
				if material is ShaderMaterial:
					var albedo: Variant = material.get_shader_parameter("albedo_color")
					if albedo is Color:
						paint = albedo
					var texture: Variant = material.get_shader_parameter("albedo_texture")
					if texture is Texture2D:
						pixels = _read_texture(texture)
				elif material is BaseMaterial3D:
					paint = material.albedo_color
					if material.albedo_texture != null:
						pixels = _read_texture(material.albedo_texture)
			var count := points.size()
			var has_normals: bool = normals is PackedVector3Array and normals.size() == count
			var has_uv: bool = uvs is PackedVector2Array and uvs.size() == count
			var has_color: bool = colors is PackedColorArray and colors.size() == count
			for index in count:
				_points.append(pose * points[index])
				var normal: Vector3 = normals[index] if has_normals else Vector3.UP
				_normals.append((normal_basis * normal).normalized())
				var color := paint
				if pixels != null and has_uv:
					var uv: Vector2 = uvs[index]
					var x := posmod(floori(uv.x * pixels.get_width()), pixels.get_width())
					var y := posmod(floori(uv.y * pixels.get_height()), pixels.get_height())
					color *= pixels.get_pixel(x, y)
				elif appearance == null and has_color:
					color = colors[index]
				color *= finish_bias
				color.a = 1.0
				_colors.append(color)
			if indices is PackedInt32Array and not indices.is_empty():
				for index: int in indices:
					_indices.append(start + index)
			else:
				for index in count:
					_indices.append(start + index)

	func _read_texture(texture: Texture2D) -> Image:
		var key := texture.get_instance_id()
		if not _images.has(key):
			var pixels := texture.get_image()
			if pixels != null and pixels.is_compressed() and pixels.decompress() != OK:
				pixels = null
			_images[key] = pixels
		return _images[key]

	func create(surface_kind: int, fixture_kind: int) -> ArrayMesh:
		var tags := PackedVector2Array()
		tags.resize(_points.size())
		tags.fill(Vector2(float(surface_kind), float(fixture_kind)))
		var arrays: Array = []
		arrays.resize(Mesh.ARRAY_MAX)
		arrays[Mesh.ARRAY_VERTEX] = _points
		arrays[Mesh.ARRAY_NORMAL] = _normals
		arrays[Mesh.ARRAY_COLOR] = _colors
		arrays[Mesh.ARRAY_TEX_UV2] = tags
		arrays[Mesh.ARRAY_INDEX] = _indices
		var mesh := ArrayMesh.new()
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
		return mesh


static func batch_faces_entrance(slot: int) -> bool:
	return slot < FURNITURE_BATCH_COUNT or (slot >= PRINT_BATCH and slot < ORIGINAL_BATCH_START)


static func entrance_yaw(direction: Vector2i) -> float:
	# The cabinet and workstation models face local +Z. Quarter turns preserve their footprint.
	match direction:
		Vector2i.RIGHT: return PI * 0.5
		Vector2i.UP: return PI
		Vector2i.LEFT: return -PI * 0.5
		_: return 0.0


static func build() -> Array[ArrayMesh]:
	var height := Layout.obstacle_height(Layout.Terrain.ROCK, 0)
	var meshes: Array[ArrayMesh] = [
		_desk(), _meeting(), _archive(), _reinforced(),
		_wall(height, false), _wall(height, true), _pillar(height), _sealed_facade(height),
		_desk(DeskDetail.PRINT), _desk(DeskDetail.PANTRY), _desk(DeskDetail.RECEPTION),
		_meeting(1), _it_cabinet(1), _it_cabinet(2),
	]
	return meshes


static func fitted_furniture() -> Array[RealAssets.FittedModel]:
	if _fitted_furniture.is_empty():
		for index in REAL_FURNITURE_SCENES.size():
			var surface := 6
			var limits := Vector3(0.96, Layout.obstacle_height(Layout.Terrain.ROCK, 0), 0.96)
			if index < 3:
				var grade := index + 1
				surface = grade + 1
				limits.y = Layout.obstacle_height(Layout.Terrain.SOIL, grade)
			elif index < 6:
				surface = index - 1
				limits.x = 1.96
			var fitted := RealAssets.fit(REAL_FURNITURE_SCENES[index], limits, surface, ORIGINAL_TAG_START + index)
			assert(fitted != null, "The required original furniture scene could not be fitted")
			_fitted_furniture.append(fitted)
	return _fitted_furniture


static func _desk(detail := DeskDetail.STANDARD) -> ArrayMesh:
	var floor_level := 0.15
	var limit := Layout.obstacle_height(Layout.Terrain.SOIL, 1)
	var art := Art.Geometry.new()
	var finish := Color("#856951")
	var desk_top := floor_level + 0.75
	match detail:
		DeskDetail.PRINT:
			finish = Color("#58686c")
			art.block(Vector3(0.234, desk_top + 0.022, -0.181), Vector3(0.23, 0.044, 0.238), METAL, 0.05)
			art.block(Vector3(0.238, desk_top + 0.047, -0.171), Vector3(0.19, 0.012, 0.205), PLASTER_EDGE)
		DeskDetail.PANTRY:
			finish = Color("#7a795a")
			_pantry_counter(art, desk_top)
		DeskDetail.RECEPTION:
			finish = Color("#8a7657")
			_reception_counter(art, desk_top)
		_:
			art.block(Vector3(-0.15, desk_top + 0.016, -0.19), Vector3(0.235, 0.032, 0.157), METAL, 0.10)
			art.block(Vector3(-0.15, desk_top + 0.035, -0.172), Vector3(0.168, 0.011, 0.070), PLASTER, 0.08)
			art.block(Vector3(-0.15, desk_top + 0.047, -0.232), Vector3(0.146, 0.015, 0.067), PLASTER_EDGE)
	var plinth := Art.Geometry.new()
	_plinth(plinth, floor_level, finish)
	var fixture := FixtureMesh.new()
	fixture.append(plinth.mesh(), Transform3D.IDENTITY, Color.WHITE)
	fixture.append(art.mesh(), Transform3D.IDENTITY, Color.WHITE)
	if detail == DeskDetail.PRINT:
		_append_prop(fixture, PRINTER, Vector3(-0.145, desk_top, -0.191), Vector3(0.43, 0.17, 0.32),
			0, PLASTER, Color(1.13, 1.15, 1.16))
	_append_prop(fixture, DESK, Vector3(0, floor_level, -0.18), Vector3(0.87, 0.75, 0.40), 0, WOOD,
		Color(1.07, 1.03, 0.96))
	_append_prop(fixture, TASK_CHAIR, Vector3(0.15, floor_level, 0.245),
		Vector3(0.39, limit - floor_level - 0.015, 0.36), PI, FABRIC, Color(0.94, 1.13, 1.14))
	return fixture.create(2, 1)


static func _pantry_counter(art: Art.Geometry, y: float) -> void:
	art.block(Vector3(0, y + 0.018, -0.182), Vector3(0.836, 0.036, 0.382), PLASTER_EDGE, 0.05)
	var kettle := Vector3(-0.142, y + 0.036, -0.177)
	art.tube(kettle, kettle + Vector3.UP * 0.131, 0.081, METAL, 8, 0.78)
	art.tube(kettle + Vector3.UP * 0.131, kettle + Vector3.UP * 0.153, 0.064, BRASS, 8, 0.54)
	art.block(kettle + Vector3(-0.090, 0.085, 0), Vector3(0.051, 0.075, 0.039), METAL_DARK, 0.10)
	art.tube(kettle + Vector3(0.053, 0.064, 0), kettle + Vector3(0.129, 0.120, 0), 0.024, METAL, 6, 0.62)
	for x: float in [0.126, 0.255]:
		var cup := Vector3(x, y + 0.036, -0.118)
		art.tube(cup, cup + Vector3.UP * 0.057, 0.033, PLASTER, 8, 1.04)
		art.block(cup + Vector3(0.036, 0.035, 0), Vector3(0.021, 0.032, 0.029), PLASTER, 0.08)


static func _reception_counter(art: Art.Geometry, y: float) -> void:
	art.block(Vector3(0, y - 0.008, -0.010), Vector3(0.788, 0.143, 0.043), METAL_DARK, 0.05)
	art.block(Vector3(0, y + 0.060, -0.047), Vector3(0.778, 0.039, 0.137), PLASTER_EDGE, 0.06)
	art.block(Vector3(-0.164, y + 0.016, -0.236), Vector3(0.29, 0.032, 0.177), METAL, 0.05)
	art.block(Vector3(-0.173, y + 0.038, -0.216), Vector3(0.217, 0.014, 0.131), PLASTER, 0.05)
	art.tube(Vector3(0.226, y + 0.080, -0.027), Vector3(0.226, y + 0.120, -0.027), 0.05, BRASS, 8, 0.58)


static func _meeting(grade := 2) -> ArrayMesh:
	var floor_level := 0.17
	var limit := Layout.obstacle_height(Layout.Terrain.SOIL, grade)
	var table_height := 0.83 - float(2 - grade) * 0.11
	var art := Art.Geometry.new()
	_plinth(art, floor_level, Color("#5f7e70"))
	var table_top := floor_level + table_height
	art.block(Vector3(0.00, table_top + 0.006, -0.165), Vector3(0.62, 0.012, 0.117), METAL)
	for side: float in [-1.0, 1.0]:
		art.block(Vector3(side * 0.19, table_top + 0.018, -0.147),
			Vector3(0.109, 0.014, 0.096), PLASTER_EDGE, 0.08)
	art.block(Vector3(0.0, table_top + 0.031, -0.185), Vector3(0.155, 0.046, 0.073), METAL_DARK, 0.05)
	var fixture := FixtureMesh.new()
	fixture.append(art.mesh(), Transform3D.IDENTITY, Color.WHITE)
	_append_prop(fixture, MEETING_TABLE, Vector3(0, floor_level, -0.17),
		Vector3(0.87, table_height, 0.42), 0, WOOD, Color(1.08, 1.05, 0.98))
	for side: float in [-1.0, 1.0]:
		_append_prop(fixture, MEETING_CHAIR, Vector3(side * 0.217, floor_level, 0.258),
			Vector3(0.31, limit - floor_level - 0.018, 0.315), PI, FABRIC, Color(0.83, 1.10, 1.13))
	return fixture.create(grade + 1, 1)


static func _it_cabinet(grade: int) -> ArrayMesh:
	var floor_level := 0.15 if grade == 1 else 0.17
	var limit := Layout.obstacle_height(Layout.Terrain.SOIL, grade)
	var casing := Color("#435e63") if grade == 1 else Color("#30494f")
	var art := Art.Geometry.new()
	_plinth(art, floor_level, Color("#4d5d60"))
	art.block(Vector3(0.0, limit - 0.053, -0.085), Vector3(0.80, 0.076, 0.55), casing, 0.06)
	art.block(Vector3(0.0, limit - 0.014, -0.085), Vector3(0.66, 0.016, 0.12), Color("#74a3a1"))
	art.block(Vector3(0.0, floor_level + 0.05, 0.22), Vector3(0.80, 0.10, 0.08), METAL_DARK, 0.08)
	for row: int in range(2 + grade):
		var y := floor_level + 0.25 + float(row) * 0.12
		art.block(Vector3(0.02, y, 0.199), Vector3(0.54, 0.027, 0.028), METAL_DARK)
		art.block(Vector3(-0.305, y, 0.204), Vector3(0.056, 0.036, 0.027), Color("#aac9aa"))
	var fixture := FixtureMesh.new()
	fixture.append(art.mesh(), Transform3D.IDENTITY, Color.WHITE)
	_append_prop(fixture, REEL_CABINET, Vector3(0.0, floor_level, -0.087),
		Vector3(0.79, limit - floor_level - 0.092, 0.55), 0.0, casing, Color(1.05, 1.16, 1.20))
	return fixture.create(grade + 1, 1)


static func _archive() -> ArrayMesh:
	var floor_level := 0.20
	var limit := Layout.obstacle_height(Layout.Terrain.SOIL, 3)
	var art := Art.Geometry.new()
	_plinth(art, floor_level, ARCHIVE)
	# The tall storage cabinet sits behind the lower filing drawers.
	art.block(Vector3(0, limit - 0.036, -0.224), Vector3(0.88, 0.072, 0.42), METAL, 0.06)
	art.block(Vector3(0.26, floor_level + 0.106, 0.24), Vector3(0.33, 0.21, 0.33), METAL_DARK, 0.08)
	art.block(Vector3(0.26, floor_level + 0.222, 0.24), Vector3(0.32, 0.025, 0.30), BRASS, 0.06)
	var fixture := FixtureMesh.new()
	fixture.append(art.mesh(), Transform3D.IDENTITY, Color.WHITE)
	_append_prop(fixture, ARCHIVE_CABINET, Vector3(0, floor_level, -0.223),
		Vector3(0.40, limit - floor_level - 0.060, 0.84), PI * 0.5, ARCHIVE, Color(0.98, 1.14, 1.19))
	_append_prop(fixture, FILING_CABINET, Vector3(-0.228, floor_level, 0.247),
		Vector3(0.34, 0.80, 0.32), 0, Color("#789093"), Color(1.08, 1.22, 1.24))
	return fixture.create(4, 1)


static func _reinforced() -> ArrayMesh:
	var floor_level := 0.24
	var limit := Layout.obstacle_height(Layout.Terrain.SOIL, 4)
	var art := Art.Geometry.new()
	_plinth(art, floor_level, OXIDE)
	var panel_mid := (limit + floor_level) * 0.5
	var panel_height := limit - floor_level
	art.block(Vector3(0, panel_mid - 0.02, -0.34), Vector3(0.83, panel_height - 0.04, 0.18), OXIDE, 0.06)
	for side: float in [-1.0, 1.0]:
		art.block(Vector3(side * 0.422, panel_mid - 0.04, -0.02),
			Vector3(0.11, panel_height - 0.08, 0.69), METAL_DARK, 0.08)
		art.block(Vector3(side * 0.422, 0.45, 0.335), Vector3(0.105, 0.052, 0.030), BRASS, 0.08)
	art.block(Vector3(0, limit - 0.046, -0.07), Vector3(0.947, 0.092, 0.70), OXIDE, 0.05)
	art.block(Vector3(0, 0.322, 0.284), Vector3(0.72, 0.095, 0.19), METAL, 0.04)
	for offset: float in [-0.245, 0.0, 0.245]:
		art.block(Vector3(offset, 0.372, 0.301), Vector3(0.105, 0.016, 0.121), BRASS, 0.04)
	var fixture := FixtureMesh.new()
	fixture.append(art.mesh(), Transform3D.IDENTITY, Color.WHITE)
	_append_prop(fixture, REEL_CABINET, Vector3(0, floor_level, -0.01),
		Vector3(0.65, limit - floor_level - 0.079, 0.50), 0, METAL, Color(1.19, 1.14, 1.11))
	return fixture.create(5, 1)


static func _wall(height: float, along_x: bool) -> ArrayMesh:
	var base := Art.Geometry.new()
	_plinth(base, STRUCTURAL_PLINTH, METAL)
	var upper := Art.Geometry.new()
	var main_height := height - STRUCTURAL_PLINTH - 0.10
	upper.block(Vector3(0, STRUCTURAL_PLINTH + main_height * 0.5, 0),
		Vector3(0.39, main_height, TILE_SPAN), PLASTER, 0.034)
	for side: float in [-1.0, 1.0]:
		upper.block(Vector3(side * 0.195, 0.51, 0), Vector3(0.026, 0.30, TILE_SPAN), METAL, 0.022)
		upper.block(Vector3(side * 0.204, 0.668, 0), Vector3(0.020, 0.042, TILE_SPAN), BRASS)
		upper.block(Vector3(side * 0.19, height - 0.329, 0), Vector3(0.030, 0.022, TILE_SPAN), PLASTER_EDGE)
		upper.block(Vector3(side * 0.198, height * 0.57, 0.35), Vector3(0.023, 1.02, 0.026),
			Color("#8d8b7e"))
	upper.block(Vector3(0, height - 0.05, 0), Vector3(0.488, 0.10, TILE_SPAN), Color("#a6a596"), 0.035)
	var fixture := FixtureMesh.new()
	fixture.append(base.mesh(), Transform3D.IDENTITY, Color.WHITE)
	var orientation := Basis(Vector3.UP, PI * 0.5) if along_x else Basis.IDENTITY
	fixture.append(upper.mesh(), Transform3D(orientation, Vector3.ZERO), Color.WHITE)
	return fixture.create(6, 2)


static func _pillar(height: float) -> ArrayMesh:
	var art := Art.Geometry.new()
	_plinth(art, STRUCTURAL_PLINTH, METAL)
	var column_height := height - STRUCTURAL_PLINTH - 0.15
	art.block(Vector3(0, STRUCTURAL_PLINTH + column_height * 0.5, 0),
		Vector3(0.66, column_height, 0.66), PLASTER, 0.075)
	for side_x: float in [-1.0, 1.0]:
		for side_z: float in [-1.0, 1.0]:
			art.block(Vector3(side_x * 0.286, 1.22, side_z * 0.286),
				Vector3(0.105, 1.74, 0.105), METAL, 0.065)
	art.block(Vector3(0, 0.433, 0), Vector3(0.72, 0.18, 0.72), METAL_DARK, 0.065)
	art.block(Vector3(0, height - 0.175, 0), Vector3(0.74, 0.075, 0.74), BRASS, 0.065)
	art.block(Vector3(0, height - 0.075, 0), Vector3(0.85, 0.15, 0.85), PLASTER_EDGE, 0.065)
	var fixture := FixtureMesh.new()
	fixture.append(art.mesh(), Transform3D.IDENTITY, Color.WHITE)
	return fixture.create(6, 2)


static func _sealed_facade(height: float) -> ArrayMesh:
	var art := Art.Geometry.new()
	_plinth(art, STRUCTURAL_PLINTH, METAL_DARK)
	var back_height := height - STRUCTURAL_PLINTH - 0.13
	art.block(Vector3(0, STRUCTURAL_PLINTH + back_height * 0.5, 0),
		Vector3(0.43, back_height, TILE_SPAN), METAL_DARK, 0.023)
	for side: float in [-1.0, 1.0]:
		# A continuous infill sits between the jambs so this reads as a sealed boundary.
		art.block(Vector3(side * 0.218, 1.205, 0), Vector3(0.045, 1.64, 0.69), OXIDE, 0.025)
		for rail_z: float in [-0.36, 0.36]:
			art.block(Vector3(side * 0.236, 1.207, rail_z), Vector3(0.068, 1.76, 0.071), METAL, 0.05)
		for row_y: float in [0.57, 0.89, 1.21, 1.53, 1.85]:
			art.block(Vector3(side * 0.24, row_y, 0), Vector3(0.020, 0.021, 0.64), METAL_DARK)
		art.block(Vector3(side * 0.247, 1.22, 0), Vector3(0.022, 0.086, 0.27), BRASS, 0.08)
	art.block(Vector3(0, height - 0.065, 0), Vector3(0.53, 0.13, TILE_SPAN), METAL, 0.05)
	var fixture := FixtureMesh.new()
	fixture.append(art.mesh(), Transform3D.IDENTITY, Color.WHITE)
	return fixture.create(6, 2)


static func _plinth(art: Art.Geometry, height: float, face: Color) -> void:
	var foot_height := height - 0.037
	art.block(Vector3(0, foot_height * 0.5, 0), Vector3(TILE_SPAN, foot_height, TILE_SPAN),
		METAL_DARK.lerp(face, 0.52), 0.022)
	art.block(Vector3(0, height - 0.0185, 0), Vector3(TILE_SPAN, 0.037, TILE_SPAN), face, 0.024)


static func _append_prop(fixture: FixtureMesh, scene: PackedScene, at: Vector3, dimensions: Vector3,
		yaw: float, tint: Color, finish_bias: Color) -> void:
	var root := scene.instantiate() as Node3D
	var meshes: Array[MeshInstance3D] = []
	var transforms: Array[Transform3D] = []
	var envelope := AABB()
	for node in root.find_children("*", "MeshInstance3D", true, false):
		var model := node as MeshInstance3D
		if model.mesh == null:
			continue
		var local := model.transform
		var parent := model.get_parent() as Node3D
		while parent != null:
			local = parent.transform * local
			parent = parent.get_parent() as Node3D
		var piece := local * model.mesh.get_aabb()
		envelope = piece if meshes.is_empty() else envelope.merge(piece)
		meshes.append(model)
		transforms.append(local)
	if not meshes.is_empty() and envelope.has_volume():
		var origin := envelope.get_center()
		origin.y = envelope.position.y
		var fit := Basis(Vector3.UP, yaw) * Basis.from_scale(dimensions / envelope.size)
		var target := Transform3D(fit, at - fit * origin)
		for index in meshes.size():
			var model := meshes[index]
			fixture.append(model.mesh, target * transforms[index], tint, model, finish_bias)
	root.free()
