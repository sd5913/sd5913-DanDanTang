extends "res://tests/combat/camp_recon.gd"


func run() -> void:
	local_defense()
	first_release_floor()
	later_rosters_and_rest()
	legacy_active_roster()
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


func first_release_floor() -> void:
	var ctx := session(4, 12)
	position_player(ctx, SAFE_POSITION)
	var forces = ctx.forces
	var camp: Dictionary = forces.camp
	var deadline := int(camp.start) + 7000
	camp.scout_check_at = deadline + 1000
	camp.next_at = camp.scout_check_at
	if not fill_guards(ctx, 24):
		free_session(ctx)
		return
	camp.queue = ["soldier"]
	ctx.run.tick = deadline - 1
	ctx.combat.tick = ctx.run.tick
	forces.step_camp(ctx.run)
	var hud: Dictionary = forces.wave_hud_state()
	check(hud.garrison == 24 and hud.required == 25 and hud.active == 0 and hud.next_wave == 1
		and hud.forecast.soldier == 25 and hud.first_departure_wait_ticks == 1,
		"24 living members plus a queue show the target and only predict a future first wave")
	if not fill_guards(ctx, 25):
		free_session(ctx)
		return
	forces.step_camp(ctx.run)
	check(camp.raid.is_empty() and forces.wave_hud_state().garrison == 25,
		"25 actual reserves wait the last tick before the 70-second earliest regular departure")
	ctx.run.tick = deadline
	ctx.combat.tick = ctx.run.tick
	var resident: Dictionary = forces.garrison().back()
	resident.sleeping = true
	forces.step_camp(ctx.run)
	check(camp.raid.is_empty() and forces.wave_hud_state().garrison == 24,
		"a sleeping body and a queued recruit cannot satisfy the floor at the deadline")
	resident.sleeping = false
	forces.step_camp(ctx.run)
	hud = forces.wave_hud_state()
	check(hud.phase == "marching" and hud.active == 25 and hud.released == 25 and hud.required == 35 \
		and hud.wave == 1 and hud.next_wave == 2 and camp.raid.size() == 25 and not camp.fifty,
		"the first regular wave has 25 real members and the HUD already forecasts 35 for the second")
	check(hud.raid_living == 25 and hud.raid_assigned == 25 and hud.raid_departed == 0 \
		and hud.departure_block == "active_raid", "issuing orders does not report a physical departure or free the next wave")
	var first_roster: Array = camp.raid.duplicate()
	var stored: Dictionary = JSON.parse_string(JSON.stringify(ctx.combat.snapshot()))
	check(Combat.validate_snapshot(stored) and ctx.combat.restore(stored) and forces.camp.raid == first_roster \
		and forces.wave_hud_state().released == 25, "a new-size actual regular wave round-trips its precise roster")
	ctx.run.tick += Rules.CAMP_QUIET_TICKS + 1
	ctx.combat.tick = ctx.run.tick
	forces.step_camp(ctx.run)
	check(forces.camp.phase == "fighting" and forces.wave_hud_state().active == 25,
		"quiet elapsed time never marks an unexecuted investigation complete")
	for id: String in first_roster:
		forces.strategy.finish(forces.units[id]["expedition_task"], false, "incomplete_search")
	forces.step_camp(ctx.run)
	hud = forces.wave_hud_state()
	check(forces.camp.phase == "fighting" and forces.camp.rest_until == 0 \
		and hud.raid_assigned == 25 and hud.raid_departed == 0,
		"failed investigations in the camp keep their orders and never start rest")
	free_session(ctx)


func later_rosters_and_rest() -> void:
	for case: Vector2i in [Vector2i(1, 35), Vector2i(2, 45), Vector2i(3, 50), Vector2i(4, 50)]:
		var ctx := session(4, 12)
		position_player(ctx, SAFE_POSITION)
		var forces = ctx.forces
		var camp: Dictionary = forces.camp
		camp.wave_number = case.x
		camp.phase = "rest"
		camp.rest_until = int(ctx.run.tick) + Rules.REST_TICKS
		camp.scout_check_at = int(camp.rest_until) + 1000
		camp.next_at = camp.scout_check_at
		if not fill_guards(ctx, case.y):
			free_session(ctx)
			continue
		ctx.run.tick = int(camp.rest_until) - 1
		ctx.combat.tick = ctx.run.tick
		forces.step_camp(ctx.run)
		var before: Dictionary = forces.wave_hud_state()
		check(before.rest_ticks == 1 and before.required == case.y and before.next_wave == case.x + 1 and camp.raid.is_empty(),
			"wave %d must wait for the final rest tick even with all %d actual reserves" % [case.x + 1, case.y])
		check(before.garrison == case.y and before.departure_block == "rest" and before.raid_assigned == 0,
			"full reserves are still waiting at the final rest tick")
		ctx.run.tick += 1
		ctx.combat.tick = ctx.run.tick
		forces.step_camp(ctx.run)
		var after: Dictionary = forces.wave_hud_state()
		check(camp.wave_number == case.x + 1 and camp.raid.size() == case.y and after.released == case.y \
			and after.active == case.y and after.garrison == 0,
			"wave %d launches with exactly %d actual reserves once rest finishes" % [case.x + 1, case.y])
		free_session(ctx)


func legacy_active_roster() -> void:
	var ctx := session(4, 12)
	position_player(ctx, SAFE_POSITION)
	var forces = ctx.forces
	var camp: Dictionary = forces.camp
	if not fill_guards(ctx, 50):
		free_session(ctx)
		return
	var excess: Array[String] = []
	for unit: Dictionary in forces.garrison().slice(25):
		excess.append(unit.id)
	camp.scout_check_at = int(camp.start) + 8000
	camp.next_at = camp.scout_check_at
	ctx.run.tick = int(camp.start) + 7000
	ctx.combat.tick = ctx.run.tick
	forces.step_camp(ctx.run)
	check(camp.raid.size() == 25 and forces.wave_hud_state().garrison == 25 \
		and excess.all(func(id: String) -> bool: return forces.units[id].duty == "garrison"),
		"50 preexisting residents dispatch exactly 25 and keep the other identities in reserve")
	free_session(ctx)
	ctx = session(4, 12)
	position_player(ctx, SAFE_POSITION)
	forces = ctx.forces
	camp = forces.camp
	if not fill_guards(ctx, 50):
		free_session(ctx)
		return
	forces.depart(forces.garrison(), ctx.world.center(SAFE_POSITION), false, "raid", true)
	camp.fifty = true
	var legacy_ids: Array = camp.raid.duplicate()
	var old: Dictionary = JSON.parse_string(JSON.stringify(ctx.combat.snapshot()))
	for legacy: bool in [false, true]:
		if legacy:
			old.forces.camp.erase("wave_number")
		check(Combat.validate_snapshot(old) and ctx.combat.restore(old), "old 50-strong active roster remains valid")
		var hud: Dictionary = forces.wave_hud_state()
		check(forces.camp.raid == legacy_ids and hud.wave == 1 and hud.released == 50 \
			and hud.active == 50 and hud.required == 35 and hud.next_wave == 2,
			"all 50 legacy IDs remain live while the next actual target is 35")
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
