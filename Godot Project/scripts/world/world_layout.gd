extends RefCounted
## Versioned terrain, landmarks and event entrances for an expedition map.
const WIDTH := 64
const HEIGHT := 128
const SIZE := WIDTH * HEIGHT
const GENERATOR_ID := "estd.godot.terraces"
const GENERATOR_VERSION := 1
const DENSE_RECIPE_VERSION := 3
const FRONTIER_RECIPE_VERSION := 4
const OFFICE_RECIPE_VERSION := 5
const OFFICE_ROOM_RECIPE_VERSION := 6
const OFFICE_SINGLE_DESK_RECIPE_VERSION := 7
const RECIPE_VERSION := OFFICE_SINGLE_DESK_RECIPE_VERSION
const Furniture := preload("res://scripts/world/office_furniture_rules.gd")
const OfficeArrangement := preload("res://scripts/world/office_room_arrangement.gd")
const RANDOM_ID := "lcg32-numerical-recipes"
const RANDOM_VERSION := 1
const SOIL_HP := [0.0, 5.0, 30.0, 80.0, 120.0]
const SOIL_REWARD := [0, 2, 3, 4, 6]
const LEVEL_HEIGHT := 0.95
const WATER_DEPTH := 0.19

enum Terrain { GROUND, SOIL, ROCK, WATER }
enum Biome { ORDINARY, PLAIN, HIGHLAND, SHORE }
enum Slope { FLAT, NORTH, EAST, SOUTH, WEST }

const DIRECTIONS := [Vector2i.UP, Vector2i.RIGHT, Vector2i.DOWN, Vector2i.LEFT]
const START := Vector2i(31, 122)
const CAMP := Vector2i(39, 122)
const LEGACY_CAMP_AREA := Rect2i(36, 118, 15, 9)
const NORTH_STATION := Vector2i(31, 5)
const INVALID := Vector2i(-1, -1)
const WEST_BARRIER := Rect2i(13, 1, 3, HEIGHT - 2)
const EAST_BARRIER := Rect2i(51, 1, 3, HEIGHT - 2)
const CORE_MIN_COL := 16
const CORE_MAX_COL := 50
const CAMP_CANDIDATES: Array[Vector2i] = [
	Vector2i(21, 121), Vector2i(21, 122), Vector2i(22, 121), Vector2i(22, 122),
	Vector2i(43, 121), Vector2i(43, 122), Vector2i(44, 121), Vector2i(45, 121), Vector2i(45, 122),
]
const CAMP_FALLBACK := Vector2i(44, 122)
const GATE_ROWS := [114, 104, 93, 82, 72, 61, 50, 39, 29, 17, 12]
const ORE_BED_ROWS := [115, 102, 92, 81, 69, 59, 43, 33, 22, 13]
const ORE_CHAMBER_ROWS := [96, 86, 75, 64, 38, 28, 17]
const HIGHLAND_LEDGE_ROWS := [104, 85, 74, 62, 52, 37, 25, 16]
const FORM_IDS := ["form.shotgun", "form.extractor", "form.lookout", "form.gatling", "form.sniper"]
const ELEMENTS := ["gold", "fire", "water", "wood", "earth"]

class LegacyRandom:
	var state: int

	func _init(seed: int) -> void:
		state = seed & 0xffffffff

	func choose(limit: int) -> int:
		state = (1664525 * state + 1013904223) & 0xffffffff
		return (state * limit) >> 32


var seed_requested: int
var seed_effective: int
var used_fallback := false
var fallback_reason := ""
var tier: int
var kind := PackedByteArray()
var grade := PackedByteArray()
var level := PackedByteArray()
var slopes := PackedByteArray()
var biome := PackedByteArray()
var zone := PackedByteArray()
var reserved := PackedByteArray()
var sites: Array[Dictionary] = []
var patrols: Array[Dictionary] = []
var pads: Array[Vector2i] = []
var entrances: Array[Dictionary] = []
var routes: Dictionary = {}
var rally_cells: Array[Vector2i] = []
var exits: Array[Vector2i] = [Vector2i(35, 122), Vector2i(44, 117)]
var camp_cell := CAMP
var camp_area := LEGACY_CAMP_AREA
var camp_production := CAMP + Vector2i.RIGHT * 2
var camp_gate: Array[Vector2i] = []
var camp_approach: Array[Vector2i] = []
var camp_attempts := 0
var camp_fallback_reason := ""
var random_states: Dictionary
var fingerprint: String
var recipe_version:int=RECIPE_VERSION

var _terrain: LegacyRandom
var _events: LegacyRandom
var _encounters: LegacyRandom
var _extraction: LegacyRandom
var _camp: LegacyRandom
var _frontier: LegacyRandom
var _breaches: Dictionary = {}
var _east: int
var _west: int
var _plain: int
var _ramp_access := PackedByteArray()
var _furniture_ids := PackedInt32Array()
var _furniture_profiles := PackedByteArray()
var _furniture: Dictionary = {}
var _office_room_plan: Dictionary = {}


func _init(seed_value: int, expedition_tier: int, recipe:int=RECIPE_VERSION) -> void:
	recipe_version=recipe
	seed_requested = seed_value
	seed_effective = seed_value & 0xffffffff
	tier = clampi(expedition_tier, 1, 3)
	_terrain = LegacyRandom.new(seed_effective ^ 0x46554c54 ^ (tier * 1009))
	_events = LegacyRandom.new(seed_effective ^ 0x46554c45 ^ (tier * 1009))
	_encounters = LegacyRandom.new(seed_effective ^ 0x46554c50 ^ (tier * 1009))
	_extraction = LegacyRandom.new(seed_effective ^ 0x45585452 ^ (tier * 1009))
	if recipe_version >= FRONTIER_RECIPE_VERSION:
		_camp = LegacyRandom.new(seed_effective ^ 0x43414d50 ^ (tier * 1009))
		_frontier = LegacyRandom.new(seed_effective ^ 0x46524f4e ^ (tier * 1009))
		# The first LCG draw groups adjacent small seeds. Advance the two new
		# streams before selecting locations without changing the inherited streams.
		for advance in 4:
			_camp.choose(1)
			_frontier.choose(1)
	_west = 22 + _terrain.choose(3)
	_plain = 30 + _terrain.choose(3)
	_east = 45 + _terrain.choose(3)
	_fill_base()
	if recipe_version >= DENSE_RECIPE_VERSION:
		_ramp_access.resize(SIZE)
	_stamp_landforms()
	_stamp_routes()
	_stamp_southern_staging()
	_stamp_landing_areas()
	_stamp_world_sites()
	_stamp_patrols()
	if recipe_version >= FRONTIER_RECIPE_VERSION:
		_stamp_frontier_barriers()
		_stamp_seeded_camp()
	if recipe_version >= OFFICE_RECIPE_VERSION:
		_stamp_office_furniture()
	random_states = {
		"terrain": _terrain.state, "events": _events.state,
		"encounters": _encounters.state, "extraction": _extraction.state,
	}
	if recipe_version >= FRONTIER_RECIPE_VERSION:
		random_states["camp"] = _camp.state
		random_states["frontier"] = _frontier.state
	fingerprint = _make_fingerprint()


static func inside(cell: Vector2i) -> bool:
	return cell.x >= 0 and cell.x < WIDTH and cell.y >= 0 and cell.y < HEIGHT


static func index(cell: Vector2i) -> int:
	return cell.y * WIDTH + cell.x


static func coordinate(id: int) -> Vector2i:
	@warning_ignore("integer_division")
	return Vector2i(id % WIDTH, id / WIDTH)


static func support_height(elevation: int, slope: int, local_x: float, local_z: float) -> float:
	var rise := 0.0
	match slope:
		Slope.NORTH: rise = 1.0 - local_z
		Slope.EAST: rise = local_x
		Slope.SOUTH: rise = local_z
		Slope.WEST: rise = 1.0 - local_x
	return (float(elevation) + rise) * LEVEL_HEIGHT


static func obstacle_height(terrain: int, soil_grade: int) -> float:
	match terrain:
		Terrain.SOIL: return 1.13 + float(soil_grade - 1) * 0.11
		Terrain.ROCK: return 2.28
	return 0.0


func furniture_id_at(id: int) -> int:
	return _furniture_ids[id] if id >= 0 and id < _furniture_ids.size() else -1


func furniture_profile_at(id: int) -> int:
	return _furniture_profiles[id] if id >= 0 and id < _furniture_profiles.size() else Furniture.Profile.NONE


func furniture_ids() -> PackedInt32Array:
	return _furniture_ids


func furniture_descriptor(id: int) -> Dictionary:
	return _furniture.get(id, {})


func office_room_plan() -> Dictionary:
	return _office_room_plan


func soil_maximum(id: int) -> float:
	var profile := furniture_profile_at(id)
	if profile >= Furniture.Profile.CHAIR_1 and profile <= Furniture.Profile.CHAIR_3:
		return Furniture.CHAIR_HP[grade[id]]
	return SOIL_HP[grade[id]]


func obstacle_rise(id: int, terrain: int) -> float:
	if terrain == kind[id]:
		var profile := furniture_profile_at(id)
		if profile != Furniture.Profile.NONE:
			return Furniture.OBSTACLE_HEIGHTS[profile]
	return obstacle_height(terrain, grade[id])


func _stamp_office_furniture() -> void:
	_furniture_ids.resize(SIZE)
	_furniture_ids.fill(-1)
	_furniture_profiles.resize(SIZE)
	var protected := PackedByteArray()
	protected.resize(SIZE)
	for route: Array in routes.values():
		for cell: Vector2i in route:
			protected[index(cell)] = 1
	var camp_clearance := camp_area.grow(1)
	for row in range(2, HEIGHT - 2):
		for col in range(CORE_MIN_COL, CORE_MAX_COL + 1):
			var cell := Vector2i(col, row)
			if reserved[index(cell)] > 0 or camp_clearance.has_point(cell) or _near_landing(cell, 2):
				protected[index(cell)] = 1
	if recipe_version >= OFFICE_ROOM_RECIPE_VERSION:
		_stamp_office_rooms(protected)
		return

	# Keep the room opening in front of the furniture. Place the long edge
	# alongside ground where the original floor plan leaves room for a pair.
	for row in range(2, HEIGHT - 2):
		for col in range(CORE_MIN_COL, CORE_MAX_COL + 1):
			var anchor := Vector2i(col, row)
			var id := index(anchor)
			if not _office_soil_slot(anchor, protected) or _office_pattern(id) % 4 != 0:
				continue
			var floor_side := _furniture_open_side(anchor)
			if floor_side == Vector2i.ZERO:
				continue
			var axis := Vector2i.RIGHT if floor_side.x == 0 else Vector2i.DOWN
			var adjacent := anchor + axis
			var next_id := index(adjacent)
			if not _office_soil_slot(adjacent, protected) or grade[next_id] != grade[id] or level[next_id] != level[id]:
				continue
			var yaw := 0.0 if axis == Vector2i.RIGHT else PI * 0.5
			var profile := Furniture.Profile.DESK_1 + grade[id] - 1
			_add_furniture(anchor, adjacent, profile, yaw)
			_add_desk_seat(anchor, adjacent, floor_side, protected)

	# Give remaining exposed edges seats and permanent filing storage while
	# leaving route spines, structural boundaries and frontier terrain intact.
	var cabinets := int(seed_effective & 1)
	for row in range(2, HEIGHT - 2):
		for col in range(CORE_MIN_COL, CORE_MAX_COL + 1):
			var cell := Vector2i(col, row)
			var id := index(cell)
			if (protected[id] != 0 or _furniture_ids[id] >= 0 or slopes[id] != Slope.FLAT
					or _office_pattern(id) % 4 != 1):
				continue
			var side := _furniture_open_side(cell)
			if side == Vector2i.ZERO:
				continue
			if _office_soil_slot(cell, protected):
				_add_office_chair(cell, side)
			elif kind[id] == Terrain.ROCK:
				_add_furniture(cell, cell, Furniture.Profile.CABINET_1 + (cabinets & 1), _office_yaw(side))
				cabinets += 1


func _stamp_office_rooms(protected: PackedByteArray) -> void:
	for site in sites:
		var entrance: Vector2i = site.get("entrance", INVALID)
		if inside(entrance):
			protected[index(entrance)] = 1
		for cell: Vector2i in site.get("breach_cells", []):
			if inside(cell):
				protected[index(cell)] = 1
	for route in [camp_gate, camp_approach]:
		for cell: Vector2i in route:
			protected[index(cell)] = 1
	# The plan reads Layout's terrain. Load it after the layout type is ready.
	var floor_plan: Script = load("res://scripts/world/office_floor_plan.gd")
	_office_room_plan = floor_plan.new(self, {}, protected).prepared()
	var single_desks := recipe_version >= OFFICE_SINGLE_DESK_RECIPE_VERSION
	OfficeArrangement.populate(self, _office_room_plan.placements, _office_room_plan.zones, protected, single_desks)
	if single_desks:
		for id: int in SIZE:
			if kind[id] != Terrain.SOIL:
				continue
			var cell := coordinate(id)
			var side: Vector2i = DIRECTIONS[_office_pattern(id) % DIRECTIONS.size()]
			for direction: Vector2i in DIRECTIONS:
				var next := cell + direction
				if inside(next) and kind[index(next)] == Terrain.GROUND and level[index(next)] == level[id]:
					side = direction
					break
			_add_furniture(cell, cell, Furniture.Profile.TABLE_1 + grade[id] - 1, _office_yaw(side))


func _office_pattern(id: int) -> int:
	var coordinate_hash := (id + seed_effective * 17 + tier * 337) & 0xffffffff
	var mixed := (coordinate_hash * 1597334677) & 0xffffffff
	return int(mixed ^ (mixed >> 16))


func _office_soil_slot(cell: Vector2i, protected: PackedByteArray) -> bool:
	if cell.x < CORE_MIN_COL or cell.x > CORE_MAX_COL or cell.y <= 1 or cell.y >= HEIGHT - 2:
		return false
	var id := index(cell)
	return (protected[id] == 0 and _furniture_ids[id] < 0 and kind[id] == Terrain.SOIL
		and grade[id] >= 1 and grade[id] <= 3 and slopes[id] == Slope.FLAT)


func _furniture_open_side(cell: Vector2i) -> Vector2i:
	var id := index(cell)
	for direction: Vector2i in DIRECTIONS:
		var neighbor := index(cell + direction)
		if kind[neighbor] == Terrain.GROUND and slopes[neighbor] == Slope.FLAT and level[neighbor] == level[id]:
			return direction
	return Vector2i.ZERO


func _add_desk_seat(anchor: Vector2i, adjacent: Vector2i, floor_side: Vector2i, protected: PackedByteArray) -> void:
	var axis := adjacent - anchor
	var id := index(anchor)
	for cell: Vector2i in [anchor - axis, adjacent + axis, anchor - floor_side, adjacent - floor_side]:
		if not _office_soil_slot(cell, protected):
			continue
		var seat_id := index(cell)
		if grade[seat_id] == grade[id] and level[seat_id] == level[id]:
			_add_office_chair(cell, floor_side)
			return


func _add_office_chair(cell: Vector2i, side: Vector2i) -> void:
	var soil_grade := int(grade[index(cell)])
	var facing := -side if soil_grade == 1 else side
	_add_furniture(cell, cell, Furniture.Profile.CHAIR_1 + soil_grade - 1, _office_yaw(facing))


func _office_yaw(side: Vector2i) -> float:
	return atan2(float(side.x), float(side.y))


func _add_furniture(anchor: Vector2i, adjacent: Vector2i, profile: int, yaw: float) -> void:
	var id := index(anchor)
	var cells: Array[Vector2i] = [anchor]
	if adjacent != anchor:
		cells.append(adjacent)
	for cell: Vector2i in cells:
		var part := index(cell)
		_furniture_ids[part] = id
		_furniture_profiles[part] = profile
	cells.make_read_only()
	var descriptor := {
		"id": id, "kind": Furniture.NAMES[profile], "cells": cells, "yaw": yaw,
		"surface_height": Furniture.DESKTOP_HEIGHTS[profile], "grade": grade[id],
		"max_hp": soil_maximum(id),
	}
	descriptor.make_read_only()
	_furniture[id] = descriptor


func _grade_at(row: int) -> int:
	if row >= 108:
		return 1
	if row >= 85 + (tier - 1) * 7:
		return 1
	if row >= 43 + (tier - 1) * 9:
		return 2
	return 3


func _fill_base() -> void:
	kind.resize(SIZE)
	grade.resize(SIZE)
	level.resize(SIZE)
	slopes.resize(SIZE)
	biome.resize(SIZE)
	zone.resize(SIZE)
	reserved.resize(SIZE)
	var red_west := 14 + _terrain.choose(3)
	var red_east := 51 - _terrain.choose(2)
	for row in HEIGHT:
		var depth_grade := _grade_at(row)
		for col in WIDTH:
			var id := row * WIDTH + col
			if row == 0 or row == HEIGHT - 1 or col == 0 or col == WIDTH - 1:
				kind[id] = Terrain.ROCK
			else:
				kind[id] = Terrain.SOIL
				var red := row >= 23 and row <= 102 and (col <= red_west or col >= red_east)
				if recipe_version >= FRONTIER_RECIPE_VERSION:
					red = col < CORE_MIN_COL or col > CORE_MAX_COL
				grade[id] = 4 if red else depth_grade
				zone[id] = grade[id]


func _stamp_landforms() -> void:
	for i in 49:
		var anchor := Vector2i(4 + _terrain.choose(WIDTH - 9), 13 + _terrain.choose(100))
		var half_width := 1 + _terrain.choose(4)
		var half_depth := 1 + _terrain.choose(4)
		var rock := i % 4 != 0
		var shoulder := maxi(half_width, half_depth) + 1
		if recipe_version >= DENSE_RECIPE_VERSION and not rock:
			shoulder = 2
		for dy in range(-half_depth, half_depth + 1):
			for dx in range(-half_width, half_width + 1):
				if abs(dx) + abs(dy) > shoulder:
					continue
				var at := anchor + Vector2i(dx, dy)
				if at.x == 0 or at.x == WIDTH - 1:
					continue
				var id := index(at)
				kind[id] = Terrain.ROCK if rock else Terrain.GROUND
				grade[id] = 0

	var lake := Vector2i(55 + _terrain.choose(3), 69 + _terrain.choose(3))
	for dz in range(-8, 9):
		for dx in range(-6, 7):
			var shell := (float(dx * dx) / 36.0) + (float(dz * dz) / 64.0)
			if shell > 1.0:
				continue
			var at := lake + Vector2i(dx, dz)
			var id := index(at)
			biome[id] = Biome.SHORE
			kind[id] = Terrain.WATER if shell <= 0.69 else Terrain.GROUND
			grade[id] = 0
	for row in range(19, 108):
		for col in range(42, 50):
			var id := index(Vector2i(col, row))
			level[id] = _east_elevation(row)
			biome[id] = Biome.HIGHLAND
	for row in range(17, 119):
		for col in range(_plain - 4, _plain + 5):
			biome[index(Vector2i(col, row))] = Biome.PLAIN


func _stamp_routes() -> void:
	var west_turn := _west + 2 + _terrain.choose(2)
	var plain_turn := _plain - 2 + _terrain.choose(5)
	var narrow: Array[Vector2i] = [
		START, Vector2i(31, 118), Vector2i(_west, 118), Vector2i(_west, 96),
		Vector2i(west_turn, 96), Vector2i(west_turn, 64),
		Vector2i(_west - 1, 64), Vector2i(_west - 1, 36),
		Vector2i(west_turn, 36), Vector2i(west_turn, 11), Vector2i(31, 11), NORTH_STATION,
	]
	var rich: Array[Vector2i] = [
		START, Vector2i(31, 115), Vector2i(_plain, 115), Vector2i(_plain, 76),
		Vector2i(plain_turn, 76), Vector2i(plain_turn, 46), Vector2i(_plain, 46),
		Vector2i(_plain, 15), Vector2i(31, 15), NORTH_STATION,
	]
	var high: Array[Vector2i] = [
		START, Vector2i(31, 117), Vector2i(_east, 117), Vector2i(_east, 9), Vector2i(31, 9), NORTH_STATION,
	]
	routes = {"narrow": _join(narrow), "ore": _join(rich), "highland": _join(high)}

	if recipe_version >= DENSE_RECIPE_VERSION:
		_stamp_dense_routes()
		return

	_carve_route(routes.narrow, 0)
	_carve_route(routes.ore, 1)
	_carve_route(routes.highland, 1)
	for row in [100, 76, 53, 27]:
		_connect_east(_route_cell("narrow", row).x, _east, row)
	for lane in range(_east - 1, _east + 2):
		_make_ramp(Vector2i(lane, 107), 0, Slope.NORTH)
		_make_ramp(Vector2i(lane, 90), 1, Slope.NORTH)
		_make_ramp(Vector2i(lane, 47), 1, Slope.SOUTH)
		_make_ramp(Vector2i(lane, 19), 0, Slope.SOUTH)

	# Continuous ore seams prevent seeded openings from bypassing every excavation step.
	for n in GATE_ROWS.size():
		var row: int = GATE_ROWS[n]
		for col in range(1, WIDTH - 1):
			var cell := Vector2i(col, row)
			var id := index(cell)
			if kind[id] == Terrain.ROCK or kind[id] == Terrain.WATER:
				continue
			_soil(cell, zone[id])
		var narrow_face := _route_cell("narrow", row)
		_soil(narrow_face, 1 + int(tier > 1 and n % 4 == 2))
		if n % 3 == 0:
			_soil(_route_cell("ore", row), 1)
		var high_grade := 1 if n % 2 == 1 or row >= 93 else 2
		_soil(Vector2i(_east, row), high_grade)

	_fill_area(NORTH_STATION, 7, 3)
	reserved[index(NORTH_STATION)] = 1
	# Mineral banks and neighboring pockets make the wide route distinct from the pinch points.
	for row in [111, 106, 102, 97, 89, 85, 80, 75, 67, 57, 48, 42, 35, 25, 21]:
		var site := _route_cell("ore", row)
		for dx in [-4, -3, 3, 4]:
			var cell := site + Vector2i(dx, 0)
			_soil(cell, mini(_grade_at(row) + int(_terrain.choose(3) == 0), 3))


func _stamp_dense_routes() -> void:
	_cut_dense_route("narrow", 0, 0, 3)
	_cut_dense_route("ore", 1, 1, 4)
	_cut_dense_route("highland", 1, -2, 3)
	for row: int in ORE_CHAMBER_ROWS:
		# Broad rooms are separated by intact ore beds and full-height banks.
		_fill_area(_route_cell("ore", row), 2, 1)
	for row: int in HIGHLAND_LEDGE_ROWS:
		_fill_area(Vector2i(_east, row), 1, 1)
	for row: int in [100, 76, 53, 27]:
		var left := _route_cell("narrow", row).x
		var center := _route_cell("ore", row).x
		_dense_east_link(left, _east, row)
		_dense_lateral_bed(left + 2, row, 2, 1)
		_dense_lateral_bed(center + 3, row, 3, mini(2, _grade_at(row)))
	for lane in range(_east - 1, _east + 2):
		_dense_north_south_ramp(Vector2i(lane, 107), 0, Slope.NORTH)
		_dense_north_south_ramp(Vector2i(lane, 90), 1, Slope.NORTH)
		_dense_north_south_ramp(Vector2i(lane, 47), 1, Slope.SOUTH)
		_dense_north_south_ramp(Vector2i(lane, 19), 0, Slope.SOUTH)
	_fill_area(NORTH_STATION, 7, 3)
	reserved[index(NORTH_STATION)] = 1


func _cut_dense_route(route: String, half_width: int, shift: int, depth: int) -> void:
	var beds := {}
	for bed in ORE_BED_ROWS.size():
		var row: int = ORE_BED_ROWS[bed] + shift
		if bed != 0:
			row += int((seed_effective + bed) % 3) - 1
		for z in range(row - 1, row - 1 + depth):
			beds[z] = bed
	for cell: Vector2i in routes[route]:
		for dx in range(-half_width, half_width + 1):
			var at := cell + Vector2i(dx, 0)
			if beds.has(cell.y):
				var bed: int = beds[cell.y]
				if dx == 0 or kind[index(at)] == Terrain.GROUND:
					_soil(at, _route_soil_grade(route, cell.y, bed))
			elif dx == 0:
				_ground(at)


func _route_soil_grade(route: String, row: int, bed: int) -> int:
	if route == "ore":
		return _grade_at(row) if bed % 3 == 1 else mini(2, _grade_at(row))
	if route == "highland":
		return mini(_grade_at(row), 2) if bed % 2 == 0 else 1
	return mini(_grade_at(row), 2) if bed % 4 == 3 else 1


func _dense_north_south_ramp(cell: Vector2i, elevation: int, slope: int) -> void:
	_make_ramp(cell, elevation, slope)
	_keep_ramp_access(cell + Vector2i.UP)
	_keep_ramp_access(cell + Vector2i.DOWN)


func _dense_east_link(left: int, right: int, row: int) -> void:
	_connect_east(left, right, row)
	var high := _east_elevation(row)
	if high == 0:
		return
	if left < 42 and right >= 42:
		_keep_ramp_access(Vector2i(41 - high, row))
		_keep_ramp_access(Vector2i(42, row))
	if left < 50 and right >= 50:
		_keep_ramp_access(Vector2i(49, row))
		_keep_ramp_access(Vector2i(50 + high, row))


func _keep_ramp_access(cell: Vector2i) -> void:
	_ground(cell)
	_ramp_access[index(cell)] = 1


func _dense_lateral_bed(first_col: int, row: int, depth: int, soil_grade: int) -> void:
	for col in range(first_col, first_col + depth):
		var cell := Vector2i(col, row)
		if _ramp_access[index(cell)] == 0:
			_soil(cell, soil_grade)


func _stamp_southern_staging() -> void:
	_fill_area(Vector2i(34, 122), 10, 4)
	var east_width := 5 if recipe_version >= FRONTIER_RECIPE_VERSION else 6
	_fill_area(Vector2i(45, 122), east_width, 4)
	_ground(Vector2i(44, 117))
	for cell in [
		Vector2i(29, 121), Vector2i(30, 121), Vector2i(28, 122), Vector2i(29, 123),
		Vector2i(30, 123), Vector2i(31, 123), Vector2i(32, 123), Vector2i(30, 124),
		Vector2i(31, 124), Vector2i(32, 124), Vector2i(33, 124), Vector2i(32, 121),
		Vector2i(33, 121), Vector2i(27, 120), Vector2i(28, 120), Vector2i(30, 118),
		Vector2i(33, 118), Vector2i(27, 125), Vector2i(28, 125),
	]:
		_soil(cell, 1)
	reserved[index(START)] = 1
	if recipe_version >= FRONTIER_RECIPE_VERSION:
		return
	for x in [36, 37, 38, 39, 40]:
		for row in [121, 123]:
			var id := index(Vector2i(x, row))
			kind[id] = Terrain.ROCK
			grade[id] = 0
	reserved[index(CAMP)] = 1
	# One outcrop breaks the line of fire from the insertion point to the camp.
	# Both flanks stay open for scouts, the garrison and player-built defenses.
	if recipe_version>=2:
		kind[index(Vector2i(34,122))]=Terrain.ROCK
		grade[index(Vector2i(34,122))]=0
	for row in range(119, 127):
		for col in range(38, 51):
			var cell := Vector2i(col, row)
			if kind[index(cell)] == Terrain.GROUND and cell != CAMP:
				rally_cells.append(cell)


func _stamp_seeded_camp() -> void:
	var candidates := CAMP_CANDIDATES.duplicate()
	while not candidates.is_empty():
		var candidate: Vector2i = candidates.pop_at(_camp.choose(candidates.size()))
		camp_attempts += 1
		if _try_camp(candidate):
			return
	camp_attempts += 1
	camp_fallback_reason = "seeded_candidates_rejected"
	if not _try_camp(CAMP_FALLBACK):
		camp_cell = INVALID
		camp_area = Rect2i()
		rally_cells.clear()
		exits.clear()
		camp_fallback_reason = "all_candidates_rejected"


func _try_camp(candidate: Vector2i) -> bool:
	var area := Rect2i(candidate - Vector2i(5, 3), Vector2i(11, 8))
	var toward_start := signi(START.x - candidate.x)
	var gate := candidate + Vector2i(toward_start * 5, 0)
	var interface := Vector2i(START.x - toward_start * 2, START.y)
	var approach := _join([gate, Vector2i(interface.x, gate.y), interface])
	for row in range(area.position.y, area.end.y):
		for col in range(area.position.x, area.end.x):
			if not _camp_site_safe(Vector2i(col, row)):
				return false
	for cell in approach:
		if not _camp_site_safe(cell):
			return false
	for side in [Vector2i.UP, Vector2i.DOWN]:
		if not _camp_site_safe(gate + side + Vector2i(toward_start, 0)):
			return false

	camp_cell = candidate
	camp_area = area
	camp_production = candidate + Vector2i(toward_start, 0)
	camp_gate.assign([gate, gate + Vector2i.UP, gate + Vector2i.DOWN])
	camp_approach = approach
	exits.assign([gate, interface])
	for row in range(area.position.y, area.end.y):
		for col in range(area.position.x, area.end.x):
			var cell := Vector2i(col, row)
			var boundary := (col == area.position.x or col == area.end.x - 1
				or row == area.position.y or row == area.end.y - 1)
			if boundary and cell not in camp_gate:
				_soil(cell, 1)
			else:
				_ground(cell)
				if cell != camp_cell and cell not in camp_gate:
					rally_cells.append(cell)
	for cell in approach:
		_ground(cell)
	for cell in camp_gate:
		_ground(cell + Vector2i(toward_start, 0))
	reserved[index(camp_cell)] = 1
	rally_cells.sort_custom(_near_production)
	return true


func _camp_site_safe(cell: Vector2i) -> bool:
	if cell.x < CORE_MIN_COL or cell.x > CORE_MAX_COL or cell.y <= 0 or cell.y >= HEIGHT - 1:
		return false
	var id := index(cell)
	return (zone[id] == 1 and level[id] == 0 and slopes[id] == Slope.FLAT
		and kind[id] <= Terrain.SOIL and reserved[id] == 0 and not _near_landing(cell, 2))


func _near_production(a: Vector2i, b: Vector2i) -> bool:
	var a_distance := a.distance_squared_to(camp_production)
	var b_distance := b.distance_squared_to(camp_production)
	return index(a) < index(b) if a_distance == b_distance else a_distance < b_distance


func _stamp_landing_areas() -> void:
	var middle := _route_cell("ore", 55)
	var early := _route_cell("ore", 110)
	var station_pad := _route_cell("ore", 24)
	pads = [
		early + Vector2i(1 + _extraction.choose(2), 0),
		_route_cell("narrow", 86) + Vector2i(-1 - _extraction.choose(2), 0),
		middle + Vector2i(2 + _extraction.choose(3), 0),
		station_pad + Vector2i(1 + _extraction.choose(3), 0),
	]
	for pad_index in pads.size():
		var pad := pads[pad_index]
		_fill_area(pad, 2, 2)
		var western := Vector2i(4 + _extraction.choose(2), pad.y)
		var gate := Vector2i(14 + _extraction.choose(4), western.y)
		var east_row := pad.y + 1
		if recipe_version >= DENSE_RECIPE_VERSION and pad_index == 2:
			# Keep a separate approach north of the vault chamber at row 57.
			east_row -= 5
		var eastern := Vector2i(58 + _extraction.choose(2), east_row)
		if recipe_version >= FRONTIER_RECIPE_VERSION:
			_stamp_frontier_landing_approaches(pad_index, western, eastern)
		elif recipe_version >= DENSE_RECIPE_VERSION:
			_stamp_dense_landing_approaches(pad_index, western, eastern, gate.x)
		else:
			# Each legacy landing has open and excavatable approaches from the map edge.
			_corridor(western, pad)
			_fill_area(western, 1, 1)
			_soil(gate, 1 + int(pad_index > 1))
			_add_entrance(western, pad_index, true)
			_connect_east(pad.x, eastern.x, eastern.y)
			_fill_area(eastern, 1, 1)
			_add_entrance(eastern, pad_index, false)

	# The radio stream selects across the entire legal set and remains independent of rewards.
	for i in range(pads.size() - 1, 0, -1):
		var selected := _extraction.choose(i + 1)
		var swap := pads[i]
		pads[i] = pads[selected]
		pads[selected] = swap


func _stamp_frontier_landing_approaches(pad_index: int, west: Vector2i, east: Vector2i) -> void:
	var pad := pads[pad_index]
	# Approaches meet the outer edge of the core. A normal landing never puts
	# the horde or the player's evacuation route behind the optional IV belt.
	west.x += 13
	east.x -= 10
	var offset_west := pad.x - west.x <= 10
	if offset_west:
		west.y -= 12
	var turn := Vector2i(west.x, pad.y)
	_corridor(west, turn)
	_corridor(turn, pad)
	if offset_west:
		_soil(west + Vector2i(0, 3), 1)
		_soil(west + Vector2i(0, 4), 1)
	else:
		_dense_approach_bed(west.x + 3, west.y, west.y - 1, 3)
	var east_turn := Vector2i(pad.x, east.y)
	_corridor(pad, east_turn)
	_dense_east_link(east_turn.x, east.x, east.y)
	_dense_approach_bed(east.x - 4, east.y, east.y + 1, 2)
	_fill_area(west, 1, 1)
	_fill_area(east, 1, 1)
	_add_entrance(west, pad_index, true)
	_add_entrance(east, pad_index, true)


func _stamp_dense_landing_approaches(pad_index: int, west: Vector2i, east: Vector2i, west_bed: int) -> void:
	var pad := pads[pad_index]
	_corridor(west, pad)
	var east_turn := Vector2i(pad.x, east.y)
	_corridor(pad, east_turn)
	_dense_east_link(east_turn.x, east.x, east.y)
	_dense_approach_bed(mini(west_bed - 2, pad.x - 7), west.y, west.y - 1, 4)
	_dense_approach_bed(east.x - 5, east.y, east.y + 1, 3)
	_fill_area(west, 1, 1)
	_fill_area(east, 1, 1)
	_add_entrance(west, pad_index, true)
	_add_entrance(east, pad_index, true)


func _dense_approach_bed(first: int, row: int, parallel_row: int, depth: int) -> void:
	# Two attack faces at the deposit leave room for more than one miner. The
	# shallow seams limit the arrival time and leave a route for the following wave.
	_corridor(Vector2i(first - 1, parallel_row), Vector2i(first + depth, parallel_row))
	_dense_lateral_bed(first, row, depth, 1)
	_dense_lateral_bed(first, parallel_row, depth, 1)
	var side := parallel_row - row
	for shoulder_row: int in [row - side, parallel_row + side]:
		for col in range(first, first + depth):
			var cell := Vector2i(col, shoulder_row)
			var id := index(cell)
			if _ramp_access[id] == 0 and kind[id] == Terrain.GROUND:
				_soil(cell, 1)


func _add_entrance(cell: Vector2i, pad_index: int, requires_dig: bool) -> void:
	for offset in [Vector2i.ZERO, Vector2i.UP, Vector2i.DOWN]:
		entrances.append({ "cell": cell + offset, "pad": pads[pad_index], "requires_dig": requires_dig })


func _stamp_world_sites() -> void:
	var first_form: String = FORM_IDS[_events.choose(3)]
	var first_element: String = ELEMENTS[_events.choose(ELEMENTS.size())]
	var first_rows := [116, 107, 103, 98]
	for i in first_rows.size():
		var anchor := _route_cell("narrow" if i % 2 == 0 else "ore", first_rows[i])
		var side := -1 if i % 2 == 0 else 1
		_side_site("foundry.starter.%d" % i, "blueprint", anchor, side * (2 + _events.choose(2)), [first_form])
	_side_site("material.starter.survey", "element", _route_cell("ore", 112), -3,
		["element." + first_element, "element." + first_element])
	_side_site("material.starter.samples", "element", _route_cell("ore", 101), 4,
		["element." + first_element, "element." + first_element])
	_side_site("material.starter.modules", "modules", _route_cell("ore", 97), -4, _modules(first_element))
	_side_site("field.supplies.south", "supply", _route_cell("ore", 118), 3, ["item.capacity", "item.repair"])
	_side_site("field.armory.smg.i", "armory_parts", _route_cell("ore", 105), -4, ["blueprint.smg.i"])
	_side_site("field.armory.smg.ii", "armory_parts", _route_cell("narrow", 74), -3, ["blueprint.smg.ii"])
	_side_site("field.armory.smg.iii", "armory_parts", _route_cell("ore", 35), 4, ["blueprint.smg.iii"])
	_side_site("field.supplies.mid", "supply", _route_cell("highland", 65), 2, ["item.capacity", "item.explosive"])

	var other_forms := 0
	for form: String in FORM_IDS:
		if form == first_form:
			continue
		var row := 95 - 14 * other_forms
		_side_site("foundry.%d.survey" % other_forms, "blueprint", _route_cell("narrow", row), -3, [form, form])
		_side_site("foundry.%d.parts" % other_forms, "blueprint", _route_cell("highland", row - 4), 2, [form, form])
		other_forms += 1

	var other_elements := 0
	for element: String in ELEMENTS:
		if element == first_element:
			continue
		var row := 89 - 12 * other_elements
		var reward := "element." + element
		_side_site("material.%d.survey" % other_elements, "element", _route_cell("ore", row), 3, [reward, reward])
		_side_site("material.%d.samples" % other_elements, "element", _route_cell("narrow", row - 3), -3, [reward, reward])
		_side_site("material.%d.modules" % other_elements, "modules", _route_cell("ore", row - 6), -4, _modules(element))
		other_elements += 1

	var armory := Vector2i(9 + _events.choose(2), 91)
	var vault := Vector2i(56 + _events.choose(2), 57)
	var arena := Vector2i(10 + _events.choose(3), 32)
	var paired_form: String = FORM_IDS[_events.choose(FORM_IDS.size())]
	var smg_parts := ["blueprint.smg.i", "blueprint.smg.ii", "blueprint.smg.iii"]
	var armory_rewards: Array[String] = [smg_parts[_events.choose(smg_parts.size())], "item.explosive", "item.repair"]
	if recipe_version >= FRONTIER_RECIPE_VERSION:
		_stamp_frontier_sites(armory_rewards, [paired_form, paired_form])
		return
	_red_site("red.armory", "armory", armory, "narrow", 3, armory_rewards)
	_red_site("red.vault", "vault", vault, "highland", 3, [paired_form, paired_form])
	_red_site("red.siege", "siege_boss", arena, "narrow", 4, ["item.capacity", "item.explosive", "item.repair"])


func _stamp_frontier_sites(armory_rewards: Array[String], vault_rewards: Array[String]) -> void:
	var armory_west := _frontier.choose(2) == 0
	var west_room := Vector2i(8 + _frontier.choose(2), 88 + _frontier.choose(7))
	var east_room := Vector2i(57 + _frontier.choose(3), 52 + _frontier.choose(5))
	var siege_room := Vector2i(6 + _frontier.choose(3), 29 + _frontier.choose(7))
	_frontier_site("red.armory", "armory", west_room if armory_west else east_room, 3, armory_rewards)
	_frontier_site("red.vault", "vault", east_room if armory_west else west_room, 3, vault_rewards)
	_frontier_site("red.siege", "siege_boss", siege_room, 4, ["item.capacity", "item.explosive", "item.repair"])


func _frontier_site(id: String, type: String, cell: Vector2i, room: int, rewards: Array[String]) -> void:
	var west_side := cell.x < CORE_MIN_COL
	var toward_core := 1 if west_side else -1
	var anchor := _route_cell("narrow" if west_side else "highland", cell.y)
	var left := mini(anchor.x, cell.x)
	var right := maxi(anchor.x, cell.x)
	_dense_east_link(left, right, cell.y)
	_fill_area(cell, room, room)
	var entrance := cell + Vector2i(toward_core * room, 0)
	var breach := Vector2i(WEST_BARRIER.end.x - 1 if west_side else EAST_BARRIER.position.x, cell.y)
	_breaches[cell.y] = breach
	var alerts: Array[Vector2i] = [entrance - Vector2i(toward_core, 0), cell + Vector2i(0, room - 1)]
	_add_site(id, type, cell, 4, rewards, alerts)
	var site: Dictionary = sites.back()
	var breach_cells: Array[Vector2i] = [breach]
	site["side"] = "left" if west_side else "right"
	site["entrance"] = entrance
	site["breach_cells"] = breach_cells
	site["room"] = Rect2i(cell - Vector2i.ONE * room, Vector2i.ONE * (room * 2 + 1))


func _stamp_frontier_barriers() -> void:
	for belt: Rect2i in [WEST_BARRIER, EAST_BARRIER]:
		for row in range(belt.position.y, belt.end.y):
			var breach: Vector2i = _breaches.get(row, INVALID)
			var weak_row := belt.has_point(breach)
			for col in range(belt.position.x, belt.end.x):
				var cell := Vector2i(col, row)
				if kind[index(cell)] == Terrain.WATER:
					continue
				if weak_row and cell != breach:
					_ground(cell)
				else:
					_soil(cell, 4)
	for col in WIDTH:
		_world_boundary(Vector2i(col, 0))
		_world_boundary(Vector2i(col, HEIGHT - 1))
	for row in range(1, HEIGHT - 1):
		_world_boundary(Vector2i(0, row))
		_world_boundary(Vector2i(WIDTH - 1, row))


func _world_boundary(cell: Vector2i) -> void:
	var id := index(cell)
	kind[id] = Terrain.ROCK
	grade[id] = 0


func _stamp_patrols() -> void:
	var route_ids := ["narrow", "ore", "highland"]
	for band in 3:
		for side in route_ids.size():
			var route: String = route_ids[side]
			var row := 105 - band * 26 + _encounters.choose(2)
			var path_cell := _route_cell(route, row)
			var cell := path_cell + Vector2i(-1 if side < 2 else 1, 0)
			_fill_area(cell, 1, 1)
			var roles: Array[String] = []
			for i in range(3 + _encounters.choose(3)):
				roles.append("soldier")
			if side > 0 and band > 0:
				roles.append("heavy" if side == 1 else "ranged")
				if tier + band > 3:
					roles.append("carrier" if side == 1 else "breaker")
			_add_patrol("patrol.%s.%d" % [route, band + 1], cell, mini(band + 1, 3), roles)
	for site in sites:
		if site.zone != 4 or site.kind == "siege_boss":
			continue
		var alerts: Array[Vector2i] = site.alert_cells
		_add_patrol(String(site.id) + ".guard", alerts[0], 4, ["soldier", "soldier", "soldier", "heavy", "ranged"])


func _add_patrol(id: String, cell: Vector2i, danger: int, roles: Array[String]) -> void:
	var path: Array[Vector2i] = [cell, cell + Vector2i.UP, cell + Vector2i.ONE * -1, cell + Vector2i.LEFT]
	if recipe_version >= FRONTIER_RECIPE_VERSION:
		path = _patrol_loop(cell)
	patrols.append({"id": id, "cell": cell, "zone": danger, "waypoints": path, "roles": roles})


func _patrol_loop(cell: Vector2i) -> Array[Vector2i]:
	for first: Vector2i in [Vector2i.UP, Vector2i.DOWN]:
		for second: Vector2i in [Vector2i.LEFT, Vector2i.RIGHT]:
			var next := cell + first
			var corner := next + second
			var last := cell + second
			if _same_patrol_deck(cell, next) and _same_patrol_deck(cell, corner) and _same_patrol_deck(cell, last):
				return [cell, next, corner, last]
	for direction: Vector2i in DIRECTIONS:
		if _same_patrol_deck(cell, cell + direction):
			return [cell, cell + direction]
	return [cell]


func _same_patrol_deck(origin: Vector2i, target: Vector2i) -> bool:
	var id := index(target)
	return (kind[id] == Terrain.GROUND and slopes[id] == Slope.FLAT
		and slopes[index(origin)] == Slope.FLAT and level[id] == level[index(origin)])


func _red_site(id: String, type: String, cell: Vector2i, route: String, room: int, rewards: Array[String]) -> void:
	var approach := _route_cell(route, cell.y)
	var left := mini(approach.x, cell.x)
	var right := maxi(approach.x, cell.x)
	if recipe_version >= DENSE_RECIPE_VERSION:
		_dense_east_link(left, right, cell.y)
	else:
		_connect_east(left, right, cell.y)
	_fill_area(cell, room, room)
	var guard_x := cell.x + (room - 1 if approach.x > cell.x else 1 - room)
	var gate_x := cell.x + (room + 1 if approach.x > cell.x else -room - 1)
	if recipe_version >= DENSE_RECIPE_VERSION:
		var door_start := gate_x if approach.x < cell.x else gate_x - 1
		_dense_lateral_bed(door_start, cell.y, 2, 4)
	else:
		_soil(Vector2i(gate_x, cell.y), 4)
	var alerts: Array[Vector2i] = [Vector2i(guard_x, cell.y), cell + Vector2i(0, room - 1)]
	_add_site(id, type, cell, 4, rewards, alerts)


func _side_site(id: String, type: String, anchor: Vector2i, distance: int, rewards: Array[String]) -> void:
	var cell := anchor + Vector2i(distance, 0)
	# Keep interaction centers apart from each other and from prospective landing cores.
	while _is_reserved_site(cell):
		cell.y += 1
	var turn := Vector2i(anchor.x, cell.y)
	if recipe_version >= DENSE_RECIPE_VERSION:
		_stamp_dense_site_spur(anchor, turn, cell)
	else:
		_corridor(anchor, turn)
		_corridor(turn, cell)
	_ground(cell)
	_add_site(id, type, cell, zone[index(cell)], rewards, [])


func _stamp_dense_site_spur(anchor: Vector2i, turn: Vector2i, site: Vector2i) -> void:
	var passage := _join([anchor, turn, site])
	# Leave a mineable cap on side pockets and preserve landing decks and prior sites.
	for i in range(1, passage.size() - 1):
		var cell := passage[i]
		if reserved[index(cell)] != 0 or _ramp_access[index(cell)] != 0 or _near_landing(cell, 2):
			continue
		var cap := i == passage.size() - 2
		if cap and cell.y < 118:
			_soil(cell, mini(_grade_at(cell.y), 2))
		elif kind[index(cell)] == Terrain.ROCK:
			_soil(cell, _grade_at(cell.y))


func _is_reserved_site(cell: Vector2i) -> bool:
	if reserved[index(cell)] != 0 or cell.y in GATE_ROWS:
		return true
	return _near_landing(cell)


func _near_landing(cell: Vector2i, radius: int = 1) -> bool:
	for pad in pads:
		var delta := cell - pad
		if absi(delta.x) <= radius and absi(delta.y) <= radius:
			return true
	return false


func _add_site(id: String, type: String, cell: Vector2i, danger: int, rewards: Array[String],
		alerts: Array[Vector2i]) -> void:
	reserved[index(cell)] = 1
	sites.append({"id": id, "kind": type, "cell": cell, "zone": danger, "reward_ids": rewards, "alert_cells": alerts})


func _modules(element: String) -> Array[String]:
	var id := "module." + element
	return [id, id, id, id]


func _east_elevation(row: int) -> int:
	if row >= 90 and row <= 106 or row >= 20 and row <= 47:
		return 1
	if row >= 48 and row <= 89:
		return 2
	return 0


func _connect_east(left: int, right: int, row: int) -> void:
	_corridor(Vector2i(left, row), Vector2i(right, row))
	var high := _east_elevation(row)
	if high == 0:
		return
	if left < 42 and right >= 42:
		for step in high:
			_make_ramp(Vector2i(42 - high + step, row), step, Slope.EAST)
	if left < 50 and right >= 50:
		for step in high:
			_make_ramp(Vector2i(50 + step, row), high - step - 1, Slope.WEST)


func _make_ramp(cell: Vector2i, elevation: int, slope: int) -> void:
	var id := index(cell)
	_ground(cell)
	level[id] = elevation
	slopes[id] = slope
	biome[id] = Biome.HIGHLAND
	if not _ramp_access.is_empty():
		_ramp_access[id] = 1


func _route_cell(route: String, row: int) -> Vector2i:
	for cell: Vector2i in routes[route]:
		if cell.y == row:
			return cell
	return INVALID


func _join(anchors: Array[Vector2i]) -> Array[Vector2i]:
	var path: Array[Vector2i] = [anchors[0]]
	for i in range(1, anchors.size()):
		var here: Vector2i = path.back()
		var end := anchors[i]
		while here != end:
			if here.x != end.x:
				here.x += signi(end.x - here.x)
			else:
				here.y += signi(end.y - here.y)
			path.append(here)
	return path


func _carve_route(route: Array[Vector2i], half_width: int) -> void:
	for cell in route:
		for dx in range(-half_width, half_width + 1):
			_ground(cell + Vector2i(dx, 0))


func _corridor(from: Vector2i, to: Vector2i) -> void:
	for cell in _join([from, to]):
		_ground(cell)


func _fill_area(cell: Vector2i, dx: int, dy: int) -> void:
	for row in range(cell.y - dy, cell.y + dy + 1):
		for col in range(cell.x - dx, cell.x + dx + 1):
			_ground(Vector2i(col, row))


func _ground(cell: Vector2i) -> void:
	var id := index(cell)
	kind[id] = Terrain.GROUND
	grade[id] = 0


func _soil(cell: Vector2i, soil_grade: int) -> void:
	var id := index(cell)
	kind[id] = Terrain.SOIL
	grade[id] = clampi(soil_grade, 1, 4)


func _make_fingerprint() -> String:
	var hash_value := 2166136261
	for i in SIZE:
		var bits := kind[i] | (grade[i] << 2) | (level[i] << 5) | (slopes[i] << 7)
		bits |= (biome[i] << 10) | (zone[i] << 12) | (reserved[i] << 15)
		hash_value = ((hash_value ^ bits) * 16777619) & 0xffffffff
	for site in sites:
		hash_value = _hash_text(hash_value, "%s:%s:%s" % [site.id, index(site.cell), site.reward_ids])
	for patrol in patrols:
		hash_value = _hash_text(hash_value, "%s:%s:%s" % [patrol.id, index(patrol.cell), patrol.roles])
	for pad in pads:
		hash_value = _hash_text(hash_value, str(index(pad)))
	if recipe_version >= FRONTIER_RECIPE_VERSION:
		hash_value = _hash_text(hash_value, str([camp_cell, camp_production, camp_gate, camp_approach]))
		for site in sites:
			if site.has("entrance"):
				hash_value = _hash_text(hash_value, str([site.entrance, site.breach_cells]))
		for patrol in patrols:
			hash_value = _hash_text(hash_value, str(patrol.waypoints))
	if recipe_version >= OFFICE_RECIPE_VERSION:
		var ids := _furniture.keys()
		ids.sort()
		for id: int in ids:
			var furniture: Dictionary = _furniture[id]
			hash_value = _hash_text(hash_value, str([id, _furniture_profiles[id], furniture.cells, furniture.yaw]))
	return "%08x" % hash_value


func _hash_text(hash_value: int, value: String) -> int:
	for character in value.to_utf8_buffer():
		hash_value = ((hash_value ^ character) * 16777619) & 0xffffffff
	return hash_value
