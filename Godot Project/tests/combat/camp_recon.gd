extends SceneTree

const World := preload("res://scripts/world/world.gd")
const Combat := preload("res://scripts/combat/combat.gd")
const Growth := preload("res://scripts/progression/progression.gd")
const Rules := preload("res://scripts/combat/combat_rules.gd")
const HIDDEN_SITE := Vector2i(24, 110)
const OBSERVED_SITE := Vector2i(35, 119)
const WEST_WALL := Vector2i(37, 122)
const TRAPPED_GUARD := Vector2i(38, 122)
const SAFE_POSITION := Vector2i(20, 110)

var checks := 0
var failures := 0


func _initialize() -> void:
	call_deferred("run")


func run() -> void:
	no_buildings()
	scout_and_save()
	sealed_exit()
	direct_guard_hit()
	raised_tower_defense()
	print("CAMP_RECON ", {"checks": checks, "failures": failures})
	quit(0 if failures == 0 else 1)


func session(recipe: int = 3, seed: int = 12) -> Dictionary:
	var world := World.new()
	world.render_geometry = false
	root.add_child(world)
	world.setup(seed, 1, recipe)
	var spawn := Rules.write_position(world.spawn_position())
	var data := {"seed": seed, "map_seed": seed, "map_instance_id": "recon.map", "expedition_id": "recon.test",
		"tier": 1, "tick": 6600, "gold": 200, "hp": 12.0, "max_hp": 12.0, "player": spawn, "aim": spawn}
	var profile := {}
	Growth.new().setup(data, profile)
	var combat := Combat.new()
	root.add_child(combat)
	combat.setup(world, data)
	return {"world": world, "run": data, "combat": combat, "forces": combat.forces}


func free_session(context: Dictionary) -> void:
	context.combat.free()
	context.world.free()


func check(condition: bool, label: String) -> bool:
	checks += 1
	if not condition:
		failures += 1
		printerr("FAIL ", label)
	return condition


func position_player(context: Dictionary, where: Vector2i) -> void:
	var position: Vector3 = context.world.center(where)
	context.run.player = Rules.write_position(position)
	context.world.tick_visibility(position, 3.5, context.run.tick)


func place(context: Dictionary, kind: String, where: Vector2i, player_cell: Vector2i) -> bool:
	position_player(context, player_cell)
	var outcome: Dictionary = context.combat.command("build_" + kind, where, context.run)
	return check(outcome.ok, "legal %s at %s (%s)" % [kind, where, outcome.get("message", "")])


func fill_guards(context: Dictionary, count: int) -> bool:
	var forces = context.forces
	while forces.garrison().size() < count:
		var pose: Vector3 = forces.find_rally_slot("soldier")
		if not check(pose.is_finite(), "the native rally has real space"):
			return false
		var member: Dictionary = forces.spawn_enemy("soldier", "camp", "garrison", pose, "camp.reserve")
		if not check(not member.is_empty(), "a real resident occupies its rally slot"):
			return false
	return true


func step_camp(context: Dictionary, ticks: int, produce: bool) -> void:
	context.run.tick += ticks
	context.combat.tick = context.run.tick
	context.forces.camp.next_at = context.run.tick if produce else context.run.tick + 600
	context.forces.step_camp(context.run)


func advance(context: Dictionary) -> void:
	context.run.tick += 1
	context.world.tick_navigation()
	context.combat.step(context.run, {})


func current_scout(context: Dictionary) -> Dictionary:
	for id: String in context.forces.camp.scouts:
		if context.forces.units.has(id):
			return context.forces.units[id]
	return {}


func no_buildings() -> void:
	var context := session()
	position_player(context, SAFE_POSITION)
	var forces = context.forces
	# Production and scouts use the same live records even with nothing built.
	for tick: int in range(405):
		advance(context)
	var camp: Dictionary = forces.camp
	check(camp.scouts.size() == Rules.CAMP_SCOUT_SIZE and camp.known_site.is_empty() and camp.raid.is_empty(),
		"a calm camp dispatches its one real three-person scout team ahead of muster with no building")
	var scouts: Array = camp.scouts.duplicate()
	if not fill_guards(context, 24):
		free_session(context)
		return
	step_camp(context, 1, false)
	check(camp.raid.is_empty() and forces.garrison().size() == 24 and camp.scouts == scouts,
		"the scout quota is separate from the 24 real residents and cannot provoke a raid")
	if not fill_guards(context, 25):
		free_session(context)
		return
	step_camp(context, int(camp.start) + 7000 - int(context.run.tick), false)
	check(camp.wave_number == 1 and not camp.fifty and camp.last_release == 25 and camp.raid.size() == 25,
		"the ordinary opening raid releases exactly 25 after its full grace period")
	var before: int = context.forces.units.size()
	step_camp(context, 1, true)
	check(camp.scouts == scouts and camp.known_site.is_empty(), "the same scout quota is retained following the full launch")
	check(context.forces.garrison().size() == 10 and context.forces.units.size() == before + 10,
		"normal camp refill keeps its full real birth and occupancy counts")
	free_session(context)


func scout_and_save() -> void:
	var context := session()
	if not place(context, "base", HIDDEN_SITE, Vector2i(25, 110)):
		free_session(context)
		return
	if not fill_guards(context, Rules.RAIDER_LIMIT - 1):
		free_session(context)
		return
	var forces = context.forces
	var camp: Dictionary = forces.camp
	# This case exercises a full-sized later expedition's information flow.
	camp.wave_number = 3
	step_camp(context, 1, false)
	check(camp.scouts.size() == 3 and camp.raid.is_empty() and forces.garrison().size() == 46 and camp.known_site.is_empty(),
		"the finite scout team proceeds without learning an unseen base or provoking a 49-person raid")
	if not fill_guards(context, Rules.RAIDER_LIMIT):
		free_session(context)
		return
	step_camp(context, 1, false)
	var raid: Array = camp.raid.duplicate()
	check(raid.size() == 50 and camp.known_site.is_empty(), "the full-sized later raid receives no hidden base coordinates")
	var first: Dictionary = forces.units[raid[0]]
	check(first.goal != context.world.center(HIDDEN_SITE) and not first.has("alarm"), "uninformed raiders follow a regional patrol")
	var before: int = forces.units.size()
	step_camp(context, 1, true)
	check(camp.scouts.size() == Rules.CAMP_SCOUT_SIZE and forces.garrison().size() == 10
		and forces.units.size() == before + 10 and camp.raid == raid and camp.last_release == 50,
		"a three-person scout team borrows real reserves without changing the 50 release or births")
	for id: String in camp.scouts:
		var scout: Dictionary = forces.units[id]
		check(scout.source == "camp" and scout.duty == "patrol" and scout.squad.begins_with("recon.map.scout.")
			and scout.cell in context.world.camp_staging_cells() and forces.space_left(scout.cell) >= 0 and id not in raid,
			"each scout starts on a real in-camp slot separate from the raid roster")
		check(forces.mission(scout) == context.world.center(context.world.camp_exit_cells()[0]),
			"the unobserved scout starts toward the authored exit")
	if not place(context, "base", OBSERVED_SITE, Vector2i(34, 119)):
		free_session(context)
		return
	var base: Dictionary = context.combat.structure_at(OBSERVED_SITE)
	position_player(context, SAFE_POSITION)
	var spotted := false
	var struck := false
	for tick: int in range(2100):
		advance(context)
		for id: String in camp.scouts:
			if forces.units.get(id, {}).get("siege") == base.id:
				spotted = true
		var current: Dictionary = context.combat.structure_at(OBSERVED_SITE)
		if current.is_empty():
			struck = true
			break
		if float(current.hp) < float(base.hp):
			struck = true
	check(spotted and camp.known_site.get("id") == base.id and camp.known_site.point == context.world.center(OBSERVED_SITE),
		"a real scout sees the abandoned base locally and the camp learns that known site")
	check(struck and context.combat.structure_at(OBSERVED_SITE).is_empty(), "real siege contact destroys the abandoned base")
	var surviving := current_scout(context)
	check(not surviving.is_empty() and forces.patrol_investigation(surviving).distance_to(context.world.center(OBSERVED_SITE)) <= 1.01,
		"surviving scouts keep patrolling the cleared site's local ground")
	var hidden: Dictionary = context.combat.structure_at(HIDDEN_SITE)
	context.combat.structures.damage(hidden.id, 1000.0, context.run)
	check(context.combat.structures.by_id.is_empty() and camp.known_site.get("id") == base.id,
		"removing the last building keeps actual learned coordinates")
	var original_team: Array = camp.scouts.duplicate()
	var snapshot: Dictionary = JSON.parse_string(JSON.stringify(context.combat.snapshot()))
	check(Combat.validate_snapshot(snapshot) and context.combat.restore(snapshot), "JSON snapshot round-trips live scouts and known site")
	check(forces.camp.scouts == original_team and forces.camp.known_site.get("id") == base.id
		and not current_scout(context).get("site_patrol", []).is_empty(), "member identities, actual last-known site and local patrol survive restore")
	var invalid := snapshot.duplicate(true)
	invalid.forces.camp.scouts.append(raid[0])
	check(not Combat.validate_snapshot(invalid), "an over-cap scout roster cannot load")
	var old := snapshot.duplicate(true)
	for key: String in ["scouts", "scout_check_at", "known_site"]:
		old.forces.camp.erase(key)
	for member: Dictionary in old.forces.units.values():
		member.erase("site_patrol")
	check(Combat.validate_snapshot(old), "previous saves without the optional scout state remain readable")

	for burst: int in range(6):
		step_camp(context, Rules.RESERVE_PRODUCTION, true)
	check(forces.camp.scouts == original_team and forces.ordinary_alive() == Rules.NORMAL_LIMIT
		and forces.garrison().size() <= Rules.RAIDER_LIMIT and forces.units.size() <= Rules.LIVING_LIMIT,
		"repeated reserve production preserves the real ordinary cap, reserve cap, and one historical scout roster")
	free_session(context)


func sealed_exit() -> void:
	var context := session()
	if not place(context, "wall", WEST_WALL, Vector2i(36, 122)):
		free_session(context)
		return
	var forces = context.forces
	var position: Vector3 = context.world.center(TRAPPED_GUARD)
	var guard: Dictionary = forces.spawn_enemy("soldier", "camp", "garrison", position, "camp.reserve")
	if not check(not guard.is_empty(), "guard started on the authentic rock-bounded western exit") or not fill_guards(context, 49):
		free_session(context)
		return
	position_player(context, Vector2i(36, 122))
	forces.observe(guard, context.run)
	check(guard.duty == "garrison" and forces.camp.raid.is_empty() and forces.camp.last_release == 0
		and guard.visible_at < context.combat.tick and forces.camp.alarm.is_empty(),
		"the paid closed wall hides the exterior player without any false garrison response")
	forces.camp.scout_check_at = int(context.run.tick) + 1500
	forces.camp.wave_number = 3
	step_camp(context, 1, false)
	check(forces.garrison().size() == 49 and forces.camp.scouts.is_empty() and guard.position == position,
		"closing the real wall before muster does not mobilize the garrison or move the trapped guard")
	var witness: Dictionary = forces.spawn_enemy("soldier", "patrol", "patrol", context.world.center(Vector2i(35, 122)), "camp.wall.witness")
	if not check(not witness.is_empty(), "an existing ordinary contact can report across the exit"):
		free_session(context)
		return
	forces.observe(witness, context.run)
	var reported := Rules.read_position(context.run.player)
	check(forces.reports.get("point") == reported, "the real sight report stores the physically observed coordinate")
	position_player(context, SAFE_POSITION)
	if not fill_guards(context, 50):
		free_session(context)
		return
	var wall: Dictionary = context.combat.structure_at(WEST_WALL)
	var total: int = forces.units.size()
	step_camp(context, 1, false)
	check(forces.camp.raid.size() == 50 and forces.camp.last_release == 50 and forces.units.size() == total
		and guard.last_seen == reported and guard.position == position,
		"the real 50 release follows the genuine last report and retains all in-place bodies")
	step_camp(context, 1, true)
	check(forces.camp.scouts.is_empty() and forces.garrison().size() == 10,
		"an enclosure can fill real garrison slots on its registered side")
	var direct := false
	for tick: int in range(500):
		advance(context)
		var current: Dictionary = context.combat.structure_at(WEST_WALL)
		if not current.is_empty() and float(current.hp) < float(wall.hp) and guard.cell == TRAPPED_GUARD:
			direct = true
			break
	check(direct and forces.camp.scouts.is_empty(), "the released guard really lands a wall attack before ever crossing the closed exit")
	free_session(context)


func direct_guard_hit() -> void:
	var context := session()
	position_player(context, WEST_WALL)
	var forces = context.forces
	var victim: Dictionary = forces.spawn_enemy("soldier", "camp", "garrison", context.world.center(TRAPPED_GUARD), "camp.reserve")
	var neighbor: Dictionary = forces.spawn_enemy("soldier", "camp", "garrison", context.world.center(Vector2i(38, 119)), "camp.reserve")
	if check(not victim.is_empty() and not neighbor.is_empty(), "two genuine bodies are available to test direct self-defense"):
		context.run.aim = Rules.write_position(victim.position)
		context.run.tick += 1
		context.combat.step(context.run, {"fire": true})
		check(victim.hp < victim.max_hp and victim.duty == "defense" and victim.anger
			and neighbor.duty == "defense" and neighbor.squad == victim.squad and forces.camp.phase == "muster"
			and forces.camp.alarm.last_hit == context.run.tick and forces.camp.raid.is_empty(),
			"an actual pistol hit to a local resident puts both genuine guards on the same defense")
	free_session(context)

func raised_tower_defense() -> void:
	var ctx := session(7, 271828)
	var tower_cell := Vector2i(24, 118)
	var player_cell := Vector2i(21, 119)
	if not place(ctx, "tower", tower_cell, player_cell) or not fill_guards(ctx, 7):
		free_session(ctx)
		return
	var tower: Dictionary = ctx.combat.structures.by_cell[tower_cell]
	var guards: Array = ctx.forces.garrison().duplicate()
	var start: Vector3 = guards[0]["position"]
	var hp := float(ctx.run.hp)
	ctx.forces.camp.next_at = int(ctx.run.tick) + 1200
	ctx.combat.profile_timing = true
	for tick in range(850):
		advance(ctx)
		if float(ctx.run.hp) < hp:
			break
	check(tower["support"] == "soil" and int(ctx.combat.metrics.get("tower_shots", 0)) > 0
		and ctx.forces.camp.alarm.get("source") == "tower",
		"real fire from the paid elevated tower alerts camp defenders")
	check(Rules.planar_distance(guards[0]["position"], start) >= 1.0 and float(ctx.run.hp) < hp,
		"camp defenders reach and damage the sighted player during elevated tower fire")
	free_session(ctx)
