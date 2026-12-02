extends Node3D
## Render batches for the known native terrain footprint.

const Layout := preload("res://scripts/world/world_layout.gd")
const Fixtures := preload("res://scripts/world/office_floor_fixtures.gd")
const FloorPlan := preload("res://scripts/world/office_floor_plan.gd")
const WINDOW_MARGIN := Vector2i(11, 11)
const BATCH_CAPACITY := (WINDOW_MARGIN.x * 2 + 1) * (WINDOW_MARGIN.y * 2 + 1)
const BATCH_NAMES := [
	"Workstations", "MeetingFurniture", "ArchiveCabinets", "ReinforcedEquipment",
	"WallsNorthSouth", "WallsEastWest", "StructuralPillars", "SealedFacade",
	"PrintFurniture", "PantryFurniture", "ReceptionFurniture",
	"CompactMeetingFurniture", "CompactITCabinets", "StandardITCabinets",
]
const WALL_NORTH_SOUTH := 4
const WALL_EAST_WEST := 5
const PILLAR := 6
const FACADE := 7

static var _fixture_meshes: Array[ArrayMesh] = []

var _layout: Layout
var _material: ShaderMaterial
var _floor_plan: FloorPlan
var _batches: Array[MultiMesh] = []
var _window := Rect2i()
var _stale := true


func setup(layout: Layout, material: ShaderMaterial) -> void:
	_layout = layout
	_material = material
	_floor_plan = FloorPlan.new(layout)
	_material.set_shader_parameter("office_zone_map", _floor_plan.make_texture())
	if _fixture_meshes.is_empty():
		_fixture_meshes = Fixtures.build()
	for index in _fixture_meshes.size():
		var batch := MultiMesh.new()
		batch.transform_format = MultiMesh.TRANSFORM_3D
		batch.mesh = _fixture_meshes[index]
		batch.instance_count = BATCH_CAPACITY
		batch.visible_instance_count = 0
		# Default transforms for unused slots should not inflate the active draw bounds.
		batch.custom_aabb = AABB(Vector3.ZERO, Vector3(Layout.WIDTH, 10.0, Layout.HEIGHT))
		var instances := MultiMeshInstance3D.new()
		instances.name = BATCH_NAMES[index]
		instances.multimesh = batch
		instances.material_override = _material
		instances.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(instances)
		_batches.append(batch)


func invalidate() -> void:
	_stale = true


func sync_window(camera: Camera3D, player_position: Vector3, remembered: PackedByteArray,
		fog: PackedByteArray) -> void:
	# This camera follows the player, so intersect its center ray with the local support
	# plane before determining which populated cells might enter the shot.
	var forward := camera.transform.basis.z
	var center := camera.position
	if absf(forward.y) > 0.01:
		center -= forward * ((center.y - player_position.y) / forward.y)
	var cell := Vector2i(floori(center.x), floori(center.z))
	var in_range := Rect2i(cell - WINDOW_MARGIN, WINDOW_MARGIN * 2 + Vector2i.ONE)
	var window := in_range.intersection(Rect2i(0, 0, Layout.WIDTH, Layout.HEIGHT))
	if not _stale and window == _window:
		return
	_stale = false
	_window = window
	_material.set_shader_parameter("office_fixture_window", Vector4(
		_window.position.x, _window.position.y, _window.end.x, _window.end.y
	))
	var use := PackedInt32Array()
	use.resize(_batches.size())
	for z in range(window.position.y, window.end.y):
		for x in range(window.position.x, window.end.x):
			var tile := Vector2i(x, z)
			var id := z * Layout.WIDTH + x
			var slot := fixture_batch_at(tile, remembered, fog)
			if slot < 0:
				continue
			var yaw := 0.0
			if Fixtures.batch_faces_entrance(slot):
				yaw = fixture_yaw_at(tile, remembered, fog)
			_batches[slot].set_instance_transform(use[slot], _cell_transform(x, z, id, yaw))
			use[slot] += 1
	for index in _batches.size():
		_batches[index].visible_instance_count = use[index]


func zone_at(cell: Vector2i) -> int:
	return _floor_plan.zone_at(cell)


func zone_name_at(cell: Vector2i) -> String:
	return _floor_plan.zone_name_at(cell)


func entrance_facing_at(cell: Vector2i) -> Vector2i:
	return _floor_plan.entrance_facing_at(cell)


func room_summary() -> Array[Dictionary]:
	return _floor_plan.room_summary()


func fixture_batch_at(cell: Vector2i, remembered: PackedByteArray, fog: PackedByteArray) -> int:
	if not Layout.inside(cell) or fog[Layout.index(cell) * 4] == 0:
		return -1
	var slot := _batch_for(cell, remembered, fog)
	if slot < 0 or slot > 1:
		return slot
	var zone := _room_fixture_zone(cell, remembered, fog)
	if zone == FloorPlan.Zone.IT_SERVICE:
		return Fixtures.COMPACT_IT_BATCH if slot == 0 else Fixtures.STANDARD_IT_BATCH
	if slot == 1:
		return slot
	match zone:
		FloorPlan.Zone.MEETING: return Fixtures.COMPACT_MEETING_BATCH
		FloorPlan.Zone.PRINT: return Fixtures.PRINT_BATCH
		FloorPlan.Zone.PANTRY: return Fixtures.PANTRY_BATCH
		FloorPlan.Zone.RECEPTION: return Fixtures.RECEPTION_BATCH
		_: return slot


func _room_fixture_zone(cell: Vector2i, remembered: PackedByteArray, fog: PackedByteArray) -> int:
	var zone := _floor_plan.zone_at(cell)
	if zone != FloorPlan.Zone.EXISTING:
		return zone
	# Carry the room's motif across one flush edge to known, previously unclassified furniture.
	for direction: Vector2i in Layout.DIRECTIONS:
		var adjacent := _floor_plan.zone_at(cell + direction)
		if (adjacent == FloorPlan.Zone.MEETING or adjacent == FloorPlan.Zone.IT_SERVICE) \
				and _known_floor_edge(cell, direction, remembered, fog):
			return adjacent
	return zone


func fixture_yaw_at(cell: Vector2i, remembered: PackedByteArray, fog: PackedByteArray) -> float:
	if not Layout.inside(cell) or fog[Layout.index(cell) * 4] == 0:
		return 0.0
	var preferred := _floor_plan.entrance_facing_at(cell)
	if _known_floor_edge(cell, preferred, remembered, fog):
		return Fixtures.entrance_yaw(preferred)
	for direction: Vector2i in [Vector2i.DOWN, Vector2i.LEFT, Vector2i.RIGHT, Vector2i.UP]:
		if _known_floor_edge(cell, direction, remembered, fog):
			return Fixtures.entrance_yaw(direction)
	return 0.0


func _known_floor_edge(cell: Vector2i, direction: Vector2i,
		remembered: PackedByteArray, fog: PackedByteArray) -> bool:
	var adjacent := cell + direction
	if direction == Vector2i.ZERO or not Layout.inside(adjacent):
		return false
	var from := Layout.index(cell)
	var next := Layout.index(adjacent)
	if fog[next * 4] == 0 or remembered[next] != Layout.Terrain.GROUND:
		return false
	var edge := (Vector2(direction) + Vector2.ONE) * 0.5
	var relative_edge := Vector2.ONE - edge
	var across := Vector2(-direction.y, direction.x) * 0.5
	for side: float in [-1.0, 1.0]:
		if not is_equal_approx(_height(from, edge + across * side), _height(next, relative_edge + across * side)):
			return false
	return true


func _batch_for(cell: Vector2i, remembered: PackedByteArray, fog: PackedByteArray) -> int:
	var id := Layout.index(cell)
	var terrain := remembered[id]
	if terrain == Layout.Terrain.ROCK:
		if cell.x == 0 or cell.x == Layout.WIDTH - 1:
			return FACADE
		if cell.y == 0 or cell.y == Layout.HEIGHT - 1:
			return WALL_EAST_WEST
		var x_neighbors := int(_known_rock(cell + Vector2i.LEFT, remembered, fog)) 			+ int(_known_rock(cell + Vector2i.RIGHT, remembered, fog))
		var z_neighbors := int(_known_rock(cell + Vector2i.UP, remembered, fog)) 			+ int(_known_rock(cell + Vector2i.DOWN, remembered, fog))
		if x_neighbors == z_neighbors and x_neighbors < 2:
			return PILLAR
		return WALL_EAST_WEST if x_neighbors > z_neighbors else WALL_NORTH_SOUTH
	var grade := _layout.grade[id]
	return grade - 1 if terrain == Layout.Terrain.SOIL and grade >= 1 and grade <= 4 else -1


func _known_rock(cell: Vector2i, remembered: PackedByteArray, fog: PackedByteArray) -> bool:
	if not Layout.inside(cell):
		return false
	var id := Layout.index(cell)
	return fog[id * 4] != 0 and remembered[id] == Layout.Terrain.ROCK


func _height(id: int, local: Vector2) -> float:
	return Layout.support_height(_layout.level[id], _layout.slopes[id], local.x, local.y)


func _cell_transform(x: int, z: int, id: int, yaw: float) -> Transform3D:
	var level := int(_layout.level[id])
	var slope := int(_layout.slopes[id])
	var base := Layout.support_height(level, slope, 0.0, 0.0)
	var center := Layout.support_height(level, slope, 0.5, 0.5)
	var rise_x := Layout.support_height(level, slope, 1.0, 0.0) - base
	var rise_z := Layout.support_height(level, slope, 0.0, 1.0) - base
	var shape := Basis(Vector3(1.0, rise_x, 0.0), Vector3.UP, Vector3(0.0, rise_z, 1.0))
	return Transform3D(shape * Basis(Vector3.UP, yaw), Vector3(float(x) + 0.5, center, float(z) + 0.5))
