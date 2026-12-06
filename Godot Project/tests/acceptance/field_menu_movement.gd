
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


func check_construction_disengage() -> void:
	var position := position_now()
	var forces = game.combat.forces
	var threat := {"id": "test.build_threat", "hp": 1.0, "sleeping": false, "duty": "raid",
		"position": position + Vector3(8.0, 0.0, 0.0), "holds_target": true, "swing": {}, "visible_at": -1}
	threat.cell = game.world.cell_at(threat.position)
	forces.units[threat.id] = threat
	forces.index(threat)
	game.alert_until = game.run.tick + 200
	game._active_alert = {"kind": "tower_under_attack"}
	check(game.toggle_construction(), "A battle and facility alert outside the local radius still allow construction.")
	if game.construction_active:
		game.toggle_construction()
	game.alert_until = -1
	game._active_alert.clear()

	forces.unindex(threat)
	threat.position = position + Vector3(4.0, 0.0, 0.0)
	threat.cell = game.world.cell_at(threat.position)
	forces.index(threat)
	check(not game.toggle_construction(), "An active enemy in the local radius still blocks construction.")
	threat.sleeping = true
	check(not game.construction_blocked(), "Sleeping enemies do not block construction.")
	threat.sleeping = false
	threat.duty = "garrison"
	check(not game.construction_blocked(), "Waiting reserves do not block construction.")
	forces.unindex(threat)
	forces.units.erase(threat.id)

	var tick: int = game.run.tick
	var last_hit: int = game.run.hit_tick
	var grace_ticks := roundi(1.5 * Engine.physics_ticks_per_second)
	game.run.hit_tick = tick
	game.run.tick = tick + grace_ticks - 1
	check(game.construction_blocked(), "Taking damage briefly blocks construction.")
	game.run.tick += 1
	check(not game.construction_blocked(), "Construction unlocks after 1.5 seconds without a new hit.")
	game.run.hit_tick = last_hit
	game.run.tick = tick

	var flight: String = game.events.s.flight
	for state: String in ["DEFENDING", "BOARDING_WINDOW"]:
		game.events.s.flight = state
		check(game.construction_blocked(), "Construction remains blocked during evacuation state " + state)
	game.events.s.flight = flight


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
	check_construction_disengage()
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
	safe_build_reticle()
	game.queue_free()
	await process_frame
	print("FIELD_MENU_MOVEMENT checks=", checks, " failures=", failures)
	quit(1 if failures else 0)


func safe_build_reticle() -> void:
	# Use a fresh field after the focus-loss test. Keep the actual construction
	# and combat owners in the same scene so both aim presentations are checked.
	if game.paused_sim:
		game.dispatch("pause", {})
	game.select_mode("fire")
	game.update_range_reticle(true, position_now(), 0.016)
	check(game.aim_reticle.visible, "Exploration shows the actual weapon range guide.")
	if not game.toggle_construction():
		check(false, "A safe office allows construction mode.")
		return
	var wheel_button := InputEventMouseButton.new()
	wheel_button.button_index = MOUSE_BUTTON_RIGHT
	wheel_button.pressed = true
	wheel_button.position = game.hud._map_box.get_global_rect().get_center()
	game._unhandled_input(wheel_button)
	check(not game.hud._build_wheel.visible, "A right click over the HUD map stays out of construction.")
	game.hud._build_button.grab_focus()
	game.hud.open_build_wheel()
	game.update_range_reticle(true, position_now(), 0.016)
	check(game.hud._build_wheel.visible and not game.aim_reticle.visible, "The radial interface owns the field cursor.")
	check(game.hud._build_wheel.has_focus(), "Wheel navigation takes focus from the prior HUD button.")
	for index in 3:
		wheel_key(KEY_RIGHT)
	wheel_key(KEY_ENTER)
	check(game.construction_active and game.mode == "build_tower", "Enter confirms the highlighted sector instead of toggling Build.")
	game.ready_construction()
	game.choose_construction("wall")
	var previous: Vector2i = game.wall_extension
	var preview = game.hud._range_preview
	var before_rotation: Array = preview.construction_view_state()
	var rotate := InputEventKey.new()
	rotate.keycode = KEY_R
	rotate.pressed = true
	game._unhandled_input(rotate)
	check(game.mode == "build_wall" and game.wall_extension == Vector2i(-previous.y, previous.x)
		and not game.reload_pressed, "Construction rotates the office door without reloading.")
	check(preview.construction_view_state() != before_rotation, "Rotation invalidates the frozen-clock canvas preview.")
	var cell: Vector2i = game.world.cell_at(position_now())
	var destination := Vector2i(-1, -1)
	for y in range(-1, 2):
		for x in range(-1, 2):
			var neighbor := cell + Vector2i(x, y)
			if game.build_preview(neighbor).ok:
				destination = neighbor
				break
		if destination != Vector2i(-1, -1):
			break
	if destination == Vector2i(-1, -1):
		check(false, "The fixture provides a legal rotated door position.")
		return
	game.selected = destination
	var funds: int = game.run.gold
	var angle: int = game.CombatScript.Structures.DOOR_SPANS.find(game.wall_extension)
	game._confirm_construction()
	var door: Dictionary = game.combat.structures.by_cell.get(destination, {})
	check(door.get("door_axis", -1) == angle and int(game.run.gold) == funds - game.CombatScript.Rules.BUILDINGS.wall.cost,
		"The real placement charges funds and matches the rotated preview.")
	if door.is_empty():
		return
	game.select_mode("recover")
	check(game.recovery_preview(destination).ok, "The newly placed door is an eligible recovery target.")
	game.aim = game.world.center(destination)
	game.aim_visible = true
	game.aim_available = true
	game.update_build_views(true)
	check(game.cursor.visible and game.cursor.material_override.albedo_color == game.PLACE_OK_TINT,
		"Recovery retains its own visible eligibility feedback.")
	game._confirm_construction()
	check(game.mode == "fire" and not game.construction_active, "Recovery resumes the combat clock.")
	advance(game.CombatScript.Rules.SALVAGE_TICKS + 1)
	check(not game.combat.structures.by_cell.has(destination), "The actual recovery timer removes the door.")
	game.update_range_reticle(true, position_now(), 0.016)
	check(game.aim_reticle.visible, "The range guide returns as soon as fire mode resumes.")
	if game.toggle_construction():
		var threat: Dictionary = game.combat.forces.spawn_enemy("soldier", "merge_test", "patrol",
			game.world.center(destination), "merge_test.threat")
		check(not threat.is_empty(), "The map admits a real nearby soldier.")
		if not threat.is_empty():
			var clock: int = game.run.tick
			advance(1)
			check(not game.construction_active and game.mode == "fire" and int(game.run.tick) == clock + 1,
				"New danger closes construction and resumes the combat clock.")
	else:
		check(false, "The fixture can enter safe construction before the enemy arrives.")


func wheel_key(code: int) -> void:
	var key := InputEventKey.new()
	key.keycode = code
	key.pressed = true
	root.push_input(key, true)
	key.pressed = false
	root.push_input(key, true)
