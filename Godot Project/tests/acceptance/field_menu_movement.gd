
extends SceneTree

const Main := preload("res://scenes/main.tscn")

var game
var failures := 0
var checks := 0


func _initialize() -> void:
	call_deferred("run_case")


func check(condition: bool, description: String) -> void:
	checks += 1
	if not condition:
		failures += 1
		printerr("FAIL ", description)


func advance(ticks: int) -> void:
	for i in ticks:
		game._physics_process(0.01)


func position_now() -> Vector3:
	return game.point(game.run.player)


func left_at(point: Vector2) -> void:
	var event := InputEventMouseButton.new()
	event.position = point
	event.global_position = point
	event.button_index = MOUSE_BUTTON_LEFT
	event.pressed = true
	game._input(event)
	game._unhandled_input(event)


func run_case() -> void:
	var isolated := Array(OS.get_cmdline_user_args()).any(func(arg: String) -> bool:
		return arg.begins_with("--test-profile=field_menu_") and arg.trim_prefix("--test-profile=").is_valid_identifier())
	if not isolated or DisplayServer.get_name() != "headless":
		quit(2)
		return
	game = Main.instantiate()
	root.add_child(game)
	game.set_physics_process(false)
	game.set_process(false)
	await process_frame
	if not game.dispatch("deploy", {"seed": "271828"}).ok:
		quit(2)
		return
	advance(1)
	Input.action_press(&"move_down")
	var spawn := position_now()
	advance(3)
	check(spawn.distance_to(position_now()) > 0.07, "Unobstructed movement establishes the fixture.")
	for surface: String in ["build", "backpack"]:
		var before := position_now()
		var tick: int = game.run.tick
		if surface == "build":
			game.toggle_construction()
			game.hud.open_build_wheel()
			check(game.construction_active and game.hud._build_wheel.visible, "Build mode opened the wheel.")
		else:
			game.hud.open_panel("backpack")
			check(game.hud.panels.visible and game.hud.panels.active_panel() == "backpack", "Backpack really opened.")
		advance(3)
		var during := position_now()
		check(before.distance_to(during) > 0.07, "Holding movement continues immediately through opening " + surface)
		var expected: int = tick if surface == "build" else tick + 3
		check(game.run.tick == expected and game.combat.tick == expected, "Only build mode freezes world time.")
		Input.action_release(&"move_down")
		Input.action_press(&"move_up")
		advance(3)
		check(position_now().distance_to(before) < 0.024, "Reversing direction with the menu open follows the held input.")
		Input.action_release(&"move_up")
		var still := position_now()
		advance(2)
		check(still == position_now(), "Releasing movement while the menu is open stops the actor.")
		var mouse: Vector2 = game.hud._build_button.get_global_rect().get_center()
		left_at(mouse)
		check(game.pending_shot.is_empty() and not game.firing, "A left click on an actual HUD control cannot queue a shot.")
		Input.action_press(&"move_down")
		var cancel := InputEventKey.new()
		cancel.keycode = KEY_ESCAPE
		cancel.pressed = true
		game._unhandled_input(cancel)
		check(not game.hud.panels.visible and not game.hud._build_wheel.visible, "Esc closes the game menu.")
		var before_close := position_now()
		advance(3)
		check(position_now().distance_to(before_close) > 0.07, "Closing the menu keeps the held direction.")
		Input.action_release(&"move_down")
		Input.action_press(&"move_up")
		advance(3)
		Input.action_release(&"move_up")
		if surface == "build":
			game.toggle_construction()
			check(not game.construction_active and game.mode == "fire", "Leaving construction restores exploration.")
		Input.action_press(&"move_down")
	Input.action_release(&"move_down")
	var cursor := position_now()
	var clock: int = game.run.tick
	check(game.dispatch("pause", {}).ok and game.paused_sim, "Normal pause is still available.")
	Input.action_press(&"move_down")
	advance(5)
	check(position_now() == cursor and game.run.tick == clock, "Pause freezes rules and traversal.")
	check(game.dispatch("pause", {}).ok and not game.paused_sim, "Normal pause resumes.")
	advance(3)
	check(position_now() == cursor, "A still-held movement key remains guarded after an actual pause.")
	Input.action_release(&"move_down")
	advance(1)
	Input.action_press(&"move_down")
	advance(3)
	check(position_now().distance_to(cursor) > 0.07, "Neutral release lets fresh movement resume.")
	game._notification(Node.NOTIFICATION_APPLICATION_FOCUS_OUT)
	var focus_play := position_now()
	advance(3)
	check(game.paused_sim and position_now() == focus_play, "Focus loss pauses and clears held gameplay input.")
	Input.action_release(&"move_down")
	game.queue_free()
	await process_frame
	print("FIELD_MENU_MOVEMENT checks=", checks, " failures=", failures)
	quit(1 if failures else 0)
