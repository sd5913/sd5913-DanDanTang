extends Node3D
## Render batches for the known native terrain footprint.

const Layout := preload("res://scripts/world/world_layout.gd")
const Fixtures := preload("res://scripts/world/office_floor_fixtures.gd")
const DepthFixtures := preload("res://scripts/world/office_depth_fixtures.gd")
const PointerMesh := preload("res://scripts/world/office_pointer_mesh.gd")
const FloorPlan := preload("res://scripts/world/office_floor_plan.gd")
const RoomDressing := preload("res://scripts/world/office_room_dressing.gd")
const Layout03 := preload("res://scripts/world/office_layout03_fixtures.gd")
const BoundaryWalls := preload("res://scripts/world/office_boundary_walls.gd")
const FURNITURE_INK := preload("res://scripts/world/office_furniture_outline.gdshader")
const ORIGINAL_FURNITURE_BEGIN := 14
const ORIGINAL_FURNITURE_END := 21
const DRESSING_VEIL_THRESHOLD := RoomDressing.VEIL_HIDE_ALPHA
const WINDOW_MARGIN := Vector2i(11, 11)
const BATCH_CAPACITY := (WINDOW_MARGIN.x * 2 + 1) * (WINDOW_MARGIN.y * 2 + 1)
const FURNITURE_RECIPE := 5
const SINGLE_DESK_START := 31
const SINGLE_CHAIR_START := 35
const RECIPE7_REPLACE := 128
const ROCK_FLOOR_MASK := 64
const TABLE_NAMES := ["OfficeDesks", "MeetingTables", "LongTables", "ExecutiveDesks"]
const BATCH_NAMES := [
	"Workstations", "MeetingFurniture", "ArchiveCabinets", "ReinforcedEquipment",
	"WallsNorthSouth", "WallsEastWest", "StructuralPillars", "SealedFacade",
	"PrintFurniture", "PantryFurniture", "ReceptionFurniture",
	"CompactMeetingFurniture", "CompactITCabinets", "StandardITCabinets",
	"OriginalRedOfficeChair", "OriginalMeetingChair", "OriginalArmlessChair",
	"OriginalOfficeDesk", "OriginalMeetingTable", "OriginalExecutiveDesk",
	"OriginalWideFilingCabinet", "OriginalTallFilingCabinet",
	"LowOfficePartition", "AcousticOfficePartition", "FacilitiesPartition",
	"PermanentWallEnd", "PermanentWallStraight", "PermanentWallCorner",
	"PermanentWallTee", "PermanentWallCross", "PermanentColumn",
]
const REINFORCED_BARRIER := 3
const WALL_NORTH_SOUTH := 4
const WALL_EAST_WEST := 5
const PILLAR := 6
const FACADE := 7
const PARTITION_START := 22
const WALL_END := 25
const WALL_STRAIGHT := 26
const WALL_CORNER := 27
const WALL_TEE := 28
const WALL_CROSS := 29
const COLUMN := 30
const WALL_DIRECTIONS := [Vector2i.DOWN, Vector2i.RIGHT, Vector2i.UP, Vector2i.LEFT]
# A wall bit represents a known connection in +Z, +X, -Z, -X order.
const WALL_PLACEMENT := [
	Vector2i(COLUMN, 0), Vector2i(WALL_END, 0), Vector2i(WALL_END, 1), Vector2i(WALL_CORNER, 0),
	Vector2i(WALL_END, 2), Vector2i(WALL_STRAIGHT, 0), Vector2i(WALL_CORNER, 1), Vector2i(WALL_TEE, 0),
	Vector2i(WALL_END, 3), Vector2i(WALL_CORNER, 3), Vector2i(WALL_STRAIGHT, 1), Vector2i(WALL_TEE, 3),
	Vector2i(WALL_CORNER, 2), Vector2i(WALL_TEE, 2), Vector2i(WALL_TEE, 1), Vector2i(WALL_CROSS, 0),
]

static var _fixture_meshes: Array[ArrayMesh] = []
static var _depth_meshes: Array[ArrayMesh] = []
static var _pointer_meshes: Array[PointerMesh] = []

class PointerPlacement:
	var mesh: PointerMesh
	var world_to_mesh: Transform3D

var _pointer_geometry: Dictionary[int, PointerPlacement] = {}
var _layout: Layout
var _material: ShaderMaterial
var _floor_plan: FloorPlan
var _dressing: RoomDressing
var _batches: Array[MultiMesh] = []
var _fixture_instances: Array[MultiMeshInstance3D] = []
var _furniture_by_cell := PackedInt32Array()
var _furniture: Array[Dictionary] = []
var _replacement_texture: ImageTexture
var _replacement_pixels := PackedByteArray()
var _window := Rect2i()
var _stale := true
var _single_desks := false
var _boundary: BoundaryWalls


func _make_portal_texture() -> ImageTexture:
	var slots := PackedByteArray()
	slots.resize(Layout.SIZE * 3)
	for room: Dictionary in _floor_plan.room_summary():
		var entrance: Vector2i = room.entrance
		if not Layout.inside(entrance):
			continue
		var level := int(_layout.level[Layout.index(entrance)])
		if not _portal_floor(entrance, level):
			continue
		for index in Layout.DIRECTIONS.size():
			var inward: Vector2i = Layout.DIRECTIONS[index]
			var side := Vector2i(-inward.y, inward.x)
			var first := entrance + inward
			if _floor_plan.zone_at(first) != int(room.zone) or not _portal_floor(first, level):
				continue
			if _floor_plan.entrance_facing_at(first) != -inward:
				continue
			# Only a room opening with an actual permanent jamb projects a patch.
			if not (_portal_jamb(entrance, side) or _portal_jamb(first, side)):
				continue
			for depth in range(1, 4):
				var floor_cell := entrance + inward * depth
				if not _portal_floor(floor_cell, level) or _floor_plan.zone_at(floor_cell) != int(room.zone):
					break
				for offset in range(-1, 2):
					var receiver := floor_cell + side * offset
					if not _portal_floor(receiver, level) or _floor_plan.zone_at(receiver) != int(room.zone):
						continue
					var slot := Layout.index(receiver) * 3
					slots[slot] = entrance.x
					slots[slot + 1] = entrance.y
					slots[slot + 2] = index + 1
			break
	return ImageTexture.create_from_image(Image.create_from_data(
		Layout.WIDTH, Layout.HEIGHT, false, Image.FORMAT_RGB8, slots))


func _portal_floor(cell: Vector2i, level: int) -> bool:
	if not Layout.inside(cell):
		return false
	var id := Layout.index(cell)
	return _layout.kind[id] == Layout.Terrain.GROUND and _layout.level[id] == level \
		and _layout.slopes[id] == Layout.Slope.FLAT


func _portal_jamb(cell: Vector2i, side: Vector2i) -> bool:
	for adjacent: Vector2i in [cell - side, cell + side]:
		if Layout.inside(adjacent) and _layout.kind[Layout.index(adjacent)] == Layout.Terrain.ROCK:
			return true
	return false


func setup(layout: Layout, material: ShaderMaterial) -> void:
	_layout = layout
	_single_desks = layout.recipe_version >= Layout.OFFICE_SINGLE_DESK_RECIPE_VERSION
	_material = material
	if _single_desks:
		_boundary = BoundaryWalls.new()
		_boundary.name = "OfficeBoundaryWalls"
		add_child(_boundary)
		_boundary.setup(layout, material)
	_floor_plan = FloorPlan.new(layout)
	_material.set_shader_parameter("office_zone_map", _floor_plan.make_texture())
	if layout.recipe_version >= Layout.OFFICE_ROOM_RECIPE_VERSION:
		_material.set_shader_parameter("office_portal_map", _make_portal_texture())
		_dressing = RoomDressing.new()
		_dressing.name = "OriginalOfficeRoomProps"
		add_child(_dressing)
		_dressing.setup(layout, layout.office_room_plan().placements)
	if _fixture_meshes.is_empty():
		_fixture_meshes = Fixtures.build()
	var meshes := _fixture_meshes.duplicate()
	if layout.recipe_version >= FURNITURE_RECIPE:
		_index_furniture()
		var originals := Fixtures.fitted_furniture()
		for original in originals:
			meshes.append(original.mesh)
		if _depth_meshes.is_empty():
			_depth_meshes = DepthFixtures.build()
			for mesh: ArrayMesh in _depth_meshes:
				_pointer_meshes.append(PointerMesh.new(mesh))
		meshes.append_array(_depth_meshes)
		if _single_desks:
			meshes.append_array(Layout03.meshes())
		_material.set_shader_parameter("office_red_chair_diffuse", originals[0].albedo)
		_material.set_shader_parameter("office_meeting_chair_diffuse", originals[1].albedo)
		_material.set_shader_parameter("office_executive_desk_diffuse", originals[5].albedo)
		_material.set_shader_parameter("office_red_chair_surface", originals[0].roughness_metallic)
		_material.set_shader_parameter("office_red_chair_normal", originals[0].normal_texture)
		_material.set_shader_parameter("office_red_chair_finish",
			Vector3(originals[0].roughness, originals[0].metallic, originals[0].normal_scale))
		_material.set_shader_parameter("office_executive_desk_surface", originals[5].roughness_metallic)
		_material.set_shader_parameter("office_executive_desk_finish", Vector2(originals[5].roughness, originals[5].metallic))
		if _single_desks:
			Layout03.configure_material(_material)
		_replacement_pixels.resize(Layout.SIZE)
		_replacement_texture = ImageTexture.create_from_image(_replacement_image())
		_material.set_shader_parameter("office_fixture_tiles", _replacement_texture)
		_material.set_shader_parameter("office_exact_furniture", true)
	var batch_names := BATCH_NAMES.duplicate()
	if _single_desks:
		batch_names.append_array(TABLE_NAMES)
		batch_names.append_array(Layout03.CHAIR_BATCH_NAMES)
	var ink: ShaderMaterial
	if _replacement_texture:
		ink = ShaderMaterial.new()
		ink.shader = FURNITURE_INK
		ink.set_shader_parameter("fog_map", _material.get_shader_parameter("fog_map"))
		ink.set_shader_parameter("damage_map", _material.get_shader_parameter("damage_map"))
		ink.set_shader_parameter("grid_dimensions", Vector2(Layout.WIDTH, Layout.HEIGHT))
		ink.set_shader_parameter("fixture_tiles", _replacement_texture)
	for index in meshes.size():
		var batch := MultiMesh.new()
		batch.transform_format = MultiMesh.TRANSFORM_3D
		batch.mesh = meshes[index]
		batch.instance_count = BATCH_CAPACITY
		batch.visible_instance_count = 0
		# Default transforms for unused slots should not inflate the active draw bounds.
		batch.custom_aabb = AABB(Vector3.ZERO, Vector3(Layout.WIDTH, 10.0, Layout.HEIGHT))
		var instances := MultiMeshInstance3D.new()
		instances.name = batch_names[index]
		instances.multimesh = batch
		instances.material_override = _material
		if ink and ((index >= ORIGINAL_FURNITURE_BEGIN and index <= ORIGINAL_FURNITURE_END) or index >= SINGLE_DESK_START):
			instances.material_overlay = ink
		instances.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(instances)
		_batches.append(batch)
		_fixture_instances.append(instances)


func set_fixture_shadows_enabled(enabled: bool) -> void:
	# These batches contain only soil or rock obstructions and exact furniture.
	var setting := GeometryInstance3D.SHADOW_CASTING_SETTING_ON if enabled \
		else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	for instances in _fixture_instances:
		instances.cast_shadow = setting
	if _boundary != null:
		_boundary.cast_shadow = setting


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
	if _boundary != null:
		_boundary.sync(window, remembered, fog)
	if _dressing != null:
		_dressing.sync(window, remembered, fog)
	_material.set_shader_parameter("office_fixture_window", Vector4(
		_window.position.x, _window.position.y, _window.end.x, _window.end.y
	))
	var use := PackedInt32Array()
	use.resize(_batches.size())
	var submitted := {}
	_pointer_geometry.clear()
	if _replacement_texture != null:
		_replacement_pixels.fill(0)
	for z in range(window.position.y, window.end.y):
		for x in range(window.position.x, window.end.x):
			var tile := Vector2i(x, z)
			var id := z * Layout.WIDTH + x
			var furniture := _furniture_index(id)
			if (_single_desks and furniture < 0 and remembered[id] == Layout.Terrain.ROCK
					and fog[id * 4] != 0):
				_replacement_pixels[id] |= ROCK_FLOOR_MASK
			if furniture >= 0:
				if not submitted.has(furniture):
					submitted[furniture] = true
					_submit_furniture(furniture, remembered, fog, use)
				continue
			var placement := _fallback_placement(tile, id, remembered, fog)
			var slot := placement.x
			if slot < 0:
				continue
			var yaw := _placement_yaw(tile, placement, remembered, fog)
			var pose := _cell_transform(x, z, id, yaw)
			# The old ROCK batches still supply the original pointer geometry.
			# Recipe 7 draws only the separate walkable-facing wall skin.
			if not (_single_desks and slot >= WALL_END and slot <= COLUMN):
				_batches[slot].set_instance_transform(use[slot], pose)
				use[slot] += 1
			if slot >= PARTITION_START:
				var pointer := PointerPlacement.new()
				pointer.mesh = _pointer_meshes[slot - PARTITION_START]
				pointer.world_to_mesh = pose.affine_inverse()
				_pointer_geometry[id] = pointer
			if _replacement_texture != null:
				_replacement_pixels[id] |= RECIPE7_REPLACE if _single_desks else 255
	if _replacement_texture != null:
		_replacement_texture.update(_replacement_image())
	for index in _batches.size():
		_batches[index].visible_instance_count = use[index]


func _index_furniture() -> void:
	_furniture_by_cell.resize(Layout.SIZE)
	_furniture_by_cell.fill(-1)
	for anchor in Layout.SIZE:
		var descriptor: Dictionary = _layout.call("furniture_descriptor", anchor)
		var kind := String(descriptor.get("kind", ""))
		var single_table := _single_desks and kind.begins_with("table_")
		if not single_table and not Fixtures.REAL_FURNITURE_KINDS.has(kind):
			continue
		var grade := int(_layout.grade[anchor])
		var slot := (SINGLE_DESK_START + grade - 1 if single_table
			else Fixtures.ORIGINAL_BATCH_START + int(Fixtures.REAL_FURNITURE_KINDS[kind]))
		var cells: Array[Vector2i] = descriptor.cells
		var expected := Layout.Terrain.ROCK if kind.begins_with("cabinet_") else Layout.Terrain.SOIL
		var center := Vector2.ZERO
		for cell in cells:
			_furniture_by_cell[Layout.index(cell)] = _furniture.size()
			center += Vector2(cell) + Vector2(0.5, 0.5)
		center /= float(cells.size())
		var support := Layout.support_height(_layout.level[anchor], _layout.slopes[anchor], 0.5, 0.5)
		var pose := Transform3D(Basis(Vector3.UP, float(descriptor.yaw)), Vector3(center.x, support, center.y))
		var entry := {"cells": cells, "expected": expected, "batch": slot, "pose": pose}
		if single_table:
			entry.pose = Layout03.table_pose(pose, grade)
			entry.chair_pose = Layout03.chair_pose(pose, grade)
			entry.chair_batch = SINGLE_CHAIR_START + Layout03.chair_color(anchor, _layout.seed_effective)
		_furniture.append(entry)


func _furniture_index(id: int) -> int:
	return -1 if _furniture_by_cell.is_empty() else _furniture_by_cell[id]


func _known_furniture_cell(id: int, expected: int, remembered: PackedByteArray, fog: PackedByteArray) -> bool:
	return fog[id * 4] != 0 and remembered[id] == expected


func _submit_furniture(index: int, remembered: PackedByteArray, fog: PackedByteArray, use: PackedInt32Array) -> void:
	var entry := _furniture[index]
	var known_cells: Array[int] = []
	var in_window := false
	for cell: Vector2i in entry.cells:
		var id := Layout.index(cell)
		if _known_furniture_cell(id, entry.expected, remembered, fog):
			known_cells.append(id)
			in_window = in_window or _window.has_point(cell)
	if not in_window:
		return
	for id in known_cells:
		_replacement_pixels[id] |= RECIPE7_REPLACE if _single_desks else 255
	var slot: int = entry.batch
	if entry.has("chair_batch"):
		var chair_slot: int = entry.chair_batch
		_batches[chair_slot].set_instance_transform(use[chair_slot], entry.chair_pose)
		use[chair_slot] += 1
	_batches[slot].set_instance_transform(use[slot], entry.pose)
	use[slot] += 1


func _replacement_image() -> Image:
	return Image.create_from_data(Layout.WIDTH, Layout.HEIGHT, false, Image.FORMAT_R8, _replacement_pixels)


func zone_at(cell: Vector2i) -> int:
	return _floor_plan.zone_at(cell)


func zone_name_at(cell: Vector2i) -> String:
	return _floor_plan.zone_name_at(cell)


func entrance_facing_at(cell: Vector2i) -> Vector2i:
	return _floor_plan.entrance_facing_at(cell)


func room_summary() -> Array[Dictionary]:
	return _floor_plan.room_summary()


func sync_dressing_veil(id: int, remembered: PackedByteArray, fog: PackedByteArray) -> void:
	if _dressing != null:
		_dressing.sync_veil(id, remembered, fog)


func boundary_faces_at(rock_cell: Vector2i) -> Array[Vector2i]:
	return _boundary.faces_at(rock_cell) if _boundary != null else []


func boundary_wall_metrics() -> Dictionary:
	return _boundary.metrics() if _boundary != null else {}


func dressing_at(cell: Vector2i) -> Dictionary:
	return _dressing.dressing_at(cell) if _dressing != null else {}


func _placement_yaw(cell: Vector2i, placement: Vector2i, remembered: PackedByteArray, fog: PackedByteArray) -> float:
	var slot := placement.x
	if Fixtures.batch_faces_entrance(slot) or (slot >= PARTITION_START and slot < WALL_END):
		return fixture_yaw_at(cell, remembered, fog, slot)
	return float(placement.y) * (PI * 0.5)


func has_pointer_fixture(cell: Vector2i) -> bool:
	return _window.has_point(cell) and _pointer_geometry.has(Layout.index(cell))


func pointer_fixture_contact(cell: Vector2i, origin: Vector3, delta: Vector3, entry: float, exit: float,
		upper_cut: float) -> float:
	if not _window.has_point(cell):
		return NAN
	var pose: PointerPlacement = _pointer_geometry.get(Layout.index(cell))
	if pose == null:
		return NAN
	var local := pose.world_to_mesh
	return pose.mesh.contact(local * origin, local.basis * delta, entry, exit, upper_cut)


func fixture_batch_at(cell: Vector2i, remembered: PackedByteArray, fog: PackedByteArray) -> int:
	if not Layout.inside(cell) or fog[Layout.index(cell) * 4] == 0:
		return -1
	var id := Layout.index(cell)
	var exact := _furniture_index(id)
	if exact >= 0:
		var entry := _furniture[exact]
		return entry.batch if _known_furniture_cell(id, entry.expected, remembered, fog) else -1
	return _fallback_placement(cell, id, remembered, fog).x


func _fallback_placement(cell: Vector2i, id: int, remembered: PackedByteArray, fog: PackedByteArray) -> Vector2i:
	if fog[id * 4] == 0:
		return Vector2i(-1, 0)
	if _replacement_texture != null and remembered[id] == Layout.Terrain.ROCK and (_single_desks or _wall_interior(cell)):
		return _wall_placement(cell, remembered, fog)
	var slot := _batch_for(cell, remembered, fog)
	if _replacement_texture != null:
		if slot >= 0 and slot < REINFORCED_BARRIER:
			return Vector2i(PARTITION_START + slot, 0)
		return Vector2i(slot, 0)
	return Vector2i(_legacy_room_batch(cell, slot, remembered, fog), 0)


func _legacy_room_batch(cell: Vector2i, slot: int, remembered: PackedByteArray, fog: PackedByteArray) -> int:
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


func fixture_source_at(cell: Vector2i, remembered: PackedByteArray, fog: PackedByteArray) -> String:
	var slot := fixture_batch_at(cell, remembered, fog)
	if slot >= SINGLE_DESK_START and slot < SINGLE_CHAIR_START:
		return Layout03.table_source(slot - SINGLE_DESK_START + 1)
	var index := slot - Fixtures.ORIGINAL_BATCH_START
	if index < 0 or index >= Fixtures.REAL_FURNITURE_SCENES.size():
		return ""
	return Fixtures.fitted_furniture()[index].source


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


func fixture_yaw_at(cell: Vector2i, remembered: PackedByteArray, fog: PackedByteArray, slot: int = -1) -> float:
	if not Layout.inside(cell) or fog[Layout.index(cell) * 4] == 0:
		return 0.0
	if slot < 0:
		slot = fixture_batch_at(cell, remembered, fog)
	if (slot >= Fixtures.ORIGINAL_BATCH_START and slot < PARTITION_START) or slot >= SINGLE_DESK_START:
		return float(_furniture[_furniture_index(Layout.index(cell))].pose.basis.get_euler().y)
	if slot >= WALL_END:
		return float(_wall_placement(cell, remembered, fog).y) * (PI * 0.5)
	var preferred := _floor_plan.entrance_facing_at(cell)
	if _known_floor_edge(cell, preferred, remembered, fog):
		return Fixtures.entrance_yaw(preferred)
	for direction: Vector2i in [Vector2i.DOWN, Vector2i.LEFT, Vector2i.RIGHT, Vector2i.UP]:
		if _known_floor_edge(cell, direction, remembered, fog):
			return Fixtures.entrance_yaw(direction)
	return 0.0


func _wall_interior(cell: Vector2i) -> bool:
	return cell.x > 0 and cell.x < Layout.WIDTH - 1 and cell.y > 0 and cell.y < Layout.HEIGHT - 1


func _wall_placement(cell: Vector2i, remembered: PackedByteArray, fog: PackedByteArray) -> Vector2i:
	var connections := 0
	for bit in WALL_DIRECTIONS.size():
		var towards: Vector2i = WALL_DIRECTIONS[bit]
		var next := cell + towards
		if (_single_desks or _wall_interior(next)) and _known_rock(next, remembered, fog) \
				and _furniture_index(Layout.index(next)) < 0 and _flush_edge(cell, towards):
			connections |= 1 << bit
	return WALL_PLACEMENT[connections]


func _known_floor_edge(cell: Vector2i, direction: Vector2i,
		remembered: PackedByteArray, fog: PackedByteArray) -> bool:
	var adjacent := cell + direction
	if direction == Vector2i.ZERO or not Layout.inside(adjacent):
		return false
	var next := Layout.index(adjacent)
	if fog[next * 4] == 0 or remembered[next] != Layout.Terrain.GROUND:
		return false
	return _flush_edge(cell, direction)


func _flush_edge(cell: Vector2i, direction: Vector2i) -> bool:
	var from := Layout.index(cell)
	var next := Layout.index(cell + direction)
	if _layout.slopes[from] == Layout.Slope.FLAT and _layout.slopes[next] == Layout.Slope.FLAT:
		return _layout.level[from] == _layout.level[next]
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
