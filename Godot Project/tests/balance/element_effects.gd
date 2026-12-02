extends "res://tests/combat/combat_scenarios.gd"

# These fixtures prepare resources, positions and hold orders. Purchases, bag
# ownership, installs, targeting, damage and status ticks use production rules.
const Content := preload("res://scripts/progression/progression_content.gd")
const LINE := [Vector2i.RIGHT, Vector2i.RIGHT * 2, Vector2i.RIGHT * 3, Vector2i.RIGHT * 4]
const WEST_SQUARE := [Vector2i.LEFT, Vector2i.LEFT * 2, Vector2i(-2, 1), Vector2i(-1, 1)]
const NORTH_SQUARE := [Vector2i.UP, Vector2i.UP * 2, Vector2i(1, -2), Vector2i(1, -1)]
const TURN_LINE := [Vector2i.UP, Vector2i.UP * 2, Vector2i.UP * 3, Vector2i.UP * 4]
const STAGING := Vector2i(24, 125)
const GUN := Vector2i(28, 123)


func run_scenarios() -> void:
	test_gold_square_and_water_line()
	test_gold_line_and_fire_line()
	test_fire_and_water_squares_with_cover()
	test_buried_host()
	print("ELEMENT_RULES ", JSON.stringify({"checks": checks, "failures": failures}))
	quit(0 if failures == 0 else 1)


func prepare_field(session: Dictionary, retained_soil: Vector2i = Rules.NO_CELL) -> void:
	var field: World = session.world
	var combat: Combat = session.combat
	var run: Dictionary = session.run
	for z: int in range(118, 127):
		for x: int in range(24, 34):
			var cell := Vector2i(x, z)
			if cell != retained_soil and field.soil_hp(cell) > 0.0:
				combat.damage_soil(cell, field.soil_hp(cell), "horde", run)
	run.phase = "FIELD"
	run.gold = 150
	place_player(session, STAGING)


func place_player(session: Dictionary, cell: Vector2i) -> void:
	var field: World = session.world
	check(field.is_walkable(cell), "Fixture player has a legal standing cell %s." % cell)
	var point := field.center(cell)
	session.run.player = Rules.write_position(point)
	field.tick_visibility(point, 11.0, session.run.tick)


func buy_tower(session: Dictionary, cell: Vector2i) -> Dictionary:
	var combat: Combat = session.combat
	var purchased := combat.command("build_tower", cell, session.run)
	check(purchased.ok, "Purchased ordinary tower at %s. %s" % [cell, purchased.get("message", "")])
	return purchased.get("structure", {})


func install_group(session: Dictionary, tower: Dictionary, element: String, shape: String, offsets: Array) -> bool:
	var combat: Combat = session.combat
	var run: Dictionary = session.run
	var profile: Dictionary = session.profile
	var growth := Growth.new()
	var content_id := "module." + element
	var knowledge_id := "element." + element
	var tower_id: String = tower.id
	var site: Vector2i = tower.cell
	for n: int in 4:
		var part := growth.add_drop(run, {"content_id": knowledge_id, "position": run.player,
			"source_id": "element.regression.%s.%s.%d" % [tower_id, element, n]})
		check(not part.is_empty(), "Created a distinct physical %s fragment." % element)
		if part.is_empty():
			return false
		var read := growth.command("collect_nearby", {"item_ids": [part.id]}, run, profile)
		check(read.ok, "Recognized %s fragment through pickup. %s" % [element, read.get("message", "")])
		if not read.ok:
			return false
	check(growth.knowledge_count(knowledge_id, run, profile) == 4, "Four distinct %s sources unlock crafting." % element)
	var previous_gold: float = run.gold
	for n: int in offsets.size():
		var paid := growth.command("craft", {"id": content_id, "drop_position": run.player}, run, profile)
		check(paid.ok, "Paid for %s module %d. %s" % [element, n + 1, paid.get("message", "")])
		if not paid.ok:
			return false
		var id := ""
		for entry: Dictionary in run.items.values():
			if entry.content_id == content_id and entry.location == "bag":
				id = entry.id
				break
		check(not id.is_empty(), "Crafted module has one bag position.")
		if id.is_empty():
			return false
		var at: Vector2i = site + offsets[n]
		var installed := combat.use_item("item_use", {"id": id, "cell": at}, run, profile)
		check(installed.ok and growth.get_item(run, id).location == "deployed",
			"Normal owned-item install placed %s module %d at %s. %s" % [element, n + 1, at, installed.get("message", "")])
		if not installed.ok:
			return false
		check(tower.groups.get(element, "") == (shape if n == 3 else ""),
			"Module %d gives the expected %s activation." % [n + 1, element])
	check(float(run.gold) == previous_gold - 4.0 * Content.ELEMENT_PRICE, "Four modules charge the configured %s price." % element)
	return true


func hold_target(session: Dictionary, at: Vector3) -> Dictionary:
	var combat: Combat = session.combat
	var unit: Dictionary = combat.forces.spawn_enemy("soldier", "patrol", "patrol", at, "fixture.element")
	if unit.is_empty() and combat.forces.spawn_failure == "blocked_building":
		unit = walk_fixture_soldier(session, at, "fixture.element")
	check(not unit.is_empty(), "A real target reaches its exact firing-lane position %s." % at)
	if not unit.is_empty():
		# Keep targets on the selected test ray while the normal clock and status logic run.
		unit.event_goal = at
		unit.next_look = 2000
	return unit


func hp_list(units: Array[Dictionary]) -> Array[float]:
	var result: Array[float] = []
	for unit in units:
		result.append(float(unit.hp))
	return result


func until_tick(session: Dictionary, tick: int) -> void:
	advance(session, tick - int(session.run.tick))


func test_gold_square_and_water_line() -> void:
	var session := make_session()
	prepare_field(session)
	var tower := buy_tower(session, GUN)
	if tower.is_empty() or not install_group(session, tower, "gold", "square", WEST_SQUARE) \
			or not install_group(session, tower, "water", "line", LINE):
		dispose(session)
		return
	var field: World = session.world
	var combat: Combat = session.combat
	var origin := field.center(GUN)
	var targets: Array[Dictionary] = [
		hold_target(session, origin + Vector3(2.05, 0.0, 0.0)),
		hold_target(session, origin + Vector3(2.21, 0.0, 0.48)),
		hold_target(session, origin + Vector3(2.26, 0.0, -0.51)),
		hold_target(session, origin + Vector3(3.08, 0.0, 0.0)),
	]
	if {} in targets:
		dispose(session)
		return
	advance(session, 1)
	tower.ready_at = 1000
	check(hp_list(targets) == [10.0, 11.0, 11.0, 12.0],
		"Gold square deals full primary damage and a single half-damage splash per distinct target in range.")
	var expiry: int = session.run.tick + Rules.WATER_TIME
	for n: int in targets.size():
		check(int(targets[n].slow_until) == (expiry if n < 3 else 0),
			"Water line slows only the primary and distinct splash hits.")
	var unit := targets[0]
	var after_expiry := expiry + posmod(expiry + int(unit.serial), 2)
	until_tick(session, after_expiry - 2)
	var slowed := take_stride(session, unit)
	until_tick(session, after_expiry)
	var normal := take_stride(session, unit)
	check(normal > 0.0 and absf(slowed - normal * Rules.WATER_MULTIPLIER) <= 0.0001,
		"Water modifies actual legal movement by 25%%, then expires. Took %.4f and %.4f." % [slowed, normal])
	check(int(unit.slow_until) == expiry and int(session.run.tick) >= expiry and combat.metrics_snapshot().tower_shots == 1.0,
		"A single strike provides one timed slow and no refresh without a hit.")
	print("ELEMENT_OBSERVED ", JSON.stringify({"groups": tower.groups, "hp": hp_list(targets),
		"slow_expiry": expiry, "slowed_stride": slowed, "normal_stride": normal}))
	dispose(session)


func take_stride(session: Dictionary, unit: Dictionary) -> float:
	var combat: Combat = session.combat
	var starting: Vector3 = unit.position
	unit.move_to = starting + Vector3.FORWARD
	combat.forces.apply_motion(unit, session.run)
	unit.erase("move_to")
	unit.event_goal = unit.position
	return starting.distance_to(unit.position)


func test_gold_line_and_fire_line() -> void:
	var session := make_session()
	prepare_field(session)
	var tower := buy_tower(session, GUN)
	if tower.is_empty() or not install_group(session, tower, "gold", "line", LINE) \
			or not install_group(session, tower, "fire", "line", TURN_LINE):
		dispose(session)
		return
	var field: World = session.world
	var combat: Combat = session.combat
	var origin := field.center(GUN)
	var targets: Array[Dictionary] = []
	for distance: float in [2.0, 2.27, 2.54, 2.81]:
		targets.append(hold_target(session, origin + Vector3.RIGHT * distance))
	if {} in targets:
		dispose(session)
		return
	var muzzle := field.tower_muzzles(GUN)[0]
	var contact: Vector3 = combat.forces.aim_position(targets[0])
	var ray_end := muzzle + (contact - muzzle).normalized() * float(Rules.FORMS["form.basic"].range)
	var next_contact: float = Rules.body_contact(muzzle, ray_end, combat.forces.aim_position(targets[3]),
		float(Rules.ENEMIES.soldier.radius) + 0.075)
	check(is_finite(next_contact) and field.clear_ray(muzzle, combat.forces.aim_position(targets[3])),
		"The fourth target lies on the same clear shot and genuinely challenges the penetration cap.")
	advance(session, 1)
	tower.ready_at = 1000
	var impact_hp := hp_list(targets)
	check(impact_hp == [10.0, 11.0, 11.0, 12.0],
		"Gold line reaches at most three distinct targets, with half damage for the two further targets.")
	for n: int in targets.size():
		check(int(targets[n].fire_next) == (1 + Rules.FIRE_INTERVAL if n < 3 else -1),
			"Fire line applies to each pierced hit and excludes the fourth target.")
	until_tick(session, Rules.FIRE_INTERVAL)
	check(hp_list(targets) == impact_hp, "Fire line does not deal damage before its one-second tick.")
	for second: int in range(1, 4):
		until_tick(session, 1 + second * Rules.FIRE_INTERVAL)
		check(hp_list(targets) == [10.0 - second, 11.0 - second, 11.0 - second, 12.0],
			"Fire line deals one damage per second to original targets with no gold chain.")
	until_tick(session, 1 + Rules.FIRE_TIME + Rules.FIRE_INTERVAL)
	check(hp_list(targets) == [7.0, 8.0, 8.0, 12.0] and int(targets[3].fire_until) == -1 and
		combat.metrics_snapshot().tower_shots == 1.0, "One strike expires after three DoT ticks without secondary attacks.")
	print("ELEMENT_OBSERVED ", JSON.stringify({"groups": tower.groups, "impact_hp": impact_hp, "expired_hp": hp_list(targets)}))
	dispose(session)


func test_fire_and_water_squares_with_cover() -> void:
	var session := make_session()
	const HOST := Vector2i(28, 123)
	const COVER := Vector2i(29, 123)
	prepare_field(session, COVER)
	var tower := buy_tower(session, HOST)
	if tower.is_empty() or not install_group(session, tower, "fire", "square", WEST_SQUARE) \
			or not install_group(session, tower, "water", "square", NORTH_SQUARE):
		dispose(session)
		return
	var combat: Combat = session.combat
	var field: World = session.world
	var run: Dictionary = session.run
	tower.ready_at = 1000
	var origin := field.center(HOST)
	var exposed := hold_target(session, origin + Vector3(-1.0, 0.0, 0.0))
	var shielded := hold_target(session, origin + Vector3(1.08, 0.0, -0.62))
	var far := hold_target(session, origin + Vector3(-1.9, 0.0, -0.2))
	var wounded := hold_target(session, origin + Vector3(0.0, 0.0, 1.0))
	if {} in [exposed, shielded, far, wounded]:
		dispose(session)
		return
	wounded.hp = 1.0
	var muzzle := field.tower_muzzles(HOST)[0]
	var protected_point: Vector3 = combat.forces.aim_position(shielded)
	check(field.cell_kind(COVER) == "soil" and muzzle.distance_to(protected_point) <= Rules.AURA_RADIUS and
		field.trace_ray(muzzle, protected_point).get("cell") == COVER, "Nearby second aura target is genuinely behind solid soil.")
	advance(session, 1)
	check(int(exposed.fire_next) == 1 + Rules.FIRE_INTERVAL and int(exposed.slow_until) == 1 + Rules.WATER_TIME,
		"Both square groups apply their status on a legal aura tick while the gun is cooling down.")
	check(int(shielded.fire_next) == -1 and int(shielded.slow_until) == 0 and int(far.fire_next) == -1 and int(far.slow_until) == 0,
		"The two auras reject an occluded neighbor and a clear target outside the radius.")
	check(float(exposed.hp) == 12.0 and float(wounded.hp) == 1.0, "Aura refresh starts no immediate damage.")
	until_tick(session, 1 + Rules.AURA_INTERVAL)
	check(int(exposed.fire_next) == 1 + Rules.FIRE_INTERVAL and int(exposed.fire_until) == 1 + Rules.AURA_INTERVAL + Rules.FIRE_TIME
		and int(exposed.slow_until) == 1 + Rules.AURA_INTERVAL + Rules.WATER_TIME,
		"Half-second aura renews duration without doubling burn ticks or the slow rate.")
	var funds: float = run.gold
	until_tick(session, 1 + Rules.FIRE_INTERVAL)
	check(float(exposed.hp) == 11.0 and not combat.forces.units.has(wounded.id) and float(run.gold) == funds + 1.0,
		"First scheduled burn ticks once and a burning kill pays exactly one ordinary reward.")
	place_player(session, Vector2i(29, 124))
	var opened := combat.damage_soil(COVER, field.soil_hp(COVER), "horde", run)
	var wall := combat.command("build_wall", COVER, run)
	check(opened.destroyed and wall.ok and not field.is_walkable(COVER) and field.clear_ray(muzzle, protected_point),
		"An actually purchased friendly wall still blocks walking but allows the aura ray.")
	until_tick(session, 1 + 3 * Rules.AURA_INTERVAL)
	check(int(shielded.fire_next) == int(run.tick) + Rules.FIRE_INTERVAL and int(shielded.slow_until) == int(run.tick) + Rules.WATER_TIME,
		"Both auras reach the previously shielded target through the new friendly wall.")
	check(float(run.gold) == funds + 1.0 - float(Rules.BUILDINGS.wall.cost),
		"Further aura checks leave the burned target's payout settled once.")
	print("ELEMENT_OBSERVED ", JSON.stringify({"groups": tower.groups, "open_hp": exposed.hp,
		"first_burn_gold": 1.0, "previously_occluded_status_tick": run.tick, "new_slow_expiry": shielded.slow_until}))
	dispose(session)


func test_buried_host() -> void:
	var session := make_session()
	prepare_field(session)
	var field: World = session.world
	var combat: Combat = session.combat
	var cell := find_buried_host(field)
	check(cell != Rules.NO_CELL, "Found a natural buried soil tower fixture.")
	if cell == Rules.NO_CELL:
		dispose(session)
		return
	var east := cell + Vector2i.RIGHT
	var corner := cell + Vector2i.ONE
	if field.soil_hp(corner) > 0.0:
		combat.damage_soil(corner, field.soil_hp(corner), "horde", session.run)
	# Elevated observation exposes module surfaces during setup while keeping the soil in place.
	field.tick_visibility(field.surface_center(cell) + Vector3.UP * 3.0, 9.0, 0)
	var tower := buy_tower(session, cell)
	if tower.is_empty() or not install_group(session, tower, "fire", "square", WEST_SQUARE):
		dispose(session)
		return
	var unit := hold_target(session, field.center(corner))
	if unit.is_empty():
		dispose(session)
		return
	advance(session, 1)
	check(tower.muzzles.is_empty() and tower.reason == String(tr("没有暴露炮口")) and int(unit.fire_next) == -1
		and float(unit.hp) == 12.0 and combat.metrics_snapshot().get("tower_shots", 0.0) == 0.0,
		"Fully buried host has a real fire square and a nearby target but neither strikes nor runs an aura.")
	var opened := combat.damage_soil(east, field.soil_hp(east), "horde", session.run)
	advance(session, 1)
	check(opened.destroyed and tower.muzzles.size() == 1 and tower.groups.get("fire") == "square"
		and int(unit.fire_next) == int(session.run.tick) + Rules.FIRE_INTERVAL and float(unit.hp) == 10.0,
		"Excavating a single face exposes the same tower and restores both the gun and its original aura.")
	print("ELEMENT_OBSERVED ", JSON.stringify({"case": "buried_then_exposed", "host": [cell.x, cell.y],
		"muzzles_after": tower.muzzles.size(), "burn_first": unit.fire_next}))
	dispose(session)


func find_buried_host(field: World) -> Vector2i:
	for z: int in range(119, 125):
		for x: int in range(17, 23):
			var cell := Vector2i(x, z)
			if field.cell_kind(cell) != "soil" or field.floor_support(cell + Vector2i.ONE).is_empty():
				continue
			var suitable := true
			for direction: Vector2i in Rules.DIRECTIONS:
				suitable = suitable and field.cell_kind(cell + direction) == "soil"
			for offset: Vector2i in WEST_SQUARE:
				suitable = suitable and not field.floor_support(cell + offset).is_empty()
			if suitable:
				return cell
	return Rules.NO_CELL
