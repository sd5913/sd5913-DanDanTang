extends SceneTree

const Main := preload("res://scenes/main.tscn")
const PLAYER := Vector3(37.65, 0.0, 122.5)
const RALLY_SLOT := Vector3(40.18, 0.0, 121.5)
const PISTOL_DAMAGE := 2.0

var game: Node
var shots: Array[Dictionary] = []
var checks := 0
var failures := 0


func _initialize() -> void:
	call_deferred("run_suite")


func run_suite() -> void:
	if DisplayServer.get_name() != "headless" or not Array(OS.get_cmdline_user_args()).any(is_test_profile):
		printerr("Use headless mode and a fresh, valid --test-profile.")
		quit(2)
		return
	root.content_scale_aspect = Window.CONTENT_SCALE_ASPECT_KEEP
	game = Main.instantiate()
	root.add_child(game)
	game.set_physics_process(false)
	if not check(game.resume_data.is_empty() and game.perform("deploy", {"seed": 12}).ok,
			"deploy seed 12 from an empty isolated profile"):
		finish()
		return
	while game.warming_frames > 0:
		await process_frame
	game.set_process(false)
	game.run.player = game.coords(PLAYER)
	game.actor.position = PLAYER
	game.update_field_camera(0.01, Vector2.ZERO, false)
	game.world.tick_visibility(PLAYER, 3.5, game.run.tick)
	game.combat.player_shot_resolved.connect(func(shot: Dictionary): shots.append(shot))
	var forces = game.combat.forces
	var soldier: Dictionary = forces.spawn_enemy("soldier", "camp", "garrison", RALLY_SLOT, "camp.reserve")
	if not check(not soldier.is_empty() and game.world.is_position_visible(RALLY_SLOT),
			"a legal waiting reserve is visible on the seed-12 front"):
		finish()
		return
	var center: Vector3 = forces.aim_position(soldier)
	var screen: Vector2 = game.camera.unproject_position(center)
	check(game.field_pointer_available(screen), "the same world pointer reaches the field in every case")
	var active := click_as(soldier, "patrol", screen)
	check(float(active.aim[1]) > 0.0 and active.hit == soldier.id and active.damage == PISTOL_DAMAGE,
		"an active ordinary soldier is aimed at and loses real pistol HP")
	check(not forces.targetable({"hp": soldier.hp, "duty": "garrison", "sleeping": false}),
		"the tower target predicate still excludes waiting camp reserves")
	var reserve := click_as(soldier, "garrison", screen)
	check(float(reserve.aim[1]) > 0.0 and reserve.hit == soldier.id and reserve.damage == PISTOL_DAMAGE,
		"the identical pointer selects and actually damages an awake waiting reserve")
	soldier.duty = "garrison"
	var hp: float = soldier.hp
	var direct := fire({"fire": true, "aim_world": center})
	check(direct.get("hit_id") == soldier.id and float(soldier.hp) == hp - PISTOL_DAMAGE,
		"the existing physical shot into the same waiting body damages it")
	game.world.tick_visibility(PLAYER, 0.5, game.run.tick)
	var hidden: Dictionary = game.sample_aim(screen)
	check(not hidden.visible, "an unscouted reserve supplies no precise target to the pointer")
	game.world.tick_visibility(PLAYER, 3.5, game.run.tick)
	forces.unindex(soldier)
	forces.units.erase(soldier.id)
	var boss: Dictionary = forces.spawn_enemy("boss", "red_zone", "sleeping", RALLY_SLOT, "test.dormant", true)
	if not check(not boss.is_empty(), "the sleeping boss control fits on the same ground"):
		finish()
		return
	var sleeping := click_as(boss, "sleeping", screen)
	check(sleeping.hit == "" and sleeping.damage == 0.0 and boss.sleeping,
		"the same crosshair does not pick or damage the sleeping boss")
	var boss_center: Vector3 = forces.aim_position(boss)
	var direct_sleeping := fire({"fire": true, "aim_world": boss_center})
	check(direct_sleeping.get("hit_id") == "" and float(boss.hp) == float(boss.max_hp) and boss.sleeping,
		"a physical ray through the sleeping boss still does no damage and leaves it sleeping")
	boss.sleeping = false
	var awake := click_as(boss, "boss", screen)
	check(awake.hit == boss.id and awake.damage == PISTOL_DAMAGE,
		"waking the same boss makes the identical pointer and live shot reach it")
	finish()


func is_test_profile(arg: String) -> bool:
	if not arg.begins_with("--test-profile="):
		return false
	var tag := arg.trim_prefix("--test-profile=")
	return tag.is_valid_identifier() and tag.length() <= 72


func click_as(unit: Dictionary, duty: String, screen: Vector2) -> Dictionary:
	unit.duty = duty
	var before: float = unit.hp
	var sample: Dictionary = game.sample_aim(screen)
	var event := InputEventMouseButton.new()
	event.position = screen
	event.button_index = MOUSE_BUTTON_LEFT
	event.pressed = true
	root.push_input(event, true)
	var release := event.duplicate() as InputEventMouseButton
	release.pressed = false
	root.push_input(release, true)
	var input: Dictionary = game.pending_shot.duplicate()
	game.pending_shot.clear()
	input["fire"] = not input.is_empty()
	var shot := fire(input)
	var row := {"duty": duty, "screen": [screen.x, screen.y], "aim": game.coords(sample.target),
		"kind": shot.get("kind", ""), "hit": shot.get("hit_id", ""),
		"hp_before": before, "hp_after": unit.hp, "damage": before - float(unit.hp)}
	print("PLAYER_TARGETING_CASE ", JSON.stringify(row))
	return row


func fire(input: Dictionary) -> Dictionary:
	game.run.tick += 19
	game.combat.tick = game.run.tick
	var previous := shots.size()
	game.combat.step_weapon(game.run, input)
	return shots.back() if shots.size() > previous else {}


func check(condition: bool, label: String) -> bool:
	checks += 1
	if not condition:
		failures += 1
		printerr("FAIL ", label)
	return condition


func finish() -> void:
	print("PLAYER_TARGETING ", {"checks": checks, "failures": failures})
	game.queue_free()
	quit(0 if failures == 0 else 1)
