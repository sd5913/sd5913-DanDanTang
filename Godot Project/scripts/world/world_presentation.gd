extends Node3D

const OfficeText := preload("res://scripts/ui/office_text.gd")
## Static support chunks and small dirty chunks for movable excavation geometry.
const Content := preload("res://scripts/progression/progression_content.gd")

const Layout = preload("res://scripts/world/world_layout.gd")
const Art = preload("res://scripts/core/art.gd")
const OfficeTerrainView = preload("res://scripts/world/office_terrain_view.gd")
const OfficeVeil = preload("res://scripts/world/office_veil.gd")
const TERRAIN_SHADER = preload("res://scripts/world/terrain.gdshader")
const SUPPORT_CHUNK := 16
const EXCAVATION_CHUNK := 8
const REBUILD_BUDGET := 2
const OFFICE_LOOKDEV_DEFAULT := 3
const OFFICE_SHADOW_STAGE := 2
const TERRAIN_COLLISION_LAYER := 2
const CORNERS := [Vector2(0, 0), Vector2(1, 0), Vector2(1, 1), Vector2(0, 1)]
const GROUND_COLOR := Color("#7f845d")
const PLAIN_COLOR := Color("#89925e")
const HIGHLAND_COLOR := Color("#75828e")
const SHORE_COLOR := Color("#768c85")
const RED_GROUND := Color("#8d7361")
const SOIL_COLORS := [
	Color("#947853"), Color("#cca675"), Color("#7e9ba6"), Color("#9c789b"), Color("#ad5d68"),
]
const ROCK_COLOR := Color("#566779")
const WATER_COLOR := Color("#54889a")
const SURFACE_RAMP := 1
const SURFACE_SOIL_START := 1
const SURFACE_ROCK := 6
const SURFACE_WATER := 7
const RED_STAMP := 8
const TERRACE := 16
const DESTROYED_DAMAGE_VALUE := 255
const REBUILD_ACTUAL := 1
const REBUILD_MEMORY := 2
const RELIEF_VIEW_PITCH_MIN := 0.75
const RELIEF_WALL_HEIGHT := Vector2(0.32, 0.68)
const RELIEF_DISTANCE_SQUARED := Vector2(9.9225, 16.0)
const RELIEF_DEPTH_FEATHER := Vector2(0.18, 0.44)
const RELIEF_DEPTH_LIMIT := 4.6
const RELIEF_SOURCE_RADIUS_SQUARED := 36.0
const RELIEF_MAX_COVERAGE := 1.0
const RELIEF_PICK_COVERAGE := 0.75
const POINTER_OCCLUDER_CUT := 0.72
const POINTER_VEIL_THRESHOLD := 192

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

	func box(bounds: AABB) -> void:
		var bottom := PackedVector3Array()
		var top := PackedVector3Array()
		for corner: Vector2 in CORNERS:
			var base := bounds.position + Vector3(corner.x * bounds.size.x, 0.0, corner.y * bounds.size.z)
			bottom.append(base)
			top.append(base + Vector3.UP * bounds.size.y)
		quad(top[0], top[1], top[2], top[3], Color.WHITE)
		quad(bottom[3], bottom[2], bottom[1], bottom[0], Color.WHITE)
		for side in 4:
			var next := (side + 1) % 4
			quad(top[side], bottom[side], bottom[next], top[next], Color.WHITE)

	func draw(material: Material, quad_indices: PackedInt32Array) -> ArrayMesh:
		if vertices.is_empty():
			return null
		var arrays: Array = []
		arrays.resize(Mesh.ARRAY_MAX)
		arrays[Mesh.ARRAY_VERTEX] = vertices
		arrays[Mesh.ARRAY_NORMAL] = normals
		arrays[Mesh.ARRAY_COLOR] = colors
		var quads := vertices.size() >> 2
		while quad_indices.size() < quads * 6:
			var first := (quad_indices.size() / 6) * 4
			for corner: int in [0, 1, 2, 0, 2, 3]:
				quad_indices.append(first + corner)
		arrays[Mesh.ARRAY_INDEX] = quad_indices.slice(0, quads * 6)
		var mesh := ArrayMesh.new()
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
		mesh.surface_set_material(0, material)
		return mesh


var _layout: Layout
var _kind := PackedByteArray()
var _memory_kind := PackedByteArray()
var _view_pixels := PackedByteArray()
var _damage := PackedByteArray()
var _actual_damage := PackedByteArray()
var _material := ShaderMaterial.new()
var _fog_texture: ImageTexture
var _damage_texture: ImageTexture
var _office_view: OfficeTerrainView
var _office_camera_back := Vector3.INF
var _occlusion: OfficeVeil
var _soil_chunks: Dictionary = {}
var _actual_meshes: Dictionary = {}
var _differing_chunks: Dictionary = {}
var _dirty: Dictionary = {}
# Excavating one tile changes its faces and the adjoining faces of its four neighbors.
var _obstacle_fragments: Array[ChunkGeometry] = []
var _quad_indices := PackedInt32Array()
var _damage_dirty := false
var _furniture_collision_chunks := {}
var _fog_dirty := false
var _relief_focus := Vector3.INF
var _marker_nodes: Dictionary = {}
var _localized_labels: Array[Label3D] = []
var _marker_cells: Dictionary = {}
var _consumed: Dictionary = {}
var frame_capture: Node
var pointer_veil_revision := 0
var lookdev_stage: int = OFFICE_LOOKDEV_DEFAULT


func setup(layout: Layout, terrain: PackedByteArray, hp: PackedFloat64Array, explored: PackedByteArray,
		visible_now: PackedByteArray, observed_kind: PackedByteArray,
		observed_soil: PackedFloat64Array) -> void:
	_layout = layout
	_kind = terrain.duplicate()
	_memory_kind = _layout.kind.duplicate()
	_obstacle_fragments.resize(Layout.SIZE)
	for id in Layout.SIZE:
		if _layout.furniture_id_at(id) < 0:
			continue
		var cell := Layout.coordinate(id)
		_furniture_collision_chunks[_chunk_at(cell)] = true
		for offset: Vector2i in Layout.DIRECTIONS:
			if Layout.inside(cell + offset):
				_furniture_collision_chunks[_chunk_at(cell + offset)] = true
	for quad: int in SUPPORT_CHUNK * SUPPORT_CHUNK * 5:
		var first := quad * 4
		for corner: int in [0, 1, 2, 0, 2, 3]:
			_quad_indices.append(first + corner)
	_view_pixels.resize(Layout.SIZE * 4)
	_damage.resize(Layout.SIZE)
	_actual_damage.resize(Layout.SIZE)
	for id in Layout.SIZE:
		_view_pixels[id * 4 + 1] = (_layout.level[id] << 3) | _layout.slopes[id]
		if explored[id] != 0:
			_memory_kind[id] = _kind[id] if visible_now[id] != 0 else observed_kind[id]
		if _memory_kind[id] != _kind[id]:
			_adjust_difference(Vector2i(id % Layout.WIDTH, id / Layout.WIDTH), 1)
		if _kind[id] == Layout.Terrain.SOIL:
			_actual_damage[id] = _soil_damage(id, hp[id])
		elif _layout.kind[id] == Layout.Terrain.SOIL:
			_actual_damage[id] = DESTROYED_DAMAGE_VALUE
		if visible_now[id] != 0:
			_damage[id] = _actual_damage[id]
		elif explored[id] != 0 and _memory_kind[id] == Layout.Terrain.SOIL and observed_soil[id] >= 0.0:
			_damage[id] = _soil_damage(id, observed_soil[id])
	_fog_texture = ImageTexture.create_from_image(_view_image())
	_damage_texture = ImageTexture.create_from_image(_to_image(_damage))
	_material.shader = TERRAIN_SHADER
	_material.set_shader_parameter("fog_map", _fog_texture)
	_material.set_shader_parameter("damage_map", _damage_texture)
	_material.set_shader_parameter("grid_dimensions", Vector2(Layout.WIDTH, Layout.HEIGHT))
	_material.set_shader_parameter("level_height", Layout.LEVEL_HEIGHT)
	_material.set_shader_parameter("relief_pitch_min", RELIEF_VIEW_PITCH_MIN)
	_material.set_shader_parameter("relief_wall_height", RELIEF_WALL_HEIGHT)
	_material.set_shader_parameter("relief_distance_squared", RELIEF_DISTANCE_SQUARED)
	_material.set_shader_parameter("relief_depth_feather", RELIEF_DEPTH_FEATHER)
	_material.set_shader_parameter("relief_depth_limit", RELIEF_DEPTH_LIMIT)
	_material.set_shader_parameter("relief_source_radius_squared", RELIEF_SOURCE_RADIUS_SQUARED)
	_material.set_shader_parameter("relief_max_coverage", RELIEF_MAX_COVERAGE)
	_material.set_shader_parameter("office_occluder_veil_cut", POINTER_OCCLUDER_CUT)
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
			_refresh_chunk(at, REBUILD_ACTUAL | REBUILD_MEMORY)
	_place_landmarks()
	update_fog(explored, visible_now)
	_flush_textures()
	if ProjectSettings.get_setting("estd/presentation/office", false):
		_material.set_shader_parameter("office_finish", true)
		_office_view = OfficeTerrainView.new()
		_office_view.name = "OfficeFloorFixtures"
		_occlusion = OfficeVeil.new()
		add_child(_office_view)
		_office_view.setup(_layout, _material)
		set_office_lookdev_stage(lookdev_stage)
	else:
		_material.set_shader_parameter("office_lookdev_stage", 0)


func set_office_lookdev_stage(stage: int) -> void:
	lookdev_stage = clampi(stage, 0, OFFICE_LOOKDEV_DEFAULT)
	if _office_view != null:
		_material.set_shader_parameter("office_lookdev_stage", lookdev_stage)
		_office_view.set_fixture_shadows_enabled(lookdev_stage >= OFFICE_SHADOW_STAGE)


func _soil_damage(id: int, hp: float) -> int:
	return roundi(254.0 * (1.0 - clampf(hp / _layout.soil_maximum(id), 0.0, 1.0)))


func soil_changed(cell: Vector2i, kind: int, hp: float) -> void:
	var id := Layout.index(cell)
	var visible := _view_pixels[id * 4] == 255
	var removed := _kind[id] == Layout.Terrain.SOIL and kind == Layout.Terrain.GROUND
	if _kind[id] != kind:
		var differed := _memory_kind[id] != _kind[id]
		_kind[id] = kind
		if visible:
			_write_office_veil(id, 0)
			_memory_kind[id] = kind
			if _office_view != null:
				_office_view.invalidate()
				_office_view.sync_dressing_veil(id, _memory_kind, _view_pixels)
			_set_view_cell(id, 255)
			_fog_dirty = true
		var differs := _memory_kind[id] != kind
		if differs != differed:
			_adjust_difference(cell, 1 if differs else -1)
		var flags := REBUILD_ACTUAL | (REBUILD_MEMORY if visible else 0)
		_mark_neighborhood(cell, flags)
	var damage := DESTROYED_DAMAGE_VALUE if removed else 0
	if kind == Layout.Terrain.SOIL:
		damage = _soil_damage(id, hp)
	_actual_damage[id] = damage
	if visible:
		_remember_damage(id)


func _remember_damage(id: int) -> void:
	if _damage[id] != _actual_damage[id]:
		_damage[id] = _actual_damage[id]
		_damage_dirty = true


func _remember_cell(id: int) -> void:
	if _memory_kind[id] != _kind[id]:
		var cell := Vector2i(id % Layout.WIDTH, id / Layout.WIDTH)
		_write_office_veil(id, 0)
		_memory_kind[id] = _kind[id]
		if _office_view != null:
			_office_view.invalidate()
			_office_view.sync_dressing_veil(id, _memory_kind, _view_pixels)
		_adjust_difference(cell, -1)
		_mark_neighborhood(cell, REBUILD_MEMORY)
	_remember_damage(id)


func _chunk_at(cell: Vector2i) -> Vector2i:
	return Vector2i(cell.x - cell.x % EXCAVATION_CHUNK, cell.y - cell.y % EXCAVATION_CHUNK)


func _adjust_difference(cell: Vector2i, amount: int) -> void:
	var center := _chunk_at(cell)
	_count_difference(center, amount)
	for direction: Vector2i in Layout.DIRECTIONS:
		var adjacent := cell + direction
		if not Layout.inside(adjacent):
			continue
		var other := _chunk_at(adjacent)
		if center != other:
			_count_difference(other, amount)


func _count_difference(at: Vector2i, amount: int) -> void:
	var count := int(_differing_chunks.get(at, 0)) + amount
	if count == 0:
		_differing_chunks.erase(at)
	else:
		_differing_chunks[at] = count


func _mark_neighborhood(cell: Vector2i, flags: int) -> void:
	_mark_chunk(cell, flags)
	for direction: Vector2i in Layout.DIRECTIONS:
		_mark_chunk(cell + direction, flags)


func _mark_chunk(cell: Vector2i, flags: int) -> void:
	if not Layout.inside(cell):
		return
	if flags & REBUILD_ACTUAL:
		_obstacle_fragments[Layout.index(cell)] = null
	var at := _chunk_at(cell)
	_dirty[at] = int(_dirty.get(at, 0)) | flags


func update_fog(explored: PackedByteArray, visible_now: PackedByteArray) -> void:
	for id in Layout.SIZE:
		_set_view_cell(id, 255 if visible_now[id] else (75 if explored[id] else 0))
	_fog_dirty = true
	refresh_landmarks(visible_now)


func update_visible_cells(previous:PackedInt32Array,current:PackedInt32Array,explored:PackedByteArray,visible_now:PackedByteArray) -> void:
	for id:int in previous:
		if visible_now[id] == 0 and _view_pixels[id * 4] == 255:
			_set_view_cell(id, 75 if explored[id] else 0)
			_fog_dirty=true
	for id:int in current:
		if _view_pixels[id * 4] != 255:
			_set_view_cell(id, 255)
			_fog_dirty=true
			_remember_cell(id)
	refresh_landmarks(visible_now)


func _set_view_cell(id: int, visibility: int) -> void:
	var pixel := id * 4
	var previous := int(_view_pixels[pixel])
	var knowledge_changed := (previous != 0) != (visibility != 0)
	if visibility != 255:
		_write_office_veil(id, 0)
	_view_pixels[pixel] = visibility
	# Red is fog, green encodes the support plane, and blue admits currently visible ground.
	_view_pixels[pixel + 2] = 255 if visibility == 255 and _kind[id] == Layout.Terrain.GROUND else 0
	# Office batches use known/unknown and remembered terrain kind. Fog intensity uses its own texture.
	if _office_view != null:
		if knowledge_changed:
			_office_view.invalidate()
		if (previous == 255) != (visibility == 255):
			_office_view.sync_dressing_veil(id, _memory_kind, _view_pixels)


func update_foreground_view(camera: Camera3D, player_position: Vector3, delta: float) -> void:
	var camera_back := camera.global_basis.z.normalized()
	if camera_back != _office_camera_back:
		_office_camera_back = camera_back
		_material.set_shader_parameter("office_camera_back", camera_back)
	if _office_view != null:
		_office_view.sync_window(camera, player_position, _memory_kind, _view_pixels)
	if camera.projection != Camera3D.PROJECTION_ORTHOGONAL:
		if _relief_focus.is_finite():
			_relief_focus = Vector3.INF
			_material.set_shader_parameter("relief_focus", Vector4.ZERO)
		return
	var focus := player_position
	if _relief_focus.is_finite():
		focus = _relief_focus.lerp(player_position, 1.0 - exp(-14.0 * delta))
		if focus.distance_squared_to(_relief_focus) < 0.000001:
			return
	_relief_focus = focus
	_material.set_shader_parameter("relief_focus", Vector4(focus.x, focus.y, focus.z, 1.0))


func update_office_occlusion(camera: Camera3D, actor_position: Vector3, enemies: PackedVector3Array, delta: float) -> void:
	if _occlusion == null:
		return
	var markers := PackedVector3Array()
	for node: Node3D in _marker_nodes.values():
		if node.visible:
			markers.append(node.position + Vector3.UP * 0.24)
	var changed := _occlusion.update(camera, actor_position, enemies, markers,
		_layout, _memory_kind, _view_pixels, delta)
	for id: int in changed:
		_write_office_veil(id, changed[id])


func profile_visible_veil_cells() -> int:
	var count := 0
	if _occlusion != null:
		for id: int in _occlusion.strength:
			var pixel := id * 4
			if _view_pixels[pixel] == 255 and _view_pixels[pixel + 3] > 0:
				count += 1
	return count


func has_pointer_fixture(cell: Vector2i) -> bool:
	return _office_view != null and _office_view.has_pointer_fixture(cell)


func pointer_fixture_contact(cell: Vector2i, origin: Vector3, delta: Vector3, entry: float, exit: float) -> float:
	if _office_view == null:
		return NAN
	return _office_view.pointer_fixture_contact(cell, origin, delta, entry, exit, pointer_veil_cut(cell))


func pointer_veil_cut(cell: Vector2i) -> float:
	if not Layout.inside(cell):
		return INF
	var id := Layout.index(cell)
	return POINTER_OCCLUDER_CUT if _view_pixels[id * 4 + 3] >= POINTER_VEIL_THRESHOLD and _pointer_occluder(id) else INF


func _pointer_occluder(id: int) -> bool:
	if _layout.recipe_version < Layout.OFFICE_RECIPE_VERSION or _view_pixels[id * 4] != 255 \
			or _layout.furniture_id_at(id) >= 0:
		return false
	var terrain := _memory_kind[id]
	var grade := _layout.grade[id]
	return terrain == Layout.Terrain.ROCK or (terrain == Layout.Terrain.SOIL and grade >= 1 and grade <= 3)


func _write_office_veil(id: int, alpha: int) -> void:
	var pixel := id * 4 + 3
	var previous := int(_view_pixels[pixel])
	if alpha == previous:
		return
	if (previous >= POINTER_VEIL_THRESHOLD) != (alpha >= POINTER_VEIL_THRESHOLD) and _pointer_occluder(id):
		pointer_veil_revision += 1
	_view_pixels[pixel] = alpha
	if _office_view != null and (previous >= OfficeTerrainView.DRESSING_VEIL_THRESHOLD) != (alpha >= OfficeTerrainView.DRESSING_VEIL_THRESHOLD):
		_office_view.sync_dressing_veil(id, _memory_kind, _view_pixels)
	_fog_dirty = true


func pick_relieved_floor(hit: Vector3, ray_dir: Vector3) -> Vector3:
	if not _relief_focus.is_finite() or not hit.is_finite() or ray_dir.y > -RELIEF_VIEW_PITCH_MIN:
		return Vector3.INF
	var source := Vector2i(floori(hit.x), floori(hit.z))
	if not Layout.inside(source):
		return Vector3.INF
	var id := Layout.index(source)
	if _view_pixels[id * 4] == 0:
		return Vector3.INF
	var kind := _memory_kind[id]
	var shape := _layout.obstacle_rise(id, kind)
	var xz := Vector2(hit.x, hit.z)
	var focus := Vector2(_relief_focus.x, _relief_focus.z)
	if xz.distance_squared_to(focus) >= RELIEF_SOURCE_RADIUS_SQUARED:
		return Vector3.INF
	var offset := xz - Vector2(source)
	var height := hit.y - _height_at(id, offset)
	if height <= RELIEF_WALL_HEIGHT.x or height > shape + 0.005:
		return Vector3.INF

	# Only redirect into the next cell when its floor is currently known.
	# This keeps the visual cursor from skipping other walls or occupied tiles.
	var ray := Vector2(ray_dir.x, ray_dir.z) / -ray_dir.y
	var exit: float = minf(_relief_exit(offset.x, ray.x), _relief_exit(offset.y, ray.y))
	if exit >= RELIEF_DEPTH_LIMIT:
		return Vector3.INF
	var next := xz + ray * (exit + 0.0001)
	var cell := Vector2i(floori(next.x), floori(next.y))
	if not Layout.inside(cell):
		return Vector3.INF
	var destination := Layout.index(cell)
	if _view_pixels[destination * 4 + 2] == 0 or get_parent().building_at(cell) != "":
		return Vector3.INF
	var base := _height_at(destination, Vector2.ZERO)
	var gradient := Vector2(_height_at(destination, Vector2.RIGHT) - base, _height_at(destination, Vector2.DOWN) - base)
	var drop := (hit.y - base - gradient.dot(xz - Vector2(cell))) / (1.0 + gradient.dot(ray))
	var floor_at := xz + ray * drop
	if drop < exit or drop > RELIEF_DEPTH_LIMIT or Vector2i(floori(floor_at.x), floori(floor_at.y)) != cell:
		return Vector3.INF
	var distance := floor_at.distance_squared_to(focus)
	var coverage: float = RELIEF_MAX_COVERAGE * smoothstep(RELIEF_WALL_HEIGHT.x, RELIEF_WALL_HEIGHT.y, height) \
		* (1.0 - smoothstep(RELIEF_DISTANCE_SQUARED.x, RELIEF_DISTANCE_SQUARED.y, distance)) \
		* smoothstep(RELIEF_DEPTH_FEATHER.x, RELIEF_DEPTH_FEATHER.y, drop)
	return Vector3(floor_at.x, hit.y - drop, floor_at.y) if coverage >= RELIEF_PICK_COVERAGE else Vector3.INF


func _relief_exit(in_cell: float, ray: float) -> float:
	if absf(ray) < 0.00001:
		return INF
	return ((1.0 - in_cell) if ray > 0.0 else in_cell) / absf(ray)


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
		node.visible = not consumed and _view_pixels[Layout.index(_marker_cells[id]) * 4] == 255


func _process(_delta: float) -> void:
	if _dirty.is_empty() and not _fog_dirty and not _damage_dirty:
		return
	var started := Time.get_ticks_usec() if frame_capture else 0
	var remaining := REBUILD_BUDGET
	for at: Vector2i in _dirty.keys():
		var flags: int = _dirty[at]
		var cost := 2 if flags == (REBUILD_ACTUAL | REBUILD_MEMORY) and _differing_chunks.has(at) else 1
		if remaining < cost:
			break
		_refresh_chunk(at, flags)
		_dirty.erase(at)
		remaining -= cost
	_flush_textures()
	if frame_capture: frame_capture.terrain_view_us += Time.get_ticks_usec() - started


func _flush_textures() -> void:
	if _fog_dirty:
		_fog_texture.update(_view_image())
		_fog_dirty = false
	if _damage_dirty:
		_damage_texture.update(_to_image(_damage))
		_damage_dirty = false


func _to_image(buffer: PackedByteArray) -> Image:
	return Image.create_from_data(Layout.WIDTH, Layout.HEIGHT, false, Image.FORMAT_R8, buffer)


func _view_image() -> Image:
	return Image.create_from_data(Layout.WIDTH, Layout.HEIGHT, false, Image.FORMAT_RGBA8, _view_pixels)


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
	_set_collider(node, quad_mesh)


func _set_collider(node: MeshInstance3D, quad_mesh: ArrayMesh) -> void:
	var collision := node.get_node("StaticTerrain/Faces") as CollisionShape3D
	collision.shape = quad_mesh.create_trimesh_shape() if quad_mesh != null else null


func _refresh_chunk(at: Vector2i, flags: int) -> void:
	var node: MeshInstance3D = _soil_chunks[at]
	if flags & REBUILD_ACTUAL:
		var mesh := _mesh_chunk(at, EXCAVATION_CHUNK, true)
		_actual_meshes[at] = mesh
		var collision_mesh := _mesh_chunk(at, EXCAVATION_CHUNK, true, false, true) if _furniture_collision_chunks.has(at) else mesh
		_set_collider(node, collision_mesh)
	if flags & REBUILD_MEMORY:
		node.mesh = _mesh_chunk(at, EXCAVATION_CHUNK, true, true) if _differing_chunks.has(at) else _actual_meshes[at]


func _mesh_chunk(start: Vector2i, size: int, obstacle: bool, remembered := false, contacts := false) -> ArrayMesh:
	var buffer := ChunkGeometry.new()
	var terrain := _memory_kind if remembered else _kind
	for y in range(start.y, mini(Layout.HEIGHT, start.y + size)):
		for x in range(start.x, mini(Layout.WIDTH, start.x + size)):
			var cell := Vector2i(x, y)
			var id := Layout.index(cell)
			var kind := terrain[id]
			var solid := kind == Layout.Terrain.SOIL or kind == Layout.Terrain.ROCK
			if obstacle and not solid:
				continue
			if contacts and _layout.furniture_id_at(id) >= 0:
				if _layout.furniture_id_at(id) == id:
					for bounds: AABB in get_parent().furniture_contact_boxes(id):
						buffer.box(bounds)
				continue
			if obstacle and not remembered and not contacts:
				var fragment := _obstacle_fragments[id]
				if fragment == null:
					fragment = ChunkGeometry.new()
					_append_cell(fragment, cell, id, kind, true, terrain)
					_obstacle_fragments[id] = fragment
				buffer.append_fragment(fragment)
			else:
				_append_cell(buffer, cell, id, kind, obstacle, terrain, contacts)
	return buffer.draw(_material, _quad_indices)


func _append_cell(buffer: ChunkGeometry, cell: Vector2i, id: int, kind: int, obstacle: bool, terrain: PackedByteArray,
		contacts := false) -> void:
	var lift := 0.0
	if obstacle:
		lift = Layout.obstacle_height(kind, _layout.grade[id])
	elif kind == Layout.Terrain.WATER:
		lift = -Layout.WATER_DEPTH
	var color := _color_at(cell, id, kind, obstacle)
	var top := PackedVector3Array()
	for corner: Vector2 in CORNERS:
		var at := Vector3(float(cell.x) + corner.x, _height_at(id, corner) + lift, float(cell.y) + corner.y)
		top.append(at)
	buffer.quad(top[0], top[1], top[2], top[3], color)
	for dir in 4:
		_side(buffer, cell, id, dir, top, color, obstacle, terrain, contacts)


func _side(buffer: ChunkGeometry, cell: Vector2i, id: int, dir: int, top: PackedVector3Array, color: Color,
		obstacle: bool, terrain: PackedByteArray, contacts := false) -> void:
	var adjacent: Vector2i = cell + Layout.DIRECTIONS[dir]
	var a := top[dir]
	var b := top[(dir + 1) % 4]
	var bottom_a := -0.65
	var bottom_b := -0.65
	if Layout.inside(adjacent):
		var neighbor := Layout.index(adjacent)
		var neighbor_lift := -Layout.WATER_DEPTH if terrain[neighbor] == Layout.Terrain.WATER else 0.0
		if obstacle and (not contacts or _layout.furniture_id_at(neighbor) < 0):
			neighbor_lift += Layout.obstacle_height(terrain[neighbor], _layout.grade[neighbor])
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


func _color_at(cell: Vector2i, id: int, kind: int, obstacle: bool) -> Color:
	var color: Color
	var red := _layout.zone[id] == 4
	var depth := float(_layout.tier - 1)
	if obstacle:
		color = ROCK_COLOR if kind == Layout.Terrain.ROCK else SOIL_COLORS[_layout.grade[id]]
		if red and kind == Layout.Terrain.ROCK:
			color = color.lerp(Color("#917266"), 0.30)
		elif not red:
			color = color.lerp(Color("#78869c"), depth * (0.12 if kind == Layout.Terrain.SOIL else 0.10))
	elif kind == Layout.Terrain.WATER:
		color = WATER_COLOR.lerp(Color("#47768b"), depth * 0.12)
	elif red:
		color = RED_GROUND
	else:
		match _layout.biome[id]:
			Layout.Biome.PLAIN: color = PLAIN_COLOR
			Layout.Biome.HIGHLAND: color = HIGHLAND_COLOR
			Layout.Biome.SHORE: color = SHORE_COLOR
			_: color = GROUND_COLOR
		color = color.lerp(Color("#6b817d"), depth * 0.14)
	var pattern := cell.x * 13 + cell.y * 37 + (cell.x * cell.y) % 17
	var variation := float(pattern % 13) / 130.0
	var surface := 0
	if obstacle:
		surface = SURFACE_ROCK if kind == Layout.Terrain.ROCK else SURFACE_SOIL_START + _layout.grade[id]
	elif kind == Layout.Terrain.WATER:
		surface = SURFACE_WATER
	elif _layout.slopes[id] != Layout.Slope.FLAT:
		surface = SURFACE_RAMP
	color = color.darkened(variation * (0.19 if surface == 0 else 0.65))
	var accents := TERRACE if _layout.level[id] > 0 else 0
	if red and pattern % 5 == 0:
		accents |= RED_STAMP
	# The alpha channel encodes the opaque surface class and material accents.
	color.a = float(surface | accents) / 32.0
	return color


func _place_landmarks() -> void:
	for site in _layout.sites:
		if not Content.site_available(site):
			continue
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
	var blue := Color("#8dbec9")
	var gantry := Art.Geometry.new()
	for side: float in [-1.0, 1.0]:
		gantry.block(Vector3(side * 0.83, 0.10, 0), Vector3(0.32, 0.20, 0.43), Art.INK, 0.17)
		gantry.block(Vector3(side * 0.83, 0.69, 0), Vector3(0.14, 1.19, 0.19), Art.STEEL, 0.14)
		gantry.block(Vector3(side * 0.72, 1.24, 0), Vector3(0.34, 0.12, 0.23), blue, 0.11)
	gantry.block(Vector3(0, 1.38, 0), Vector3(1.93, 0.22, 0.30), blue, 0.13, 0.93)
	gantry.block(Vector3(0, 1.43, 0.16), Vector3(0.83, 0.14, 0.033), Art.INK, 0.10)
	gantry.tube(Vector3(0.69, 1.47, 0), Vector3(0.69, 1.79, 0), 0.019, Art.CREAM)
	Art.mesh_model(station, gantry.mesh())
	_label(station, "北站", 1.77)

	for route in ["narrow", "ore", "highland"]:
		var at := _route_start(route)
		var route_marker := _make_marker("route." + route, at)
		match route:
			"narrow": _route_sign(route_marker, Color("#bbbe9c"), "后勤走廊")
			"ore": _route_sign(route_marker, Color("#debc84"), "档案走廊")
			"highland": _route_sign(route_marker, Color("#84c1c5"), "管理层走廊")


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
	var crate := Art.Geometry.new()
	crate.block(Vector3.UP * size.y * 0.5, size, color.darkened(0.38), 0.15)
	crate.block(Vector3.UP * size.y, Vector3(size.x + 0.025, 0.07, size.z + 0.025), color, 0.15, 0.92)
	for side: float in [-1.0, 1.0]:
		crate.block(Vector3(side * size.x * 0.26, size.y * 0.74, size.z * 0.51),
			Vector3(size.x * 0.12, size.y * 0.47, 0.037), Art.CREAM, 0.11)
	Art.OfficeOutline.draw_on(Art.mesh_model(host, crate.mesh()), &"fixture")
	var halo := Art.marker(color.lightened(0.18), maxf(size.x, size.z) + 0.16)
	halo.name = "SupplyHalo"
	halo.position.y = 0.026
	host.add_child(halo)
	if not tag.is_empty():
		_label(host, tag, size.y + 0.41)


func _flag(host: Node3D, color: Color, tag: String) -> void:
	var sign := Art.Geometry.new()
	sign.block(Vector3(-0.05, 0.06, 0), Vector3(0.17, 0.12, 0.17), Art.INK, 0.15)
	sign.block(Vector3(-0.05, 0.24, 0), Vector3(0.032, 0.43, 0.033), Art.STEEL)
	sign.block(Vector3(0, 0.43, 0), Vector3(0.20, 0.13, 0.059), color, 0.12, 0.87)
	Art.mesh_model(host, sign.mesh())
	_label(host, tag, 0.72)


func _route_sign(host: Node3D, color: Color, tag: String) -> void:
	var sign := Art.Geometry.new()
	var offset := Vector3(-0.28, 0.0, 0.10)
	sign.block(offset + Vector3(0.0, 0.045, 0.0), Vector3(0.36, 0.09, 0.30), Art.INK, 0.10)
	sign.block(offset + Vector3(0.0, 0.13, 0.0), Vector3(0.067, 0.18, 0.08), Art.STEEL)
	sign.block(offset + Vector3(0.0, 0.23, 0.0), Vector3(0.34, 0.045, 0.22), color.darkened(0.58), 0.08)
	sign.block(offset + Vector3(0.0, 0.254, -0.06), Vector3(0.28, 0.017, 0.028), color)
	sign.block(offset + Vector3(-0.044, 0.256, 0.026), Vector3(0.175, 0.016, 0.019), Art.CREAM)
	Art.mesh_model(host, sign.mesh())
	_label(host, tag, 0.47, offset)


func refresh_locale() -> void:
	for label in _localized_labels:
		if is_instance_valid(label):
			label.text = OfficeText.line(String(label.get_meta("office_text_source")))


func _label(host: Node3D, tag: String, elevation: float, offset := Vector3.ZERO) -> void:
	var label := Label3D.new()
	label.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	label.text = OfficeText.line(tag)
	label.set_meta("office_text_source", tag)
	_localized_labels.append(label)
	label.position = offset + Vector3.UP * elevation
	label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	label.font_size = 22
	label.pixel_size = 0.007
	label.outline_size = 4
	label.modulate = Color("#eddfbf")
	label.outline_modulate = Art.INK
	host.add_child(label)
