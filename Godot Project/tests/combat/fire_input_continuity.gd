extends "res://tests/combat/player_targeting.gd"


func run_suite() -> void:
	if DisplayServer.get_name() != "headless" or not Array(OS.get_cmdline_user_args()).any(is_test_profile):
		quit(2)
		return
	root.size = Vector2i(1920, 1080)
	game = Main.instantiate()
	root.add_child(game)
	game.set_physics_process(false)
	if not check(game.resume_data.is_empty() and game.perform("deploy", {"seed": 786433}).ok,
			"deploy an isolated field"):
		finish()
		return
	while game.warming_frames > 0:
		await process_frame
	game.set_process(false)
	var player: Vector3 = game.world.spawn_position()
	game.combat.player_shot_resolved.connect(func(shot: Dictionary): shots.append(shot))
	var known: Vector2 = game.camera.unproject_position(player + Vector3(0.4, 0.0, -0.4))
	var hud_pos: Vector2 = game.hud._backpack_button.get_global_rect().get_center()
	var elsewhere: Vector2 = game.camera.unproject_position(player + Vector3(-1.2, 0.0, -0.3))
	var fog := find_fog_point()
	if not check(game.field_pointer_available(known) and game.field_pointer_available(elsewhere)
			and not game.field_pointer_available(hud_pos) and fog.is_finite(), "fixture has field, fog and HUD pointers"):
		finish()
		return
	button(fog, true)
	advance_to_shot()
	if shots.is_empty():
		finish()
		return
	check(game.firing and not bool(shots.back().aim_scouted), "blind press starts an ordinary held shot")
	move_pointer(known)
	advance_to_shot()
	var restored: Dictionary = shots.back()
	check(game.firing and bool(restored.aim_scouted), "the same press reprojects the next shot after leaving fog")
	move_pointer(hud_pos)
	game._process(0.01)
	advance_to_shot()
	check(game.firing and shots.back().target == restored.target, "ordinary HUD keeps the last valid world target")
	move_pointer(elsewhere)
	advance_to_shot()
	check(game.firing and shots.back().target.distance_to(restored.target) > 0.1, "returning to the world reprojects while held")
	button(hud_pos, false)
	var before := shots.size()
	advance_steps(30)
	check(not game.firing and shots.size() == before and not game.hud.panels.visible,
		"HUD release ends world fire without clicking a panel")
	button(hud_pos, true)
	move_pointer(known)
	advance_steps(30)
	check(not game.firing and shots.size() == before, "HUD-origin drags cannot become fire")
	button(known, false)
	button(known, true)
	button(known, false)
	game._process(0.01)
	advance_steps(2)
	check(shots.size() == before + 1, "a tap between render and physics steps is accepted once")
	button(fog, true)
	game.hud.open_panel("backpack")
	check(not game.firing and game.pending_shot.is_empty(), "opening the backpack cancels all fire input")
	game.hud.dismiss()
	button(fog, false)
	button(known, true)
	game._notification(Node.NOTIFICATION_WM_WINDOW_FOCUS_OUT)
	check(game.paused_sim and not game.firing and game.pending_shot.is_empty(), "window focus loss pauses and clears ownership")
	game.perform("pause")
	move_pointer(elsewhere)
	var after_focus := shots.size()
	advance_steps(30)
	check(shots.size() == after_focus, "motion on focus regain cannot restart old input")
	button(elsewhere, false)
	finish()


func find_fog_point() -> Vector2:
	for x in range(370, 1640, 65):
		for y in range(260, 720, 70):
			var at := Vector2(x, y)
			if not game.field_pointer_available(at):
				continue
			var sample: Dictionary = game.sample_aim(at)
			if not sample.visible and sample.target.is_finite():
				return at
	return Vector2.INF


func button(at: Vector2, pressed: bool) -> void:
	var ev := InputEventMouseButton.new()
	ev.position = at
	ev.global_position = at
	ev.button_index = MOUSE_BUTTON_LEFT
	ev.pressed = pressed
	ev.button_mask = MOUSE_BUTTON_MASK_LEFT if pressed else 0
	root.push_input(ev, true)


func move_pointer(at: Vector2) -> void:
	var ev := InputEventMouseMotion.new()
	ev.position = at
	ev.button_mask = MOUSE_BUTTON_MASK_LEFT
	root.push_input(ev, true)


func advance_steps(count: int) -> void:
	for i in count:
		game.physics_step()


func advance_to_shot() -> void:
	var before := shots.size()
	for i in 35:
		game.physics_step()
		if shots.size() > before:
			return
	check(false, "an eligible shot reached the fixed step")


func finish() -> void:
	print("FIRE_INPUT_CONTINUITY ", {"checks": checks, "failures": failures})
	game.queue_free()
	quit(0 if failures == 0 else 1)
