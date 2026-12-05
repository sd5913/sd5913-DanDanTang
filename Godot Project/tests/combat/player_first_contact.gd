extends "res://tests/combat/combat_scenarios.gd"

const Art := preload("res://scripts/core/art.gd")
const LANE := Vector2i(29, 122)
const BORE := Vector3.UP * Art.PLAYER_BORE_HEIGHT

var shots: Array[Dictionary] = []


func run_scenarios() -> void:
	var session := make_session()
	var world: World = session.world
	var combat: Combat = session.combat
	for x in range(29, 34):
		var cell := Vector2i(x, LANE.y)
		if world.cell_kind(cell) == "soil":
			world.dig(cell, world.soil_hp(cell), "horde")
	var start := world.center(LANE)
	session.run.player = Rules.write_position(start)
	world.tick_visibility(start, 10.0, session.run.tick)
	combat.player_shot_resolved.connect(func(shot: Dictionary): shots.append(shot))
	var front := combat.forces.spawn_enemy("heavy", "patrol", "patrol", start + Vector3.RIGHT * 1.75, "first.front")
	var behind := combat.forces.spawn_enemy("soldier", "patrol", "patrol", start + Vector3.RIGHT * 3.1, "first.behind")
	check(not front.is_empty() and not behind.is_empty(), "Both soldiers start on legally occupied floor.")
	if not front.is_empty() and not behind.is_empty():
		for id: String in Rules.WEAPONS:
			var rule: Dictionary = Rules.WEAPONS[id]
			equip(session, id)
			var aim := start + Vector3.RIGHT * 2.2
			var shot := shoot(session, aim)
			var damage := float(front.max_hp) - float(front.hp)
			check(shot.get("hit_id") == front.id and damage >= rule.damage and behind.hp == 15.0,
				"%s hits the near lower body first when aimed at the ground behind it." % id)
			check(is_equal_approx(shot.get("contact_damage", -1.0), damage)
				and shot.get("contact_id") == front.id and shot["impact"].y > 0.0 and shot["impact"].y < 0.22,
				"%s reports the actual lower-body position and applied damage." % id)
			print("FIRST_CONTACT ", {"device": id, "aim": aim, "origin": shot.get("origin"), "impact": shot.get("impact"),
				"kind": shot.get("kind"), "front_hp": front.hp, "behind_hp": behind.hp})
			front.hp = front.max_hp
			shot = shoot(session, combat.forces.aim_position(behind))
			check(shot.get("hit_id") == front.id and front.hp < front.max_hp and behind.hp == 15.0,
				"%s prioritizes the first overlapping torso over the aimed-at body." % id)
			var endpoint: Vector3 = shot["end"]
			check(is_equal_approx(endpoint.distance_to(start + BORE), rule.range),
				"%s preserves the configured three-dimensional endpoint." % id)
			front.hp = front.max_hp
		equip(session, "weapon.pistol")
		var near_side := start + Vector3(2.20, 0.0, 0.33)
		var clear := shoot(session, near_side)
		check(clear.get("hit_id") == "" and front.hp == front.max_hp,
			"A low shot alongside the narrower trouser proxy can pass to the floor.")
		var over := shoot(session, start + Vector3(3.0, 2.7, 0.0))
		check(over.get("hit_id") == "" and behind.hp == 15.0,
			"A genuinely elevated ray is not flattened into either body.")
		combat.forces.unindex(front)
		combat.forces.units.erase(front.id)
		combat.forces.unindex(behind)
		combat.forces.units.erase(behind.id)
	test_wall_and_doors(session, start)
	dispose(session)
	test_shotgun_snapshot()
	test_fitted_desk_contacts()
	print("PLAYER_FIRST_CONTACT ", {"checks": checks, "failures": failures})
	quit(0 if failures == 0 else 1)


func test_wall_and_doors(session: Dictionary, start: Vector3) -> void:
	var world: World = session.world
	var combat: Combat = session.combat
	var crossing := LANE + Vector2i.RIGHT
	var unit := combat.forces.spawn_enemy("soldier", "patrol", "patrol", start + Vector3.RIGHT * 2.6, "first.door")
	check(not unit.is_empty(), "A legal enemy stands on the far side of the door fixture.")
	if unit.is_empty():
		return
	var aim := combat.forces.aim_position(unit)
	for axis: int in [1, 3]:
		for closed: bool in [true, false]:
			world.set_directional_door(crossing, "first.door", axis, closed)
			var shot := shoot(session, aim)
			check(shot.get("hit_id") == unit.id and unit.hp == 13.0,
				"An allied door preserves player pass-through (axis %d, closed %s)." % [axis, closed])
			check((world.trace_hostile_ray(start + BORE, aim).get("kind") == "building") == closed,
				"The same directional edge preserves the hostile rule.")
			unit.hp = unit.max_hp
		world.clear_building(crossing, "first.door")
	world.set_building(crossing, "first.solid", false, true)
	var shot := shoot(session, aim)
	check(shot.get("kind") == "building" and shot.get("contact_id") == "first.solid"
		and shot.get("hard_blocker") and shot.get("contact_damage") == 0.0 and unit.hp == 15.0,
		"A solid office structure stops a player shot without friendly damage.")
	world.clear_building(crossing, "first.solid")
	var rock_cell := Vector2i(34, LANE.y)
	session.run.player = Rules.write_position(world.center(rock_cell + Vector2i.LEFT))
	var rock := shoot(session, world.center(rock_cell) + BORE)
	check(rock.get("kind") == "rock" and rock.get("hard_blocker") and rock.get("contact_damage") == 0.0,
		"Indestructible architectural rock stops the ray without acquiring durability.")


func test_shotgun_snapshot() -> void:
	var session := make_session()
	var world: World = session.world
	var start := world.spawn_position()
	var cell := world.cell_at(start) + Vector2i.DOWN
	session.combat.player_shot_resolved.connect(func(shot: Dictionary): shots.append(shot))
	world.tick_visibility(start, 5.0, 0)
	equip(session, "weapon.shotgun")
	world.dig(cell, world.soil_hp(cell) - 1.0, "horde")
	check(world.soil_hp(cell) == 1.0, "A real destructible foreground cell has one durability before the trigger.")
	var first := shoot(session, world.center(cell) + BORE)
	var pellets: Array = first.get("pellet_contacts", [])
	var damage := 0.0
	for pellet: Dictionary in pellets:
		check(pellet.kind == "soil", "Every pellet uses the obstacle snapshot from before the break.")
		damage += float(pellet.damage)
	check(pellets.size() == 9 and damage == 1.0 and first.get("soil_destroyed") and world.soil_hp(cell) == 0.0,
		"One shotgun trigger resolves all nine rays and applies one shared mining hit.")
	var next := shoot(session, world.center(cell) + BORE)
	var origin: Vector3 = first.get("origin", Vector3.INF)
	var first_impact: Vector3 = first.get("impact", Vector3.INF)
	check(next.has("impact") and origin.distance_to(next["impact"]) > origin.distance_to(first_impact) + 0.2,
		"The next trigger traces the now-open space.")
	dispose(session)


func test_fitted_desk_contacts() -> void:
	var session := make_session(12, 7)
	var world: World = session.world
	var start := Vector3(31.5, 0.0, 122.5)
	var cell := Vector2i(31, 123)
	session.run.player = Rules.write_position(start)
	world.tick_visibility(start, 4.0, 0)
	session.combat.player_shot_resolved.connect(func(shot: Dictionary): shots.append(shot))
	equip(session, "weapon.pistol")
	# This ground aim goes through the outside leg of the office desk.
	var hp := world.soil_hp(cell)
	var shot := shoot(session, Vector3(30.95722, 0.0, 123.71072))
	check(shot.get("kind") == "soil" and shot.get("contact_id") == world.furniture_at(cell).get("id")
		and world.soil_hp(cell) == hp - 1.0, "The first visible leg takes the actual mining hit.")
	check(Vector3(shot.impact).distance_to(Vector3(31.06738, 0.09336, 123.46500)) < 0.002,
		"The speech impact ends on the front triangle of the leg.")
	dispose(session)

	session = make_session(271828, 7)
	world = session.world
	start = Vector3(46.5, 0.0, 9.5)
	session.run.player = Rules.write_position(start)
	world.tick_visibility(start, 4.0, 0)
	session.combat.player_shot_resolved.connect(func(result: Dictionary): shots.append(result))
	equip(session, "weapon.pistol")
	cell = Vector2i(46, 10)
	hp = world.soil_hp(cell)
	shot = shoot(session, Vector3(46.7, 0.243765, 10.06))
	check(shot.get("kind") == "ground" and world.soil_hp(cell) == hp,
		"An open gap between supports leaves the desk undamaged.")
	dispose(session)


func equip(session: Dictionary, id: String) -> void:
	var held: Dictionary = session.combat.weapon_record(session.run)
	var rule: Dictionary = Rules.WEAPONS[id]
	held["content_id"] = id
	held["state"] = {"ammo": rule.magazine, "reserve": rule.reserve, "reload_until": 0, "shot_until": 0, "heat": 0.0}


func shoot(session: Dictionary, target: Vector3, mining := false) -> Dictionary:
	var combat: Combat = session.combat
	var previous := shots.size()
	session.run.tick += 240
	combat.tick = session.run.tick
	combat.step_weapon(session.run, {"fire": true, "aim_world": target, "aim_mining": mining})
	return shots.back() if shots.size() > previous else {}
