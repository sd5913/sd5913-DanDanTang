extends RefCounted
## Recipe 6 ranks furniture on legal terrain slots using the existing room frontages.

const Furniture := preload("res://scripts/world/office_furniture_rules.gd")

enum Zone { EXISTING, CORRIDOR, WORKSTATIONS, MEETING, EXECUTIVE, RECEPTION, PRINT,
	PANTRY, ARCHIVE, IT_SERVICE, LARGE_MEETING, STORAGE, SUPPORT, CORE }

# Vector2i stores the required terrain grade and the maximum desks per room.
const DESK_GROUPS := {
	Zone.WORKSTATIONS: Vector2i(1, 2),
	Zone.MEETING: Vector2i(2, 1),
	Zone.LARGE_MEETING: Vector2i(2, 3),
	Zone.EXECUTIVE: Vector2i(3, 1),
	Zone.RECEPTION: Vector2i(1, 1),
	Zone.PRINT: Vector2i(1, 1),
	Zone.PANTRY: Vector2i(1, 1),
}
const STORAGE_ROOMS := [Zone.ARCHIVE, Zone.IT_SERVICE, Zone.STORAGE, Zone.SUPPORT, Zone.CORE]


class Placement:
	var layout
	var protected: PackedByteArray
	var zones: PackedByteArray
	var it_frontage := PackedByteArray()
	var width: int
	var core_min: int
	var core_max: int
	var height: int
	var ground: int
	var rock: int
	var flat: int
	var directions: Array

	func _init(world_layout, room_zones: PackedByteArray, protected_slots: PackedByteArray) -> void:
		layout = world_layout
		zones = room_zones
		protected = protected_slots
		# Read the native bounds and terrain codes without loading WorldLayout here.
		var constants: Dictionary = layout.get_script().get_script_constant_map()
		width = constants.WIDTH
		height = constants.HEIGHT
		core_min = constants.CORE_MIN_COL
		core_max = constants.CORE_MAX_COL
		ground = constants.Terrain.GROUND
		rock = constants.Terrain.ROCK
		flat = constants.Slope.FLAT
		directions = constants.DIRECTIONS
		it_frontage.resize(width * height)

	func index(cell: Vector2i) -> int:
		return cell.y * width + cell.x

	func mark_it_frontage(cells: Array[Vector2i]) -> void:
		for cell: Vector2i in cells:
			for direction: Vector2i in directions:
				var adjacent := cell + direction
				if adjacent.x >= core_min and adjacent.x <= core_max and adjacent.y >= 2 and adjacent.y < height - 2:
					it_frontage[index(adjacent)] = 1

	func can_backfill_meeting(cell: Vector2i, grade: int) -> bool:
		return grade != 2 or it_frontage[index(cell)] == 0

	func soil_slot(cell: Vector2i, zone: int, grade: int) -> bool:
		if not layout._office_soil_slot(cell, protected):
			return false
		var id := index(cell)
		return zones[id] == zone and int(layout.grade[id]) == grade

	func rock_slot(cell: Vector2i) -> bool:
		if cell.x < core_min or cell.x > core_max or cell.y < 2 or cell.y >= height - 2:
			return false
		var id := index(cell)
		return protected[id] == 0 and layout.furniture_id_at(id) < 0 \
			and layout.kind[id] == rock and layout.slopes[id] == flat

	func open_floor(cell: Vector2i, side: Vector2i) -> bool:
		var floor_id := index(cell + side)
		return layout.kind[floor_id] == ground and layout.slopes[floor_id] == flat \
			and layout.level[floor_id] == layout.level[index(cell)]

	func room_side(cell: Vector2i, floors: Dictionary) -> Vector2i:
		for side: Vector2i in directions:
			if floors.has(cell + side) and open_floor(cell, side):
				return side
		return Vector2i.ZERO

	func add_desk(cell: Vector2i, next: Vector2i, grade: int) -> void:
		var yaw := 0.0 if next.x != cell.x else PI * 0.5
		layout._add_furniture(cell, next, Furniture.Profile.DESK_1 + grade - 1, yaw)

	func add_cabinet(cell: Vector2i, side: Vector2i) -> void:
		var pattern: int = layout._office_pattern(index(cell))
		layout._add_furniture(cell, cell, Furniture.Profile.CABINET_1 + (pattern & 1),
			layout._office_yaw(side))


static func populate(layout, rooms: Array[Dictionary], room_zones: PackedByteArray,
		protected: PackedByteArray, single_desks: bool = false) -> void:
	var placement := Placement.new(layout, room_zones, protected)
	for room: Dictionary in rooms:
		if single_desks and room.zone not in STORAGE_ROOMS:
			continue
		if room.zone == Zone.IT_SERVICE:
			placement.mark_it_frontage(room.floors)
			placement.mark_it_frontage(room.fringe)
		_populate_room(placement, room)
	if not single_desks:
		_populate_unassigned(placement)


static func _populate_room(placement: Placement, room: Dictionary) -> void:
	var zone: int = room.zone
	var floors := {}
	for cell: Vector2i in room.floors:
		floors[cell] = true
	if zone in STORAGE_ROOMS:
		_populate_storage(placement, room, floors)
		return
	if not DESK_GROUPS.has(zone):
		return
	var group: Vector2i = DESK_GROUPS[zone]
	var frontage := {}
	for cell: Vector2i in room.fringe:
		if placement.soil_slot(cell, zone, group.x):
			var side := placement.room_side(cell, floors)
			if side != Vector2i.ZERO:
				frontage[cell] = side
	var seats := _place_room_desks(placement, room, floors, frontage, zone, group)
	if zone == Zone.PRINT:
		return
	# Secondary seating stays spaced and uses the same open room floor.
	for cell: Vector2i in frontage:
		if seats >= maxi(2, group.y):
			break
		if placement.soil_slot(cell, zone, group.x):
			placement.layout._add_office_chair(cell, frontage[cell])
			seats += 1


static func _place_room_desks(placement: Placement, room: Dictionary, floors: Dictionary,
		frontage: Dictionary, zone: int, group: Vector2i) -> int:
	var fringe := {}
	for cell: Vector2i in room.fringe:
		fringe[cell] = true
	var choices: Array[Dictionary] = []
	for cell: Vector2i in frontage:
		for side: Vector2i in placement.directions:
			if not floors.has(cell + side) or not placement.open_floor(cell, side):
				continue
			var axis := Vector2i.RIGHT if side.x == 0 else Vector2i.DOWN
			var next := cell + axis
			if not fringe.has(next) or not placement.soil_slot(next, zone, group.x) \
					or placement.layout.level[placement.index(next)] != placement.layout.level[placement.index(cell)]:
				continue
			var two_sided := floors.has(next + side) and placement.open_floor(next, side)
			var seating := 0
			for seat: Vector2i in [cell - axis, next + axis, cell - side, next - side]:
				seating += int(frontage.has(seat))
			var score: int = 32 * int(two_sided) + 24 * seating - cell.distance_squared_to(room.anchor)
			var rank := placement.index(cell) * 4 + placement.directions.find(side)
			choices.append({"cell": cell, "next": next, "side": side, "score": score, "rank": rank})
	choices.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return a.score > b.score if a.score != b.score else a.rank < b.rank)
	var desks := 0
	var seats := 0
	for choice: Dictionary in choices:
		if desks >= group.y:
			break
		if placement.soil_slot(choice.cell, zone, group.x) and placement.soil_slot(choice.next, zone, group.x):
			placement.add_desk(choice.cell, choice.next, group.x)
			desks += 1
			if zone != Zone.PRINT and _place_desk_seat(placement, choice, frontage, zone, group.x):
				seats += 1
	return seats


static func _place_desk_seat(placement: Placement, desk: Dictionary, frontage: Dictionary, zone: int,
		grade: int) -> bool:
	var anchor: Vector2i = desk.cell
	var next: Vector2i = desk.next
	var side: Vector2i = desk.side
	var axis := next - anchor
	var seats: Array[Vector2i] = [anchor - axis, next + axis, anchor - side, next - side]
	var towards: Array[Vector2i] = [axis, -axis, side, side]
	for i in seats.size():
		var seat := seats[i]
		if not placement.soil_slot(seat, zone, grade) \
				or placement.layout.level[placement.index(seat)] != placement.layout.level[placement.index(anchor)]:
			continue
		var opens_to_floor := frontage.has(seat)
		if zone == Zone.EXISTING:
			opens_to_floor = placement.can_backfill_meeting(seat, grade) \
				and placement.layout._furniture_open_side(seat) != Vector2i.ZERO
		if opens_to_floor:
			placement.layout._add_office_chair(seat, towards[i])
			return true
	return false


static func _populate_storage(placement: Placement, room: Dictionary, floors: Dictionary) -> void:
	var placed := 0
	for cell: Vector2i in room.fringe:
		if not placement.rock_slot(cell) or placement.zones[placement.index(cell)] != room.zone:
			continue
		var side := placement.room_side(cell, floors)
		if side != Vector2i.ZERO:
			placement.add_cabinet(cell, side)
			placed += 1
			if placed >= 4:
				return


static func _populate_unassigned(placement: Placement) -> void:
	var layout = placement.layout
	var desks: Array[Dictionary] = []
	# Retain the sparse legacy style away from surveyed rooms, with an extra
	# chance for full two-cell frontage. Never borrow a slot from a corridor or room.
	for z in range(2, placement.height - 2):
		for x in range(placement.core_min, placement.core_max + 1):
			var cell := Vector2i(x, z)
			var id := placement.index(cell)
			var grade: int = layout.grade[id]
			var pattern: int = layout._office_pattern(id)
			if (pattern % 4 != 0 and pattern % 8 != 6) or not placement.soil_slot(cell, Zone.EXISTING, grade):
				continue
			var side: Vector2i = layout._furniture_open_side(cell)
			if side == Vector2i.ZERO:
				continue
			var next := cell + (Vector2i.RIGHT if side.x == 0 else Vector2i.DOWN)
			if not placement.soil_slot(next, Zone.EXISTING, grade) or layout.level[placement.index(next)] != layout.level[id]:
				continue
			if not placement.can_backfill_meeting(cell, grade) or not placement.can_backfill_meeting(next, grade):
				continue
			if pattern % 4 == 0 or placement.open_floor(next, side):
				placement.add_desk(cell, next, grade)
				desks.append({"cell": cell, "next": next, "side": side})
	for desk: Dictionary in desks:
		_place_desk_seat(placement, desk, {}, Zone.EXISTING, layout.grade[placement.index(desk.cell)])
	for z in range(2, placement.height - 2):
		for x in range(placement.core_min, placement.core_max + 1):
			var cell := Vector2i(x, z)
			var id := placement.index(cell)
			if placement.zones[id] != Zone.EXISTING or layout._office_pattern(id) % 4 != 1:
				continue
			var side: Vector2i = layout._furniture_open_side(cell)
			if side == Vector2i.ZERO:
				continue
			if placement.soil_slot(cell, Zone.EXISTING, layout.grade[id]) \
					and placement.can_backfill_meeting(cell, layout.grade[id]):
				layout._add_office_chair(cell, side)
			elif placement.rock_slot(cell):
				placement.add_cabinet(cell, side)
