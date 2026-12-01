extends SceneTree

const Main := preload("res://scenes/main.tscn")
const Rules := preload("res://scripts/combat/combat_rules.gd")
const Strategy := preload("res://tests/acceptance/night_strategy.gd")
const Layout := preload("res://scripts/world/world_layout.gd")
const BUDGET := 10
const FIXTURE_START := Rules.CAMP_PHASE_TICKS + 100

var game: Node


func _initialize() -> void:
	call_deferred("prepare")


func option(prefix: String) -> String:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with(prefix):
			return arg.trim_prefix(prefix)
	return ""


func prepare() -> void:
	var profile := option("--test-profile=")
	var kind := option("--fixture=")
	var seed_text := option("--seed=")
	var output := option("--fixture-manifest=")
	if DisplayServer.get_name() != "headless" or not profile.begins_with("night_l2_") or not profile.is_valid_identifier() \
			or not kind in ["small", "mixed50", "open"] or not seed_text.is_valid_int() or not output.is_absolute_path() \
			or FileAccess.file_exists(output) or DirAccess.dir_exists_absolute("user://qa/" + profile):
		await finish(2, "Use a fresh night_l2_ profile, seed, small/mixed50/open fixture and fresh manifest path.")
		return
	game = Main.instantiate()
	root.add_child(game)
	game.set_process(false)
	game.set_physics_process(false)
	if not game.writable or not game.perform("prepare_next", {"seed": int(seed_text)}).ok:
		await finish(1, "Could not initialize the legitimate map and isolated profile.")
		return
	# The three independent profiles use the same replay identity and RNG streams.
	game.run.expedition_id = "expedition.night.%s.%s" % [kind, seed_text]
	if not game.enter_field():
		await finish(1, "Could not enter the generated field.")
		return
	var world: Node = game.world
	var arena := choose_arena(kind == "mixed50")
	if arena == Strategy.NO_CELL:
		await finish(1, "No natural playable ring near the requested encounter.")
		return
	var player: Vector3 = world.center(arena)
	game.run.player = Rules.write_position(player)
	game.aim = player
	game.actor.position = player
	game.run.tick = FIXTURE_START
	game.combat.tick = FIXTURE_START
	world.tick_visibility(player, game.vision_radius(), FIXTURE_START)
	game.combat.credit(game.run, float(BUDGET), "controlled_fixture_budget")
	var cohort := prepare_camp() if kind == "mixed50" else prepare_group(arena, kind)
	var size := 50 if kind == "mixed50" else (4 if kind == "small" else 8)
	if cohort.size() != size or not cohort.values().has("ranged"):
		await finish(1, "%s spawned %d/%d real enemies and needs a ranged threat (last rejection %s)." % [kind, cohort.size(), size, game.combat.forces.spawn_failure])
		return
	game.run.fixture = {"kind": kind, "version": 1, "budget": BUDGET, "cohort_size": size, "arena": [arena.x, arena.y]}
	if not game.save_now():
		await finish(1, "The production Store refused the prepared save: " + String(game.hud.feedback.text))
		return
	# prepare_next wrote the first slot. The field save is the next alternating slot.
	var directory := ProjectSettings.globalize_path("user://qa/" + profile)
	var field_file := directory.path_join("profile-b.json")
	if not FileAccess.file_exists(field_file):
		await finish(1, "Could not identify the persisted prepared field file.")
		return
	var slot := field_file.get_file()
	var manifest := FileAccess.open(output, FileAccess.WRITE)
	if manifest == null:
		await finish(1, "Could not open the fixture manifest.")
		return
	manifest.store_string(JSON.stringify({"profile": profile, "seed": int(seed_text), "kind": kind, "layer": "L1 setup for L2 inputs",
		"clock": FIXTURE_START, "arena": [arena.x, arena.y], "gold": game.run.gold, "health": game.run.hp,
		"cohort": cohort, "save_slot": slot, "save_sha256": FileAccess.get_sha256(field_file),
		"fingerprint": world.layout_fingerprint, "budget_origin": "isolated fixture grant before replay", "geometry": "natural generated support"}))
	manifest.close()
	await finish(0, "%s seed %s arena %s, %d real opponents, starting life %s and %d gold" % [kind, seed_text, arena, cohort.size(), game.run.hp, game.run.gold])


func choose_arena(camp_test: bool) -> Vector2i:
	var world: Node = game.world
	var attraction: Vector3 = world.spawn_position()
	if camp_test and world.camp_exit_cells().size() >= 2:
		attraction = world.center(world.camp_exit_cells()[1])
	var score := INF
	var choice := Strategy.NO_CELL
	var ring: Array[Vector2i] = []
	for row in range(110, 126):
		for col in range(16, 51):
			var cell := Vector2i(col, row)
			var center: Vector3 = world.center(cell)
			var distance := center.distance_to(attraction)
			if (camp_test and world.camp_contains(cell)) or distance >= score or not world.building_at(cell).is_empty():
				continue
			ring.clear()
			for offset: Vector2i in Strategy.RING:
				ring.append(cell + offset)
			if not open_ring(cell, ring):
				continue
			score = distance
			choice = cell
	return choice


func open_ring(center: Vector2i, ring: Array[Vector2i]) -> bool:
	var world: Node = game.world
	var floor_y: float = world.center(center).y
	for z in range(-1, 2):
		for x in range(-1, 2):
			var cell := center + Vector2i(x, z)
			if not world.is_walkable(cell) or absf(world.center(cell).y - floor_y) > 0.05:
				return false
	for i in ring.size():
		var a: Vector3 = world.center(ring[i])
		var b: Vector3 = world.center(ring[(i + 1) % ring.size()])
		if not world.can_move(a, b, Rules.PLAYER_RADIUS):
			return false
	return true


func prepare_camp() -> Dictionary:
	var forces: Object = game.combat.forces
	var cohort: Dictionary = {}
	for unit: Dictionary in forces.garrison():
		cohort[unit.id] = unit.kind
	while cohort.size() < Rules.RAIDER_LIMIT:
		var kind: String = forces.next_camp_kind()
		var point: Vector3 = forces.find_rally_slot(kind)
		var unit: Dictionary = forces.spawn_enemy(kind, "camp", "garrison", point, "camp.reserve")
		if unit.is_empty():
			return cohort
		cohort[unit.id] = unit.kind
		forces.camp.serial += 1
	# Release remains a real production rule tick in the ordinary-input replay.
	forces.camp.next_at = FIXTURE_START + Rules.FIRST_PRODUCTION
	return cohort


func prepare_group(center: Vector2i, kind: String) -> Dictionary:
	var world: Node = game.world
	var forces: Object = game.combat.forces
	var group := "qa.matched.patrol"
	var roster: Array[String] = ["soldier", "soldier", "soldier", "ranged"]
	if kind == "open":
		roster.append_array(["soldier", "heavy", "medium", "ranged"])
	var route: Array[Vector2i] = [center + Vector2i(-1, -1), center + Vector2i(1, -1), center + Vector2i(1, 1)]
	var cohort: Dictionary = {}
	var slots: Array[Vector2i] = []
	for direction: Vector2i in Strategy.DIRECTIONS:
		for sideways in [-1, 0, 1]:
			slots.append(center + 2 * direction + sideways * Vector2i(direction.y, direction.x))
	for enemy_kind: String in roster:
		for cell: Vector2i in slots:
			var context := {"anchor": center, "route": route}
			var start: Vector3 = world.center(cell)
			var unit: Dictionary = forces.spawn_enemy(enemy_kind, "patrol", "patrol", start, group, false, context)
			if unit.is_empty():
				continue
			unit.site_patrol = route
			cohort[unit.id] = enemy_kind
			break
	return cohort


func finish(code: int, message: String) -> void:
	print("NIGHT_PAIR_FIXTURE ", message)
	if is_instance_valid(game):
		game.queue_free()
		await process_frame
	quit(code)
