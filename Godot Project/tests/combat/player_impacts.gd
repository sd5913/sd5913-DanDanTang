extends "res://tests/combat/combat_scenarios.gd"

const Art := preload("res://scripts/core/art.gd")

var shots: Array[Dictionary] = []
var rule_trace: Array = []
var ambient_sounds: Array[String] = []


func run_scenarios() -> void:
	var session := make_session(12)
	var world: World = session.world
	var combat: Combat = session.combat
	var run: Dictionary = session.run
	combat.player_shot_resolved.connect(func(shot: Dictionary): shots.append(shot))
	combat.visuals.sound_requested.connect(func(sound: String): ambient_sounds.append(sound))
	var start := world.spawn_position()
	world.tick_visibility(start, 3.5, 0)
	var ore := world.cell_at(start) + Vector2i.DOWN
	for index in 5:
		var shot := shoot(session, world.surface_center(ore), true)
		var cue := "soil_break" if index == 4 else "soil"
		check(shot.get("impact_cue") == cue and shot.get("impact_fx_queued", false),
			"A visible mining impact distinguishes a chip from the final break.")
		rule_trace.append([world.soil_hp(ore), run.gold])
	check(ambient_sounds.is_empty(), "The direct mining route dispatches no duplicate environment sound.")

	# Buy a wall on the tile just opened and fire through it.
	run.gold = 65
	var wall := combat.command("build_wall", ore, run)
	check(wall.ok and run.gold == 40, "A real wall consumes 25 funds on the excavated tile.")
	if wall.ok:
		var beyond := shoot(session, world.center(ore) + Vector3(0, Art.PLAYER_BORE_HEIGHT, 1))
		check(beyond.kind == "soil" and beyond.get("impact_cue") == "soil" and wall.structure.hp == wall.structure.max_hp,
			"An allied wall allows fire through to the soil behind it.")
		world.tick_visibility(start, 0.5, run.tick)
		var blind := shoot(session, world.center(ore) + Vector3(0, Art.PLAYER_BORE_HEIGHT, 1))
		check(blind.soil_damaged and blind.get("contact_feedback") and not blind.get("contact_visible")
			and blind.get("impact_cue") == "soil" and blind.get("impact_fx_queued", false)
			and not world.is_cell_visible(blind.terrain.cell),
			"A real off-scout soil hit has feedback without scouting the cell.")
		world.tick_visibility(start, 3.5, run.tick)
		rule_trace.append([wall.id, wall.structure.hp, run.gold])
		combat.structures.remove_building(wall.structure)
	var base := combat.command("build_base", ore, run)
	check(base.ok and run.gold == 0, "A paid base consumes the remaining 40 funds on the cleared tile.")
	if base.ok:
		var blocked := shoot(session, world.center(ore) + Vector3(0, Art.PLAYER_BORE_HEIGHT, 1))
		check(blocked.kind == "building" and blocked.get("impact_cue") == "wall" and base.structure.hp == base.structure.max_hp,
			"A solid building intercepts the shot without taking friendly damage.")
		rule_trace.append([base.id, base.structure.hp, run.gold])
		combat.structures.remove_building(base.structure)

	var lane := Vector2i(29, 122)
	for x in range(29, 34):
		var cell := Vector2i(x, lane.y)
		if world.cell_kind(cell) == "soil":
			world.dig(cell, world.soil_hp(cell), "horde")
	var player := world.center(lane)
	run.player = Rules.write_position(player)
	world.tick_visibility(player, 8.0, run.tick)
	var unit := combat.forces.spawn_enemy("soldier", "impact_test", "patrol", world.center(lane + Vector2i.RIGHT * 3), "impact.soldier")
	check(not unit.is_empty(), "The enemy is placed in a legal flat firing lane.")
	if not unit.is_empty():
		var aim := combat.forces.aim_position(unit)
		check(unit.hp == 15.0, "The ordinary soldier spawns with the approved 15 HP.")
		var hit_damage := float(Rules.WEAPONS["weapon.pistol"].damage)
		var body_hp := float(unit.hp)
		var bullets := ceili(body_hp / hit_damage)
		for i in bullets:
			var scouted := i != 1
			var lethal := i == bullets - 1
			var visible_nonlethal := scouted and not lethal
			world.tick_visibility(player, 8.0 if scouted else 0.5, run.tick)
			var shot := shoot(session, aim)
			var expected := "kill" if lethal else "body_hit"
			check(shot.hit_id == unit.id and shot.get("impact_cue") == expected
				and unit.hp == maxf(0.0, body_hp - hit_damage * (i + 1)) and combat.forces.units.has(unit.id) != lethal,
				"Direct feedback follows confirmed damage, scouting, and actual death.")
			check(shot.get("reaction_queued", false) == visible_nonlethal, "Only surviving scouted targets react.")
			check(shot.get("impact_fx_queued", false) == not lethal and shot.get("contact_feedback")
				and shot.get("contact_visible") == scouted,
				"Nonlethal contacts emit an impact, including hidden ones, without revealing their actor.")
			rule_trace.append([unit.hp, combat.forces.units.has(unit.id), run.gold])
		check(ambient_sounds.is_empty(), "A direct kill dispatches its sound only through the personal impact route.")

	var rock_cell := Vector2i(34, 122)
	run.player = Rules.write_position(world.center(rock_cell + Vector2i.LEFT))
	world.tick_visibility(Rules.read_position(run.player), 3.5, run.tick)
	var rock := shoot(session, world.center(rock_cell) + Vector3.UP * Art.PLAYER_BORE_HEIGHT)
	check(rock.kind == "rock" and rock.get("impact_cue") == "rock", "An intact rock receives a hard contact.")
	var ground := shoot(session, Rules.read_position(run.player) + Vector3.DOWN)
	check(ground.kind == "ground" and ground.get("impact_cue") == "ground", "A real floor contact has a quiet surface cue.")
	var miss := shoot(session, Rules.read_position(run.player) + Vector3.UP * 5.0)
	check(miss.kind == "miss" and miss.get("impact_cue") == "" and not miss.get("impact_fx_queued", false),
		"A ray with no contact gets no result cue.")
	var camp_cell: Vector2i = combat.forces.camp.cell
	var camp_approach := world.center(camp_cell + Vector2i.LEFT * 3)
	run.player = Rules.write_position(camp_approach)
	world.tick_visibility(camp_approach, 3.5, run.tick)
	var before: float = combat.forces.camp.hp
	var camp_hit := shoot(session, combat.forces.camp_point())
	check(camp_hit.get("impact_cue") == "camp" and camp_hit.get("impact_fx_queued", false)
		and combat.forces.camp.hp == before - 2.0, "A scouted camp takes a real pistol hit with a distinct contact.")
	rule_trace.append(combat.forces.camp.hp)
	test_smg_burst(session)
	print("IMPACT_RULE_DIGEST ", JSON.stringify(rule_trace).sha256_text())
	dispose(session)
	print("PLAYER_IMPACTS ", {"checks": checks, "failures": failures})
	quit(0 if failures == 0 else 1)


func test_smg_burst(session: Dictionary) -> void:
	var world: World = session.world
	var combat: Combat = session.combat
	var run: Dictionary = session.run
	var player := world.center(Vector2i(46, 108))
	run.player = Rules.write_position(player)
	world.tick_visibility(player, 3.5, run.tick)
	var part := combat.growth.add_drop(run, {"content_id": "blueprint.smg.i", "source_id": "impact.trial", "position": run.player})
	var collected := combat.growth.command("collect_nearby", {"item_ids": [part.id]}, run, session.profile)
	check(collected.ok and run.equipped.has("2"), "The collected component supplies an SMG trial on the ramp.")
	if not run.equipped.has("2"):
		return
	run.weapon_slot = 2
	var previous := shots.size()
	var first_tick: int = run.tick + 1
	for i in 291:
		run.tick += 1
		combat.tick = run.tick
		combat.visuals.advance_effects(false)
		var aim := player + Vector3(2.0, 0.1, sin(i * 0.03))
		combat.step_weapon(run, {"fire": true, "aim_world": aim})
		if shots.size() > previous and shots.back().tick == run.tick:
			var shot := shots.back() as Dictionary
			rule_trace.append([shot.tick, shot.kind, shot.hit_id, Rules.write_position(shot.impact),
				combat.weapon_data(run).state.ammo])
	var state: Dictionary = combat.weapon_data(run).state
	check(shots.size() - previous == 30 and shots.back().tick == first_tick + 29 * 10
		and state.ammo == 0 and state.reserve == 48, "A held SMG sweep uses all 30 rounds at ten-tick intervals.")
	combat.step_weapon(run, {"reload": true})
	var due: int = state.reload_until
	check(due == combat.tick + 200, "The SMG manual reload is due in 200 fixed ticks.")
	combat.tick = due - 1
	combat.step_weapon(run, {})
	check(state.ammo == 0 and state.reserve == 48, "The reserve does not move before the reload finishes.")
	run.tick = due
	combat.tick = due
	combat.step_weapon(run, {})
	rule_trace.append([due, state.duplicate()])
	check(state.ammo == 30 and state.reserve == 18, "The existing reload transaction refills the trial magazine.")


func shoot(session: Dictionary, target: Vector3, mining := false) -> Dictionary:
	var combat: Combat = session.combat
	var run: Dictionary = session.run
	run.tick += 19
	combat.tick = run.tick
	combat.visuals.advance_effects(false)
	combat.step_weapon(run, {"fire": true, "aim_world": target, "aim_mining": mining})
	var shot := shots.back() as Dictionary
	rule_trace.append([shot.tick, shot.kind, shot.hit_id, Rules.write_position(shot.impact), combat.weapon_data(run).state.duplicate()])
	return shot
