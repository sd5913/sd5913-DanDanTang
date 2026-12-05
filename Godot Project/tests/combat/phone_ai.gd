extends "res://tests/combat/camp_recon.gd"

const Strategy := preload("res://scripts/actors/expedition_strategy.gd")
const SEEDS := [12, 271828, 10813]


func run() -> void:
	var baseline := OS.get_cmdline_user_args().has("--baseline")
	for seed: int in SEEDS:
		distant_opening(seed, baseline)
	if not baseline:
		target_recovery()
	print("PHONE_AI ", {"baseline": baseline, "checks": checks, "failures": failures})
	quit(0 if failures == 0 else 1)


func distant_opening(seed: int, baseline: bool) -> void:
	var ctx := session(7, seed)
	var field: World = ctx.world
	var forces = ctx.forces
	var exit: Vector2i = field.camp_exit_cells().back()
	var origin: Vector2i = field.cell_at(field.spawn_position())
	var target := choose_district_site(ctx, origin, exit)
	if not check(field.inside(target), "an office away from the camp connects to both the start and the camp exit"):
		free_session(ctx)
		return
	position_player(ctx, target)
	ctx.forces.camp.scout_check_at = ctx.run.tick + 18000
	if not fill_guards(ctx, 25):
		free_session(ctx)
		return
	step_camp(ctx, 7000, false)
	var roster: Array = forces.camp.raid.duplicate()
	var district := Strategy.region_at(target)
	var leading: Array[String] = []
	var exact := 0
	for id: String in roster:
		var member: Dictionary = forces.units[id]
		if int(member.get("expedition_task", {}).get("region", -1)) == district:
			leading.append(id)
		if member.get("last_seen_source") == "sight":
			exact += 1
	var opening_members := leading.size()
	check(roster.size() == 25 and forces.camp.last_release == 25 and exact == 0 and forces.strategy.signals.is_empty(),
		"actual 25-body muster, with no exact sight or manufactured paid report")
	if baseline:
		check(opening_members == 0, "baseline has no section in the remote staff district")
	else:
		check(opening_members > 0 and opening_members < 25, "one section takes the coarse lead and another retains its patrol")
		var observation: Vector2i = field.cell_at(field.spawn_position())
		for cell: Vector2i in field.reachable_district_floor(Rect2i(Strategy.region_origin(district), Vector2i.ONE * Strategy.REGION_SIDE), exit, Strategy.BODY_RADIUS):
			if cell != target:
				observation = cell
				break
		var first: Variant = forces.strategy.dispatch_plan(district, exit)
		position_player(ctx, observation)
		var office: int = forces.dispatch_district(ctx.run, ctx.run.tick)
		var second: Variant = forces.strategy.dispatch_plan(office, exit)
		check(office == district and first == second, "the exact player square does not affect any dispatch waypoint")
		position_player(ctx, target)
	var contact := -1
	var advanced := 0.0
	var nearest := INF
	for elapsed: int in range(8200):
		advance(ctx)
		if elapsed % 18 != 0:
			continue
		for id: String in roster:
			var member: Dictionary = forces.units.get(id, {})
			if member.is_empty():
				continue
			var traveled := Rules.planar_distance(member["position"], member["home"])
			advanced = maxf(advanced, traveled)
			nearest = minf(nearest, Rules.planar_distance(member["position"], field.center(target)))
			if int(member["visible_at"]) >= 0 and member.get("last_seen_source") == "sight":
				contact = int(member["visible_at"]) - 13600
				break
		if contact >= 0 or ctx.run.hp <= 0.0:
			break
	print("PHONE_AI_OPEN ", {"seed": seed, "target": str(target), "district": district, "assigned_units": opening_members,
		"advance": snappedf(advanced, 0.1), "closest": snappedf(nearest, 0.1), "contact_ticks": contact})
	if not baseline or seed == 271828:
		check((contact == -1 if baseline else contact >= 0), "remote opening search result on seed %s" % seed)
	if not baseline:
		var encoded: Dictionary = JSON.parse_string(JSON.stringify(ctx.combat.snapshot()))
		check(Combat.validate_snapshot(encoded) and ctx.combat.restore(encoded),
			"coarse orders and movement state round-trip through the established save format")
		check(not leading.is_empty() and forces.camp.raid.size() == roster.size()
			and forces.units[leading.front()]["expedition_task"].get("dispatch_lead", false),
			"the reloaded section keeps its coarse assignment and the original roster")
	free_session(ctx)


func choose_district_site(ctx: Dictionary, origin: Vector2i, exit: Vector2i) -> Vector2i:
	var field: World = ctx.world
	var forces = ctx.forces
	var ordinary: Array[int] = forces.strategy.ordinary_regions(exit)
	var ordinary_selected: Array[int] = []
	for region: int in ordinary:
		if not forces.strategy.survey_route(region, exit).is_empty():
			ordinary_selected.append(region)
			if ordinary_selected.size() == 2:
				break
	var best := Rules.NO_CELL
	var distance := INF
	var maximum := 0.0
	var connected := 0
	var routes := 0
	for region: int in range(Strategy.REGION_COUNT):
		if region in ordinary_selected:
			continue
		var route: Array[Vector2i] = forces.strategy.survey_route(region, exit)
		for cell: Vector2i in route:
			# A no-construction opening on a connected public floor. Use a
			# controlled spawn position without granting sight to either side.
			var gap := float(exit.distance_squared_to(cell))
			maximum = maxf(maximum, sqrt(gap))
			routes += 1
			if field.ground_route_exists(cell, origin, Rules.PLAYER_RADIUS):
				connected += 1
			if gap < 12.0 ** 2 or gap >= distance \
					or not field.ground_route_exists(cell, origin, Rules.PLAYER_RADIUS):
				continue
			var point := field.center(cell)
			if forces.units.values().any(func(other: Dictionary) -> bool:
					return Rules.planar_distance_squared(point, other["position"]) < 7.0 ** 2):
				continue
			best = cell
			distance = gap
	print("PHONE_AI_ROUTE ", [origin, exit, routes, maximum, connected])
	return best


func target_recovery() -> void:
	var ctx := session(7, 12)
	var forces = ctx.forces
	var bystander: Dictionary = forces.units.values().front()
	var origin: Vector3 = bystander["position"]
	var focus := origin + Vector3(3.0, 0.0, 0.0)
	check(not forces.stalled_approach(bystander, "fixture", focus, 100)
		and not forces.stalled_approach(bystander, "fixture", focus, 389)
		and forces.stalled_approach(bystander, "fixture", focus, 390),
		"an unchanged approach expires instead of monopolizing an active unit")
	check(not forces.stalled_approach(bystander, "new_fixture", focus, 391),
		"a different sighted target gets its own approach window")
	var radius := 0.115 * 0.72
	var point: Vector3 = ctx.world.spawn_position()
	var member := {"id": "detour-probe", "serial": 1, "position": point, "cell": ctx.world.cell_at(point)}
	var traits: Dictionary = Rules.ENEMIES["soldier"]
	var moved: bool = forces.choose_crowd_detour(member, Vector3.RIGHT, traits, 500)
	var detour: Dictionary = member.get("crowd_detour", {})
	check(moved and ctx.world.can_move(point, detour.get("point", point), radius)
		and float(point.distance_to(detour.get("point", point))) > 0.40,
		"crowd recovery selects a real nearby legal pocket")
	free_session(ctx)
