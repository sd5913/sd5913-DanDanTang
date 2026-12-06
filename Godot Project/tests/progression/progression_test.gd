extends SceneTree

const Growth := preload("res://scripts/progression/progression.gd")
const Content := preload("res://scripts/progression/progression_content.gd")
const Pack := preload("res://scripts/inventory/pack_grid.gd")
const Store := preload("res://scripts/persistence/store.gd")
const Lock := preload("res://scripts/persistence/profile_lock.gd")
const World := preload("res://scripts/world/world.gd")
const Combat := preload("res://scripts/combat/combat.gd")
const Events := preload("res://scripts/core/evacuation.gd")

const POS := [3.0, 0.0, 3.0]

var growth := Growth.new()
var failures: Array[String] = []
var checks := 0


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var args := OS.get_cmdline_user_args()
	if not args.is_empty() and args[0] in ["lock-blocked", "lock-abandoned"]:
		var child := Lock.new()
		var acquired := child.acquire(args[1])
		quit(0 if acquired == (args[0] == "lock-abandoned") else 1)
		return
	_research()
	_expedition_health()
	_research_without_delivery()
	_inventory()
	_rewards_and_ground_info()
	_discovery_and_archive()
	_weapon_trials()
	_warehouse()
	_wall_carryover()
	_persistence()
	_field_checkpoint()
	_import()
	_lock_recovery()
	print("PROGRESSION_RESULT checks=%d failures=%d user_data=%s" % [checks, failures.size(), OS.get_user_data_dir()])
	for failure: String in failures:
		printerr(failure)
	quit(0 if failures.is_empty() else 1)


func _expedition_health() -> void:
	var profile := _profile()
	var fresh := _new_run(profile)
	_check(fresh.hp == 2.0 and fresh.max_hp == 2.0, "An expedition starts with two HP before inheritance.")
	var old_run := fresh.duplicate(true)
	old_run.max_hp = 14.0
	old_run.hp = 6.0
	old_run.stats.health = 1
	growth.setup(old_run, profile)
	_check(old_run.hp == 6.0 and old_run.max_hp == 14.0, "Restoring a wounded older expedition retains both HP values.")
	var choice := {"id": "research.player.health", "direction": "survival"}
	old_run.research.pools.player.pending = [choice]
	var upgraded := _cmd("research_choose", {"pool": "player", "id": choice.id}, old_run, profile)
	_check(upgraded.ok and old_run.max_hp == 16.0 and old_run.hp == 8.0, "Health research adds two to the saved old maximum.")
	profile.legacy_stat = "health"
	growth.apply_legacy(fresh, profile)
	_check(fresh.max_hp == 4.0 and fresh.hp == 4.0, "Earned health inheritance still benefits a new expedition.")


func _research() -> void:
	var profile := _profile()
	var run := _new_run(profile)
	_check(Content.next_random(0) == 1013904223 and Content.next_random(1013904223) == 1196435762, "LCG v1 unsigned reference")
	var start_rng: int = run.research.rng
	var denied := _cmd("research_buy", {"pool": "tower", "base_position": POS}, run, profile)
	_check(not denied.ok and run.research.rng == start_rng and run.gold == 0, "unaffordable research does not roll")
	run.gold = 500
	_check(not _cmd("research_buy", {"pool": "tower"}, run, profile).ok and run.research.rng == start_rng, "no-base research does not roll")
	profile.knowledge["element.earth"] = {"a": true, "b": true, "c": true, "d": true}
	_check(_cmd("research_buy", {"pool": "tower", "base_position": POS}, run, profile).ok, "research initial buy")
	var frozen: Array = run.research.pools.tower.pending.duplicate(true)
	var rolled: int = run.research.rng
	_check(frozen.size() == 3 and run.gold == 450 and growth.research_price(run, "tower") == 100, "three choices at 50, followed by 100")
	_check(growth.research_price(run, "player") == 50 and growth.research_price(run, "economy") == 50, "three independent prices")
	for candidate: Dictionary in frozen:
		_check(not Content.FORMS.has(candidate.id), "new research cannot draw special tower")
		if candidate.has("value"):
			_check(int(candidate.value) >= 50, "initial material option retains value")
	growth.leave_map(run, profile)
	_check(not _cmd("research_buy", {"pool": "tower", "base_position": [1, 0, 0]}, run, profile).ok \
		and run.research.pools.tower.pending == frozen and run.research.rng == rolled and run.gold == 450, "new map and base keep paid roll")
	var choice := ""
	for candidate: Dictionary in frozen:
		if not candidate.has("content_id"):
			choice = candidate.id
			break
	_check(_cmd("research_choose", {"pool": "tower", "id": choice}, run, profile).ok, "paid attributes do not require delivery or another charge")
	_check(run.research.pools.tower.recent.size() == 1 and run.gold == 450, "only actual choice affects preference")
	_check(_cmd("research_buy", {"pool": "tower", "base_position": POS}, run, profile).ok, "second defense buy")
	for candidate: Dictionary in run.research.pools.tower.pending:
		_check(not candidate.has("content_id"), "material worth 60 filtered from 100 gold pool")
	_check(_cmd("research_buy", {"pool": "economy", "base_position": POS}, run, profile).ok and run.gold == 300, "economy purchase still costs 50")
	var terrain_frozen: Dictionary = run.research.duplicate(true)
	growth.setup(run, profile)
	_check(run.research == terrain_frozen, "setup keeps prior frozen research")


func _inventory() -> void:
	var profile := _profile()
	var run := _new_run(profile)
	var tall := _drop(run, "building.tower", "tower-a", {"state": {"hp": 3.0, "max_hp": 12.0, "ready_in": 27}})
	_check(_collect(run, profile, tall.id).ok and Pack.dimensions(tall) == Vector2i(1, 2), "tower card uses two real bag cells")
	_check(_cmd("item_move", {"id": tall.id, "x": 1, "y": 2, "rotated": true}, run, profile).ok, "rotate building into a horizontal two-cell opening")
	var old_grid: Array = tall.grid.duplicate()
	_check(not _cmd("item_move", {"id": tall.id, "x": 2, "y": 2, "rotated": true}, run, profile).ok \
		and tall.grid == old_grid, "reject out-of-bounds rotate without moving")
	_check(growth.mark_deployed(run, tall.id), "building card leaves bag on actual deployment")
	_check(growth.add_drop(run, {"id": tall.id, "state": {"hp": 2.5, "max_hp": 12.0, "ready_in": 21},
		"content_id": "building.tower", "source_id": "tower-a", "position": POS}).id == tall.id, "recovery reuses item identity")
	_check(tall.state.hp == 2.5 and tall.state.ready_in == 21 and not growth.item_available(run, tall.id), "recovery preserves actual losses and cooldown")
	var capacity := _drop(run, "item.capacity", "pack-a")
	_check(_collect(run, profile, capacity.id).ok, "capacity is physical")
	_check(not _cmd("item_expand", {"id": capacity.id, "x": 5, "y": 4}, run, profile).ok, "disconnected expansion rejected")
	_check(_cmd("item_expand", {"id": capacity.id, "x": 3, "y": 0}, run, profile).ok \
		and Pack.pack_cells(run.items).size() == 10, "attach an orthogonal expansion")
	var flare := _drop(run, "item.signal", "signal-a")
	_collect(run, profile, flare.id)
	_cmd("item_move", {"id": flare.id, "x": 3, "y": 0}, run, profile)
	_check(not _cmd("item_expand", {"id": capacity.id, "remove": true}, run, profile).ok, "occupied expansion cannot be removed")
	_cmd("item_move", {"id": flare.id, "x": 2, "y": 0}, run, profile)
	_check(_cmd("item_expand", {"id": capacity.id, "remove": true}, run, profile).ok \
		and Pack.pack_cells(run.items).size() == 9, "empty expansion returns same item to bag")
	_check(_cmd("container_place", {"id": capacity.id}, run, profile).ok and capacity.location == "container_ground", "capacity can instead become one ground container")
	_check(_cmd("container_store", {"id": flare.id, "container_id": capacity.id}, run, profile).ok \
		and flare.location == "container", "closed ground box has sole ownership")
	_check(not _collect(run, profile, capacity.id).ok, "loaded box cannot be nested or claimed")
	_check(_cmd("container_take", {"id": flare.id, "container_id": capacity.id}, run, profile).ok, "retrieve same item from nearby container")
	_check(_collect(run, profile, capacity.id).ok and capacity.location == "bag", "empty container can be picked back up")


func _research_without_delivery() -> void:
	var profile := _profile()
	var run := _new_run(profile)
	run.gold = 100
	profile.knowledge["element.earth"] = {"a": true, "b": true, "c": true, "d": true}
	var purchase := _cmd("research_buy", {"pool": "defense", "base_available": true}, run, profile)
	_check(purchase.ok and run.gold == 50, "an adjacent working base can roll attribute research without a physical delivery tile")
	for option: Dictionary in run.research.pools.tower.pending:
		_check(not option.has("content_id"), "blocked delivery excludes physical awards from this roll")
	for id: String in Content.POOLS.player:
		var choice: Dictionary = Content.RESEARCH[id]
		if not String(choice.stat).is_empty():
			run.stats[choice.stat] = choice.cap
	var rng: int = run.research.rng
	var missing_drop := _cmd("research_buy", {"pool": "player", "base_available": true}, run, profile)
	_check(not missing_drop.ok and run.research.rng == rng and run.gold == 50,
		"a physical-only pool requires actual delivery without payment or RNG movement")


func _rewards_and_ground_info() -> void:
	var profile := _profile()
	var run := _new_run(profile)
	for sample: Array in [[1, Vector2i(1, 1)], [2, Vector2i(1, 2)], [3, Vector2i(1, 2)], [4, Vector2i(2, 2)]]:
		var danger := int(sample[0])
		var id := "form.shotgun"
		var item := _drop(run, id, "rarity.%d" % danger, {"rarity": Content.reward_rarity(id, danger)})
		var footprint: Vector2i = sample[1]
		var detail := growth.ground_item_info(item, run, profile)
		_check(Pack.dimensions(item) == footprint and detail.contains("%d×%d" % [footprint.x, footprint.y])
			and detail.contains("永久 0/4") and detail.contains("本次 0/4"), "source danger %d controls physical shape and display" % danger)
	_check(Content.reward_rarity("item.signal", 4) == 1, "source danger does not resize ordinary consumables")
	var component := _drop(run, "blueprint.smg.i", "inspect.part")
	_check(growth.ground_item_info(component, run, profile).contains(String(tr(" · 拾取获得试用冲锋枪"))), "new component shows immediate trial")
	_collect(run, profile, component.id)
	_cmd("item_drop", {"id": component.id}, run, profile)
	_check(growth.ground_item_info(component, run, profile).contains(String(tr(" · 此来源试用已领"))), "re-pick inspection does not promise repeat ammo")


func _discovery_and_archive() -> void:
	var profile := _profile()
	var run := _new_run(profile)
	var first := _drop(run, "form.shotgun", "blueprint-a")
	var second := _drop(run, "form.shotgun", "blueprint-b")
	_collect(run, profile, first.id)
	_collect(run, profile, second.id)
	_check(growth.knowledge_count("form.shotgun", run, profile) == 2 and profile.knowledge.is_empty(), "pickup reads only expedition discoveries")
	_check(growth.archive(run, profile, "expedition.a.map1/extract").ok, "valid extraction archives physically carried fragments")
	_check(growth.knowledge_count("form.shotgun", run, profile) == 2 and first.id not in run.items, "archive unions source IDs and removes physical paper")
	_check(growth.archive(run, profile, "expedition.a.map1/extract").already_archived \
		and profile.knowledge["form.shotgun"].size() == 2, "repeated identical receipt is idempotent")
	var third := _drop(run, "form.shotgun", "blueprint-c", {"rarity": 2})
	var fourth := _drop(run, "form.shotgun", "blueprint-d")
	_collect(run, profile, third.id)
	_collect(run, profile, fourth.id)
	_check(growth.knowledge_count("form.shotgun", run, profile) == 4 \
		and not growth.form_eligible("form.shotgun", run, profile), "4 distinct sources do not waive research gate")
	_check(_cmd("item_drop", {"id": third.id}, run, profile).ok and growth.knowledge_count("form.shotgun", run, profile) == 4,
		"dropped paper still retains expedition reading")
	_collect(run, profile, third.id)
	_cmd("item_drop", {"id": third.id}, run, profile)
	run.stats.attack = 3
	run.gold = 10
	_check(_cmd("craft", {"id": "form.shotgun"}, run, profile).ok and run.gold == 0 \
		and run.research.pools.tower.purchases == 0, "fixed-price manufacture without a new research purchase")
	_check(growth.archive(run, profile, "expedition.a.map2/extract").ok and profile.knowledge["form.shotgun"].size() == 3,
		"left-on-ground blueprint is absent from permanent archive")
	_check(third.id not in run.items and fourth.id not in run.items, "map objects are gone, permanent sources remain")


func _weapon_trials() -> void:
	var profile := _profile()
	var run := _new_run(profile)
	var ammo := _drop(run, "item.smg_ammo", "ammo.armory")
	_check(not _collect(run, profile, ammo.id).ok and run.items.has(ammo.id), "armory ammo stays in the world without a compatible weapon")
	for index: int in range(9):
		var filler := _drop(run, "item.capacity", "filler.%d" % index)
		_collect(run, profile, filler.id)
	var first := _drop(run, "blueprint.smg.i", "component.i")
	_check(not _collect(run, profile, first.id).ok and not run.equipped.has("2") and run.trial_receipts.is_empty(),
		"full bag cannot grant reading or weapon")
	for item_id: String in run.items.keys():
		if item_id != first.id and growth.item_available(run, item_id):
			growth.consume(run, item_id)
	_check(_collect(run, profile, first.id).ok and run.equipped.has("2"), "first physical component grants trial SMG")
	if not run.equipped.has("2"):
		return
	var weapon: Dictionary = run.items[run.equipped["2"]]
	_check(weapon.state.ammo == 24 and weapon.state.reserve == 48, "authoritative inherited magazine and trial reserve")
	weapon.state.ammo = 5
	weapon.state.reserve = 20
	_cmd("item_drop", {"id": first.id}, run, profile)
	_collect(run, profile, first.id)
	_check(weapon.state.reserve == 20, "re-pick same source never reissues ammo")
	_check(growth.add_drop(run, {"content_id": first.content_id, "source_id": first.source_id, "position": POS}).is_empty(),
		"same generated source never adds a second physical item")
	for suffix: String in ["ii", "iii"]:
		var part := _drop(run, "blueprint.smg." + suffix, "component." + suffix)
		_collect(run, profile, part.id)
	_check(weapon.state.ammo == 5 and weapon.state.reserve == 116 and not profile.unlimited.has("weapon.smg"), "complete field set stays finite")
	for index: int in range(6):
		var filler := _drop(run, "item.capacity", "ammo-space.%d" % index)
		_collect(run, profile, filler.id)
	_check(not _collect(run, profile, ammo.id).ok and run.items.has(ammo.id) and weapon.state.reserve == 116,
		"full pack leaves finite armory supply alone")
	for item: Dictionary in run.items.values():
		if item.kind == "capacity" and item.location == "bag":
			growth.consume(run, item.id)
			break
	_check(_collect(run, profile, ammo.id).ok and not run.items.has(ammo.id) and weapon.state.reserve == 140 and weapon.state.ammo == 5,
		"armory supply increases reserve once without replacing the loaded magazine")
	growth.archive(run, profile, "expedition.b/extract")
	_check(run.equipped["2"] == weapon.id and weapon.state.ammo == 5 and weapon.state.reserve == 140,
		"same expedition evacuation preserves equipped physical instance and exact ammo")
	run.phase = "SHELTER"
	_check(_cmd("shelter_upgrade_weapon", {}, run, profile).ok and weapon.state.reserve == -1 and weapon.state.ammo == 5,
		"safety terminal unlocks unlimited reserves but does not refill magazine")
	_check(_cmd("item_store", {"id": weapon.id}, run, profile).ok and not run.equipped.has("2"), "equipped trial can be left safely in warehouse")
	_check(_cmd("item_take", {"id": weapon.id}, run, profile).ok, "taking a weapon removes warehouse copy")
	growth.end_expedition(run, profile)
	_check(profile.unlimited.has("weapon.smg") and not profile.warehouse.has(weapon.id) and run.items.is_empty(),
		"death preserves knowledge but loses the taken physical weapon")


func _warehouse() -> void:
	var profile := _profile()
	var run := _new_run(profile)
	for index: int in range(37):
		var item := _drop(run, "item.repair", "repair.%d" % index)
		_collect(run, profile, item.id)
		growth.archive(run, profile, "extract.%d" % index)
	_check(profile.warehouse.size() == 36 and profile.staging.size() == 1, "full 36-cell warehouse stages overflow without losing it")
	_check(growth.archive(run, profile, "extract.36").already_archived and profile.staging.size() == 1, "full warehouse retry does not duplicate staging")
	var staged_id: String = profile.staging.keys()[0]
	run.phase = "SHELTER"
	_check(not _cmd("item_take", {"id": staged_id}, run, profile).ok and profile.staging.has(staged_id),
		"staging is not directly usable as warehouse extension")
	var oldest: String = profile.warehouse.keys()[0]
	_check(not _cmd("item_discard", {"id": oldest}, run, profile).ok, "warehouse disposal needs explicit confirmation")
	_check(_cmd("item_discard", {"id": oldest, "confirm": true}, run, profile).ok \
		and _cmd("item_store", {"id": staged_id}, run, profile).ok and profile.staging.is_empty(),
		"confirmed removal resolves staging by making real warehouse space")
	run.earned_stats = {"wall": 2, "health": 1}
	run.stats.wall = 2
	_check(growth.end_expedition(run, profile).ok and profile.pending_legacy_choices == ["health", "wall"], "only earned eligible attributes can carry")
	run.phase = "RESULT"
	_check(not _cmd("legacy_select", {"stat": "attack"}, run, profile).ok, "special combat tech unavailable for legacy")
	_check(_cmd("legacy_select", {"stat": "wall"}, run, profile).ok and not profile.has("pending_legacy_choices"), "choose and consume one legacy")
	var next := _new_run(profile, "continued")
	growth.apply_legacy(next, profile)
	_check(next.stats.wall == 1 and next.stats.health == 0, "new expedition normalizes a single stat to level one")


func _wall_carryover() -> void:
	var profile := _profile()
	var previous := _new_run(profile, "wall-source")
	var saved := _drop(previous, "building.wall", "wall.source.reserve", {"state": {
		"hp": 30.0, "max_hp": 60.0, "high_hp": 6.0, "high_max": 15.0, "expedition_id": previous.expedition_id,
	}})
	var exhausted := _drop(previous, "building.wall", "wall.source.exhausted", {"state": {
		"hp": 30.0, "max_hp": 60.0, "high_hp": 0.0, "high_max": 15.0, "expedition_id": previous.expedition_id,
	}})
	_collect(previous, profile, saved.id)
	_collect(previous, profile, exhausted.id)
	growth.archive(previous, profile, "wall.return")
	var next := _new_run(profile, "wall-next")
	next.phase = "SHELTER"
	_check(_cmd("item_take", {"id": saved.id}, next, profile).ok and saved.state.hp == 5.0 and saved.state.max_hp == 10.0
		and saved.state.high_hp == 1.0 and saved.state.high_max == 2.5 and not profile.warehouse.has(saved.id),
		"new expedition wall in bag preserves real and fractional highland health ratios and the original identity")
	_check(_cmd("item_take", {"id": exhausted.id}, next, profile).ok
		and exhausted.state.high_hp == 0.0 and exhausted.state.high_max == 2.5,
		"a depleted highland reserve remains depleted at its new maximum")
	_check(_cmd("item_store", {"id": saved.id}, next, profile).ok and _cmd("item_take", {"id": saved.id}, next, profile).ok
		and saved.state.hp == 5.0 and saved.state.high_hp == 1.0,
		"repeated storage and withdrawal on this expedition do not refill the reserve")
	var cost := growth.repair_price(saved)
	next.gold = cost
	_check(cost == 3 and _cmd("shelter_repair", {"id": saved.id}, next, profile).ok and next.gold == 0
		and saved.state.hp == 10.0 and saved.state.high_hp == 2.5 and next.items.has(saved.id),
		"paid shelter repair restores both rescaled layers on the same physical wall")


func _persistence() -> void:
	var sandbox := _sandbox("store")
	var storage := Store.new(sandbox.path_join("active"))
	var opened := storage.open_profile()
	if not opened.ok:
		_check(false, "open isolated profile")
		return
	var profile := _profile(opened.profile_id)
	var run := _new_run(profile)
	run.gold = 55
	_cmd("research_buy", {"pool": "player", "base_position": POS}, run, profile)
	run.phase = "SHELTER"
	var state := _state(run, profile)
	var first_save := storage.save_state(state)
	_check(first_save.ok, "initial verified slot save: %s" % first_save)
	if not first_save.ok:
		storage.close_profile()
		return
	var second_slot := sandbox.path_join("active/profile-b.json")
	DirAccess.make_dir_absolute(second_slot)
	run.tick = 18
	_check(not storage.save_state(state).ok and storage.load_state().data.run.tick == 0, "failed promotion keeps the previous committed save")
	DirAccess.remove_absolute(second_slot)
	_check(storage.save_state(state).ok, "retry can commit the same snapshot")
	_check(storage.load_state().data.run.research == run.research and storage.load_state().data.run.tick is int,
		"paid candidates, independent RNG and tick survive type-preserving JSON restore")
	_write(sandbox.path_join("active/write.crash.tmp"), "{ corrupt temporary file")
	_check(storage.load_state().data.run.tick == 18, "interrupted temporary content is uncommitted")
	var export_path := sandbox.path_join("snapshot.json")
	_check(storage.export_state(export_path, state).ok and not storage.export_state(export_path, state).ok,
		"verified native export and existing-file preservation")
	var active: Dictionary = storage.inspect_import(export_path)
	_check(active.ok and active.kind == "native", "inspect exported native snapshot")
	if active.ok:
		_check(storage.install_import(active).ok, "explicit native re-import")
		run.tick = 30
		var imported: Dictionary = storage.load_state().data
		imported.run.tick = 30
		_check(storage.save_state(imported).ok and storage.install_import(active).already_imported \
			and storage.load_state().data.run.tick == 30, "repeated import never rolls progress back")
	_write(second_slot, "{ corrupt alternate file")
	_check(storage.load_state().ok and storage.load_state().recovered, "corrupt slot recovers other valid slot")
	_write(second_slot, JSON.stringify({"record_type": Store.RECORD_TYPE, "schema_version": 99}))
	_check(storage.load_state().code == "unsupported_version" and not storage.save_state(state).ok, "unknown committed version is preserved")
	storage.close_profile()


func _field_checkpoint() -> void:
	var sandbox := _sandbox("field-checkpoint")
	var storage := Store.new(sandbox.path_join("active"))
	var opened := storage.open_profile()
	if not opened.ok:
		_check(false, "open field checkpoint writer")
		return
	var profile := _profile(opened.profile_id)
	var run := _new_run(profile)
	run.map_seed = 12
	var world := World.new()
	world.render_geometry = false
	root.add_child(world)
	world.setup(run.map_seed, 1)
	var combat := Combat.new()
	root.add_child(combat)
	combat.setup(world, run)
	var spawn: Vector3 = world.spawn_position()
	run.player = [spawn.x, spawn.y, spawn.z]
	var events := Events.new()
	events.reset(run.map_instance_id)
	var state := _state(run, profile)
	state.world = world.snapshot()
	state.combat = combat.snapshot()
	state.events = events.s
	var begin := Time.get_ticks_usec()
	var stored := storage.save_state(state)
	print("FIELD_CHECKPOINT_FIRST_WRITE_US=%d" % [Time.get_ticks_usec() - begin])
	_check(stored.ok, "real field subsystem snapshots save together: %s" % stored.get("message", ""))
	if stored.ok:
		var malformed := state.duplicate(true)
		malformed.combat.clear()
		_check(not storage.save_state(malformed).ok, "blank combat cannot replace the latest playable field state")
		malformed = state.duplicate(true)
		malformed.run.map_seed = 13
		_check(not storage.save_state(malformed).ok, "world seed disagreement rejects whole checkpoint")
		malformed = state.duplicate(true)
		malformed.phase = "EXTRACT_COMMIT_PENDING"
		malformed.run.phase = malformed.phase
		malformed.run.pending_from = "FIELD"
		_check(not storage.save_state(malformed).ok, "extraction pending cannot exist without completed real boarding")
		malformed = state.duplicate(true)
		malformed.world.fingerprint = "00000000"
		var external := sandbox.path_join("corrupt-fingerprint.json")
		_write_external(external, malformed)
		_check(not storage.inspect_import(external).ok, "externally encoded valid checksum still requires actual map fingerprint")
		malformed = state.duplicate(true)
		malformed.combat.version = 912
		var future := sandbox.path_join("unsupported-combat.json")
		_write_external(future, malformed)
		_check(not storage.inspect_import(future).ok, "future combat module version is unsupported before import")
	storage.close_profile()
	var reader := Store.new(sandbox.path_join("active"))
	var start_reload := Time.get_ticks_usec()
	var reopened := reader.open_profile()
	var loaded := reader.load_state()
	print("FIELD_CHECKPOINT_OPEN_AND_READ_US=%d" % [Time.get_ticks_usec() - start_reload])
	_check(reopened.ok and loaded.ok and loaded.data.events.map_id == run.map_instance_id,
		"fresh store reconstructs and verifies previously committed field checkpoint")
	reader.close_profile()
	combat.queue_free()
	world.queue_free()


func _write_external(path: String, contents: Dictionary) -> void:
	var payload := JSON.stringify(contents, "", true, true)
	var envelope := {"record_type": Store.RECORD_TYPE, "schema_version": Store.SCHEMA_VERSION, "content_version": Store.CONTENT_VERSION,
		"revision": 1, "sha256": payload.sha256_text(), "payload": payload}
	_write(path, JSON.stringify(envelope))


func _import() -> void:
	var sandbox := _sandbox("migration")
	var storage := Store.new(sandbox.path_join("active"))
	storage.open_profile()
	var progress := {"blueprintIds": Content.WEAPON_PARTS, "elementFragments": [{"elementId": "element.wood", "count": 2}],
		"cardPoolEligibilityIds": ["form.lookout"], "unlockedContentIds": ["weapon.smg"]}
	var archive := {"schemaVersion": 1, "recordType": "archive", "settlements": [],
		"profile": {"schemaVersion": 1, "recordType": "permanent-profile", "progress": progress}}
	var browser := {"schemaVersion": 1, "recordType": "r2-profile", "profileId": "profile.fixture", "archive": archive, "receipts": []}
	var increment := {"schemaVersion": 1, "recordType": "run-increment", "runId": "run.uncommitted",
		"discovered": {"blueprintIds": [], "elementFragments": [{"elementId": "element.wood", "count": 1}],
			"cardPoolEligibilityIds": ["form.extractor"], "unlockedContentIds": []}}
	var pending := {"schemaVersion": 1, "recordType": "r2-pending", "profileId": browser.profileId, "outcome": "success",
		"increment": increment, "history": browser}
	var web := {"schemaVersion": 1, "recordType": "estd-web-profile-export", "profile": browser, "pending": [pending, pending],
		"activeRun": {"unarchived_form": "form.sniper"}, "paidResearch": {"tower": {"paid": 12, "candidates": ["form.lookout"]}}}
	var import_file := sandbox.path_join("web-export.json")
	_write(import_file, JSON.stringify(web))
	var inspected: Dictionary = storage.inspect_import(import_file)
	_check(inspected.ok and inspected.kind == "web" and String(inspected.message).contains(String(tr("旧战局仍保存在导入原件，请用原网页版本继续。"))), "legacy active world is explicitly preserved with its source")
	if not inspected.ok:
		return
	var installed := storage.install_import(inspected)
	_check(installed.ok, "import web archive and recovery transactions: %s" % installed.get("message", ""))
	storage.close_profile()
	var reopened := Store.new(sandbox.path_join("active"))
	_check(reopened.open_profile().ok, "reopen imported profile")
	var loaded := reopened.load_state()
	if not loaded.ok:
		_check(false, "load imported profile")
		return
	var profile: Dictionary = loaded.data.profile
	var run: Dictionary = loaded.data.run
	_check(profile.legacy_forms.has("form.lookout") and profile.legacy_forms.has("form.extractor") and not profile.legacy_forms.has("form.sniper"),
		"legacy bool forms are entitlement only; old unarchived discovery remains unarchived")
	_check(growth.knowledge_count("element.wood", run, profile) == 3 and profile.receipts.size() == 1,
		"repeated successful legacy packet preserves old run ID without duplicate reward")
	_check(_cmd("shelter_upgrade_weapon", {}, run, profile).ok and run.items[run.equipped["2"]].state.reserve == -1,
		"migrated weapon entitlement provisions the one legacy instance")
	_check(not _cmd("shelter_upgrade_weapon", {}, run, profile).ok, "legacy weapon claim is one-time")
	run.phase = "FIELD"
	var delivery := _cmd("research_choose", {"pool": "tower", "id": "form.lookout", "base_position": POS}, run, profile)
	_check(delivery.ok \
		and not _cmd("research_choose", {"pool": "tower", "id": "form.lookout", "base_position": POS}, run, profile).ok,
		"paid legacy card can be collected exactly once")
	var card := {}
	for item: Dictionary in run.items.values():
		if item.kind == "form":
			card = item
	_check(not card.is_empty() and card.content_id == "form.lookout" and not growth.form_eligible("form.lookout", run, profile),
		"historical form card remains physical with current usage gate")
	_check(not card.is_empty() and card.location == "ground" and delivery.get("delivery_items", []) == [card.id],
		"research feedback points at the actual ground card with its original identity")
	reopened.close_profile()


func _lock_recovery() -> void:
	var lock_path := _sandbox("locks").path_join("writer.lock")
	var lock := Lock.new()
	_check(lock.acquire(lock_path), "acquire profile writer lock")
	_check(_lock_child("lock-blocked", lock_path) == 0, "separate process refuses the profile-wide writer lock")
	lock.release()
	_check(_lock_child("lock-abandoned", lock_path) == 0, "child creates durable lock and exits without release")
	_check(lock.acquire(lock_path), "verify dead child and reclaim stale lock without changing the profile")
	lock.release()


func _lock_child(command: String, lock_path: String) -> int:
	var output := []
	var args := PackedStringArray(["--headless", "--path", ProjectSettings.globalize_path("res://"),
		"--script", "res://tests/progression/progression_test.gd", "--", command, lock_path])
	var status := OS.execute(OS.get_executable_path(), args, output, true)
	if status != 0:
		printerr(output)
	return status


func _profile(id: String = "profile.test") -> Dictionary:
	return {"profile_id": id}


func _new_run(profile: Dictionary, id: String = "case") -> Dictionary:
	var run := {"expedition_id": "expedition." + id, "map_instance_id": "map." + id, "seed": 12, "tier": 1,
		"gold": 0, "tick": 0, "player": POS, "phase": "FIELD"}
	growth.setup(run, profile)
	return run


func _drop(run: Dictionary, id: String, source: String, optional: Dictionary = {}) -> Dictionary:
	var spec := {"content_id": id, "source_id": source, "position": POS}
	spec.merge(optional, true)
	return growth.add_drop(run, spec)


func _collect(run: Dictionary, profile: Dictionary, id: String) -> Dictionary:
	return _cmd("collect_nearby", {"item_ids": [id]}, run, profile)


func _cmd(action: String, payload: Dictionary, run: Dictionary, profile: Dictionary) -> Dictionary:
	return growth.command(action, payload, run, profile)


func _state(run: Dictionary, profile: Dictionary) -> Dictionary:
	return {"profile": profile, "run": run, "phase": run.phase, "world": {}, "combat": {}, "events": {}}


func _sandbox(tag: String) -> String:
	var folder := "user://test-progress-%s-%s" % [tag, Crypto.new().generate_random_bytes(8).hex_encode()]
	DirAccess.make_dir_recursive_absolute(folder)
	return folder


func _write(path: String, contents: String) -> void:
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file != null:
		file.store_string(contents)
		file.close()


func _check(condition: bool, message: String) -> void:
	checks += 1
	if not condition:
		failures.append(message)
