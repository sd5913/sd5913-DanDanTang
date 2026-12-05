extends SceneTree

const World := preload("res://scripts/world/world.gd")
const Combat := preload("res://scripts/combat/combat.gd")
const Growth := preload("res://scripts/progression/progression.gd")
const Rules := preload("res://scripts/combat/combat_rules.gd")
const AlertQueue := preload("res://scripts/combat/alerts.gd")

var failures: int = 0
var checks: int = 0


func _initialize() -> void:
	call_deferred("run_scenarios")


func make_session(seed: int = 12, recipe: int = 3) -> Dictionary:
	var field := World.new()
	field.render_geometry = false
	root.add_child(field)
	field.setup(seed, 1, recipe)
	var origin := field.spawn_position()
	var run := {"tick": 0, "seed": seed, "map_instance_id": "test.map", "expedition_id": "test.expedition", "tier": 1,
		"player": Rules.write_position(origin), "aim": Rules.write_position(origin), "gold": 0.0, "hp": 12.0, "max_hp": 12.0}
	var profile: Dictionary = {}
	Growth.new().setup(run, profile)
	var combat := Combat.new()
	root.add_child(combat)
	combat.setup(field, run)
	return {"world": field, "run": run, "combat": combat, "profile": profile}


func dispose(session: Dictionary) -> void:
	session["combat"].free()
	session["world"].free()


func check(condition: bool, message: String) -> void:
	checks += 1
	if not condition:
		failures += 1
		push_error(message)


func advance(session: Dictionary, count: int, input: Dictionary = {}) -> void:
	for ordinal: int in count:
		var run: Dictionary = session["run"]
		run["tick"] = int(run["tick"]) + 1
		session["world"].tick_navigation()
		session["combat"].step(run, input)


func walk_fixture_soldier(session: Dictionary, at: Vector3, squad: String) -> Dictionary:
	var field: World = session.world
	var forces = session.combat.forces
	var cell := field.cell_at(at)
	var radius := float(Rules.ENEMIES["soldier"]["radius"]) * float(forces.TERRAIN_BODY_SCALE)
	if not field.is_walkable(cell):
		return {}
	var starts := []
	for offset: Vector2i in Rules.DIRECTIONS:
		var candidate := cell + offset
		if not field.is_walkable(candidate):
			continue
		var start := field.center(candidate)
		if offset.x != 0:
			start.z = clampf(at.z, float(candidate.y) + 0.12, float(candidate.y) + 0.88)
		else:
			start.x = clampf(at.x, float(candidate.x) + 0.12, float(candidate.x) + 0.88)
		start.y = field.height_at(start)
		if forces.spawn_reason("soldier", "patrol", "patrol", start).is_empty():
			starts.append(start)
	starts.sort_custom(func(a: Vector3, b: Vector3) -> bool: return a.distance_squared_to(at) < b.distance_squared_to(at))
	for start: Vector3 in starts:
		if not field.can_move(start, at, radius):
			continue
		var gap := start.distance_to(at)
		var clear := true
		for station: int in range(1, ceili(gap / 0.04) + 1):
			var sample := start.move_toward(at, float(station) * 0.04)
			if not forces.can_stand(sample, float(Rules.ENEMIES["soldier"]["radius"]), ""):
				clear = false
				break
		if not clear:
			continue
		var body: Dictionary = forces.spawn_enemy("soldier", "patrol", "patrol", start, squad)
		if body.is_empty():
			continue
		for i: int in range(55):
			var point: Vector3 = body.position
			if point.is_equal_approx(at):
				return body
			if not forces.try_move(body, (at - point).limit_length(0.04), session.run):
				return {}
		return {}
	return {}


func run_scenarios() -> void:
	test_mining_and_recovery()
	test_camp_and_snapshot()
	test_waves_and_boss()
	test_weapon_transactions()
	test_tower_groups_and_contact()
	test_boss_attack_and_reward()
	test_breacher_and_demon_attacks()
	test_soil_face_contact()
	test_demon_entry_relocation()
	test_restored_perception_phases()
	test_structure_observer_cache()
	test_combat_alert_priority()
	test_recycled_effects()
	measure_starting_camp_route()
	test_legal_camp_approach()
	print("COMBAT_SCENARIOS ", {"checks": checks, "failures": failures})
	quit(0 if failures == 0 else 1)


func test_mining_and_recovery() -> void:
	var session := make_session()
	var field: World = session["world"]
	var combat: Combat = session["combat"]
	var run: Dictionary = session["run"]
	var origin := field.spawn_position()
	var target := field.cell_at(origin) + Vector2i.DOWN
	check(field.soil_hp(target) == 5.0, "The starting target must have five soil HP.")
	run["aim"] = Rules.write_position(field.surface_center(target))
	advance(session, 76, {"fire": true})
	check(field.soil_hp(target) == 1.0 and float(run["gold"]) == 0.0, "Exactly four pistol hits leave one HP and pay nothing.")
	advance(session, 1, {"fire": true})
	check(field.cell_kind(target) == "ground" and float(run["gold"]) == 2.0, "The fifth pistol hit excavates one tile and pays two gold.")
	var protected_cell := field.cell_at(origin) + Vector2i.UP + Vector2i.RIGHT
	field.tick_visibility(origin, 8.0, int(run["tick"]))
	run["gold"] = int(Rules.BUILDINGS.tower.cost) + int(Rules.BUILDINGS.wall.cost)
	var mounted := combat.command("build_tower", protected_cell, run)
	check(mounted["ok"], "A visible soil cell accepts a tower.")
	if mounted["ok"]:
		var before := combat.structure_at(protected_cell)
		var dug := combat.damage_soil(protected_cell, 100.0, "explosive", run)
		check(not dug["ok"] and field.soil_hp(protected_cell) > 0, "Friendly mounted soil resists explosive damage.")
		var balance := float(run["gold"])
		combat.damage_soil(protected_cell, 100.0, "horde", run)
		advance(session, 1)
		var after := combat.structure_at(protected_cell)
		check(after["support"] == "ground" and before["id"] == after["id"] and float(run["gold"]) == balance,
			"Breaching converts the original tower and pays no mining gold.")
	var wall := combat.command("build_wall", target, run)
	check(wall["ok"], "Adjacent clear ground accepts a wall.")
	if wall["ok"]:
		combat.structures.damage(wall["id"], 4.0, run)
		run["stats"]["wall"] = 1
		advance(session, 1)
		var damaged_hp := float(Rules.BUILDINGS.wall.hp) + Rules.WALL_HP_PER_LEVEL - 4.0
		check(float(combat.structure_at(target)["hp"]) == damaged_hp, "Wall research preserves four HP of existing damage.")
		check(combat.command("toggle_door", target, run)["ok"] and field.is_walkable(target), "An open door is traversable.")
		combat.command("toggle_door", target, run)
		run["player"] = Rules.write_position(field.center(target))
		# This deadline fixture tests the player alone in the doorway.
		combat.forces.camp.next_at = int(run.tick) + Rules.DOOR_TICKS + Rules.SALVAGE_TICKS + 10
		advance(session, 1000)
		check(combat.structure_at(target)["door"] == "closing" and field.is_walkable(target), "Closing waits while a body is in the doorway.")
		run["player"] = Rules.write_position(origin)
		advance(session, 1)
		check(combat.structure_at(target)["door"] == "closed" and not field.is_walkable(target), "The cleared doorway closes naturally.")
		check(combat.command("recover", target, run)["ok"], "The damaged wall can begin recovery from a legal neighboring position.")
		advance(session, Rules.SALVAGE_TICKS)
		var last: Dictionary = run["combat_drops"].back() if not run["combat_drops"].is_empty() else {}
		check(not combat.occupies(target) and last.get("id") == wall["id"] and last.get("state", {}).get("hp") == damaged_hp,
			"Recovery leaves the original damaged card on the ground.")
	dispose(session)


func test_camp_and_snapshot() -> void:
	var session := make_session()
	var combat: Combat = session["combat"]
	var run: Dictionary = session["run"]
	var field: World = session["world"]
	combat.forces.damage_camp(3.0, field.spawn_position(), run)
	check(combat.forces.camp["phase"] == "muster" and combat.forces.garrison().size() == 0
		and combat.forces.camp["raid"].is_empty() and not combat.forces.camp["alarm"].is_empty(),
		"Damage with zero residents starts a camp alarm without creating a phantom raid.")
	advance(session, Rules.FIRST_PRODUCTION)
	var defenders: Array = combat.forces.units.values().filter(func(unit: Dictionary) -> bool:
		return unit.duty == "defense" and unit.source == "camp")
	check(defenders.size() == Rules.RESERVE_BURST and combat.forces.camp["raid"].is_empty(),
		"The emergency cadence produces a real batch that joins the current defense.")
	var snapshot := JSON.parse_string(JSON.stringify(combat.snapshot())) as Dictionary
	var prior_count: int = combat.forces.units.size()
	check(Combat.validate_snapshot(snapshot) and combat.restore(snapshot) and combat.forces.units.size() == prior_count
		and defenders.all(func(defender: Dictionary) -> bool: return combat.forces.units[defender.id].duty == "defense"),
		"The JSON combat snapshot restores the same live defense members.")
	var invalid := snapshot.duplicate(true)
	invalid["version"] = 999
	check(not Combat.validate_snapshot(invalid) and not combat.restore(invalid) and combat.forces.units.size() == prior_count,
		"An unsupported format leaves the current live game unchanged.")
	invalid = snapshot.duplicate(true)
	invalid["forces"]["camp"]["cell"] = {"@cell": [999, 3]}
	check(not Combat.validate_snapshot(invalid) and not combat.restore(invalid) and combat.forces.units.size() == prior_count,
		"An invalid typed coordinate leaves the roster and camp untouched.")
	var sleeping: Dictionary = combat.forces.units[combat.forces.boss_site["unit"]]
	var boss_max := float(sleeping["max_hp"])
	combat.forces.damage_camp(64.0, field.spawn_position(), run)
	check(combat.forces.camp["frenzy"] and sleeping["sleeping"] and sleeping["max_hp"] == boss_max and not sleeping["boosted"],
		"Camp frenzy leaves the sleeping red-zone boss's affiliation and health unchanged.")
	var before_gold := float(run["gold"])
	combat.forces.damage_camp(1000.0, field.spawn_position(), run)
	combat.forces.damage_camp(1000.0, field.spawn_position(), run)
	advance(session, 1)
	check(bool(run["camp_destroyed"]) and float(run["gold"]) == before_gold + 8.0 and combat.forces.units.size() == prior_count,
		"The camp pays once, stops production and keeps surviving units.")
	dispose(session)
	session = make_session()
	combat = session.combat
	combat.forces.camp["wave_number"] = 3
	for index: int in range(Rules.RAIDER_LIMIT):
		var pose: Vector3 = combat.forces.find_rally_slot("soldier")
		var body: Dictionary = combat.forces.spawn_enemy("soldier", "camp", "garrison", pose, "camp.reserve")
		if body.is_empty():
			check(false, "The prepared muster must consist of 50 real legal bodies.")
			dispose(session)
			return
	advance(session, 1)
	var roster: Array = combat.forces.camp["raid"].duplicate()
	var formed := JSON.parse_string(JSON.stringify(combat.snapshot())) as Dictionary
	check(roster.size() == Rules.RAIDER_LIMIT and combat.restore(formed) and combat.forces.camp["raid"] == roster
		and roster.all(func(id: String) -> bool: return combat.forces.units.has(id) and combat.forces.units[id].duty == "raid"),
		"A separate calm 50-person expedition snapshot retains the original roster of physical raid members.")
	dispose(session)


func test_waves_and_boss() -> void:
	var session := make_session()
	var field: World = session["world"]
	var combat: Combat = session["combat"]
	var run: Dictionary = session["run"]
	var choices := field.landing_candidates(field.spawn_position())
	check(not choices.is_empty(), "The actual map yields at least one evacuation site.")
	if not choices.is_empty():
		var origin := field.center(choices[0])
		combat.spawn_wave("pioneer", 14, origin)
		combat.spawn_wave("pioneer", 14, origin)
		advance(session, 600)
		var wave: Dictionary = combat.forces.waves["pioneer"]
		check(wave["count"] == 14 and int(wave["spawned"]) >= 6 and int(wave["spawned"]) <= 14,
			"A duplicate pioneer request leaves one finite staggered source.")
	var demons := field.demon_spawn_cells(field.cell_at(field.spawn_position()), field.spawn_position())
	var available := demons.filter(func(entry: Vector2i) -> bool: return field.is_walkable(entry) and not combat.bodies_in_cell(entry, run))
	check(not available.is_empty(), "There is a clear demon entrance after the test's pioneer wave.")
	if not available.is_empty():
		var place := field.center(available[0])
		combat.spawn_wave("demon", 1, place)
		combat.spawn_wave("demon", 1, place)
		advance(session, 5)
		check(combat.forces.waves["demon"]["spawned"] == 1, "Demon arrival has one persistent source and one actual actor.")
		if not combat.forces.waves["demon"]["ids"].is_empty():
			var die: String = combat.forces.waves["demon"]["ids"][0]
			var before := float(run["gold"])
			combat.forces.damage_enemy(die, 1000.0, "player", place, run)
			check(float(run["gold"]) == before and combat.forces.waves["demon"]["killed"] == 1,
				"The demon remains killable without paying regular kill gold.")
	var status: Dictionary = combat.forces.boss_site
	check(not status.is_empty() and combat.forces.units[status["unit"]]["sleeping"], "The seeded red zone has a sleeping boss.")
	dispose(session)


func test_weapon_transactions() -> void:
	var session := make_session()
	var run: Dictionary = session["run"]
	var profile: Dictionary = session["profile"]
	var field: World = session["world"]
	var combat: Combat = session["combat"]
	var growth := Growth.new()
	var part := growth.add_drop(run, {"content_id": "blueprint.smg.i", "source_id": "fixture.smg.i", "position": run["player"]})
	var pickup := growth.command("collect_nearby", {"item_ids": [part["id"]]}, run, profile)
	check(bool(pickup["ok"]) and run["equipped"].has("2"), "A physically collected component grants the finite trial weapon.")
	if run["equipped"].has("2"):
		run["weapon_slot"] = 2
		var state: Dictionary = run["items"][run["equipped"]["2"]]["state"]
		var target := field.cell_at(field.spawn_position()) + Vector2i.DOWN
		run["aim"] = Rules.write_position(field.surface_center(target))
		var specification: Dictionary = Rules.WEAPONS["weapon.smg"]
		var magazine: int = specification.magazine
		var reserve: int = specification.reserve
		var reload_ticks: int = specification.reload_ticks
		advance(session, 1 + (magazine - 1) * int(specification.cooldown_ticks), {"fire": true})
		check(state["ammo"] == 0 and state["reserve"] == reserve, "A complete SMG magazine leaves the finite reserve untouched.")
		advance(session, 1, {"reload": true})
		check(state["reload_until"] == int(run["tick"]) + reload_ticks, "An explicit reload schedules the configured fixed ticks.")
		advance(session, reload_ticks)
		check(state["ammo"] == magazine and state["reserve"] == reserve - magazine and state["reload_until"] == 0,
			"Reload moves only the actual rounds from reserve once.")
	var craft_cell := field.cell_at(field.spawn_position()) + Vector2i.RIGHT
	if field.cell_kind(craft_cell) == "soil":
		field.dig(craft_cell, 100.0, "horde")
	field.tick_visibility(field.spawn_position(), 8.0, run["tick"])
	run["gold"] = int(Rules.BUILDINGS.base.cost) + int(Combat.Content.CONSUMABLES["item.explosive"])
	var base := combat.command("build_base", craft_cell, run)
	check(base["ok"], "A base can be purchased beside the starting pad.")
	if base["ok"]:
		var bought := growth.command("craft", {"id": "item.explosive", "base_position": run["player"], "drop_position": run["player"]}, run, profile)
		check(bought["ok"] and run["gold"] == 0, "Paid crafting delivers one finite explosive.")
		if bought["ok"]:
			var delivery: Array = run["items"].values().filter(func(item: Dictionary) -> bool: return item.get("content_id") == "item.explosive" and item.get("location") == "ground")
			check(delivery.size() == 1, "Base crafting creates a single item at its reachable delivery point.")
			if not delivery.is_empty():
				growth.command("collect_nearby", {"item_ids": [delivery[0]["id"]]}, run, profile)
			var bag: Array = run["items"].values().filter(func(item: Dictionary) -> bool: return item.get("content_id") == "item.explosive" and item.get("location") == "bag")
			check(bag.size() == 1, "A crafted explosive has one physical bag position.")
			var aim := field.cell_at(field.spawn_position()) + Vector2i.RIGHT * 2
			var before := combat.serial
			var preview := combat.explosive_preview(aim, run)
			check(preview["ok"] and preview["path"].size() > 1 and preview["path"][-1].is_equal_approx(preview["impact"]) and preview["radius"] == 1.5,
				"The explosive preview uses its actual traced path and impact radius.")
			check(combat.serial == before and combat.jobs.is_empty() and not combat.bag_explosive_id(run).is_empty(),
				"Previewing a throw consumes nothing and leaves no projectile or generated identity.")
			var tossed := combat.command("throw_explosive", aim, run)
			check(tossed["ok"] and combat.jobs.size() == 1 and not combat.command("throw_explosive", aim, run)["ok"],
				"A successful throw consumes the one item and creates exactly one flight.")
			var payload := JSON.parse_string(JSON.stringify(combat.snapshot())) as Dictionary
			check(combat.restore(payload) and combat.jobs.size() == 1, "A flight roundtrips through the combat checkpoint.")
			advance(session, 57)
			check(combat.jobs.is_empty(), "The restored explosive detonates once and leaves no active flight.")
	dispose(session)


func test_tower_groups_and_contact() -> void:
	var session := make_session()
	var field: World = session["world"]
	var combat: Combat = session["combat"]
	var run: Dictionary = session["run"]
	# Prepare a same-level fixture without changing the gameplay layout recipe.
	for x: int in range(26, 35):
		for z: int in range(120, 127):
			var cell := Vector2i(x, z)
			if field.cell_kind(cell) == "soil":
				field.dig(cell, 100.0, "horde")
	var tower_cell := Vector2i(30, 124)
	var wall_cell := Vector2i(30, 122)
	field.tick_visibility(field.spawn_position(), 10.0, 0)
	run["gold"] = int(Rules.BUILDINGS.tower.cost) + int(Rules.BUILDINGS.wall.cost)
	var tower := combat.command("build_tower", tower_cell, run)
	check(tower["ok"], "The lit same-platform fixture accepts a tower.")
	if tower["ok"]:
		var fire_cells := [Vector2i(-1, 0), Vector2i(-2, 0), Vector2i(-2, 1), Vector2i(-1, 1)]
		var gold_cells := [Vector2i(1, 0), Vector2i(2, 0), Vector2i(3, 0), Vector2i(4, 0)]
		for pair: Array in [["fire", fire_cells], ["gold", gold_cells]]:
			var index := 0
			for offset: Vector2i in pair[1]:
				var card := {"kind": "module", "content_id": "module." + String(pair[0]), "id": "fixture.%s.%d" % [pair[0], index], "tower_id": tower["id"]}
				var preview: Dictionary = combat.structures.module_placement_preview(tower_cell + offset, card)
				if index == 3:
					var expected := "square" if pair[0] == "fire" else "line"
					check(preview.get("shape") == expected and preview.get("host_cell") == tower_cell and preview.get("cells", []).size() == 4
						and not combat.structures.modules.has(tower_cell + offset), "Completing the module group previews the same shape without occupying its tile.")
				var installed := combat.apply_card(tower_cell + offset, card, run)
				check(installed["ok"], "A visible free cell accepts module %s at %s: %s" % [pair[0], tower_cell + offset, installed.get("reason", "")])
				index += 1
		var groups: Dictionary = combat.structure_at(tower_cell)["groups"]
		check(groups.get("fire") == "square" and groups.get("gold") == "line", "The two independent four-cell groups activate the correct shapes.")
		var blocked := combat.apply_card(tower_cell + Vector2i.UP, {"id": "fixture.water", "kind": "module", "content_id": "module.water", "tower_id": tower["id"]}, run)
		check(not blocked["ok"], "A third different group is rejected without disturbing the existing two.")
		run["stats"]["speed"] = 3
		var incompatible := combat.apply_card(tower_cell, {"id": "fixture.extractor", "kind": "form", "content_id": "form.extractor"}, run)
		check(not incompatible["ok"], "A module-incompatible upgrade preserves the original tower and modules.")
		var saved := JSON.parse_string(JSON.stringify(combat.snapshot())) as Dictionary
		check(combat.restore(saved) and combat.structure_at(tower_cell)["groups"].size() == 2, "Connected modules maintain their effects after a JSON save.")
	var wall := combat.command("build_wall", wall_cell, run)
	check(wall["ok"], "The crowd fixture accepts a neighboring wall.")
	if wall["ok"]:
		run["stats"]["wall"] = 5
		if tower["ok"]:
			combat.structures.by_id[tower["id"]]["recover_at"] = 90000
		var cell: Vector3 = field.center(wall_cell)
		var contact_z: float = cell.z + 0.61
		var rear_z: float = cell.z + 0.94
		for offset: float in [-0.30, -0.10, 0.10, 0.30]:
			var body: Dictionary = combat.forces.spawn_enemy("soldier", "patrol", "patrol", Vector3(cell.x + offset, cell.y, contact_z), "contact")
			if not body.is_empty():
				body["siege"] = wall["id"]
		var rear: Dictionary = combat.forces.spawn_enemy("soldier", "patrol", "patrol", Vector3(cell.x, cell.y, rear_z), "contact")
		if not rear.is_empty():
			rear["siege"] = wall["id"]
		advance(session, 20)
		var wall_hp := float(combat.structure_at(wall_cell)["hp"])
		check(wall_hp == float(Rules.BUILDINGS.wall.hp) + 5 * Rules.WALL_HP_PER_LEVEL - 4.0, "Four physically close front units hit together while the rear body contributes nothing.")
	dispose(session)


func measure_starting_camp_route() -> void:
	for seed: int in [12, 38, 515, 60]:
		var session := make_session(seed, 4)
		var field: World = session["world"]
		var run: Dictionary = session["run"]
		var origin: Vector3 = field.spawn_position()
		field.tick_visibility(origin, 3.5, 0)
		run["aim"] = Rules.write_position(session.combat.forces.camp_point())
		advance(session, 500, {"fire": true})
		check(float(run["camp_hp"]) == float(run["camp_max_hp"]), "Blind pistol fire from the start cannot damage the frontier camp on seed %d." % seed)
		print("START_CAMP_ROUTE ", {"seed": seed, "tick": run["tick"], "hp": run["camp_hp"], "player_hp": run["hp"],
			"visible": field.is_cell_visible(field.cell_at(field.camp_position())), "departed": run["combat_status"]["departed"]})
		dispose(session)


func test_legal_camp_approach() -> void:
	var session := make_session()
	var field: World = session["world"]
	var run: Dictionary = session["run"]
	var combat: Combat = session["combat"]
	var spawn := field.cell_at(field.spawn_position())
	var camp := field.cell_at(field.camp_position())
	var search: Array[Vector2i] = [spawn]
	var parent := {spawn: Rules.NO_CELL}
	var index := 0
	var flank := Rules.NO_CELL
	while index < search.size():
		var here := search[index]
		index += 1
		var position := field.center(here)
		if here.distance_squared_to(camp) <= 9 and field.clear_ray(position + Vector3.UP * 0.46, field.camp_position() + Vector3.UP * 0.54):
			flank = here
			break
		for direction: Vector2i in Rules.DIRECTIONS:
			var next := here + direction
			if not parent.has(next) and field.can_move(position, field.center(next), 0.18):
				search.append(next)
				parent[next] = here
	check(flank != Rules.NO_CELL, "The opening rock preserves an actual short walking route to an exposed camp angle.")
	if flank != Rules.NO_CELL:
		var lane: Array[Vector2i] = []
		var next := flank
		while next != Rules.NO_CELL:
			lane.push_front(next)
			next = parent[next]
		var walked := true
		for point: Vector2i in lane:
			var to := field.center(point)
			var before := Rules.read_position(run["player"])
			while before.distance_to(to) > 0.048:
				var after := before.move_toward(to, 0.05)
				if not field.can_move(before, after, 0.18) or combat.blocks_movement(before, after):
					walked = false
					break
				after.y = field.height_at(after)
				run["player"] = Rules.write_position(after)
				before = after
				advance(session, 1)
			if not walked:
				break
		check(walked, "The player can follow the alternate route at normal speed while combat keeps ticking.")
		if walked:
			var aim: Vector3 = field.camp_position()
			field.tick_visibility(Rules.read_position(run["player"]), 3.5, run["tick"])
			run["aim"] = Rules.write_position(aim)
			var guards: int = combat.forces.garrison().size()
			advance(session, 1, {"fire": true})
			var defense: Array = combat.forces.units.values().filter(func(unit: Dictionary) -> bool:
				return unit.source == "camp" and unit.duty == "defense")
			check(float(run["camp_hp"]) < float(run["camp_max_hp"]) and defense.size() == guards
				and not combat.forces.camp["alarm"].is_empty() and combat.forces.camp["raid"].is_empty(),
				"From the legal flank the starting pistol can damage camp and provokes the actual existing roster.")
			print("CAMP_FLANK ", {"steps": lane.size() - 1, "cell": flank, "guards": guards, "camp_hp_after_first_shot": run["camp_hp"]})
	dispose(session)


func test_boss_attack_and_reward() -> void:
	var session := make_session()
	var field: World = session["world"]
	var run: Dictionary = session["run"]
	var combat: Combat = session["combat"]
	var site: Dictionary = combat.forces.boss_site
	if site.is_empty():
		check(false, "A boss challenge is required on this map.")
		dispose(session)
		return
	var cell: Vector2i = site["cell"]
	var owner: String = site["unit"]
	var stand := field.center(cell + Vector2i.LEFT)
	run["player"] = Rules.write_position(stand)
	field.tick_visibility(stand, 4.0, 0)
	check(combat.command("activate_boss", cell, run)["ok"], "A nearby player can activate the dormant boss through its real command.")
	advance(session, 110)
	var body: Dictionary = combat.forces.units[owner]
	var attack: Dictionary = body["swing"]
	check(attack.get("kind") == "major" and float(run["hp"]) == 12.0, "The boss locks a lane with a windup before applying any damage.")
	if attack.get("kind") == "major":
		var json := JSON.parse_string(JSON.stringify(combat.snapshot())) as Dictionary
		check(combat.restore(json), "The announced attack survives its JSON save and restore.")
		var dodged := field.center(cell + Vector2i.DOWN * 2)
		run["player"] = Rules.write_position(dodged)
		advance(session, 220)
		var after: Dictionary = combat.forces.units[owner]
		check(float(run["hp"]) == 12.0 and after["phase"] == "recover" and int(after["recover_until"]) > int(run["tick"]) + 220,
			"Leaving the locked lane avoids the charge and exposes the boss recovery window.")
	var before := run["combat_drops"].size() as int
	combat.forces.damage_enemy(owner, 999.0, "tower", stand, run)
	combat.forces.damage_enemy(owner, 999.0, "tower", stand, run)
	check(run["combat_drops"].size() == before + site["reward_ids"].size() + 1 and run["warden_defeated"], "Defeating the boss pays the previewed rewards and physical title once.")
	var saved := JSON.parse_string(JSON.stringify(combat.snapshot())) as Dictionary
	check(combat.restore(saved) and not combat.forces.units.has(owner), "The defeated boss stays cleared on reload.")
	dispose(session)


func test_breacher_and_demon_attacks() -> void:
	var session := make_session()
	var field: World = session["world"]
	var run: Dictionary = session["run"]
	var combat: Combat = session["combat"]
	var source := field.spawn_position()
	var initial := source + Vector3.BACK * 0.30
	var target := field.cell_at(source) + Vector2i.DOWN
	var target_pos := field.center(target)
	run["player"] = Rules.write_position(field.north_position())
	var ordinary: Dictionary = combat.forces.spawn_enemy("soldier", "main", "incursion", initial, "fixture.breach")
	if not ordinary.is_empty():
		ordinary["event_goal"] = target_pos
	advance(session, 110)
	check(not ordinary.is_empty() and field.soil_hp(target) == 5.0, "An ordinary horde member cannot excavate its marked goal.")
	if not ordinary.is_empty():
		combat.forces.damage_enemy(ordinary["id"], 999.0, "enemy", initial, run)
	var sapper: Dictionary = combat.forces.spawn_enemy("sapper", "pioneer", "incursion", initial, "fixture.breach")
	if not sapper.is_empty():
		sapper["event_goal"] = target_pos
	var maximum := 0.0
	if not sapper.is_empty():
		var prior: Vector3 = sapper["position"]
		for ordinal: int in 220:
			advance(session, 1)
			var next: Vector3 = sapper["position"]
			maximum = maxf(maximum, prior.distance_to(next))
			prior = next
	check(not sapper.is_empty() and field.cell_kind(target) == "ground" and run["gold"] == 0.0 and combat.metrics_snapshot().get("soil_destroyed", 0) == 1,
		"A live sapper performs the dig windups and excavates one reachable cell without mine payout.")
	check(maximum > 0.0 and maximum <= 0.06, "An actual sapper advances through the excavated face in bounded substeps.")
	dispose(session)

	session = make_session()
	field = session["world"]
	run = session["run"]
	combat = session["combat"]
	source = field.spawn_position()
	run["player"] = Rules.write_position(field.north_position())
	combat.spawn_wave("demon", 1, source)
	var opponent: Dictionary = combat.forces.spawn_enemy("soldier", "patrol", "patrol", source + Vector3.RIGHT * 0.92, "fixture.crossfire")
	advance(session, 540)
	var metrics := combat.metrics_snapshot()
	check(not opponent.is_empty() and int(metrics["demon_vs_enemy_hits"]) > 0 and int(metrics["enemy_vs_demon_hits"]) > 0,
		"Both opposing factions observe and land attacks through the regular actor loop.")
	check(not combat.forces.units.has(opponent.get("id", "")) and float(run["gold"]) == 0.0,
		"A soldier killed by the demon yields no player gold.")
	dispose(session)


func test_soil_face_contact() -> void:
	var session := make_session()
	var field: World = session.world
	var run: Dictionary = session.run
	var combat: Combat = session.combat
	var spawn := field.spawn_position()
	var cell := field.cell_at(spawn) + Vector2i.DOWN
	var beside := spawn + Vector3.BACK * 0.20
	var target := field.center(cell)
	run.player = Rules.write_position(field.north_position())
	var demon: Dictionary = combat.forces.spawn_enemy("demon", "demon", "incursion", beside, "fixture.soil-face")
	check(not demon.is_empty(), "Demon fits at the actual 0.30-unit soil-face contact point.")
	if not demon.is_empty():
		var old_reach := field.can_dig_from(beside, cell, 0.27)
		var blocked_step := not field.can_move(beside, spawn + Vector3.BACK * 0.23, 0.40 * 0.72)
		check(not old_reach and blocked_step and combat.forces.touches_soil_face(demon, cell),
			"The large collider can begin digging at feasible contact, without crossing its collision limit.")
		var remote := field.cell_at(spawn) + Vector2i.UP + Vector2i.RIGHT
		check(field.soil_hp(remote) > 0.0 and not combat.forces.touches_soil_face(demon, remote),
			"A diagonal soil cell cannot be struck from this approach.")
		combat.forces.plan_motion(demon, target, run, int(demon.serial))
		check(demon.swing.get("kind") == "soil" and demon.swing.get("cell") == cell,
			"A genuine approach acquires the adjacent face and starts the full windup.")
		var windup: int = Rules.ENEMIES.demon.windup
		advance(session, windup - 1)
		check(field.soil_hp(cell) == 5.0 and demon.position.is_equal_approx(beside),
			"Before the normal windup completes the actor stays outside and deals no damage.")
		advance(session, 1)
		check(field.cell_kind(cell) == "ground" and demon.position.is_equal_approx(beside) and float(run.gold) == 0.0,
			"The same physical contact lands at windup completion, with no movement through soil or mining payout.")
	dispose(session)

	session = make_session()
	field = session.world
	run = session.run
	combat = session.combat
	run.player = Rules.write_position(field.north_position())
	var rear := field.spawn_position() + Vector3.BACK * 0.25
	var sapper: Dictionary = combat.forces.spawn_enemy("sapper", "pioneer", "incursion", rear, "fixture.soil-face")
	check(not sapper.is_empty(), "Existing sapper fixture begins in its ordinary 0.27-unit reach.")
	if not sapper.is_empty():
		combat.forces.plan_motion(sapper, field.center(cell), run, int(sapper.serial))
		check(sapper.swing.get("kind") == "soil", "An unobstructed sapper keeps its former hand reach.")
		var front := rear + Vector3(0.07, 0, 0.16)
		var blocker: Dictionary = combat.forces.spawn_enemy("soldier", "fixture", "garrison", front, "fixture.soil-face")
		check(field.can_move(front, front, 0.115 * 0.72) and not blocker.is_empty()
			and not combat.forces.touches_soil_face(sapper, cell),
			"A physically placed front body cuts off a rear sapper's access to the face.")
		advance(session, int(Rules.ENEMIES.sapper.windup))
		check(field.soil_hp(cell) == 5.0, "A body that enters during windup also prevents impact through it.")
	dispose(session)


func test_demon_entry_relocation() -> void:
	var session := make_session()
	var field: World = session["world"]
	var run: Dictionary = session["run"]
	var combat: Combat = session["combat"]
	var origin := field.spawn_position()
	var entries := field.demon_spawn_cells(field.cell_at(origin), origin)
	check(entries.size() >= 2, "Demon arrival has true alternate ground entrances on the seeded map.")
	if entries.size() >= 2:
		var blocked := field.center(entries[0])
		var alternate := field.center(entries[1])
		run["player"] = Rules.write_position(blocked)
		combat.spawn_wave("demon", 1, blocked)
		var before := combat.wave_status("demon")
		check(before["spawned"] == 0 and before["reason"] == "entry_occupied", "A player occupying the announced entrance prevents any birth.")
		var redirected := combat.redirect_demon(alternate, 500)
		check(redirected and combat.wave_status("demon")["id"] == before["id"] and combat.wave_status("demon")["next_at"] == 500,
			"Relocation preserves the source's identity and the announced alternate warning deadline.")
		run["player"] = Rules.write_position(origin)
		advance(session, 499)
		check(combat.wave_status("demon")["spawned"] == 0, "The relocated warning grants the complete 500-tick lead time.")
		var saved := JSON.parse_string(JSON.stringify(combat.snapshot())) as Dictionary
		check(combat.restore(saved) and combat.wave_status("demon")["next_at"] == 500, "The re-warning persists its original deadline through JSON save.")
		advance(session, 1)
		var after := combat.wave_status("demon")
		check(after["spawned"] == 1 and after["cell"] == entries[1] and after["id"] == before["id"], "The one actual demon arrives at the advertised alternate cell.")
		check(not combat.redirect_demon(blocked, 1000), "A born demon cannot be relocated or duplicated.")
	dispose(session)


func test_restored_perception_phases() -> void:
	var session := make_session()
	var combat: Combat = session["combat"]
	for unit: Dictionary in combat.forces.units.values():
		unit["next_look"] = 0
	var saved := JSON.parse_string(JSON.stringify(combat.snapshot())) as Dictionary
	check(combat.restore(saved), "An older checkpoint can contain simultaneous overdue sight checks.")
	advance(session, 1)
	var phases: Dictionary = {}
	for unit: Dictionary in combat.forces.units.values():
		if not unit["sleeping"]:
			var phase := int(unit["next_look"]) % Rules.VISION_TICKS
			phases[phase] = true
	check(phases.size() >= Rules.VISION_TICKS / 2, "Restored sight checks rejoin their individual fixed phases in one tick.")
	dispose(session)


func test_structure_observer_cache() -> void:
	var session := make_session()
	var field: World = session.world
	var combat: Combat = session.combat
	var run: Dictionary = session.run
	var origin := field.center(Vector2i(31, 119))
	run.player = Rules.write_position(field.north_position())
	var right: Dictionary = combat.structures.create_building("tower", Vector2i(33, 119), "sight.right", "sight.right", {}, run)
	var left: Dictionary = combat.structures.create_building("tower", Vector2i(29, 119), "sight.left", "sight.left", {}, run)
	var outer: Dictionary = combat.structures.create_building("tower", Vector2i(38, 118), "sight.outer", "sight.outer", {}, run)
	var soldier: Dictionary = combat.forces.spawn_enemy("soldier", "patrol", "patrol", origin, "sight.test")
	check(not soldier.is_empty() and right.support == "ground" and left.support == "ground" and outer.support == "ground",
		"The observation fixture fits on three real flat ground positions.")
	if soldier.is_empty():
		dispose(session)
		return
	var id: String = soldier.id
	var initial_candidates: Array = combat.forces.structures_in_sight_sector(origin)
	check(initial_candidates == [right, left], "Local candidates omit the far structure and keep insertion order.")
	combat.forces.observe(soldier, run)
	check(soldier.siege == right.id, "Equidistant clear targets still choose the first inserted structure.")
	soldier.siege = ""
	var snapshot := JSON.parse_string(JSON.stringify(combat.snapshot())) as Dictionary
	var unchanged_revision := field.terrain_revision
	var crossed := true
	for stride: int in 60:
		if not combat.forces.try_move(soldier, Vector3.RIGHT * 0.05, run):
			crossed = false
			break
	var moved: Vector3 = soldier.position
	var moved_candidates: Array = combat.forces.structures_in_sight_sector(moved)
	check(crossed and field.cell_at(moved) == Vector2i(34, 119) and field.terrain_revision == unchanged_revision
		and moved_candidates == [right, left, outer], "Normal substeps across the observer sector refresh its geometric candidates.")
	combat.structures.remove_building(right)
	combat.forces.observe(soldier, run)
	check(soldier.siege == outer.id, "An actual removal invalidates cached targets and the next visible tower is chosen.")
	check(combat.restore(snapshot), "The complete observation checkpoint can reload over the modified field.")
	var restored: Dictionary = combat.forces.units[id]
	combat.forces.observe(restored, run)
	check(restored.siege == right.id and field.cell_at(restored.position) == Vector2i(31, 119),
		"Reloaded structures and unit pose restore the original equidistant observation order.")
	dispose(session)


func test_combat_alert_priority() -> void:
	var session := make_session()
	var field: World = session["world"]
	var combat: Combat = session["combat"]
	var run: Dictionary = session["run"]
	var origin := field.spawn_position()
	var spawn := field.cell_at(origin)
	var walls: Array[String] = []
	var cells: Array[Vector2i] = [spawn + Vector2i.LEFT, spawn + Vector2i.RIGHT]
	for cell: Vector2i in cells:
		if field.cell_kind(cell) == "soil":
			field.dig(cell, 100.0, "horde")
	field.tick_visibility(origin, 8.0, run["tick"])
	run["gold"] = 2 * int(Rules.BUILDINGS.wall.cost)
	for cell: Vector2i in cells:
		var placed := combat.command("build_wall", cell, run)
		if placed["ok"]:
			walls.append(placed["id"])
	check(walls.size() == 2, "Two legal walls sit at separate threatened positions.")
	if walls.size() == 2:
		combat.structures.damage(walls[0], 1.0, run)
		combat.structures.damage(walls[0], 1.0, run)
		combat.structures.damage(walls[1], 1.0, run)
		var west := combat.pop_alert()
		var east := combat.pop_alert()
		check(west.get("kind") == "wall_under_attack" and west.get("direction") == "西" and west.get("count") == 2
			and east.get("kind") == "wall_under_attack" and east.get("direction") == "东" and east.get("count") == 1,
			"Repeated nearby contact merges by position while a second wall stays independently reportable.")
		combat.structures.damage(walls[0], 100.0, run)
		combat.structures.damage(walls[1], 100.0, run)
	combat.alert(run, "evacuation_arrived", origin, "直升机抵达")
	combat.credit(run, 1.0, "production")
	run["hp"] = 4.0
	combat.damage_player(1.0, origin + Vector3.RIGHT, run, "soldier")
	var critical := combat.pop_alert(41)
	check(critical.get("kind") == "player_low" and critical.get("priority") == 50 and not critical.has("key"),
		"Real critical damage takes priority and exposes only a coarse direction.")
	check(combat.pop_alert(51).is_empty(), "A current critical alert prevents all lower notices from preempting it.")
	if walls.size() == 2:
		var west := combat.pop_alert(40)
		var east := combat.pop_alert(40)
		check(west.get("kind") == "wall_breached" and east.get("kind") == "wall_breached" and west.get("id") != east.get("id")
			and run.get("structure_losses", {}).get("wall") == 2, "Simultaneous genuine breaches retain separate FIFO alerts and loss accounting.")
	check(combat.pop_alert().get("kind") == "evacuation_arrived" and combat.pop_alert().get("kind") == "gain", "Evacuation precedes ordinary income.")
	var snapshot := combat.snapshot()
	check(not snapshot.has("alerts") and not run.has("combat_alert"), "Transient presentation alerts leave the checkpoint schema unchanged.")
	var queue := AlertQueue.new()
	for index: int in AlertQueue.CAPACITY + 3:
		queue.post("gain", Vector2i(index, 0), 0, "金币已入账", "")
	queue.post("base_lost", Vector2i.ONE, 0, "基地停产", "东")
	check(queue.queue.size() == AlertQueue.CAPACITY and queue.pop(0, 30).get("kind") == "base_lost", "High urgency can evict a low-priority entry in a full bounded queue.")
	queue.post("ranged_windup", Vector2i.ONE, 0, "远程敌人正在瞄准", "东")
	check(queue.pop(120, 31).is_empty(), "An obsolete projectile warning expires while lower alerts wait.")
	dispose(session)


func test_recycled_effects() -> void:
	var session := make_session()
	var field: World = session["world"]
	var combat: Combat = session["combat"]
	var origin := field.spawn_position()
	var fx = combat.visuals
	fx.pulse(origin, 0.4, Color.ORANGE, 0, 1)
	fx.damage_text(origin, 1.0, 0, Color.WHITE)
	var first: MeshInstance3D = fx.effects[0]["node"]
	var label: Label3D = fx.floaters[field.cell_at(origin)]["node"]
	advance(session, 40)
	fx.advance_effects(false)
	check(not first.visible and not label.visible, "Expired transient records hide their reusable visuals.")
	fx.tracer(origin, origin + Vector3.RIGHT * 0.3, Color.YELLOW, 40, 5)
	fx.damage_text(origin, 2.0, 40, Color.WHITE)
	check(fx.effects[0]["node"] == first and fx.floaters[field.cell_at(origin)]["node"] == label and label.text == "2"
		and first.visible and label.visible, "New effects reuse available nodes and reset their presentation.")
	dispose(session)
