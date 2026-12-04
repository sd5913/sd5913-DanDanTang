extends RefCounted
## Render meshes for unassigned office obstacles and connected structural rock.
## Cell footprint and obstacle heights come from the native layout.

const Layout := preload("res://scripts/world/world_layout.gd")
const Art := preload("res://scripts/core/art.gd")
const Layout03 := preload("res://scripts/world/office_layout03_fixtures.gd")

const NORTH := 1
const EAST := 2
const SOUTH := 4
const WEST := 8
const EDGE_ARMS := [NORTH, EAST, SOUTH, WEST]
const EDGE_NORMALS := [Vector2.UP, Vector2.RIGHT, Vector2.DOWN, Vector2.LEFT]
const CELL_EDGE := 0.5
const BASE_HEIGHT := 0.074
const BASE_EDGE := Color("#696052")
const BASE_INSET := Color("#8b7e68")
const STEEL_DARK := Color("#4f5353")
const STEEL_EDGE := Color("#777c76")
const BRASS := Color("#8c7955")
const PLASTER := Color("#b3b1a3")
const WALL_CAP := Color("#a6a596")


static func build() -> Array[ArrayMesh]:
	var wall_height := Layout.obstacle_height(Layout.Terrain.ROCK, 0)
	var meshes: Array[ArrayMesh] = [
		_privacy_divider(Layout.obstacle_height(Layout.Terrain.SOIL, 1)),
		_acoustic_divider(Layout.obstacle_height(Layout.Terrain.SOIL, 2)),
		_service_screen(Layout.obstacle_height(Layout.Terrain.SOIL, 3)),
		_wall(SOUTH, wall_height),
		_wall(SOUTH | NORTH, wall_height),
		_wall(SOUTH | EAST, wall_height),
		_wall(SOUTH | EAST | NORTH, wall_height),
		_wall(SOUTH | EAST | NORTH | WEST, wall_height),
		_wall(0, wall_height),
	]
	return meshes


static func build_solid_walls() -> Array[ArrayMesh]:
	var result: Array[ArrayMesh] = []
	for arms: int in [SOUTH, SOUTH | NORTH, SOUTH | EAST, SOUTH | EAST | NORTH,
			SOUTH | EAST | NORTH | WEST, 0]:
		result.append(_solid_wall(arms))
	return result


static func solid_wall_join() -> ArrayMesh:
	# The four connected walls supply the sides of this enclosed volume.
	# Only its exposed roof needs another surface.
	var art := Art.Geometry.new()
	var edge := Vector2.ONE * (CELL_EDGE - Layout03.WALL_FACE)
	_roof_rectangle(art, -edge, edge, Layout03.WALL_HEIGHT)
	return _surface(art, 6, Layout03.WALL_TAG)


static func _solid_wall(arms: int) -> ArrayMesh:
	var art := Art.Geometry.new()
	var radius := Layout03.WALL_FACE if arms != 0 else Layout03.WALL_FACE * 1.45
	var outline := _wall_outline(arms, radius)
	var heights := [0.0, 0.12, 0.155, Layout03.WALL_HEIGHT]
	var finishes := [Color("#6f716d"), Color("#97978e"), PLASTER]
	for panel_index in finishes.size():
		for edge in outline.size():
			var next := (edge + 1) % outline.size()
			if _seam_edge(outline[edge], outline[next]):
				continue
			art.quad(_point(outline[edge], heights[panel_index + 1]),
				_point(outline[edge], heights[panel_index]), _point(outline[next], heights[panel_index]),
				_point(outline[next], heights[panel_index + 1]), finishes[panel_index])
	_wall_roof(art, arms, radius, Layout03.WALL_HEIGHT)
	return _surface(art, 6, Layout03.WALL_TAG)


static func _tile_base(art: Art.Geometry) -> void:
	art.block(Vector3(0.0, 0.025, 0.0), Vector3(0.986, 0.05, 0.986), BASE_EDGE, 0.045, 0.98)
	art.block(Vector3(0.0, 0.062, 0.0), Vector3(0.902, 0.024, 0.902), BASE_INSET, 0.045, 0.97)


static func _privacy_divider(height: float) -> ArrayMesh:
	var art := Art.Geometry.new()
	_tile_base(art)
	var knee := 0.27
	var cap := height - 0.055
	var cloth := Color("#aaa08a")
	# The short return braces the workstation divider without forming an enclosed cabinet.
	art.block(Vector3(0.35, 0.466, 0.196), Vector3(0.13, 0.69, 0.43), Color("#908470"), 0.05)
	art.block(Vector3(0.35, 0.818, 0.196), Vector3(0.16, 0.037, 0.43), STEEL_EDGE)
	art.block(Vector3(-0.024, (knee + cap) * 0.5, -0.071),
		Vector3(0.735, cap - knee, 0.126), cloth, 0.055)
	for x: float in [-0.382, 0.345]:
		art.block(Vector3(x, (BASE_HEIGHT + cap) * 0.5, -0.071),
			Vector3(0.061, cap - BASE_HEIGHT, 0.145), STEEL_DARK)
		art.block(Vector3(x, 0.122, 0.034), Vector3(0.11, 0.096, 0.35), STEEL_DARK, 0.08)
	art.block(Vector3(-0.021, knee, -0.071), Vector3(0.831, 0.066, 0.151), Color("#958167"))
	art.block(Vector3(-0.021, (cap + height) * 0.5, -0.071),
		Vector3(0.846, height - cap, 0.169), STEEL_EDGE, 0.045)
	return _surface(art, 2, 1)


static func _acoustic_divider(height: float) -> ArrayMesh:
	var art := Art.Geometry.new()
	_tile_base(art)
	var panel_bottom := 0.30
	var panel_top := height - 0.054
	var frame := Color("#766957")
	var felt := Color("#a59c91")
	# A tall fabric screen with timber ribs, a low splayed foot and a side return.
	for x: float in [-0.382, 0.366]:
		art.block(Vector3(x, 0.133, 0.010), Vector3(0.116, 0.118, 0.54), STEEL_DARK, 0.13, 0.82)
		art.block(Vector3(x, (0.18 + panel_top) * 0.5, -0.06),
			Vector3(0.075, panel_top - 0.18, 0.16), frame)
	art.block(Vector3(0.366, 0.580, -0.235), Vector3(0.119, 0.72, 0.302), Color("#a39178"), 0.07)
	art.block(Vector3(0.366, 0.951, -0.235), Vector3(0.137, 0.036, 0.307), frame, 0.05)
	art.block(Vector3(-0.009, (panel_bottom + panel_top) * 0.5, -0.061),
		Vector3(0.742, panel_top - panel_bottom, 0.119), felt, 0.04)
	art.block(Vector3(-0.009, panel_bottom, -0.061), Vector3(0.824, 0.082, 0.168), frame)
	art.block(Vector3(-0.009, (panel_top + height) * 0.5, -0.061),
		Vector3(0.867, height - panel_top, 0.172), Color("#988a74"), 0.04)
	for x: float in [-0.27, -0.138, -0.006, 0.126, 0.258]:
		for side: float in [-1.0, 1.0]:
			art.block(Vector3(x, 0.716, -0.061 + side * 0.067),
				Vector3(0.021, 0.646, 0.019), Color("#8d765f"))
	return _surface(art, 3, 1)


static func _service_screen(height: float) -> ArrayMesh:
	var art := Art.Geometry.new()
	_tile_base(art)
	var top_rail := height - 0.072
	var panel := Color("#6f7a79")
	art.block(Vector3(-0.02, 0.160, -0.024), Vector3(0.839, 0.172, 0.346), STEEL_DARK, 0.07, 0.94)
	art.block(Vector3(-0.045, (0.23 + top_rail) * 0.5, -0.068),
		Vector3(0.79, top_rail - 0.23, 0.186), panel, 0.05)
	art.block(Vector3(-0.020, (top_rail + height) * 0.5, -0.061),
		Vector3(0.851, height - top_rail, 0.24), STEEL_EDGE, 0.055)
	art.block(Vector3(0.351, 0.707, 0.126), Vector3(0.126, 1.08, 0.362), STEEL_DARK, 0.04)
	art.block(Vector3(0.351, 1.25, 0.125), Vector3(0.15, 0.05, 0.387), BRASS, 0.05)
	# Open guard rail and low ventilation relief give the panel a service-side silhouette.
	art.block(Vector3(-0.273, 0.663, 0.087), Vector3(0.065, 0.76, 0.166), STEEL_DARK, 0.1)
	for y: float in [0.465, 0.548, 0.631]:
		art.block(Vector3(-0.018, y, 0.040), Vector3(0.351, 0.030, 0.049), STEEL_DARK, 0.06)
	art.tube(Vector3(-0.23, 0.945, 0.148), Vector3(0.217, 0.945, 0.148), 0.033, BRASS, 6)
	art.tube(Vector3(0.217, 0.945, 0.148), Vector3(0.217, 0.403, 0.148), 0.033, BRASS, 6)
	return _surface(art, 4, 1)


static func _wall(arms: int, height: float) -> ArrayMesh:
	var art := Art.Geometry.new()
	_tile_base(art)
	var width_scale := 1.45 if arms == 0 else 1.0
	# Each section gives the height and half-width of the shared wall profile.
	var sections: Array[Vector2] = [
		Vector2(BASE_HEIGHT, 0.178), Vector2(0.243, 0.170),
		Vector2(0.278, 0.148), Vector2(0.595, 0.148),
		Vector2(0.633, 0.156), Vector2(0.678, 0.125),
		Vector2(height - 0.123, 0.125), Vector2(height - 0.082, 0.142),
		Vector2(height, 0.145),
	]
	var finishes: Array[Color] = [
		STEEL_DARK, STEEL_EDGE, Color("#8d897b"), Color("#b1a88e"),
		Color("#968e7e"), PLASTER, STEEL_EDGE, WALL_CAP,
	]
	var lower := _wall_outline(arms, sections[0].y * width_scale)
	for step in finishes.size():
		var upper := _wall_outline(arms, sections[step + 1].y * width_scale)
		for edge in upper.size():
			var next := (edge + 1) % upper.size()
			# Neighboring arms meet here. Only render the two longitudinal sides and roof.
			if _seam_edge(upper[edge], upper[next]):
				continue
			art.quad(_point(upper[edge], sections[step + 1].x),
				_point(lower[edge], sections[step].x), _point(lower[next], sections[step].x),
				_point(upper[next], sections[step + 1].x), finishes[step])
		lower = upper
	_wall_roof(art, arms, sections[-1].y * width_scale, height)
	return _surface(art, 6, 2)


static func _wall_outline(arms: int, radius: float) -> PackedVector2Array:
	var corners := PackedVector2Array([
		Vector2(-radius, -radius), Vector2(radius, -radius),
		Vector2(radius, radius), Vector2(-radius, radius),
	])
	var outline := PackedVector2Array()
	for side in corners.size():
		var start := corners[side]
		outline.append(start)
		if arms & int(EDGE_ARMS[side]):
			var outward: Vector2 = EDGE_NORMALS[side] * (CELL_EDGE - radius)
			outline.append(start + outward)
			outline.append(corners[(side + 1) % corners.size()] + outward)
	return outline


static func _seam_edge(a: Vector2, b: Vector2) -> bool:
	return (is_equal_approx(a.x, b.x) and is_equal_approx(absf(a.x), CELL_EDGE)) 		or (is_equal_approx(a.y, b.y) and is_equal_approx(absf(a.y), CELL_EDGE))


static func _wall_roof(art: Art.Geometry, arms: int, r: float, height: float) -> void:
	_roof_rectangle(art, Vector2(-r, -r), Vector2(r, r), height)
	if arms & NORTH:
		_roof_rectangle(art, Vector2(-r, -CELL_EDGE), Vector2(r, -r), height)
	if arms & EAST:
		_roof_rectangle(art, Vector2(r, -r), Vector2(CELL_EDGE, r), height)
	if arms & SOUTH:
		_roof_rectangle(art, Vector2(-r, r), Vector2(r, CELL_EDGE), height)
	if arms & WEST:
		_roof_rectangle(art, Vector2(-CELL_EDGE, -r), Vector2(-r, r), height)


static func _roof_rectangle(art: Art.Geometry, low: Vector2, high: Vector2, height: float) -> void:
	art.quad(_point(low, height), _point(Vector2(high.x, low.y), height), _point(high, height),
		_point(Vector2(low.x, high.y), height), WALL_CAP)


static func _point(xz: Vector2, height: float) -> Vector3:
	return Vector3(xz.x, height, xz.y)


static func _surface(art: Art.Geometry, surface_kind: int, fixture_kind: int) -> ArrayMesh:
	var tags := PackedVector2Array()
	tags.resize(art.vertices.size())
	tags.fill(Vector2(surface_kind, fixture_kind))
	var arrays: Array = []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = art.vertices
	arrays[Mesh.ARRAY_NORMAL] = art.normals
	arrays[Mesh.ARRAY_COLOR] = art.colors
	arrays[Mesh.ARRAY_TEX_UV2] = tags
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return mesh

