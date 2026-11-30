extends SceneTree

const Main = preload("res://scenes/main.tscn")
const Flight = preload("res://scripts/core/evacuation.gd")

var game
var checks := 0
var failures := 0
var tag := ""


class FaultingStore:
	extends RefCounted
	var real_store: RefCounted
	var calls := 0

	func _init(store: RefCounted) -> void:
		real_store = store

	func save_state(data: Dictionary) -> Dictionary:
		calls += 1
		if calls in [1, 3]:
			return {"ok": false, "message": "Injected write interruption"}
		return real_store.save_state(data)

	func load_state() -> Dictionary:
		return real_store.load_state()

	func export_state(path: String, data: Dictionary) -> Dictionary:
		return real_store.export_state(path, data)

	func close_profile() -> void:
		real_store.close_profile()


func _initialize() -> void:
	call_deferred("_run")


func check(condition: bool, label: String) -> bool:
	checks += 1
	if condition:
		print("PASS ", label)
	else:
		failures += 1
		printerr("FAIL ", label)
	return condition


func _run() -> void:
	for arg: String in OS.get_cmdline_user_args():
		if arg.begins_with("--test-profile="):
			tag = arg.trim_prefix("--test-profile=")
	if tag.is_valid_identifier() and tag.length() <= 72:
		for arg: String in OS.get_cmdline_user_args():
			if arg.begins_with("--contested-item="):
				check_competing_window(arg.trim_prefix("--contested-item="))
				return
	if not tag.is_valid_identifier() or DirAccess.dir_exists_absolute("user://qa/" + tag):
		printerr("Run with a new --test-profile=identifier after Godot's -- separator.")
		quit(2)
		return
	open_game()
	if check(game.writable and game.phase == "SHELTER", "native Main scene opens a fresh isolated profile"):
		if "--fault-tests" in OS.get_cmdline_user_args():
			transition_faults()
		elif "--field-save-tests" in OS.get_cmdline_user_args():
			await field_save_fence()
		elif "--event-tests" in OS.get_cmdline_user_args():
			event_deadlines()
			actor_birth_and_motion()
		elif "--ui-tests" in OS.get_cmdline_user_args():
			await screen_targeting()
		else:
			replay()
	if is_instance_valid(game.field_feedback) and is_instance_valid(game.field_feedback.player):
		game.field_feedback.player.stop()
	close_game()
	# Synchronous fixture steps can leave surplus simulation delta on this frame.
	# The audio playback thread still has to release its last mixed block in real time.
	var audio_deadline := Time.get_ticks_msec() + 250
	while Time.get_ticks_msec() < audio_deadline:
		await process_frame
	print("NATIVE_ACCEPTANCE checks=", checks, " failures=", failures)
	quit(1 if failures > 0 else 0)


func open_game() -> void:
	game = Main.instantiate()
	root.add_child(game)
	game.set_physics_process(false)
	game.set_process(false)


func close_game() -> void:
	root.remove_child(game)
	game.free()
	game = null


func check_competing_window(item_id: String) -> void:
	if not DirAccess.dir_exists_absolute("user://qa/" + tag):
		quit(2)
		return
	open_game()
	var initial: Dictionary = game.storage.load_state()
	var ok: bool = initial.get("ok", false) and not game.writable
	if ok:
		var original: Dictionary = initial.data
		var contender := "expedition.contender." + str(OS.get_process_id())
		ok = original.profile.warehouse.has(item_id) and original.run.expedition_id != contender
		game.run = {"expedition_id": contender}
		var rejected: Dictionary = game.perform("item_take", {"id": item_id})
		var other: Dictionary = original.duplicate(true)
		other.run.expedition_id = contender
		var denied: Dictionary = game.storage.save_state(other)
		var reread: Dictionary = game.storage.load_state()
		ok = ok and not rejected.ok and denied.get("code") == "locked" and reread.ok \
			and reread.revision == initial.revision and reread.data.profile.warehouse.has(item_id)
	print("CONTENDING_PROCESS pid=", OS.get_process_id(), " prevented=", ok)
	close_game()
	quit(0 if ok else 1)


func verify_competing_process(item_id: String) -> bool:
	var output: Array = []
	var args := PackedStringArray(["--headless", "--path", ProjectSettings.globalize_path("res://"),
		"--script", "res://tests/acceptance/native_acceptance.gd", "--", "--test-profile=" + tag,
		"--contested-item=" + item_id])
	var status := OS.execute(OS.get_executable_path(), args, output, true)
	print("WAREHOUSE_OWNER pid=", OS.get_process_id(), " child=", output)
	return status == 0


func reopen_game() -> void:
	close_game()
	open_game()


func field_save_fence() -> void:
	if not check(game.perform("deploy", {"seed": "12"}).ok, "background save starts from a normal expedition"):
		return
	var pressed := InputEventKey.new()
	pressed.keycode = KEY_F5
	pressed.pressed = true
	for index: int in 3:
		advance(4)
		game._unhandled_input(pressed)
		check(game.field_save_active, "F5 accepts a checkpoint at tick %d" % game.run.tick)
	var expected: Dictionary = game.state_dict().duplicate(true)
	advance(29)
	var deadline := Time.get_ticks_msec() + 10000
	while game.field_save_active and Time.get_ticks_msec() < deadline:
		game.finish_field_save()
		await process_frame
	check(not game.field_save_active and game.run.tick == expected.run.tick + 29, "field keeps simulating through repeated writes")
	var saved: Dictionary = game.storage.load_state()
	if not check(saved.ok and saved.data.run.tick == expected.run.tick, "last pressed F5 wins in the stored generation"):
		return
	check(JSON.parse_string(JSON.stringify(saved.data.combat)) == JSON.parse_string(JSON.stringify(expected.combat)), "stored combat is exactly the press-time snapshot")
	check(game.resume_data.run.tick == expected.run.tick, "completion publishes only the durable generation")
	var broken: Dictionary = game.state_dict(true).duplicate(true)
	broken.run.tick = -1
	game.storage.enqueue_field(broken)
	var rejected: Dictionary = game.storage.poll_field_write(true)
	check(not rejected.ok and game.storage.load_state().data.run.tick == expected.run.tick, "failed background validation preserves the last valid generation")
	game._unhandled_input(pressed)
	var last_tick: int = game.run.tick
	reopen_game()
	check(game.perform("resume").ok and game.phase == "FIELD" and game.run.tick == last_tick, "closing fences the pending writer before the next process can claim the profile")
	game._unhandled_input(pressed)
	game.perform("abandon")
	var final_save: Dictionary = game.storage.load_state()
	check(game.phase == "RESULT" and final_save.ok and final_save.data.phase == "RESULT", "an older field write cannot replace a committed outcome")


func transition_faults() -> void:
	if not check(game.perform("deploy", {"seed": "12"}).ok, "transit fault fixture deploys a real scene"):
		return
	var store: RefCounted = game.storage
	var first_map: String = game.run.map_instance_id
	var expedition: String = game.run.expedition_id
	game.combat.forces.damage_camp(1000.0, game.point(game.run.player), game.run)
	advance(1)
	fixture_position(game.world.cell_at(game.world.north_position()))
	game.storage = FaultingStore.new(store)
	game.perform("interact")
	check(game.phase == "TRANSIT_COMMIT_PENDING" and store.load_state().data.phase == "FIELD", "first interrupted write retains previous readable field and pending memory")
	check(not game.perform("abandon").ok, "locked north-transit outcome rejects abandon")
	var recovery := OS.get_environment("TEMP").path_join("estd-qa-pending-%s.json" % tag)
	var exported: Dictionary = game.perform("archive_export", {"path": recovery})
	check(exported.ok and store.inspect_import(recovery).get("phase") == "TRANSIT_COMMIT_PENDING", "pending export captures locked memory after the failed write")
	game.perform("resume")
	var disk: Dictionary = store.load_state()
	check(game.phase == "TRANSIT_COMMIT_PENDING" and disk.data.phase == "TRANSIT_COMMIT_PENDING" and disk.data.run.tier == 1, "failed final commit leaves same old-map pending checkpoint")
	reopen_game()
	check(not game.perform("abandon").ok, "reopened pending checkpoint also rejects abandon")
	if not check(game.perform("resume").ok and game.phase == "FIELD" and game.run.tier == 2, "new Main resumes pending transit and promotes exactly once"):
		return
	var arrival_id: String = game.run.map_instance_id
	check(arrival_id != first_map and game.run.expedition_id == expedition and game.profile.receipts.is_empty(), "north-transit keeps expedition and produces no helicopter receipt")
	reopen_game()
	check(game.perform("resume").ok and game.phase == "FIELD" and game.run.tier == 2 and game.run.map_instance_id == arrival_id, "post-commit arrival reopens same new map without another promotion")


func event_deadlines() -> void:
	var flight = Flight.new()
	flight.reset("deadline.early")
	flight.radio([10, 20])
	flight.camp_fell(0)
	flight.signal_flare(4000)
	check(flight.s.grace_end == 19000 and not flight.s.delay_applied, "first early flare uses its one opportunity without extending 300s")
	flight.abandon_flight()
	flight.signal_flare(25000)
	check(flight.s.due == 30000 and flight.step(30000, 0., false, true, false).has("warning"), "later early-flight retry cannot extend demon deadline")
	flight.reset("deadline.late")
	flight.radio([10, 20])
	flight.camp_fell(0)
	flight.signal_flare(29000)
	check(flight.s.due == 44000 and flight.s.delay_applied, "290s first flare has a fixed 440s deadline")
	flight.abandon_flight()
	flight.signal_flare(29600)
	check(flight.s.revoked and flight.s.due == 30000 and flight.step(30000, 0., false, true, false).has("warning"), "revoked first-flight delay cannot be restored after abort")
	flight.reset("deadline.prior")
	flight.radio([10, 20])
	flight.signal_flare(1000)
	flight.camp_fell(11000)
	check(flight.s.grace_end == 16000 and flight.s.due == 41000, "signal before camp death keeps original grace without renewing it")


func actor_birth_and_motion() -> void:
	if not check(game.perform("deploy", {"seed": "12"}).ok, "actor fixture deploys a real scene"):
		return
	if check(earn(6), "shooting earns the funds for a soil-supported tower"):
		var cell := shot_cell()
		var placed: Dictionary = game.perform("build_tower", {"cell": cell})
		if check(placed.ok, "a paid soil-supported tower is physically deployed"):
			var tower: Dictionary = placed.structure
			game.combat.structures.damage(tower.id, 2.25, game.run)
			var hp: float = tower.hp
			var due: int = game.run.tick + 900
			tower.ready_at = due
			var cash: int = game.run.gold
			var original_soil: float = game.world.soil_hp(cell)
			game.combat.damage_soil(cell, 1000.0, "player", game.run)
			check(game.world.soil_hp(cell) == original_soil and game.run.gold == cash, "friendly-fire soil protection leaves gold and tower foundation intact")
			game.combat.damage_soil(cell, 1000.0, "horde", game.run)
			advance(1)
			var converted: Dictionary = game.combat.structure_at(cell)
			check(game.world.soil_hp(cell) == 0.0 and converted.get("support") == "ground" and converted.get("id") == tower.id
				and converted.get("hp") == hp and converted.get("ready_at") == due and game.run.gold == cash, "authorized enemy dig converts same damaged tower without a cooldown reset or mining money")

	var landing := Vector2i(34, 110)
	var position: Vector3 = game.point(game.run.player)
	var pad: Vector3 = game.world.center(landing)
	var valid_entries: Array = game.world.perimeter_spawn_cells(landing, position, 3.0)
	game.combat.spawn_wave("pioneer", Flight.PIONEERS, pad)
	var wave: Dictionary = game.combat.forces.waves.get("pioneer", {})
	if check(not wave.get("ids", []).is_empty(), "pioneer request has an actual registered actor"):
		var identity: String = wave.ids[0]
		var origin: Vector3 = game.combat.forces.units[identity].position
		check(game.world.cell_at(origin) in valid_entries and origin.distance_to(position) > 8.0, "pioneer starts on an authorized distant perimeter cell")
		var maximum_step := 0.0
		var previous := origin
		for index: int in 700:
			advance(1)
			if game.phase != "FIELD" or not game.combat.forces.units.has(identity):
				break
			var next: Vector3 = game.combat.forces.units[identity].position
			maximum_step = maxf(maximum_step, Vector2(previous.x, previous.z).distance_to(Vector2(next.x, next.z)))
			previous = next
		check(game.phase == "FIELD" and maximum_step <= .06 and previous.distance_to(pad) < origin.distance_to(pad) - 2.0, "real pioneer advances along terrain with bounded physical movement")
	if game.phase != "FIELD":
		return
	check(game.combat.forces.waves.get("pioneer", {}).get("count") == Flight.PIONEERS, "wave keeps its original finite budget during materialization")

	var boss_id: String = game.combat.forces.boss_site.get("unit", "")
	var old_boss: Dictionary = game.combat.forces.units.get(boss_id, {}).duplicate(true)
	game.combat.forces.damage_camp(game.run.camp_max_hp * .94, position, game.run)
	var current_boss: Dictionary = game.combat.forces.units.get(boss_id, {})
	check(not old_boss.is_empty() and game.combat.forces.camp.frenzy and current_boss.hp == old_boss.hp
		and not current_boss.boosted and current_boss.sleeping, "camp low-HP boost leaves sleeping boss unchanged")

	game.combat.forces.damage_camp(1000.0, position, game.run)
	advance(1)
	game.run.tick = game.events.s.due - 1
	advance(1)
	if not check(game.events.s.demon == "WARNING" and not game.events.s.warning_cell.is_empty(), "real Main publishes an event warning at the fixture deadline"):
		return
	var warning_tick: int = game.events.s.warning_tick
	var warned_cell := Vector2i(game.events.s.warning_cell[0], game.events.s.warning_cell[1])
	game.world.set_building(warned_cell, "qa-obstruction", true)
	game.run.tick = warning_tick + Flight.WARNING_TICKS - 1
	advance(1)
	check(game.events.s.demon != "LANDED" and not game.combat.forces.demon_alive(), "demon is not reported as landed with its warned entry obstructed")
	var initial_wave: String = game.combat.forces.waves.get("demon", {}).get("id", "")
	var first_warning: Array = [warned_cell.x, warned_cell.y]
	var moved_warning_at := -1
	var birth_at := -1
	for index: int in 1250:
		advance(1)
		if moved_warning_at < 0 and game.events.s.warning_cell != first_warning:
			moved_warning_at = game.run.tick
		if game.combat.forces.demon_alive() and birth_at < 0:
			birth_at = game.run.tick
		if game.events.s.demon == "LANDED":
			break
	var births: int = game.combat.forces.waves.get("demon", {}).get("spawned", 0)
	check(births == 1 and game.events.s.demon == "LANDED" and moved_warning_at >= 0, "obstructed demon route selects one new body after announcing a different entry")
	check(moved_warning_at >= 0 and birth_at >= moved_warning_at + Flight.WARNING_TICKS - 1
		and game.events.s.warning_tick == warning_tick and game.combat.forces.waves.get("demon", {}).get("id", "") == initial_wave,
		"replacement entry warns for a full gameplay interval and preserves original event and wave identity")
	game.world.clear_building(warned_cell, "qa-obstruction")
	advance(50)
	check(game.events.s.demon == "LANDED" and game.combat.forces.waves.get("demon", {}).get("spawned", 0) == 1, "clearing old entry cannot create a second demon")
	for unit: Dictionary in game.combat.forces.units.values():
		if not unit.sleeping and unit.kind != "demon":
			var gold: int = game.run.gold
			game.combat.forces.damage_enemy(unit.id, 1000., "demon", unit.position, game.run)
			check(game.run.gold == gold, "a third-party kill cause produces no player gold")
			break


func screen_targeting() -> void:
	if not check(game.perform("deploy", {"seed": "12"}).ok, "screen fixture deploys real Main and HUD"):
		return
	game.hud.open_panel("backpack")
	await process_frame
	await process_frame
	var size: Vector2 = root.get_visible_rect().size
	var scene_point := size * Vector2(.58, .51)
	var bag_point: Vector2 = game.hud.panels._window.get_global_rect().get_center()
	check(game.hud.panels._world_target_allowed(scene_point), "a clear world point outside the open backpack accepts normal card targeting")
	check(not game.hud.panels._world_target_allowed(bag_point), "the inventory panel itself rejects release into world targeting")
	check(not game.hud.panels._world_target_allowed(Vector2(size.x * .60, size.y - 50)), "the visible build toolbar rejects world targeting")
	game.hud.dismiss()
	await manifest_checks()
	game.hud.dismiss()
	await research_click_stability()
	game.hud.dismiss()
	if not check(game.has_method("resolve_aim"), "native aim resolver exposes the visible physical camp flag"):
		return
	var spawn: Vector3 = game.world.spawn_position()
	var camp: Vector3 = game.world.camp_position()
	var blind: Dictionary = game.world.trace_ray(spawn + Vector3.UP * .46, camp + Vector3.UP * .46)
	check(blind.get("kind") == "rock", "spawn projectile line to the camp remains physically blocked")
	if not check(fixture_position(Vector2i(36, 122)), "flag aiming fixture is physically on the visible firing lane"):
		return
	var player: Vector3 = game.point(game.run.player)
	game.actor.position = player
	game.camera.position = player + game.offsets
	game.camera.look_at(player, Vector3.UP)
	var banner: Vector3 = camp + game.CombatScript.Rules.CAMP_FLAG_OFFSET
	var screen: Vector2 = game.camera.unproject_position(banner)
	var target: Vector3 = game.resolve_aim(screen)
	if not check(banner.is_finite() and root.get_visible_rect().has_point(screen) and target.is_finite()
		and game.world.cell_at(target) == game.world.cell_at(camp), "the projected visible camp banner resolves to the camp's actual ground lane"):
		return
	game.select_mode("explosive_target")
	var charge_target: Vector3 = game.resolve_aim(screen)
	check(charge_target.is_finite() and game.world.cell_at(charge_target) == game.world.cell_at(camp), "explosive targeting resolves the same visible banner through the natural camera")
	game.select_mode("fire")
	var before: float = game.run.camp_hp
	game.aim = target
	game.firing = true
	advance(30)
	game.firing = false
	check(game.run.camp_hp < before, "projected target drives real pistol damage through the open lane")
	var observer := preload("res://scripts/core/observation.gd").new()
	observer.setup(game, "")
	var comparisons := 0
	var mismatches := 0
	for pan: Vector3 in [Vector3.ZERO, Vector3(0.18, 0, 0.26), Vector3(-0.31, 0.04, 0.49)]:
		game.camera.position = player + game.offsets + pan
		observer.warm_camera_picks()
		for id: int in game.world.visible_indices():
			var cell := Vector2i(id % game.world.width, floori(float(id) / game.world.width))
			var projected: Vector2 = game.camera.unproject_position(game.world.center(cell) + Vector3.UP * .04)
			var hit: Vector3 = game.world.pick_surface(game.camera.project_ray_origin(projected), game.camera.project_ray_normal(projected))
			var actual: Vector2i = game.world.cell_at(hit) if hit.is_finite() else Vector2i(-1, -1)
			comparisons += 1
			if observer.camera_pick(cell, projected) != actual: mismatches += 1
	observer.free()
	check(comparisons > 20 and mismatches == 0, "cached physical cursor targets match every live column across camera motion")


func manifest_checks() -> void:
	if not check(earn(6), "manifest fixture earns a real occupied tower cost"):
		return
	var paid := build_near("tower")
	if not check(not paid.is_empty(), "ordinary tower is paid for through the native command"):
		return
	var buildings: Dictionary = game.combat.structures.by_id
	game.selected=paid.cell
	game.hud.refresh()
	check(game.hud.inspection_box.visible and game.hud.inspection.title.text=="基础塔",
		"hovering the paid tower opens its live attribute panel")
	var viewed: Dictionary = game.combat.building_summary(paid.cell)
	var preview_run: Dictionary = game.run.duplicate(true)
	preview_run.stats={"attack":3,"range":1,"speed":2}
	viewed.form="form.shotgun"
	viewed.groups={"fire":"square","earth":"connected"}
	viewed.highland=true
	viewed.active_high_hp=2.5
	viewed.stats=game.combat.structures.tower_stats(viewed,preview_run)
	game.hud.inspection.show_tower(viewed)
	var rows: Array = game.hud.inspection.values
	check(is_equal_approx(rows[0].text.to_float(),2.0) and is_equal_approx(rows[3].text.to_float(),2.1)
		and is_equal_approx(rows[4].text.to_float(),0.025) and is_equal_approx(rows[5].text.to_float(),-0.13)
		and is_equal_approx(rows[6].text.to_float(),1.0) and is_equal_approx(rows[7].text.to_float(),-5.0),
		"the panel distinguishes basic, form and research increments from the real combat rules")
	check("5.1" in game.hud.inspection.final_values.text and "1.025" in game.hud.inspection.final_values.text
		and "2.37" in game.hud.inspection.final_values.text and "周围灼烧场" in game.hud.inspection.elements.text
		and "附近采掘支援" in game.hud.inspection.elements.text and "高地护甲 2.5" in game.hud.inspection.terrain.text,
		"two elemental effects, terrain layer and final numbers are separately readable")
	var manifest: Dictionary = game.growth.settlement_preview(game.run, game.profile, buildings)
	check(manifest.left.size() == 1 and manifest.left[0].id == paid.id and manifest.carried.is_empty(), "directly paid deployed tower is accounted for as left behind")
	var run_copy: Dictionary = game.run.duplicate(true)
	var profile_copy: Dictionary = game.profile.duplicate(true)
	run_copy.items[paid.id] = {"id": paid.id, "content_id": "building.tower", "kind": "tower", "location": "deployed"}
	var archive: Dictionary = game.growth.archive(run_copy, profile_copy, "qa-manifest", buildings)
	check(archive.ok and archive.receipt.left_count == 1, "receipt counts an inventory-backed deployed building once")
	game.hud.open_panel("archive")
	await process_frame
	var rendered_names: Array[String] = []
	for child: Node in game.hud.panels._body.get_children():
		if child is Label:
			rendered_names.append(child.text)
	check("基础塔" in rendered_names, "actual archive panel uses the left-behind deployed tower's displayed name")

	game.profile.knowledge["element.fire"] = {"warehouse-source": true}
	game.run.discovered["element.fire"] = {"current-first": true, "current-second": true}
	game.hud.open_panel("collection")
	await process_frame
	var fire_row: Array[String] = []
	for child: Node in game.hud.panels._body.get_children():
		if child is GridContainer:
			var columns := child.get_children()
			for i: int in range(0, columns.size() - 3, 4):
				if columns[i].text == "火":
					fire_row.assign([columns[i + 1].text, columns[i + 2].text])
					break
	check(fire_row == ["1/4", "2/4"], "collection distinguishes historical sources from two current expedition readings")


func research_click_stability() -> void:
	# The fixture sets wallet values to isolate a research refresh during a click.
	game.run.gold = 70
	if not check(not build_near("base").is_empty() and game.perform("research_buy", {"pool": "tower"}).ok,
		"research click fixture opens a genuinely paid defense choice at a legal base"):
		return
	var content := preload("res://scripts/progression/progression_content.gd")
	var choice_id: String = game.run.research.pools.tower.pending[0].id
	var stat: String = content.RESEARCH[choice_id].stat
	var panels: Control = game.hud.panels
	panels.show_panel("research")
	await process_frame
	await process_frame
	var choice: Button
	for child: Node in panels.find_children("*", "Button", true, false):
		if child.text.begins_with(content.label(choice_id) + " "):
			choice = child
			break
	if not check(is_instance_valid(choice) and root.get_visible_rect().has_point(choice.get_global_rect().get_center()),
		"real paid research Button is visible in the native viewport"):
		return
	var instance := choice.get_instance_id()
	var screen := choice.get_global_rect().get_center()
	game.run.gold = 1
	panels.refresh()
	await process_frame
	check(is_instance_id_valid(instance), "an earned coin below every price threshold keeps paid controls stable")
	var down: Array[bool] = []
	if is_instance_id_valid(instance):
		choice.button_down.connect(func() -> void: down.append(true))
	viewport_left(screen, true)
	check(not down.is_empty(), "native left press actually reaches the paid Button")
	game.run.gold = 50
	panels.refresh()
	await process_frame
	await process_frame
	check(is_instance_id_valid(instance), "another pool becoming affordable does not remove the held Button")
	viewport_left(screen, false)
	await process_frame
	check(game.run.stats[stat] == 1 and game.run.research.pools.tower.pending.is_empty(),
		"native release applies the original paid choice exactly once")
	var enabled_first_price := 0
	for child: Node in panels.find_children("*", "Button", true, false):
		if child.text == "研究 · 50 金" and not child.disabled:
			enabled_first_price += 1
	check(enabled_first_price == 2, "after release both newly affordable untouched pools refresh")


func viewport_left(screen: Vector2, pressed: bool) -> void:
	var input := InputEventMouseButton.new()
	input.position = root.get_screen_transform() * screen
	input.global_position = input.position
	input.button_index = MOUSE_BUTTON_LEFT
	input.button_mask = MOUSE_BUTTON_MASK_LEFT if pressed else 0
	input.pressed = pressed
	Input.parse_input_event(input)
	Input.flush_buffered_events()


func advance(count: int) -> void:
	for index: int in count:
		if game.phase != "FIELD":
			return
		game.physics_step()


func fixture_position(cell: Vector2i) -> bool:
	# This replay skips travel between objectives. Native motion is checked separately.
	if not game.world.is_walkable(cell):
		return false
	var point: Vector3 = game.world.center(cell)
	game.run.player = game.coords(point)
	game.world.tick_visibility(point, game.vision_radius(), game.run.tick)
	game.last_seen_cell = cell
	return true


func shot_cell() -> Vector2i:
	var pos: Vector3 = game.point(game.run.player)
	var origin: Vector2i = game.world.cell_at(pos)
	var start := pos + Vector3.UP * 0.46
	for radius: int in range(1, 4):
		for z: int in range(-radius, radius + 1):
			for x: int in range(-radius, radius + 1):
				var cell := origin + Vector2i(x, z)
				if not game.world.is_cell_visible(cell) or game.world.cell_kind(cell) != "soil" or game.world.soil_hp(cell) > 5.0:
					continue
				var hit: Dictionary = game.world.trace_ray(start, game.world.center(cell) + Vector3.UP * 0.46)
				if hit.get("cell") == cell:
					return cell
	return Vector2i(-1, -1)


func shoot_soil(cell: Vector2i) -> bool:
	if not game.world.inside(cell):
		return false
	game.aim = game.world.center(cell)
	game.firing = true
	for index: int in 110:
		advance(1)
		if game.phase != "FIELD" or game.world.soil_hp(cell) == 0.0:
			break
	game.firing = false
	return game.phase == "FIELD" and game.world.soil_hp(cell) == 0.0


func earn(minimum: int) -> bool:
	for index: int in 36:
		if int(game.run.gold) >= minimum:
			return true
		if not shoot_soil(shot_cell()):
			return false
	return int(game.run.gold) >= minimum


func earn_in_south(minimum: int) -> bool:
	var sites: Array[Vector2i] = [Vector2i(31, 122), Vector2i(33, 122), Vector2i(31, 120),
		Vector2i(29, 122), Vector2i(31, 118), Vector2i(33, 118), Vector2i(28, 121)]
	for cell: Vector2i in sites:
		if fixture_position(cell) and earn(minimum):
			return true
	return false


func key_event(code: Key, pressed: bool) -> void:
	var key := InputEventKey.new()
	key.keycode = code
	key.pressed = pressed
	Input.parse_input_event(key)
	Input.flush_buffered_events()


func build_near(kind: String) -> Dictionary:
	var pos: Vector3 = game.point(game.run.player)
	var origin: Vector2i = game.world.cell_at(pos)
	for delta: Vector2i in [Vector2i.RIGHT, Vector2i.UP, Vector2i.LEFT, Vector2i.DOWN, Vector2i(1, -1), Vector2i(-1, 1)]:
		var cell := origin + delta
		if not game.world.is_walkable(cell):
			continue
		var outcome: Dictionary = game.perform("build_" + kind, {"cell": cell})
		if outcome.ok:
			return {"id": outcome.id, "cell": cell}
	return {}


func open_first_blueprint() -> Dictionary:
	for site: Dictionary in game.world.poi_sites():
		if site.kind != "blueprint" or not fixture_position(site.cell):
			continue
		if not game.perform("interact").ok:
			continue
		for item: Dictionary in game.run.items.values():
			if item.kind == "blueprint" and item.location == "bag":
				return item
	return {}


func unknown_subversions() -> void:
	var original: Dictionary = game.state_dict().duplicate(true)
	for area: String in ["world", "combat", "events"]:
		var altered: Dictionary = original.duplicate(true)
		altered[area].version = 999
		var path := "user://qa/" + tag + "/unknown-" + area + ".json"
		var file := FileAccess.open(path, FileAccess.WRITE)
		file.store_string(game.storage._encode(altered, 1))
		file.close()
		var inspection: Dictionary = game.storage.inspect_import(path)
		check(not inspection.ok, "checksum-valid unknown %s snapshot is rejected" % area)


func modal_input() -> void:
	var cell := shot_cell()
	if not game.world.inside(cell):
		return
	game.select_mode("build_tower")
	var hp: float = game.world.soil_hp(cell)
	var tick: int = game.run.tick
	game.hud.open_panel("backpack")
	game.aim = game.world.center(cell)
	game.firing = true
	advance(30)
	check(game.run.tick == tick + 30 and game.world.soil_hp(cell) == hp, "backpack allows world time and blocks simulated fire")
	var escape := InputEventKey.new()
	escape.keycode = KEY_ESCAPE
	escape.pressed = true
	game._unhandled_input(escape)
	check(not game.hud.panels.visible and game.mode == "build_tower" and not game.paused_sim, "first Escape dismisses backpack")
	game._unhandled_input(escape)
	check(game.mode == "fire" and not game.paused_sim, "second Escape cancels construction")
	game._unhandled_input(escape)
	tick = game.run.tick
	game._physics_process(0.01)
	check(game.paused_sim and game.run.tick == tick and not game.perform("build_tower", {"cell": cell}).ok, "pause freezes tick and rejects construction")
	game.perform("pause")
	check(not game.firing, "resume clears held fire")


func destroy_camp_by_shooting() -> bool:
	if not fixture_position(Vector2i(36, 122)):
		return false
	game.select_mode("fire")
	game.aim = game.world.camp_position()
	game.firing = true
	for index: int in 1400:
		advance(1)
		if game.phase != "FIELD" or game.run.camp_destroyed:
			break
	game.firing = false
	return game.phase == "FIELD" and game.run.camp_destroyed


func replay() -> void:
	if not check(game.perform("deploy", {"seed": "12"}).ok, "native deploy action enters first field"):
		return
	var expedition: String = game.run.expedition_id
	var first_map: String = game.run.map_instance_id
	var first_seed: int = game.run.map_seed
	check(game.run.gold == 0 and game.run.tier == 1 and game.run.items.size() == 1 and not game.run.camp_destroyed, "zero-gold start and only the equipped pistol")
	var home_cell: Vector2i = game.world.cell_at(game.world.spawn_position())
	var before_move: Vector3 = game.point(game.run.player)
	if game.world.snapshot().get("recipe_version", 1) >= 2:
		var ray: Dictionary = game.world.trace_ray(before_move + Vector3.UP * .46, game.world.camp_position() + Vector3.UP * .55)
		check(ray.get("kind") == "rock", "new maps protect the camp from blind fire at the spawn")
	advance(2)
	key_event(KEY_W, true)
	advance(12)
	key_event(KEY_W, false)
	check(game.point(game.run.player).z < before_move.z - .4, "native movement tick reads a simulated W key with world collision active")
	fixture_position(home_cell)
	unknown_subversions()
	modal_input()
	var invalid: Dictionary = game.perform("build_tower", {"cell": Vector2i(-1, -1)})
	check(not invalid.ok and game.run.gold == 0, "illegal building action is free")
	var soil := shot_cell()
	if not check(is_equal_approx(float(game.world.soil_hp(soil)), 5.0) and shoot_soil(soil) and game.run.gold == 2, "real pistol digs grade-one soil and credits exactly two gold"):
		return
	if not check(earn_in_south(30), "native weapon simulation mines enough gold using southern-bank travel fixture"):
		return
	fixture_position(home_cell)
	var gold_before: int = game.run.gold
	var tower := build_near("tower")
	if not check(not tower.is_empty() and game.run.gold == gold_before - 5, "visible tower actually consumes its price"):
		return
	var base := build_near("base")
	if not check(not base.is_empty() and game.run.gold == gold_before - 25, "visible base actually consumes its price"):
		return
	if not check(game.perform("recover", {"cell": tower.cell}).ok, "nearby paid tower starts physical recovery"):
		return
	advance(42)
	check(game.perform("collect_nearby").ok and game.run.items.get(tower.id, {}).get("location") == "bag", "recovery yields same tower identity in pack")
	check(not game.perform("signal").ok, "signal before the radio is rejected")
	check(game.perform("craft", {"id": "item.signal"}).ok and game.run.gold == gold_before - 30, "base crafts one paid signal")
	var local_pickup: Dictionary = game.perform("collect_nearby")
	if not check(local_pickup.ok and game.run.items.values().any(func(item: Dictionary) -> bool: return item.content_id == "item.signal" and item.location == "bag"), "a paid base signal is physically reachable and carried"):
		# Continue isolating later failures on an older build with an obstructed drop.
		var fixture_pickup: Dictionary = game.growth.command("collect_nearby", {}, game.run, game.profile)
		if not fixture_pickup.ok:
			return
	var blueprint := open_first_blueprint()
	check(not blueprint.is_empty(), "physical exploration cache offers its real blueprint")
	fixture_position(home_cell)
	if not check(game.perform("radio").ok, "intact camp permits a legal radio call"):
		return
	var event_id: String = game.events.s.event_id
	var landing: Vector2i = Vector2i(game.events.s.landing[0], game.events.s.landing[1])
	check(not game.perform("radio").ok and game.events.s.event_id == event_id, "repeated radio preserves event identity")
	var flare_count: int = game.run.items.values().filter(func(item: Dictionary) -> bool: return item.content_id == "item.signal").size()
	check(not game.perform("signal").ok and flare_count == game.run.items.values().filter(func(item: Dictionary) -> bool: return item.content_id == "item.signal").size(), "off-site signal spends nothing")
	if not check(fixture_position(landing) and game.perform("signal").ok and game.events.s.first_signal >= 0, "on-site signal arms defense"):
		return
	advance(20)
	var wave: Dictionary = game.combat.forces.waves.get("main", {})
	check(wave.get("count", 0) == Flight.MAIN_WAVE and wave.get("spawned", 0) >= 1, "main wave registers a real bounded spawn")
	var defense_tick: int = game.run.tick
	var held: int = game.events.s.hold
	var saved_wave_id: String = wave.get("id", "")
	check(game.perform("save_exit").ok, "manual save exits without settlement")
	reopen_game()
	if not check(game.perform("resume").ok and game.phase == "FIELD" and game.run.tick == defense_tick, "fresh instance resumes defense at same tick"):
		return
	check(game.events.s.event_id == event_id and game.events.s.hold == held and game.combat.forces.waves.get("main", {}).get("id") == saved_wave_id, "saved defense and wave history survive a new Main instance")
	game.events.s.hold = Flight.HOLD_TICKS - 1
	advance(1)
	if not check(game.events.s.flight == "BOARDING_WINDOW", "defense boundary fixture reaches boarded-window state"):
		return
	var board_hint: Dictionary = game.perform("interact")
	check(board_hint.get("boarding", false) and game.events.s.board == 0, "the boarding core explains the held key before any boarding time is earned")
	# Fixture takes the elapsed-duration shortcuts only. The real Main board
	# handler still consumes keyboard state, locks the outcome and commits it.
	game.events.s.board = Flight.BOARD_TICKS - 1
	game.suppress_held = false
	key_event(KEY_E, true)
	advance(1)
	key_event(KEY_E, false)
	if not check(game.phase == "SHELTER" and game.run.tier == 1 and game.profile.receipts.has(first_map + "/extract"), "E boarding commits one extraction without granting tier promotion"):
		return
	check(game.hud.feedback.text.is_empty(), "settlement clears the previous field interaction message")
	check(game.profile.warehouse.has(tower.id) and not game.run.items.has(tower.id), "archive moves actual paid tower to a unique warehouse identity")
	check(verify_competing_process(tower.id), "a second process with another expedition cannot withdraw the same warehouse tower or write the profile")
	if not blueprint.is_empty():
		check(game.profile.knowledge.get(blueprint.content_id, {}).has(blueprint.source_id), "blueprint archive records its real source")
	reopen_game()
	check(game.phase == "SHELTER" and game.profile.receipts.size() == 1, "committed archive reopens once")
	if not check(game.perform("deploy").ok and game.phase == "FIELD" and game.run.expedition_id == expedition and game.run.tier == 1, "shelter continues the same expedition and stage"):
		return
	check(game.run.map_instance_id != first_map and game.run.map_seed != first_seed and not game.run.camp_destroyed and game.events.s.event_id.is_empty(), "new map has a live camp and no historical local wave")
	if not check(destroy_camp_by_shooting(), "pistol combat destroys the replacement first-tier camp"):
		return
	var hp: float = game.run.hp
	var weap: String = game.run.equipped["1"]
	for tier: int in [2, 3]:
		var north: Vector2i = game.world.cell_at(game.world.north_position())
		var before: String = game.run.map_instance_id
		if not check(fixture_position(north) and game.perform("interact").ok and game.run.tier == tier and game.run.map_instance_id != before, "real north-station action enters tier %d" % tier):
			return
		check(game.run.hp == hp and game.run.equipped["1"] == weap and game.profile.receipts.size() == 1, "tier %d preserves HP and equipment without archiving" % tier)
		if not check(destroy_camp_by_shooting(), "real pistol combat destroys tier %d camp" % tier):
			return
		hp = game.run.hp
	check(fixture_position(game.world.cell_at(game.world.north_position())) and not game.perform("interact").ok and game.run.tier == 3, "tier-three north station cannot promote or archive")
	var more := open_first_blueprint()
	advance(24)
	game.combat.damage_player(999.0, game.point(game.run.player), game.run, "soldier")
	advance(1)
	check(game.phase == "RESULT" and game.profile.warehouse.has(tower.id) and game.profile.receipts.size() == 1, "death preserves only the archived tower and prior receipt")
	if not more.is_empty():
		check(not game.profile.knowledge.get(more.content_id, {}).has(more.source_id), "death does not archive the later unextracted source")
	check(game.summary.contains("步兵"), "death summary states the recorded cause")
	if not check(game.perform("prepare_next", {"seed": "12"}).ok and game.phase == "SHELTER", "normal preparation after death opens the next loadout"):
		return
	check(game.perform("item_take", {"id": tower.id}).ok and not game.profile.warehouse.has(tower.id), "previously archived building can move uniquely into next loadout")
	if check(game.perform("deploy").ok and game.run.tier == 1 and game.run.expedition_id != expedition, "same-seed retry genuinely starts a new expedition"):
		game.perform("abandon")
		check(game.phase == "RESULT" and not game.profile.warehouse.has(tower.id) and not game.run.items.has(tower.id) and game.profile.receipts.size() == 1, "abandon discards previously carried warehouse building without giving another receipt")
