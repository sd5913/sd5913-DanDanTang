extends RefCounted

const VERSION := 2
const INPUT_PERIOD_TICKS := 6
const REACTION_TICKS := 18
const RING := [Vector2i(-2, 0), Vector2i(-1, -1), Vector2i(0, -2), Vector2i(1, -1),
	Vector2i(2, 0), Vector2i(1, 1), Vector2i(0, 2), Vector2i(-1, 1)]
const DIRECTIONS := [Vector2i.UP, Vector2i.RIGHT, Vector2i.LEFT, Vector2i.DOWN]
const NO_CELL := Vector2i(-1, -1)

var name: String
var variant: String
var visits: Dictionary = {}
var last_cell := NO_CELL
var start := NO_CELL
var ring_origin := NO_CELL
var ring_index := 0
var ring_laps := 0
var combat_started := -1
var camp_bursts := 0
var retreat_until := -1
var built: Dictionary = {}
var recovered := 0
var recovery_wait_until := 0
var first_build_tick := -1
var last_building_gone := -1
var opened_shortcut := false
var first_soil_target := NO_CELL
var first_enemy_id := ""
var first_encounter := NO_CELL
var separated_since := -1
var separated_for := 0
var reacquired := false
var dodge_commands := 0
var prepared := false
var budget_ready := false


func _init(strategy: String, treatment: String) -> void:
	name = strategy
	variant = treatment


func decide(view: Dictionary) -> Dictionary:
	var at: Vector2i = view.cell
	if start == NO_CELL:
		start = at
	if at != last_cell:
		visits[at] = int(visits.get(at, 0)) + 1
		last_cell = at
	var tree := paths(view.cells, at)
	var route := explore(view, tree)
	var output := {"move": route, "aim": Vector3.INF, "focus": "", "action": {}, "phase": "scout"}
	var target := choose_enemy(view, name in ["S4", "S5", "S6"])
	if not target.is_empty():
		output.aim = target.aim + target.velocity * (float(REACTION_TICKS) * 0.01)
		output.focus = target.id

	if name == "S2":
		return attack_camp(view, tree, output, target)
	if name == "S3":
		return circle(view, tree, output, target)
	if name == "S4":
		return use_cover(view, tree, output, target)
	if name == "S5":
		return fortify(view, tree, output, target)
	if name == "S6":
		return disengage(view, tree, output, target)
	if target.is_empty():
		var ore := find_ore(view, tree, false, false)
		if not ore.is_empty() and (int(view.tick) % 270 < 118 or route == NO_CELL):
			mine(view, output, ore)
	return output


func paths(cells: Dictionary, origin: Vector2i) -> Dictionary:
	var tree := {origin: {"first": origin, "distance": 0}}
	var queue: Array[Vector2i] = [origin]
	var head := 0
	while head < queue.size() and head < 420:
		var parent := queue[head]
		head += 1
		var row: Dictionary = cells.get(parent, {})
		for next: Vector2i in row.get("edges", []):
			if tree.has(next) or cells.get(next, {}).get("kind", "") != "ground" or cells[next].get("occupied", false):
				continue
			tree[next] = {"first": next if parent == origin else tree[parent].first, "distance": int(tree[parent].distance) + 1}
			queue.append(next)
	return tree


func explore(view: Dictionary, tree: Dictionary) -> Vector2i:
	var best := -INF
	var aim_cell := NO_CELL
	var at: Vector2i = view.cell
	var north_weight := 0.31 if name != "S2" else 0.04
	for cell: Vector2i in tree:
		if at == cell:
			continue
		var distance: int = tree[cell].distance
		var edges: Array = view.cells[cell].get("edges", [])
		var unknown := 0
		for direction: Vector2i in DIRECTIONS:
			if not view.cells.has(cell + direction):
				unknown += 1
		var score := float(unknown) * .90 - float(distance) * .37 - float(visits.get(cell, 0)) * 2.2
		score += float(at.y - cell.y) * north_weight + float(edges.size()) * 0.14
		if name == "S2" and view.camp.is_empty():
			# Sweep both sides of the known southern approaches. The first side is
			# fixed, and the other side gets the next time slice on every seed.
			var direction := 1.0 if int(view.tick / 520.0) % 2 == 0 else -1.0
			score += float(cell.x - at.x) * direction * 1.17
			score -= absf(float(start.y - cell.y)) * .39
		if score > best:
			best = score
			aim_cell = tree[cell].first
	return aim_cell


func choose_enemy(view: Dictionary, ranged_priority: bool) -> Dictionary:
	var best := INF
	var choice: Dictionary = {}
	for enemy: Dictionary in view.enemies:
		var distance := planar(view.position, enemy.position)
		if distance < .36:
			continue
		if ranged_priority and enemy.kind == "ranged":
			distance -= 1.35
		if not line_clear(view.cells, view.position, enemy.position):
			distance += 4.0
		if distance < best:
			best = distance
			choice = enemy
	return choice


func attack_camp(view: Dictionary, tree: Dictionary, out: Dictionary, enemy: Dictionary) -> Dictionary:
	var camp: Dictionary = view.camp
	if not camp.is_empty() and view.tick < retreat_until:
		out.phase = "retreat"
		var danger: Vector3 = enemy.get("position", camp.position)
		out.move = escape_cell(view, tree, danger, true)
		return out
	if not camp.is_empty() and camp.get("visible", false) and not camp.get("destroyed", false):
		if combat_started < 0:
			combat_started = view.tick
			camp_bursts += 1
		if int(view.tick) - combat_started >= 228 or (not enemy.is_empty() and planar(enemy.position, view.position) < 1.65):
			retreat_until = view.tick + 120
			combat_started = -1
		if enemy.is_empty() or planar(enemy.position, view.position) > 1.25:
			out.aim = camp.aim
			out.focus = "camp"
		out.move = NO_CELL
		out.phase = "shoot-camp"
		return out
	if not camp.is_empty() and not camp.get("destroyed", false):
		out.move = closest_route(view, tree, camp.position)
		out.phase = "reapproach-camp"
	elif not enemy.is_empty() and planar(view.position, enemy.position) < 1.85:
		out.move = escape_cell(view, tree, enemy.position, true)
		out.phase = "avoid-scout"
	if out.move == NO_CELL:
		var ore := find_ore(view, tree, false, false)
		if not ore.is_empty():
			mine(view, out, ore)
	return out


func circle(view: Dictionary, tree: Dictionary, out: Dictionary, enemy: Dictionary) -> Dictionary:
	budget_ready = budget_ready or view.gold >= 10
	if not variant.is_empty() and not budget_ready and ring_origin == NO_CELL:
		var ore := find_ore(view, tree, true, false)
		if not ore.is_empty():
			mine(view, out, ore)
			return out
	if variant == "C" and ring_origin == NO_CELL and built.size() < 2:
		if buy(view, out, "tower" if not built.has("tower") else "wall", enemy):
			return out
	if prepared and variant == "C" and built.size() == 2:
		out.move = escape_cell(view, tree, enemy.position, true) if not enemy.is_empty() else NO_CELL
		out.phase = "fortified"
		return out
	if ring_origin == NO_CELL:
		if view.enemies.size() >= 3 and can_circle(view):
			ring_origin = view.cell
			combat_started = view.tick
			out.phase = "start-fixed-ring"
		elif prepared:
			out.move = NO_CELL
			return out
		else:
			return out
	var point: Vector2i = ring_origin + RING[ring_index]
	if planar(view.position, floor_point(point)) < 0.27:
		ring_index = (ring_index + 1) % RING.size()
		if ring_index == 0:
			ring_laps += 1
		point = ring_origin + RING[ring_index]
	out.move = point
	out.phase = "fixed-ring"
	return out


func can_circle(view: Dictionary) -> bool:
	var center: Vector2i = view.cell
	for delta: Vector2i in RING:
		var cell: Vector2i = center + delta
		if view.cells.get(cell, {}).get("kind", "") != "ground" or view.cells[cell].get("occupied", false):
			return false
	var level: float = view.cells[center].floor.y
	for z in range(-1, 2):
		for x in range(-1, 2):
			var row: Dictionary = view.cells.get(center + Vector2i(x, z), {})
			if row.get("kind", "") != "ground" or row.get("occupied", false) or absf(row.floor.y - level) > 0.05:
				return false
	return true


func use_cover(view: Dictionary, tree: Dictionary, out: Dictionary, enemy: Dictionary) -> Dictionary:
	if enemy.is_empty():
		return out
	var density: bool = view.enemies.size() >= 3
	if combat_started < 0 and density:
		combat_started = view.tick
	if combat_started < 0 and planar(view.position, enemy.position) > 2.2:
		return out
	out.move = escape_cell(view, tree, enemy.position, bool(enemy.windup))
	out.phase = "cover" if enemy.windup else "turn-and-fire"
	if enemy.windup and out.move != NO_CELL:
		dodge_commands += 1
	return out


func fortify(view: Dictionary, tree: Dictionary, out: Dictionary, enemy: Dictionary) -> Dictionary:
	if int(view.tick) < recovery_wait_until:
		out.move = NO_CELL
		out.aim = Vector3.INF
		out.phase = "finish-recovery"
		return out
	if built.size() < 2 and view.gold >= 5:
		if buy(view, out, "tower" if not built.has("tower") else "wall", enemy):
			return out
	if built.size() < 2 and (enemy.is_empty() or planar(view.position, enemy.position) > 2.25):
		var ore := find_ore(view, tree, true, false)
		if not ore.is_empty():
			mine(view, out, ore)
			return out
	if built.size() >= 2 and not opened_shortcut:
		var opening := find_ore(view, tree, false, true)
		if not opening.is_empty() and (enemy.is_empty() or planar(view.position, enemy.position) > 1.25):
			first_soil_target = opening.cell
			mine(view, out, opening)
			out.phase = "open-shortcut"
			return out
	if built.size() >= 2 and view.tick > first_build_tick + 2000:
		for kind: String in built:
			var cell: Vector2i = built[kind]
			var visible: Dictionary = view.cells.get(cell, {})
			if visible.get("building", "") != kind:
				continue
			if visible.get("recover_here", false):
				out.action = {"name": "recover", "cell": cell}
				out.move = NO_CELL
				out.aim = Vector3.INF
				out.phase = "recover"
				return out
			out.move = closest_route(view, tree, floor_point(cell))
			out.phase = "transfer"
			return out
		if recovered >= 2:
			if last_building_gone < 0:
				last_building_gone = view.tick
			out.phase = "scout-after-recovery"
			return out
	if not enemy.is_empty():
		return use_cover(view, tree, out, enemy)
	if built.has("wall"):
		out.move = closest_route(view, tree, floor_point(built.wall))
		out.phase = "hold-wall"
	return out


func buy(view: Dictionary, out: Dictionary, kind: String, enemy: Dictionary) -> bool:
	var best := -INF
	var choice := NO_CELL
	for cell: Vector2i in view.buildable:
		if not kind in view.buildable[cell] or cell == view.cell:
			continue
		var slot: Dictionary = view.cells[cell]
		var score := -float(slot.edges.size()) * (0.65 if kind == "wall" else 0.0)
		score -= planar(view.position, slot.floor) * .25
		if not enemy.is_empty():
			var toward := (Vector2(enemy.position.x, enemy.position.z) - Vector2(view.position.x, view.position.z)).normalized()
			var offset := (Vector2(slot.floor.x, slot.floor.z) - Vector2(view.position.x, view.position.z)).normalized()
			score += offset.dot(toward) * .65
		if score > best:
			choice = cell
			best = score
	if choice == NO_CELL:
		return false
	out.action = {"name": "build_" + kind, "cell": choice}
	out.phase = "pay-for-" + kind
	return true


func on_action(action: Dictionary, result: Dictionary, tick: int) -> void:
	if not result.get("ok", false):
		return
	var command: String = action.name
	if command.begins_with("build_"):
		built[command.trim_prefix("build_")] = action.cell
		if first_build_tick < 0:
			first_build_tick = tick
	elif command == "recover":
		recovered += 1
		recovery_wait_until = tick + 55


func disengage(view: Dictionary, tree: Dictionary, out: Dictionary, enemy: Dictionary) -> Dictionary:
	if first_enemy_id.is_empty():
		if not enemy.is_empty():
			first_enemy_id = enemy.id
			first_encounter = view.cell
			combat_started = view.tick
		return out
	var prior: Dictionary = {}
	for body: Dictionary in view.enemies:
		if body.id == first_enemy_id:
			prior = body
			break
	if separated_for < 1050:
		if prior.is_empty():
			if separated_since < 0:
				separated_since = view.tick
			separated_for = maxi(separated_for, view.tick - separated_since)
			if separated_for < 450:
				out.move = escape_cell(view, tree, floor_point(first_encounter), true)
			else:
				out.move = NO_CELL
		else:
			separated_since = -1
			out.move = escape_cell(view, tree, prior.position, true)
		out.aim = Vector3.INF
		out.phase = "disengage"
		return out
	if not prior.is_empty():
		reacquired = true
	else:
		out.move = closest_route(view, tree, floor_point(first_encounter))
	out.phase = "reacquire"
	return out


func escape_cell(view: Dictionary, tree: Dictionary, danger: Vector3, favor_cover: bool) -> Vector2i:
	var best := -INF
	var option := NO_CELL
	for cell: Vector2i in tree:
		if cell == view.cell:
			continue
		var point: Vector3 = view.cells[cell].floor
		var score := planar(point, danger) - float(tree[cell].distance) * .45
		if favor_cover and not line_clear(view.cells, point, danger):
			score += 2.35
		if score > best:
			best = score
			option = tree[cell].first
	return option


func closest_route(view: Dictionary, tree: Dictionary, goal: Vector3) -> Vector2i:
	var best := planar(floor_point(view.cell), goal)
	var option := NO_CELL
	for cell: Vector2i in tree:
		var distance := planar(floor_point(cell), goal) + float(tree[cell].distance) * 0.04
		if distance < best:
			best = distance
			option = tree[cell].first
	return option


func find_ore(view: Dictionary, tree: Dictionary, cheap: bool, shortcut: bool) -> Dictionary:
	var best := INF
	var option: Dictionary = {}
	for cell: Vector2i in view.visible:
		var row: Dictionary = view.cells[cell]
		if row.kind != "soil" or row.occupied or (cheap and row.hp > 5.0):
			continue
		var opens := false
		for direction: Vector2i in [Vector2i.RIGHT, Vector2i.UP]:
			if view.cells.get(cell + direction, {}).get("kind", "") == "ground" and view.cells.get(cell - direction, {}).get("kind", "") == "ground":
				opens = true
		if shortcut and not opens:
			continue
		var best_path := 5.0
		var step := NO_CELL
		for side: Vector2i in DIRECTIONS:
			if tree.has(cell + side) and float(tree[cell + side].distance) < best_path:
				best_path = tree[cell + side].distance
				step = tree[cell + side].first
		if step == NO_CELL:
			continue
		var score := best_path + float(row.hp) * .15 + planar(view.position, row.top) * .15
		if score < best:
			best = score
			option = {"cell": cell, "point": row.top, "step": step, "opens": opens}
	return option


func mine(view: Dictionary, out: Dictionary, ore: Dictionary) -> void:
	out.move = ore.step if ore.step != view.cell else NO_CELL
	out.aim = ore.point
	out.focus = "soil"
	out.phase = "mine"


func line_clear(cells: Dictionary, a: Vector3, b: Vector3) -> bool:
	var count := maxi(1, ceili(planar(a, b) / 0.35))
	for i in range(1, count):
		var point := a.lerp(b, float(i) / count)
		var cell := Vector2i(floori(point.x), floori(point.z))
		var row: Dictionary = cells.get(cell, {})
		if row.get("kind", "") in ["rock", "soil"] or row.get("building", "") == "wall":
			return false
	return true


func floor_point(cell: Vector2i) -> Vector3:
	return Vector3(float(cell.x) + .5, 0.0, float(cell.y) + .5)


func planar(a: Vector3, b: Vector3) -> float:
	return Vector2(a.x - b.x, a.z - b.z).length()
