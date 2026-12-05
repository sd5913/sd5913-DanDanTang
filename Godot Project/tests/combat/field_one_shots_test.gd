extends SceneTree

const Main := preload("res://scenes/main.tscn")
const TABLE := Vector2i(31, 123)

var recorded: Array[Dictionary] = []
var game: Node
var checks := 0
var failures := 0


func _initialize() -> void:
	call_deferred("run_suite")


func run_suite() -> void:
	if not Array(OS.get_cmdline_user_args()).any(func(a: String): return a.begins_with("--test-profile=")):
		quit(2)
		return
	game = Main.instantiate()
	root.add_child(game)
	game.set_physics_process(false)
	if not check(game.resume_data.is_empty() and game.perform("deploy", {"seed": 12}).ok, "isolated recipe-7 field opens"):
		finish()
		return
	while game.warming_frames > 0:
		await process_frame
	game.set_process(false)
	game.one_shots.played.connect(func(event: Dictionary): recorded.append(event))
	game.one_shots._rng.seed = 872385
	check(is_equal_approx(game.one_shots.listener.rotation.y, deg_to_rad(game.field_camera_yaw)),
		"ear orientation follows the field's camera yaw in radians")
	test_stream_formats()
	test_wood()
	test_enemy()
	await test_rapid_kia()
	test_footsteps()
	await test_injury_and_death()
	finish()


func test_stream_formats() -> void:
	var oneshots = game.one_shots
	var spatial: Array = oneshots.ENEMY_DEATHS + [oneshots.WOOD]
	var global: Array = oneshots.FOOTSTEPS + oneshots.INJURIES + [oneshots.KIA, oneshots.PLAYER_DEATH]
	for clips: Array in [spatial, global]:
		for clip: AudioStreamWAV in clips:
			check(clip.format == AudioStreamWAV.FORMAT_16_BITS and clip.mix_rate == 44100
				and clip.loop_mode == AudioStreamWAV.LOOP_DISABLED and clip.stereo == (clips == global),
				"import preserves the intended PCM16, rate, channels and nonlooping flag")


func test_wood() -> void:
	var old: float = game.world.soil_hp(TABLE)
	var origin: Vector3 = game.world.tower_support_point(TABLE)
	check(String(game.world.furniture_at(TABLE).get("kind")) == "table_1" and old > 1.0, "real desk available")
	game.combat.damage_soil(TABLE, 1.0, "player", game.run)
	check(events("wood_break").is_empty(), "a nonlethal chip emits no recorded wood break")
	game.combat.damage_soil(TABLE, old, "player", game.run)
	game.combat.damage_soil(TABLE, old, "player", game.run)
	var wood := events("wood_break")
	check(wood.size() == 1 and wood[0].position == [origin.x, origin.y, origin.z],
		"the real final player blow emits once from the physical table")
	var second := nearby_table()
	check(second != Vector2i(-1, -1), "second wooden fixture available")
	if second != Vector2i(-1, -1):
		var result: Dictionary = game.combat.damage_soil(second, game.world.soil_hp(second), "horde", game.run)
		check(result.destroyed and events("wood_break").size() == 1, "another source cannot trigger the player's recorded wood break")


func nearby_table() -> Vector2i:
	for y in range(119, 126):
		for x in range(27, 36):
			var cell := Vector2i(x, y)
			if String(game.world.furniture_at(cell).get("kind", "")).begins_with("table_"):
				return cell
	return Vector2i(-1, -1)


func test_enemy() -> void:
	var forces: RefCounted = game.combat.forces
	var listener: Vector3 = game.one_shots.listener.global_position
	var at := Vector3.INF
	for x in range(29, 34):
		var point: Vector3 = game.world.center(Vector2i(x, 122))
		if forces.spawn_reason("soldier", "patrol", "patrol", point).is_empty():
			at = point
			break
	if not check(at.is_finite(), "legal enemy ground near listener"):
		return
	for source: String in ["tower", "player", "enemy"]:
		var unit: Dictionary = forces.spawn_enemy("soldier", "patrol", "patrol", at, "audio.test")
		if not check(not unit.is_empty(), "legally spawned " + source):
			return
		forces.damage_enemy(unit.id, 999.0, source, at, game.run)
		check(not forces.units.has(unit.id), "actual death removes the enemy")
	check(events("enemy_death").size() == 3 and events("enemy_kia").size() == 1,
		"every death starts a world clip; only the player final hit starts the independent confirmation")
	game.one_shots.enemy_died(listener + Vector3.RIGHT * 22.0, "tower")
	check(events("enemy_death").size() == 3, "the hard cutoff rejects an inaudible request")
	for i in 50:
		game.one_shots.enemy_died(listener + Vector3.RIGHT * (20.0 - i * 0.36), "tower")
	var playing: Array = game.one_shots.enemy_voices.filter(func(voice: AudioStreamPlayer3D): return voice.playing)
	check(playing.size() == game.one_shots.ENEMY_LIMIT, "50 requests keep exactly six death voices")
	check(events("enemy_death")[-1].position[0] < listener.x + 3.0, "a nearer death can evict a far voice")
	check_pool("enemy_death", 4)


func test_rapid_kia() -> void:
	var forces: RefCounted = game.combat.forces
	var oneshots = game.one_shots
	var point: Vector3 = game.world.center(Vector2i(31, 122))
	if not forces.spawn_reason("soldier", "patrol", "patrol", point).is_empty():
		point = game.world.center(Vector2i(32, 122))
	oneshots.begin_field(point, oneshots.listener.rotation.y)
	var before := events("enemy_kia").size()
	for source: String in ["player", "explosive", "tower", "player"]:
		var unit: Dictionary = forces.spawn_enemy("soldier", "patrol", "patrol", point, "audio.test")
		if not check(not unit.is_empty(), "rapid-kill fixture spawns a real enemy"):
			return
		forces.damage_enemy(unit.id, 999.0, source, point, game.run)
		check(not forces.units.has(unit.id), "the rapid-kill fixture confirms the death")
	check(events("enemy_kia").size() == before + 1, "only the first rapid kill sounds immediately")
	await wait_real_seconds(1.15)
	var cues := events("enemy_kia")
	if check(cues.size() == before + 3, "all three rapid player kills sound; the tower kill stays silent"):
		for i in range(before + 1, cues.size()):
			check(int(cues[i].usec) - int(cues[i - 1].usec) >= 275000,
				"confirmations have distinct audible onsets")
	oneshots.begin_field(point, oneshots.listener.rotation.y)
	before = events("enemy_kia").size()
	for i in 12:
		oneshots.enemy_died(point, "player")
	check(events("enemy_kia").size() == before + 1, "first cue of a new burst plays immediately")
	await wait_real_seconds(1.30)
	check(events("enemy_kia").size() == before + 4, "a massive burst drains four cues without an old backlog")
	check(oneshots.kia_voice.max_polyphony == 2, "at most two fading confirmations can overlap")
	oneshots.enemy_died(point, "player")
	oneshots.enemy_died(point, "player")
	before = events("enemy_kia").size()
	oneshots.set_sfx_gain(0.0)
	oneshots.set_sfx_gain(1.0)
	await wait_real_seconds(0.40)
	check(events("enemy_kia").size() == before and not oneshots.kia_voice.playing,
		"muting cancels current and queued confirmations")


func wait_real_seconds(seconds: float) -> void:
	var deadline := Time.get_ticks_usec() + int(seconds * 1000000.0)
	while Time.get_ticks_usec() < deadline:
		await process_frame


func test_footsteps() -> void:
	game.one_shots.footstep_distance(0.0, true)
	game.one_shots.footstep_distance(4.0, false)
	check(events("footstep").is_empty(), "stationary and blocked movement are silent")
	for i in 360:
		game.one_shots.footstep_distance(0.04, true)
	check(events("footstep").size() == 12, "1.2-metre stride follows actual accumulated distance")
	for i in 60:
		game.one_shots.footstep_distance(0.02, true)
	check(events("footstep").size() == 13, "slower travel takes twice as many ticks to reach a stride")
	for i in 20:
		game.one_shots.footstep_distance(0.06, true)
	check(events("footstep").size() == 14, "faster travel reaches the stride in fewer ticks")
	check_pool("footstep", 3)


func test_injury_and_death() -> void:
	var c: Node = game.combat
	var position: Vector3 = c.player_point(game.run)
	c.damage_player(1.0, position, game.run, "test")
	c.damage_player(1.0, position, game.run, "test")
	c.tick += 30
	c.damage_player(1.0, position, game.run, "test")
	check(events("player_injured").size() == 2, "only actual nonlethal HP losses emit injury")
	check_pool("player_injured", 2)
	c.tick += 30
	c.damage_player(99.0, position, game.run, "test")
	c.damage_player(99.0, position, game.run, "test")
	game.one_shots.player_damaged(0.0)
	check(events("player_injured").size() == 2 and events("player_died").size() == 1,
		"lethal damage immediately starts one death clip")
	var voice: AudioStreamPlayer = game.one_shots.death_voice
	game.discard_scene()
	paused = true
	await create_timer(0.09, true).timeout
	check(is_instance_valid(voice) and voice.playing and not voice.stream_paused,
		"death audio outlives expedition teardown and tree pause")
	paused = false


func events(cue: String) -> Array:
	return recorded.filter(func(event: Dictionary): return event.cue == cue)


func check_pool(cue: String, variants: int) -> void:
	var previous := ""
	var chosen := {}
	for event: Dictionary in events(cue):
		if event.sample == previous:
			check(false, cue + " does not repeat adjacent samples")
			break
		previous = event.sample
		chosen[previous] = true
	check(chosen.size() == variants, cue + " reaches every configured sample")


func check(ok: bool, label: String) -> bool:
	checks += 1
	if not ok:
		failures += 1
		printerr("FAIL ", label)
	return ok


func finish() -> void:
	print("FIELD_ONE_SHOTS ", {"checks": checks, "failures": failures})
	game.queue_free()
	quit(0 if failures == 0 else 1)
