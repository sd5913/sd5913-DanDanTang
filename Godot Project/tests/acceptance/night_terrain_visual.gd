extends SceneTree

const Main := preload("res://scenes/main.tscn")
const Layout := preload("res://scripts/world/world_layout.gd")
const CASE_CELLS := [Vector2i(29, 119), Vector2i(30, 119), Vector2i(31, 119), Vector2i(32, 119), Vector2i(33, 119)]

var errors: Array[String] = []


func _initialize() -> void:
	call_deferred("capture_fixture")


func option(prefix: String) -> String:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with(prefix):
			return arg.trim_prefix(prefix)
	return ""


func check(passed: bool, message: String) -> void:
	if not passed:
		errors.append(message)


func capture_fixture() -> void:
	var output := option("--evidence-dir=")
	if not output.is_absolute_path() or not option("--test-profile=").begins_with("night_visual_"):
		printerr("Expected a new night_visual_ profile and an absolute evidence directory.")
		quit(2)
		return
	if DisplayServer.get_name() == "headless":
		printerr("Texture evidence needs the Windows renderer. A dummy renderer cannot capture pixels.")
		quit(2)
		return
	DirAccess.make_dir_recursive_absolute(output)
	var viewport := SubViewport.new()
	viewport.own_world_3d = true
	viewport.size = Vector2i(1280, 720)
	viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(viewport)
	var game: Node = Main.instantiate()
	viewport.add_child(game)
	game.set_process(false)
	game.set_physics_process(false)
	if not game.resume_data.is_empty() or not game.writable:
		printerr("Expected a fresh, writable test profile.")
		quit(2)
		return
	# Controlled presentation fixture. Native storage and normal deployment are
	# exercised by the separate ordinary-input playback.
	game.fresh_run(12)
	if not game.enter_field():
		printerr("The fixture scene could not enter the field.")
		quit(2)
		return
	var world: Node = game.world
	var layout := Layout.new(12, 1, 3)
	# Five adjacent cells at the same support elevation, using production terrain geometry.
	for y in range(116, 126):
		for x in range(24, 39):
			var id := Layout.index(Vector2i(x, y))
			layout.kind[id] = Layout.Terrain.GROUND
			layout.grade[id] = 0
			layout.level[id] = 0
			layout.slopes[id] = Layout.Slope.FLAT
			layout.zone[id] = 1
	for i in CASE_CELLS.size():
		var id := Layout.index(CASE_CELLS[i])
		layout.kind[id] = Layout.Terrain.SOIL if i < 4 else Layout.Terrain.ROCK
		layout.grade[id] = mini(i + 1, 4) if i < 4 else 0
	world._install(layout, {})
	world._build_presentation()
	# The row behind the sample stays outside scouting. Foreground relief has no
	# authorized floor behind the sample to reveal, as on a normal fog edge.
	var here: Vector3 = world.spawn_position() - Vector3(0.0, 0.0, 0.16)
	var elsewhere: Vector3 = world.center(Vector2i(31, 126))
	var grade_two: Vector2i = CASE_CELLS[1]
	var grade_two_id := Layout.index(grade_two)
	game.actor.position = here
	game.update_field_camera(1.0, Vector2.ZERO, false)
	world.update_foreground_view(game.camera, here, 1.0)
	game.hud.clear_notice()
	var tips: Array[String] = []
	var coordinates: Dictionary = {}
	var unknown: Dictionary = {}
	for height: int in [720, 1080]:
		viewport.size = Vector2i(height * 16 / 9, height)
		await next_image(viewport)
		# Use the ordinary horizontal look-ahead to keep the complete first tile
		# clear of the objective panel while preserving the default lens and angle.
		var pointer := viewport.get_visible_rect().get_center()
		pointer.x *= 0.25
		pointer.y += -game.FIELD_VIEW_LOOK_NORTH.z * float(viewport.size.x) / game.camera.size * game.camera.basis.z.y
		game.update_field_camera(1.0, pointer, true)
		world.update_foreground_view(game.camera, here, 1.0)
		world.tick_visibility(elsewhere, 3.5, 1)
		game.selected = grade_two
		game.hud._refresh_context(game.run)
		if height == 720:
			var unseen := await next_image(viewport)
			unknown = {"explored": world.is_explored(grade_two), "tip": game.hud.contextual.text,
				"pixels": samples(game, world, unseen)}
			check(unknown.tip.is_empty() and not unknown.explored, "Unknown terrain exposes an aim tip.")
			check(all_equal(unknown.pixels), "Unknown cells reveal distinct colors at their surface anchors.")
			check(unseen.save_png(output.path_join("terrain-unknown-720.png")) == OK, "Unknown PNG write failed.")
		world.tick_visibility(here, 3.5, 2)
		tips.clear()
		for cell: Vector2i in CASE_CELLS:
			var world_point: Vector3 = world.surface_center(cell)
			var aim_screen: Vector2 = game.camera.unproject_position(world_point)
			game.update_aim(aim_screen)
			check(game.selected == cell, "The default camera cannot aim at %s." % cell)
			game.hud._refresh_context(game.run)
			tips.append(game.hud.contextual.text)
		for i in 4:
			var grade: String = ["I", "II", "III", "IV"][i]
			check(tips[i].contains("可挖 · %s 阶土层" % grade) and tips[i].contains("耐久") and tips[i].contains("预计"),
				"Grade %s lacks the expected excavation tip." % grade)
		check(tips[4].contains("山岩") and tips[4].contains("不可破"), "Mountain rock lacks its non-breakable aim tip.")
		var color := await next_image(viewport)
		check(color.save_png(output.path_join("terrain-adjacent-%dp.png" % height)) == OK, "Color PNG write failed.")
		coordinates[str(height)] = {"pixels": samples(game, world, color), "tips": tips.duplicate(), "size": [color.get_width(), color.get_height()]}
		color.convert(Image.FORMAT_L8)
		check(color.save_png(output.path_join("terrain-adjacent-%dp-gray.png" % height)) == OK, "Grayscale PNG write failed.")
		if height == 1080:
			game.update_aim(game.camera.unproject_position(world.surface_center(grade_two)))
			game.hud._refresh_context(game.run)
			var soil := await next_image(viewport)
			check(soil.save_png(output.path_join("terrain-aim-soil-1080p.png")) == OK, "Soil hint PNG write failed.")
	var damage: Dictionary = world.dig(grade_two, 7.0, "player")
	check(damage.get("ok", false) and world.soil_hp(grade_two) == 23.0, "Visible damage did not reach authoritative terrain.")
	world.tick_visibility(elsewhere, 3.5, 3)
	game.selected = grade_two
	game.hud._refresh_context(game.run)
	var old_tip: String = game.hud.contextual.text
	var before := await next_image(viewport)
	var center: Vector2 = game.camera.unproject_position(world.observed_surface_center(grade_two))
	var region := Rect2i(Vector2i(center) - Vector2i(21, 21), Vector2i(42, 42))
	var old_damage: int = world._presentation._damage[grade_two_id]
	check(world.dig(grade_two, 23.0, "player").get("destroyed", false), "Hidden excavation did not reach authoritative terrain.")
	var hidden := await next_image(viewport)
	game.hud._refresh_context(game.run)
	var hidden_tip: String = game.hud.contextual.text
	check(hidden.get_region(region).get_data() == before.get_region(region).get_data(), "Unseen excavation changed remembered pixels.")
	check(world._presentation._damage[grade_two_id] == old_damage and world._observed_soil[grade_two_id] == 23.0,
		"Unseen excavation changed remembered terrain durability.")
	check(old_tip == hidden_tip, "Unseen excavation changed the aim tip.")
	world.tick_visibility(here, 3.5, 4)
	game.hud._refresh_context(game.run)
	var after := await next_image(viewport)
	check(after.get_region(region).get_data() != hidden.get_region(region).get_data(), "Re-observation did not reveal the excavation.")
	check(world._observed_soil[grade_two_id] == -1.0, "Re-observation did not replace the remembered durability.")
	check(hidden.save_png(output.path_join("terrain-memory-1080.png")) == OK, "Memory PNG write failed.")
	check(after.save_png(output.path_join("terrain-reobserved-1080.png")) == OK, "Reobserved PNG write failed.")
	var audit := FileAccess.open(output.path_join("terrain-audit.json"), FileAccess.WRITE)
	if audit == null:
		printerr("Could not write the terrain audit.")
		quit(2)
		return
	audit.store_string(JSON.stringify({"errors": errors, "captures": coordinates, "unknown": unknown,
		"memory": {"hp_before_leaving": 23.0, "texture_byte_before": old_damage, "tip_before": old_tip,
			"tip_after_hidden_excavation": hidden_tip, "actual_hp": world.soil_hp(grade_two), "region": [region.position.x, region.position.y, region.size.x, region.size.y]},
		"camera": {"width_m":game.camera.size, "offset": str(game.offsets), "orthographic": game.camera.projection == Camera3D.PROJECTION_ORTHOGONAL},
		"engine": Engine.get_version_info(), "renderer": RenderingServer.get_video_adapter_name(), "pid": OS.get_process_id()}, "\t"))
	audit.close()
	print("NIGHT_TERRAIN_FIXTURE ", "PASS" if errors.is_empty() else errors)
	quit(0 if errors.is_empty() else 1)


func next_image(viewport: SubViewport) -> Image:
	# Two draws give dirty excavation meshes and shader texture updates time to settle.
	await RenderingServer.frame_post_draw
	await RenderingServer.frame_post_draw
	return viewport.get_texture().get_image()


func samples(game: Node, world: Node, frame: Image) -> Array[Dictionary]:
	var values: Array[Dictionary] = []
	for cell: Vector2i in CASE_CELLS:
		var xy := Vector2i(game.camera.unproject_position(world.surface_center(cell)))
		values.append({"cell": [cell.x, cell.y], "screen": [xy.x, xy.y], "color": frame.get_pixelv(xy).to_html(false)})
	return values


func all_equal(values: Array) -> bool:
	for sample: Dictionary in values:
		if sample.color != values[0].color:
			return false
	return true
