extends RefCounted
## Deterministic presentation over the existing floor and its native route spines.

const Layout := preload("res://scripts/world/world_layout.gd")

enum Zone { EXISTING, CORRIDOR, WORKSTATIONS, MEETING, EXECUTIVE, RECEPTION, PRINT,
	PANTRY, ARCHIVE, IT_SERVICE }

const ZONE_NAMES := [
	"Existing floor", "Corridor", "Workstations", "Meeting", "Executive",
	"Reception", "Print", "Pantry", "Archive", "IT service",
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

var _layout: Layout
var _zones := PackedByteArray()
var _facings := PackedByteArray()
var _route_columns: Dictionary = {}
var _rooms: Array[Dictionary] = []


func _init(layout: Layout) -> void:
	_layout = layout
	_zones.resize(Layout.SIZE)
	_zones.fill(Zone.EXISTING)
	_facings.resize(Layout.SIZE)
	_facings.fill(0)
	_mark_corridors()
	_mark_station(Layout.START, Vector2i(2, 1), "Arrival reception")
	_mark_station(Layout.NORTH_STATION, Vector2i(3, 1), "North Station")
	for profile: Dictionary in ROOM_PROFILES:
		for row: int in profile.rows:
			_find_room(profile, row)


func make_texture() -> ImageTexture:
	var zones := Image.create_from_data(Layout.WIDTH, Layout.HEIGHT, false, Image.FORMAT_L8, _zones)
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


func _mark_station(center: Vector2i, span: Vector2i, label: String) -> void:
	var room := _survey(center, span, true)
	if not room.floors.is_empty():
		_paint(room, Zone.RECEPTION, label)


func _find_room(profile: Dictionary, row: int) -> void:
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
				if score > best_score:
					best = room
					best_score = score
	if not best.is_empty():
		_paint(best, profile.zone, ZONE_NAMES[profile.zone])


func _survey(center: Vector2i, span: Vector2i, allow_corridor: bool) -> Dictionary:
	var floors: Array[Vector2i] = []
	var fringe: Array[Vector2i] = []
	var result := {"anchor": center, "floors": floors, "fringe": fringe,
		"entrance": Layout.INVALID, "direction": Vector2i.ZERO}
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
					var entry_distance := float(center.distance_squared_to(there))
					if zone_at(there) != Zone.CORRIDOR:
						entry_distance += 20.0
					if entry_distance < best_entry:
						best_entry = entry_distance
						result.entrance = there
						result.direction = direction
			elif patch.has_point(there) and _layout.kind[id] == Layout.Terrain.SOIL \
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
	var facing := Layout.DIRECTIONS.find(room.direction) + 1
	for group: Array in [room.floors, room.fringe]:
		for cell: Vector2i in group:
			var id := Layout.index(cell)
			_zones[id] = zone
			_facings[id] = facing
	_rooms.append({"zone": zone, "name": label, "anchor": room.anchor, "entrance": room.entrance,
		"floor_tiles": room.floors.size(), "furniture_tiles": room.fringe.size()})
