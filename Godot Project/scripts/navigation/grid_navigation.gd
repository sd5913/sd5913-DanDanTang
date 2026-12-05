extends RefCounted
## Shared reverse distance fields with time-sliced repairs to changed edges.
const MAX_FIELDS := 18
const WORK_SLICE := 28
const REQUEST_TIMEOUT := 100
const COST_EPSILON := 0.000001
const STEP_PENDING := -1

const GROUND := 0
const SOIL := 1

class DistanceField:
	var goal: int
	var dig_dps: float
	var travel_time: float
	var last_used: int
	var last_slice: int
	var distance := PackedFloat64Array()
	var rhs := PackedFloat64Array()
	var steps := PackedInt32Array()
	var heap := PackedInt32Array()
	var heap_slots := PackedInt32Array()
	var heap_keys := PackedFloat64Array()
	var requests: Dictionary = {}
	var dirty: Dictionary = {}

	func _init(goal_id: int, digging_rate: float, movement_speed: float, size: int) -> void:
		distance.resize(size)
		rhs.resize(size)
		steps.resize(size)
		heap_slots.resize(size)
		heap_keys.resize(size)
		distance.fill(INF)
		rhs.fill(INF)
		steps.fill(-1)
		heap_slots.fill(-1)
		heap_keys.fill(INF)
		if goal_id >= 0:
			start(goal_id, digging_rate, movement_speed)

	func start(goal_id: int, digging_rate: float, movement_speed: float) -> void:
		goal = goal_id
		dig_dps = digging_rate
		travel_time = 1.0 / movement_speed
		rhs[goal] = 0.0
		set_open(goal, 0.0)

	func set_open(id: int, value: float) -> void:
		var old := heap_keys[id]
		if old == value:
			return
		var slot := heap_slots[id]
		heap_keys[id] = value
		if value == INF:
			remove(slot)
		elif slot < 0:
			heap_slots[id] = heap.size()
			heap.append(id)
			sift_up(heap.size() - 1)
		elif value < old:
			sift_up(slot)
		else:
			sift_down(slot)

	func remove(slot: int) -> void:
		var removed := heap[slot]
		var last := heap[heap.size() - 1]
		heap.resize(heap.size() - 1)
		heap_slots[removed] = -1
		heap_keys[removed] = INF
		if slot < heap.size():
			heap[slot] = last
			heap_slots[last] = slot
			if slot > 0 and precedes(slot, (slot - 1) >> 1):
				sift_up(slot)
			else:
				sift_down(slot)

	func sift_up(slot: int) -> void:
		var id := heap[slot]
		var value := heap_keys[id]
		while slot > 0:
			var parent := (slot - 1) >> 1
			var parent_id := heap[parent]
			var parent_value := heap_keys[parent_id]
			if parent_value < value or (parent_value == value and parent_id < id):
				break
			heap[slot] = parent_id
			heap_slots[parent_id] = slot
			slot = parent
		heap[slot] = id
		heap_slots[id] = slot

	func sift_down(slot: int) -> void:
		var id := heap[slot]
		var value := heap_keys[id]
		var size := heap.size()
		while slot * 2 + 1 < size:
			var left := slot * 2 + 1
			var right := left + 1
			var child := right if right < size and precedes(right, left) else left
			var child_id := heap[child]
			var child_value := heap_keys[child_id]
			if value < child_value or (value == child_value and id < child_id):
				break
			heap[slot] = child_id
			heap_slots[child_id] = slot
			slot = child
		heap[slot] = id
		heap_slots[id] = slot

	func precedes(a: int, b: int) -> bool:
		var lhs := heap[a]
		var rhs_id := heap[b]
		return heap_keys[lhs] < heap_keys[rhs_id] or (heap_keys[lhs] == heap_keys[rhs_id] and lhs < rhs_id)

	func is_ready(id: int) -> bool:
		if not dirty.is_empty() or (distance[id] != rhs[id] and not is_equal_approx(distance[id], rhs[id])):
			return false
		return heap.is_empty() or heap_keys[heap[0]] >= distance[id] - COST_EPSILON


var _edges := PackedInt32Array()
var _reciprocal := PackedByteArray()
var _kind := PackedByteArray()
var _soil := PackedFloat64Array()
var _blocked := PackedByteArray()
var _furniture_ids := PackedInt32Array()
var _fields: Dictionary = {}
var _spares: Array[DistanceField] = []
var _active: Dictionary = {}
var _serial := 0
var _tick := 0
var _turn := 0


func configure(edges: PackedInt32Array, kinds: PackedByteArray, soil: PackedFloat64Array,
		furniture_ids := PackedInt32Array()) -> void:
	_edges = edges.duplicate()
	_reciprocal.resize(kinds.size())
	_reciprocal.fill(1)
	for id: int in kinds.size():
		for direction: int in 4:
			var other := edges[id * 4 + direction]
			if other >= 0 and edges[other * 4 + ((direction + 2) % 4)] != id:
				_reciprocal[id] = 0
				break
	_kind = kinds.duplicate()
	_soil = soil.duplicate()
	_furniture_ids = furniture_ids
	_blocked.resize(kinds.size())
	_blocked.fill(0)
	_fields.clear()
	_spares.clear()
	_active.clear()
	_serial = 0
	_tick = 0
	_turn = 0


func reserve_fields(amount: int) -> void:
	# Reserve empty buffers while the map is being built. Actual path requests
	# still select their own destination and receive the ordinary work budget.
	while _spares.size() + _fields.size() < mini(amount, MAX_FIELDS):
		_spares.append(DistanceField.new(-1, 0.0, 1.0, _kind.size()))


func change_cell(id: int, terrain: int, hp: float, blocked: bool) -> void:
	var movement_changed := _kind[id] != terrain or _blocked[id] != int(blocked)
	var hp_changed := _soil[id] != hp
	if not movement_changed and not hp_changed:
		return
	_kind[id] = terrain
	_soil[id] = hp
	_blocked[id] = int(blocked)
	for field: DistanceField in _fields.values():
		if not movement_changed and field.dig_dps <= 0.0:
			continue
		if touches_frontier(field, id):
			field.dirty[id] = true


func change_link(first: int, second: int, direction: int, first_to_second: bool, second_to_first: bool) -> void:
	_edges[first * 4 + direction] = second if first_to_second else -1
	_edges[second * 4 + (direction + 2) % 4] = first if second_to_first else -1
	for field: DistanceField in _fields.values():
		# Dirty both ends even when a disconnected side has never been reached.
		field.dirty[first] = true
		field.dirty[second] = true


func touches_frontier(field: DistanceField, id: int) -> bool:
	# Expansion into an untouched area already reads the latest cell costs.
	if field.distance[id] != INF or field.rhs[id] != INF:
		return true
	for direction in 4:
		var neighbor := _edges[id * 4 + direction]
		if neighbor >= 0 and field.distance[neighbor] != INF:
			return true
	return false


func next_step(from: int, goal: int, dig_dps: float, speed: float, report_pending: bool = false) -> int:
	if from == goal or _kind[goal] > SOIL or (_kind[goal] == SOIL and dig_dps <= 0.0):
		return from
	for dir in 4:
		if _edges[from * 4 + dir] == goal:
			return goal

	var digging_rate := maxi(0, roundi(dig_dps * 1000.0))
	# Without excavation every edge has the same weight regardless of movement speed.
	var movement_rate := 1000 if digging_rate == 0 else maxi(50, roundi(speed * 1000.0))
	var key := Vector3i(goal, digging_rate, movement_rate)
	var field: DistanceField = _fields.get(key)
	if field == null:
		if _fields.size() >= MAX_FIELDS:
			_evict_oldest()
		if _spares.is_empty():
			field = DistanceField.new(goal, key.y * 0.001, key.z * 0.001, _kind.size())
		else:
			field = _spares.pop_back()
			field.start(goal, key.y * 0.001, key.z * 0.001)
		_fields[key] = field
	_serial += 1
	field.last_used = _serial
	if not field.is_ready(from):
		field.requests[from] = _tick
		_active[key] = true
		return STEP_PENDING if report_pending else from
	var step := field.steps[from]
	return step if step >= 0 else from


func has_pending_work() -> bool:
	return not _active.is_empty()


func tick(budget: int) -> int:
	_tick += 1
	var keys := _active.keys()
	if keys.is_empty():
		return 0
	var performed := 0
	var starting_index := _turn % keys.size()
	var offset := 0
	while offset < keys.size() and performed < budget:
		# Each field has its own heap, distances and requests. Only the geometry
		# is shared, and a simulation tick keeps it fixed until all jobs return.
		var remaining := budget - performed
		var count := mini(keys.size() - offset, floori(float(remaining) / WORK_SLICE))
		if count >= 3:
			var jobs := PackedInt64Array()
			var fields: Array[DistanceField] = []
			for j: int in count:
				var key: Vector3i = keys[(starting_index + offset + j) % keys.size()]
				var field: DistanceField = _fields[key]
				fields.append(field)
				if j + 1 < count:
					jobs.append(WorkerThreadPool.add_task(_work_slice.bind(field), true))
				else:
					_work_slice(field)
			for job: int in jobs:
				WorkerThreadPool.wait_for_task_completion(job)
			for j: int in count:
				var key: Vector3i = keys[(starting_index + offset + j) % keys.size()]
				performed += fields[j].last_slice
				if fields[j].requests.is_empty(): _active.erase(key)
			offset += count
			_turn += count
		else:
			var key: Vector3i = keys[(starting_index + offset) % keys.size()]
			var field: DistanceField = _fields[key]
			performed += _work(field, mini(remaining, WORK_SLICE))
			if field.requests.is_empty(): _active.erase(key)
			offset += 1
			_turn += 1
	return performed


func _work_slice(field: DistanceField) -> void:
	field.last_slice = _work(field, WORK_SLICE)


func _work(field: DistanceField, quota: int) -> int:
	var count := 0
	for changed: int in field.dirty.keys():
		if count >= quota:
			break
		_update(field, changed)
		_update_neighbors(field, changed)
		field.dirty.erase(changed)
		count += 1

	_remove_ready_requests(field)
	while count < quota and not field.requests.is_empty() and not field.heap.is_empty():
		var id := field.heap[0]
		field.remove(0)
		if field.distance[id] > field.rhs[id]:
			field.distance[id] = field.rhs[id]
			if field.dirty.is_empty():
				_relax_neighbors(field, id)
			else:
				_update_neighbors(field, id)
		else:
			field.distance[id] = INF
			_update(field, id)
			_update_neighbors(field, id)
		count += 1
	_remove_ready_requests(field)
	return count


func _remove_ready_requests(field: DistanceField) -> void:
	for id: int in field.requests.keys():
		if _tick - int(field.requests[id]) > REQUEST_TIMEOUT or field.is_ready(id):
			field.requests.erase(id)


func _entry_cost(field: DistanceField, id: int, from: int = -1) -> float:
	if _blocked[id] and field.goal != id:
		return INF
	match _kind[id]:
		GROUND:
			return field.travel_time
		SOIL:
			if field.dig_dps > 0.0:
				if (from >= 0 and not _furniture_ids.is_empty() and _furniture_ids[id] >= 0
						and _furniture_ids[id] == _furniture_ids[from]):
					return field.travel_time
				return field.travel_time + _soil[id] / field.dig_dps
	return INF


func _update(field: DistanceField, id: int) -> void:
	if id != field.goal:
		var cost := INF
		var chosen := -1
		var edge_base := id * 4
		var distances := field.distance
		if field.dig_dps <= 0.0:
			# Ground-only fields have a uniform step cost.
			if _blocked[id] == 0 and _kind[id] == GROUND:
				for dir in 4:
					var neighbor := _edges[edge_base + dir]
					if neighbor >= 0 and distances[neighbor] < cost:
						if _kind[neighbor] == GROUND and (_blocked[neighbor] == 0 or neighbor == field.goal):
							cost = distances[neighbor]
							chosen = neighbor
			cost += field.travel_time
		elif _entry_cost(field, id) != INF:
			var chosen_cost := INF
			for dir in 4:
				var neighbor := _edges[edge_base + dir]
				if neighbor >= 0 and distances[neighbor] != INF:
					var candidate := distances[neighbor] + _entry_cost(field, neighbor, id)
					cost = minf(cost, candidate)
					if candidate < chosen_cost - COST_EPSILON:
						chosen_cost = candidate
						chosen = neighbor
		field.rhs[id] = cost
		field.steps[id] = chosen
	var distance := field.distance[id]
	var lookahead := field.rhs[id]
	var consistent := distance == lookahead or is_equal_approx(distance, lookahead)
	field.set_open(id, INF if consistent else minf(distance, lookahead))


# Only this predecessor became cheaper. A strictly better route can be
# installed directly. Recheck ties in the original directional order.
func _relax_neighbors(field: DistanceField, id: int) -> void:
	var edge_cost := _entry_cost(field, id)
	if edge_cost == INF:
		return
	var offer := field.distance[id] + edge_cost
	var entity_id := _furniture_ids[id] if _kind[id] == SOIL and not _furniture_ids.is_empty() else -1
	for direction: int in 4:
		var neighbor := _edges[id * 4 + direction]
		if neighbor < 0:
			continue
		# One-way geometry can leave an earlier outgoing edge without a
		# reciprocal notification. Re-evaluate all edges on that boundary.
		if not _reciprocal[neighbor] or _edges[neighbor * 4 + ((direction + 2) % 4)] != id:
			_update(field, neighbor)
			continue
		if neighbor == field.goal or _blocked[neighbor] != 0:
			continue
		var kind := _kind[neighbor]
		if kind > SOIL or (field.dig_dps <= 0.0 and kind != GROUND):
			continue
		var candidate := offer
		if entity_id >= 0 and _furniture_ids[neighbor] == entity_id:
			candidate = field.distance[id] + field.travel_time
		var current := field.rhs[neighbor]
		if candidate == current and field.dig_dps <= 0.0:
			var selected := field.steps[neighbor]
			if selected != id:
				var first := neighbor * 4
				var incoming := (direction + 2) % 4
				var existing := 0
				while existing < incoming and _edges[first + existing] != selected:
					existing += 1
				if existing == incoming:
					field.steps[neighbor] = id
			continue
		if candidate > current + COST_EPSILON:
			continue
		if candidate >= current - 2.0 * COST_EPSILON:
			_update(field, neighbor)
			continue
		field.rhs[neighbor] = candidate
		field.steps[neighbor] = id
		var distance := field.distance[neighbor]
		var consistent := distance == candidate or is_equal_approx(distance, candidate)
		field.set_open(neighbor, INF if consistent else minf(distance, candidate))


func _update_neighbors(field: DistanceField, id: int) -> void:
	for dir in 4:
		var neighbor := _edges[id * 4 + dir]
		if neighbor >= 0:
			_update(field, neighbor)


func _evict_oldest() -> void:
	var oldest := -1
	var evicted := Vector3i.ZERO
	for key: Vector3i in _fields:
		var field: DistanceField = _fields[key]
		if oldest < 0 or field.last_used < oldest:
			oldest = field.last_used
			evicted = key
	_fields.erase(evicted)
	_active.erase(evicted)
