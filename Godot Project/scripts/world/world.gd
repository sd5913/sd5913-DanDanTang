extends Node3D
## Single-surface 3D world and the authoritative facts that collision, aiming and fog share.
const Content := preload("res://scripts/progression/progression_content.gd")

const Layout = preload("res://scripts/world/world_layout.gd")
const Navigation = preload("res://scripts/navigation/grid_navigation.gd")
const Presentation = preload("res://scripts/world/world_presentation.gd")
const FurnitureSurface = preload("res://scripts/world/office_furniture_surface.gd")
const Rules = preload("res://scripts/combat/combat_rules.gd")
const NAVIGATION_PENDING := Layout.INVALID
const SAVE_VERSION := 1
const FOG_MEMORY_VERSION := 2
const OFFICE_FOG_MEMORY_VERSION := 3
const DEFAULT_VISION := 3.5
const EPSILON := 0.00001
const SCOUT_DISTANCE_TOLERANCE := 0.00001
const UNKNOWN_OBSERVED_HP := -1.0
const MOVE_HEIGHT_MARGIN := 0.65
const TERRAIN_SOURCE_PLAYER := ["player", "explosive"]
const TERRAIN_SOURCE_ENEMY := ["horde", "demon"]
const TERRAIN_NAMES := ["ground", "soil", "rock", "water"]
const BLOCK_MOVE := 1
const BLOCK_RAY := 2
const PROTECT_SOIL := 4
const BLOCK_HOSTILE_RAY := 8
const BUILDING_RAY_HEIGHT := 1.25
const WALK_SINGLE := 1
const WALK_EAST := 2
const WALK_SOUTH := 4
const WALK_SQUARE := 8
const SPAWN_HEIGHT_TOLERANCE := 0.025
const DOOR_EDGE_NORMALS: Array[Vector2i] = [Vector2i.DOWN, Vector2i.LEFT, Vector2i.UP, Vector2i.RIGHT]
# Closed leaf height at the 0.98 m frame fit. Legacy walls keep their separate height.
const DOOR_RAY_HEIGHT := 1.911334
const ROUTE_CACHE_LIMIT := 24
const BREACH_NAVIGATION_SLICE := 28

@export var render_geometry := true
var width: int = Layout.WIDTH
var height: int = Layout.HEIGHT
var terrain_revision := 0
var visibility_revision := 0
var scouting_revision := 0
var layout_fingerprint := ""

var _layout: Layout
var _navigation := Navigation.new()
var _breach_navigation: Navigation
var _breach_small_budget_turn := 0
var _presentation: Presentation
var _kind := PackedByteArray()
var _soil := PackedFloat64Array()
# Terrain planes are derived from the same support geometry used for movement.
var _floor_center := PackedVector3Array()
var _floor_height := PackedFloat64Array()
var _column_top := PackedFloat64Array()
var _furniture_ids := PackedInt32Array()
var _furniture_contacts: Dictionary = {}
var _player_furniture_surfaces: Dictionary[int, FurnitureSurface] = {}
var _slope_gradient := PackedVector2Array()
var _edges := PackedInt32Array()
var _walk_masks := PackedByteArray()
var _region := PackedInt32Array()
var _regions_without_camp := PackedInt32Array()
var _camp_cell_index := -1
var _blocking_camps := 0
var _flags := PackedByteArray()
var _building_ray_height := PackedFloat64Array()
var _building_ids: Dictionary = {}
var _closed_door_edges := PackedInt32Array()
var _directional_doors: Dictionary = {}
var _closed_doors := 0
var _route_cache: Dictionary = {}
var _route_cache_revision := -1
var _validation_cache: Dictionary = {}
var _soil_changes: Dictionary = {}
var _consumed: Dictionary = {}
var _landing := Layout.INVALID

var _explored := PackedByteArray()
var _visible_mask := PackedByteArray()
var _observed_kind := PackedByteArray()
var _observed_soil := PackedFloat64Array()
var _observed_blockers := PackedFloat64Array()
var _seen_now := PackedInt32Array()
var _known_ids := PackedInt32Array()
var _reveals: Array[Dictionary] = []
var _scout_center := Vector2.INF
var _scout_radius_squared := -1.0
var _scout_candidates := PackedInt32Array()
var _scout_candidate_revision := -1
var _view_tick := 0


func setup(seed_value: int, tier: int, recipe: int = Layout.RECIPE_VERSION, load_capture: Node = null) -> void:
	var layout := Layout.new(seed_value, tier, recipe)
	if load_capture: load_capture.mark("layout ready")
	_install(layout, {})
	var validation := layout_validation()
	if not validation.valid:
		var fallback := Layout.new(12, tier, recipe)
		fallback.seed_requested = seed_value
		fallback.used_fallback = true
		fallback.fallback_reason = "requested_layout_validation_failed"
		_install(fallback, {})
		if not layout_validation().valid:
			push_error("Both requested world and deterministic fallback failed layout validation. %s / %s" %
				[validation, layout_validation()])
	tick_visibility(spawn_position(), DEFAULT_VISION, 0)
	if load_capture: load_capture.mark("world rules ready")
	_build_presentation()
	if load_capture: load_capture.mark("world presentation ready")


func _install(layout: Layout, soil_changes: Dictionary) -> void:
	_layout = layout
	_validation_cache.clear()
	layout_fingerprint = layout.fingerprint
	_kind = layout.kind.duplicate()
	_furniture_ids = layout.furniture_ids()
	_soil.resize(Layout.SIZE)
	for id in Layout.SIZE:
		_soil[id] = layout.soil_maximum(id)
	for id: int in soil_changes:
		var descriptor := layout.furniture_descriptor(id)
		var cells: Array[Vector2i] = [Layout.coordinate(id)]
		if not descriptor.is_empty():
			cells = descriptor.cells
		var hp := float(soil_changes[id])
		for cell: Vector2i in cells:
			var part := Layout.index(cell)
			_soil[part] = hp
			if hp == 0.0:
				_kind[part] = Layout.Terrain.GROUND
	_floor_center.resize(Layout.SIZE)
	_floor_height.resize(Layout.SIZE)
	_column_top.resize(Layout.SIZE)
	for row in height:
		for col in width:
			var id := row * width + col
			var floor_y := _support(id, 0.5, 0.5)
			_floor_center[id] = Vector3(col + 0.5, floor_y, row + 0.5)
			_floor_height[id] = floor_y
			_column_top[id] = floor_y + _terrain_rise(id)
	_furniture_contacts.clear()
	_player_furniture_surfaces.clear()
	for id in _furniture_ids.size():
		if id != _furniture_ids[id]:
			continue
		var descriptor := layout.furniture_descriptor(id)
		var cells: Array[Vector2i] = descriptor.cells
		var midpoint := _floor_center[id]
		if cells.size() == 2:
			midpoint = midpoint.lerp(_floor_center[Layout.index(cells[1])], 0.5)
		var boxes := Layout.Furniture.placed_boxes(layout.furniture_profile_at(id), midpoint, descriptor.yaw)
		boxes.make_read_only()
		_furniture_contacts[id] = boxes
		_player_furniture_surfaces[id] = FurnitureSurface.new(descriptor, midpoint)
	_slope_gradient.resize(Layout.Slope.size())
	for slope in _slope_gradient.size():
		var zero := Layout.support_height(0, slope, 0.0, 0.0)
		_slope_gradient[slope] = Vector2(Layout.support_height(0, slope, 1.0, 0.0) - zero,
			Layout.support_height(0, slope, 0.0, 1.0) - zero)
	_soil_changes = soil_changes
	_building_ids.clear()
	_closed_door_edges.resize(Layout.SIZE * 4)
	_closed_door_edges.fill(-1)
	_directional_doors.clear()
	_closed_doors = 0
	_blocking_camps = 0
	_flags.resize(Layout.SIZE)
	_flags.fill(0)
	_building_ray_height.resize(Layout.SIZE)
	_building_ray_height.fill(0.0)
	_landing = Layout.INVALID
	_consumed.clear()
	_setup_edges()
	_walk_masks.resize(Layout.SIZE)
	for id in Layout.SIZE:
		_update_walk_mask(id)
	_region = _build_regions()
	_camp_cell_index = Layout.index(layout.camp_cell) if Layout.inside(layout.camp_cell) else -1
	_regions_without_camp = _build_regions(_camp_cell_index) if _camp_cell_index >= 0 else _region
	_navigation.configure(_edges, _kind, _soil, _furniture_ids)
	_breach_navigation = null
	_breach_small_budget_turn = 0
	_explored.resize(Layout.SIZE)
	_explored.fill(0)
	_known_ids.clear()
	_visible_mask.resize(Layout.SIZE)
	_visible_mask.fill(0)
	_observed_kind.resize(Layout.SIZE)
	_observed_kind.fill(0)
	_observed_soil.resize(Layout.SIZE)
	_observed_soil.fill(UNKNOWN_OBSERVED_HP)
	_observed_blockers.resize(Layout.SIZE)
	_observed_blockers.fill(0.0)
	_seen_now.clear()
	_reveals.clear()
	_scout_center = Vector2.INF
	_scout_radius_squared = -1.0
	_view_tick = 0
	terrain_revision += 1
	visibility_revision += 1
	scouting_revision += 1
	if is_instance_valid(_presentation):
		_presentation.free()
		_presentation = null


func _build_presentation() -> void:
	if not render_geometry or not is_inside_tree():
		return
	_presentation = Presentation.new()
	_presentation.name = "Terrain"
	add_child(_presentation)
	_presentation.setup(_layout, _kind, _soil, _explored, _visible_mask, _observed_kind, _observed_soil)
	for id: String in _consumed:
		_presentation.set_poi_consumed(id, true)


func update_foreground_view(camera: Camera3D, player_position: Vector3, delta: float) -> void:
	if is_instance_valid(_presentation):
		_presentation.update_foreground_view(camera, player_position, delta)


func pick_visible_surface(ray_origin: Vector3, ray_dir: Vector3) -> Vector3:
	var known := _pick_surface(ray_origin, ray_dir, true)
	if is_instance_valid(_presentation):
		var revealed := _presentation.pick_relieved_floor(known, ray_dir)
		if revealed.is_finite():
			return revealed
	return known


func pointer_veil_revision() -> int:
	if is_instance_valid(_presentation) and _layout.recipe_version >= Layout.OFFICE_RECIPE_VERSION:
		return _presentation.pointer_veil_revision
	return 0


func pick_pointer_surface(ray_origin: Vector3, ray_dir: Vector3, purpose: String) -> Vector3:
	var use_veil := is_instance_valid(_presentation) and _layout.recipe_version >= Layout.OFFICE_RECIPE_VERSION
	var pointer_mask := BLOCK_HOSTILE_RAY if purpose == "interact" else BLOCK_RAY
	var contact := _pick_surface(ray_origin, ray_dir, true, use_veil, pointer_mask, purpose == "fire")
	var cell := cell_at(contact)
	if not is_cell_visible(cell):
		return contact
	# A placement marker refers to the same support as the paid action.
	# Its grid anchor is independent of whether the ray hits the rim or a leg.
	match purpose:
		"build_tower":
			match floor_support(cell):
				"soil":
					return surface_center(cell) if pointer_hits_destructible(contact) else Vector3.INF
				"ground": return center(cell)
		"build_wall", "build_base", "ground":
			if floor_support(cell) == "ground":
				return center(cell)
	return contact


func spawn_position() -> Vector3:
	return center(Layout.START)


func recipe_version() -> int:
	return _layout.recipe_version


func furniture_at(cell: Vector2i, observed: bool = false) -> Dictionary:
	if not inside(cell) or _furniture_ids.is_empty():
		return {}
	var id := Layout.index(cell)
	var entity_id := _furniture_ids[id]
	if entity_id < 0 or (observed and _explored[id] == 0):
		return {}
	var kind := _observed_kind[id] if observed else _kind[id]
	return _layout.furniture_descriptor(entity_id) if kind == _layout.kind[id] else {}


func has_furniture_contacts(cell: Vector2i) -> bool:
	if not inside(cell) or _furniture_ids.is_empty():
		return false
	var id := Layout.index(cell)
	return _furniture_ids[id] >= 0 and _kind[id] == _layout.kind[id]


func pointer_hits_destructible(point: Vector3, for_fire: bool = false) -> bool:
	var cell := cell_at(point)
	if not is_cell_visible(cell) or cell_kind(cell) != "soil":
		return false
	if has_furniture_contacts(cell):
		return _point_on_furniture(_furniture_ids[Layout.index(cell)], point, for_fire)
	# An exposed patch of support floor is not the divider above it.
	if is_instance_valid(_presentation) and _presentation.has_pointer_fixture(cell):
		return point.y > height_at_cell(cell, point) + EPSILON
	return true


func furniture_contact_boxes(anchor_id: int) -> Array:
	return _furniture_contacts.get(anchor_id, [])


func camp_position() -> Vector3:
	return center(_layout.camp_cell)


func north_position() -> Vector3:
	return center(Layout.NORTH_STATION)


func camp_staging_cells() -> Array[Vector2i]:
	return _layout.rally_cells.duplicate()


func camp_production_cells() -> Array[Vector2i]:
	return camp_staging_cells()


func camp_contains(cell: Vector2i) -> bool:
	return _layout.camp_area.has_point(cell)


func camp_exit_cells() -> Array[Vector2i]:
	return _layout.exits.duplicate()


func camp_gate_cells() -> Array[Vector2i]:
	return _layout.camp_gate.duplicate()


func inside(cell: Vector2i) -> bool:
	return Layout.inside(cell)


func cell_at(pos: Vector3) -> Vector2i:
	if not pos.is_finite():
		return Layout.INVALID
	return Vector2i(floori(pos.x), floori(pos.z))


func center(cell: Vector2i) -> Vector3:
	return _floor_center[cell.y * width + cell.x] if Layout.inside(cell) else Vector3.INF


func height_at(pos: Vector3) -> float:
	return height_at_cell(cell_at(pos), pos)


func height_at_cell(cell: Vector2i, pos: Vector3) -> float:
	if not Layout.inside(cell):
		return 0.0
	var id := cell.y * width + cell.x
	if _layout.slopes[id] == Layout.Slope.FLAT:
		return _floor_height[id]
	return _support(id, pos.x - cell.x, pos.z - cell.y)


func surface_center(cell: Vector2i) -> Vector3:
	var point := center(cell)
	if point.is_finite():
		point.y += _terrain_rise(Layout.index(cell))
	return point


func tower_support_point(cell: Vector2i) -> Vector3:
	var point := surface_center(cell)
	if point.is_finite() and _layout.recipe_version >= Layout.OFFICE_SINGLE_DESK_RECIPE_VERSION:
		var id := Layout.index(cell)
		if _kind[id] == Layout.Terrain.SOIL:
			var descriptor := _layout.furniture_descriptor(id)
			if not descriptor.is_empty():
				point += Layout.Furniture.table_support_offset(_layout.furniture_profile_at(id), descriptor.yaw)
	return point


func observed_surface_center(cell: Vector2i) -> Vector3:
	if not is_explored(cell):
		return Vector3.INF
	var point := center(cell)
	var id := Layout.index(cell)
	point.y += _terrain_rise_for(id, _observed_kind[id])
	return point


func cell_kind(cell: Vector2i) -> String:
	if not inside(cell):
		return "outside"
	return TERRAIN_NAMES[_kind[Layout.index(cell)]]


func soil_grade(cell: Vector2i) -> int:
	if not inside(cell):
		return 0
	var id := Layout.index(cell)
	return _layout.grade[id] if _soil[id] > 0.0 else 0


func soil_hp(cell: Vector2i) -> float:
	return _soil[Layout.index(cell)] if inside(cell) else 0.0


func soil_max_hp(cell: Vector2i) -> float:
	return _layout.soil_maximum(Layout.index(cell)) if soil_grade(cell) > 0 else 0.0


func zone_at(cell: Vector2i) -> int:
	return _layout.zone[Layout.index(cell)] if inside(cell) else 0


func is_highland(cell: Vector2i) -> bool:
	if not inside(cell):
		return false
	var id := Layout.index(cell)
	return _layout.level[id] > 0 and _layout.slopes[id] == Layout.Slope.FLAT


func is_plain(cell: Vector2i) -> bool:
	return inside(cell) and _layout.biome[Layout.index(cell)] == Layout.Biome.PLAIN


func floor_support(cell: Vector2i) -> String:
	if not inside(cell):
		return ""
	var id := Layout.index(cell)
	if _layout.slopes[id] != Layout.Slope.FLAT or _kind[id] > Layout.Terrain.SOIL:
		return ""
	return TERRAIN_NAMES[_kind[id]]


func same_platform(a: Vector2i, b: Vector2i) -> bool:
	if floor_support(a).is_empty() or floor_support(b).is_empty():
		return false
	var a_id := Layout.index(a)
	var b_id := Layout.index(b)
	if a == b:
		return true
	# The element caller checks one orthogonal link at a time.
	var delta := b - a
	var direction := Layout.DIRECTIONS.find(delta)
	return direction >= 0 and _edges[a_id * 4 + direction] == b_id


func is_walkable(cell: Vector2i) -> bool:
	return Layout.inside(cell) and (_walk_masks[cell.y * width + cell.x] & WALK_SINGLE) != 0


func ground_spawn_reason(position: Vector3, radius: float) -> String:
	if not position.is_finite() or not is_finite(radius) or radius < 0.0:
		return "no_support"
	var cell := cell_at(position)
	if not inside(cell):
		return "no_support"
	var id := Layout.index(cell)
	if _kind[id] == Layout.Terrain.WATER:
		return "water"
	if _kind[id] != Layout.Terrain.GROUND:
		return "solid_terrain"
	if _building_ids.has(id):
		return "blocked_building"
	if absf(position.y - height_at_cell(cell, position)) > SPAWN_HEIGHT_TOLERANCE:
		return "height"
	if not can_move(position, position, radius):
		return "clearance"
	# Test the full disk near edges. In particular, a diagonal column can
	# intersect the body without intersecting a cardinal movement sample.
	var point := Vector2(position.x, position.z)
	var first := (point - Vector2.ONE * radius).floor()
	var last := (point + Vector2.ONE * radius).floor()
	for row in range(int(first.y), int(last.y) + 1):
		for col in range(int(first.x), int(last.x) + 1):
			var neighbor := Vector2i(col, row)
			if neighbor == cell:
				continue
			var nearest := point.clamp(Vector2(neighbor), Vector2(neighbor) + Vector2.ONE)
			if point.distance_squared_to(nearest) >= radius * radius:
				continue
			if not is_walkable(neighbor):
				return "clearance"
			if _building_ids.has(Layout.index(neighbor)):
				return "blocked_building"
			var inside_neighbor := nearest.clamp(Vector2(neighbor) + Vector2.ONE * EPSILON,
				Vector2(neighbor) + Vector2.ONE * (1.0 - EPSILON))
			if not _move_sweep(position, Vector3(inside_neighbor.x, position.y, inside_neighbor.y)):
				return "clearance"
	return ""


# Reuse the ground movement graph and its terrain-revision invalidation.
func reachable_district_floor(area: Rect2i, origin: Vector2i, radius: float) -> Array[Vector2i]:
	var result: Array[Vector2i] = []
	if not inside(origin) or not is_finite(radius) or radius < 0.0 or radius >= 0.5:
		return result
	var origin_id := Layout.index(origin)
	var connected := _cached_ground_reachability(origin_id, 0)
	var bounds := area.intersection(Rect2i(0, 0, width, height))
	# Centers use the floor height even on ramps. A disk inside its tile
	# only needs that tile's walk mask. Keep the edge checks near 0.5 m
	# where vector rounding could place a sample on the next tile.
	var check_clearance := radius >= 0.5 - EPSILON
	for y: int in range(bounds.position.y, bounds.end.y):
		for x: int in range(bounds.position.x, bounds.end.x):
			var index := y * width + x
			if index == origin_id or connected[index] == 0 or (_walk_masks[index] & WALK_SINGLE) == 0 \
					or _building_ids.has(index):
				continue
			var cell := Vector2i(x, y)
			if _layout.camp_area.has_point(cell):
				continue
			if check_clearance and not ground_spawn_reason(_floor_center[index], radius).is_empty():
				continue
			result.append(cell)
	return result


func ground_route_exists(from: Vector2i, to: Vector2i, radius: float, max_soil_grade: int = 0,
		allow_structure_break: bool = false) -> bool:
	if not inside(from) or not inside(to) or not is_finite(radius) or radius < 0.0 or radius >= 0.5:
		return false
	var from_id := Layout.index(from)
	var to_id := Layout.index(to)
	var grade_limit := clampi(max_soil_grade, 0, 4)
	if grade_limit == 4 and allow_structure_break:
		# All soil is passable for this query. Excavation and regular structures
		# leave the support graph intact. A blocking camp has one reserved cell.
		if _blocking_camps == 0:
			return _region[from_id] >= 0 and _region[from_id] == _region[to_id]
		if _blocking_camps == 1 and _camp_cell_index >= 0 and _building_ids.get(_camp_cell_index) == "camp" \
				and (_flags[_camp_cell_index] & BLOCK_MOVE) != 0:
			return _regions_without_camp[from_id] >= 0 and _regions_without_camp[from_id] == _regions_without_camp[to_id]
	var reached := _cached_ground_reachability(to_id, grade_limit, allow_structure_break)
	return reached[from_id] != 0


func _cached_ground_reachability(goal: int, grade_limit: int, allow_structure_break: bool = false) -> PackedByteArray:
	var key := Vector3i(goal, grade_limit, int(allow_structure_break))
	if _route_cache_revision != terrain_revision:
		_route_cache.clear()
		_route_cache_revision = terrain_revision
	var reached: PackedByteArray = _route_cache.get(key, PackedByteArray())
	if reached.is_empty():
		if _route_cache.size() >= ROUTE_CACHE_LIMIT:
			_route_cache.erase(_route_cache.keys()[0])
		reached = _ground_reachability(goal, grade_limit, allow_structure_break)
		_route_cache[key] = reached
	return reached


func _ground_reachability(origin: int, max_grade: int, allow_structure_break: bool = false,
		excluded: int = -1, initial_layout: bool = false) -> PackedByteArray:
	var reached := PackedByteArray()
	reached.resize(Layout.SIZE)
	var terrain := _layout.kind if initial_layout else _kind
	if origin == excluded or not _route_cell_open(origin, terrain[origin], max_grade, allow_structure_break, initial_layout):
		return reached
	var frontier := PackedInt32Array([origin])
	reached[origin] = 1
	var cursor := 0
	# With radius below half a metre, an orthogonal sweep between centers
	# touches just the two cells. These are the movement system's support edges.
	while cursor < frontier.size():
		var here := frontier[cursor]
		cursor += 1
		for direction in 4:
			var edge := here * 4 + direction
			var next := _edges[edge]
			if next < 0 or next == excluded or reached[next] != 0:
				continue
			if _closed_doors > 0 and not initial_layout and not allow_structure_break and _closed_door_edges[edge] >= 0:
				continue
			if _route_cell_open(next, terrain[next], max_grade, allow_structure_break, initial_layout):
				reached[next] = 1
				frontier.append(next)
	return reached


func _route_cell_open(id: int, terrain: int, max_grade: int, allow_structure_break: bool, initial_layout: bool) -> bool:
	if not initial_layout and (_flags[id] & BLOCK_MOVE) != 0 and (not allow_structure_break or _building_ids[id] == "camp"):
		return false
	if terrain == Layout.Terrain.SOIL:
		return _layout.grade[id] <= max_grade
	return terrain == Layout.Terrain.GROUND


func _terrain_open(id: int) -> bool:
	return _kind[id] == Layout.Terrain.GROUND and (_flags[id] & BLOCK_MOVE) == 0


func _update_walk_mask(id: int) -> void:
	if not _terrain_open(id):
		_walk_masks[id] = 0
		return
	var flags := WALK_SINGLE
	var east := _edges[id * 4 + 1]
	var south := _edges[id * 4 + 2]
	if east >= 0 and _terrain_open(east) and _door_link_open(id, 1):
		flags |= WALK_EAST
	if south >= 0 and _terrain_open(south) and _door_link_open(id, 2):
		flags |= WALK_SOUTH
	if (flags & (WALK_EAST | WALK_SOUTH)) == (WALK_EAST | WALK_SOUTH):
		var corner := _edges[east * 4 + 2]
		if corner >= 0 and corner == _edges[south * 4 + 1] and _terrain_open(corner) and _door_link_open(east, 2) and _door_link_open(south, 1):
			flags |= WALK_SQUARE
	_walk_masks[id] = flags


func _refresh_walk_masks(cell: Vector2i) -> void:
	var id := cell.y * width + cell.x
	_update_walk_mask(id)
	if cell.x > 0:
		_update_walk_mask(id - 1)
	if cell.y > 0:
		_update_walk_mask(id - width)
		if cell.x > 0:
			_update_walk_mask(id - width - 1)


func can_move(from_pos: Vector3, to_pos: Vector3, radius: float = 0.0) -> bool:
	if not from_pos.is_finite() or not to_pos.is_finite() or is_nan(radius) or radius == INF:
		return false
	var margin := Vector2.ONE * maxf(radius, 0.0)
	var lower := Vector2(minf(from_pos.x, to_pos.x), minf(from_pos.z, to_pos.z)) - margin
	var upper := Vector2(maxf(from_pos.x, to_pos.x), maxf(from_pos.z, to_pos.z)) + margin
	var first := Vector2i(floori(lower.x), floori(lower.y))
	var last := Vector2i(floori(upper.x), floori(upper.y))
	var size := last - first
	# When every footprint cell and both routes around a corner are open,
	# all five sweeps are clear. At a boundary, trace the actual paths.
	if size.x <= 1 and size.y <= 1 and Layout.inside(first) and Layout.inside(last):
		var shape := 1 << (size.x + size.y * 2)
		if (_walk_masks[first.y * width + first.x] & shape) != 0:
			return true
	if not _move_sweep(from_pos, to_pos):
		return false
	if radius <= 0.0:
		return true
	for dir: Vector2i in Layout.DIRECTIONS:
		var offset := Vector3(dir.x, 0.0, dir.y) * radius
		if not _move_sweep(from_pos + offset, to_pos + offset):
			return false
	return true


func _move_sweep(from: Vector3, to: Vector3) -> bool:
	var cell := cell_at(from)
	var destination := cell_at(to)
	if not is_walkable(cell) or not is_walkable(destination):
		return false
	if cell == destination:
		return true
	var path := to - from
	var step_x := int(signf(path.x))
	var step_z := int(signf(path.z))
	var advance_x := INF if step_x == 0 else absf(1.0 / path.x)
	var advance_z := INF if step_z == 0 else absf(1.0 / path.z)
	var next_x := INF if step_x == 0 else (cell.x + int(step_x > 0) - from.x) / path.x
	var next_z := INF if step_z == 0 else (cell.y + int(step_z > 0) - from.z) / path.z
	while cell != destination:
		if cell.x == destination.x:
			next_x = INF
		if cell.y == destination.y:
			next_z = INF
		if absf(next_x - next_z) <= EPSILON:
			var horizontal := cell + Vector2i(step_x, 0)
			var vertical := cell + Vector2i(0, step_z)
			var diagonal := cell + Vector2i(step_x, step_z)
			if not _step_open(cell, horizontal) or not _step_open(cell, vertical):
				return false
			if not _step_open(horizontal, diagonal) or not _step_open(vertical, diagonal):
				return false
			cell = diagonal
			next_x += advance_x
			next_z += advance_z
		else:
			var next := cell
			if next_x < next_z:
				next.x += step_x
				next_x += advance_x
			else:
				next.y += step_z
				next_z += advance_z
			if not _step_open(cell, next):
				return false
			cell = next
	return true


func _step_open(from: Vector2i, to: Vector2i) -> bool:
	return is_walkable(to) and _connected_edge(from, to, true)


func _connected_edge(from: Vector2i, to: Vector2i, movement: bool = false) -> bool:
	if not inside(from) or not inside(to):
		return false
	var direction := Layout.DIRECTIONS.find(to - from)
	var slot := Layout.index(from)
	return direction >= 0 and _edges[slot * 4 + direction] == Layout.index(to) \
		and (not movement or _door_link_open(slot, direction))


func can_reach_near(from: Vector3, cell: Vector2i) -> bool:
	var at := cell_at(from)
	if not is_walkable(at) or not inside(cell) or absf(from.y - height_at(from)) > MOVE_HEIGHT_MARGIN:
		return false
	if at == cell:
		return true
	var delta := cell - at
	if absi(delta.x) + absi(delta.y) == 1:
		return _connected_edge(at, cell)
	if absi(delta.x) != 1 or absi(delta.y) != 1:
		return false
	for middle in [at + Vector2i(delta.x, 0), at + Vector2i(0, delta.y)]:
		if _step_open(at, middle) and _connected_edge(middle, cell):
			return true
	return false


func can_dig_from(from: Vector3, cell: Vector2i, reach: float = 0.25) -> bool:
	var at := cell_at(from)
	if soil_hp(cell) <= 0.0 or not is_walkable(at) or not _connected_edge(at, cell):
		return false
	if absf(from.y - height_at(from)) > MOVE_HEIGHT_MARGIN:
		return false
	var target := Vector2(clampf(from.x, cell.x, cell.x + 1.0), clampf(from.z, cell.y, cell.y + 1.0))
	return target.distance_squared_to(Vector2(from.x, from.z)) <= reach * reach


func _setup_edges() -> void:
	_edges.resize(Layout.SIZE * 4)
	_edges.fill(-1)
	for y in height:
		for x in width:
			var cell := Vector2i(x, y)
			var id := Layout.index(cell)
			if x + 1 < width and _surfaces_join(id, id + 1, true):
				_edges[id * 4 + 1] = id + 1
				_edges[(id + 1) * 4 + 3] = id
			if y + 1 < height and _surfaces_join(id, id + width, false):
				_edges[id * 4 + 2] = id + width
				_edges[(id + width) * 4] = id


func _surfaces_join(a: int, b: int, across_x: bool) -> bool:
	var first_slope := _layout.slopes[a]
	var second_slope := _layout.slopes[b]
	if first_slope == Layout.Slope.FLAT and second_slope == Layout.Slope.FLAT:
		return _layout.level[a] == _layout.level[b]
	if across_x:
		return is_equal_approx(_support(a, 1.0, 0.0), _support(b, 0.0, 0.0)) \
			and is_equal_approx(_support(a, 1.0, 1.0), _support(b, 0.0, 1.0))
	return is_equal_approx(_support(a, 0.0, 1.0), _support(b, 0.0, 0.0)) \
		and is_equal_approx(_support(a, 1.0, 1.0), _support(b, 1.0, 0.0))


func _build_regions(excluded := -1) -> PackedInt32Array:
	var regions := PackedInt32Array()
	regions.resize(Layout.SIZE)
	regions.fill(-1)
	var pocket := 0
	for id in Layout.SIZE:
		if id == excluded or regions[id] >= 0 or _kind[id] > Layout.Terrain.SOIL:
			continue
		var frontier := PackedInt32Array([id])
		regions[id] = pocket
		var cursor := 0
		while cursor < frontier.size():
			var here := frontier[cursor]
			cursor += 1
			for direction in 4:
				var adjacent := _edges[here * 4 + direction]
				if adjacent >= 0 and adjacent != excluded and regions[adjacent] < 0 and _kind[adjacent] <= Layout.Terrain.SOIL:
					regions[adjacent] = pocket
					frontier.append(adjacent)
		pocket += 1
	return regions


func _support(id: int, local_x: float, local_z: float) -> float:
	return Layout.support_height(_layout.level[id], _layout.slopes[id], local_x, local_z)


func _terrain_rise(id: int) -> float:
	return _terrain_rise_for(id, _kind[id])


func _terrain_rise_for(id: int, kind: int) -> float:
	if kind == Layout.Terrain.WATER:
		return -Layout.WATER_DEPTH
	if not _furniture_ids.is_empty() and _furniture_ids[id] >= 0 and kind == _layout.kind[id]:
		return Layout.Furniture.CONTACT_CENTER_HEIGHTS[_layout.furniture_profile_at(id)]
	return Layout.obstacle_height(kind, _layout.grade[id])


func _door_link_open(cell_id: int, direction: int) -> bool:
	return _closed_doors == 0 or _closed_door_edges[cell_id * 4 + direction] < 0


func directional_door_cell(from: Vector2i, to: Vector2i) -> Vector2i:
	if _closed_doors == 0 or not inside(from):
		return Layout.INVALID
	var direction := Layout.DIRECTIONS.find(to - from)
	if direction < 0:
		return Layout.INVALID
	var anchor := _closed_door_edges[Layout.index(from) * 4 + direction]
	return Layout.coordinate(anchor) if anchor >= 0 else Layout.INVALID


func door_edge_available(cell: Vector2i, door_axis: int) -> bool:
	if door_axis < 0 or door_axis >= DOOR_EDGE_NORMALS.size() or not inside(cell):
		return false
	var neighbor := cell + DOOR_EDGE_NORMALS[door_axis]
	return inside(neighbor) and _directional_doors.get(Layout.index(neighbor), -1) != (door_axis + 2) % 4


func set_directional_door(cell: Vector2i, id: String, door_axis: int, closed: bool) -> void:
	if not door_edge_available(cell, door_axis):
		return
	set_building(cell, id)
	var slot := Layout.index(cell)
	if _building_ids.get(slot, "") != id:
		return
	_directional_doors[slot] = door_axis
	_update_door_edge(cell, door_axis, closed)


func _update_door_edge(cell: Vector2i, door_axis: int, closed: bool) -> void:
	var normal := DOOR_EDGE_NORMALS[door_axis]
	var direction := Layout.DIRECTIONS.find(normal)
	var reverse := (direction + 2) % 4
	var neighbor := cell + normal
	var first := Layout.index(cell)
	var second := Layout.index(neighbor)
	var first_edge := first * 4 + direction
	var second_edge := second * 4 + reverse
	if (_closed_door_edges[first_edge] == first) == closed:
		return
	_closed_door_edges[first_edge] = first if closed else -1
	_closed_door_edges[second_edge] = first if closed else -1
	_closed_doors += 1 if closed else -1
	terrain_revision += 1
	_refresh_walk_masks(cell)
	_refresh_walk_masks(neighbor)
	_navigation.change_link(first, second, direction,
		not closed and _edges[first_edge] == second, not closed and _edges[second_edge] == first)


func door_center(cell: Vector2i, door_axis: int) -> Vector3:
	var normal := DOOR_EDGE_NORMALS[door_axis]
	return center(cell) + Vector3(normal.x * 0.5, 0.0, normal.y * 0.5)


func door_intersects_lane(cell: Vector2i, door_axis: int, from: Vector3, to: Vector3) -> bool:
	var normal := DOOR_EDGE_NORMALS[door_axis]
	var point := door_center(cell, door_axis)
	var first := from - point
	var last := to - point
	var a := first.x * normal.x + first.z * normal.y
	var b := last.x * normal.x + last.z * normal.y
	if a * b > 0.0 or absf(b - a) < EPSILON:
		return false
	var crossing := first.lerp(last, a / (a - b))
	return absf(crossing.x * normal.y - crossing.z * normal.x) <= 0.5 + EPSILON


func set_building(cell: Vector2i, id: String, blocks_move: bool = false, blocks_ray: bool = false,
		protects_soil: bool = false, blocks_hostile_ray: bool = false, ray_height: float = BUILDING_RAY_HEIGHT) -> void:
	if not inside(cell) or id.is_empty():
		return
	var slot := Layout.index(cell)
	var existing: String = _building_ids.get(slot, "")
	if not existing.is_empty() and existing != id:
		return
	var flags := int(blocks_move) * BLOCK_MOVE | int(blocks_ray) * BLOCK_RAY | int(protects_soil) * PROTECT_SOIL
	if blocks_hostile_ray:
		flags |= BLOCK_HOSTILE_RAY
	var contact_height := 0.0
	if (flags & (BLOCK_RAY | BLOCK_HOSTILE_RAY)) != 0:
		contact_height = clampf(ray_height, 0.0, BUILDING_RAY_HEIGHT)
	if existing == id and _flags[slot] == flags and _building_ray_height[slot] == contact_height:
		return
	var movement_changed := ((_flags[slot] ^ flags) & BLOCK_MOVE) != 0
	if id == "camp" and movement_changed:
		_blocking_camps += 1 if blocks_move else -1
	_building_ids[slot] = id
	_flags[slot] = flags
	_building_ray_height[slot] = contact_height
	if _visible_mask[slot] != 0:
		_observed_blockers[slot] = contact_height if (flags & BLOCK_RAY) != 0 else 0.0
	terrain_revision += 1
	if movement_changed:
		_refresh_walk_masks(cell)
	_update_navigation_cell(slot)


func clear_building(cell: Vector2i, id: String) -> void:
	if not inside(cell):
		return
	var slot := Layout.index(cell)
	if _building_ids.get(slot) != id:
		return
	if _directional_doors.has(slot):
		_update_door_edge(cell, _directional_doors[slot], false)
		_directional_doors.erase(slot)
	var was_blocked := (_flags[slot] & BLOCK_MOVE) != 0
	if id == "camp" and was_blocked:
		_blocking_camps -= 1
	_building_ids.erase(slot)
	_flags[slot] = 0
	_building_ray_height[slot] = 0.0
	if _visible_mask[slot] != 0:
		_observed_blockers[slot] = 0.0
	terrain_revision += 1
	if was_blocked:
		_refresh_walk_masks(cell)
	_update_navigation_cell(slot)


func building_at(cell: Vector2i) -> String:
	return _building_ids.get(Layout.index(cell), "") if inside(cell) else ""


func placement_reason(cell: Vector2i, kind: String) -> String:
	if not inside(cell):
		return "outside"
	if not is_cell_visible(cell):
		return "not_visible"
	var id := Layout.index(cell)
	if (_layout.reserved[id] > 0 and not _dormant_site_cell(cell)) or _inside_landing(cell):
		return "reserved"
	if _building_ids.has(id):
		return "occupied"
	var support := floor_support(cell)
	if support.is_empty():
		return "terrain"
	if support == "soil" and kind not in ["tower", "module", "building.tower", "building.basic_tower"]:
		return "needs_ground"
	return ""


func _dormant_site_cell(cell: Vector2i) -> bool:
	if Content.ELEMENTS_ENABLED:
		return false
	# Keep the generated reservation and fingerprint. Only the obsolete
	# interaction marker's own cell stops being reserved for player placement.
	for site: Dictionary in _layout.sites:
		if site.cell == cell:
			return not Content.site_available(site)
	return false

func tower_muzzles(cell: Vector2i) -> PackedVector3Array:
	var candidates := PackedVector3Array()
	var support := floor_support(cell)
	if support.is_empty():
		return candidates
	var origin := center(cell)
	if support == "ground":
		candidates.append(origin + Vector3.UP * 0.66)
		return candidates
	var furniture := furniture_at(cell)
	var desktop := float(furniture.get("surface_height", 0.0))
	if desktop > 0.0:
		candidates.append(tower_support_point(cell) + Vector3.UP * 0.66)
		return candidates
	for dir: Vector2i in Layout.DIRECTIONS:
		var adjacent := cell + dir
		if not is_walkable(adjacent) or not _connected_edge(cell, adjacent):
			continue
		candidates.append(origin + Vector3(dir.x * 0.515, 0.73, dir.y * 0.515))
	return candidates


func dig(cell: Vector2i, amount: float, source: String) -> Dictionary:
	var id := Layout.index(cell) if inside(cell) else -1
	var descriptor := furniture_at(cell)
	var entity_id := int(descriptor.get("id", id))
	var cells: Array[Vector2i] = [cell]
	if not descriptor.is_empty():
		cells = descriptor.cells
	var result := {
		"ok": false, "reason": "", "cell": cell, "hp": soil_hp(cell), "max_hp": soil_max_hp(cell),
		"destroyed": false, "reward": 0, "old_support": floor_support(cell), "new_support": floor_support(cell),
		"building_id": building_at(cell), "entity_id": entity_id, "cells": cells,
	}
	if id < 0 or _kind[id] != Layout.Terrain.SOIL:
		result.reason = "not_soil"
		return result
	if not is_finite(amount) or amount <= 0.0:
		result.reason = "invalid_damage"
		return result
	var is_player := source in TERRAIN_SOURCE_PLAYER
	if not is_player and source not in TERRAIN_SOURCE_ENEMY:
		result.reason = "invalid_source"
		return result
	if is_player:
		for part: Vector2i in cells:
			if (_flags[Layout.index(part)] & PROTECT_SOIL) != 0:
				result.reason = "tower_foundation"
				return result

	var remaining := snappedf(maxf(0.0, _soil[id] - amount), 0.001)
	if remaining == _soil[id]:
		result.reason = "invalid_damage"
		return result
	_soil_changes[entity_id] = remaining
	result.ok = true
	result.hp = remaining
	var destroyed := remaining == 0.0
	if destroyed:
		terrain_revision += 1
		result.destroyed = true
		result.new_support = "ground"
		result.reward = Layout.SOIL_REWARD[_layout.grade[id]] if is_player else 0
	for part: Vector2i in cells:
		var slot := Layout.index(part)
		_soil[slot] = remaining
		if destroyed:
			_kind[slot] = Layout.Terrain.GROUND
			_column_top[slot] = _floor_height[slot]
	for part: Vector2i in cells:
		var slot := Layout.index(part)
		if destroyed:
			_refresh_walk_masks(part)
		if _visible_mask[slot] != 0:
			if _observed_kind[slot] != _kind[slot]:
				visibility_revision += 1
			_remember_terrain(slot)
		_update_navigation_cell(slot)
		if is_instance_valid(_presentation):
			_presentation.soil_changed(part, _kind[slot], remaining)
	return result


func clear_ray(a: Vector3, b: Vector3) -> bool:
	if not inside(cell_at(a)) or not inside(cell_at(b)):
		return false
	return _trace_columns(a, b, -1).x >= 1.0 - EPSILON


func trace_ray(a: Vector3, b: Vector3, ignore_cell: Vector2i = Layout.INVALID) -> Dictionary:
	return _trace_ray_result(a, b, ignore_cell, BLOCK_RAY)


func trace_player_ray(a: Vector3, b: Vector3) -> Dictionary:
	return _trace_ray_result(a, b, Layout.INVALID, BLOCK_RAY, true)


func clear_hostile_ray(a: Vector3, b: Vector3) -> bool:
	if not inside(cell_at(a)) or not inside(cell_at(b)):
		return false
	return _trace_columns(a, b, -1, false, BLOCK_RAY | BLOCK_HOSTILE_RAY).x >= 1.0 - EPSILON


func trace_hostile_ray(a: Vector3, b: Vector3, ignore_cell: Vector2i = Layout.INVALID) -> Dictionary:
	return _trace_ray_result(a, b, ignore_cell, BLOCK_RAY | BLOCK_HOSTILE_RAY)


func _trace_ray_result(a: Vector3, b: Vector3, ignore_cell: Vector2i, blocking_mask: int,
		exact_furniture: bool = false) -> Dictionary:
	var ignore_id := Layout.index(ignore_cell) if inside(ignore_cell) else -1
	var hit := _trace_columns(a, b, ignore_id, false, blocking_mask, false, exact_furniture)
	if hit.x == INF:
		return {}
	var cell := Vector2i(roundi(hit.y), roundi(hit.z))
	var point := a.lerp(b, hit.x)
	var id := Layout.index(cell)
	var shape := _support(id, point.x - cell.x, point.z - cell.y) + _terrain_rise(id)
	var kind: String = TERRAIN_NAMES[_kind[id]]
	var furniture_id := _furniture_ids[id] if not _furniture_ids.is_empty() else -1
	var has_furniture := furniture_id >= 0 and _kind[id] == _layout.kind[id]
	# A vertical column can have solid furniture overhead and bare supporting floor.
	if has_furniture and point.y <= _floor_height[id] + EPSILON \
			and not _point_on_furniture(furniture_id, point, exact_furniture):
		kind = "ground"
	if id != ignore_id and (_flags[id] & blocking_mask) != 0 and point.y > shape + EPSILON:
		if not has_furniture or not _point_on_furniture(furniture_id, point, exact_furniture):
			kind = "building"
	if id != ignore_id and (blocking_mask & BLOCK_HOSTILE_RAY) != 0 and _directional_doors.has(id):
		var axis: int = _directional_doors[id]
		var edge_center := door_center(cell, axis)
		var normal := DOOR_EDGE_NORMALS[axis]
		if absf((point - edge_center).dot(Vector3(normal.x, 0.0, normal.y))) <= EPSILON \
				and point.y > edge_center.y + EPSILON and point.y <= edge_center.y + DOOR_RAY_HEIGHT + EPSILON:
			kind = "building"
	return {
		"cell": cell, "kind": kind, "position": point, "fraction": hit.x,
		"building_id": _building_ids.get(id, "") if kind == "building" else "",
	}


func trace_observed_position(a: Vector3, b: Vector3) -> Vector3:
	var hit := _trace_columns(a, b, -1, true)
	return Vector3.INF if hit.x == INF else a.lerp(b, hit.x)


func pick_surface(ray_origin: Vector3, ray_dir: Vector3) -> Vector3:
	return _pick_surface(ray_origin, ray_dir, false)


func _pick_surface(ray_origin: Vector3, ray_dir: Vector3, observed: bool, use_veil: bool = false,
		pointer_mask: int = BLOCK_RAY, exact_furniture: bool = false) -> Vector3:
	if ray_dir.length_squared() <= EPSILON:
		return Vector3.INF
	var end := ray_origin + ray_dir.normalized() * 256.0
	var trace := _trace_columns(ray_origin, end, -1, observed, pointer_mask, use_veil, exact_furniture)
	if trace.x == INF:
		return Vector3.INF
	var result := ray_origin.lerp(end, trace.x)
	result.x = clampf(result.x, trace.y + 0.0001, trace.y + 0.9999)
	result.z = clampf(result.z, trace.z + 0.0001, trace.z + 0.9999)
	return result


func _trace_columns(a: Vector3, b: Vector3, ignore_id: int, observed: bool = false, blocking_mask: int = BLOCK_RAY,
		use_veil: bool = false, exact_furniture: bool = false) -> Vector3:
	if not a.is_finite() or not b.is_finite():
		return Vector3.INF
	var path := b - a
	var bounds := Vector2(0.0, 1.0)
	if not inside(cell_at(a)) or not inside(cell_at(b)):
		bounds = _clip_to_map(a, path)
		if bounds.x > bounds.y:
			return Vector3.INF
	var segment_start := a + path * bounds.x
	var cell := Vector2i(clampi(floori(segment_start.x), 0, width - 1), clampi(floori(segment_start.z), 0, height - 1))
	var step_x := int(signf(path.x))
	var step_z := int(signf(path.z))
	var advance_x := INF if step_x == 0 else absf(1.0 / path.x)
	var advance_z := INF if step_z == 0 else absf(1.0 / path.z)
	var next_x := INF if step_x == 0 else (cell.x + int(step_x > 0) - a.x) / path.x
	var next_z := INF if step_z == 0 else (cell.y + int(step_z > 0) - a.z) / path.z
	var t := bounds.x
	while t <= bounds.y and inside(cell):
		var end := minf(minf(next_x, next_z), bounds.y)
		var hit := _pointer_column_hit(a, path, cell, t, end, blocking_mask, exact_furniture) if use_veil \
			else _column_hit(a, path, cell, t, end, ignore_id, observed, blocking_mask, exact_furniture)
		if hit != INF:
			return Vector3(hit, cell.x, cell.y)
		if _closed_doors > 0 and (blocking_mask & BLOCK_HOSTILE_RAY) != 0:
			var point := a + path * end
			var edge_hit := Layout.INVALID
			if next_x <= next_z + EPSILON and next_x <= bounds.y + EPSILON:
				edge_hit = _door_ray_at_edge(cell, cell + Vector2i(step_x, 0), point, ignore_id, observed)
			if edge_hit == Layout.INVALID and next_z <= next_x + EPSILON and next_z <= bounds.y + EPSILON:
				edge_hit = _door_ray_at_edge(cell, cell + Vector2i(0, step_z), point, ignore_id, observed)
			if edge_hit == Layout.INVALID and absf(next_x - next_z) <= EPSILON:
				var diagonal := cell + Vector2i(step_x, step_z)
				edge_hit = _door_ray_at_edge(cell + Vector2i(step_x, 0), diagonal, point, ignore_id, observed)
				if edge_hit == Layout.INVALID:
					edge_hit = _door_ray_at_edge(cell + Vector2i(0, step_z), diagonal, point, ignore_id, observed)
			if edge_hit != Layout.INVALID:
				return Vector3(end, edge_hit.x, edge_hit.y)
		if end >= bounds.y:
			break
		if absf(next_x - next_z) <= EPSILON:
			var across := cell + Vector2i(step_x, 0)
			if inside(across):
				var corner := _pointer_column_hit(a, path, across, end, end, blocking_mask, exact_furniture) if use_veil \
					else _column_hit(a, path, across, end, end, ignore_id, observed, blocking_mask, exact_furniture)
				if corner != INF:
					return Vector3(end, across.x, across.y)
			across = cell + Vector2i(0, step_z)
			if inside(across):
				var corner := _pointer_column_hit(a, path, across, end, end, blocking_mask, exact_furniture) if use_veil \
					else _column_hit(a, path, across, end, end, ignore_id, observed, blocking_mask, exact_furniture)
				if corner != INF:
					return Vector3(end, across.x, across.y)
			cell += Vector2i(step_x, step_z)
			next_x += advance_x
			next_z += advance_z
		elif next_x < next_z:
			cell.x += step_x
			next_x += advance_x
		else:
			cell.y += step_z
			next_z += advance_z
		t = end
	return Vector3.INF


func _door_ray_at_edge(from: Vector2i, to: Vector2i, point: Vector3, ignore_id: int, observed: bool) -> Vector2i:
	var anchor := directional_door_cell(from, to)
	if anchor == Layout.INVALID:
		return anchor
	var id := Layout.index(anchor)
	if id == ignore_id or (observed and _visible_mask[id] == 0):
		return Layout.INVALID
	var base := _floor_height[id]
	return anchor if point.y > base + EPSILON and point.y <= base + DOOR_RAY_HEIGHT + EPSILON else Layout.INVALID


func _clip_to_map(a: Vector3, path: Vector3) -> Vector2:
	var bounds := Vector2(0.0, 1.0)
	for axis in [0, 2]:
		var limit: int = width if axis == 0 else height
		if is_zero_approx(path[axis]):
			if a[axis] < 0.0 or a[axis] >= limit:
				return Vector2(1.0, 0.0)
			continue
		var start: float = -a[axis] / path[axis]
		var end: float = (float(limit) - a[axis]) / path[axis]
		bounds.x = maxf(bounds.x, minf(start, end))
		bounds.y = minf(bounds.y, maxf(start, end))
	return bounds


func _pointer_column_hit(a: Vector3, delta: Vector3, cell: Vector2i, start: float, end: float,
		pointer_mask: int, exact_furniture: bool) -> float:
	var id := Layout.index(cell)
	if _observed_kind[id] in [Layout.Terrain.ROCK, Layout.Terrain.SOIL] and is_cell_visible(cell):
		if _observed_blockers[id] <= 0.0 and (pointer_mask != BLOCK_HOSTILE_RAY or (_flags[id] & BLOCK_HOSTILE_RAY) == 0):
			var fixture_hit := _presentation.pointer_fixture_contact(cell, a, delta, start, end)
			if not is_nan(fixture_hit):
				var gradient := _slope_gradient[_layout.slopes[id]]
				var floor_y := _floor_height[id] + Vector2(a.x - cell.x - 0.5, a.z - cell.y - 0.5).dot(gradient)
				var floor_rise := Vector2(delta.x, delta.z).dot(gradient) - delta.y
				return minf(fixture_hit, _plane_contact(floor_y - a.y, floor_rise, start, end))
		var cutoff := _presentation.pointer_veil_cut(cell)
		if is_finite(cutoff):
			return _plane_contact(_floor_height[id] + cutoff - a.y, -delta.y, start, end)
	return _column_hit(a, delta, cell, start, end, -1, true, pointer_mask, exact_furniture)


func _column_hit(a: Vector3, delta: Vector3, cell: Vector2i, start: float, end: float, ignore: int,
		observed: bool, blocking_mask: int, exact_furniture: bool) -> float:
	var id := cell.y * width + cell.x
	var top: float
	var blocker_height := 0.0
	var terrain_type := _kind[id]
	if observed:
		if _explored[id] == 0:
			return INF
		terrain_type = _observed_kind[id]
		blocker_height = _observed_blockers[id]
		# A closed player door may be selected for interaction above ground.
		# Looking at it leaves the player's actual ballistics untouched.
		if blocking_mask == BLOCK_HOSTILE_RAY and _visible_mask[id] != 0 and (_flags[id] & BLOCK_HOSTILE_RAY) != 0:
			blocker_height = maxf(blocker_height, _building_ray_height[id])
		top = _floor_height[id] + _terrain_rise_for(id, terrain_type)
	else:
		top = _column_top[id]
		if id != ignore and (_flags[id] & blocking_mask) != 0:
			blocker_height = _building_ray_height[id]
	if not _furniture_ids.is_empty() and _furniture_ids[id] >= 0 and terrain_type == _layout.kind[id]:
		var floor_hit := _plane_contact(_floor_height[id] - a.y, -delta.y, start, end)
		var anchor := _furniture_ids[id]
		var limit := minf(end, floor_hit)
		var contact := (_player_furniture_surfaces[anchor].contact(a, delta, start, limit) if exact_furniture
			else _furniture_contact(anchor, a, delta, start, limit))
		if blocker_height > 0.0:
			var obstruction := AABB(Vector3(cell.x, top, cell.y), Vector3(1.0, blocker_height, 1.0))
			var building_hit := _box_contact(obstruction, a, delta, start, end)
			contact = minf(contact, building_hit)
		return minf(floor_hit, contact)
	top += blocker_height
	var slope := _layout.slopes[id]
	var depth := top - (a.y + delta.y * start)
	var end_depth := top - (a.y + delta.y * end)
	if slope != Layout.Slope.FLAT:
		var gradient := _slope_gradient[slope]
		var plane := (a.x - cell.x - 0.5) * gradient.x + (a.z - cell.y - 0.5) * gradient.y
		var rise := delta.x * gradient.x + delta.z * gradient.y
		depth += plane + rise * start
		end_depth += plane + rise * end
	if depth > EPSILON:
		return start
	if end_depth >= -EPSILON and end_depth > depth + EPSILON:
		return lerpf(start, end, clampf(-depth / (end_depth - depth), 0.0, 1.0))
	return INF


func _plane_contact(depth: float, rise: float, start: float, end: float) -> float:
	var entry := depth + rise * start
	var exit := depth + rise * end
	if entry > EPSILON:
		return start
	if exit >= -EPSILON and exit > entry + EPSILON:
		return lerpf(start, end, clampf(-entry / (exit - entry), 0.0, 1.0))
	return INF


func _furniture_contact(id: int, origin: Vector3, delta: Vector3, start: float, end: float) -> float:
	var closest := INF
	for box: AABB in _furniture_contacts[id]:
		closest = minf(closest, _box_contact(box, origin, delta, start, minf(end, closest)))
	return closest


func _box_contact(box: AABB, origin: Vector3, delta: Vector3, start: float, end: float) -> float:
	var entry := origin + delta * start
	if box.has_point(entry):
		return start
	if end <= start:
		return INF
	var hit: Variant = box.intersects_segment(entry, origin + delta * end)
	if hit == null:
		return INF
	return clampf((Vector3(hit) - origin).dot(delta) / delta.length_squared(), start, end)


func _point_on_furniture(id: int, point: Vector3, exact_furniture: bool) -> bool:
	return _player_furniture_surfaces[id].on_surface(point) if exact_furniture else _furniture_contains(id, point)


func _furniture_contains(id: int, point: Vector3) -> bool:
	for box: AABB in _furniture_contacts[id]:
		if box.grow(EPSILON).has_point(point):
			return true
	return false


func next_step(from: Vector2i, goal: Vector2i, dig_dps: float = 0.0, move_speed: float = 3.0,
		report_pending: bool = false) -> Vector2i:
	if not inside(from) or not inside(goal):
		return from
	var step := _navigation.next_step(Layout.index(from), Layout.index(goal), dig_dps, move_speed, report_pending)
	if step == Navigation.STEP_PENDING:
		return NAVIGATION_PENDING
	return Layout.coordinate(step)


## Predict a route that could open by breaking player-built structures. The
## movement graph and the actual door/structure collision never change here.
func breach_next_step(from: Vector2i, goal: Vector2i, dig_dps: float, move_speed: float) -> Vector2i:
	if from == goal or not inside(from) or not inside(goal):
		return from
	var goal_id := Layout.index(goal)
	if _blocking_camp_cell(goal_id):
		return from
	if _breach_navigation == null:
		_breach_navigation = Navigation.new()
		# Raw support edges still include walls/doors. Terrain and irreversible
		# blockers retain their normal entry rules, including soil dig costs.
		_breach_navigation.configure(_edges, _kind, _soil, _furniture_ids)
		for cell_id: int in _building_ids:
			if _blocking_camp_cell(cell_id):
				_breach_navigation.change_cell(cell_id, _kind[cell_id], _soil[cell_id], true)
	var step := _breach_navigation.next_step(Layout.index(from), goal_id, dig_dps, move_speed, true)
	return NAVIGATION_PENDING if step == Navigation.STEP_PENDING else Layout.coordinate(step)


func _blocking_camp_cell(cell_id: int) -> bool:
	return (_flags[cell_id] & BLOCK_MOVE) != 0 and _building_ids.get(cell_id, "") == "camp"


func _update_navigation_cell(cell_id: int) -> void:
	_navigation.change_cell(cell_id, _kind[cell_id], _soil[cell_id], (_flags[cell_id] & BLOCK_MOVE) != 0)
	if _breach_navigation != null:
		_breach_navigation.change_cell(cell_id, _kind[cell_id], _soil[cell_id], _blocking_camp_cell(cell_id))


func reserve_navigation_fields(expected: int) -> void:
	_navigation.reserve_fields(expected)


func profile_presentation(capture: Node) -> void:
	if is_instance_valid(_presentation):
		_presentation.frame_capture = capture


func tick_navigation(budget: int = 112) -> int:
	var available := maxi(0, budget)
	if _breach_navigation == null or not _breach_navigation.has_pending_work():
		return _navigation.tick(available)
	# Share the existing budget so active breach probes cannot add work to
	# crowded gameplay. Normal movement retains at least three quarters.
	var breach_budget := mini(BREACH_NAVIGATION_SLICE, available >> 2)
	if available > 0 and breach_budget == 0:
		_breach_small_budget_turn = (_breach_small_budget_turn + 1) % 4
		breach_budget = int(_breach_small_budget_turn == 0)
	var breach_work := _breach_navigation.tick(breach_budget)
	return breach_work + _navigation.tick(available - breach_work)


func poi_sites() -> Array[Dictionary]:
	return _layout.sites.duplicate(true)


func red_zones() -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	for site in _layout.sites:
		if site.zone == 4 and site.kind in ["armory", "vault", "siege_boss"]:
			result.append(site.duplicate(true))
	return result


func patrol_sites() -> Array[Dictionary]:
	return _layout.patrols.duplicate(true)


func route_cells() -> Dictionary:
	return _layout.routes.duplicate(true)


func layout_validation() -> Dictionary:
	if not _validation_cache.is_empty():
		return _validation_cache.duplicate(true)
	var start_region := _region[Layout.index(Layout.START)]
	var north_reachable := start_region >= 0 and start_region == _region[Layout.index(Layout.NORTH_STATION)]
	var reachable_landings := 0
	for pad in _layout.pads:
		if start_region == _region[Layout.index(pad)] and _valid_pad(pad, true):
			reachable_landings += 1
	var valid_routes: Dictionary = {}
	for route: String in _layout.routes:
		var cells: Array[Vector2i] = _layout.routes[route]
		var usable: bool = cells.front() == Layout.START and cells.back() == Layout.NORTH_STATION
		for i in range(1, cells.size()):
			if not _connected_edge(cells[i - 1], cells[i]) or _kind[Layout.index(cells[i])] > Layout.Terrain.SOIL:
				usable = false
				break
		valid_routes[route] = usable
	var missing: Array[String] = []
	for site in _layout.sites:
		if start_region != _region[Layout.index(site.cell)]:
			missing.append(site.id)
	var valid := north_reachable and reachable_landings > 0 and valid_routes.values().count(true) >= 2 and missing.is_empty()
	var result := {
		"valid": valid, "north_reachable": north_reachable, "landings": reachable_landings,
		"routes": valid_routes, "unreachable_sites": missing, "fallback": _layout.used_fallback,
	}
	if _layout.recipe_version >= Layout.FRONTIER_RECIPE_VERSION:
		var frontier := _frontier_validation()
		result["frontier"] = frontier
		result["valid"] = valid and frontier.valid
		result["fallback_reason"] = _layout.fallback_reason
	_validation_cache = result
	return result.duplicate(true)


func _frontier_validation() -> Dictionary:
	var start := Layout.index(Layout.START)
	var core := _ground_reachability(start, 3, false, -1, true)
	var dug := _ground_reachability(start, 4, false, -1, true)
	var undug := _ground_reachability(start, 0, false, -1, true)
	var leaked: Array[Vector2i] = []
	for row in range(1, height - 1):
		for col in range(1, width - 1):
			if col >= Layout.WEST_BARRIER.position.x and col < Layout.EAST_BARRIER.end.x:
				continue
			var cell := Vector2i(col, row)
			if core[Layout.index(cell)] != 0:
				leaked.append(cell)

	var boundary_intact := true
	for col in width:
		if _layout.kind[col] != Layout.Terrain.ROCK or _layout.kind[(height - 1) * width + col] != Layout.Terrain.ROCK:
			boundary_intact = false
	for row in height:
		if _layout.kind[row * width] != Layout.Terrain.ROCK or _layout.kind[(row + 1) * width - 1] != Layout.Terrain.ROCK:
			boundary_intact = false

	var events: Dictionary = {}
	var side_count := {"left": 0, "right": 0}
	for site in _layout.sites:
		if not site.has("side"):
			continue
		side_count[site.side] += 1
		var open_room := true
		var room: Rect2i = site.room
		for row in range(room.position.y, room.end.y):
			for col in range(room.position.x, room.end.x):
				var id := Layout.index(Vector2i(col, row))
				if _layout.kind[id] != Layout.Terrain.GROUND or dug[id] == 0:
					open_room = false
		events[site.id] = (open_room and dug[Layout.index(site.entrance)] != 0
			and core[Layout.index(site.cell)] == 0 and core[Layout.index(site.entrance)] == 0)

	var core_landings: Array[Vector2i] = []
	for pad in _layout.pads:
		if core[Layout.index(pad)] != 0 and _valid_pad(pad, true):
			core_landings.append(pad)

	var camp_connected := _initial_camp_connected()
	var missing_patrols := _invalid_initial_patrols(dug)
	var north_core := core[Layout.index(Layout.NORTH_STATION)] != 0
	var needs_mining := undug[Layout.index(Layout.NORTH_STATION)] == 0
	var event_valid: bool = side_count.left > 0 and side_count.right > 0 and not events.values().has(false)
	return {"valid": leaked.is_empty() and boundary_intact and event_valid and north_core and needs_mining
			and core_landings.size() == _layout.pads.size() and camp_connected and missing_patrols.is_empty(),
		"leaked": leaked, "boundary_intact": boundary_intact, "events": events, "side_count": side_count,
		"north_core": north_core, "north_requires_mining": needs_mining, "core_landings": core_landings,
		"camp_connected": camp_connected, "camp_attempts": _layout.camp_attempts,
		"camp_fallback_reason": _layout.camp_fallback_reason, "invalid_patrols": missing_patrols}


func _initial_camp_connected() -> bool:
	if _layout.exits.size() < 2 or _layout.rally_cells.size() < Rules.RAIDER_LIMIT:
		return false
	var camp := _layout.camp_cell
	if zone_at(camp) != 1 or _layout.kind[Layout.index(camp)] != Layout.Terrain.GROUND:
		return false
	var from_start := _ground_reachability(Layout.index(Layout.START), 0, false, Layout.index(camp), true)
	for cell in _layout.exits:
		if from_start[Layout.index(cell)] == 0:
			return false
	var firing_distance := Rules.planar_distance(spawn_position(), camp_position())
	if firing_distance <= float(Rules.WEAPONS["weapon.pistol"]["range"]) + 0.5:
		return false
	for cell in _layout.rally_cells:
		if not camp_contains(cell) or from_start[Layout.index(cell)] == 0:
			return false
	return not camp_contains(_layout.exits[1]) and _layout.rally_cells[0] == _layout.camp_production


func _invalid_initial_patrols(dug: PackedByteArray) -> Array[String]:
	var result: Array[String] = []
	for patrol in _layout.patrols:
		var loop: Array[Vector2i] = patrol.waypoints
		var legal := loop.size() > 1 and dug[Layout.index(patrol.cell)] != 0
		for i in loop.size():
			var a := loop[i]
			var b := loop[(i + 1) % loop.size()]
			if _layout.kind[Layout.index(a)] != Layout.Terrain.GROUND or not _connected_edge(a, b):
				legal = false
		if not legal:
			result.append(patrol.id)
	return result


func set_poi_consumed(id: String, consumed: bool = true) -> void:
	if consumed:
		_consumed[id] = true
	else:
		_consumed.erase(id)
	if is_instance_valid(_presentation):
		_presentation.set_poi_consumed(id, consumed)


func landing_candidates(from: Vector3) -> Array[Vector2i]:
	var result: Array[Vector2i] = []
	var origin := cell_at(from)
	if not inside(origin):
		return result
	var region_id := _region[Layout.index(origin)]
	if region_id < 0:
		return result
	for pad in _layout.pads:
		if _region[Layout.index(pad)] != region_id or not _valid_pad(pad):
			continue
		if _layout.recipe_version >= Layout.FRONTIER_RECIPE_VERSION and not ground_route_exists(pad, Layout.START,
				Rules.PLAYER_RADIUS, 3, true):
			continue
		result.append(pad)
	return result


func reserve_landing(cell: Vector2i) -> bool:
	if cell not in _layout.pads or not _valid_pad(cell):
		return false
	_landing = cell
	return true


func _inside_landing(cell: Vector2i) -> bool:
	return _landing != Layout.INVALID and absi(cell.x - _landing.x) <= 1 and absi(cell.y - _landing.y) <= 1


func is_landing_core(cell: Vector2i) -> bool:
	return _inside_landing(cell)


func _valid_pad(pad: Vector2i, initial_layout: bool = false) -> bool:
	var support := center(pad).y
	var terrain := _layout.kind if initial_layout else _kind
	for dz in range(-1, 2):
		for dx in range(-1, 2):
			var cell := pad + Vector2i(dx, dz)
			var id := Layout.index(cell)
			if not inside(cell) or terrain[id] != Layout.Terrain.GROUND or _layout.slopes[id] != Layout.Slope.FLAT:
				return false
			if not initial_layout and _building_ids.has(id):
				return false
			if not is_equal_approx(center(cell).y, support):
				return false
	return true


func perimeter_spawn_cells(target: Vector2i, away_from: Vector3, dig_dps: float = 0.0) -> Array[Vector2i]:
	var related: Array[Vector2i] = []
	for entrance in _layout.entrances:
		var cell: Vector2i = entrance.cell
		if entrance.pad != target or (entrance.requires_dig and dig_dps <= 0.0):
			continue
		var point := center(cell)
		if point.distance_squared_to(away_from) < 100.0 or not ground_spawn_reason(point, 0.4).is_empty():
			continue
		var permitted_grade := 4 if _layout.recipe_version < Layout.FRONTIER_RECIPE_VERSION else 3
		var max_grade := permitted_grade if dig_dps > 0.0 else 0
		if ground_route_exists(cell, target, 0.4, max_grade, true):
			related.append(cell)
	return related


func demon_spawn_cells(target: Vector2i, away_from: Vector3) -> Array[Vector2i]:
	var result: Array[Vector2i] = []
	for pad in _layout.pads:
		if pad.distance_squared_to(target) <= 64:
			continue
		for cell in perimeter_spawn_cells(pad, away_from, 6.0):
			result.append(cell)
	return result


func is_cell_visible(cell: Vector2i) -> bool:
	return inside(cell) and _visible_mask[Layout.index(cell)] != 0


func is_position_visible(pos: Vector3) -> bool:
	if _scout_radius_squared < 0.0 or not (pos.x >= 0.0 and pos.x < width and pos.z >= 0.0 and pos.z < height):
		return false
	var anchor := Vector2(pos.x, pos.z)
	if _in_scout_disk(anchor, _scout_center, _scout_radius_squared):
		return true
	for reveal: Dictionary in _reveals:
		if _in_scout_disk(anchor, reveal.center, reveal.radius_squared):
			return true
	return false


## First continuously scouted interval of a visual line, as fractions of that line.
func scouted_line_interval(from: Vector3, to: Vector3) -> Vector2:
	const EMPTY := Vector2(-1.0, -1.0)
	if _scout_radius_squared < 0.0 or not from.is_finite() or not to.is_finite():
		return EMPTY
	var origin := Vector2(from.x, from.z)
	var end := Vector2(to.x, to.z)
	var delta := end - origin
	var length_squared := delta.length_squared()
	if length_squared < 0.00000001:
		return Vector2(0, 1) if is_position_visible(from) else EMPTY

	var bounds := Rect2(0.0, 0.0, width, height)
	var limits := Vector2(0.0, 1.0)
	if not (bounds.has_point(origin) and bounds.has_point(end)):
		for axis in range(2):
			if delta[axis] == 0.0:
				if origin[axis] < 0.0 or origin[axis] >= bounds.size[axis]:
					return EMPTY
				continue
			var near := -origin[axis] / delta[axis]
			var far := (bounds.size[axis] - origin[axis]) / delta[axis]
			limits.x = maxf(limits.x, minf(near, far))
			limits.y = minf(limits.y, maxf(near, far))
		if limits.x >= limits.y:
			return EMPTY

	var primary := _line_in_disk(origin, delta, length_squared, _scout_center, _scout_radius_squared, limits)
	if _reveals.is_empty():
		return primary
	var spans: Array[Vector2] = []
	if primary.x >= 0.0:
		spans.append(primary)
	for reveal: Dictionary in _reveals:
		var span := _line_in_disk(origin, delta, length_squared, reveal.center, reveal.radius_squared, limits)
		if span.x >= 0.0:
			spans.append(span)
	if spans.is_empty():
		return EMPTY
	spans.sort_custom(func(a: Vector2, b: Vector2) -> bool: return a.x < b.x)
	var result := spans[0]
	for index in range(1, spans.size()):
		if spans[index].x > result.y:
			break
		result.y = maxf(result.y, spans[index].y)
	return result


static func _line_in_disk(origin: Vector2, delta: Vector2, length_squared: float,
		center: Vector2, radius_squared: float, limits: Vector2) -> Vector2:
	var relative := center - origin
	var closest := relative.dot(delta) / length_squared
	var spare := radius_squared + SCOUT_DISTANCE_TOLERANCE - (relative - delta * closest).length_squared()
	if spare <= 0.0:
		return Vector2(-1.0, -1.0)
	var extent := sqrt(spare / length_squared)
	var start := maxf(limits.x, closest - extent)
	var finish := minf(limits.y, closest + extent)
	return Vector2(start, finish) if start < finish else Vector2(-1.0, -1.0)


## Cells that can contain a scouted dynamic anchor. Check exact positions within these cells.
func scouting_candidate_indices() -> PackedInt32Array:
	if _scout_candidate_revision != scouting_revision:
		_scout_candidate_revision = scouting_revision
		_scout_candidates.clear()
		if _scout_radius_squared >= 0.0:
			_scout_candidates = _scout_disk_candidates(_scout_center, _scout_radius_squared)
			if not _reveals.is_empty():
				var included: Dictionary = {}
				for id: int in _scout_candidates:
					included[id] = true
				for reveal: Dictionary in _reveals:
					for id: int in reveal.candidates:
						if not included.has(id):
							included[id] = true
							_scout_candidates.append(id)
				_scout_candidates.sort()
	return _scout_candidates.duplicate()


func visible_indices() -> PackedInt32Array:
	return _seen_now.duplicate()


func is_explored(cell: Vector2i) -> bool:
	return inside(cell) and _explored[Layout.index(cell)] != 0


func reveal_area(pos: Vector3, radius: float, expiry_tick: int) -> void:
	if not is_finite(radius) or radius <= 0.0 or radius > Layout.HEIGHT \
			or expiry_tick <= _view_tick or not inside(cell_at(pos)):
		return
	var origin := Vector2(pos.x, pos.z)
	var radius_squared := radius * radius
	_reveals.append({
		"position": pos, "center": origin, "radius": radius, "radius_squared": radius_squared,
		"expiry": expiry_tick, "cells": _scout_disk(origin, radius_squared),
		"candidates": _scout_disk_candidates(origin, radius_squared),
	})
	if _scout_radius_squared >= 0.0:
		scouting_revision += 1
		_refresh_scout_mask()


func tick_visibility(pos: Vector3, radius: float, tick: int = -1) -> void:
	if not inside(cell_at(pos)) or not is_finite(radius):
		return
	if tick >= 0:
		_view_tick = tick
	var expired := false
	for i in range(_reveals.size() - 1, -1, -1):
		if _reveals[i].expiry <= _view_tick:
			_reveals.remove_at(i)
			expired = true
	var origin := Vector2(pos.x, pos.z)
	var nonnegative_radius := maxf(0.0, radius)
	var radius_squared := nonnegative_radius * nonnegative_radius
	if not expired and radius_squared == _scout_radius_squared and origin == _scout_center:
		return
	_scout_center = origin
	_scout_radius_squared = radius_squared
	scouting_revision += 1
	_refresh_scout_mask()


func _refresh_scout_mask() -> void:
	var current := _scout_disk(_scout_center, _scout_radius_squared)
	# During the merge, the low bit is previous membership and the high bit is current membership.
	for id: int in current:
		_visible_mask[id] |= 2
	for reveal: Dictionary in _reveals:
		for id: int in reveal.cells:
			if (_visible_mask[id] & 2) == 0:
				_visible_mask[id] |= 2
				current.append(id)
	var left := PackedInt32Array()
	for id: int in _seen_now:
		if _visible_mask[id] == 1:
			_visible_mask[id] = 0
			left.append(id)
	var entered := PackedInt32Array()
	for id: int in current:
		if _visible_mask[id] == 2:
			if _explored[id] == 0:
				_known_ids.append(id)
				_explored[id] = 1
			_remember_terrain(id)
			entered.append(id)
		_visible_mask[id] = 1
	if entered.is_empty() and left.is_empty():
		return
	_seen_now = current
	visibility_revision += 1
	if is_instance_valid(_presentation):
		_presentation.update_visible_cells(left, entered, _explored, _visible_mask)


func _scout_disk(origin: Vector2, radius_squared: float) -> PackedInt32Array:
	var indices := PackedInt32Array()
	var extent := sqrt(radius_squared + SCOUT_DISTANCE_TOLERANCE)
	var first_x := maxi(ceili(origin.x - extent - 0.5), 0)
	var last_x := mini(floori(origin.x + extent - 0.5), width - 1)
	var first_z := maxi(ceili(origin.y - extent - 0.5), 0)
	var last_z := mini(floori(origin.y + extent - 0.5), height - 1)
	for z in range(first_z, last_z + 1):
		for x in range(first_x, last_x + 1):
			if _in_scout_disk(Vector2(x + 0.5, z + 0.5), origin, radius_squared):
				indices.append(z * width + x)
	return indices


func _scout_disk_candidates(origin: Vector2, radius_squared: float) -> PackedInt32Array:
	var indices := PackedInt32Array()
	var extent := sqrt(radius_squared + SCOUT_DISTANCE_TOLERANCE)
	var first_x := maxi(ceili(origin.x - extent) - 1, 0)
	var last_x := mini(floori(origin.x + extent), width - 1)
	var first_z := maxi(ceili(origin.y - extent) - 1, 0)
	var last_z := mini(floori(origin.y + extent), height - 1)
	for z in range(first_z, last_z + 1):
		var nearest_z := clampf(origin.y, z, z + 1)
		for x in range(first_x, last_x + 1):
			var nearest := Vector2(clampf(origin.x, x, x + 1), nearest_z)
			if _in_scout_disk(nearest, origin, radius_squared):
				indices.append(z * width + x)
	return indices


static func _in_scout_disk(anchor: Vector2, origin: Vector2, radius_squared: float) -> bool:
	return origin.distance_squared_to(anchor) <= radius_squared + SCOUT_DISTANCE_TOLERANCE


func _remember_terrain(id: int) -> void:
	_observed_kind[id] = _kind[id]
	_observed_soil[id] = _soil[id] if _kind[id] == Layout.Terrain.SOIL else UNKNOWN_OBSERVED_HP
	_observed_blockers[id] = _building_ray_height[id] if (_flags[id] & BLOCK_RAY) != 0 else 0.0


func minimap_updates(known_count:int,previous_visible:PackedInt32Array) -> Dictionary:
	var dirty:=_known_ids.slice(clampi(known_count,0,_known_ids.size()))
	dirty.append_array(previous_visible)
	dirty.append_array(_seen_now)
	var cells:=PackedInt32Array()
	cells.resize(dirty.size())
	for i in dirty.size():
		var id:=dirty[i]
		cells[i]=id | (int(_observed_kind[id])<<14) | (int(_visible_mask[id])<<17) | (int(_layout.level[id])<<18)
	return {"cells":cells,"count":_known_ids.size(),"visible":_seen_now.duplicate(),"landmarks":known_landmarks()}

func known_landmarks() -> Array[Dictionary]:
	var markers:Array[Dictionary]=[]
	for site in _layout.sites:
		if Content.site_available(site) and is_explored(site.cell): markers.append({"id":site.id,"kind":site.kind,"cell":site.cell,"zone":site.zone})
	if is_explored(Layout.NORTH_STATION): markers.append({"id":"north","kind":"north","cell":Layout.NORTH_STATION,"zone":3})
	markers.append({"id":"start","kind":"start","cell":Layout.START,"zone":1})
	return markers

func minimap_snapshot() -> Dictionary:
	var map_heights := PackedByteArray()
	map_heights.resize(Layout.SIZE)
	var map_zones := PackedByteArray()
	map_zones.resize(Layout.SIZE)
	for id in Layout.SIZE:
		if _explored[id] != 0:
			map_heights[id] = _layout.level[id]
			map_zones[id] = _layout.zone[id]
	var markers:=known_landmarks()
	return {
		"width": width, "height": height, "revision": visibility_revision,
		"seen": _explored.duplicate(), "visible": _visible_mask.duplicate(), "kind": _observed_kind.duplicate(),
		"height_map": map_heights, "zone": map_zones, "landmarks": markers,
	}


func snapshot() -> Dictionary:
	var changes: Array[Array] = []
	var ids := _soil_changes.keys()
	ids.sort()
	for id in ids:
		changes.append([id, _soil_changes[id]])
	var office := _layout.recipe_version >= Layout.OFFICE_RECIPE_VERSION
	var fog: Array[Array] = []
	for id in Layout.SIZE:
		if _explored[id] != 0:
			var blocker: Variant = _observed_blockers[id] if office else int(_observed_blockers[id] > 0.0)
			fog.append([id, _observed_kind[id], _observed_soil[id], blocker])
	var reveals: Array[Dictionary] = []
	for reveal in _reveals:
		var pos: Vector3 = reveal.position
		reveals.append({"pos": [pos.x, pos.y, pos.z], "radius": reveal.radius, "expiry": reveal.expiry})
	var data := {
		"version": SAVE_VERSION, "generator": Layout.GENERATOR_ID, "generator_version": Layout.GENERATOR_VERSION,
		"recipe_version": _layout.recipe_version, "fingerprint": layout_fingerprint, "tier": _layout.tier,
		"requested_seed": _layout.seed_requested, "effective_seed": _layout.seed_effective, "fallback": _layout.used_fallback,
		"random_algorithm": Layout.RANDOM_ID, "random_version": Layout.RANDOM_VERSION,
		"random_states": _layout.random_states.duplicate(), "soil": changes,
		"fog_version": OFFICE_FOG_MEMORY_VERSION if office else FOG_MEMORY_VERSION,
		"fog": fog, "reveals": reveals,
		"view_tick": _view_tick, "landing": [_landing.x, _landing.y], "consumed": _consumed.keys(),
	}
	if _layout.recipe_version >= Layout.FRONTIER_RECIPE_VERSION:
		data["fallback_reason"] = _layout.fallback_reason
		data["camp_fallback_reason"] = _layout.camp_fallback_reason
	return data


static func integral(value:Variant,low:int,high:int) -> bool:
	return typeof(value) in [TYPE_INT,TYPE_FLOAT] and is_finite(float(value)) and float(value)==floor(float(value)) and value>=low and value<=high

static func validate_snapshot(data:Dictionary,verify_layout:bool=false) -> bool:
	if data.get("version")!=SAVE_VERSION or data.get("generator")!=Layout.GENERATOR_ID or data.get("generator_version")!=Layout.GENERATOR_VERSION or not integral(data.get("recipe_version"),1,Layout.RECIPE_VERSION) or data.get("random_version")!=Layout.RANDOM_VERSION or data.get("random_algorithm")!=Layout.RANDOM_ID: return false
	var fog_version: Variant = data.get("fog_version", 1)
	var office := int(data.recipe_version) >= Layout.OFFICE_RECIPE_VERSION
	var minimum_fog := OFFICE_FOG_MEMORY_VERSION if office else 1
	var maximum_fog := OFFICE_FOG_MEMORY_VERSION if office else FOG_MEMORY_VERSION
	if not integral(fog_version, minimum_fog, maximum_fog):
		return false
	if not integral(data.get("requested_seed"),-2147483648,4294967295) or not integral(data.get("effective_seed"),0,4294967295) or not integral(data.get("tier"),1,3) or not integral(data.get("view_tick"),0,9007199254740991): return false
	if not data.get("fingerprint") is String or data.fingerprint.length()!=8 or not data.fingerprint.is_valid_hex_number(false) or not data.get("fallback") is bool: return false
	if not data.get("random_states") is Dictionary: return false
	for key in ["terrain","events","encounters","extraction"]:
		if not integral(data.random_states.get(key),0,4294967295): return false
	if int(data.recipe_version) >= Layout.FRONTIER_RECIPE_VERSION:
		for key in ["camp", "frontier"]:
			if not integral(data.random_states.get(key), 0, 4294967295):
				return false
		if not data.get("fallback_reason") is String or not data.get("camp_fallback_reason") is String:
			return false
		if bool(data.fallback) == data.fallback_reason.is_empty():
			return false
	for key in ["soil","fog","reveals","landing","consumed"]:
		if not data.get(key) is Array or data[key].size()>Layout.SIZE: return false
	for key in ["soil","fog"]:
		var found: Dictionary = {}
		var row_size := 4 if key == "fog" and int(fog_version) >= FOG_MEMORY_VERSION else 2
		for row in data[key]:
			if not row is Array or row.size() != row_size or not integral(row[0], 0, Layout.SIZE - 1) \
					or found.has(int(row[0])):
				return false
			found[int(row[0])] = true
			if key == "soil":
				if typeof(row[1]) not in [TYPE_FLOAT, TYPE_INT] or not is_finite(float(row[1])) \
						or row[1] < 0 or row[1] > Layout.SOIL_HP.max():
					return false
			else:
				if not integral(row[1], 0, TERRAIN_NAMES.size() - 1):
					return false
				if row_size == 4 and not _valid_observed_state(row, office):
					return false
	var landing:Array=data.landing
	if landing.size()!=2: return false
	if not (landing[0]==-1 and landing[1]==-1) and (not integral(landing[0],0,Layout.WIDTH-1) or not integral(landing[1],0,Layout.HEIGHT-1)): return false
	for reveal in data.reveals:
		if not reveal is Dictionary or not reveal.get("pos") is Array or reveal.pos.size()!=3 or not integral(reveal.get("expiry"),0,9007199254740991): return false
		if typeof(reveal.get("radius")) not in [TYPE_FLOAT,TYPE_INT] or not is_finite(float(reveal.radius)) or reveal.radius<=0 or reveal.radius>Layout.HEIGHT: return false
		for q in reveal.pos:
			if typeof(q) not in [TYPE_INT,TYPE_FLOAT] or not is_finite(float(q)): return false
	for id in data.consumed:
		if not id is String or id.is_empty(): return false
	if verify_layout:
		var test_layout:=Layout.new(12 if data.fallback else int(data.requested_seed),int(data.tier),int(data.recipe_version))
		if data.fingerprint!=test_layout.fingerprint or int(data.effective_seed)!=test_layout.seed_effective or not _validated_soil(data.soil,test_layout).valid: return false
		if office and not _valid_office_fog(data.fog, test_layout): return false
		if landing[0]>=0 and not Vector2i(int(landing[0]),int(landing[1])) in test_layout.pads: return false
		var ids:Dictionary={}
		for site in test_layout.sites: ids[site.id]=true
		for id in data.consumed:
			if not ids.has(id): return false
	return true


static func _valid_observed_state(row: Array, office: bool) -> bool:
	if typeof(row[2]) not in [TYPE_FLOAT, TYPE_INT] or not is_finite(float(row[2])):
		return false
	if office:
		if typeof(row[3]) not in [TYPE_FLOAT, TYPE_INT] or not is_finite(float(row[3])) \
				or row[3] < 0.0 or row[3] > BUILDING_RAY_HEIGHT:
			return false
	elif not integral(row[3], 0, 1):
		return false
	var remembered_hp := float(row[2])
	return remembered_hp == UNKNOWN_OBSERVED_HP or (int(row[1]) == Layout.Terrain.SOIL \
		and remembered_hp > 0.0 and remembered_hp <= Layout.SOIL_HP.max())


static func _valid_office_fog(records: Array, layout: Layout) -> bool:
	for record: Array in records:
		var id := int(record[0])
		var terrain := int(record[1])
		if terrain != layout.kind[id] and (terrain != Layout.Terrain.GROUND or layout.kind[id] != Layout.Terrain.SOIL):
			return false
		if terrain == Layout.Terrain.SOIL and float(record[2]) > layout.soil_maximum(id):
			return false
	return true


func restore(data: Dictionary, load_capture: Node = null) -> bool:
	if not validate_snapshot(data): return false
	if int(data.get("version", 0)) != SAVE_VERSION or data.get("generator") != Layout.GENERATOR_ID \
			or int(data.get("generator_version", 0)) != Layout.GENERATOR_VERSION \
			or not integral(data.get("recipe_version"),1,Layout.RECIPE_VERSION):
		return false
	var tier := int(data.get("tier", 0))
	if tier < 1 or tier > 3:
		return false
	var requested := int(data.get("requested_seed", 0))
	var fallback := bool(data.get("fallback", false))
	var layout := Layout.new(12 if fallback else requested, tier,int(data.recipe_version))
	if load_capture: load_capture.mark("layout ready")
	layout.seed_requested = requested
	layout.used_fallback = fallback
	layout.fallback_reason = String(data.get("fallback_reason", ""))
	if data.get("fingerprint") != layout.fingerprint or int(data.get("effective_seed", -1)) != layout.seed_effective:
		return false
	var changes := _validated_soil(data.get("soil", []), layout)
	if not bool(changes.get("valid", false)):
		return false
	if layout.recipe_version >= Layout.OFFICE_RECIPE_VERSION and not _valid_office_fog(data.fog, layout):
		return false

	_install(layout, changes["values"])
	var fog_version := int(data.get("fog_version", 1))
	for record: Array in data.fog:
		var id := int(record[0])
		_known_ids.append(id)
		_explored[id] = 1
		_observed_kind[id] = int(record[1])
		if fog_version >= FOG_MEMORY_VERSION:
			_observed_soil[id] = float(record[2])
			var blocker := float(record[3])
			_observed_blockers[id] = blocker if fog_version == OFFICE_FOG_MEMORY_VERSION else blocker * BUILDING_RAY_HEIGHT
	_view_tick = maxi(0, int(data.get("view_tick", 0)))
	for record in data.get("reveals", []):
		if record is Dictionary and record.get("pos") is Array and record.pos.size() == 3:
			var array: Array = record.pos
			var point := Vector3(float(array[0]), float(array[1]), float(array[2]))
			reveal_area(point, float(record.get("radius", 0.0)), int(record.get("expiry", 0)))
	var saved_landing: Array = data.get("landing", [])
	if saved_landing.size() == 2:
		reserve_landing(Vector2i(int(saved_landing[0]), int(saved_landing[1])))
	for id in data.get("consumed", []):
		if id is String:
			_consumed[id] = true
	if load_capture: load_capture.mark("world rules ready")
	_build_presentation()
	if load_capture: load_capture.mark("world presentation ready")
	return true


static func _validated_soil(records: Variant, layout: Layout) -> Dictionary:
	if not records is Array or records.size() > Layout.SIZE:
		return {"valid": false}
	var values: Dictionary = {}
	for record in records:
		if not record is Array or record.size() != 2:
			return {"valid": false}
		var id := int(record[0])
		var hp := float(record[1])
		if id < 0 or id >= Layout.SIZE or values.has(id) or layout.kind[id] != Layout.Terrain.SOIL \
				or not is_finite(hp) or hp < 0.0 or hp > layout.soil_maximum(id):
			return {"valid": false}
		var entity_id := layout.furniture_id_at(id)
		if entity_id >= 0 and entity_id != id:
			return {"valid": false}
		values[id] = hp
	return {"valid": true, "values": values}
