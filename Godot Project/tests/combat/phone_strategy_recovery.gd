extends "res://tests/combat/phone_ai.gd"

const WATCH_SEED := 271828


func run() -> void:
	var before := OS.get_cmdline_user_args().has("--before")
	survey_history(before)
	door_route_refresh(before, true)
	door_route_refresh(before, false)
	print("PHONE_STRATEGY ", {"baseline": before, "checks": checks, "failures": failures})
	quit(0 if failures == 0 else 1)


func survey_history(before: bool) -> void:
	var ctx := session(7, WATCH_SEED)
	var field: World = ctx.world
	var raid = ctx.forces
	var exit: Vector2i = field.camp_exit_cells().back()
	var start: Vector2i = field.cell_at(field.spawn_position())
	var target := choose_district_site(ctx, start, exit)
	var target_district := Strategy.region_at(target)
	var previous_base := place_old_base(ctx, start, target_district)
	if not check(not previous_base.is_empty(), "legal recorded payment establishes a report before the previous wave"):
		free_session(ctx)
		return
	var previous_site: Vector2i = previous_base["structure"]["cell"]
	var old_district := Strategy.region_at(previous_site)
	var report: Dictionary = raid.strategy.signals[str(old_district)]
	check(not report["surveyed"] and int(report["revision"]) == 1, "ordinary paid placement creates one coarse record")
	# Resume just after the old party's completed district survey and the
	# structure's destruction. The survey completion callback and damage
	# path update the same authoritative state used by live raiders.
	raid.strategy.finish({"region": old_district, "revision": report["revision"]}, true)
	ctx.combat.damage_structure(previous_base["id"], float(previous_base["structure"]["hp"]), ctx.run, "soldier")
	check(ctx.combat.structure_at(previous_site).is_empty() and report["surveyed"],
		"destroyed structure no longer exists; completed survey is retained as history")
	var snapshot: Dictionary = JSON.parse_string(JSON.stringify(ctx.combat.snapshot()))
	check(Combat.validate_snapshot(snapshot) and ctx.combat.restore(snapshot),
		"completed survey and absent structure survive the real snapshot format")
	check(raid.strategy.signals.has(str(old_district))
		and raid.strategy.signals[str(old_district)]["surveyed"],
		"historical revision survives restart without becoming an actionable report")
	if not check(field.inside(target) and target_district != old_district, "the player has moved to a different reachable district"):
		free_session(ctx)
		return
	position_player(ctx, target)
	raid.camp.wave_number = 1
	raid.camp.scout_check_at = int(ctx.run.tick) + 18000
	if not fill_guards(ctx, 35):
		free_session(ctx)
		return
	step_camp(ctx, 1, false)
	var released: int = ctx.run.tick
	var roster: Array = raid.camp.raid.duplicate()
	var leading := 0
	for id: String in roster:
		var body: Dictionary = raid.units[id]
		var task: Dictionary = body["expedition_task"]
		if task.get("dispatch_lead", false) and int(task["region"]) == target_district:
			leading += 1
		check(int(body["visible_at"]) < released, "nothing at dispatch grants exact sight")
	check(raid.camp.wave_number == 2 and roster.size() == 35, "second wave releases 35 actual residents")
	check((leading == 0 if before else leading > 0 and leading < roster.size()), "history-only roster dispatch reproduced")
	var seen := -1
	var approach := INF
	for i: int in range(3000):
		advance(ctx)
		if i % 15 != 0:
			continue
		for id: String in roster:
			var body: Dictionary = raid.units.get(id, {})
			if body.is_empty():
				continue
			approach = minf(approach, Rules.planar_distance(body["position"], field.center(target)))
			if int(body["visible_at"]) >= released and body.get("last_seen_source") == "sight":
				seen = int(body["visible_at"]) - released
				break
		if seen >= 0 or float(ctx.run.hp) <= 0.0:
			break
	print("PHONE_STRATEGY_HISTORY ", {"seed": WATCH_SEED, "baseline": before, "cleared_region": old_district,
		"target_region": target_district, "target": str(target), "leading": leading, "checked_ticks": int(ctx.run.tick) - released,
		"ticks_to_sight": seen, "closest": snappedf(approach, 0.1)})
	check((seen < 0 if before else seen >= 0), "same input only establishes actual line-of-sight after the restored history fix")
	check(raid.strategy.signals[str(old_district)]["surveyed"], "course correction does not delete paid intelligence history")
	free_session(ctx)


func place_old_base(ctx: Dictionary, start: Vector2i, target_district: int) -> Dictionary:
	var field: World = ctx.world
	var nearby := field.reachable_district_floor(Rect2i(start - Vector2i.ONE * 4, Vector2i.ONE * 9), start, Strategy.BODY_RADIUS)
	for cell: Vector2i in nearby:
		if Strategy.region_at(cell) == target_district:
			continue
		for d: Vector2i in Rules.DIRECTIONS:
			var stance := cell + d
			if not field.is_walkable(stance):
				continue
			position_player(ctx, stance)
			if not field.placement_reason(cell, "base").is_empty():
				continue
			var before: int = ctx.run.gold
			var result: Dictionary = ctx.combat.command("build_base", cell, ctx.run)
			if bool(result.get("ok", false)):
				check(before - int(ctx.run.gold) == int(Rules.BUILDINGS["base"]["cost"]), "the historical site was genuinely paid")
				return result
	return {}


func door_route_refresh(before: bool, paid: bool) -> void:
	var start := Vector2i(37, 118)
	var doorway := Vector2i(41, 126)
	var sealed_point := Vector2i(46, 126)
	var near_point := Vector2i(40, 126)
	var office := Strategy.region_at(sealed_point)
	var ctx := session(7, 10813)
	var field: World = ctx.world
	var raid = ctx.forces
	position_player(ctx, near_point)
	var wall: Dictionary = ctx.combat.command("build_wall", doorway, ctx.run, Vector2i.UP)
	if not check(wall.get("ok", false), "fixture purchases a real east-facing directional door: " + str(wall.get("message", ""))):
		free_session(ctx)
		return
	check(ctx.combat.command("toggle_door", doorway, ctx.run).ok, "door opens through the actual rule action")
	for i in 19:
		advance(ctx)
	check(field.ground_route_exists(start, sealed_point, Strategy.BODY_RADIUS), "opened edge connects the initial waypoint")
	var old_route: Array[Vector2i] = raid.strategy.survey_route(office, start)
	var old_index: int = old_route.find(sealed_point)
	if not check(old_index >= 0, "initial search actually included the future sealed waypoint"):
		free_session(ctx)
		return
	var body: Dictionary = raid.spawn_enemy("soldier", "camp", "raid", field.center(start), "strategy.replan.%s" % paid)
	if not check(not body.is_empty(), "one live soldier starts on regular walkable ground"):
		free_session(ctx)
		return
	if paid:
		raid.strategy.announce(office)
	raid.strategy.assign(body, {"region": office, "revision": int(paid), "route": old_route, "dispatch_lead": not paid},
		int(ctx.run.tick), false)
	var original: Dictionary = body["expedition_task"]
	original["cursor"] = old_index
	raid.strategy.revision_checked = field.terrain_revision
	raid.strategy.next_retry_at = int(ctx.run.tick)
	raid.camp.phase = "fighting"
	raid.camp.raid = [body["id"]]
	raid.camp.dispatch_at = int(ctx.run.tick) + 18000
	check(ctx.combat.command("toggle_door", doorway, ctx.run).ok, "ordinary action closes the open edge")
	# The player is out of the contest after issuing the physical door action.
	position_player(ctx, Vector2i(31, 122))
	for i: int in range(19):
		advance(ctx)
	check(field.directional_door_cell(doorway, doorway + Vector2i.RIGHT) == doorway
		and not field.ground_route_exists(start, sealed_point, Strategy.BODY_RADIUS),
		"closed east edge actually cuts the old route")
	var route: Array[Vector2i] = raid.strategy.survey_route(office, start)
	check(route == [near_point] and route.all(func(cell: Vector2i) -> bool: return cell in old_route),
		"replacement is a strict reachable subset of the old survey probes")
	var switched_at := -1
	var began: int = ctx.run.tick
	var approach := INF
	for i: int in range(400):
		advance(ctx)
		var active: Dictionary = body.get("expedition_task", {})
		if active.get("route", []) == route and switched_at < 0:
			switched_at = int(ctx.run.tick) - began
		approach = minf(approach, Rules.planar_distance(body["position"], field.center(near_point)))
		if approach < 0.36:
			break
	print("PHONE_STRATEGY_DOOR ", {"baseline": before, "paid": paid, "seed": 10813, "switch_ticks": switched_at,
		"approach": snappedf(approach, 0.01), "nearest_cell": str(body["cell"]), "target": str(near_point),
		"route": str(body.get("expedition_task", {}).get("route", [])), "elapsed": int(ctx.run.tick) - began})
	check((switched_at < 0 if before else switched_at >= 0 and switched_at <= 120), "the strategy handles the legal subset after a terrain revision")
	if not before:
		var active: Dictionary = body["expedition_task"]
		check(active["deadline"] == original["deadline"] and bool(active.get("dispatch_lead", false)) == not paid,
			"revision keeps the same escalation deadline and coarse lead ownership")
		check(approach < 2.0, "the unit takes the reachable route and approaches the lawful alternate before stale patrol timeout")
	free_session(ctx)
