extends "res://tests/combat/camp_recon.gd"

const AI := preload("res://scripts/actors/forces.gd")


func run() -> void:
	vacancy_and_resume()
	replacement_still_defended()
	print("SITE_RETIREMENT ", {"checks":checks,"failures":failures})
	quit(0 if failures == 0 else 1)


func learned_site() -> Dictionary:
	var ctx := session(3)
	if not place(ctx, "base", OBSERVED_SITE, Vector2i(34, 119)):
		free_session(ctx)
		return {}
	position_player(ctx, SAFE_POSITION)
	var field: World = ctx.world
	var base: Dictionary = ctx.combat.structure_at(OBSERVED_SITE)
	for distance in range(1, 4):
		for direction: Vector2i in Rules.DIRECTIONS:
			var cell := OBSERVED_SITE + direction * distance
			var at := field.center(cell)
			var eye := at + Vector3.UP * (float(Rules.ENEMIES.soldier.height) * 0.64 + 0.10)
			if not ctx.forces.visible_structure(eye, field.center(OBSERVED_SITE) + Vector3.UP * 0.43, OBSERVED_SITE, "base"):
				continue
			var unit: Dictionary = ctx.forces.spawn_enemy("soldier", "camp", "patrol", at, "retirement.fixture")
			if unit.is_empty():
				continue
			var clock := int(ctx.run.tick) + posmod(int(unit.serial) - int(ctx.run.tick), Rules.VISION_TICKS)
			ctx.run.tick = clock
			ctx.combat.tick = clock
			ctx.forces.step_unit(unit, ctx.run)
			if not check(unit.get("field_site", {}).get("id") == base.id and ctx.forces.camp.known_site.get("id") == base.id,
					"a genuinely observed and paid base creates the local and camp task"):
				free_session(ctx)
				return {}
			return {"ctx":ctx,"id":unit.id,"base":base.id}
	check(false, "a legal observer exists beside the observed site")
	free_session(ctx)
	return {}


func vacancy_and_resume() -> void:
	var fixture := learned_site()
	if fixture.is_empty(): return
	var ctx: Dictionary = fixture.ctx
	var forces = ctx.forces
	var field: World = ctx.world
	var unit: Dictionary = forces.units[fixture.id]
	var legacy: Dictionary = JSON.parse_string(JSON.stringify(ctx.combat.snapshot()))
	legacy.forces.camp.erase("site_history")
	legacy.forces.units[fixture.id].erase("field_site")
	check(Combat.validate_snapshot(legacy) and ctx.combat.restore(legacy), "old JSON without task fields loads through production restore")
	unit = forces.units[fixture.id]
	check(unit.get("field_site", {}).get("id") == fixture.base, "old scoped patrol reconstructs only its remembered site")
	if not place(ctx, "base", HIDDEN_SITE, Vector2i(25, 110)):
		free_session(ctx)
		return
	position_player(ctx, SAFE_POSITION)
	ctx.combat.structures.damage(fixture.base, 1000.0, ctx.run)
	forces.observe_field_site(unit, field.center(SAFE_POSITION) + Vector3.UP * 0.4, int(ctx.combat.tick))
	check(not unit.field_site.has("cleared_at") and not forces.camp.known_site.has("cleared_at"), "remote absence does not reveal loss or the hidden replacement")
	if not place(ctx, "wall", OBSERVED_SITE, Vector2i(34, 119)):
		free_session(ctx)
		return
	position_player(ctx, SAFE_POSITION)
	forces.observe(unit, ctx.run)
	check(not unit.field_site.has("cleared_at"), "a replacement closed wall masks the old footprint")
	var wall: Dictionary = ctx.combat.structure_at(OBSERVED_SITE)
	ctx.combat.structures.damage(wall.id, 1000.0, ctx.run)
	forces.observe(unit, ctx.run)
	var confirmed := int(unit.field_site.get("cleared_at", -1))
	check(confirmed == int(ctx.combat.tick) and forces.camp.known_site.get("cleared_at", -1) == confirmed,
		"local unblocked inspection confirms vacancy without claiming the unknown base")
	var saved: Dictionary = JSON.parse_string(JSON.stringify(ctx.combat.snapshot()))
	check(Combat.validate_snapshot(saved) and ctx.combat.restore(saved), "active search and remembered history round-trip through JSON")
	unit = forces.units[fixture.id]
	ctx.combat.tick = confirmed + AI.SEARCH_TICKS - 1
	forces.release_cleared_site(unit, ctx.combat.tick)
	check(unit.has("site_patrol"), "confirmed vacancy retains the finite local search before its deadline")
	ctx.combat.tick += 1
	forces.release_cleared_site(unit, ctx.combat.tick)
	forces.patrol_routes[unit.squad] = [OBSERVED_SITE, Vector2i(34,119)]
	check(not unit.has("field_site") and unit.last_field_site.id == fixture.base and not unit.has("site_patrol") and unit.siege.is_empty()
		and field.cell_at(forces.patrol_investigation(unit)) != OBSERVED_SITE
		and forces.camp.site_history.has(fixture.base), "expiry releases the unit, retains history and skips the retired regional waypoint")
	if fill_guards(ctx, Rules.RAIDER_LIMIT):
		step_camp(ctx, 1, false)
		check(forces.camp.raid.size() == Rules.RAIDER_LIMIT and forces.camp.raid.all(func(id: String) -> bool:
			var member: Dictionary = forces.units[id]
			return not member.has("field_site") and field.cell_at(member.goal) != OBSERVED_SITE),
			"future paid-site task is released from the camp's ordinary raid selection")
	free_session(ctx)


func replacement_still_defended() -> void:
	var fixture := learned_site()
	if fixture.is_empty(): return
	var ctx: Dictionary = fixture.ctx
	ctx.combat.structures.damage(fixture.base, 1000.0, ctx.run)
	if not place(ctx, "tower", OBSERVED_SITE, Vector2i(34, 119)):
		free_session(ctx)
		return
	position_player(ctx, SAFE_POSITION)
	var replacement: Dictionary = ctx.combat.structure_at(OBSERVED_SITE)
	var unit: Dictionary = ctx.forces.units[fixture.id]
	ctx.forces.observe(unit, ctx.run)
	check(replacement.id != fixture.base and unit.siege == replacement.id and unit.field_site.id == replacement.id
		and ctx.forces.camp.known_site.id == replacement.id and not ctx.forces.camp.known_site.has("cleared_at"),
		"a genuinely visible replacement at the same site stays an active target")
	free_session(ctx)
