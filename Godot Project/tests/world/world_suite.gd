extends SceneTree
## Run with Godot --headless --path <project> --script res://tests/world/world_suite.gd.
const World = preload("res://scripts/world/world.gd")
const Layout = preload("res://scripts/world/world_layout.gd")
const Nav = preload("res://scripts/navigation/grid_navigation.gd")
const REQUIRED_SEEDS := [12, 38, 515, 60, 0, 1, 7, 19, 21, 57, 71, 91, 102, 145, 267, 416,
	1117, 1217, 1962, 20261129, 20261201, 32811, 55361, 923117, 8732996, 16839828,
	45652916, 86290012, 131415411, 2147483647, 3827483911, 4294967295]
const FIRST_ORE := Vector2i(31, 123)
const SECOND_ORE := Vector2i(32, 121)

var _failures: Array[String] = []
var _checks := 0


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	var start := Time.get_ticks_msec()
	var world := World.new()
	world.render_geometry = false
	root.add_child(world)
	_known_random_vectors()
	_layout_matrix(world)
	_terrain_and_fog(world)
	_local_visibility(world)
	_height_and_rays(world)
	_movement_footprints(world)
	_previous_recipe(world)
	_shared_navigation()
	await _engine_collision()
	world.free()
	for failure in _failures:
		printerr("FAIL: ", failure)
	print("World checks: %d, failures: %d, elapsed: %d ms" % [_checks, _failures.size(), Time.get_ticks_msec() - start])
	quit(1 if not _failures.is_empty() else 0)


func _check(condition: bool, description: String) -> void:
	_checks += 1
	if not condition:
		_failures.append(description)


func _known_random_vectors() -> void:
	# Portability fixture from the checked-in web tests/fixtures/r1-world-v1.json.
	var cases := [
		[0, [1013904223, 1196435762, 3519870697, 2868466484, 1649599747]],
		[12, [1033878523, 1576304926, 154760677, 481308160, 1639270751]],
		[4294967295, [1012239698, 806866057, 579071060, 2709482403, 3082116262]],
	]
	for row in cases:
		var stream := Layout.LegacyRandom.new(row[0])
		for expected: int in row[1]:
			var selected := stream.choose(17)
			_check(stream.state == expected and selected == floori(float(expected) / 4294967296.0 * 17),
				"unsigned LCG state and scaled index %s" % expected)


func _layout_matrix(world: World) -> void:
	var fingerprints: Dictionary = {}
	for tier in range(1, 4):
		for seed: int in REQUIRED_SEEDS:
			world.setup(seed, tier)
			var result := world.layout_validation()
			var tag := "seed %d, tier %d" % [seed, tier]
			_check(result.valid and not result.fallback, tag + " valid original generation: " + str(result))
			_check(result.landings == 4 and result.routes.values().count(true) == 3,
				tag + " all authored routes and landing regions are usable: " + str(result))
			_check(not fingerprints.has(world.layout_fingerprint), tag + " layout fingerprint differs for each case")
			fingerprints[world.layout_fingerprint] = true
			_check(world.soil_hp(FIRST_ORE) == 5.0, tag + " stable five-hit first face")
			_check(world.camp_staging_cells().size() >= 50, tag + " staging has more than 50 open cells")
			var coverage: Dictionary = {}
			for site in world.poi_sites():
				_check(world.is_walkable(site.cell), tag + " POI on lawful surface " + site.id)
				for id: String in site.reward_ids:
					coverage[id] = int(coverage.get(id, 0)) + 1
			for id: String in Layout.FORM_IDS:
				_check(int(coverage.get(id, 0)) >= 4, tag + " finite planned tower sources " + id)
			for name: String in Layout.ELEMENTS:
				_check(int(coverage.get("element." + name, 0)) >= 4 and int(coverage.get("module." + name, 0)) >= 4,
					tag + " finite planned element sources " + name)
			_check(world.red_zones().size() == 3, tag + " three optional red encounters")
			for at in world.landing_candidates(world.spawn_position()):
				var perimeter := world.perimeter_spawn_cells(at, world.center(at), 5.0)
				var open := world.perimeter_spawn_cells(at, world.center(at))
				_check(perimeter.size() == 6 and open.size() == 3, tag + " perimeter approaches for " + str(at))
				for spawn in perimeter:
					_check(world.is_walkable(spawn) and spawn.distance_to(at) > 10.0 and
						(spawn.x <= 6 or spawn.x >= 58), tag + " lawful remote entrance " + str(spawn))
	world.setup(12, 1)
	var initial := world.snapshot()
	world.setup(12, 1)
	_check(initial == world.snapshot(), "fixed seed recreates the generation, sources, and beginning observation set")


func _terrain_and_fog(world: World) -> void:
	world.setup(12, 1)
	var spawn := world.spawn_position()
	var target := world.center(FIRST_ORE)
	_check(world.is_cell_visible(FIRST_ORE) and world.placement_reason(FIRST_ORE, "tower").is_empty(),
		"visible starter soil supports a tower")
	_check(world.placement_reason(FIRST_ORE, "wall") == "needs_ground", "soil does not support a wall")
	_check(not world.can_move(spawn, target), "intact soil blocks continuous movement")
	_check(world.trace_ray(spawn + Vector3.UP * 0.62, target + Vector3.UP * 0.62).cell == FIRST_ORE,
		"first ray hit is solid soil at body height")
	for i in range(1, 5):
		var hit := world.dig(FIRST_ORE, 1.0, "player")
		_check(hit.ok and not hit.destroyed and hit.hp == 5.0 - i and hit.reward == 0, "partial damage hit %d" % i)

	var stored: Dictionary = JSON.parse_string(JSON.stringify(world.snapshot()))
	world.setup(38, 3)
	_check(world.restore(stored), "JSON round trip restored an older map")
	_check(world.soil_hp(FIRST_ORE) == 1.0 and world.is_explored(FIRST_ORE), "HP and explored terrain survived save")
	_check(not world.can_move(spawn, target), "residual HP still blocks movement on resume")
	var last_hit := world.dig(FIRST_ORE, 1.0, "player")
	_check(last_hit.destroyed and last_hit.reward == 2 and world.can_move(spawn, target),
		"fifth hit pays once and reveals existing support floor")
	_check(not world.dig(FIRST_ORE, 2.0, "player").ok, "repeat hit cannot duplicate the soil payment")
	var solid_ore := _find_grade(world, 4)
	var damaged_ore := world.dig(solid_ore, 1.0, "player")
	_check(damaged_ore.ok and damaged_ore.hp == 119.0, "pistol damages grade four soil with no permit")
	var horde_tower := "tower.example"
	world.set_building(SECOND_ORE, horde_tower, false, false, true)
	_check(world.dig(SECOND_ORE, 50.0, "player").reason == "tower_foundation", "player preserves protected foundation")
	_check(world.dig(SECOND_ORE, 50.0, "explosive").reason == "tower_foundation", "explosion preserves protected foundation")
	var cave_in := world.dig(SECOND_ORE, 50.0, "horde")
	_check(cave_in.destroyed and cave_in.reward == 0 and cave_in.building_id == horde_tower and
		cave_in.old_support == "soil" and cave_in.new_support == "ground", "legal horde switches support, preserving building ID")
	_check(world.building_at(SECOND_ORE) == horde_tower and world.is_walkable(SECOND_ORE), "ground tower remains walkable")
	_check(not world.dig(SECOND_ORE, 50.0, "demon").ok, "concurrent break does not duplicate the conversion")
	world.tick_visibility(spawn, 8.0, 1)
	var north := world.north_position()
	var north_cell := world.cell_at(north)
	_check(not world.is_explored(north_cell), "initial fog does not leak north marker")
	world.reveal_area(north, 2.0, 20)
	world.tick_visibility(spawn, 8.0, 5)
	_check(world.is_cell_visible(north_cell), "scout reveal grants current legal visibility")
	world.tick_visibility(spawn, 8.0, 20)
	_check(not world.is_cell_visible(north_cell) and world.is_explored(north_cell), "expired scout only preserves map memory")
	var malformed := world.snapshot()
	malformed.soil = [[0, 10.0]]
	_check(not world.restore(malformed) and world.soil_hp(solid_ore) == 119.0, "bad sparse soil deltas leave active world intact")


func _height_and_rays(world: World) -> void:
	world.setup(12, 1)
	var ramp := _route_cell(world, "highland", 107)
	var below := ramp + Vector2i.DOWN
	var above := ramp + Vector2i.UP
	var lower := world.center(below)
	var upper := world.center(above)
	var middle := world.center(ramp)
	_check(lower.y < middle.y and middle.y < upper.y, "ramp carries interpolated physical Y")
	_check(world.can_move(lower, upper) and world.can_reach_near(lower, ramp), "cumulative ramp slope remains traversable")
	_check(world.is_highland(above) and not world.is_highland(ramp), "level support separated from ramp")
	var cliff := Vector2i(42, 81)
	var cliff_foot := cliff + Vector2i.LEFT
	if world.soil_hp(cliff) > 0.0:
		world.dig(cliff, 1000.0, "player")
	if world.soil_hp(cliff_foot) > 0.0:
		world.dig(cliff_foot, 1000.0, "player")
	_check(not world.can_reach_near(world.center(cliff_foot), cliff) and not world.same_platform(cliff_foot, cliff),
		"side-by-side height gap forbids near interaction and elemental link")
	_check(not world.can_move(world.center(cliff_foot), world.center(cliff)), "cannot step sideways up a cliff")
	var cliff_ray := world.center(cliff_foot) + Vector3.UP * 0.5
	var higher_ray := Vector3(world.center(cliff).x, cliff_ray.y, world.center(cliff).z)
	_check(not world.clear_ray(cliff_ray, higher_ray), "support face, rather than decorative height, stops a lower ray")
	_check(world.clear_ray(cliff_ray + Vector3.UP * 6.0, higher_ray + Vector3.UP * 6.0), "same ray above terrain is clear")

	var wall := Vector2i(35, 119)
	var gate_approach := world.center(wall + Vector2i.LEFT)
	var gate_far := world.center(wall + Vector2i.RIGHT)
	_check(world.can_move(gate_approach,gate_far),"gate fixture has three clear ground cells before construction")
	world.set_building(wall, "wall.test", true, false)
	_check(not world.can_move(gate_approach, gate_far), "closed wall stops a multigrid sweep")
	_check(world.clear_ray(gate_approach + Vector3.UP * 0.62, gate_far + Vector3.UP * 0.62), "same wall does not stop a shot")
	world.set_building(wall, "wall.test", false, false)
	_check(world.can_move(gate_approach, gate_far), "open door restores continuous passage")
	world.set_building(wall, "wall.test", true, true)
	_check(world.trace_ray(gate_approach + Vector3.UP * 0.62, gate_far + Vector3.UP * 0.62).kind == "building",
		"explicitly opaque building has separate ray mask")
	var water := _find_kind(world, "water")
	var lake_mid := world.center(water) + Vector3.UP * 0.6
	_check(not world.is_walkable(water) and world.clear_ray(lake_mid - Vector3.RIGHT * 0.2,
		lake_mid + Vector3.RIGHT * 0.2), "water is opaque to walking and transparent at shot height")
	var ray_top := world.surface_center(FIRST_ORE)
	var point := world.pick_surface(ray_top + Vector3.UP * 4.0, Vector3.DOWN)
	_check(world.cell_at(point) == FIRST_ORE and is_equal_approx(point.y, ray_top.y), "pointer snaps to exact existing soil top")
	_check(not world.pick_surface(Vector3(-15, 6, 2), Vector3.DOWN).is_finite(), "pointer misses outside map")


func _local_visibility(world: World) -> void:
	world.setup(12, 1)
	var spawn := world.spawn_position()
	var north := world.north_position()
	var far_ore := _find_grade(world, 4)
	var remote_base := world.cell_at(north) + Vector2i.RIGHT
	var remote_target := remote_base + Vector2i.RIGHT
	const RADIUS := 6.5
	world.tick_visibility(spawn, RADIUS, 1)
	var revision := world.visibility_revision
	var terrain := world.terrain_revision

	var remote_break := world.dig(far_ore, world.soil_hp(far_ore), "horde")
	var memory_before := world.minimap_snapshot()
	world.set_building(remote_base, "remote.base", true, true)
	world.tick_visibility(spawn, RADIUS, 2)
	_check(remote_break.destroyed and world.terrain_revision == terrain + 2 and world.visibility_revision == revision,
		"remote actual excavation and opaque structure affect terrain but skip unrelated sight")
	_check(memory_before == world.minimap_snapshot(), "remote changes do not expose fog memory")
	world.clear_building(remote_base, "remote.base")
	world.tick_visibility(spawn, RADIUS, 3)
	_check(world.visibility_revision == revision, "removing a remote opaque structure skips unrelated sight")

	var initial_kind: PackedByteArray = world.minimap_snapshot().kind
	var nearby_ore := Layout.index(FIRST_ORE)
	world.dig(FIRST_ORE, 1.0, "player")
	world.tick_visibility(spawn, RADIUS, 4)
	_check(world.visibility_revision == revision and initial_kind[nearby_ore] == Layout.Terrain.SOIL,
		"partial damage changes neither a blocking column nor its observed kind")
	var nearby_break := world.dig(FIRST_ORE, 4.0, "player")
	world.tick_visibility(spawn, RADIUS, 5)
	_check(nearby_break.destroyed and world.visibility_revision == revision + 1 and
		world.is_cell_visible(FIRST_ORE) and world.minimap_snapshot().kind[nearby_ore] == Layout.Terrain.GROUND,
		"destroying observed soil refreshes sight and replaces its minimap memory with ground")

	var near_base := Vector2i(32, 122)
	var local_target := near_base + Vector2i.RIGHT
	_check(world.is_cell_visible(local_target), "local opacity fixture begins with a visible target")
	revision = world.visibility_revision
	world.set_building(near_base, "near.base", true, false)
	world.tick_visibility(spawn, RADIUS, 6)
	_check(world.visibility_revision == revision and world.is_cell_visible(local_target) and not world.is_walkable(near_base),
		"movement-only structure changes leave sight current")
	world.set_building(near_base, "near.base", true, true)
	world.tick_visibility(spawn, RADIUS, 7)
	_check(world.visibility_revision == revision + 1 and not world.is_cell_visible(local_target) and
		world.is_explored(local_target), "opaque base hides its far side and preserves prior memory")
	world.clear_building(near_base, "near.base")
	world.tick_visibility(spawn, RADIUS, 8)
	_check(world.visibility_revision == revision + 2 and world.is_cell_visible(local_target),
		"removing local occlusion reveals the former far side")

	world.reveal_area(north, 3.5, 40)
	world.tick_visibility(spawn, RADIUS, 9)
	revision = world.visibility_revision
	_check(world.is_cell_visible(remote_target), "a live lookout opens its separate sight disk")
	world.set_building(remote_base, "remote.base", true, true)
	world.tick_visibility(spawn, RADIUS, 10)
	_check(world.visibility_revision == revision + 1 and not world.is_cell_visible(remote_target),
		"remote opaque base invalidates a live lookout disk")
	world.clear_building(remote_base, "remote.base")
	world.tick_visibility(spawn, RADIUS, 11)
	_check(world.visibility_revision == revision + 2 and world.is_cell_visible(remote_target),
		"clearing lookout obstruction restores the far side")

	var saved: Dictionary = JSON.parse_string(JSON.stringify(world.snapshot()))
	_check(world.restore(saved), "local invalidation fixture saves a live lookout")
	world.tick_visibility(spawn, RADIUS, 39)
	_check(world.is_cell_visible(remote_target), "restored lookout stays active for its final tick")
	world.tick_visibility(spawn, RADIUS, 40)
	_check(not world.is_cell_visible(remote_target) and world.is_explored(remote_target),
		"restored lookout expires at the original tick and preserves exploration")
	revision = world.visibility_revision
	world.set_building(remote_base, "remote.base", true, true)
	world.tick_visibility(spawn, RADIUS, 41)
	_check(world.visibility_revision == revision, "an expired lookout disk no longer causes invalidation")
	world.tick_visibility(spawn + Vector3.RIGHT * 0.1, RADIUS, 42)
	_check(world.visibility_revision == revision, "subthreshold movement preserves the previous sample")
	var moved := spawn + Vector3.RIGHT * 0.25
	world.tick_visibility(moved, RADIUS, 43)
	_check(world.visibility_revision == revision + 1, "accumulated movement refreshes the player disk")
	_check_sight_matches_rays(world, moved, RADIUS, 44)
	var ramp := _route_cell(world, "highland", 107)
	_check_sight_matches_rays(world, world.center(ramp) + Vector3(0.11, 0.08, -0.08), RADIUS, 45)
	var water := _find_kind(world, "water")
	_check_sight_matches_rays(world, world.center(water + Vector2i.UP), RADIUS, 46)


func _movement_footprints(world: World) -> void:
	world.setup(12, 1)
	var blocker := Vector2i(33, 122)
	var diagonal_soil := Vector2i(32, 123)
	world.dig(diagonal_soil, world.soil_hp(diagonal_soil), "horde")
	var a := world.center(Vector2i(32, 122))
	var b := world.center(Vector2i(33, 123))
	_check(world.can_move(a, b, 0.20) and world.can_move(b, a, 0.20),
		"Two legal routes through a flat four-cell footprint are traversable in both directions")
	world.set_building(blocker, "test.footprint", true)
	_check(not world.can_move(a, b, 0.20) and not world.can_move(b, a, 0.20),
		"A newly closed adjacent door invalidates all touching diagonal footprints")
	_compare_sweeps(world, world.spawn_position(), 91)
	world.set_building(blocker, "test.footprint", false)
	_check(world.can_move(a, b, 0.20) and world.can_move(b, a, 0.20),
		"Reopening the door restores the same swept footprint")
	_compare_sweeps(world, world.spawn_position(), 97)
	world.clear_building(blocker, "test.footprint")
	var ramp := _route_cell(world, "highland", 107)
	_compare_sweeps(world, world.center(ramp), 101)
	_compare_sweeps(world, world.center(Vector2i(42, 81)), 103)


func _compare_sweeps(world: World, anchor: Vector3, seed: int) -> void:
	var random := RandomNumberGenerator.new()
	random.seed = seed
	var radii := [0.0, 0.0828, 0.24, 0.50]
	for i in 256:
		var first := anchor + Vector3(random.randf_range(-3.0, 3.0), 0.0, random.randf_range(-3.0, 3.0))
		var distance := 0.07 if i % 2 == 0 else 1.5
		var next := first + Vector3(random.randf_range(-distance, distance), 0.0, random.randf_range(-distance, distance))
		var radius: float = radii[(i >> 1) % radii.size()]
		var expected := world._move_sweep(first, next)
		for direction: Vector2i in Layout.DIRECTIONS:
			if not expected:
				break
			var offset := Vector3(direction.x, 0.0, direction.y) * radius
			expected = world._move_sweep(first + offset, next + offset)
		_check(world.can_move(first, next, radius) == expected,
			"Cached footprint matches five exact sweeps for sample %d/%d" % [seed, i])


func _check_sight_matches_rays(world: World, origin: Vector3, radius: float, tick: int) -> void:
	world.tick_visibility(origin, radius, tick)
	var eye := origin + Vector3.UP * 0.72
	var observer := Vector2(eye.x, eye.z)
	var around := world.cell_at(origin)
	var extent := ceili(radius) + 1
	for z in range(around.y - extent, around.y + extent + 1):
		for x in range(around.x - extent, around.x + extent + 1):
			var cell := Vector2i(x, z)
			if not world.inside(cell):
				continue
			var expected := false
			if observer.distance_squared_to(Vector2(x + 0.5, z + 0.5)) <= radius * radius:
				var surface := world.surface_center(cell) + Vector3.UP * 0.08
				var trace := world.trace_ray(eye, surface)
				expected = trace.is_empty() or trace.cell == cell
			_check(world.is_cell_visible(cell) == expected,
				"fog matches the shared 3D ray from %s to %s" % [str(around), str(cell)])


func _find_grade(world: World, grade: int) -> Vector2i:
	for y in world.height:
		for x in world.width:
			if world.soil_grade(Vector2i(x, y)) == grade:
				return Vector2i(x, y)
	return Layout.INVALID

func _previous_recipe(world:World) -> void:
	world.setup(12,1)
	var pos:=world.spawn_position()+Vector3.UP*.5
	var camp:=world.camp_position()+Vector3.UP*.5
	_check(not world.clear_ray(pos,camp),"new recipe blocks the firing lane from the insertion point")
	var original:Dictionary=world.snapshot()
	original.recipe_version=1
	original.fingerprint="86313fa5"
	original.fog=[]
	_check(World.validate_snapshot(original,true) and world.restore(original),"first native recipe restores with its original seed-12 fingerprint")
	_check(world.clear_ray(pos,camp) and int(world.snapshot().recipe_version)==1,"resaving the earlier layout retains its geometry and recipe")


func _find_kind(world: World, kind: String) -> Vector2i:
	for y in world.height:
		for x in world.width:
			if world.cell_kind(Vector2i(x, y)) == kind:
				return Vector2i(x, y)
	return Layout.INVALID


func _route_cell(world: World, route: String, row: int) -> Vector2i:
	for at: Vector2i in world.route_cells()[route]:
		if at.y == row:
			return at
	return Layout.INVALID


func _shared_navigation() -> void:
	var width := 5
	var height := 3
	var kinds := PackedByteArray()
	kinds.resize(width * height)
	var soil := PackedFloat64Array()
	soil.resize(width * height)
	var edges := PackedInt32Array()
	edges.resize(width * height * 4)
	edges.fill(-1)
	for y in height:
		for x in width:
			for direction in 4:
				var next: Vector2i = Vector2i(x, y) + Layout.DIRECTIONS[direction]
				if next.x >= 0 and next.y >= 0 and next.x < width and next.y < height:
					edges[(y * width + x) * 4 + direction] = next.y * width + next.x
	soil[7] = 100.0
	kinds[7] = Layout.Terrain.SOIL
	var nav := Nav.new()
	nav.configure(edges, kinds, soil)
	_check(nav.next_step(6, 9, 1.0, 1.0) == 6, "path initially waits for shared request budget")
	_check(nav.tick(1) == 1, "navigation work is bounded by requested budget")
	var dig_path := _resolve(nav, 6, 9, 1.0)
	_check(dig_path == 1 or dig_path == 11, "dig-capable routes prefer cheap detour to expensive soil")
	nav.change_cell(7, Layout.Terrain.SOIL, 0.125, false)
	_check(_resolve(nav, 6, 9, 1.0) == 7, "shared field repairs a change and chooses cheap digging")
	var ordinary_path := _resolve(nav, 6, 9, 0.0)
	_check(ordinary_path == 1 or ordinary_path == 11, "ordinary field cannot dig")
	nav.change_cell(7, Layout.Terrain.GROUND, 0.0, false)
	_check(_resolve(nav, 6, 9, 0.0) == 7, "ordinary field sees newly excavated gap")
	nav.change_cell(7, Layout.Terrain.GROUND, 0.0, true)
	_check(_resolve(nav, 6, 9, 0.0) != 7, "locally replaced wall invalidates the gap")
	_check(_resolve(nav, 6, 7, 0.0) == 7, "path can guide enemy to a destination wall face")
	nav.change_cell(7, Layout.Terrain.GROUND, 0.0, false)
	_check(_resolve(nav, 6, 9, 0.0) == 7, "shared paths repair when the door opens again")


func _resolve(nav: Nav, from: int, goal: int, dig: float) -> int:
	for i in 30:
		var step := nav.next_step(from, goal, dig, 1.0)
		if step != from:
			return step
		nav.tick(4)
	return from


func _engine_collision() -> void:
	var world := World.new()
	root.add_child(world)
	world.setup(12, 1)
	await physics_frame
	await physics_frame
	var aim := world.center(FIRST_ORE)
	var query := PhysicsRayQueryParameters3D.create(aim + Vector3.UP * 6.0, aim - Vector3.UP * 2.0, 2)
	var native := root.world_3d.direct_space_state.intersect_ray(query)
	var analytic := world.pick_surface(query.from, Vector3.DOWN)
	_check(not native.is_empty() and native.position.distance_to(analytic) < 0.001, "native soil collision matches deterministic top")
	world.dig(FIRST_ORE, 5.0, "player")
	await process_frame
	await process_frame
	await physics_frame
	await physics_frame
	native = root.world_3d.direct_space_state.intersect_ray(query)
	_check(not native.is_empty() and native.position.distance_to(aim) < 0.001, "native collision updates at destroyed soil chunk")
	await _excavation_boundary(world)
	var ramp := _route_cell(world, "highland", 107)
	var point := world.center(ramp) + Vector3(0.15, 0.0, -0.22)
	query = PhysicsRayQueryParameters3D.create(point + Vector3.UP * 6.0, point - Vector3.UP * 2.0, 2)
	native = root.world_3d.direct_space_state.intersect_ray(query)
	_check(not native.is_empty() and is_equal_approx(native.position.y, world.height_at(point)),
		"native ramp collider matches continuous height at off-center sample")
	world.free()


func _excavation_boundary(world: World) -> void:
	# At an 8-cell chunk boundary the untouched neighbor gains a vertical face.
	for x: int in range(8, world.width, 8):
		for y: int in range(1, world.height - 1):
			var removed := Vector2i(x, y)
			var neighbor := removed + Vector2i.LEFT
			if world.cell_kind(removed) != "soil" or world.cell_kind(neighbor) != "soil":
				continue
			var bottom := maxf(world.center(removed).y, world.center(neighbor).y)
			var top := minf(world.surface_center(removed).y, world.surface_center(neighbor).y)
			if top - bottom < 0.25:
				continue
			world.dig(removed, world.soil_hp(removed), "player")
			await process_frame
			await process_frame
			await physics_frame
			await physics_frame
			var from := Vector3(x + 0.35, (bottom + top) * 0.5, y + 0.5)
			var to := from + Vector3.LEFT * 0.65
			var cast := PhysicsRayQueryParameters3D.create(from, to, 2)
			var native := root.world_3d.direct_space_state.intersect_ray(cast)
			var rules := world.trace_ray(from, to)
			_check(rules.get("cell") == neighbor and not native.is_empty()
				and native.position.distance_to(rules.position) < 0.001,
				"the unchanged neighboring chunk gains the same exposed face for engine physics and gameplay shots")
			return
	_check(false, "seed 12 has adjacent excavatable tiles over a chunk boundary")
