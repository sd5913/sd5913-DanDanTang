extends SceneTree

const Main := preload("res://scenes/main.tscn")
const Layout := preload("res://scripts/world/world_layout.gd")
const CONTROLS := [&"move_up", &"move_right", &"move_down", &"move_left"]
const TICKS := 2500

var game: Node
var alternate: Camera3D
var default: Camera3D
var shots: Array[Array] = []
var actions: Array[Array] = []
var rejected_angles: Array = []
var checkpoints: Array[Array] = []
var moves_offcamera := 0
var previous_unit_position: Dictionary = {}


func _initialize() -> void:
	call_deferred("replay")


func option(prefix: String) -> String:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with(prefix):
			return arg.trim_prefix(prefix)
	return ""


func replay() -> void:
	var destination := option("--result=")
	var profile := option("--test-profile=")
	var lens := option("--lens=")
	if DisplayServer.get_name() != "headless" or not profile.begins_with("night_l2_camera_") \
			or not destination.is_absolute_path() or FileAccess.file_exists(destination) or not lens in ["default", "alternate"]:
		printerr("Use a new night_l2_camera_ profile, a fresh result and default or alternate lens.")
		quit(2)
		return
	root.content_scale_aspect = Window.CONTENT_SCALE_ASPECT_KEEP
	game = Main.instantiate()
	root.add_child(game)
	game.set_physics_process(false)
	if not game.resume_data.is_empty() or not game.perform("deploy", {"seed": 12}).ok:
		printerr("Fresh camera-equivalence deployment failed.")
		quit(2)
		return
	while game.warming_frames > 0:
		await process_frame
	game.set_process(false)
	default = game.camera
	alternate = Camera3D.new()
	alternate.keep_aspect = default.keep_aspect
	alternate.projection = default.projection
	alternate.size = 23.0
	alternate.near = default.near
	alternate.far = default.far
	game.session.add_child(alternate)
	var active := default if lens == "default" else alternate
	active.current = true
	game.combat.profile_timing = true
	game.combat.player_shot_resolved.connect(record_shot)
	for tick in TICKS:
		var player: Vector3 = game.point(game.run.player)
		game.actor.position = player
		game.camera = default
		game.update_field_camera(0.01, Vector2.ZERO, false)
		alternate.transform = default.transform.translated(Vector3(0.42, 0.0, 0.0))
		game.camera = active
		game.world.update_foreground_view(active, player, 0.01)
		if tick >= 320 and tick % 24 == 8:
			Input.action_press(CONTROLS[(tick / 24) % CONTROLS.size()])
		elif tick % 24 == 23:
			for action in CONTROLS:
				Input.action_release(action)
		if tick % 33 == 0:
			try_shot(tick, player, active)
		game.physics_step()
		if tick % 25 == 0:
			sample_rules(active)
		if float(game.run.hp) <= 0.0:
			break
	var file := FileAccess.open(destination, FileAccess.WRITE)
	if file == null:
		quit(2)
		return
	file.store_string(JSON.stringify({"lens": lens, "seed": 12, "fingerprint": game.world.layout_fingerprint,
		"tick": game.run.tick, "actions": actions, "rejected_non_equivalent": rejected_angles,
		"shots": shots, "checkpoints": checkpoints, "movement_out_of_frame_samples": moves_offcamera,
		"source_signature": option("--source-signature="), "pid": OS.get_process_id()}))
	file.close()
	print("NIGHT_CAMERA ", lens, " actions=", actions.size(), " shots=", shots.size(), " after ", game.run.tick, " ticks")
	for action in CONTROLS:
		Input.action_release(action)
	if game.transition_active:
		game.finish_transition(true)
	game.queue_free()
	await process_frame
	quit(0 if not actions.is_empty() and actions.size() == shots.size() else 1)


func try_shot(tick: int, player: Vector3, active: Camera3D) -> void:
	var selected_cell := Vector2i(-1, -1)
	var nearest := 2.3
	for id: int in game.world.visible_indices():
		var cell := Layout.coordinate(id)
		if cell.y > floori(player.z) or game.world.soil_grade(cell) != 1:
			continue
		var ground: Vector3 = game.world.center(cell)
		var distance := player.distance_to(ground)
		if distance < nearest:
			selected_cell = cell
			nearest = distance
	if selected_cell.x < 0:
		return
	var target: Vector3 = game.world.surface_center(selected_cell)
	var standard := equivalent_aim(default, target)
	var wide := equivalent_aim(alternate, target)
	game.camera = active
	if standard.is_empty() or wide.is_empty() or bool(standard.mining) != bool(wide.mining) \
			or bool(standard.camp) != bool(wide.camp) or Vector3(standard.target).distance_to(wide.target) > 0.0002:
		rejected_angles.append([tick, [selected_cell.x, selected_cell.y]])
		return
	var screen: Vector2 = active.unproject_position(target)
	var event := InputEventMouseButton.new()
	event.position = screen
	event.button_index = MOUSE_BUTTON_LEFT
	event.pressed = true
	root.push_input(event, true)
	var release := event.duplicate() as InputEventMouseButton
	release.pressed = false
	root.push_input(release, true)
	actions.append([tick, [selected_cell.x, selected_cell.y], coords(standard.target), bool(standard.mining)])


func equivalent_aim(camera: Camera3D, target: Vector3) -> Dictionary:
	game.camera = camera
	var screen: Vector2 = camera.unproject_position(target)
	return game.sample_aim(screen) if game.field_pointer_available(screen) else {}


func record_shot(shot: Dictionary) -> void:
	shots.append([shot.tick, shot.kind, coords(shot.target), coords(shot.impact), String(shot.hit_id).get_file()])


func sample_rules(camera: Camera3D) -> void:
	var units: Array[Array] = []
	for id: String in game.combat.forces.units:
		var unit: Dictionary = game.combat.forces.units[id]
		var position: Vector3 = unit.position
		if not camera.is_position_in_frustum(position) and previous_unit_position.has(id) and previous_unit_position[id] != position:
			moves_offcamera += 1
		previous_unit_position[id] = position
		units.append([id.get_file(), unit.kind, unit.duty, coords(position), unit.hp, unit.observed, coords(unit.last_seen), coords(unit.goal)])
	var camp: Dictionary = game.combat.forces.camp
	checkpoints.append([game.run.tick, game.run.hp, game.run.gold, coords(game.point(game.run.player)),
		camp.hp, camp.phase, camp.departed, camp.serial, str(game.combat.forces.rng.state), JSON.stringify(units).sha256_text()])


func coords(point: Vector3) -> Array:
	return [roundi(point.x * 1000.0), roundi(point.y * 1000.0), roundi(point.z * 1000.0)] if point.is_finite() else []
