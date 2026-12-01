extends SceneTree
## Native geometry and save checks for the frontier recipe.
const World = preload("res://scripts/world/world.gd")
const Layout = preload("res://scripts/world/world_layout.gd")
const Rules = preload("res://scripts/combat/combat_rules.gd")
const SEEDS: Array[int] = [12, 38, 515, 3301829710, 0, 1, 2, 7, 11, 17, 29, 42, 73, 101,
	128, 233, 214142497, 4096, 2147483647, 4294967295]
const LEGACY_FINGERPRINTS := {1: "86313fa5", 2: "a4088187", 3: "6f001f5a"}
const HEAVY_RADIUS := 0.31 * 0.72

var checks := 0
var failures := 0


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	var world := World.new()
	world.render_geometry = false
	root.add_child(world)
	_matrix(world)
	_dynamic_gate_and_support(world)
	_open_frontiers(world)
	_continue_legacy(world)
	world.free()
	print("FRONTIER_WORLD ", {"maps": SEEDS.size() * 3, "checks": checks, "failures": failures})
	quit(1 if failures else 0)


func _check(condition: bool, description: String) -> void:
	checks += 1
	if not condition:
		failures += 1
		printerr("FAIL ", description)


func _matrix(world: World) -> void:
	var positions := {}
	var access_sides := {}
	for tier in range(1, 4):
		for seed_value in SEEDS:
			world.setup(seed_value, tier)
			var tag := "seed %d tier %d " % [seed_value, tier]
			var result := world.layout_validation()
			var saved := world.snapshot()
			_check(result.valid and not result.fallback and saved.requested_seed == seed_value
				and saved.effective_seed == seed_value, tag + "validated original seed: " + str(result))
			var camp := world.cell_at(world.camp_position())
			var exits := world.camp_exit_cells()
			positions[camp] = true
			if exits.size() < 2:
				continue
			access_sides[signi(camp.x - Layout.START.x)] = true
			var gate: Vector2i = exits[0]
			var outside: Vector2i = exits[1]
			_check(world.zone_at(camp) == 1 and world.camp_contains(gate) and not world.camp_contains(outside)
				and world.ground_route_exists(outside, Layout.START, HEAVY_RADIUS), tag + "gate leads to public ground")
			_check(Rules.planar_distance(world.spawn_position(), world.camp_position())
				> float(Rules.WEAPONS["weapon.pistol"]["range"]) + 0.5, tag + "camp outside insertion fire reach")
			var production := world.camp_production_cells()
			_check(production.size() >= Rules.RAIDER_LIMIT, tag + "camp can stage a complete garrison")
			for birth in production:
				_check(world.camp_contains(birth) and world.ground_spawn_reason(world.center(birth), HEAVY_RADIUS).is_empty()
					and world.ground_route_exists(birth, gate, HEAVY_RADIUS), tag + "heavy can exit from " + str(birth))
			var landings := world.landing_candidates(world.spawn_position())
			_check(landings.size() == 4 and world.ground_route_exists(Layout.START, Layout.NORTH_STATION, Rules.PLAYER_RADIUS, 3)
				and not world.ground_route_exists(Layout.START, Layout.NORTH_STATION, Rules.PLAYER_RADIUS),
				tag + "ordinary progression reaches all four landings and still requires excavation")
			for landing in landings:
				_check(world.ground_route_exists(Layout.START, landing, Rules.PLAYER_RADIUS, 3), tag + "ordinary landing " + str(landing))
				var available := world.perimeter_spawn_cells(landing, world.center(landing), Rules.ENEMIES.sapper.dig)
				_check(available.size() >= 3, tag + "real distant pioneer access to " + str(landing))
			for site in world.red_zones():
				_check(not world.ground_route_exists(Layout.START, site.entrance, Rules.PLAYER_RADIUS, 3)
					and world.ground_route_exists(Layout.START, site.cell, Rules.PLAYER_RADIUS, 4),
					tag + "IV is mandatory and can be excavated for " + str(site.id))
	_check(positions.size() >= 6 and access_sides.size() == 2, "seeded layouts vary camp location and arrival direction")
	world.setup(12, 1)
	var initial := world.snapshot()
	world.setup(12, 1)
	_check(world.snapshot() == initial, "same v4 seed repeats geometry, landmarks and independent streams")


func _dynamic_gate_and_support(world: World) -> void:
	world.setup(12, 1)
	var camp := world.cell_at(world.camp_position())
	var production: Vector2i = world.camp_production_cells()[0]
	var outside: Vector2i = world.camp_exit_cells()[1]
	world.set_building(camp, "camp", true)
	_check(world.ground_route_exists(production, outside, HEAVY_RADIUS), "working exit with actual camp blocker")
	var gates := world.camp_gate_cells()
	var revision := world.terrain_revision
	for gate in gates:
		world.set_building(gate, "wall.test", true, true)
	_check(world.terrain_revision > revision and not world.ground_route_exists(production, outside, HEAVY_RADIUS)
		and world.ground_route_exists(production, outside, HEAVY_RADIUS, 0, true),
		"sealing the whole mouth invalidates walking but leaves a breakable wall route")
	_check(world.ground_spawn_reason(world.center(production), HEAVY_RADIUS).is_empty() and world.layout_validation().valid,
		"sealing an exit leaves legal inner production and a valid immutable layout")
	world.clear_building(gates[0], "wall.test")
	_check(world.ground_route_exists(production, outside, HEAVY_RADIUS), "opening a gate refreshes route connectivity")

	var base := camp + Vector2i(2, 1)
	var corner := base + Vector2i.ONE
	var pose := world.center(base) + Vector3(0.4, 0.0, 0.4)
	_check(world.ground_spawn_reason(pose, HEAVY_RADIUS).is_empty(), "body fits into four open cells")
	world.set_building(corner, "wall.corner", true, true)
	_check(world.can_move(pose, pose, HEAVY_RADIUS) and not world.ground_spawn_reason(pose, HEAVY_RADIUS).is_empty(),
		"diagonal obstruction rejects the true birth footprint even where cardinal samples miss")
	_check(world.ground_spawn_reason(world.center(production) + Vector3.UP, HEAVY_RADIUS) == "height",
		"birth cannot retain an obsolete elevation")
	_check(world.ground_spawn_reason(Vector3.INF, HEAVY_RADIUS) == "no_support", "birth requires real support")
	var water := _first_terrain(world, "water")
	_check(world.ground_spawn_reason(world.center(water), HEAVY_RADIUS) == "water", "water is not an enemy birth surface")
	var highland: Array[Vector2i] = world.route_cells().highland
	for cell in highland:
		if cell.y == 107 and world.is_walkable(cell) and world.floor_support(cell).is_empty():
			_check(world.ground_spawn_reason(world.center(cell), HEAVY_RADIUS).is_empty(), "exact ramp support is legal")
			return
	_check(false, "known ramp cell exists")


func _first_terrain(world: World, kind: String) -> Vector2i:
	for y in world.height:
		for x in world.width:
			var cell := Vector2i(x, y)
			if world.cell_kind(cell) == kind:
				return cell
	return Layout.INVALID


func _open_frontiers(world: World) -> void:
	world.setup(12, 1)
	for site in world.red_zones():
		var breach: Vector2i = site.breach_cells[0]
		var direction := Vector2i.LEFT if site.side == "left" else Vector2i.RIGHT
		var inside_point := world.center(breach - direction)
		var outside_point := world.center(breach + direction)
		var hp := world.soil_hp(breach)
		_check(hp == 120.0 and not world.can_move(inside_point, outside_point, Rules.PLAYER_RADIUS),
			site.id + " starts behind real IV solidity")
		var cut := world.dig(breach, 1.0, "player")
		_check(cut.ok and cut.hp == 119.0, site.id + " permits one point of pistol damage")
		var opened := world.dig(breach, hp - 1.0, "player")
		_check(opened.destroyed and opened.reward == 6 and world.can_move(inside_point, outside_point, Rules.PLAYER_RADIUS)
			and world.ground_route_exists(breach + direction, site.entrance, Rules.PLAYER_RADIUS)
			and world.ground_route_exists(site.entrance, site.cell, Rules.PLAYER_RADIUS)
			and world.ground_spawn_reason(world.center(breach), Rules.PLAYER_RADIUS).is_empty(),
			site.id + " excavation exposes the real support and a traversable event entrance")
	_check(world.layout_validation().valid, "legitimate mining does not invalidate the original map recipe")


func _continue_legacy(world: World) -> void:
	for recipe: int in LEGACY_FINGERPRINTS:
		world.setup(12, 1, recipe)
		_check(world.layout_fingerprint == LEGACY_FINGERPRINTS[recipe] and world.cell_at(world.camp_position()) == Layout.CAMP,
			"historical camp and recipe fingerprint " + str(recipe))
		world.dig(Vector2i(31, 123), 2.0, "player")
		var site: Dictionary = world.red_zones()[0]
		world.set_poi_consumed(site.id)
		var original: Dictionary = JSON.parse_string(JSON.stringify(world.snapshot()))
		world.setup(38, 3)
		_check(World.validate_snapshot(original, true) and world.restore(original), "historical recipe still loads " + str(recipe))
		_check(world.layout_fingerprint == LEGACY_FINGERPRINTS[recipe] and world.cell_at(world.camp_position()) == Layout.CAMP
			and world.soil_hp(Vector2i(31, 123)) == 3.0 and site.id in world.snapshot().consumed
			and world.red_zones()[0].cell == site.cell and world.red_zones()[0].reward_ids == site.reward_ids,
			"historical soil, consumed event, site and loot identity survived " + str(recipe))
