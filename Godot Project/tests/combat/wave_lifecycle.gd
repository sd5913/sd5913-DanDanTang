extends "res://tests/combat/camp_recon.gd"


func run() -> void:
	local_defense()
	full_roster_and_rest()
	legacy_signal()
	print("WAVE_LIFECYCLE ", {"checks": checks, "failures": failures})
	quit(0 if failures == 0 else 1)


func local_defense() -> void:
	var ctx := session(4, 12)
	var world: World = ctx.world
	var forces = ctx.forces
	ctx.run.hp = 2.0
	ctx.run.max_hp = 2.0
	forces.camp.next_at = int(ctx.run.tick) + 500
	forces.camp.scout_check_at = forces.camp.next_at
	var guard: Dictionary = {}
	var guard_cell := Rules.NO_CELL
	for cell: Vector2i in world.camp_production_cells():
		for direction: Vector2i in Rules.DIRECTIONS:
			var at := cell + direction
			if not world.camp_contains(at) or not world.is_walkable(at):
				continue
			var point := world.center(cell)
			var player := world.center(at)
			if not world.can_move(point, player, 0.09) or not world.clear_hostile_ray(point + Vector3.UP * 0.41, player + Vector3.UP * 0.53):
				continue
			position_player(ctx, at)
			guard = forces.spawn_enemy("soldier", "camp", "garrison", point, "camp.reserve")
			if not guard.is_empty():
				guard_cell = cell
				break
		if not guard.is_empty():
			break
	if not check(not guard.is_empty() and world.camp_contains(guard_cell), "unboosted guard and the 2 HP player stand legally inside camp"):
		free_session(ctx)
		return
	var first_windup := -1
	var first_damage := -1
	for elapsed: int in range(1, 145):
		advance(ctx)
		if first_windup < 0 and guard.swing.get("kind") == "player":
			first_windup = elapsed
		if ctx.run.hp < 2.0:
			first_damage = elapsed
			break
	var hud: Dictionary = forces.wave_hud_state()
	check(guard.duty == "defense" and bool(guard.get("local_defense", false)) and forces.camp.alarm.is_empty(),
		"a guard with its own valid sight autonomously defends without damage or a camp-wide alarm")
	check(first_windup > 0 and first_damage - first_windup >= int(Rules.ENEMIES.soldier.windup)
		and ctx.run.hp == 1.0 and guard.hp == guard.max_hp, "actual melee windup deals ordinary damage to the 2 HP player")
	check(hud.phase == "gathering" and hud.wave == 1 and hud.active == 0 and hud.camp_state == "defending",
		"a local defender is visible camp status without becoming a formal offensive wave")
	var saved: Dictionary = ctx.combat.snapshot()
	check(ctx.combat.restore(saved) and forces.units[guard.id].get("local_defense", false),
		"a local defender survives an authoritative snapshot roundtrip")
	free_session(ctx)


func full_roster_and_rest() -> void:
	var ctx := session(4, 12)
	position_player(ctx, SAFE_POSITION)
	var forces = ctx.forces
	var camp: Dictionary = forces.camp
	camp.scout_check_at = int(ctx.run.tick) + Rules.REST_TICKS + 1000
	camp.next_at = camp.scout_check_at
	if not fill_guards(ctx, 49):
		free_session(ctx)
		return
	camp.queue = ["soldier"]
	forces.step_camp(ctx.run)
	var hud: Dictionary = forces.wave_hud_state()
	check(hud.garrison == 49 and hud.required == 50 and hud.active == 0 and hud.wave == 1 and hud.forecast.soldier == 50,
		"49 living members plus a queue only predicts the next wave")
	check(fill_guards(ctx, 50), "an additional legal spawn creates an actual fiftieth body")
	camp.phase = "rest"
	camp.rest_until = int(ctx.run.tick) + Rules.REST_TICKS
	forces.step_camp(ctx.run)
	hud = forces.wave_hud_state()
	check(hud.phase == "resting" and hud.rest_ticks == Rules.REST_TICKS and hud.garrison == 50 and hud.active == 0,
		"even 50 living reserves wait for actual rest time to finish")
	ctx.run.tick = int(camp.rest_until) - 1
	ctx.combat.tick = ctx.run.tick
	forces.step_camp(ctx.run)
	check(forces.wave_hud_state().rest_ticks == 1 and camp.raid.is_empty(), "one final rest tick still prohibits release")
	ctx.run.tick += 1
	ctx.combat.tick = ctx.run.tick
	forces.step_camp(ctx.run)
	hud = forces.wave_hud_state()
	check(hud.phase == "marching" and hud.active == 50 and hud.garrison == 0 and hud.wave == 1 and camp.raid.size() == 50,
		"the fully rested and actually complete roster becomes the sole active formal wave")
	ctx.run.tick += Rules.CAMP_QUIET_TICKS + 1
	ctx.combat.tick = ctx.run.tick
	forces.step_camp(ctx.run)
	check(camp.phase == "fighting" and forces.wave_hud_state().active == 50,
		"quiet elapsed time never marks an unexecuted investigation complete")
	free_session(ctx)


func legacy_signal() -> void:
	var ctx := session(4, 12)
	position_player(ctx, SAFE_POSITION)
	var forces = ctx.forces
	if not fill_guards(ctx, 4):
		free_session(ctx)
		return
	var bodies: Array[Dictionary] = forces.garrison()
	var poses := {}
	for unit: Dictionary in bodies:
		poses[unit.id] = unit.position
	check(forces.release_garrison(ctx.world.center(SAFE_POSITION)) == 4 and forces.wave_hud_state().active == 0,
		"natural signal response puts out a four-body relief group without incrementing formal waves")
	var old: Dictionary = ctx.combat.snapshot()
	old.forces.camp.erase("wave_number")
	old.forces.camp.phase = "fighting"
	old.forces.camp.raid = poses.keys()
	if check(ctx.combat.restore(old), "the exact legacy partial evac roster shape loads"):
		check(forces.wave_hud_state().phase == "gathering" and int(forces.camp.wave_number) == 0
			and forces.camp.raid.is_empty(), "legacy signal relief is never counted as an offensive wave")
		for id: String in poses:
			check(forces.units[id].duty == "evac" and forces.units[id].position == poses[id],
				"each legacy signal responder retains its physical position and evac duty")
	free_session(ctx)
