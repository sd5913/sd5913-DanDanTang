extends SceneTree

const Main := preload("res://scenes/main.tscn")
const Rules := preload("res://scripts/combat/combat_rules.gd")
const Flight := preload("res://scripts/core/evacuation.gd")
const Content := preload("res://scripts/progression/progression_content.gd")

const SEED := 12
const WORKLOADS := ["baseline", "raid50", "hold150", "hold120", "cap200"]
const PAD := Vector2i(34, 110)
const GATE := Vector2i(16, 110)
const RAID_POST := Vector2i(34, 121)
const RAID_WALL := Vector2i(36, 122)
const HOLD_WALL := Vector2i(34, 112)
const RAID_ORE := Vector2i(33, 121)
const HOLD_ORE := Vector2i(37, 112)
const FIELD_CLOCK := Rules.CAMP_PHASE_TICKS + 100

var game
var tag := ""
var workload := ""
var manifest_path := ""
var probe_ticks := 0
var probe_fire := false
var failure := ""
var work: Dictionary = {}


func _initialize() -> void:
	call_deferred("generate")


func generate() -> void:
	if not parse_command():
		finish(2)
		return
	open_game()
	if not require(game.writable and game.storage.load_state().get("code") == "missing", "The fixture needs an empty, writable test profile."):
		finish(1)
		return
	game.fresh_run(SEED)
	game.run.expedition_id = "expedition.fixture." + tag
	game.run.fixture = {"workload": workload, "purpose": "controlled_rendered_performance", "version": 1}
	if not game.enter_field():
		require(false, "The normal field scene could not initialize.")
		finish(1)
		return
	var prepared := false
	match workload:
		"baseline": prepared = true
		"raid50": prepared = prepare_raid()
		"hold150", "cap200": prepared = prepare_hold(workload == "cap200")
		"hold120": prepared = prepare_hold(false, true)
	if not prepared or not require(game.save_now(), "The normal Store refused the fixture snapshot."):
		finish(1)
		return
	work["expected"] = current_counts()
	work["status"] = "controlled_setup"
	work["workload"] = workload
	work["profile"] = tag
	work["profile_folder"] = ProjectSettings.globalize_path("user://qa/" + tag)
	work["seed"] = SEED
	work["layout"] = game.world.layout_fingerprint
	work["generator_version"] = game.resume_data.world.generator_version
	work["recipe_version"] = game.resume_data.world.recipe_version
	work["living_limit"] = Rules.LIVING_LIMIT
	work["profile_slot"] = "profile-a.json"
	work["tick"] = int(game.run.tick)
	work["player"] = game.run.player
	work["landing"] = game.events.s.landing
	work["flight"] = game.events.s.flight
	work["defense_ticks_remaining"] = Flight.HOLD_TICKS - int(game.events.s.hold) if game.events.s.flight == "DEFENDING" else 0
	work["tower_cells"] = tower_sites()
	work["wave_budget"] = game.combat.summary().get("waves", {})
	work["research"] = game.run.stats.duplicate()
	work["ordinary_limit"] = Rules.NORMAL_LIMIT
	work["prepared_ledger"] = game.run.ledger.duplicate()
	close_game()
	open_game()
	if not perform("resume") or not require(game.phase == "FIELD" and game.run.tick == work.tick
			and game.events.s.flight == work.flight and game.events.s.landing == work.landing
			and current_counts() == work.expected and tower_sites() == work.tower_cells,
			"The normal Continue action did not restore the fixture state."):
		finish(1)
		return
	work["store_round_trip"] = true
	work["mining_targets"] = mining_targets()
	if probe_ticks > 0:
		work["headless_probe"] = run_probe()
	if not manifest_path.is_empty():
		var output := FileAccess.open(manifest_path, FileAccess.WRITE)
		if not require(output != null, "The fixture manifest could not be opened for writing."):
			finish(1)
			return
		output.store_string(JSON.stringify(work, "  ", true, true) + "\n")
	print("PERFORMANCE_FIXTURE_READY ", JSON.stringify(work))
	finish(0)


func parse_command() -> bool:
	if not require(DisplayServer.get_name() == "headless", "Run this fixture generator with --headless."):
		return false
	for arg: String in OS.get_cmdline_user_args():
		if arg.begins_with("--test-profile="):
			tag = arg.trim_prefix("--test-profile=")
		elif arg.begins_with("--workload="):
			workload = arg.trim_prefix("--workload=")
		elif arg.begins_with("--manifest="):
			manifest_path = arg.trim_prefix("--manifest=")
		elif arg.begins_with("--probe-ticks="):
			var value := arg.trim_prefix("--probe-ticks=")
			if not require(value.is_valid_int() and int(value) > 0 and int(value) <= Flight.HOLD_TICKS,
					"Use 1–%d probe ticks for a disposable fixture." % Flight.HOLD_TICKS):
				return false
			probe_ticks = int(value)
		elif arg == "--probe-fire":
			probe_fire = true
		else:
			return require(false, "Unknown fixture argument: " + arg)
	if not require(tag.begins_with("perf_") and tag.is_valid_identifier() and tag.length() <= 72,
			"Use a new --test-profile=perf_<identifier> after Godot's -- separator."):
		return false
	if not require(workload in WORKLOADS, "Choose one workload: " + ", ".join(WORKLOADS)):
		return false
	if not require(not DirAccess.dir_exists_absolute("user://qa/" + tag), "That test profile already exists. Choose a fresh perf_ tag."):
		return false
	if not require(not probe_fire or probe_ticks > 0, "--probe-fire requires --probe-ticks."):
		return false
	return require(manifest_path.is_empty() or (manifest_path.is_absolute_path() and manifest_path.get_extension() == "json"
		and not FileAccess.file_exists(manifest_path)), "Use a new absolute .json path for the optional manifest.")


func open_game() -> void:
	game = Main.instantiate()
	root.add_child(game)
	game.set_process(false)
	game.set_physics_process(false)


func close_game() -> void:
	if is_instance_valid(game):
		root.remove_child(game)
		game.free()
		game = null


func finish(code: int) -> void:
	if code != 0:
		printerr("PERFORMANCE_FIXTURE_FAILED ", failure)
	close_game()
	var audio_deadline := Time.get_ticks_msec() + 250
	while Time.get_ticks_msec() < audio_deadline:
		await process_frame
	quit(code)


func require(condition: bool, reason: String) -> bool:
	if not condition and failure.is_empty():
		failure = reason
	return condition


func perform(action: String, payload: Dictionary = {}) -> bool:
	var result: Dictionary = game.perform(action, payload)
	return require(result.get("ok", false), "%s %s: %s" % [action, str(payload), result.get("message", result.get("reason", ""))])


func advance_clock(tick: int) -> void:
	game.run.tick = tick
	game.combat.tick = tick


func place_player(cell: Vector2i) -> void:
	var point: Vector3 = game.world.center(cell)
	game.run.player = Rules.write_position(point)
	game.run.aim = game.run.player.duplicate()
	game.aim = point
	game.world.tick_visibility(point, game.vision_radius(), game.run.tick)


func find_vantage(cell: Vector2i, adjacent: bool) -> bool:
	for radius: int in range(1, 4):
		for row: int in range(-radius, radius + 1):
			for col: int in range(-radius, radius + 1):
				if maxi(absi(col), absi(row)) != radius:
					continue
				var candidate := cell + Vector2i(col, row)
				if not game.world.is_walkable(candidate) or not game.world.building_at(candidate).is_empty():
					continue
				if adjacent and not game.world.can_reach_near(game.world.center(candidate), cell):
					continue
				place_player(candidate)
				if game.world.is_cell_visible(cell):
					return true
	return require(false, "No legal build or module vantage at %s." % str(cell))


func build(kind: String, cell: Vector2i) -> bool:
	return find_vantage(cell, kind == "wall" or kind == "base") and perform("build_" + kind, {"cell": cell})


func prepare_resources(vision: int, wall: int, attack: int) -> void:
	# Setup grants stay inside this expendable profile. All purchases are charged by normal actions.
	game.combat.credit(game.run, 500.0, "controlled_fixture_budget")
	game.run.stats.vision = vision
	game.run.stats.wall = wall
	game.run.stats.attack = attack
	game.run.stats.health = 3
	game.run.max_hp = Content.STARTING_HP + 2.0 * float(game.run.stats.health)
	game.run.hp = game.run.max_hp - 2.0
	for element: String in ["gold", "wood", "water"]:
		var discovery := {}
		for i: int in range(Content.KNOWLEDGE_REQUIRED):
			discovery["fixture.%s.%d" % [element, i]] = true
		game.run.discovered["element." + element] = discovery


func attach_group(host: Vector2i, element: String, sites: Array[Vector2i]) -> bool:
	var content := "module." + element
	for cell: Vector2i in sites:
		if not find_vantage(cell, false) or not perform("craft", {"id": content}):
			return false
		var card := ""
		for id: String in game.run.items:
			var item: Dictionary = game.run.items[id]
			if item.get("content_id") == content and item.get("location") == "bag":
				card = id
				break
		if not require(not card.is_empty(), "Craft did not place a module in the real inventory.") \
				or not perform("item_use", {"id": card, "cell": cell}):
			return false
	return require(game.combat.structures.by_cell[host].groups.has(element), "The expected %s group did not activate on %s." % [element, str(host)])


func fill_garrison() -> bool:
	var forces = game.combat.forces
	for slot: int in range(Rules.RAIDER_LIMIT):
		var kind: String = forces.next_camp_kind()
		var point: Vector3 = forces.find_rally_slot(kind)
		if not require(point.is_finite(), "No free rally slot for garrison member %d." % slot):
			return false
		if not require(not forces.spawn_enemy(kind, "camp", "garrison", point, "camp.reserve").is_empty(), "The normal unit factory could not fill the garrison."):
			return false
		forces.camp.serial += 1
	forces.camp.next_at = int(game.run.tick) + 1
	return require(forces.garrison().size() == Rules.RAIDER_LIMIT, "Camp does not contain 50 genuine garrison bodies.")


func prepare_raid() -> bool:
	advance_clock(FIELD_CLOCK)
	prepare_resources(2, 1, 0)
	if not require(game.world.is_walkable(RAID_POST), "The current world recipe does not support the raid post."):
		return false
	const HOST := Vector2i(33, 120)
	if not build("tower", HOST) \
			or not attach_group(HOST, "gold", [Vector2i(31,119), Vector2i(32,119), Vector2i(31,120), Vector2i(32,120)]) \
			or not attach_group(HOST, "wood", [Vector2i(34,120), Vector2i(35,120), Vector2i(35,119), Vector2i(36,119)]) \
			or not build("tower", Vector2i(33,124)) \
			or not build("tower", Vector2i(34,119)) \
			or not build("wall", RAID_WALL) \
			or not build("wall", Vector2i(35,121)):
		return false
	if not spawn_pressure(Vector2i(38, 122), 5, RAID_WALL, "fixture.wild.raid") or not fill_garrison():
		return false
	place_player(RAID_POST)
	# A squad observed this fixed rally target in the fixture precondition.
	game.combat.forces.reports = {"point": game.combat.player_point(game.run), "seen": game.run.tick}
	game.combat.forces.update_run(game.run)
	work["player_ore"] = cell_pair(RAID_ORE)
	work["watch_wall"] = cell_pair(RAID_WALL)
	work["muster"] = Rules.RAIDER_LIMIT
	return true


func prepare_hold(capacity: bool, reinforced: bool = false) -> bool:
	advance_clock(FIELD_CLOCK)
	prepare_resources(3, 5, 3 if reinforced else 1)
	if reinforced:
		game.run.stats.range = 1
		game.run.stats.speed = 2
	if not require(game.world.floor_support(GATE) == "soil", "Seed layout lost the western breakthrough tile.") \
			or not build("tower", GATE) or not build("base", Vector2i(32, 110)):
		return false
	# The base, radio and signal use production commands. This player position is a setup precondition.
	place_player(Vector2i(31, 110))
	if not perform("radio") or not require(game.events.s.landing == cell_pair(PAD), "Seed changed its deterministic radio landing.") \
			or not perform("craft", {"id": "item.signal"}) or not perform("collect_nearby"):
		return false
	const HOST := Vector2i(33, 112)
	if not build("tower", HOST) \
			or not attach_group(HOST, "gold", [Vector2i(31,111), Vector2i(32,111), Vector2i(31,112), Vector2i(32,112)]) \
			or not attach_group(HOST, "wood", [Vector2i(33,113), Vector2i(34,113), Vector2i(35,113), Vector2i(36,113)]):
		return false
	const WEST_TOWER := Vector2i(31, 110)
	if not build("tower", WEST_TOWER) \
			or not attach_group(WEST_TOWER, "water", [Vector2i(30,110), Vector2i(29,110), Vector2i(28,110), Vector2i(27,110)]):
		return false
	var tower_cells: Array[Vector2i] = [Vector2i(31,109), Vector2i(32,113), Vector2i(35,112), Vector2i(36,112)]
	if reinforced:
		tower_cells.append_array([Vector2i(33,107), Vector2i(37,111), Vector2i(30,112), Vector2i(33,115)])
	else:
		tower_cells.append(Vector2i(33,108))
	for cell: Vector2i in tower_cells:
		if not build("tower", cell):
			return false
	var wall_cells: Array[Vector2i] = [HOLD_WALL, Vector2i(36,110), Vector2i(36,111), Vector2i(34,108), Vector2i(32,109)]
	if reinforced:
		wall_cells.append_array([Vector2i(31,108), Vector2i(32,108), Vector2i(33,108), Vector2i(35,108), Vector2i(36,108), Vector2i(36,109)])
	for cell: Vector2i in wall_cells:
		if not build("wall", cell):
			return false
	# The camp approach crosses a normal grade-one soil seam opened before the timed defense.
	var seam := Vector2i(32, 114)
	if not require(game.combat.damage_soil(seam, game.world.soil_hp(seam), "player", game.run).get("destroyed", false),
			"The southern approach could not be prepared through the production excavation rule."):
		return false
	if reinforced and not build("wall", seam):
		return false
	if not spawn_pressure(Vector2i(35, 112), 7, HOLD_WALL, "fixture.wild.hold") or not fill_garrison():
		return false
	var ordinary_target := Rules.NORMAL_LIMIT if capacity else 150 - Flight.PIONEERS
	if not fill_patrols(ordinary_target) or not fill_wave("pioneer"):
		return false
	place_player(PAD + Vector2i.DOWN)
	if capacity and not stage_demon():
		return false
	if capacity:
		var ordinary_for_capacity := Rules.LIVING_LIMIT - Flight.PIONEERS - Flight.MAIN_WAVE - 1
		if not fill_demon_opposition(ordinary_for_capacity) or not fill_patrols(ordinary_for_capacity):
			return false
		work["fixture_ordinary_above_production_quota"] = maxi(0, ordinary_for_capacity - Rules.NORMAL_LIMIT)
	if not perform("signal") or not require(game.events.s.flight == "DEFENDING", "The live signal command did not begin the defense."):
		return false
	if capacity:
		var main_ids: Array = game.combat.forces.waves.main.ids
		if not require(not main_ids.is_empty(), "The main wave could not produce its initial unit.") \
				or not stage_wave_unit(main_ids[0], 0) or not fill_wave("main", true):
			return false
		# The late-wave fixture starts after its documented pre-roll. hold150 starts at the full 120 s.
		game.events.s.hold = int(game.run.tick) - int(game.events.s.first_signal)
	if not stage_breakthrough() or not require(game.world.soil_hp(HOLD_ORE) > 0.0, "The hold must retain a mineable tile near the player."):
		return false
	if reinforced:
		# Stage two earlier sapper hits so that stronger towers still face a live breakthrough.
		var earlier_damage := 2.0 * float(Rules.ENEMIES.sapper.dig)
		var loosened: Dictionary = game.combat.damage_soil(GATE, earlier_damage, "horde", game.run)
		if not require(loosened.get("ok", false) and not loosened.get("destroyed", false), "The strengthened defense needs a live residual soil gate."):
			return false
	game.combat.forces.status_cache.clear()
	game.combat.forces.update_run(game.run)
	var counts := current_counts()
	if not require(counts.living == Rules.LIVING_LIMIT if capacity else counts.active == 150,
			"The fixture did not reach its declared population: " + str(counts)):
		return false
	work["watch_wall"] = cell_pair(HOLD_WALL)
	work["player_ore"] = cell_pair(HOLD_ORE)
	work["breakthrough_soil"] = cell_pair(GATE)
	work["breakthrough_tower"] = game.combat.structures.by_cell[GATE].id
	work["breakthrough_soil_hp"] = game.world.soil_hp(GATE)
	work["released_garrison"] = int(game.combat.forces.camp.last_release)
	work["reinforced_defense"] = reinforced
	return true


func spawn_pressure(origin: Vector2i, count: int, target: Vector2i, squad: String) -> bool:
	var forces = game.combat.forces
	var destination: Dictionary = game.combat.structure_at(target)
	for i: int in count:
		var kind := "ranged" if i % 3 == 0 else "soldier"
		var point: Vector3 = forces.open_position(origin, kind, 2)
		if not require(point.is_finite(), "The local crowd has no legal space."):
			return false
		var unit: Dictionary = forces.spawn_enemy(kind, "patrol", "patrol", point, squad)
		if not require(not unit.is_empty(), "The normal unit factory refused a close attacker."):
			return false
		unit.siege = destination.id
	forces.patrol_routes[squad] = [origin, origin + Vector2i.RIGHT, origin]
	return true


func fill_patrols(required: int) -> bool:
	var forces = game.combat.forces
	var sites: Array = game.world.patrol_sites()
	var order := 0
	while forces.ordinary_alive() < required and order < Rules.NORMAL_LIMIT * 2:
		var site: Dictionary = sites[order % sites.size()]
		var kind := "ranged" if order % 7 == 0 else ("medium" if order % 9 == 0 else "soldier")
		var point: Vector3 = forces.open_position(site.cell, kind, 4)
		if point.is_finite():
			var unit: Dictionary = forces.spawn_enemy(kind, "patrol", "patrol", point, site.id)
			if not unit.is_empty():
				var route: Array = forces.patrol_routes.get(site.id, [])
				unit.route_index = order % maxi(1, route.size())
		order += 1
	return require(forces.ordinary_alive() == required, "Ordinary living count did not reach %d." % required)


func fill_wave(kind: String, stage_on_approach: bool = false) -> bool:
	var forces = game.combat.forces
	var wave: Dictionary = forces.waves[kind]
	for slot: int in int(wave.count) - int(wave.spawned):
		var before := int(wave.spawned)
		advance_clock(int(wave.next_at))
		forces.step_waves()
		if not require(int(wave.spawned) == before + 1, "The %s queue could not place birth %d: %s." % [kind, before, wave.block_reason]):
			return false
		if stage_on_approach and not stage_wave_unit(wave.ids[before], before):
			return false
	return true


func stage_wave_unit(id: String, ordinal: int) -> bool:
	var forces = game.combat.forces
	var unit: Dictionary = forces.units[id]
	# Older cohorts have already advanced from their actual entry, leaving space for later births.
	var centre := Vector2i(8 + ordinal % 7, 110) if int(unit.cell.x) < GATE.x else Vector2i(47 + ordinal % 7, 111)
	var point: Vector3 = forces.open_position(centre, unit.kind, 2)
	if not require(point.is_finite(), "The advancing cohort has no unoccupied point on its approach."):
		return false
	move_fixture_unit(unit, point)
	return true


func move_fixture_unit(unit: Dictionary, point: Vector3) -> void:
	var forces = game.combat.forces
	forces.unindex(unit)
	unit.cell = game.world.cell_at(point)
	unit.position = point
	forces.index(unit)


func stage_breakthrough() -> bool:
	var forces = game.combat.forces
	var pion: Dictionary = forces.waves.pioneer
	var approach := Vector2i(15, 110)
	var point: Vector3 = game.world.center(approach) + Vector3(0.29, 0, 0)
	point.y = game.world.height_at(point)
	var sapper: Dictionary = Rules.ENEMIES.sapper
	var dig_dps := float(sapper.dig) / (float(sapper.wall_period) * Rules.TICK_SECONDS)
	for id: String in pion.ids:
		var unit: Dictionary = forces.units.get(id, {})
		if unit.is_empty() or unit.kind != "sapper" or unit.cell.x >= GATE.x:
			continue
		if not require(game.world.can_dig_from(point, GATE, 0.27) and forces.can_stand(point, float(sapper.radius), id),
				"The western pioneer has no legitimate stance at its breakthrough tile."):
			return false
		move_fixture_unit(unit, point)
		# Verify that the normal pathfinder chooses this soil before any attack is issued.
		for step: int in range(120):
			var next: Vector2i = game.world.next_step(approach, PAD, dig_dps, float(sapper.speed))
			if next == GATE:
				return true
			game.world.tick_navigation()
		return require(false, "The western pioneer does not take the intended production dig path.")
	return require(false, "No actual pioneer from the western finite wave can reach the soil gate.")


func stage_demon() -> bool:
	var forces = game.combat.forces
	forces.release_garrison(game.world.center(PAD))
	forces.damage_camp(float(forces.camp.hp), game.world.center(PAD), game.run)
	game.events.camp_fell(int(game.run.tick))
	advance_clock(int(game.events.s.due) - 1)
	game.physics_step()
	if not require(game.events.s.demon == "WARNING" and not game.events.s.warning_cell.is_empty(), "The normal demon warning did not get a legal entrance."):
		return false
	advance_clock(int(game.events.s.warning_tick) + Flight.WARNING_TICKS - 1)
	game.physics_step()
	if not require(game.combat.wave_status("demon").get("spawned", 0) == 1, "The normal demon transition did not fill its reserved slot."):
		return false
	game.events.confirm_demon_birth()
	work["demon_warning_cell"] = game.events.s.warning_cell.duplicate()
	return true


func fill_demon_opposition(ordinary_target: int) -> bool:
	var forces = game.combat.forces
	var origin := Rules.read_cell(game.events.s.warning_cell)
	const SQUAD := "fixture.wild.demon"
	var route: Array[Vector2i] = []
	var required: int = ordinary_target - forces.ordinary_alive()
	for shift: Vector2i in [Vector2i(2,0), Vector2i(0,2), Vector2i(-2,0), Vector2i(0,-2), Vector2i(3,0), Vector2i(0,3)]:
		if route.size() >= required:
			break
		var cell := origin + shift
		if not game.world.is_walkable(cell):
			continue
		var kind := "ranged" if route.is_empty() else "soldier"
		var point: Vector3 = forces.free_point(cell, kind)
		if not point.is_finite():
			continue
		if not require(not forces.spawn_enemy(kind, "patrol", "patrol", point, SQUAD).is_empty(), "The normal unit factory refused a demon opposition member."):
			return false
		route.append(cell)
	if not route.is_empty():
		forces.patrol_routes[SQUAD] = route
	work["demon_nearby_patrol"] = route.size()
	return true


func cell_pair(cell: Vector2i) -> Array:
	return [cell.x, cell.y]


func current_counts() -> Dictionary:
	var forces = game.combat.forces
	var units: Dictionary = forces.units
	var counts := {"living": units.size(), "active": 0, "garrison": 0, "sleeping": 0, "by_kind": {}, "by_source": {}}
	for unit: Dictionary in units.values():
		if unit.sleeping:
			counts.sleeping += 1
		elif unit.duty == "garrison":
			counts.garrison += 1
		else:
			counts.active += 1
		var kinds: Dictionary = counts.by_kind
		kinds[unit.kind] = int(kinds.get(unit.kind, 0)) + 1
		var sources: Dictionary = counts.by_source
		sources[unit.source] = int(sources.get(unit.source, 0)) + 1
	return counts


func tower_sites() -> Array[Dictionary]:
	var records: Array[Dictionary] = []
	for tower: Dictionary in game.combat.structures.by_id.values():
		if tower.kind == "tower":
			records.append({"id": tower.id, "cell": cell_pair(tower.cell), "support": game.world.floor_support(tower.cell), "groups": tower.groups.duplicate()})
	# JSON sorts maps by key; original structure array order survives normal saves.
	return records


func mining_targets() -> Array[Dictionary]:
	var ore := Rules.read_cell(work.get("player_ore", []))
	var results: Array[Dictionary] = []
	if ore == Rules.NO_CELL:
		return results
	var viewport := root.get_visible_rect().size
	var origin: Vector3 = game.combat.player_point(game.run) + Vector3.UP * 0.46
	var middle: Vector2i = game.world.cell_at(origin)
	var ordered: Array[Vector2i] = [ore]
	for row: int in range(-4, 5):
		for col: int in range(-4, 5):
			var cell := middle + Vector2i(col, row)
			if cell != ore:
				ordered.append(cell)
	for cell: Vector2i in ordered:
		var hp: float = game.world.soil_hp(cell)
		if hp <= 0 or not game.world.is_cell_visible(cell) or not game.world.building_at(cell).is_empty():
			continue
		var aim: Vector3 = game.world.center(cell) + Vector3.UP * 0.49
		if origin.distance_to(aim) > Rules.WEAPONS["weapon.pistol"].range or game.world.trace_ray(origin, aim).get("cell") != cell:
			continue
		var surface: Vector3 = game.world.surface_center(cell)
		var pixel: Vector2 = game.camera.unproject_position(surface)
		if not Rect2(Vector2.ZERO, viewport).has_point(pixel):
			continue
		var pick: Vector3 = game.world.pick_surface(game.camera.project_ray_origin(pixel), game.camera.project_ray_normal(pixel))
		if not pick.is_finite() or game.world.cell_at(pick) != cell:
			continue
		var normalized := pixel / viewport
		results.append({"cell": cell_pair(cell), "soil_hp": hp, "viewport_fraction": [normalized.x, normalized.y]})
	return results


func run_probe() -> Dictionary:
	var metrics := {"ticks": 0, "phase": "FIELD", "max_living": int(work.expected.living),
		"max_garrison": int(work.expected.garrison), "max_bolt_jobs": 0,
		"max_visible": 0, "tower_shots": {}, "wall_damage_ticks": 0, "wall_heal_ticks": 0, "wall_destroyed": false,
		"breakthrough_ground_tick": -1, "gate_hp": -1.0, "minimum_hp": game.run.hp, "visibility_revisions": 0,
		"probe_fire": probe_fire, "player_excavated": 0, "max_slowed": 0, "last_release": 0}
	var watched_wall := Rules.read_cell(work.get("watch_wall", []))
	var gate := Rules.read_cell(work.get("breakthrough_soil", []))
	var starts: int = game.world.visibility_revision
	var ready := {}
	var target_index := 0
	var previous_wall: Dictionary = game.combat.structure_at(watched_wall)
	for tower: Dictionary in game.combat.structures.by_id.values():
		ready[tower.id] = int(tower.ready_at)
	for iteration: int in probe_ticks:
		game.firing = false
		if probe_fire and target_index < work.mining_targets.size():
			var target := Rules.read_cell(work.mining_targets[target_index].cell)
			if game.world.soil_hp(target) <= 0.0:
				metrics.player_excavated += 1
				target_index += 1
			else:
				game.aim = game.world.surface_center(target)
				game.firing = true
		game.physics_step()
		metrics.ticks += 1
		if game.phase != "FIELD" or not is_instance_valid(game.combat):
			game.finish_transition(true)
			break
		metrics.last_release = maxi(int(metrics.last_release), int(game.combat.forces.camp.last_release))
		metrics.max_living = maxi(int(metrics.max_living), game.combat.forces.units.size())
		metrics.minimum_hp = minf(float(metrics.minimum_hp), float(game.run.hp))
		if iteration % 20 == 0:
			metrics.max_garrison = maxi(int(metrics.max_garrison), game.combat.forces.garrison().size())
			metrics.visibility_revisions = game.world.visibility_revision - starts
			if game.combat.has_method("metrics_snapshot"):
				metrics.combat_counters = game.combat.metrics_snapshot()
			var visible := 0
			var slowed := 0
			for unit: Dictionary in game.combat.forces.units.values():
				if game.world.is_cell_visible(unit.cell): visible += 1
				if int(unit.slow_until) > int(game.run.tick): slowed += 1
			metrics.max_visible = maxi(int(metrics.max_visible), visible)
			metrics.max_slowed = maxi(int(metrics.max_slowed), slowed)
		var bolts: int = game.combat.jobs.filter(func(job: Dictionary) -> bool: return job.kind == "bolt").size()
		metrics.max_bolt_jobs = maxi(int(metrics.max_bolt_jobs), bolts)
		var wall: Dictionary = game.combat.structure_at(watched_wall)
		if not previous_wall.is_empty():
			if wall.is_empty(): metrics.wall_destroyed = true
			elif wall.hp < previous_wall.hp: metrics.wall_damage_ticks += 1
			elif wall.hp > previous_wall.hp: metrics.wall_heal_ticks += 1
		previous_wall = wall
		for tower: Dictionary in game.combat.structures.by_id.values():
			if tower.kind == "tower" and tower.ready_at != ready.get(tower.id) and tower.reason == String(tr("射击")):
				metrics.tower_shots[tower.id] = int(metrics.tower_shots.get(tower.id, 0)) + 1
			ready[tower.id] = int(tower.ready_at)
		if gate != Rules.NO_CELL:
			metrics.gate_hp = game.world.soil_hp(gate)
			var tower: Dictionary = game.combat.structure_at(gate)
			if metrics.breakthrough_ground_tick < 0 and tower.get("id", "") == work.breakthrough_tower and tower.get("support", "") == "ground":
				metrics.breakthrough_ground_tick = int(game.run.tick)
	metrics.phase = game.phase
	if is_instance_valid(game.world):
		metrics.visibility_revisions = game.world.visibility_revision - starts
	metrics.flight = game.events.s.flight
	metrics.hold = game.events.s.hold
	metrics.last_damage_source = game.run.get("last_damage_source", "")
	if is_instance_valid(game.combat) and game.combat.has_method("metrics_snapshot"):
		metrics.combat_counters = game.combat.metrics_snapshot()
	return metrics
