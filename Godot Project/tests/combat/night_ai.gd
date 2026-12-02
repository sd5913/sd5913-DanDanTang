extends "res://tests/combat/camp_recon.gd"

const PISTOL := Rules.WEAPONS["weapon.pistol"]
const AI := preload("res://scripts/actors/forces.gd")

var evidence: Dictionary = {}


func run() -> void:
	alarm_cases()
	controlled_response()
	full_camp_health_control()
	quiet_alarm()
	spawn_and_restore()
	moving_snapshot()
	legacy_pose_boundaries()
	hidden_position()
	hidden_building()
	hostile_cover()
	full_release()
	frontier_guard_budget()
	print("NIGHT_AI ", JSON.stringify({"checks": checks, "failures": failures, "evidence": evidence}))
	quit(0 if failures == 0 else 1)


func fire_at_camp(ctx: Dictionary) -> void:
	ctx.run.aim = Rules.write_position(ctx.forces.camp_point())
	ctx.run.tick += 1
	ctx.world.tick_navigation()
	ctx.combat.step(ctx.run, {"fire": true})


func move_fixture(ctx: Dictionary, point: Vector3) -> void:
	ctx.run.player = Rules.write_position(point)
	ctx.world.tick_visibility(point, 3.5, ctx.run.tick)


func controlled_response() -> void:
	var ctx := session(4)
	var forces = ctx.forces
	ctx.combat.profile_timing = true
	var point: Vector3 = forces.camp.position + Vector3.LEFT * 3.0
	move_fixture(ctx, point)
	if not fill_guards(ctx, 1):
		free_session(ctx)
		return
	var soldier: Dictionary = forces.garrison()[0]
	var traits: Dictionary = Rules.ENEMIES["soldier"]
	var start: Vector3 = soldier.position
	var direct: bool = ctx.world.can_move(start, point, float(traits.radius) * AI.TERRAIN_BODY_SCALE)
	var contact_distance := Rules.PLAYER_RADIUS + Rules.MELEE_HAND_REACH + float(traits.radius)
	var path_length := Rules.planar_distance(start, point)
	var approach_ticks := ceili(maxf(0.0, path_length - contact_distance) / float(traits.speed) / Rules.TICK_SECONDS)
	var windup_upper := Rules.VISION_TICKS + AI.PLAN_TICKS + approach_ticks + 8
	var landed_upper := windup_upper + int(traits.windup)
	check(direct, "the controlled response has a real direct no-congestion route")
	fire_at_camp(ctx)
	var hit: int = ctx.run.tick
	forces.camp.next_at = hit + landed_upper + 100
	var first_land := -1
	for tick: int in range(landed_upper):
		advance(ctx)
		if float(ctx.run.hp) < float(ctx.run.max_hp):
			first_land = int(ctx.run.tick) - hit
			break
	var metrics: Dictionary = ctx.combat.metrics_snapshot()
	var responds: int = int(metrics.get("camp_defense_first_response_tick", -10000)) - hit
	var moves: int = int(metrics.get("camp_defense_first_advance_tick", -10000)) - hit
	var threatens: int = int(metrics.get("camp_defense_first_threat_tick", -10000)) - hit
	check(responds >= 0 and responds <= AI.PLAN_TICKS and moves >= 0 and moves <= 40,
		"the alarm and the first physical 20 cm of approach meet the fixed timing limits")
	check(threatens >= 0 and threatens <= windup_upper and first_land >= 0 and first_land <= landed_upper,
		"actual legal melee windup and the subsequent player hit meet the no-congestion path bound")
	evidence["controlled_soldier_response"] = {"path_m": path_length, "response": responds, "advance_20cm": moves,
		"first_threat": threatens, "first_damage": first_land, "windup_limit": windup_upper, "damage_limit": landed_upper}
	free_session(ctx)


func alarm_cases() -> void:
	var results: Array[Dictionary] = []
	for amount: int in [0, 1, 2, 49]:
		var ctx := session(4)
		var forces = ctx.forces
		var camp: Dictionary = forces.camp
		ctx.combat.profile_timing = true
		var point: Vector3 = camp.position + 3.0 * Vector3.LEFT
		move_fixture(ctx, point)
		if not fill_guards(ctx, amount):
			free_session(ctx)
			continue
		var guards: Array = forces.garrison().map(func(unit: Dictionary) -> String: return unit.id)
		if amount == 2:
			camp.phase = "rest"
			camp.rest_until = int(ctx.run.tick) + 5000
		fire_at_camp(ctx)
		var alarm: Dictionary = camp.alarm
		if not check(not alarm.is_empty() and float(camp.hp) == float(camp.max_hp) - float(PISTOL.damage),
				"the actual pistol shot hits camp at %d true residents" % amount):
			free_session(ctx)
			continue
		var began: int = alarm.started
		var defense_squad: String = alarm.squad
		check(began == int(ctx.run.tick) and alarm.source == "player" and camp.raid.is_empty()
			and guards.all(func(id: String) -> bool: return forces.units[id].duty == "defense"),
			"the current alarm mobilizes exactly the available residents on the same tick")
		if amount == 2:
			check(camp.phase == "rest" and int(camp.rest_until) > int(ctx.run.tick), "rest continues separately while the resident guards defend")
		camp.next_at = int(ctx.run.tick) + 1
		for tick: int in range(40):
			fire_at_camp(ctx)
		var actual_new := 0
		for unit: Dictionary in forces.units.values():
			if unit.source == "camp" and int(unit.born) > began:
				actual_new += 1
				check(unit.duty == "defense" and unit.squad == defense_squad and not unit.anger,
					"a real new recruit joins the ongoing defense without the first-response sprint")
		check(actual_new > 0 and alarm.started == began and alarm.squad == defense_squad and int(alarm.last_hit) > began,
			"successive effective pistol hits extend a single alarm")
		var saved: Dictionary = JSON.parse_string(JSON.stringify(ctx.combat.snapshot()))
		var valid := Combat.validate_snapshot(saved)
		var restored: bool = ctx.combat.restore(saved)
		var recovered: Dictionary = forces.camp.alarm
		var expected_time := int(alarm.last_hit)
		check(valid and restored and recovered.get("squad") == defense_squad and int(recovered.get("last_hit", -1)) == expected_time
			and forces.camp.phase == camp.phase and is_equal_approx(float(forces.camp.rest_until), float(camp.rest_until)),
			"the native JSON snapshot preserves active defense, IDs and recovery timing")
		if not valid or not restored:
			print("NIGHT_ALARM_SAVE ", {"valid": valid, "restored": restored, "problem": forces.failed_restore})
		var metrics: Dictionary = ctx.combat.metrics_snapshot()
		results.append({"residents_on_first_hit": amount, "alarm_started": began, "alarm_last_hit": alarm.last_hit,
			"active_defense_squad": defense_squad, "new_defenders": actual_new,
			"response_tick": metrics.get("camp_defense_first_response_tick", -1),
			"first_advance_20cm": metrics.get("camp_defense_first_advance_tick", -1)})
		free_session(ctx)
	evidence["alarm_cases"] = results


func full_camp_health_control() -> void:
	var ctx := session(3)
	var fight := Vector2i(36, 122)
	if not place(ctx, "wall", WEST_WALL, fight):
		free_session(ctx)
		return
	var camp: Dictionary = ctx.forces.camp
	var initial_hp: float = camp.hp
	var shots: Array[int] = [0]
	ctx.combat.player_shot_resolved.connect(func(shot: Dictionary) -> void:
		if shot.get("kind") == "camp":
			shots[0] += 1)
	var paid_wallet := int(ctx.run.gold)
	var elapsed := 0
	var before_lethal := paid_wallet
	for tick: int in range(650):
		before_lethal = int(ctx.run.gold)
		fire_at_camp(ctx)
		elapsed += 1
		if not ctx.forces.camp_alive() or ctx.run.hp <= 0.0:
			break
	var credits := int(ctx.run.gold) - before_lethal
	check(initial_hp == Rules.CAMP_HEALTH[0] and not ctx.forces.camp_alive() and ctx.run.hp > 0.0
		and shots[0] == ceili(initial_hp / float(PISTOL.damage)) and credits == 8,
		"full camp HP reaches zero from real paid-wall pistol combat and the lethal tick credits the reward")
	var after_lethal := int(ctx.run.gold)
	advance(ctx)
	check(int(ctx.run.gold) == after_lethal, "the adjacent active tick preserves the single real camp credit")
	evidence["legacy_prepared_full_health_camp"] = {"recipe": 3, "staged_hero_hp": 12, "wall_cost": 200 - paid_wallet,
		"full_hp": initial_hp, "remaining_hp": camp.hp, "real_pistol_hits": shots[0], "lethal_credit": credits,
		"elapsed_ticks": elapsed, "player_hp_after": ctx.run.hp}
	free_session(ctx)


func quiet_alarm() -> void:
	var ctx := session(4)
	var forces = ctx.forces
	var camp: Dictionary = forces.camp
	var shot: Vector3 = camp.position + 3.0 * Vector3.LEFT
	move_fixture(ctx, shot)
	var far: Vector3 = ctx.world.spawn_position()
	var patrol: Dictionary = forces.spawn_enemy("soldier", "camp", "patrol", far + Vector3.RIGHT, "night.remote")
	check(not patrol.is_empty(), "a roaming camp unit is physically outside the registered camp")
	fire_at_camp(ctx)
	var alarm: Dictionary = camp.alarm
	if not check(not alarm.is_empty(), "quiet timer fixture begins from a real camp shot"):
		free_session(ctx)
		return
	var last_hit: int = alarm.last_hit
	camp.next_at = last_hit + 5000
	if not patrol.is_empty():
		ctx.combat.tick += 400
		forces.damage_enemy(patrol.id, 1.0, "player", far + Vector3.UP * 0.5, ctx.run)
	check(alarm.last_hit == last_hit, "damage to a remote same-source patrol cannot prolong camp defense")
	ctx.combat.tick = last_hit + AI.CAMP_ALARM_QUIET_TICKS - 1
	forces.update_camp_alarm()
	check(not camp.alarm.is_empty(), "quiet alarm remains active before its frozen tenth second")
	ctx.combat.tick += 1
	forces.update_camp_alarm()
	check(camp.alarm.is_empty(), "quiet alarm clears after the full quiet interval")
	ctx.run.tick = int(ctx.combat.tick)
	ctx.combat.fallback_weapons.clear()
	camp.hp = float(PISTOL.damage)
	camp.next_at = int(ctx.run.tick) + 1
	var serial: int = camp.serial
	var before := int(ctx.run.gold)
	fire_at_camp(ctx)
	check(not forces.camp_alive() and camp.alarm.is_empty() and camp.queue.is_empty()
		and int(camp.serial) == serial and int(ctx.run.gold) == before + 8,
		"camp destruction on a due production tick cancels the queue and pays the reward once")
	advance(ctx)
	check(int(camp.serial) == serial and int(ctx.run.gold) == before + 8, "the destroyed site cannot resume production or pay again")
	free_session(ctx)


func spawn_and_restore() -> void:
	var ctx := session(3)
	var forces = ctx.forces
	var field: World = ctx.world
	var point: Vector3 = forces.find_rally_slot("soldier")
	var resident: Dictionary = forces.spawn_enemy("soldier", "camp", "garrison", point, "camp.reserve")
	if not check(not resident.is_empty(), "a legitimate production slot exists in the legacy camp"):
		free_session(ctx)
		return
	check(forces.spawn_enemy("soldier", "camp", "garrison", point + Vector3.UP, "camp.reserve").is_empty()
		and forces.spawn_failure == "height", "the shared factory rejects a suspended ground unit")
	check(forces.spawn_enemy("soldier", "camp", "garrison", point, "camp.reserve").is_empty()
		and forces.spawn_failure == "occupied", "same-step insertion reserves the first body before the next birth")
	check(forces.spawn_enemy("soldier", "patrol", "patrol", field.spawn_position(), "night.overlap").is_empty()
		and forces.spawn_failure == "player_overlap", "a ground source cannot spawn on the player")
	var cliffs := Vector2i(-1, -1)
	var water := Vector2i(-1, -1)
	for y: int in field.height:
		for x: int in field.width:
			var cell := Vector2i(x, y)
			if field.cell_kind(cell) == "water":
				water = cell
			elif field.is_walkable(cell) and not field.is_walkable(cell + Vector2i.RIGHT):
				cliffs = cell
			if field.inside(water) and field.inside(cliffs):
				break
		if field.inside(water) and field.inside(cliffs):
			break
	check(field.inside(water) and forces.spawn_reason("heavy", "patrol", "patrol", field.center(water)) == "water",
		"water has no legal dry support for any ordinary role")
	var clipped := field.center(cliffs) + Vector3.RIGHT * 0.47
	clipped.y = field.height_at(clipped)
	check(field.inside(cliffs) and forces.spawn_reason("heavy", "patrol", "patrol", clipped) == "clearance",
		"an open center cell cannot certify a heavy body clipped into its neighbor")
	var snapshot: Dictionary = JSON.parse_string(JSON.stringify(ctx.combat.snapshot()))
	var original: Dictionary = snapshot.duplicate(true)
	snapshot.forces.units[resident.id].position["@position"][1] += 0.75
	check(Combat.validate_snapshot(snapshot) and not ctx.combat.restore(snapshot)
		and forces.units[resident.id].position == point and forces.failed_restore.reason == "height",
		"the invalid new record cannot replace the previous valid in-memory state")
	snapshot.forces.erase("spawn_rules_version")
	snapshot.forces.erase("spawn_migrations")
	check(ctx.combat.restore(snapshot) and forces.units[resident.id].position.is_equal_approx(point)
		and float(forces.units[resident.id].hp) == float(resident.hp)
		and forces.spawn_migrations.size() == 1 and forces.spawn_migrations[0].id == resident.id
		and ctx.combat.snapshot().forces.kills == original.forces.kills,
		"the legacy floating resident moves to its original legal support with ID, HP and kill ledger intact")
	evidence["legacy_unambiguous_repair"] = str(forces.spawn_migrations)
	var repaired: Dictionary = JSON.parse_string(JSON.stringify(ctx.combat.snapshot()))
	check(ctx.combat.restore(repaired) and forces.spawn_migrations.size() == 1,
		"the repaired save round-trips without migrating a second time")
	free_session(ctx)


func moving_snapshot() -> void:
	var ctx := session(3)
	var field: World = ctx.world
	var forces = ctx.forces
	var tower := Vector2i(32, 122)
	var module := Vector2i(33, 122)
	if not place(ctx, "tower", tower, Vector2i(31, 122)):
		free_session(ctx)
		return
	var linked: Dictionary = ctx.combat.structures.install_module(module,
		{"id": "night.crossing.module", "content_id": "module.wood"})
	if not check(linked.ok and field.is_walkable(tower) and field.is_walkable(module),
			"the native tower and linked module both preserve movement on actual ground"):
		free_session(ctx)
		return
	position_player(ctx, Vector2i(31, 121))
	var first: Dictionary = forces.spawn_enemy("soldier", "patrol", "patrol",
		field.center(Vector2i(30, 122)), "night.crossing")
	var second: Dictionary = forces.spawn_enemy("soldier", "patrol", "patrol",
		field.center(Vector2i(31, 122)), "night.crossing")
	if not check(not first.is_empty() and not second.is_empty(),
			"two units start from genuinely free places before the crossing"):
		free_session(ctx)
		return
	for target: Vector2i in [tower, module]:
		for step_index: int in range(90):
			# Steer through the ordinary physical movement helper on both
			# buffered occupants before round-tripping the in-flight poses.
			for body: Dictionary in [second, first]:
				if float(body.position.x) < target.x + 0.72:
					forces.try_move(body, Vector3.RIGHT * 0.04, ctx.run)
			if second.cell == target and first.cell == target:
				break
		if not check(first.cell == target and second.cell == target,
				"both real bodies enter the occupied walking column %s" % target):
			free_session(ctx)
			return
		var co_located: Vector3 = second.position
		check(queries_match_grid(forces, co_located), "live movement keeps nearby units in grid order")
		move_fixture(ctx, co_located + Vector3.BACK * 0.07)
		check(not forces.spawn_reason("soldier", "patrol", "patrol", first.position).is_empty(),
			"the same in-motion pose would still fail strict entry validation")
		var image: Dictionary = JSON.parse_string(JSON.stringify(ctx.combat.snapshot()))
		if target == module:
			image.forces.erase("spawn_rules_version")
		var a: Vector3 = first.position
		var b: Vector3 = second.position
		var id_a: String = first.id
		var id_b: String = second.id
		if not check(ctx.combat.restore(image) and forces.spawn_migrations.is_empty()
				and forces.units[id_a].position == a and forces.units[id_b].position == b,
				"a legal movement save preserves both crowded poses near the player without migration"):
			free_session(ctx)
			return
		first = forces.units[id_a]
		second = forces.units[id_b]
		check(queries_match_grid(forces, co_located), "restoring a shared cell preserves query order and radius")
		position_player(ctx, Vector2i(31, 121))
	var old: Vector3 = second.position
	check(forces.try_move(second, Vector3.RIGHT * 0.04, ctx.run) and second.position.distance_squared_to(old) > 0.0,
		"the restored occupant resumes actual movement")
	evidence["walking_structures_roundtrip"] = ["tower", "module"]
	free_session(ctx)


func legacy_pose_boundaries() -> void:
	var ctx := session(3, 3301829710)
	var field: World = ctx.world
	var forces = ctx.forces
	var home := Vector2i(35, 122)
	var first: Dictionary = forces.spawn_enemy("soldier", "patrol", "patrol", field.center(home), "night.legacy")
	var second: Dictionary = forces.spawn_enemy("soldier", "patrol", "patrol", field.center(home + Vector2i.RIGHT), "night.legacy")
	if not check(not first.is_empty() and not second.is_empty(), "the legacy review starts with distinct native actors"):
		free_session(ctx)
		return
	var baseline: Dictionary = ctx.combat.snapshot_data().duplicate(true)
	var overlap := baseline.duplicate(true)
	overlap.forces.erase("spawn_rules_version")
	overlap.forces.units[second.id].position = first.position
	overlap.forces.units[second.id].cell = first.cell
	var radius := float(Rules.ENEMIES["soldier"]["radius"])
	var duplicate_repaired: bool = ctx.combat.restore(Combat.pack(overlap)) and forces.spawn_migrations.size() == 1
	if check(duplicate_repaired, "legacy duplicate centers produce a single recorded repair"):
		var moved: Dictionary = forces.units[forces.spawn_migrations[0].id]
		duplicate_repaired = forces.can_stand(moved.position, radius, moved.id) and forces.units.size() == baseline.forces.units.size() \
			and forces.spawn_migrations[0].reason == "overlap"
		check(duplicate_repaired, "the repair retains both actors and separates their physical bodies")
	check(ctx.combat.restore(Combat.pack(baseline)), "the last good legacy-fixture state remains restorable")
	var isolated := baseline.duplicate(true)
	isolated.forces.erase("spawn_rules_version")
	var island := Vector2i(42, 47)
	var wrong := field.center(island)
	var old_point: Vector3 = second.position
	check(wrong.y > 0.0 and not field.ground_route_exists(second.cell, island, radius * AI.TERRAIN_BODY_SCALE, 4, true),
		"the highland column is on a truly different plateau even with authorized excavation")
	wrong.y = 0.0
	isolated.forces.units[second.id].position = wrong
	isolated.forces.units[second.id].cell = island
	var island_rejected: bool = not ctx.combat.restore(Combat.pack(isolated)) and forces.units[second.id].position == old_point \
		and forces.failed_restore.get("repair_block") == "no_legal_same_source_point"
	check(island_rejected, "an illegal Y on an isolated highland cannot move the actor to a new component")
	check(queries_match_grid(forces, old_point), "a rejected restore retains the last good occupancy index")
	evidence["legacy_same_source_restore"] = {"duplicates_repaired": duplicate_repaired, "isolated_wrong_y_rejected": island_rejected}
	free_session(ctx)


func queries_match_grid(forces, point: Vector3) -> bool:
	for probe: Vector3 in [point, point + Vector3(0.97, 0.0, -0.45), Vector3(-0.5, 0.0, 0.5)]:
		var center := Vector2i(floori(probe.x), floori(probe.z))
		for distance: float in [0.0, 0.6, 4.75]:
			var expected: Array = []
			var radius := ceili(distance)
			for y: int in range(center.y - radius, center.y + radius + 1):
				for x: int in range(center.x - radius, center.x + radius + 1):
					for body: Dictionary in forces.buckets.get(Vector2i(x, y), {}).values():
						if Rules.planar_distance_squared(probe, body.position) <= distance * distance:
							expected.append(body.id)
			var actual: Array = forces.nearby(probe, distance).map(func(body: Dictionary): return body.id)
			if actual != expected:
				return false
	return true


func hidden_position() -> void:
	var ctx := session(3)
	var forces = ctx.forces
	var world: World = ctx.world
	position_player(ctx, Vector2i(36, 122))
	var witness: Dictionary = forces.spawn_enemy("ranged", "patrol", "patrol", world.center(Vector2i(35, 122)), "night.f1")
	if not check(not witness.is_empty(), "F1 has a living observer on the unobstructed corridor"):
		free_session(ctx)
		return
	forces.observe(witness, ctx.run)
	var observed: Vector3 = witness.last_seen
	check(witness.visible_at == ctx.run.tick and witness.last_seen_source == "sight",
		"F1 starts from the same genuinely observed target")
	ctx.combat.tick += Rules.VISION_TICKS
	position_player(ctx, HIDDEN_SITE)
	forces.observe(witness, ctx.run)
	var left: Dictionary = forces.chosen_target(witness, false)
	var first_seen: int = witness.observed
	position_player(ctx, SAFE_POSITION)
	forces.observe(witness, ctx.run)
	var right: Dictionary = forces.chosen_target(witness, false)
	check(left == right and left.get("kind") == "search" and left.get("point") == observed
		and int(witness.observed) == first_seen, "F1 keeps the same knowledge and decision for both hidden player locations")
	ctx.combat.tick = first_seen + Rules.MEMORY_TICKS
	var search: Dictionary = forces.chosen_target(witness, false)
	check(search.get("kind") == "search" and search.get("point") != observed,
		"an expired direct trail progresses to local search around its last legal report")
	ctx.combat.tick += AI.SEARCH_TICKS
	check(forces.chosen_target(witness, false).is_empty(), "the finite search relinquishes the stale lead")
	evidence["f1"] = {"observed": str(observed), "same_decision": left == right, "search_point": str(search.get("point"))}
	free_session(ctx)


func hidden_building() -> void:
	var patterns: Array = []
	for remote: String in ["", "base", "tower"]:
		var ctx := session(3)
		if not remote.is_empty():
			place(ctx, remote, HIDDEN_SITE, Vector2i(25, 110))
		position_player(ctx, SAFE_POSITION)
		for tick: int in range(445):
			advance(ctx)
		var mission_route: Array = []
		for id: String in ctx.forces.camp.scouts:
			var scout: Dictionary = ctx.forces.units.get(id, {})
			if not scout.is_empty():
				mission_route.append(scout.get("site_patrol", []))
		patterns.append(mission_route)
		check(ctx.forces.camp.known_site.is_empty() and mission_route.size() == 3,
			"F2 starts the real scouting mission without learning the remote %s" % (remote if not remote.is_empty() else "absence"))
		if not remote.is_empty():
			var distant: Dictionary = ctx.combat.structure_at(HIDDEN_SITE)
			ctx.combat.structures.damage(distant.id, 1000.0, ctx.run)
			advance(ctx)
			check(ctx.combat.structures.by_id.is_empty() and ctx.forces.camp.scouts.size() == 3,
				"demolishing the last undiscovered building keeps the original team")
		free_session(ctx)
	check(patterns[0] == patterns[1] and patterns[0] == patterns[2], "F2 patrol waypoints do not depend on an unseen building's existence")


func hostile_cover() -> void:
	var ctx := session(3)
	var field: World = ctx.world
	var origin := field.cell_at(field.spawn_position())
	var wall := origin + Vector2i.LEFT
	if not place(ctx, "wall", wall, origin):
		free_session(ctx)
		return
	var forces = ctx.forces
	var point := field.center(origin + Vector2i.LEFT * 2)
	var ranger: Dictionary = forces.spawn_enemy("ranged", "patrol", "patrol", point, "night.cover")
	if not check(not ranger.is_empty(), "the cover fixture has a native ranged unit in the opposing lane"):
		free_session(ctx)
		return
	var target := field.spawn_position() + Vector3.UP * 0.46
	var from: Vector3 = forces.aim_position(ranger)
	forces.observe(ranger, ctx.run)
	var closed: bool = field.clear_ray(from, target) and not field.clear_hostile_ray(from, target)
	check(closed and int(ranger.visible_at) == -1 and not forces.try_ranged_attack(ranger,
		{"kind": "player", "id": "player", "point": field.spawn_position()}, ctx.run),
		"the paid closed wall blocks enemy sight and windup while preserving the friendly ray")
	var structure: Dictionary = ctx.combat.structure_at(wall)
	check(forces.visible_structure(from, field.center(wall) + Vector3.UP * 0.46, wall, "wall") and ranger.siege == structure.id,
		"the same enemy can identify and target the blocking wall itself")
	var opened: Dictionary = ctx.combat.command("toggle_door", wall, ctx.run)
	forces.observe(ranger, ctx.run)
	var open_sight: bool = opened.ok and field.clear_hostile_ray(from, target) and int(ranger.visible_at) == int(ctx.combat.tick)
	check(open_sight and forces.try_ranged_attack(ranger,
		{"kind": "player", "id": "player", "point": field.spawn_position()}, ctx.run),
		"the actual open door restores enemy sight and a legal ranged windup")
	evidence["hostile_cover"] = {"closed_preserves_friendly_ray_and_covers": closed, "open_allows_sight": open_sight}
	free_session(ctx)


func full_release() -> void:
	var ctx := session(4)
	var forces = ctx.forces
	var camp: Dictionary = forces.camp
	position_player(ctx, Vector2i(6, 122))
	if not fill_guards(ctx, Rules.RAIDER_LIMIT):
		free_session(ctx)
		return
	step_camp(ctx, 1, false)
	var ids: Array = camp.raid.duplicate()
	var departed: Dictionary = {}
	for elapsed: int in range(5500):
		advance(ctx)
		for id: String in ids:
			if departed.has(id) or not forces.units.has(id):
				continue
			var member: Dictionary = forces.units[id]
			if not ctx.world.camp_contains(member.cell):
				departed[id] = elapsed + 1
		if departed.size() >= Rules.RAIDER_LIMIT:
			break
	check(ids.size() == Rules.RAIDER_LIMIT and departed.size() == Rules.RAIDER_LIMIT and ctx.run.hp > 0.0,
		"the original 50 live IDs really cross the recipe 4 camp boundary during simulation")
	var remaining: Array[Dictionary] = []
	for id: String in ids:
		if departed.has(id):
			continue
		var body: Dictionary = forces.units.get(id, {})
		if body.is_empty():
			remaining.append({"id": id, "dead": true})
		else:
			var nearby: Array = forces.nearby(body.position, 0.60).map(func(neighbor: Dictionary) -> String:
				return "%s:%s %s" % [neighbor.id, neighbor.duty, neighbor.position])
			remaining.append({"id": id, "cell": str(body.cell), "point": str(body.position), "route_index": body.route_index,
				"waypoint": str(body.get("move_to", "")), "siege": body.siege, "phase": body.duty,
				"next": str(forces.path_cache.get(id, {})), "occupancy": forces.buckets[body.cell].size(), "nearby": nearby})
	evidence["recipe4_full_release"] = {"released": ids, "boundary_crossing_ticks_after_order": departed, "gate": str(ctx.world.camp_gate_cells())}
	if not remaining.is_empty():
		evidence["recipe4_full_release"]["remaining"] = remaining
		evidence["recipe4_full_release"]["camp"] = str(camp.position)
		evidence["recipe4_full_release"]["route"] = str(forces.camp_patrol_route())
		evidence["recipe4_full_release"]["player_hp"] = ctx.run.hp
	free_session(ctx)


func frontier_guard_budget() -> void:
	var results: Array[Dictionary] = []
	for seed: int in [12, 38, 515]:
		var ctx := session(4, seed)
		var field: World = ctx.world
		var field_count := 0
		var guard_types: Dictionary = {}
		for member: Dictionary in ctx.forces.units.values():
			if member.source == "patrol":
				field_count += 1
			elif member.source == "event_guard":
				var types: Array = guard_types.get(member.squad, [])
				types.append(member.kind)
				guard_types[member.squad] = types
				var radius := float(Rules.ENEMIES[member.kind].radius) * AI.TERRAIN_BODY_SCALE
				check(field.ground_spawn_reason(member.position, radius).is_empty()
					and field.ground_route_exists(field.cell_at(field.spawn_position()), member.cell, Rules.PLAYER_RADIUS, 4),
					"the event guard stands legally inside a player-excavatable region")
		check(field_count == AI.FIELD_PATROL_LIMIT and guard_types.size() == 2
			and ctx.forces.units.size() <= Rules.NORMAL_LIMIT, "outer guard quotas preserve all core patrols and share the hard actor cap")
		for site: Dictionary in field.red_zones():
			if site.kind == "siege_boss":
				continue
			var roles: Array = guard_types.get(String(site.id) + ".guard", [])
			check(roles.size() == AI.EVENT_GUARD_LIMIT and "heavy" in roles and "ranged" in roles and "soldier" in roles,
				"each frontier loot room has the five configured mixed-role guards")
		results.append({"seed": seed, "core": field_count, "guards": guard_types, "boss": not ctx.forces.boss_site.is_empty()})
		free_session(ctx)
	evidence["frontier_guard_budget"] = results
