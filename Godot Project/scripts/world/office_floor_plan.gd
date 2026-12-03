extends RefCounted
## Deterministic presentation over the existing floor and its native route spines.

const Layout := preload("res://scripts/world/world_layout.gd")

enum Zone { EXISTING, CORRIDOR, WORKSTATIONS, MEETING, EXECUTIVE, RECEPTION, PRINT,
	PANTRY, ARCHIVE, IT_SERVICE, LARGE_MEETING, STORAGE, SUPPORT_ROUTE, CORE_ACCESS }

const ZONE_NAMES := [
	"Existing floor", "Corridor", "Workstations", "Meeting", "Executive",
	"Reception", "Print", "Pantry", "Archive", "IT service",
	"Large meeting", "Storage", "Service corridor", "Lift core and access",
]

const ROOM_PROFILES := [
	{"zone": Zone.WORKSTATIONS, "route": "ore", "rows": [121, 114, 103, 84, 67],
		"span": Vector2i(2, 1), "floor": 5},
	{"zone": Zone.MEETING, "route": "ore", "rows": [118, 96, 86, 75, 64, 38, 28],
		"span": Vector2i(2, 1), "floor": 6},
	{"zone": Zone.EXECUTIVE, "route": "highland", "rows": [103, 85, 74, 62, 52, 38, 25],
		"span": Vector2i(2, 1), "floor": 5},
	{"zone": Zone.PRINT, "route": "narrow", "rows": [121, 105, 92, 76, 54, 30],
		"span": Vector2i(1, 1), "floor": 4},
	{"zone": Zone.PANTRY, "route": "ore", "rows": [123, 109, 98, 79, 57, 25],
		"span": Vector2i(1, 1), "floor": 4},
	{"zone": Zone.ARCHIVE, "route": "ore", "rows": [111, 93, 72, 62, 50, 33, 18],
		"span": Vector2i(2, 1), "floor": 5},
	{"zone": Zone.IT_SERVICE, "route": "highland", "rows": [119, 97, 83, 69, 56, 42, 20],
		"span": Vector2i(1, 1), "floor": 4},
]

# Match rooms to the naturally available obstacles and floor pockets in each band.
const ORGANIZED_PROFILES := [
	{"zone": Zone.EXECUTIVE, "route": "highland", "rows": [38, 29, 35, 26, 21, 44, 49],
		"span": Vector2i(2, 2), "floor": 5, "grade": 3, "chairs": 1, "limit": 2},
	{"zone": Zone.LARGE_MEETING, "route": "ore", "rows": [75, 64, 86, 60, 70, 78, 48, 53],
		"span": Vector2i(3, 2), "floor": 9, "grade": 2, "chairs": 2, "limit": 2},
	{"zone": Zone.MEETING, "route": "ore", "rows": [67, 77, 58, 81, 56, 48, 72, 90, 63],
		"span": Vector2i(2, 2), "floor": 5, "grade": 2, "chairs": 1, "limit": 3},
	{"zone": Zone.WORKSTATIONS, "route": "ore", "rows": [113, 108, 103, 96, 89, 119, 116, 111],
		"span": Vector2i(3, 2), "floor": 5, "grade": 1, "chairs": 1, "limit": 4},
	{"zone": Zone.IT_SERVICE, "route": "highland", "rows": [97, 83, 69, 56, 42, 20, 105, 48],
		"span": Vector2i(2, 2), "floor": 4, "limit": 3},
	{"zone": Zone.ARCHIVE, "route": "ore", "rows": [111, 93, 72, 62, 50, 33, 18, 98],
		"span": Vector2i(2, 2), "floor": 4, "limit": 3},
	{"zone": Zone.STORAGE, "route": "ore", "rows": [119, 97, 83, 69, 55, 41, 32, 21],
		"span": Vector2i(2, 2), "floor": 4, "limit": 2},
	{"zone": Zone.PRINT, "route": "narrow", "rows": [105, 121, 92, 76, 54, 30, 113, 99],
		"span": Vector2i(2, 2), "floor": 4, "limit": 3},
	{"zone": Zone.PANTRY, "route": "ore", "rows": [123, 109, 98, 79, 57, 25, 74, 91],
		"span": Vector2i(2, 2), "floor": 4, "limit": 3},
]

# Additional roles reuse the accepted floor materials without changing shaders.
const FLOOR_FINISH_ROLES := {
	Zone.LARGE_MEETING: Zone.MEETING,
	Zone.STORAGE: Zone.ARCHIVE,
	Zone.SUPPORT_ROUTE: Zone.CORRIDOR,
	Zone.CORE_ACCESS: Zone.RECEPTION,
}

var _layout: Layout
var _zones := PackedByteArray()
var _facings := PackedByteArray()
var _route_columns: Dictionary = {}
var _rooms: Array[Dictionary] = []
var _placements: Array[Dictionary] = []
var _protected := PackedByteArray()
var _organized := false


func _init(layout: Layout, saved_plan: Dictionary = {}, protection := PackedByteArray()) -> void:
	_layout = layout
	_organized = layout.recipe_version >= Layout.OFFICE_ROOM_RECIPE_VERSION
	var prepared_plan := layout.office_room_plan() if saved_plan.is_empty() and _organized else saved_plan
	if not prepared_plan.is_empty():
		_zones = prepared_plan.zones
		_facings = prepared_plan.facings
		_rooms = prepared_plan.rooms
		_placements = prepared_plan.placements
		return
	_protected = protection
	_zones.resize(Layout.SIZE)
	_zones.fill(Zone.EXISTING)
	_facings.resize(Layout.SIZE)
	_facings.fill(0)
	_mark_corridors()
	_mark_station(Layout.START, Vector2i(2, 1), "Arrival reception")
	_mark_station(Layout.NORTH_STATION, Vector2i(3, 1), "North Station",
		Zone.CORE_ACCESS if _organized else Zone.RECEPTION)
	for profile: Dictionary in ORGANIZED_PROFILES if _organized else ROOM_PROFILES:
		var accepted := 0
		for row: int in profile.rows:
			if _find_room(profile, row):
				accepted += 1
				if accepted >= int(profile.get("limit", profile.rows.size())):
					break
		if _organized and profile.zone == Zone.EXECUTIVE and accepted == 0:
			_find_executive_frontage(profile)
	if _organized:
		_mark_service_routes()


func make_texture() -> ImageTexture:
	var finishes := _zones
	if _organized:
		finishes = _zones.duplicate()
		for id in finishes.size():
			if finishes[id] >= Zone.LARGE_MEETING:
				finishes[id] = FLOOR_FINISH_ROLES[finishes[id]]
	var zones := Image.create_from_data(Layout.WIDTH, Layout.HEIGHT, false, Image.FORMAT_L8, finishes)
	return ImageTexture.create_from_image(zones)


func zone_at(cell: Vector2i) -> int:
	return _zones[Layout.index(cell)] if Layout.inside(cell) else Zone.EXISTING


func zone_name_at(cell: Vector2i) -> String:
	return ZONE_NAMES[zone_at(cell)]


func entrance_facing_at(cell: Vector2i) -> Vector2i:
	if not Layout.inside(cell):
		return Vector2i.ZERO
	var index := int(_facings[Layout.index(cell)]) - 1
	return Layout.DIRECTIONS[index] if index >= 0 else Vector2i.ZERO


func room_summary() -> Array[Dictionary]:
	return _rooms.duplicate(true)


func prepared() -> Dictionary:
	var result := {"zones": _zones, "facings": _facings, "rooms": _rooms, "placements": _placements}
	result.make_read_only()
	return result


func _mark_corridors() -> void:
	for key in ["narrow", "ore", "highland"]:
		var row_columns := PackedInt32Array()
		row_columns.resize(Layout.HEIGHT)
		row_columns.fill(-1)
		for cell: Vector2i in _layout.routes.get(key, []):
			if not Layout.inside(cell):
				continue
			if row_columns[cell.y] == -1:
				row_columns[cell.y] = cell.x
			var id := Layout.index(cell)
			if _layout.kind[id] in [Layout.Terrain.GROUND, Layout.Terrain.SOIL]:
				_zones[id] = Zone.CORRIDOR
		_route_columns[key] = row_columns
	for id: int in Layout.SIZE:
		if _layout.kind[id] == Layout.Terrain.GROUND and _layout.slopes[id] != Layout.Slope.FLAT:
			_zones[id] = Zone.CORRIDOR


func _mark_station(center: Vector2i, span: Vector2i, label: String, role := Zone.RECEPTION) -> void:
	var room := _survey(center, span, true)
	if not room.floors.is_empty():
		_paint(room, role, label)


func _find_room(profile: Dictionary, row: int) -> bool:
	var cols: PackedInt32Array = _route_columns[profile.route]
	var best := {}
	var best_score := -INF
	var first_side := -1 if ((_layout.seed_effective + row) & 1) == 0 else 1
	for dz: int in [0, -1, 1, -2, 2]:
		var at := row + dz
		var col := cols[at]
		if col < 0:
			continue
		for side: int in [first_side, -first_side]:
			for distance: int in [2, 3, 4, 5]:
				var anchor := Vector2i(col + side * distance, at)
				var room := _survey(anchor, profile.span, false)
				if room.floors.size() < int(profile.floor) or not _has_room_corner(room.floors):
					continue
				if room.direction == Vector2i.ZERO:
					continue
				var score: float = float(room.floors.size() * 8 + room.fringe.size() - distance - absi(dz) * 2)
				if _organized:
					var capacity := _composition_score(profile, room)
					if capacity < 0:
						continue
					score += capacity
				if score > best_score:
					best = room
					best_score = score
	if not best.is_empty():
		_paint(best, profile.zone, ZONE_NAMES[profile.zone])
		return true
	return false


func _composition_score(profile: Dictionary, room: Dictionary) -> int:
	var target_grade := int(profile.get("grade", 0))
	var slots := {}
	var structural := 0
	for cell: Vector2i in room.fringe:
		var id := Layout.index(cell)
		if cell.x < Layout.CORE_MIN_COL or cell.x > Layout.CORE_MAX_COL or cell.y <= 1 or cell.y >= Layout.HEIGHT - 2 \
				or (not _protected.is_empty() and _protected[id] != 0):
			continue
		if _layout.kind[id] == Layout.Terrain.ROCK:
			structural += 1
		elif _layout.grade[id] <= 3 and (target_grade == 0 or _layout.grade[id] == target_grade):
			slots[cell] = true
	if target_grade == 0:
		return mini(12, slots.size() + structural * 3) if not slots.is_empty() else -1
	if slots.size() < 2 + int(profile.chairs):
		return -1
	var pairs := 0
	for cell: Vector2i in slots:
		for along: Vector2i in [Vector2i.RIGHT, Vector2i.DOWN]:
			if not slots.has(cell + along):
				continue
			var flank := Vector2i(along.y, along.x)
			if cell + flank in room.floors or cell - flank in room.floors \
					or cell + along + flank in room.floors or cell + along - flank in room.floors:
				pairs += 1
	return mini(30, pairs * 6 + slots.size()) if pairs > 0 else -1


func _find_executive_frontage(profile: Dictionary) -> void:
	# Some highland spines have no level approach to a full-width desk.
	var alternate := profile.duplicate()
	alternate.span = Vector2i(3, 2)
	alternate.floor = 4
	for route in ["ore", "narrow", "highland"]:
		alternate.route = route
		for row in range(18, 45 + (_layout.tier - 1) * 8, 2):
			if _find_room(alternate, row):
				return


func _mark_service_routes() -> void:
	var main := {}
	for cell: Vector2i in _layout.routes.get("narrow", []):
		main[cell] = true
	for key in ["ore", "highland"]:
		for cell: Vector2i in _layout.routes.get(key, []):
			var id := Layout.index(cell)
			if _zones[id] == Zone.CORRIDOR and not main.has(cell):
				_zones[id] = Zone.SUPPORT_ROUTE
	for id in Layout.SIZE:
		if _layout.kind[id] != Layout.Terrain.ROCK or _zones[id] != Zone.EXISTING:
			continue
		var cell := Layout.coordinate(id)
		if cell.x == 0 or cell.x == Layout.WIDTH - 1 or cell.y == 0 or cell.y == Layout.HEIGHT - 1:
			_zones[id] = Zone.CORE_ACCESS


func _survey(center: Vector2i, span: Vector2i, allow_corridor: bool) -> Dictionary:
	var floors: Array[Vector2i] = []
	var fringe: Array[Vector2i] = []
	var exits: Array[Vector2i] = []
	var result := {"anchor": center, "floors": floors, "fringe": fringe,
		"entrance": Layout.INVALID, "direction": Vector2i.ZERO, "exits": exits}
	if not Layout.inside(center):
		return result
	var level := int(_layout.level[Layout.index(center)])
	var patch := Rect2i(center - span, span * 2 + Vector2i.ONE)
	if not _is_floor(center, level) or not _can_paint(center, allow_corridor):
		return result
	floors.append(center)
	var visited := {center: true}
	var cursor := 0
	var best_entry := INF
	while cursor < floors.size():
		var here := floors[cursor]
		cursor += 1
		for direction: Vector2i in Layout.DIRECTIONS:
			var there := here + direction
			if not Layout.inside(there) or visited.has(there):
				continue
			var id := Layout.index(there)
			if _is_floor(there, level):
				if patch.has_point(there) and _can_paint(there, allow_corridor):
					floors.append(there)
					visited[there] = true
				else:
					if _organized and there not in exits:
						exits.append(there)
					var entry_distance := float(center.distance_squared_to(there))
					if zone_at(there) != Zone.CORRIDOR:
						entry_distance += 20.0
					if entry_distance < best_entry:
						best_entry = entry_distance
						result.entrance = there
						result.direction = direction
			elif patch.has_point(there) and (_layout.kind[id] == Layout.Terrain.SOIL \
						or (_organized and _layout.kind[id] == Layout.Terrain.ROCK)) \
					and _layout.level[id] == level and _layout.slopes[id] == Layout.Slope.FLAT \
					and _can_paint(there, allow_corridor):
				fringe.append(there)
				visited[there] = true
	return result


func _can_paint(cell: Vector2i, allow_corridor: bool) -> bool:
	var zone := zone_at(cell)
	return zone == Zone.EXISTING or (allow_corridor and zone == Zone.CORRIDOR)


func _is_floor(cell: Vector2i, level: int) -> bool:
	if not Layout.inside(cell):
		return false
	var id := Layout.index(cell)
	return _layout.kind[id] == Layout.Terrain.GROUND and _layout.level[id] == level \
		and _layout.slopes[id] == Layout.Slope.FLAT


func _has_room_corner(floors: Array[Vector2i]) -> bool:
	for cell in floors:
		if cell + Vector2i.RIGHT in floors and cell + Vector2i.DOWN in floors \
				and cell + Vector2i(1, 1) in floors:
			return true
	return false


func _paint(room: Dictionary, zone: int, label: String) -> void:
	if _organized:
		room.zone = zone
		_placements.append(room)
	var facing := Layout.DIRECTIONS.find(room.direction) + 1
	for group: Array in [room.floors, room.fringe]:
		for cell: Vector2i in group:
			var id := Layout.index(cell)
			_zones[id] = zone
			_facings[id] = facing
	var summary := {"zone": zone, "name": label, "anchor": room.anchor, "entrance": room.entrance,
		"floor_tiles": room.floors.size(), "furniture_tiles": room.fringe.size()}
	if _organized:
		summary["floor_exits"] = room.exits.duplicate()
	_rooms.append(summary)
