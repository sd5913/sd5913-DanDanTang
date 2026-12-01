extends "res://tests/combat/combat_scenarios.gd"


func run_scenarios() -> void:
	var session := make_session()
	var run: Dictionary = session.run
	var combat: Combat = session.combat
	var world: World = session.world
	var origin := world.spawn_position()
	var body := origin + Vector3.UP * 0.43
	var from := body + Vector3.LEFT * 2.0
	var amount := float(Rules.ENEMIES.ranged.player)
	run.hp = Growth.Content.STARTING_HP
	run.max_hp = run.hp
	combat.launch_ranged(from, body, "player", amount, "contact.fixture")
	run.player = Rules.write_position(origin + Vector3.BACK)
	finish_projectiles(combat, run)
	check(run.hp == 2.0 and combat.metrics.get("enemy_bolt_missed") == 1,
		"Sidestepping after launch lets the committed shot pass without damage.")
	run.player = Rules.write_position(origin)
	run.gold = 50
	var cover_cell := world.cell_at(origin) + Vector2i.LEFT
	var base := combat.structures.purchase("base", cover_cell, run)
	check(base.ok, "The player paid for a legal solid base in the projectile path.")
	combat.launch_ranged(from, body, "player", amount, "contact.fixture")
	finish_projectiles(combat, run)
	check(run.hp == 2.0 and combat.metrics.get("enemy_bolt_blocked") == 1,
		"The base intercepts the projectile before player contact.")
	var wall_cell := world.cell_at(origin) + Vector2i.UP
	var wall := combat.structures.purchase("wall", wall_cell, run)
	var across := body + Vector3.FORWARD * 2.0
	check(wall.ok and world.clear_ray(across, body) and not world.clear_hostile_ray(across, body),
		"A purchased closed wall shields the player and still allows friendly fire.")
	combat.launch_ranged(across, body, "player", amount, "contact.wall")
	finish_projectiles(combat, run)
	check(run.hp == 2.0 and combat.metrics.get("enemy_bolt_blocked") == 2,
		"The closed wall stops the actual enemy shot before contact.")
	var door := combat.structures.toggle_door(wall_cell, run)
	check(door.ok and world.clear_hostile_ray(across, body), "Opening the same gate exposes the lane.")
	var near := body + Vector3.RIGHT * 0.7
	combat.launch_ranged(near, body, "player", amount, "contact.a")
	combat.launch_ranged(near, body, "player", amount, "contact.b")
	finish_projectiles(combat, run)
	check(run.hp == 0.5 and combat.metrics.get("enemy_bolt_hit_player") == 1
		and combat.metrics.get("enemy_bolt_contact_protected") == 1,
		"Two physical contacts on the same tick apply the existing grace and one effective hit.")
	combat.tick += Rules.HIT_GRACE
	combat.launch_ranged(near, body, "player", amount, "contact.a")
	finish_projectiles(combat, run)
	check(run.hp == 0 and combat.metrics.get("enemy_bolt_hit_player") == 2,
		"The next unprotected ranged hit is lethal at the real starting health.")
	dispose(session)
	print("RANGED_CONTACT ", {"checks": checks, "failures": failures})
	quit(0 if failures == 0 else 1)


func finish_projectiles(combat: Combat, run: Dictionary) -> void:
	for i in 150:
		if combat.jobs.is_empty():
			return
		combat.tick += 1
		combat.step_jobs(run)
	check(false, "Every projectile resolves within its actual flight duration.")
