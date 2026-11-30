extends Node3D
## Static support chunks and small dirty chunks for movable excavation geometry.
const Layout = preload("res://scripts/world/world_layout.gd")
const TERRAIN_SHADER = preload("res://scripts/world/terrain.gdshader")
const SUPPORT_CHUNK := 16
const EXCAVATION_CHUNK := 8
const REBUILD_BUDGET := 2
const TERRAIN_COLLISION_LAYER := 2
const CORNERS := [Vector2(0, 0), Vector2(1, 0), Vector2(1, 1), Vector2(0, 1)]
const GROUND_COLOR := Color("#6c7162")
const PLAIN_COLOR := Color("#818567")
const HIGHLAND_COLOR := Color("#797e8f")
const SHORE_COLOR := Color("#779092")
const RED_GROUND := Color("#815754")
const SOIL_COLORS := [
	Color("#7c654f"), Color("#a1774f"), Color("#a9754e"), Color("#b47952"), Color("#ad5c4c"),
]
const ROCK_COLOR := Color("#6a6c79")
const WATER_COLOR := Color("#327490")

class ChunkGeometry:
	var vertices := PackedVector3Array()
	var normals := PackedVector3Array()
	var colors := PackedColorArray()

	func quad(a: Vector3, b: Vector3, c: Vector3, d: Vector3, color: Color) -> void:
		var first := (c - a).cross(b - a)
		var second := (d - a).cross(c - a)
		var normal := (first + second).normalized()
		if normal == Vector3.ZERO:
			return
		vertices.append(a)
		vertices.append(b)
		vertices.append(c)
		vertices.append(d)
		for i in 4:
			normals.append(normal)
			colors.append(color)

	func append_fragment(fragment: ChunkGeometry) -> void:
		vertices.append_array(fragment.vertices)
		normals.append_array(fragment.normals)
		colors.append_array(fragment.colors)

	func draw(material: Material, quad_indices: PackedInt32Array) -> ArrayMesh:
		if vertices.is_empty():
			return null
		var arrays: Array = []
		arrays.resize(Mesh.ARRAY_MAX)
		arrays[Mesh.ARRAY_VERTEX] = vertices
		arrays[Mesh.ARRAY_NORMAL] = normals
		arrays[Mesh.ARRAY_COLOR] = colors
		arrays[Mesh.ARRAY_INDEX] = quad_indices.slice(0, (vertices.size() >> 2) * 6)
		var mesh := ArrayMesh.new()
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
		mesh.surface_set_material(0, material)
		return mesh


var _layout: Layout
var _kind := PackedByteArray()
var _fog := PackedByteArray()
var _damage := PackedByteArray()
var _material := ShaderMaterial.new()
var _fog_texture: ImageTexture
var _damage_texture: ImageTexture
var _soil_chunks: Dictionary = {}
var _dirty: Dictionary = {}
# Excavating one tile changes its faces and the adjoining faces of its four neighbors.
var _obstacle_fragments: Array[ChunkGeometry] = []
var _quad_indices := PackedInt32Array()
var _damage_dirty := false
var _fog_dirty := false
var _marker_nodes: Dictionary = {}
var _marker_cells: Dictionary = {}
var _consumed: Dictionary = {}
var frame_capture: Node


func setup(layout: Layout, terrain: PackedByteArray, hp: PackedFloat64Array, explored: PackedByteArray,
		visible_now: PackedByteArray) -> void:
	_layout = layout
	_kind = terrain.duplicate()
	_obstacle_fragments.resize(Layout.SIZE)
	for quad: int in SUPPORT_CHUNK * SUPPORT_CHUNK * 5:
		var first := quad * 4
		for corner: int in [0, 1, 2, 0, 2, 3]:
			_quad_indices.append(first + corner)
	_fog.resize(Layout.SIZE)
	_damage.resize(Layout.SIZE)
	for id in Layout.SIZE:
		if _kind[id] == Layout.Terrain.SOIL:
			var maximum: float = Layout.SOIL_HP[_layout.grade[id]]
			_damage[id] = roundi(255.0 * (1.0 - hp[id] / maximum))
	_fog_texture = ImageTexture.create_from_image(_to_image(_fog))
	_damage_texture = ImageTexture.create_from_image(_to_image(_damage))
	_material.shader = TERRAIN_SHADER
	_material.set_shader_parameter("fog_map", _fog_texture)
	_material.set_shader_parameter("damage_map", _damage_texture)
	_material.set_shader_parameter("grid_dimensions", Vector2(Layout.WIDTH, Layout.HEIGHT))
	for row in range(0, Layout.HEIGHT, SUPPORT_CHUNK):
		for col in range(0, Layout.WIDTH, SUPPORT_CHUNK):
			var at := Vector2i(col, row)
			var node := _create_chunk("Support_%d_%d" % [col, row])
			_replace_geometry(node, _mesh_chunk(at, SUPPORT_CHUNK, false))
	for row in range(0, Layout.HEIGHT, EXCAVATION_CHUNK):
		for col in range(0, Layout.WIDTH, EXCAVATION_CHUNK):
			var at := Vector2i(col, row)
			var node := _create_chunk("Excavation_%d_%d" % [col, row])
			_soil_chunks[at] = node
			_replace_geometry(node, _mesh_chunk(at, EXCAVATION_CHUNK, true))
	_place_landmarks()
	update_fog(explored, visible_now)
	_flush_textures()


func soil_changed(cell: Vector2i, kind: int, hp: float) -> void:
	var id := Layout.index(cell)
	if _kind[id] != kind:
		_kind[id] = kind
		_mark_chunk(cell)
		for dir: Vector2i in Layout.DIRECTIONS:
			_mark_chunk(cell + dir)
	var damage := 0
	if kind == Layout.Terrain.SOIL:
		var max_hp: float = Layout.SOIL_HP[_layout.grade[id]]
		damage = roundi(255.0 * (1.0 - hp / max_hp))
	if _damage[id] != damage:
		_damage[id] = damage
		_damage_dirty = true


func _mark_chunk(cell: Vector2i) -> void:
	if Layout.inside(cell):
		_obstacle_fragments[Layout.index(cell)] = null
		var at := Vector2i(cell.x - cell.x % EXCAVATION_CHUNK, cell.y - cell.y % EXCAVATION_CHUNK)
		_dirty[at] = true


func update_fog(explored: PackedByteArray, visible_now: PackedByteArray) -> void:
	for id in Layout.SIZE:
		_fog[id] = 255 if visible_now[id] else (75 if explored[id] else 0)
	_fog_dirty = true
	refresh_landmarks(visible_now)


func update_visible_cells(previous:PackedInt32Array,current:PackedInt32Array,explored:PackedByteArray,visible_now:PackedByteArray) -> void:
	for id:int in previous:
		if visible_now[id]==0 and _fog[id]==255:
			_fog[id]=75 if explored[id] else 0
			_fog_dirty=true
	for id:int in current:
		if _fog[id]!=255:
			_fog[id]=255
			_fog_dirty=true
	refresh_landmarks(visible_now)


func refresh_landmarks(visible_now:PackedByteArray) -> void:
	for id: String in _marker_nodes:
		var node: Node3D = _marker_nodes[id]
		var cell: Vector2i = _marker_cells[id]
		node.visible = visible_now[Layout.index(cell)] != 0 and not _consumed.has(id)


func set_poi_consumed(id: String, consumed: bool) -> void:
	if consumed:
		_consumed[id] = true
	else:
		_consumed.erase(id)
	if _marker_nodes.has(id):
		var node: Node3D = _marker_nodes[id]
		node.visible = not consumed and _fog[Layout.index(_marker_cells[id])] == 255


func _process(_delta: float) -> void:
	if _dirty.is_empty() and not _fog_dirty and not _damage_dirty:
		return
	var started := Time.get_ticks_usec() if frame_capture else 0
	var remaining := REBUILD_BUDGET
	for at: Vector2i in _dirty.keys():
		if remaining <= 0:
			break
		_replace_geometry(_soil_chunks[at], _mesh_chunk(at, EXCAVATION_CHUNK, true))
		_dirty.erase(at)
		remaining -= 1
	_flush_textures()
	if frame_capture: frame_capture.terrain_view_us += Time.get_ticks_usec() - started


func _flush_textures() -> void:
	if _fog_dirty:
		_fog_texture.update(_to_image(_fog))
		_fog_dirty = false
	if _damage_dirty:
		_damage_texture.update(_to_image(_damage))
		_damage_dirty = false


func _to_image(buffer: PackedByteArray) -> Image:
	return Image.create_from_data(Layout.WIDTH, Layout.HEIGHT, false, Image.FORMAT_R8, buffer)


func _create_chunk(chunk_name: String) -> MeshInstance3D:
	var node := MeshInstance3D.new()
	node.name = chunk_name
	node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(node)
	var body := StaticBody3D.new()
	body.name = "StaticTerrain"
	body.collision_layer = TERRAIN_COLLISION_LAYER
	body.collision_mask = 0
	var collision := CollisionShape3D.new()
	collision.name = "Faces"
	body.add_child(collision)
	node.add_child(body)
	return node


func _replace_geometry(node: MeshInstance3D, quad_mesh: ArrayMesh) -> void:
	node.mesh = quad_mesh
	var collision := node.get_node("StaticTerrain/Faces") as CollisionShape3D
	collision.shape = quad_mesh.create_trimesh_shape() if quad_mesh != null else null


func _mesh_chunk(start: Vector2i, size: int, obstacle: bool) -> ArrayMesh:
	var buffer := ChunkGeometry.new()
	for y in range(start.y, mini(Layout.HEIGHT, start.y + size)):
		for x in range(start.x, mini(Layout.WIDTH, start.x + size)):
			var cell := Vector2i(x, y)
			var id := Layout.index(cell)
			var kind := _kind[id]
			var solid := kind == Layout.Terrain.SOIL or kind == Layout.Terrain.ROCK
			if obstacle and not solid:
				continue
			if obstacle:
				var fragment := _obstacle_fragments[id]
				if fragment == null:
					fragment = ChunkGeometry.new()
					_append_cell(fragment, cell, id, kind, true)
					_obstacle_fragments[id] = fragment
				buffer.append_fragment(fragment)
			else:
				_append_cell(buffer, cell, id, kind, false)
	return buffer.draw(_material, _quad_indices)


func _append_cell(buffer: ChunkGeometry, cell: Vector2i, id: int, kind: int, obstacle: bool) -> void:
	var lift := 0.0
	if obstacle:
		lift = Layout.obstacle_height(kind, _layout.grade[id])
	elif kind == Layout.Terrain.WATER:
		lift = -Layout.WATER_DEPTH
	var color := _color_at(cell, id, obstacle)
	var top := PackedVector3Array()
	for corner: Vector2 in CORNERS:
		var at := Vector3(float(cell.x) + corner.x, _height_at(id, corner) + lift, float(cell.y) + corner.y)
		top.append(at)
	buffer.quad(top[0], top[1], top[2], top[3], color)
	for dir in 4:
		_side(buffer, cell, id, dir, top, color, obstacle)


func _side(buffer: ChunkGeometry, cell: Vector2i, id: int, dir: int, top: PackedVector3Array, color: Color,
		obstacle: bool) -> void:
	var adjacent: Vector2i = cell + Layout.DIRECTIONS[dir]
	var a := top[dir]
	var b := top[(dir + 1) % 4]
	var bottom_a := -0.65
	var bottom_b := -0.65
	if Layout.inside(adjacent):
		var neighbor := Layout.index(adjacent)
		var neighbor_lift := -Layout.WATER_DEPTH if _kind[neighbor] == Layout.Terrain.WATER else 0.0
		if obstacle:
			neighbor_lift += Layout.obstacle_height(_kind[neighbor], _layout.grade[neighbor])
		bottom_a = _height_at(neighbor, Vector2(a.x - adjacent.x, a.z - adjacent.y)) + neighbor_lift
		bottom_b = _height_at(neighbor, Vector2(b.x - adjacent.x, b.z - adjacent.y)) + neighbor_lift
	if obstacle:
		bottom_a = maxf(bottom_a, _height_at(id, CORNERS[dir]))
		bottom_b = maxf(bottom_b, _height_at(id, CORNERS[(dir + 1) % 4]))
	var edge_a := a.y - bottom_a
	var edge_b := b.y - bottom_b
	if edge_a <= 0.0001 and edge_b <= 0.0001:
		return
	if edge_a < 0.0:
		a = a.lerp(b, -edge_a / (edge_b - edge_a))
		bottom_a = a.y
	elif edge_b < 0.0:
		b = b.lerp(a, -edge_b / (edge_a - edge_b))
		bottom_b = b.y
	buffer.quad(a, Vector3(a.x, bottom_a, a.z), Vector3(b.x, bottom_b, b.z), b, color.darkened(0.11))


func _height_at(id: int, corner: Vector2) -> float:
	return Layout.support_height(_layout.level[id], _layout.slopes[id], corner.x, corner.y)


func _color_at(cell: Vector2i, id: int, obstacle: bool) -> Color:
	var color: Color
	if obstacle:
		color = ROCK_COLOR if _kind[id] == Layout.Terrain.ROCK else SOIL_COLORS[_layout.grade[id]]
		if _kind[id] == Layout.Terrain.ROCK and _layout.zone[id] == 4:
			color = color.lerp(Color("#985d59"), 0.28)
	elif _kind[id] == Layout.Terrain.WATER:
		color = WATER_COLOR
	elif _layout.zone[id] == 4:
		color = RED_GROUND
	else:
		match _layout.biome[id]:
			Layout.Biome.PLAIN: color = PLAIN_COLOR
			Layout.Biome.HIGHLAND: color = HIGHLAND_COLOR
			Layout.Biome.SHORE: color = SHORE_COLOR
			_: color = GROUND_COLOR
	var variation := float((cell.x * 13 + cell.y * 37 + (cell.x * cell.y) % 17) % 13) / 130.0
	return color.darkened(variation)


func _place_landmarks() -> void:
	for site in _layout.sites:
		var id: String = site.id
		var cell: Vector2i = site.cell
		var marker := _make_marker(id, cell)
		match site.kind:
			"armory":
				_cache(marker, Color("#de8b46"), Vector3(0.76, 0.42, 0.62), "武器库")
			"vault":
				_cache(marker, Color("#b285d8"), Vector3(0.78, 0.48, 0.64), "结构库")
			"siege_boss":
				_flag(marker, Color("#e27a61"), "休眠巨兽")
			"armory_parts":
				_cache(marker, Color("#eeb66a"), Vector3(0.49, 0.24, 0.36))
			"blueprint":
				_cache(marker, Color("#82c4f4"), Vector3(0.42, 0.18, 0.29))
			"modules":
				_cache(marker, Color("#76c8a2"), Vector3(0.58, 0.29, 0.44))
			"element":
				_cache(marker, Color("#83e0c2"), Vector3(0.38, 0.22, 0.34))
			_:
				_cache(marker, Color("#d1c291"), Vector3(0.53, 0.28, 0.44))

	var station := _make_marker("north", Layout.NORTH_STATION)
	var blue := Color("#6faaca")
	_box(station, Vector3(0.14, 1.42, 0.16), Vector3(-0.92, 0.71, 0.0), blue)
	_box(station, Vector3(0.14, 1.42, 0.16), Vector3(0.92, 0.71, 0.0), blue)
	_box(station, Vector3(2.05, 0.23, 0.18), Vector3(0.0, 1.46, 0.0), blue.lightened(0.2))
	_label(station, "北站", 1.83)

	for route in ["narrow", "ore", "highland"]:
		var at := _route_start(route)
		var route_marker := _make_marker("route." + route, at)
		match route:
			"narrow": _flag(route_marker, Color("#c9c59d"), "狭口")
			"ore": _flag(route_marker, Color("#dcb56a"), "富矿")
			"highland": _flag(route_marker, Color("#80b4c8"), "高地")


func _route_start(route: String) -> Vector2i:
	for cell: Vector2i in _layout.routes[route]:
		if cell.y == 116:
			return cell
	return Layout.START


func _make_marker(id: String, cell: Vector2i) -> Node3D:
	var marker := Node3D.new()
	marker.position = Vector3(cell.x + 0.5, _height_at(Layout.index(cell), Vector2(0.5, 0.5)), cell.y + 0.5)
	marker.visible = false
	add_child(marker)
	_marker_nodes[id] = marker
	_marker_cells[id] = cell
	return marker


func _cache(host: Node3D, color: Color, size: Vector3, tag: String = "") -> void:
	_box(host, size, Vector3(0, size.y * 0.5, 0), color.darkened(0.35))
	_box(host, Vector3(size.x + 0.025, 0.055, size.z + 0.025), Vector3(0, size.y, 0), color)
	_box(host, Vector3(size.x * 0.31, size.y * 0.81, 0.035), Vector3(0, size.y * 0.55, size.z * 0.51), color)
	if not tag.is_empty():
		_label(host, tag, size.y + 0.57)


func _flag(host: Node3D, color: Color, tag: String) -> void:
	_box(host, Vector3(0.055, 0.71, 0.055), Vector3(-0.17, 0.355, 0.0), color.darkened(0.2))
	_box(host, Vector3(0.27, 0.19, 0.055), Vector3(-0.02, 0.6, 0.0), color)
	_label(host, tag, 0.98)


func _box(host: Node3D, size: Vector3, pos: Vector3, color: Color) -> void:
	var mesh := BoxMesh.new()
	mesh.size = size
	var mat := StandardMaterial3D.new()
	mat.albedo_color = color
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mesh.material = mat
	var node := MeshInstance3D.new()
	node.mesh = mesh
	node.position = pos
	node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	host.add_child(node)


func _label(host: Node3D, tag: String, elevation: float) -> void:
	var label := Label3D.new()
	label.text = tag
	label.position = Vector3(0.0, elevation, 0.0)
	label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	label.font_size = 22
	label.pixel_size = 0.012
	label.outline_size = 7
	label.modulate = Color("#e6e9e8")
	host.add_child(label)
