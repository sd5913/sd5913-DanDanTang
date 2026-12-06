extends RefCounted

const Content := preload("res://scripts/progression/progression_content.gd")

const PACK_SIZE := Vector2i(6, 5)
const BASE_PACK_SIZE := Vector2i(3, 3)
const WAREHOUSE_SIZE := Vector2i(6, 6)
const PACK_LIMIT := 18


static func dimensions(item: Dictionary, rotated: bool = false) -> Vector2i:
	var footprint := Vector2i.ONE
	match String(item.get("kind", "")):
		"tower", "weapon":
			footprint = Vector2i(1, 2)
		"base":
			footprint = Vector2i(2, 2)
		"blueprint", "element", "weapon_part":
			match int(item.get("rarity", 1)):
				2: footprint = Vector2i(1, 2)
				3: footprint = Vector2i(2, 2)
	return Vector2i(footprint.y, footprint.x) if rotated else footprint


static func cell_of(item: Dictionary) -> Vector2i:
	var coordinates: Array = item.get("grid", [])
	if coordinates.size() != 2:
		return Vector2i(-1, -1)
	return Vector2i(int(coordinates[0]), int(coordinates[1]))


static func pack_cells(items: Dictionary, without_capacity: String = "") -> Dictionary:
	var cells := _rectangle(BASE_PACK_SIZE)
	var pending: Array[Vector2i] = []
	for value: Variant in items.values():
		var item: Dictionary = value
		if item.location == "capacity" and item.id != without_capacity:
			pending.append(cell_of(item))
	# Only the connected component attached to the original 3×3 is usable.
	while not pending.is_empty():
		var changed := false
		for index: int in range(pending.size() - 1, -1, -1):
			var cell := pending[index]
			if _adjacent_to(cells, cell):
				cells[cell] = true
				pending.remove_at(index)
				changed = true
		if not changed:
			break
	return cells


static func can_expand(items: Dictionary, location: Vector2i) -> bool:
	return expansion_targets(pack_cells(items)).has(location)


static func expansion_targets(active: Dictionary) -> Array[Vector2i]:
	if active.is_empty() or active.size() >= PACK_LIMIT:
		return []
	var filled := BASE_PACK_SIZE
	while filled != PACK_SIZE:
		var missing: Array[Vector2i] = []
		var advance := Vector2i.ZERO
		if filled.x < PACK_SIZE.x:
			var column := _missing_strip(active, Vector2i(filled.x, 0), Vector2i.DOWN, filled.y)
			advance.x = int(column.is_empty())
			missing.append_array(column)
		if filled.y < PACK_SIZE.y:
			var row := _missing_strip(active, Vector2i(0, filled.y), Vector2i.RIGHT, filled.x)
			advance.y = int(row.is_empty())
			missing.append_array(row)
		if advance == Vector2i.ZERO:
			return missing
		# Two completed edges share a corner before either edge can advance again.
		if advance == Vector2i.ONE and not active.has(filled):
			return [filled]
		filled += advance
	return []


static func _missing_strip(active: Dictionary, start: Vector2i, step: Vector2i, length: int) -> Array[Vector2i]:
	var missing: Array[Vector2i] = []
	for index: int in length:
		var cell := start + index * step
		if not active.has(cell):
			missing.append(cell)
	return missing


static func can_remove_expansion(items: Dictionary, id: String) -> bool:
	var remaining := pack_cells(items, id)
	if remaining.size() != pack_cells(items).size() - 1:
		return false
	for value: Variant in items.values():
		var item: Dictionary = value
		if item.location == "bag" and not _fits(
			remaining, {}, cell_of(item), dimensions(item, bool(item.get("rotated", false)))
		):
			return false
	return true


static func occupied(items: Dictionary, location: String, ignore: String = "") -> Dictionary:
	var cells := {}
	for value: Variant in items.values():
		var item: Dictionary = value
		if item.location != location or item.id == ignore:
			continue
		var origin := cell_of(item)
		var footprint := dimensions(item, bool(item.get("rotated", false)))
		for y: int in range(footprint.y):
			for x: int in range(footprint.x):
				cells[origin + Vector2i(x, y)] = item.id
	return cells


static func can_place(items: Dictionary, location: String, item: Dictionary, origin: Vector2i, rotated: bool) -> bool:
	var cells := pack_cells(items) if location == "bag" else _rectangle(WAREHOUSE_SIZE)
	var used := occupied(items, location, item.id)
	if location == "bag" and cells.has(origin) and used.has(origin) and _can_stack(item, items[used[origin]]):
		return true
	return _fits(cells, used, origin, dimensions(item, rotated))


static func stack_members(items: Dictionary, item: Dictionary) -> Array[Dictionary]:
	var members: Array[Dictionary] = [item]
	if item.location == "bag" and Content.CONSUMABLES.has(item.content_id):
		var origin := cell_of(item)
		for other: Dictionary in items.values():
			if other.id != item.id and other.location == "bag" and cell_of(other) == origin and _can_stack(item, other):
				members.append(other)
	return members


static func _can_stack(item: Dictionary, other: Dictionary) -> bool:
	return item.content_id == other.content_id and Content.CONSUMABLES.has(item.content_id) \
		and dimensions(item) == Vector2i.ONE and dimensions(other) == Vector2i.ONE


static func first_fit(items: Dictionary, location: String, item: Dictionary, without_capacity: String = "") -> Dictionary:
	var bounds := PACK_SIZE if location == "bag" else WAREHOUSE_SIZE
	var cells := pack_cells(items, without_capacity) if location == "bag" else _rectangle(bounds)
	var used := occupied(items, location, item.id)
	if location == "bag" and Content.CONSUMABLES.has(item.content_id):
		for cell: Vector2i in used:
			if cells.has(cell) and _can_stack(item, items[used[cell]]):
				return {"grid": [cell.x, cell.y], "rotated": false}
	var orientations: Array[bool] = [bool(item.get("rotated", false))]
	if dimensions(item).x != dimensions(item).y:
		orientations.append(not orientations[0])
	for rotated: bool in orientations:
		var footprint := dimensions(item, rotated)
		for y: int in range(bounds.y):
			for x: int in range(bounds.x):
				var cell := Vector2i(x, y)
				if _fits(cells, used, cell, footprint):
					return {"grid": [x, y], "rotated": rotated}
	return {}


static func place(item: Dictionary, location: String, placement: Dictionary) -> void:
	item.location = location
	item.grid = placement.grid
	item.rotated = placement.rotated
	item.position = []
	item.erase("container_id")


static func move_to(item: Dictionary, location: String, position: Array = []) -> void:
	item.location = location
	item.position = position.duplicate()
	item.erase("grid")
	item.erase("container_id")


static func valid_layout(items: Dictionary, location: String) -> bool:
	for value: Variant in items.values():
		var item: Dictionary = value
		if item.location == location and not can_place(
			items, location, item, cell_of(item), bool(item.get("rotated", false))
		):
			return false
	return true


static func _adjacent_to(cells: Dictionary, location: Vector2i) -> bool:
	for offset: Vector2i in [Vector2i.LEFT, Vector2i.RIGHT, Vector2i.UP, Vector2i.DOWN]:
		if cells.has(location + offset):
			return true
	return false


static func _rectangle(bounds: Vector2i) -> Dictionary:
	var cells := {}
	for y: int in range(bounds.y):
		for x: int in range(bounds.x):
			cells[Vector2i(x, y)] = true
	return cells


static func _fits(cells: Dictionary, used: Dictionary, origin: Vector2i, footprint: Vector2i) -> bool:
	for y: int in range(footprint.y):
		for x: int in range(footprint.x):
			var cell := origin + Vector2i(x, y)
			if not cells.has(cell) or used.has(cell):
				return false
	return true
