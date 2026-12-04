extends MeshInstance3D
## The office sees the thin skin of known rock at room boundaries. This node has
## no collision, navigation, or pointer geometry.

const Layout := preload("res://scripts/world/world_layout.gd")
const Art := preload("res://scripts/core/art.gd")

const THICKNESS := 0.20
const BACK_HEIGHT := 2.55
const FOOT_HEIGHT := 0.52
const FACE_OFFSET := 0.50
const WALL_TAG := 4.0
const STOP_TAG := 5.0
const WALL_PAINT := Color("#b3b1a3")
const WALL_EDGE := Color("#a6a596")
const SIDE_VECTORS := [Vector2i.UP, Vector2i.RIGHT, Vector2i.DOWN, Vector2i.LEFT]
const AXIS_SPLITS := [0.0, THICKNESS, 1.0 - THICKNESS, 1.0]
const SUBCELL_COUNT := 3
const ROOM_FACE_BITS := 0x0F
const CORNER_PATCHES := [Vector2i(0, 0), Vector2i(2, 0), Vector2i(2, 2), Vector2i(0, 2)]


class WallSurface:
	var geometry := Art.Geometry.new()
	var owners := PackedFloat32Array()
	var tags := PackedVector2Array()
	var stops := PackedVector2Array()

var _layout: Layout
var _window := Rect2i()
var _faces_by_tile := PackedByteArray()
var _signature := PackedInt32Array()
var _built_window := Rect2i()
var _side_count := 0
var _triangle_count := 0


func setup(layout: Layout, material: ShaderMaterial) -> void:
	_layout = layout
	_faces_by_tile.resize(Layout.SIZE)
	material_override = material
	cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	material.set_shader_parameter("office_use_thin_boundaries", true)
	material.set_shader_parameter("office_boundary_sill", FOOT_HEIGHT)
	material.set_shader_parameter("office_boundary_height", BACK_HEIGHT)


func sync(window: Rect2i, remembered: PackedByteArray, fog: PackedByteArray) -> void:
	_window = window
	var extent := window.grow(1).intersection(Rect2i(0, 0, Layout.WIDTH, Layout.HEIGHT))
	var signature := PackedInt32Array()
	_faces_by_tile.fill(0)
	for y in range(extent.position.y, extent.end.y):
		for x in range(extent.position.x, extent.end.x):
			var cell := Vector2i(x, y)
			var id := Layout.index(cell)
			if remembered[id] != Layout.Terrain.ROCK or fog[id * 4] == 0 or _layout.furniture_id_at(id) >= 0:
				continue
			_faces_by_tile[id] = _known_floor_edges(cell, remembered, fog)
	for y in range(extent.position.y, extent.end.y):
		for x in range(extent.position.x, extent.end.x):
			var cell := Vector2i(x, y)
			var id := Layout.index(cell)
			if remembered[id] != Layout.Terrain.ROCK or fog[id * 4] == 0 or _layout.furniture_id_at(id) >= 0:
				continue
			var mask := int(_faces_by_tile[id]) | _inside_turns(cell)
			_faces_by_tile[id] = mask
			if mask != 0:
				signature.append((id << 8) | mask)
	if _built_window == window and signature == _signature:
		return
	_built_window = window
	_signature = signature
	_rebuild()


func faces_at(rock_cell: Vector2i) -> Array[Vector2i]:
	var result: Array[Vector2i] = []
	if not _window.has_point(rock_cell):
		return result
	var mask := int(_faces_by_tile[Layout.index(rock_cell)])
	for side in SIDE_VECTORS.size():
		if (mask & (1 << side)) != 0:
			result.append(SIDE_VECTORS[side])
	return result


func metrics() -> Dictionary:
	return {
		"thickness_m": THICKNESS, "back_height_m": BACK_HEIGHT, "cut_foot_height_m": FOOT_HEIGHT,
		"boundary_edges": _side_count, "triangles": _triangle_count,
	}


func _known_floor_edges(cell: Vector2i, remembered: PackedByteArray, fog: PackedByteArray) -> int:
	var mask := 0
	for side in SIDE_VECTORS.size():
		var floor_cell: Vector2i = cell + SIDE_VECTORS[side]
		if not Layout.inside(floor_cell):
			continue
		var floor_id := Layout.index(floor_cell)
		if fog[floor_id * 4] == 0:
			continue
		var terrain := int(remembered[floor_id])
		var known_desk_floor := (terrain == Layout.Terrain.SOIL and _layout.furniture_id_at(floor_id) >= 0
			and _layout.grade[floor_id] >= 1 and _layout.grade[floor_id] <= 4)
		if terrain == Layout.Terrain.GROUND or known_desk_floor:
			mask |= 1 << side
	return mask


func _inside_turns(cell: Vector2i) -> int:
	var corners := 0
	var id := Layout.index(cell)
	for side in SIDE_VECTORS.size():
		var previous := posmod(side - 1, SIDE_VECTORS.size())
		var first: Vector2i = cell + SIDE_VECTORS[side]
		var second: Vector2i = cell + SIDE_VECTORS[previous]
		if not Layout.inside(first) or not Layout.inside(second):
			continue
		var first_id := Layout.index(first)
		var second_id := Layout.index(second)
		if (_faces_by_tile[first_id] & (1 << previous)) == 0 or (_faces_by_tile[second_id] & (1 << side)) == 0:
			continue
		if (_layout.level[id] == _layout.level[first_id] and _layout.level[id] == _layout.level[second_id]
				and _layout.slopes[id] == Layout.Slope.FLAT and _layout.slopes[first_id] == Layout.Slope.FLAT
				and _layout.slopes[second_id] == Layout.Slope.FLAT):
			corners |= 1 << (4 + side)
	return corners


static func _occupied(subcell: Vector2i, mask: int) -> bool:
	# Four revealed room faces enclose one freestanding structural cell.
	# Fill its center to show a solid pier. Continuous walls keep their skin.
	if (mask & ROOM_FACE_BITS) == ROOM_FACE_BITS:
		return true
	var corner := CORNER_PATCHES.find(subcell)
	if corner >= 0 and (mask & (1 << (4 + corner))) != 0:
		return true
	return (subcell.y == 0 and bool(mask & 1)) \
		or (subcell.x == SUBCELL_COUNT - 1 and bool(mask & 2)) \
		or (subcell.y == SUBCELL_COUNT - 1 and bool(mask & 4)) \
		or (subcell.x == 0 and bool(mask & 8))


func _rebuild() -> void:
	var data := WallSurface.new()
	_side_count = 0
	for encoded: int in _signature:
		var id := encoded >> 8
		var cell := Layout.coordinate(id)
		if not _window.has_point(cell):
			continue
		var mask := encoded & 255
		for side in SIDE_VECTORS.size():
			_side_count += int(bool(mask & (1 << side)))
		for z in SUBCELL_COUNT:
			for x in SUBCELL_COUNT:
				var patch := Vector2i(x, z)
				if _occupied(patch, mask):
					_add_patch(data, cell, id, mask, patch)
	@warning_ignore("integer_division")
	_triangle_count = data.geometry.vertices.size() / 3
	if _triangle_count == 0:
		mesh = null
		return
	var arrays: Array = []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = data.geometry.vertices
	arrays[Mesh.ARRAY_NORMAL] = data.geometry.normals
	arrays[Mesh.ARRAY_COLOR] = data.geometry.colors
	arrays[Mesh.ARRAY_TEX_UV] = data.stops
	arrays[Mesh.ARRAY_TEX_UV2] = data.tags
	arrays[Mesh.ARRAY_CUSTOM0] = data.owners
	var surface := ArrayMesh.new()
	var format := Mesh.ARRAY_CUSTOM_RGB_FLOAT << Mesh.ARRAY_FORMAT_CUSTOM0_SHIFT
	surface.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays, [], {}, format)
	mesh = surface


func _add_patch(data: WallSurface, cell: Vector2i, id: int, mask: int, patch: Vector2i) -> void:
	var low := Vector2(AXIS_SPLITS[patch.x], AXIS_SPLITS[patch.y])
	var high := Vector2(AXIS_SPLITS[patch.x + 1], AXIS_SPLITS[patch.y + 1])
	var corners := PackedVector3Array([
		_point(cell, id, low),
		_point(cell, id, Vector2(high.x, low.y)),
		_point(cell, id, high),
		_point(cell, id, Vector2(low.x, high.y)),
	])
	var owner := Vector2(cell) + Vector2(0.5, 0.5)
	var rise := Vector3.UP * BACK_HEIGHT
	_quad(data, owner, corners[0] + rise, corners[1] + rise,
		corners[2] + rise, corners[3] + rise, BACK_HEIGHT, BACK_HEIGHT, BACK_HEIGHT, BACK_HEIGHT, WALL_EDGE)
	for side in SIDE_VECTORS.size():
		var next := (side + 1) % SIDE_VECTORS.size()
		var step: Vector2i = SIDE_VECTORS[side]
		var adjoining := patch + step
		if _continued(cell, id, adjoining, step, mask, corners[side], corners[next]):
			if not Rect2i(0, 0, SUBCELL_COUNT, SUBCELL_COUNT).has_point(adjoining):
				_add_step_stop(data, owner, Vector2(step), corners[side], corners[next])
			continue
		_quad(data, owner, corners[side] + rise, corners[side],
			corners[next], corners[next] + rise, BACK_HEIGHT, 0.0, 0.0, BACK_HEIGHT, WALL_PAINT)


func _add_step_stop(data: WallSurface, owner: Vector2, step: Vector2, left: Vector3, right: Vector3) -> void:
	# A compressed neighbor exposes only this excess height. The shader
	# collapses the face when our side is the same height or lower.
	var tall := Vector3.UP * BACK_HEIGHT
	var sill := Vector3.UP * FOOT_HEIGHT
	_quad(data, owner, left + tall, left + sill, right + sill, right + tall,
		BACK_HEIGHT, FOOT_HEIGHT, FOOT_HEIGHT, BACK_HEIGHT, WALL_PAINT, STOP_TAG, owner + step)


func _continued(cell: Vector2i, id: int, patch: Vector2i, direction: Vector2i, mask: int,
		left: Vector3, right: Vector3) -> bool:
	if Rect2i(0, 0, SUBCELL_COUNT, SUBCELL_COUNT).has_point(patch):
		return _occupied(patch, mask)
	var neighbor := cell + direction
	if not Layout.inside(neighbor):
		return false
	var neighbor_id := Layout.index(neighbor)
	if not _occupied(patch - direction * SUBCELL_COUNT, _faces_by_tile[neighbor_id]):
		return false
	if _layout.slopes[id] == Layout.Slope.FLAT and _layout.slopes[neighbor_id] == Layout.Slope.FLAT:
		return _layout.level[id] == _layout.level[neighbor_id]
	var neighbor_origin := Vector2(neighbor)
	return is_equal_approx(left.y, _support(neighbor_id, Vector2(left.x, left.z) - neighbor_origin)) \
		and is_equal_approx(right.y, _support(neighbor_id, Vector2(right.x, right.z) - neighbor_origin))


func _point(cell: Vector2i, id: int, relative: Vector2) -> Vector3:
	return Vector3(cell.x + relative.x, _support(id, relative), cell.y + relative.y)


func _support(id: int, relative: Vector2) -> float:
	return Layout.support_height(_layout.level[id], _layout.slopes[id], relative.x, relative.y)


static func _quad(data: WallSurface, owner: Vector2,
		a: Vector3, b: Vector3, c: Vector3, d: Vector3, ah: float, bh: float, ch: float, dh: float,
		color: Color, tag: float = WALL_TAG, neighbor: Vector2 = Vector2.ZERO) -> void:
	data.geometry.quad(a, b, c, d, color)
	for base: float in [a.y - ah, b.y - bh, c.y - ch, a.y - ah, c.y - ch, d.y - dh]:
		data.owners.append(owner.x)
		data.owners.append(owner.y)
		data.owners.append(base)
		data.tags.append(Vector2(6.0, tag))
		data.stops.append(neighbor)
