extends SceneTree

const Content = preload("res://scripts/progression/progression_content.gd")
const Main = preload("res://scenes/main.tscn")
const Flight = preload("res://scripts/core/evacuation.gd")
const Store = preload("res://scripts/persistence/store.gd")
const OfficeSkin = preload("res://scripts/combat/office_structure_skin.gd")

var game
var checks := 0
var failures := 0
var tag := ""


class TransitionStore:
	extends "res://scripts/persistence/store.gd"

	var _gate := Mutex.new()
	var _holds: Dictionary = {}
	var _reached: Dictionary = {}
	var _attempted: Array[String] = []
	var fail_calls: Array[int] = []

	func _init(folder: String) -> void:
		super(folder)

	func hold(phase: String) -> void:
		_gate.lock()
		_holds[phase] = true
		_reached.erase(phase)
		_gate.unlock()

	func release(phase: String) -> void:
		_gate.lock()
		_holds.erase(phase)
		_gate.unlock()

	func reached(phase: String) -> bool:
		_gate.lock()
		var value := _reached.has(phase)
		_gate.unlock()
		return value

	func attempts() -> Array[String]:
		_gate.lock()
		var value := _attempted.duplicate()
		_gate.unlock()
		return value

	func _is_held(phase: String) -> bool:
		_gate.lock()
		var value := _holds.has(phase)
		_gate.unlock()
		return value

	func _commit(data: Dictionary, replace_profile: bool, expected: Dictionary = {}) -> Dictionary:
		var target := String(data.phase)
		_gate.lock()
		_attempted.append(target)
		var fail := fail_calls.has(_attempted.size())
		if _holds.has(target):
			_reached[target] = true
		_gate.unlock()
		var deadline := Time.get_ticks_msec() + 15000
		while _is_held(target):
			if Time.get_ticks_msec() >= deadline:
				return {"ok": false, "message": "Fixture write gate was not released"}
			OS.delay_msec(2)
		if fail:
			return {"ok": false, "message": "Injected write interruption"}
		return super._commit(data, replace_profile, expected)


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
			if arg.begins_with("--terminal-restore="):
				terminal_restore_child(arg.trim_prefix("--terminal-restore="))
				return
	if not tag.is_valid_identifier() or DirAccess.dir_exists_absolute("user://qa/" + tag):
		printerr("Run with a new --test-profile=identifier after Godot's -- separator.")
		quit(2)
		return
	open_game()
	if check(game.writable and game.phase == "SHELTER", "native Main scene opens a fresh isolated profile"):
		var child_mode := ""
		for arg: String in OS.get_cmdline_user_args():
			if arg.begins_with("--terminal-child="):
				child_mode = arg.trim_prefix("--terminal-child=")
		if child_mode in ["close", "crash"]:
			await terminal_start_child(child_mode)
		elif "--terminal-commit-tests" in OS.get_cmdline_user_args():
			await terminal_commit_fence()
			if failures == 0:
				await terminal_process("close")
				await terminal_process("crash")
		elif "--fault-tests" in OS.get_cmdline_user_args():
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
	if is_instance_valid(game.field_feedback):
		for voice: AudioStreamPlayer in game.field_feedback.voices:
			voice.stop()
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
	game.finish_transition(true)
	var final_save: Dictionary = game.storage.load_state()
	check(game.phase == "RESULT" and final_save.ok and final_save.data.phase == "RESULT", "an older field write cannot replace a committed outcome")


func install_transition_store() -> TransitionStore:
	game.storage.close_profile()
	var store := TransitionStore.new("user://qa/" + tag)
	game.storage = store
	check(store.open_profile().ok, "fault fixture owns the real isolated writer lock")
	return store


func transition_faults() -> void:
	if not check(game.perform("deploy", {"seed": "12"}).ok, "transit fault fixture deploys a real scene"):
		return
	var store := install_transition_store()
	store.fail_calls = [1, 3]
	var first_map: String = game.run.map_instance_id
	var expedition: String = game.run.expedition_id
	game.combat.forces.damage_camp(1000.0, game.point(game.run.player), game.run)
	advance(1)
	fixture_position(game.world.cell_at(game.world.north_position()))
	game.perform("interact")
	game.notification(Node.NOTIFICATION_WM_CLOSE_REQUEST)
	check(game.transition_active and game.close_after_transition, "close waits while the first asynchronous save is in progress")
	game.finish_transition(true)
	check(not game.transition_active and not game.close_after_transition, "failed close leaves a retryable window without a writer")
	check(game.phase == "TRANSIT_COMMIT_PENDING" and store.load_state().data.phase == "FIELD", "first interrupted write retains previous readable field and pending memory")
	check(not game.perform("abandon").ok, "locked north-transit outcome rejects abandon")
	var recovery := OS.get_environment("TEMP").path_join("estd-qa-pending-%s.json" % tag)
	var exported: Dictionary = game.perform("archive_export", {"path": recovery})
	check(exported.ok and store.inspect_import(recovery).get("phase") == "TRANSIT_COMMIT_PENDING", "pending export captures locked memory after the failed write")
	game.perform("resume")
	game.finish_transition(true)
	check(store.attempts() == ["TRANSIT_COMMIT_PENDING", "TRANSIT_COMMIT_PENDING", "ARRIVAL"] \
		and not game.transition_active, "explicit retry stops after a failed second write without issuing another write")
	var disk: Dictionary = store.load_state()
	check(game.phase == "TRANSIT_COMMIT_PENDING" and disk.data.phase == "TRANSIT_COMMIT_PENDING" and disk.data.run.tier == 1, "failed final commit leaves same old-map pending checkpoint")
	reopen_game()
	check(not game.perform("abandon").ok, "reopened pending checkpoint also rejects abandon")
	game.perform("resume")
	game.finish_transition(true)
	if not check(game.phase == "FIELD" and game.run.tier == 2, "new Main resumes pending transit and promotes exactly once"):
		return
	var arrival_id: String = game.run.map_instance_id
	check(arrival_id != first_map and game.run.expedition_id == expedition and game.profile.receipts.is_empty(), "north-transit keeps expedition and produces no helicopter receipt")
	reopen_game()
	check(game.perform("resume").ok and game.phase == "FIELD" and game.run.tier == 2 and game.run.map_instance_id == arrival_id, "post-commit arrival reopens same new map without another promotion")


func arm_terminal_fixture() -> String:
	# Only budget, travel and elapsed defense are fixture inputs. Construction,
	# physical recovery, collection, radio, paid signal, and boarding use Main.
	game.run.gold = 55
	var tower := build_near("tower")
	var base := build_near("base")
	if tower.is_empty() or base.is_empty() or not game.perform("recover", {"cell": tower.cell}).ok:
		check(false, "terminal fixture purchases and starts recovery of a real tower")
		return ""
	advance(42)
	if not game.perform("collect_nearby").ok or game.run.items.get(tower.id, {}).get("location") != "bag" \
			or not game.perform("craft", {"id": "item.signal"}).ok or not game.perform("collect_nearby").ok \
			or not game.perform("radio").ok:
		check(false, "terminal fixture holds a paid tower and a usable signal")
		return ""
	var destination := Vector2i(int(game.events.s.landing[0]), int(game.events.s.landing[1]))
	if not fixture_position(destination) or not game.perform("signal").ok:
		check(false, "terminal fixture starts a valid signed defense")
		return ""
	game.events.s.hold = Flight.HOLD_TICKS - 1
	advance(1)
	if not check(game.events.s.flight == "BOARDING_WINDOW", "terminal fixture opens a real landing event"):
		return ""
	return String(tower.id)


func initiate_terminal_extraction() -> void:
	game.events.s.board = Flight.BOARD_TICKS - 1
	game.suppress_held = false
	key_event(KEY_E, true)
	advance(1)
	key_event(KEY_E, false)


func wait_for_gate(store: TransitionStore, target: String) -> bool:
	var deadline := Time.get_ticks_msec() + 6000
	while not store.reached(target) and Time.get_ticks_msec() < deadline:
		game.finish_transition()
		await process_frame
	return store.reached(target)


func terminal_commit_fence() -> void:
	if not check(game.perform("deploy", {"seed": "12"}).ok, "terminal fence opens a normal isolated field"):
		return
	var stored := arm_terminal_fixture()
	if stored.is_empty():
		return
	initiate_terminal_extraction()
	game.finish_transition(true)
	if not check(game.phase == "SHELTER" and game.profile.warehouse.has(stored) \
			and game.profile.receipts.size() == 1, "first real archived tower is the competing withdrawal target"):
		return
	var profile_dir := "user://qa/" + tag
	var external := OS.get_environment("TEMP").path_join("estd-terminal-" + tag)
	var import_path := external + "-input.json"
	if not check(game.perform("archive_export", {"path": import_path}).ok,
			"ordinary archive export to an external JSON preserves the owner's snapshot"):
		return
	if not check(game.perform("deploy").ok, "first archive allows the same expedition to sortie again"):
		return
	var carried := arm_terminal_fixture()
	if carried.is_empty():
		return
	var store := install_transition_store()
	var disk_reader := Store.new(profile_dir)
	store.hold("FIELD")
	store.hold("SHELTER")
	game.request_field_save()
	if not check(await wait_for_gate(store, "FIELD"), "earlier field writer is actually held inside the storage worker"):
		store.release("FIELD")
		store.release("SHELTER")
		return
	var map_id: String = game.run.map_instance_id
	var stale_field: Dictionary = game.state_dict(true).duplicate(true)
	initiate_terminal_extraction()
	game.finish_transition()
	var receipt := map_id + "/extract"
	var revised := store.attempts()
	check(game.transition_active and game.pending == "EXTRACT_COMMIT_PENDING" and revised == ["FIELD"],
		"boarding returns and enqueues without joining an earlier recording worker on the UI thread")
	check(store.enqueue_field(stale_field).get("code") == "transition_pending" \
		and store.save_state(stale_field).get("code") == "transition_pending",
		"Store refuses public stale field writers during an active terminal transaction")
	var export_path := external + "-blocked.json"
	check(not game.perform("resume").ok and not game.perform("deploy").ok and not game.perform("abandon").ok,
		"competing terminal actions are refused while the writer is held")
	check(not game.perform("archive_import", {"path": import_path}).ok \
		and not game.perform("archive_export", {"path": export_path}).ok and not FileAccess.file_exists(export_path),
		"real import and export are fenced while the transition owns writing")
	check(not game.perform("item_take", {"id": stored}).ok and game.profile.warehouse.has(stored) \
		and game.run.items.has(carried) and not game.profile.receipts.has(receipt),
		"active store ownership and live items stay unchanged before durable outcome")
	game.transition("EXTRACT_COMMIT_PENDING")
	game.finish_transition()
	check(store.attempts() == revised, "repeat transition and nonblocking poll add no writer while the field write is held")
	store.release("FIELD")
	if not check(await wait_for_gate(store, "SHELTER"), "first durable terminal stage finishes asynchronously and reaches the held outcome worker"):
		store.release("SHELTER")
		game.finish_transition(true)
		return
	var prepared := disk_reader.load_state()
	if check(prepared.ok and prepared.data.phase == "EXTRACT_COMMIT_PENDING",
			"another reader can see the durable pending stage before the outcome"):
		check(not prepared.data.profile.receipts.has(receipt) and prepared.data.run.items.has(carried) \
			and prepared.data.profile.warehouse.has(stored) and prepared.data.run.map_instance_id == map_id,
			"durable pending checkpoint contains the old receipt, warehouse object, and exact carried tower")
	check(verify_competing_process(stored), "a separate real process cannot withdraw property or write while terminal work holds the same writer lock")
	check(game.phase == "EXTRACT_COMMIT_PENDING" and not game.profile.receipts.has(receipt),
		"blocked outcome preserves live pending ownership through a competing process")
	store.release("SHELTER")
	game.finish_transition(true)
	var committed := disk_reader.load_state()
	check(store.attempts() == ["FIELD", "EXTRACT_COMMIT_PENDING", "SHELTER"],
		"older checkpoint, pending checkpoint, and outcome each write once in order")
	if not check(committed.ok and committed.data.phase == "SHELTER" and game.phase == "SHELTER" and not game.transition_active,
			"outcome is applied only after the asynchronous worker commits it"):
		return
	check(committed.data.profile.receipts.size() == 2 and committed.data.profile.receipts.has(receipt) \
		and committed.data.profile.warehouse.has(stored) and committed.data.profile.warehouse.has(carried) \
		and not committed.data.run.items.has(carried) and prepared.ok and committed.revision == prepared.revision + 1,
		"new receipt and both unique towers are stored once and never overwritten by the older field save")
	check(not store.enqueue_field(stale_field).ok and disk_reader.load_state().revision == committed.revision,
		"a later request cannot overwrite an already settled map with an old field snapshot")
	reopen_game()
	game.perform("resume")
	var reopened: Dictionary = game.storage.load_state()
	check(reopened.ok and reopened.revision == committed.revision and reopened.data.profile.receipts.size() == 2,
		"a normal reopen of the committed archive creates no receipt or write")


func terminal_args(child_tag: String, directive: String) -> PackedStringArray:
	return PackedStringArray(["--headless", "--path", ProjectSettings.globalize_path("res://"),
		"--script", "res://tests/acceptance/native_acceptance.gd", "--", "--test-profile=" + child_tag, directive])


func terminal_process(mode: String) -> void:
	var child_tag := tag.left(53) + "_terminal_" + mode
	var folder := "user://qa/" + child_tag
	if not check(not DirAccess.dir_exists_absolute(folder), mode + " child uses a new isolated profile"):
		return
	var command := OS.get_executable_path()
	var pid := OS.create_process(command, terminal_args(child_tag, "--terminal-child=" + mode))
	if not check(pid > 0 and pid != OS.get_process_id(), mode + " starts a separate native engine process"):
		return
	var marker := folder.path_join("terminal-observed.json")
	var deadline := Time.get_ticks_msec() + 14000
	while not FileAccess.file_exists(marker) and OS.is_process_running(pid) and Time.get_ticks_msec() < deadline:
		await process_frame
	var note: Variant = JSON.parse_string(FileAccess.get_file_as_string(marker))
	if not check(note is Dictionary and int(note.get("pid", 0)) == pid and OS.is_process_running(pid),
			mode + " process has a durable pending stage and stays present before the outcome write"):
		if OS.is_process_running(pid):
			OS.kill(pid)
		return
	if mode == "crash":
		check(OS.kill(pid) == OK, "only the isolated crash-test process is hard-killed after its durable checkpoint")
	else:
		var release := FileAccess.open(folder.path_join("terminal-release"), FileAccess.WRITE)
		if release != null:
			release.close()
		check(release != null, "graceful close releases the write only after the close request was handled")
	deadline = Time.get_ticks_msec() + 10000
	while OS.is_process_running(pid) and Time.get_ticks_msec() < deadline:
		await process_frame
	if not check(not OS.is_process_running(pid), mode + " worker process exited"):
		OS.kill(pid)
		return
	var output: Array = []
	var code := OS.execute(command, terminal_args(child_tag, "--terminal-restore=" + mode), output, true)
	print("TERMINAL_RECOVERY mode=", mode, " child=", output)
	check(code == 0, mode + " real fresh process validates ownership, exactly one receipt, and the original tower")


func terminal_start_child(mode: String) -> void:
	if not game.perform("deploy", {"seed": "12"}).ok:
		return
	var carried := arm_terminal_fixture()
	if carried.is_empty():
		return
	var store := install_transition_store()
	store.hold("SHELTER")
	var receipt: String = game.run.map_instance_id + "/extract"
	initiate_terminal_extraction()
	if not await wait_for_gate(store, "SHELTER"):
		store.release("SHELTER")
		game.finish_transition(true)
		return
	var folder := "user://qa/" + tag
	var reader := Store.new(folder)
	var disk := reader.load_state()
	if not disk.ok or disk.data.phase != "EXTRACT_COMMIT_PENDING":
		store.release("SHELTER")
		game.finish_transition(true)
		return
	if mode == "close":
		game.notification(Node.NOTIFICATION_WM_CLOSE_REQUEST)
		await process_frame
		if not game.close_after_transition or not game.transition_active:
			store.release("SHELTER")
			game.finish_transition(true)
			return
	var temporary := folder.path_join("terminal-observed.tmp")
	var marker := FileAccess.open(temporary, FileAccess.WRITE)
	if marker == null:
		store.release("SHELTER")
		game.finish_transition(true)
		return
	marker.store_string(JSON.stringify({"pid": OS.get_process_id(), "carried": carried,
		"receipt": receipt, "pending_revision": disk.revision}))
	marker.close()
	if DirAccess.rename_absolute(temporary, folder.path_join("terminal-observed.json")) != OK:
		store.release("SHELTER")
		game.finish_transition(true)
		return
	var deadline := Time.get_ticks_msec() + 9000
	while not FileAccess.file_exists(folder.path_join("terminal-release")) and Time.get_ticks_msec() < deadline:
		await process_frame
	if mode != "close" or not FileAccess.file_exists(folder.path_join("terminal-release")):
		store.release("SHELTER")
		quit(1)
		return
	store.release("SHELTER")
	# Main calls SceneTree.quit only after its actual durable outcome succeeds.
	deadline = Time.get_ticks_msec() + 8000
	while Time.get_ticks_msec() < deadline:
		game.finish_transition()
		await process_frame
	quit(1)


func terminal_restore_child(mode: String) -> void:
	var folder := "user://qa/" + tag
	var note: Variant = JSON.parse_string(FileAccess.get_file_as_string(folder.path_join("terminal-observed.json")))
	if not note is Dictionary or not mode in ["close", "crash"]:
		quit(2)
		return
	open_game()
	var initial: Dictionary = game.storage.load_state()
	var expected := "SHELTER" if mode == "close" else "EXTRACT_COMMIT_PENDING"
	var ok: bool = game.writable and initial.ok and initial.data.phase == expected
	if ok and mode == "crash":
		ok = initial.revision == int(note.pending_revision) and not initial.data.profile.receipts.has(note.receipt) \
			and initial.data.run.items.has(note.carried)
		game.perform("resume")
		game.finish_transition(true)
	var finished: Dictionary = game.storage.load_state()
	ok = ok and finished.ok and finished.data.phase == "SHELTER" \
		and finished.data.profile.receipts.size() == 1 and finished.data.profile.receipts.has(note.receipt) \
		and finished.data.profile.warehouse.has(note.carried) and not finished.data.run.items.has(note.carried)
	reopen_game()
	game.perform("resume")
	var repeated: Dictionary = game.storage.load_state()
	ok = ok and repeated.ok and repeated.revision == finished.revision and repeated.data.profile.receipts.size() == 1
	print("TERMINAL_REOPEN pid=", OS.get_process_id(), " mode=", mode, " preserved=", ok)
	close_game()
	quit(0 if ok else 1)


func event_deadlines() -> void:
	var flight = Flight.new()
	flight.reset("deadline.early")
	flight.radio([10, 20])
	flight.camp_fell(0)
	flight.signal_flare(2000)
	check(flight.s.grace_end == 17000 and not flight.s.delay_applied, "first early flare uses its one opportunity without extending 180s")
	flight.abandon_flight()
	flight.signal_flare(17000)
	check(flight.s.due == 18000 and flight.step(18000, 0., false, true, false).has("warning"), "later early-flight retry cannot extend demon deadline")
	flight.reset("deadline.late")
	flight.radio([10, 20])
	flight.camp_fell(0)
	flight.signal_flare(17000)
	check(flight.s.due == 32000 and flight.s.delay_applied, "170s first flare has a fixed 320s deadline")
	flight.abandon_flight()
	flight.signal_flare(17600)
	check(flight.s.revoked and flight.s.due == 18000 and flight.step(18000, 0., false, true, false).has("warning"), "revoked first-flight delay cannot be restored after abort")
	flight.reset("deadline.prior")
	flight.radio([10, 20])
	flight.signal_flare(1000)
	flight.camp_fell(11000)
	check(flight.s.grace_end == 16000 and flight.s.due == 29000, "signal before camp death keeps original grace without renewing it")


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
	# This deadline-and-entry fixture resumes from a distant legitimate
	# standing point. The earlier pioneer-motion segment keeps its route,
	# damage and result under the real starting health.
	var event_health: float = game.run.hp
	var remote: Vector2i = game.world.cell_at(game.world.north_position())
	if not check(fixture_position(remote) and game.run.hp == event_health and event_health > 0.0,
			"the isolated event wait begins on real away-ground with the current health"):
		return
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
	var build_point: Vector2 = game.hud._build_button.get_global_rect().get_center()
	check(not game.hud.panels._world_target_allowed(build_point), "the visible build button rejects world targeting")
	game.hud.dismiss()
	await manifest_checks()
	game.hud.dismiss()
	await research_click_stability()
	game.hud.dismiss()
	if not check(game.has_method("resolve_aim"), "native aim resolver exposes the visible physical camp flag"):
		return
	var spawn: Vector3 = game.world.spawn_position()
	var camp: Vector3 = game.world.camp_position()
	check(camp_safe_at_spawn(spawn, camp), "The opening camp is outside a clear pistol shot from spawn.")
	if not check(fixture_position(camp_firing_lane()), "flag aiming fixture is physically on the visible firing lane"):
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
	game.update_aim(screen)
	game.firing = true
	advance(30)
	game.firing = false
	check(game.run.camp_hp < before, "projected target drives real pistol damage through the open lane")
	var shot_until: int = game.combat.weapon_data(game.run).state.shot_until
	advance(maxi(1, shot_until - int(game.run.tick)))
	var press := InputEventMouseButton.new()
	press.button_index = MOUSE_BUTTON_LEFT
	press.position = screen
	press.pressed = true
	var release := press.duplicate() as InputEventMouseButton
	release.pressed = false
	game._input(press)
	game._unhandled_input(press)
	game._input(release)
	advance(1)
	var first_due: int = game.combat.weapon_data(game.run).state.shot_until
	advance(maxi(1, first_due - int(game.run.tick) + 1))
	check(first_due > shot_until and game.combat.weapon_data(game.run).state.shot_until == first_due and game.pending_shot.is_empty(),
		"a world click released before the next fixed step fires exactly once")
	var blind_surface_checked := false
	var bore_y: float = player.y + game.Art.PLAYER_BORE_HEIGHT
	for dx in range(-7, 8):
		for dz in range(-4, 5):
			var at: Vector2i = game.world.cell_at(player) + Vector2i(dx, dz)
			var surface: Vector3 = game.world.surface_center(at)
			if not surface.is_finite(): continue
			var pixel: Vector2 = game.camera.unproject_position(surface)
			if not root.get_visible_rect().has_point(pixel): continue
			var ray: Vector3 = game.camera.project_ray_normal(pixel)
			var physical: Vector3 = game.world.pick_surface(game.camera.project_ray_origin(pixel), ray)
			if not physical.is_finite() or game.world.is_cell_visible(game.world.cell_at(physical)):
				continue
			if absf(physical.y - bore_y) < 0.06: continue
			var sample: Dictionary = game.sample_aim(pixel)
			var anonymous_aim: Vector3 = sample.target
			if anonymous_aim.is_finite() and not sample.visible and is_equal_approx(anonymous_aim.y, bore_y):
				blind_surface_checked = true
				break
		if blind_surface_checked: break
	check(blind_surface_checked, "unseen height never drives the blind fire aim pitch")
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
	var tower_name: String = OfficeSkin.form_name("form.basic")
	check(game.hud.inspection_box.visible and game.hud.inspection.title.text == tower_name,
		"hovering the paid tower opens its live attribute panel with the current recipe's name")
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
	check(is_equal_approx(rows[0].text.to_float(),3.0) and is_equal_approx(rows[1].text.to_float(),6.0)
		and is_equal_approx(rows[2].text.to_float(),0.55) and is_equal_approx(rows[3].text.to_float(),2.1)
		and is_equal_approx(rows[4].text.to_float(),0.025) and is_equal_approx(rows[5].text.to_float(),-0.13)
		and is_equal_approx(rows[6].text.to_float(),2.0) and is_equal_approx(rows[7].text.to_float(),-3.6)
		and is_equal_approx(rows[8].text.to_float(),1.4),
		"the panel distinguishes basic, form and research increments from the real combat rules")
	var support := String(tr("土台")) if viewed.support == "soil" else String(tr("空地"))
	var expected_terrain := String(tr("地貌    %s · %s · 当前高地护甲 %s")) % [support, String(tr("高地")), "2.5"]
	check("7.1" in game.hud.inspection.final_values.text and "2.425" in game.hud.inspection.final_values.text
		and "1.82" in game.hud.inspection.final_values.text and game.hud.inspection.terrain.text == expected_terrain,
		"terrain layer and the final tower numbers remain separately readable")
	if Content.ELEMENTS_ENABLED:
		check(String(tr("周围灼烧场")) in game.hud.inspection.elements.text
			and String(tr("附近采掘支援")) in game.hud.inspection.elements.text,
			"two active elemental effects are separately readable")
	else:
		check(game.hud.inspection.elements == null, "saved group data creates no element label or empty row")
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
	check(String(tr("基础塔")) in rendered_names, "actual archive panel uses the left-behind deployed tower's displayed name")

	game.profile.knowledge["element.fire"] = {"warehouse-source": true}
	game.run.discovered["element.fire"] = {"current-first": true, "current-second": true}
	game.hud.open_panel("collection")
	await process_frame
	var body: Control = game.hud.panels._body
	var collection: Node = body.find_child("CollectionProgress", true, false)
	var fire_row := collection.get_node_or_null("element_fire") if collection != null else null
	if Content.ELEMENTS_ENABLED:
		check(fire_row != null and collection.get_node("element_fire_archived").text == "1/4" \
			and collection.get_node("element_fire_observed").text == "2/4",
			"collection distinguishes historical sources from two current expedition readings")
	else:
		check(collection != null and fire_row == null and game.growth.knowledge_count("element.fire", game.run, game.profile) == 3,
			"the collection omits elemental knowledge and keeps all three existing sources")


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
	var personal_buy: Button = panels._research_rows["player"].buy
	var economy_buy: Button = panels._research_rows["economy"].buy
	panels._pool_tabs.player.pressed.emit()
	var personal_ready := personal_buy.is_visible_in_tree() and not personal_buy.disabled
	panels._pool_tabs.economy.pressed.emit()
	check(personal_ready and personal_buy.text == (String(tr("研究 · %d 金")) % 10)
		and economy_buy.is_visible_in_tree() and not economy_buy.disabled
		and economy_buy.text == (String(tr("研究 · %d 金")) % 20),
		"after release either category exposes its distinct affordable first price")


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
				var hit: Dictionary = game.world.trace_ray(start, fixture_soil_aim(cell))
				if hit.get("cell") == cell:
					return cell
	return Vector2i(-1, -1)


func fixture_soil_aim(cell: Vector2i) -> Vector3:
	var detail: Dictionary = game.world.furniture_at(cell)
	if not String(detail.get("kind", "")).begins_with("table_"):
		return game.world.center(cell) + Vector3.UP * 0.46
	return game.world.tower_support_point(cell) - Vector3.UP * 0.012


func shoot_soil(cell: Vector2i) -> bool:
	if not game.world.inside(cell):
		return false
	var detail: Dictionary = game.world.furniture_at(cell)
	game.aim = fixture_soil_aim(cell) if String(detail.get("kind", "")).begins_with("table_") else game.world.center(cell)
	game.aim_mining = String(detail.get("kind", "")).begins_with("table_")
	game.firing = true
	for index: int in 110:
		advance(1)
		if game.phase != "FIELD" or game.world.soil_hp(cell) == 0.0:
			break
	game.firing = false
	game.aim_mining = false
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


func finish_prepared_camp_by_shooting() -> bool:
	var forces = game.combat.forces
	var lane := firing_distance_fixture(forces.camp["position"])
	if not fixture_position(lane):
		return false
	# This segment starts after a prepared siege, with a camp that can
	# fall to the next clean pistol shot. Travel, troops and damage are
	# intentionally separated from the north-station continuity checks.
	var original: float = forces.camp["hp"]
	var shell: Dictionary = game.CombatScript.Rules.WEAPONS["weapon.pistol"]
	forces.camp["hp"] = minf(original, float(shell["damage"]))
	var health: float = game.run.hp
	var direct_hits: Array[int] = [0]
	var gauge := func(shot: Dictionary) -> void:
		if shot.get("kind") == "camp":
			direct_hits[0] += 1
	game.combat.player_shot_resolved.connect(gauge)
	game.select_mode("fire")
	game.aim = forces.camp_point()
	game.aim_on_camp = false
	game.aim_mining = false
	game.aim_available = true
	game.firing = true
	var start: int = game.run.tick
	for tick: int in range(int(shell["cooldown_ticks"]) * 3):
		advance(1)
		if game.phase != "FIELD" or game.run.camp_destroyed:
			break
	game.firing = false
	game.combat.player_shot_resolved.disconnect(gauge)
	print("CAMPAIGN_POST_SIEGE_FIXTURE ", {"tier": game.run.tier, "map_seed": game.run.map_seed,
		"station": lane, "original_camp_health": original, "prepared_camp_health": shell["damage"],
		"player_health_before": health, "player_health_after": game.run.hp,
		"confirmed_pistol_hits": direct_hits[0], "ticks": game.run.tick - start})
	return game.phase == "FIELD" and game.run.camp_destroyed and direct_hits[0] == 1


func firing_distance_fixture(camp: Vector3) -> Vector2i:
	var center: Vector2i = game.world.cell_at(camp)
	var home: Vector2i = game.world.cell_at(game.world.spawn_position())
	var radius: float = game.CombatScript.Rules.PLAYER_RADIUS
	var best := Vector2i(-1, -1)
	var best_distance := -1.0
	var reach: float = game.CombatScript.Rules.WEAPONS["weapon.pistol"].range
	for z in range(-7, 8):
		for x in range(-7, 8):
			var cell := center + Vector2i(x, z)
			if not game.world.is_walkable(cell):
				continue
			var origin: Vector3 = game.world.center(cell) + Vector3.UP * .46
			var distance := origin.distance_to(camp + Vector3.UP * .46)
			if distance > best_distance and distance <= reach - 0.25 and game.world.clear_ray(origin, camp + Vector3.UP * .54) \
					and game.world.ground_route_exists(home, cell, radius):
				best = cell
				best_distance = distance
	return best


func camp_safe_at_spawn(spawn: Vector3, camp: Vector3) -> bool:
	var ray: Dictionary = game.world.trace_ray(spawn + Vector3.UP * .46, camp + Vector3.UP * .55)
	if int(game.world.snapshot().recipe_version) < 4:
		return ray.get("kind") == "rock"
	return not ray.is_empty() or spawn.distance_to(camp) - .5 > float(game.CombatScript.Rules.WEAPONS["weapon.pistol"].range)


func camp_firing_lane() -> Vector2i:
	var camp: Vector3 = game.world.camp_position()
	var center: Vector2i = game.world.cell_at(camp)
	for direction: Vector2i in game.CombatScript.Rules.DIRECTIONS:
		for steps in [3, 2, 1]:
			var cell: Vector2i = center + direction * int(steps)
			if game.world.is_walkable(cell) and game.world.clear_ray(game.world.center(cell) + Vector3.UP * .46, camp + Vector3.UP * .54):
				return cell
	return Vector2i(-1,-1)


func replay() -> void:
	if not check(game.perform("deploy", {"seed": "12"}).ok, "native deploy action enters first field"):
		return
	var expedition: String = game.run.expedition_id
	var first_map: String = game.run.map_instance_id
	var first_seed: int = game.run.map_seed
	check(game.run.gold == 50 and game.run.hp == 5.0 and game.run.tier == 1 and game.run.items.size() == 1 and not game.run.camp_destroyed,
		"native opening has 50 funds, 5 HP and only the equipped pistol")
	var home_cell: Vector2i = game.world.cell_at(game.world.spawn_position())
	var before_move: Vector3 = game.point(game.run.player)
	if game.world.snapshot().get("recipe_version", 1) >= 2:
		check(camp_safe_at_spawn(before_move, game.world.camp_position()), "new maps protect the camp from blind fire at the spawn")
	advance(2)
	key_event(KEY_W, true)
	advance(15)
	key_event(KEY_W, false)
	check(game.point(game.run.player).z < before_move.z - .4, "native movement tick reads a simulated W key with world collision active")
	fixture_position(home_cell)
	unknown_subversions()
	modal_input()
	var invalid: Dictionary = game.perform("build_tower", {"cell": Vector2i(-1, -1)})
	check(not invalid.ok and game.run.gold == 50, "illegal building action is free")
	var soil := shot_cell()
	if not check(is_equal_approx(float(game.world.soil_hp(soil)), 5.0) and shoot_soil(soil) and game.run.gold == 52, "real pistol digs grade-one soil and credits exactly two funds"):
		return
	fixture_position(home_cell)
	var gold_before: int = game.run.gold
	var tower := build_near("tower")
	if not check(not tower.is_empty() and game.run.gold == gold_before - 10, "a visible tower consumes exactly ten funds"):
		return
	fixture_position(home_cell)
	if not check(not build_near("tower").is_empty(), "a second paid tower covers the southern mining fixture"):
		return
	if not check(earn_in_south(45), "mining in the defended southern fixture funds a base and signal"):
		return
	fixture_position(home_cell)
	var base_balance: int = game.run.gold
	var base := build_near("base")
	if not check(not base.is_empty() and game.run.gold == base_balance - 40, "a visible base consumes exactly forty funds"):
		return
	if not check(game.perform("recover", {"cell": tower.cell}).ok, "nearby paid tower starts physical recovery"):
		return
	advance(42)
	check(game.perform("collect_nearby").ok and game.run.items.get(tower.id, {}).get("location") == "bag", "recovery yields same tower identity in pack")
	check(not game.perform("signal").ok, "signal before the radio is rejected")
	var craft_balance: int = game.run.gold
	var crafted: Dictionary = game.perform("craft", {"id": "item.signal"})
	check(crafted.ok and game.run.gold == craft_balance - 5, "base crafts one paid signal")
	var delivery: Array = crafted.get("delivery_items", [])
	check(delivery.size() == 1 and game.run.items.get(delivery[0], {}).get("location") == "ground",
		"the delivery cue refers to the paid signal on the base's actual ground site")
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
	game.finish_transition(true)
	if not check(game.phase == "SHELTER" and game.run.tier == 1 and game.profile.receipts.has(first_map + "/extract"), "E boarding commits one extraction without granting tier promotion"):
		return
	check(game.hud.feedback.text.is_empty(), "settlement clears the previous field interaction message")
	check(game.profile.warehouse.has(tower.id) and not game.run.items.has(tower.id), "archive moves actual paid tower to a unique warehouse identity")
	check(verify_competing_process(tower.id), "a second process with another expedition cannot withdraw the same warehouse tower or write the profile")
	if not blueprint.is_empty():
		check(game.profile.knowledge.get(blueprint.content_id, {}).has(blueprint.source_id), "blueprint archive records its real source")
	reopen_game()
	check(game.phase == "SHELTER" and game.profile.receipts.size() == 1, "committed archive reopens once")
	game.hud.open_panel("shelter_research")
	check(game.hud.panels.visible, "a preparation service panel is open before the next sortie")
	if not check(game.perform("deploy").ok and game.phase == "FIELD" and game.run.expedition_id == expedition and game.run.tier == 1, "shelter continues the same expedition and stage"):
		return
	check(not game.hud.panels.visible, "the next sortie closes the obsolete shelter panel")
	check(game.run.map_instance_id != first_map and game.run.map_seed != first_seed and not game.run.camp_destroyed and game.events.s.event_id.is_empty(), "new map has a live camp and no historical local wave")
	if not check(finish_prepared_camp_by_shooting(), "a real pistol impact destroys the prepared post-siege first-tier camp"):
		return
	var hp: float = game.run.hp
	var weap: String = game.run.equipped["1"]
	for tier: int in [2, 3]:
		var north: Vector2i = game.world.cell_at(game.world.north_position())
		var before: String = game.run.map_instance_id
		if not fixture_position(north):
			check(false, "north station fixture placement")
			return
		game.perform("interact")
		game.finish_transition(true)
		if not check(game.run.tier == tier and game.run.map_instance_id != before, "real north-station action enters tier %d" % tier):
			return
		check(game.run.hp == hp and game.run.equipped["1"] == weap and game.profile.receipts.size() == 1, "tier %d preserves HP and equipment without archiving" % tier)
		if not check(finish_prepared_camp_by_shooting(), "a real pistol impact destroys the prepared post-siege tier %d camp" % tier):
			return
		hp = game.run.hp
	check(fixture_position(game.world.cell_at(game.world.north_position())) and not game.perform("interact").ok and game.run.tier == 3, "tier-three north station cannot promote or archive")
	var more := open_first_blueprint()
	advance(24)
	game.combat.damage_player(999.0, game.point(game.run.player), game.run, "soldier")
	advance(1)
	game.finish_transition(true)
	check(game.phase == "RESULT" and game.profile.warehouse.has(tower.id) and game.profile.receipts.size() == 1, "death preserves only the archived tower and prior receipt")
	if not more.is_empty():
		check(not game.profile.knowledge.get(more.content_id, {}).has(more.source_id), "death does not archive the later unextracted source")
	check(game.summary.contains(String(tr("步兵"))), "death summary states the recorded cause")
	if not check(game.perform("prepare_next", {"seed": "12"}).ok and game.phase == "SHELTER", "normal preparation after death opens the next loadout"):
		return
	check(game.perform("item_take", {"id": tower.id}).ok and not game.profile.warehouse.has(tower.id), "previously archived building can move uniquely into next loadout")
	if check(game.perform("deploy").ok and game.run.tier == 1 and game.run.expedition_id != expedition, "same-seed retry genuinely starts a new expedition"):
		game.perform("abandon")
		game.finish_transition(true)
		check(game.phase == "RESULT" and not game.profile.warehouse.has(tower.id) and not game.run.items.has(tower.id) and game.profile.receipts.size() == 1, "abandon discards previously carried warehouse building without giving another receipt")
