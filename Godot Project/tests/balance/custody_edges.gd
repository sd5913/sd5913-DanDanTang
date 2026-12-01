extends "res://tests/combat/combat_scenarios.gd"

const LOW_WALL := Vector2i(31, 123)
const HOME := Vector2i(31, 122)


func run_scenarios() -> void:
	test_carrier_custody()
	test_occupied_camp_edge_and_closed_box()
	test_wall_storage_and_highland()
	test_front_ranks_refill()
	test_door_with_enemy_present()
	test_fatal_recovery_races()
	print("CUSTODY_RULES ", JSON.stringify({"checks": checks, "failures": failures}))
	quit(0 if failures == 0 else 1)


func controlled_field() -> Dictionary:
	var session := make_session()
	var field: World = session.world
	var combat: Combat = session.combat
	var run: Dictionary = session.run
	for unit: Dictionary in combat.forces.units.values():
		hold_position(unit)
	for y: int in range(119, 127):
		for x: int in range(25, 34):
			var cell := Vector2i(x, y)
			if field.soil_hp(cell) > 0.0:
				combat.damage_soil(cell, field.soil_hp(cell), "horde", run)
	run.phase = "FIELD"
	run.gold = 100
	stand_at(session, HOME)
	return session


func hold_position(unit: Dictionary) -> void:
	unit.event_goal = unit.position
	unit.next_look = 100000


func stand_at(session: Dictionary, cell: Vector2i) -> void:
	var field: World = session.world
	check(field.is_walkable(cell), "Fixture placement uses a walkable cell %s." % cell)
	var point := field.center(cell)
	session.run.player = Rules.write_position(point)
	field.tick_visibility(point, 8.0, session.run.tick)


func paid_wall(session: Dictionary, cell: Vector2i = LOW_WALL) -> Dictionary:
	var combat: Combat = session.combat
	var placed := combat.command("build_wall", cell, session.run)
	check(placed.ok, "Purchased wall through normal placement at %s. %s" % [cell, placed.get("message", "")])
	return placed.get("structure", {})


func pickup_item(session: Dictionary, id: String) -> bool:
	return Growth.new().command("collect_nearby", {"item_ids": [id]}, session.run, session.profile).ok


func actual_soldier(session: Dictionary, at: Vector3) -> Dictionary:
	var combat: Combat = session.combat
	var unit: Dictionary = combat.forces.spawn_enemy("soldier", "patrol", "patrol", at, "fixture.custody")
	check(not unit.is_empty(), "A living soldier enters the fixture at %s." % at)
	if not unit.is_empty():
		hold_position(unit)
	return unit


func test_carrier_custody() -> void:
	var session := controlled_field()
	var combat: Combat = session.combat
	var field: World = session.world
	var run: Dictionary = session.run
	var growth := Growth.new()
	var camp := field.cell_at(field.camp_position())
	var east := camp + Vector2i.RIGHT * 3
	var south := camp + Vector2i(5, 2)
	var north := camp + Vector2i(5, -2)
	var delivered := ground_signal(session, "fixture.delivery", east)
	var intercepted := ground_signal(session, "fixture.intercept", south)
	var spared := ground_signal(session, "fixture.capacity_check", north)
	var runner := actual_soldier(session, field.center(east))
	var ambushed := actual_soldier(session, field.center(south))
	var waiting := actual_soldier(session, field.center(north))
	if {} in [runner, ambushed, waiting, delivered, intercepted, spared]:
		dispose(session)
		return
	advance(session, 20)
	check(delivered.location == "carried" and delivered.state.get("carrier_id") == runner.id and
		intercepted.location == "carried" and intercepted.state.get("carrier_id") == ambushed.id and
		spared.location == "ground" and waiting.carry.is_empty(),
		"Only two legitimate carriers acquire loose items; a third eligible soldier leaves its item.")
	check(not pickup_item(session, delivered.id) and delivered.location == "carried",
		"An item in carrier custody cannot be picked up from its old ground position.")
	var intercepted_point: Vector3 = ambushed.position
	combat.forces.damage_enemy(ambushed.id, ambushed.hp, "player", field.spawn_position(), run)
	check(not combat.forces.units.has(ambushed.id) and intercepted.location == "ground" and
		not intercepted.state.has("carrier_id") and Rules.read_position(intercepted.position).is_equal_approx(intercepted_point),
		"Carrier death returns the original item at the actual death point.")
	stand_at(session, field.cell_at(intercepted_point))
	check(pickup_item(session, intercepted.id) and intercepted.location == "bag", "Death drop can be recovered exactly once by its original ID.")
	stand_at(session, north)
	check(pickup_item(session, spared.id), "Fixture clears the third loose item after checking the two-carrier limit.")
	stand_at(session, HOME)

	# This receiver begins outside handoff distance and must physically approach camp.
	var start: Vector3 = runner.position
	for iteration: int in 850:
		if delivered.location != "carried":
			break
		advance(session, 1)
	var route_point: Vector3 = runner.position
	var far_deposited: bool = delivered.location == "stolen"
	check(delivered.location == "stolen" and delivered.state.get("camp_id") == "camp" and
		start.distance_to(route_point) > 1.0 and Rules.planar_distance(route_point, field.camp_position()) <= 1.05,
		"Traveling carrier reaches actual camp to deposit: %s at %s, camp %s." %
		[delivered.location, route_point, field.camp_position()])

	# Establish the handoff independently from the farther carrier's route.
	var shore := camp + Vector2i.RIGHT
	for index: int in range(35):
		combat.forces.try_move(runner, Vector3.RIGHT * 0.04, run)
	hold_position(runner)
	var near := ground_signal(session, "fixture.near_handoff", shore)
	var contact := actual_soldier(session, field.center(shore))
	if contact.is_empty() or near.is_empty():
		dispose(session)
		return
	var next_scan: int = 20 - posmod(int(run.tick), 20)
	advance(session, next_scan)
	check(near.location == "stolen" and near.state.get("camp_id") == "camp" and contact.carry.is_empty(),
		"A carrier making actual camp contact deposits the physical item without leaving a ground copy.")
	var during := growth.settlement_preview(run, session.profile)
	check(during.left.any(func(item: Dictionary) -> bool: return item.id == near.id and item.location == "stolen"),
		"Camp loot remains on this map while the camp survives.")
	var before_wallet: float = run.gold
	combat.forces.damage_camp(float(combat.forces.camp.hp), field.spawn_position(), run)
	check(run.camp_destroyed and field.is_walkable(camp) and near.location == "ground"
		and Rules.read_position(near.position).is_equal_approx(field.camp_position()) and not near.state.has("camp_id"),
		"Camp destruction exposes the same loot at its former position and clears custody metadata.")
	stand_at(session, camp)
	check(pickup_item(session, near.id) and near.location == "bag" and not pickup_item(session, near.id)
		and float(run.gold) == before_wallet + 8.0, "Destroyed-camp loot is recovered once, with no duplicate payment.")
	if far_deposited:
		check(pickup_item(session, delivered.id) and delivered.location == "bag" and not pickup_item(session, delivered.id),
			"The traveled shipment remains an independently retrievable original item.")
	print("CUSTODY_OBSERVED ", JSON.stringify({"case": "carrier", "far_deposited": far_deposited,
		"far_route_distance": Rules.planar_distance(route_point, field.camp_position()),
		"death_item": intercepted.location, "camp_item": near.location, "camp_tick": run.tick}))
	dispose(session)


func ground_signal(session: Dictionary, source: String, cell: Vector2i) -> Dictionary:
	var field: World = session.world
	return Growth.new().add_drop(session.run, {"content_id": "item.signal", "source_id": source,
		"position": Rules.write_position(field.center(cell))})


func test_occupied_camp_edge_and_closed_box() -> void:
	var session := controlled_field()
	var combat: Combat = session.combat
	var field: World = session.world
	var run: Dictionary = session.run
	var profile: Dictionary = session.profile
	var growth := Growth.new()
	var camp := field.cell_at(field.camp_position())
	var box_cell := camp + Vector2i(5, 2)
	stand_at(session, box_cell)
	var box := growth.add_drop(run, {"content_id": "item.capacity", "source_id": "fixture.box", "position": run.player})
	var contents := ground_signal(session, "fixture.box_content", box_cell)
	var boxed: bool = pickup_item(session, box.id) and growth.command("container_place",
		{"id": box.id, "position": run.player}, run, profile).ok and pickup_item(session, contents.id) and growth.command(
		"container_store", {"container_id": box.id, "id": contents.id}, run, profile).ok
	check(boxed, "A real expansion item becomes a ground box with one contained signal.")
	stand_at(session, HOME)
	var watcher := actual_soldier(session, field.center(box_cell))
	var blocked_edge := camp + Vector2i.RIGHT
	var heavy: Dictionary = combat.forces.spawn_enemy("heavy", "patrol", "patrol",
		field.center(blocked_edge), "fixture.occupied_camp_edge")
	if not heavy.is_empty():
		hold_position(heavy)
	check(not heavy.is_empty() and combat.forces.space_left(blocked_edge) == 0, "A real heavy fills the closest handoff cell.")
	var available_edge := camp + Vector2i.LEFT
	var approach := camp + Vector2i.RIGHT * 3
	var cargo := ground_signal(session, "fixture.alternate_edge", approach)
	var carrier := actual_soldier(session, field.center(approach))
	if {} in [watcher, heavy, carrier, cargo]:
		dispose(session)
		return
	# Preserve a single blocker and a stationary chest witness throughout the route probe.
	combat.forces.camp.next_at = 100000
	advance(session, 20)
	check(cargo.location == "carried" and watcher.carry.is_empty() and box.location == "container_ground"
		and contents.location == "container" and contents.container_id == box.id,
		"An ordinary carrier takes the loose item but never opens a closed box.")
	for iteration: int in 1550:
		if cargo.location != "carried":
			break
		advance(session, 1)
	var reached: Vector2i = carrier.cell
	var destination: Vector3 = carrier.position
	check(cargo.location == "stolen" and reached == available_edge and combat.forces.space_left(blocked_edge) == 0,
		"An occupied terminal routes the carrier to the opposite reachable camp edge, got %s at %s." % [cargo.location, destination])
	check(box.location == "container_ground" and contents.location == "container" and watcher.carry.is_empty(),
		"The box, contained item and carrier records remain independent after the complete approach.")
	print("CUSTODY_OBSERVED ", JSON.stringify({"case": "occupied_edge", "location": cargo.location,
		"cell": [reached.x, reached.y], "time": run.tick, "box_item": contents.location,
		"handoff_distance": Rules.planar_distance(destination, field.camp_position())}))
	dispose(session)


func plateau_cell(session: Dictionary) -> Vector2i:
	var field: World = session.world
	for cell: Vector2i in field.route_cells().highland:
		if cell.y == 102 and field.is_highland(cell):
			for c: Vector2i in [cell, cell + Vector2i.RIGHT, cell + Vector2i.LEFT]:
				if field.soil_hp(c) > 0.0:
					session.combat.damage_soil(c, field.soil_hp(c), "horde", session.run)
			return cell
	return Rules.NO_CELL


func recover_owned_wall(session: Dictionary, cell: Vector2i, id: String) -> Dictionary:
	var combat: Combat = session.combat
	var started := combat.command("recover", cell, session.run)
	check(started.ok, "Physical recovery begins from a visible neighboring position. " + str(started.get("message", "")))
	if not started.ok:
		return {}
	advance(session, Rules.SALVAGE_TICKS)
	var growth := Growth.new()
	growth.receive_drops(session.run, session.profile)
	check(pickup_item(session, id), "The recovered wall is the original lootable card.")
	var item := growth.get_item(session.run, id)
	return item if item.get("location") == "bag" else {}


func deploy_owned_wall(session: Dictionary, id: String, cell: Vector2i) -> Dictionary:
	var combat: Combat = session.combat
	var result := combat.use_item("item_use", {"id": id, "cell": cell}, session.run, session.profile)
	check(result.ok, "Normally redeployed the owned wall at %s. %s" % [cell, result.get("message", "")])
	return combat.structures.by_id.get(id, {}) if result.ok else {}


func test_wall_storage_and_highland() -> void:
	var existing := controlled_field()
	var original_combat: Combat = existing.combat
	var run: Dictionary = existing.run
	var growth := Growth.new()
	run.stats.wall = 5
	var first := paid_wall(existing)
	if first.is_empty():
		dispose(existing)
		return
	var id: String = first.id
	original_combat.structures.damage(id, 30.0, run)
	check(first.hp == 30.0 and first.max_hp == 60.0 and first.high_hp == 15.0 and not first.highland,
		"Old level-five ground wall takes 30 true damage while its reserved highland allowance remains dormant.")
	if recover_owned_wall(existing, LOW_WALL, id).is_empty():
		dispose(existing)
		return
	var plateau := plateau_cell(existing)
	stand_at(existing, plateau + Vector2i.LEFT)
	var high := deploy_owned_wall(existing, id, plateau)
	if high.is_empty():
		dispose(existing)
		return
	check(high.highland and high.hp == 30.0 and high.high_hp == 15.0, "Existing damage survives legal redevelopment onto a genuine plateau.")
	original_combat.structures.damage(id, 9.0, run)
	check(high.hp == 30.0 and high.high_hp == 6.0 and high.high_max == 15.0, "A plateau absorbs damage in its own layer first.")
	check(original_combat.command("toggle_door", plateau, run).ok and
		original_combat.command("toggle_door", plateau, run).ok and high.high_hp == 6.0 and high.hp == 30.0,
		"Opening and closing the highland wall preserve both existing losses.")
	if recover_owned_wall(existing, plateau, id).is_empty():
		dispose(existing)
		return
	stand_at(existing, HOME)
	var off_plateau := LOW_WALL + Vector2i.LEFT
	var low := deploy_owned_wall(existing, id, off_plateau)
	if low.is_empty():
		dispose(existing)
		return
	check(not low.highland and low.high_hp == 6.0 and low.hp == 30.0, "Carrying to lowland retains only the spent reserve, without applying it.")
	if recover_owned_wall(existing, off_plateau, id).is_empty():
		dispose(existing)
		return

	var profile: Dictionary = existing.profile
	var archived := growth.archive(run, profile, "fixture.recovered_old_wall")
	check(archived.ok and profile.warehouse.has(id) and not run.items.has(id) and profile.warehouse[id].state.hp == 30.0,
		"Archiving actually carried property places the 30/60 card in the warehouse with one owner.")
	var stored: Dictionary = JSON.parse_string(JSON.stringify(profile))
	dispose(existing)
	var next := controlled_field()
	next.profile = stored
	next.run.expedition_id = "test.expedition.next"
	next.run.phase = "SHELTER"
	var taken := growth.command("item_take", {"id": id}, next.run, stored)
	var item := growth.get_item(next.run, id)
	check(taken.ok and item.get("location") == "bag" and not stored.warehouse.has(id) and
		item.state.hp == 5.0 and item.state.max_hp == 10.0, "New expedition takes the old 30/60 wall as one 5/10 wall.")
	if not taken.ok:
		dispose(next)
		return
	check(item.state.high_hp == 1.0 and item.state.high_max == 2.5,
		"The newly carried wall already expresses its preserved reserve as 1/2.5. Got %s/%s." %
		[item.state.high_hp, item.state.high_max])
	next.run.phase = "FIELD"
	plateau = plateau_cell(next)
	stand_at(next, plateau + Vector2i.LEFT)
	high = deploy_owned_wall(next, id, plateau)
	if high.is_empty():
		dispose(next)
		return
	check(high.hp == 5.0 and high.max_hp == 10.0 and high.highland and high.high_hp == 1.0 and high.high_max == 2.5,
		"New active plateau reduces 6/15 temporary reserve to 1/2.5, preserving its 40 percent ratio.")
	next.run.stats.wall = 1
	advance(next, 1)
	check(high.hp == 15.0 and high.max_hp == 20.0 and high.high_hp == 2.0 and high.high_max == 5.0,
		"Research keeps five points of true damage and preserves the temporary-layer ratio.")
	if recover_owned_wall(next, plateau, id).is_empty():
		dispose(next)
		return
	next.run.phase = "SHELTER"
	var stocked := growth.command("item_store", {"id": id}, next.run, stored)
	var before_gold: float = next.run.gold
	var paid := growth.repair_price(stored.warehouse.get(id, {}))
	var patched := growth.command("shelter_repair", {"id": id}, next.run, stored)
	check(stocked.ok and paid > 0 and patched.ok and stored.warehouse[id].state.hp == 20.0 and
		stored.warehouse[id].state.high_hp == 5.0 and float(next.run.gold) == before_gold - float(paid),
		"Only paid safehouse repair restores the same card's true and temporary reserve.")
	check(not growth.command("shelter_repair", {"id": id}, next.run, stored).ok and
		float(next.run.gold) == before_gold - float(paid), "A second repair cannot charge for or refill already full layers.")
	print("CUSTODY_OBSERVED ", JSON.stringify({"case": "highland", "warehouse_wall": id,
		"old_true": [30, 60], "new_true": [5, 10], "reserve_old": [6, 15],
		"reserve_new": [1, 2.5], "reserve_upgraded": [2, 5], "paid": paid}))
	dispose(next)


func test_front_ranks_refill() -> void:
	var session := controlled_field()
	var field: World = session.world
	var combat: Combat = session.combat
	var run: Dictionary = session.run
	run.stats.wall = 5
	var wall := paid_wall(session)
	if wall.is_empty():
		dispose(session)
		return
	var center := field.center(LOW_WALL)
	var front: Array[Dictionary] = []
	for x: float in [-0.30, -0.10, 0.10, 0.30]:
		var body := actual_soldier(session, center + Vector3(x, 0.0, 0.61))
		if not body.is_empty():
			body.siege = wall.id
			front.append(body)
	var rear := actual_soldier(session, center + Vector3(-0.10, 0.0, 1.35))
	if front.size() != 4 or rear.is_empty():
		dispose(session)
		return
	rear.siege = wall.id
	check(combat.forces.space_left(field.cell_at(rear.position)) == Rules.CELL_CAPACITY - 5 and
		not combat.forces.structure_contact(rear, wall.id), "Five bodies share one tile while only four begin at real wall contact.")
	var maximum := 0
	for i: int in 20:
		advance(session, 1)
		maximum = maxi(maximum, int(combat.forces.attacks.get("structure:" + String(wall.id), 0)))
	check(maximum == Rules.WALL_SLOTS and float(wall.hp) == 56.0 and rear.swing.is_empty(),
		"Four full front positions deal four hits and the rear contributes none.")
	var rear_before: Vector3 = rear.position
	var front_victim := front[1]
	combat.forces.damage_enemy(front_victim.id, front_victim.hp, "player", field.spawn_position(), run)
	var joined := -1
	for i: int in 44:
		advance(session, 1)
		if not rear.swing.is_empty():
			joined = int(rear.swing.at)
			break
	check(joined >= 0 and combat.forces.structure_contact(rear, wall.id) and rear_before.distance_to(rear.position) >= 0.02,
		"Rear survivor actually moves into physical contact and claims the vacant slot: %s to %s." % [rear_before, rear.position])
	if joined >= 0:
		advance(session, joined - int(run.tick))
		check(float(wall.hp) == 55.0, "The replacement's own hit reaches the wall before the original rank recovers.")
	print("CUSTODY_OBSERVED ", JSON.stringify({"case": "wall_slots", "max_front_slots": maximum,
		"rear_moved": rear_before.distance_to(rear.position), "replacement_impact": joined, "wall_hp": wall.hp}))
	dispose(session)


func test_door_with_enemy_present() -> void:
	var session := controlled_field()
	var field: World = session.world
	var combat: Combat = session.combat
	var run: Dictionary = session.run
	run.stats.wall = 5
	var wall := paid_wall(session)
	if wall.is_empty():
		dispose(session)
		return
	var center := field.center(LOW_WALL)
	var striker := actual_soldier(session, center + Vector3(0.0, 0.0, 0.61))
	if striker.is_empty():
		dispose(session)
		return
	var target := {"kind": "structure", "id": wall.id, "point": center, "cell": LOW_WALL}
	combat.forces.perform_target(striker, target, run)
	var open := combat.command("toggle_door", LOW_WALL, run)
	var occupant := walk_fixture_soldier(session, center, "fixture.custody")
	if not occupant.is_empty():
		hold_position(occupant)
	var closing := combat.command("toggle_door", LOW_WALL, run)
	check(open.ok and not occupant.is_empty() and closing.ok and wall.door == "closing" and field.is_walkable(LOW_WALL)
		and int(wall.close_at) == int(run.tick) + Rules.DOOR_TICKS, "Opening permits an enemy body, and closing starts a ten-second traversable interval.")
	advance(session, int(Rules.ENEMIES.soldier.windup))
	check(float(wall.hp) == 59.0 and wall.door == "closing", "Opening and closing preserve an enemy's pending legitimate strike.")
	combat.forces.damage_enemy(striker.id, striker.hp, "player", field.spawn_position(), run)
	if not occupant.is_empty():
		advance(session, int(wall.close_at) - int(run.tick))
		check(wall.door == "closing" and field.is_walkable(LOW_WALL) and combat.bodies_in_cell(LOW_WALL, run),
			"Closing waits past its deadline while an enemy is physically inside.")
		var left: bool = combat.forces.try_move(occupant, Vector3.RIGHT, run)
		var exit_point: Vector3 = occupant.position
		hold_position(occupant)
		advance(session, 1)
		check(left and wall.door == "closed" and not field.is_walkable(LOW_WALL) and
			exit_point.is_equal_approx(occupant.position) and wall.hp == 59.0,
			"After the enemy leaves by legal movement, the door closes without moving the body or healing the wall.")
	dispose(session)


func test_fatal_recovery_races() -> void:
	for player_dies: bool in [false, true]:
		var session := controlled_field()
		var field: World = session.world
		var combat: Combat = session.combat
		var run: Dictionary = session.run
		var wall := paid_wall(session)
		if wall.is_empty():
			dispose(session)
			continue
		if player_dies:
			run.hp = 1.0
		else:
			combat.structures.damage(wall.id, 9.0, run)
		var started := combat.command("recover", LOW_WALL, run)
		check(started.ok, "The vulnerable wall has a pending recovery.")
		var before_wallet: float = run.gold
		var deadline: int = wall.recover_at
		advance(session, deadline - int(Rules.ENEMIES.soldier.windup))
		var target_point := field.center(HOME if player_dies else LOW_WALL)
		var origin_offset := Vector3.LEFT * 0.40 if player_dies else Vector3.BACK * 0.61
		var unit := actual_soldier(session, target_point + origin_offset)
		if unit.is_empty():
			dispose(session)
			continue
		combat.forces.perform_target(unit, {"kind": "player" if player_dies else "structure",
			"id": "player" if player_dies else wall.id, "point": target_point, "cell": LOW_WALL}, run)
		check(int(unit.swing.get("at", -1)) == deadline, "Physical attack windup matures exactly with recovery.")
		advance(session, deadline - int(run.tick) - 1)
		check(combat.occupies(LOW_WALL) and float(run.hp) > 0.0 and float(wall.hp) > 0.0, "The wall and the player survive until the decisive tick.")
		advance(session, 1)
		check((run.hp == 0.0 and wall.recover_at == -1 and combat.occupies(LOW_WALL)) if player_dies else
			not combat.occupies(LOW_WALL), "The lethal attack resolves before recovery at the same tick.")
		Growth.new().receive_drops(run, session.profile)
		check(not run.items.has(wall.id) and float(run.gold) == before_wallet,
			"Same-tick lethal damage creates no wall card and issues no refund.")
		print("CUSTODY_OBSERVED ", JSON.stringify({"case": "same_tick", "player_dies": player_dies,
			"deadline": deadline, "hp": run.hp, "wall_exists": combat.occupies(LOW_WALL)}))
		dispose(session)
