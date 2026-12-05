extends "res://tests/combat/camp_recon.gd"

const BASE := Vector2i(50, 122)
const TOWER := Vector2i(47, 118)
const SEALED_BASE := Vector2i(30, 96)
const AWAY := Vector2i(25, 21)
const SEAL: Array[Vector2i] = [Vector2i(32, 116), Vector2i(32, 115), Vector2i(32, 103), Vector2i(32, 102)]
const RADIUS := 0.2232


func run() -> void:
	var began := Time.get_ticks_msec()
	paid_sections()
	print("EXPEDITION paid controlled ms=", Time.get_ticks_msec() - began)
	began = Time.get_ticks_msec()
	sealed_district(false)
	print("EXPEDITION sealed controlled ms=", Time.get_ticks_msec() - began)
	began = Time.get_ticks_msec()
	sealed_district(true)
	print("EXPEDITION reopened controlled ms=", Time.get_ticks_msec() - began)
	print("EXPEDITION ", {"checks": checks, "failures": failures})
	quit(0 if failures == 0 else 1)


func expedition() -> Dictionary:
	var ctx := session(4, 12)
	ctx.run.hp = 2.0
	ctx.run.max_hp = 2.0
	return ctx


func bought(ctx: Dictionary, kind: String, site: Vector2i, unaffordable := false) -> Dictionary:
	var field: World = ctx.world
	for direction: Vector2i in Rules.DIRECTIONS:
		var player := site + direction
		if not field.is_walkable(player):
			continue
		position_player(ctx, player)
		if not field.placement_reason(site, kind).is_empty():
			continue
		var before := int(ctx.run.gold)
		var result: Dictionary = ctx.combat.command("build_" + kind, site, ctx.run)
		var cost: int = Rules.BUILDINGS[kind].cost
		if unaffordable:
			check(not result.ok and result.get("message", "").contains(String(tr("金币不足，需要 %s 金")) % cost)
				and int(ctx.run.gold) == before and signal_ledger(ctx).is_empty(), "a denied purchase spends nothing and gives no lead")
			return {}
		if check(result.ok and before - int(ctx.run.gold) == cost, "real gold buys " + kind):
			return {"id": result.id, "cell": site, "hp": result.structure.hp, "high": result.structure.high_hp}
		return {}
	check(false, "the fixed site is visible from an adjacent walkable tile")
	return {}


func signal_ledger(ctx: Dictionary) -> Dictionary:
	return ctx.combat.snapshot_data().forces.get("expedition_signals", {})


func depart_actual(ctx: Dictionary) -> Array:
	position_player(ctx, AWAY)
	# Keep the 50-body multi-section stress case as a fourth-or-later wave.
	ctx.forces.camp.wave_number = 3
	if not fill_guards(ctx, Rules.RAIDER_LIMIT):
		return []
	step_camp(ctx, 1, false)
	var ids: Array = ctx.forces.camp.raid.duplicate()
	check(ids.size() == Rules.RAIDER_LIMIT, "the later full-size launch uses 50 actual residents")
	return ids


func section_count(ctx: Dictionary, ids: Array, district: int, paid: bool) -> int:
	var count := 0
	for id: String in ids:
		var task: Dictionary = ctx.forces.units.get(id, {}).get("expedition_task", {})
		if int(task.get("region", -1)) == district and (int(task.get("revision", 0)) > 0) == paid:
			count += 1
	return count


func no_exact_target(ctx: Dictionary, ids: Array, site: Dictionary) -> bool:
	for id: String in ids:
		var body: Dictionary = ctx.forces.units.get(id, {})
		if body.is_empty():
			continue
		if body["siege"] == site.id or body.get("field_site", {}).get("id") == site.id \
				or ctx.world.cell_at(body["goal"]) == site.cell or site.cell in body.get("expedition_task", {}).get("route", []):
			return false
	return true


func trace(ctx: Dictionary, ids: Array, sites: Array, ticks: int, stop_at_damage: bool = false) -> Dictionary:
	var sightings: Dictionary = {}
	var damage: Dictionary = {}
	for elapsed: int in range(ticks):
		advance(ctx)
		for site: Dictionary in sites:
			if not sightings.has(site.id):
				for id: String in ids:
					if ctx.forces.units.get(id, {}).get("field_site", {}).get("id") == site.id:
						sightings[site.id] = int(ctx.run.tick)
						break
			if not damage.has(site.id):
				var current: Dictionary = ctx.combat.structure_at(site.cell)
				if float(current.get("hp", 0.0)) < float(site.hp) or float(current.get("high_hp", 0.0)) < float(site.high):
					damage[site.id] = int(ctx.run.tick)
		if float(ctx.run.hp) <= 0.0 or (stop_at_damage and damage.size() == sites.size()):
			break
	return {"seen": sightings, "damaged": damage}


func paid_sections() -> void:
	var ctx := expedition()
	var gold: int = ctx.run.gold
	ctx.run.gold = 0
	bought(ctx, "base", BASE, true)
	ctx.run.gold = gold
	var base := bought(ctx, "base", BASE)
	if base.is_empty():
		free_session(ctx)
		return
	check(signal_ledger(ctx) == {"126": {"revision": 1, "surveyed": false}} and ctx.forces.camp.known_site.is_empty(),
		"successful purchase gives only its coarse district")
	var ids := depart_actual(ctx)
	var paid_members := section_count(ctx, ids, 126, true)
	var approaches: Dictionary = {}
	for id: String in ids:
		var task: Dictionary = ctx.forces.units[id]["expedition_task"]
		if int(task["region"]) == 126 and int(task["revision"]) > 0:
			approaches[task["route"][0]] = true
	check(paid_members > ids.size() / 2.0 and paid_members < ids.size() and approaches.size() > 1
		and no_exact_target(ctx, ids, base), "the paid district gets several distinct approaches without a precise target")
	for tick: int in range(100):
		advance(ctx)
	var tower := bought(ctx, "tower", TOWER)
	if tower.is_empty():
		free_session(ctx)
		return
	check(section_count(ctx, ids, 126, true) == paid_members
		and section_count(ctx, ids, 117, true) == ids.size() - paid_members
		and no_exact_target(ctx, ids, tower), "mid-wave purchase redirects only the uncommitted section")
	position_player(ctx, AWAY)
	var result := trace(ctx, ids, [base, tower], 4200, true)
	for site: Dictionary in [base, tower]:
		check(result.seen.has(site.id) and result.damaged.has(site.id)
			and int(result.seen[site.id]) < int(result.damaged[site.id]), "local sight precedes actual damage: " + String(site.id))
	check(float(ctx.run.hp) == 2.0, "the distant player supplies no combat target")
	free_session(ctx)


func sealed_district(reopen: bool) -> void:
	var ctx := expedition()
	var base := bought(ctx, "base", SEALED_BASE)
	if base.is_empty():
		free_session(ctx)
		return
	var field: World = ctx.world
	var outside: Vector2i = field.camp_exit_cells().back()
	check(not field.ground_route_exists(outside, SEALED_BASE, RADIUS), "the paid site truly starts disconnected")
	var ids := depart_actual(ctx)
	check(no_exact_target(ctx, ids, base) and section_count(ctx, ids, 99, true) == 0,
		"the sealed lead provides neither a precise target nor an invalid route")
	var sealed := trace(ctx, ids, [base], 300 if reopen else 4300)
	check(sealed.seen.is_empty() and sealed.damaged.is_empty() and float(ctx.run.hp) == 2.0, "sealed branch supplies no unseen siege or damage")
	if reopen:
		# The fixture controls excavation input at the rule boundary; the same
		# production terrain, observation, combat and health rules do the rest.
		for cell: Vector2i in SEAL:
			var dig: Dictionary = ctx.combat.damage_soil(cell, field.soil_hp(cell), "player", ctx.run)
			check(dig.get("destroyed", false), "the promised soil seal really opens")
			advance(ctx)
		check(field.ground_route_exists(outside, SEALED_BASE, RADIUS), "excavation creates the legal connection")
		for tick: int in range(160):
			advance(ctx)
		check(section_count(ctx, ids, 99, true) > 0, "the original expedition checks its newly reachable district again")
		var opened := trace(ctx, ids, [base], 5100, true)
		check(opened.seen.has(base.id) and opened.damaged.has(base.id)
			and int(opened.seen[base.id]) < int(opened.damaged[base.id]) and float(ctx.run.hp) == 2.0,
			"original members locally find the reopened base and take actual HP")
	free_session(ctx)
