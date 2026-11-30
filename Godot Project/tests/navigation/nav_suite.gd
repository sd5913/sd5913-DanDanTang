extends SceneTree

const Nav := preload("res://scripts/navigation/grid_navigation.gd")
const WIDTH := 7
const HEIGHT := 12
const ORIGIN := WIDTH + 1
const GAP := ORIGIN + 1
const GOAL := WIDTH + 5
const WALL_POCKET := 10 * WIDTH + 3

var checked := 0
var failed := 0


func _initialize() -> void:
	call_deferred("run")


func run() -> void:
	var nav := Nav.new()
	var kinds := PackedByteArray()
	kinds.resize(WIDTH * HEIGHT)
	var soil := PackedFloat64Array()
	soil.resize(kinds.size())
	kinds[GAP] = Nav.SOIL
	soil[GAP] = 100.0
	nav.configure(grid_edges(), kinds, soil)

	check(arrive(nav, ORIGIN, GOAL, 1.0, 1.0) == 1, "equal detours use the original direction order")
	soil[GAP] = 0.125
	nav.change_cell(GAP, Nav.SOIL, soil[GAP], false)
	check(nav.next_step(ORIGIN, GOAL, 1.0, 1.0) == ORIGIN, "a local cost change invalidates the cached step")
	check(arrive(nav, ORIGIN, GOAL, 1.0, 1.0) == GAP, "repairs compare against terrain before the owner changed it")
	check(arrive(nav, ORIGIN, GOAL, 0.0, 1.0) == 1, "ordinary movers still avoid low-HP soil")
	check(nav.next_step(ORIGIN, GOAL, 0.0, 8.0) == 1, "ordinary movers share a warmed distance field across speeds")
	nav.change_cell(WALL_POCKET, Nav.GROUND, 0.0, true)
	check(nav.next_step(ORIGIN, GOAL, 0.0, 1.0) == 1, "a change outside the used frontier leaves the warmed path available")
	var detour := arrive(nav, WALL_POCKET - 1, WALL_POCKET + 1, 0.0, 1.0)
	check(detour != WALL_POCKET - 1 and detour != WALL_POCKET,
		"an untouched area uses the latest obstacle state when it expands")

	kinds[GAP] = Nav.GROUND
	soil[GAP] = 0.0
	nav.change_cell(GAP, kinds[GAP], soil[GAP], false)
	check(arrive(nav, ORIGIN, GOAL, 0.0, 1.0) == GAP, "ordinary movers use newly excavated terrain")
	nav.change_cell(GAP, Nav.GROUND, 0.0, true)
	check(arrive(nav, ORIGIN, GOAL, 0.0, 1.0) == 1, "closing a wall repairs the chosen path")
	check(nav.next_step(ORIGIN, GAP, 0.0, 1.0) == GAP, "a blocked wall is still an adjacent destination for contact")
	nav.change_cell(GAP, Nav.GROUND, 0.0, false)
	check(arrive(nav, ORIGIN, GOAL, 0.0, 1.0) == GAP, "an opened wall restores the direct path")
	check_one_way_frontier()
	print("NAVIGATION_CHECKS ", checked, " failures=", failed)
	quit(0 if failed == 0 else 1)


func check_one_way_frontier() -> void:
	var edges := grid_edges()
	var cell := WIDTH + 1
	var west := cell - 1
	var north := cell - WIDTH
	edges[north * 4 + 2] = -1
	var kinds := PackedByteArray()
	kinds.resize(WIDTH * HEIGHT)
	var soil := PackedFloat64Array()
	soil.resize(kinds.size())
	var nav := Nav.new()
	nav.configure(edges, kinds, soil)
	var field := Nav.DistanceField.new(GOAL, 0.0, 1.0, kinds.size())
	# The north leg already offers a shorter route. The one-way edge means
	# its earlier expansion could not notify this cell.
	field.distance[north] = 1.0
	field.distance[west] = 5.0
	field.rhs[cell] = 9.0
	nav._relax_neighbors(field, west)
	check(field.rhs[cell] == 2.0 and field.steps[cell] == north,
		"a later repair on a one-way boundary sees earlier unannounced improvements")


func grid_edges() -> PackedInt32Array:
	var edges := PackedInt32Array()
	edges.resize(WIDTH * HEIGHT * 4)
	edges.fill(-1)
	for row: int in HEIGHT:
		for col: int in WIDTH:
			var index := (row * WIDTH + col) * 4
			if row > 0: edges[index] = (row - 1) * WIDTH + col
			if col < WIDTH - 1: edges[index + 1] = row * WIDTH + col + 1
			if row < HEIGHT - 1: edges[index + 2] = (row + 1) * WIDTH + col
			if col > 0: edges[index + 3] = row * WIDTH + col - 1
	return edges


func arrive(nav: Nav, start: int, goal: int, dig: float, speed: float) -> int:
	for attempt: int in range(80):
		var step := nav.next_step(start, goal, dig, speed)
		if step != start:
			return step
		if nav.tick(4) > 4:
			check(false, "a repair exceeded its work budget")
			break
	return start


func check(condition: bool, label: String) -> void:
	checked += 1
	if not condition:
		failed += 1
		printerr("FAIL ", label)
