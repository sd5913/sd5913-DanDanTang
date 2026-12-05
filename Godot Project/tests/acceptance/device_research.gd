extends SceneTree

const Main := preload("res://scenes/main.tscn")
const Content := preload("res://scripts/progression/progression_content.gd")
const Growth := preload("res://scripts/progression/progression.gd")
const Rules := preload("res://scripts/combat/combat_rules.gd")
const Evac := preload("res://scripts/core/evacuation.gd")
const Pack := preload("res://scripts/inventory/pack_grid.gd")
const Store := preload("res://scripts/persistence/store.gd")

var game: Node
var growth := Growth.new()
var checks := 0
var failures := 0
var evidence := {}


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var tag := ""
	for arg: String in OS.get_cmdline_user_args():
		if arg.begins_with("--test-profile="):
			tag = arg.trim_prefix("--test-profile=")
	if not tag.is_valid_identifier() or DirAccess.dir_exists_absolute("user://qa/" + tag):
		printerr("Use a fresh isolated --test-profile.")
		quit(2)
		return
	game = Main.instantiate()
	root.add_child(game)
	game.set_process(false)
	game.set_physics_process(false)
	if check(game.writable and game.perform("deploy", {"seed": "271828"}).ok, "A fresh profile deploys through the normal game action."):
		_normal_sites()
		_signed_extraction()
	for id: String in Content.WEAPON_RESEARCH:
		_device_cycle(id, tag)
	_legacy_profile()
	root.remove_child(game)
	game.free()
	print("DEVICE_RESEARCH ", JSON.stringify({"checks": checks, "failures": failures, "evidence": evidence}))
	quit(0 if failures == 0 else 1)


func _normal_sites() -> void:
	check(game.world.snapshot().fingerprint == "f7c337b1", "Original seed and terrain fingerprint remain valid.")
	var sites := {}
	for site: Dictionary in game.world.poi_sites():
		sites[site.id] = site
	for site_id: String in Content.DEVICE_PART_SITES:
		var site: Dictionary = sites.get(site_id, {})
		if not check(not site.is_empty(), "The normal layout contains " + site_id):
			continue
		var cell: Vector2i = site.cell
		var at: Vector3 = game.world.center(cell)
		# Internal fixture starts the player in sight at each genuine generated site.
		game.run.player = Rules.write_position(at)
		game.world.tick_visibility(at, 6.0, int(game.run.tick))
		if not check(game.interact(at, cell).ok, "The generated site uses the normal interaction " + site_id):
			continue
		if site_id == "red.siege":
			var id := String(game.combat.forces.boss_site.unit)
			var warden: Dictionary = game.combat.forces.units[id]
			check(not warden.sleeping, "The siege reward is unavailable until the normal boss wakes.")
			check(not _has_item("blueprint.machine_gun.iii"), "Waking the boss does not pay its reward.")
			# Use the production damage/kill boundary with a prepared lethal hit.
			game.combat.forces.damage_enemy(id, float(warden.hp), "player", at, game.run)
			game.growth.receive_drops(game.run, game.profile)
			check(game.run.warden_defeated and not game.combat.forces.units.has(id), "The component drops on a credited boss defeat.")
		for part: String in Content.component_rewards_for_site(site_id):
			check(_has_item(part), "The site paid its configured component " + part)
		if site_id == "field.supplies.south":
			# Normal interaction picks up one object per press. Retrieve the rest
			# of this early cache before moving the fixture to other sites.
			for index in range(4):
				if not game.collect_visible(at).ok:
					break
		evidence[site_id] = {"cell": [cell.x, cell.y], "parts": Content.component_rewards_for_site(site_id)}


func _signed_extraction() -> void:
	var carried: Dictionary = game.growth.settlement_preview(game.run, game.profile).new_knowledge
	if not check(carried.get("blueprint.shotgun.i", 0) == 1, "The ordinary site pickup is held for extraction."):
		return
	var sites: Array = game.world.landing_candidates(game.world.spawn_position())
	if not check(not sites.is_empty(), "There is a valid generated extraction pad."):
		return
	var landing: Vector2i = sites[0]
	if not check(game.world.reserve_landing(landing) and game.events.radio([landing.x, landing.y]) and game.events.signal_flare(int(game.run.tick)), "The signed extraction fixture uses a real pad, radio and signal state."):
		return
	var tick := int(game.run.tick)
	var arrived: Array[String]
	for i in range(Evac.HOLD_TICKS):
		tick += 1
		arrived = game.events.step(tick, 0.0, false, true, false)
	check(arrived.has("arrived"), "The extraction hold consumes the complete configured duration.")
	var boarding: Array[String]
	for i in range(Evac.BOARD_TICKS):
		tick += 1
		boarding = game.events.step(tick, 0.0, false, true, true)
	if not check(boarding.has("extract"), "The uninterrupted boarding rule commits an extraction."):
		return
	game.run.tick = tick
	game.combat.tick = tick
	var at: Vector3 = game.world.center(landing)
	game.run.player = Rules.write_position(at)
	game.world.tick_visibility(at, 4.0, tick)
	game.transition("EXTRACT_COMMIT_PENDING")
	game.finish_transition(true)
	check(game.phase == "SHELTER" and Content.part_archived(game.profile, "blueprint.shotgun.i"), "Main commits real component knowledge at the signed settlement.")
	var loaded: Dictionary = game.storage.load_state()
	check(loaded.ok and loaded.data.phase == "SHELTER" and Content.part_archived(loaded.data.profile, "blueprint.shotgun.i"),
		"The disk checkpoint restores the extracted part and its original source.")
	evidence.extracted_parts = carried.keys()


func _device_cycle(weapon: String, tag: String) -> void:
	var profile := {"profile_id": "qa." + weapon}
	var parts := Content.weapon_parts(weapon)
	check(parts.size() == 3 and parts[0] != parts[1] and parts[1] != parts[2] and parts[2] != parts[0],
		weapon + " has three distinct stable component IDs.")
	for index in parts.size():
		var part := parts[index]
		var run := _fixture_run(weapon + "." + str(index))
		growth.setup(run, profile)
		check(Content.weapon_for_part(part) == weapon and Content.kind_for(part) == "weapon_part", part + " is tagged as its own device component.")
		var source := String(run.map_instance_id) + "/" + part
		var item := growth.add_drop(run, {"content_id": part, "source_id": source, "position": run.player})
		check(growth.command("collect_nearby", {"item_ids": [item.id]}, run, profile).ok, part + " is picked up into the actual pack grid.")
		var status := growth.device_research_status(weapon, run, profile)
		check(status.parts[index].discovered and status.parts[index].carried == 1 and status.parts[index].increment == 1 and not status.parts[index].archived,
			part + " appears as discovered and carried without permanent knowledge.")
		check(run.equipped.has("2") == (weapon == "weapon.smg"), part + " preserves only the existing smartphone trial.")
		check(not growth.command("shelter_upgrade_weapon", {"weapon": weapon}, run, profile).ok, "Research cannot be completed in the field.")
		run.phase = "SHELTER"
		check(not growth.command("shelter_upgrade_weapon", {"weapon": weapon}, run, profile).ok, "Unarchived parts cannot unlock " + weapon)
		var receipt_id := String(run.map_instance_id) + "/extract"
		var receipt := growth.archive(run, profile, receipt_id)
		check(receipt.ok and receipt.receipt.new_knowledge.get(part) == 1 and profile.knowledge[part].has(source),
			part + " is awarded by the settlement receipt.")
		check(growth.archive(run, profile, receipt_id).already_archived and profile.knowledge[part].size() == 1, "Reusing the receipt cannot duplicate " + part)
		if index == 0:
			var duplicate := growth.add_drop(run, {"content_id": part, "source_id": source + ".other_run", "position": run.player})
			growth.command("collect_nearby", {"item_ids": [duplicate.id]}, run, profile)
			var repeat := growth.archive(run, profile, receipt_id + ".later")
			check(repeat.ok and repeat.receipt.new_knowledge.is_empty() and profile.knowledge[part].size() == 1,
				"A later physical copy does not archive the same component twice.")
	var run := _fixture_run(weapon + ".research")
	growth.setup(run, profile)
	run.phase = "SHELTER"
	var ready := growth.device_research_status(weapon, run, profile)
	check(ready.can_research and ready.archived_count == 3 and not ready.research_id.is_empty(), "Only three archived parts make the specific research available.")
	var rule := Rules.weapon_definition(weapon)
	var held := growth._create_item(run, weapon, "weapon", "equipped")
	held.state = growth._weapon_state(1, int(rule.reserve))
	run.equipped["2"] = held.id
	run.weapon_slot = 2
	var stored := growth._make_item("warehouse." + weapon, weapon, "", "warehouse")
	stored.state = growth._weapon_state(2, int(rule.reserve))
	Pack.place(stored, "warehouse", Pack.first_fit(profile.warehouse, "warehouse", stored))
	profile.warehouse[stored.id] = stored
	check(growth.command("shelter_upgrade_weapon", {"weapon": weapon}, run, profile).ok, "The real shelter command completes " + weapon)
	check(profile.unlimited.get(weapon, false) and profile.unlimited.size() == 1 and held.state.reserve == -1 and stored.state.reserve == -1,
		"Only the chosen device gains permanent reserve, including owned stored copies.")
	check(held.state.ammo == 1 and stored.state.ammo == 2 and not growth.command("shelter_upgrade_weapon", {"weapon": weapon}, run, profile).ok,
		"Research preserves magazines and cannot be purchased twice.")
	var storage := Store.new("user://qa/" + tag + "/devices/" + weapon)
	var opened := storage.open_profile()
	if not check(opened.ok, "A private writer is available for the device."):
		return
	profile.profile_id = opened.profile_id
	var saved := storage.save_state({"phase": "SHELTER", "profile": profile, "run": run,
		"world": {}, "combat": {}, "events": {}})
	check(saved.ok, "The actual signed save writer accepts the new identifiers: " + str(saved.get("message", "")))
	var read: Dictionary = storage.load_state()
	if check(read.ok and read.data.profile.unlimited.get(weapon) and read.data.run.items[held.id].state.reserve == -1, "The protected checkpoint restores the entitlement and magazine."):
		_reload_and_pickup(weapon, read.data.run, read.data.profile)
	storage.close_profile()


func _reload_and_pickup(weapon: String, run: Dictionary, profile: Dictionary) -> void:
	# Combat.step_weapon needs no world query for reload-only tests.
	var combat := preload("res://scripts/combat/combat.gd").new()
	var state: Dictionary = combat.weapon_data(run).state
	var rule := Rules.weapon_definition(weapon)
	combat.tick = 20
	combat.step_weapon(run, {"reload": true})
	var due := int(state.reload_until)
	check(due == 20 + int(rule.reload_ticks) and state.ammo == 1, "Without reload research the original duration still applies.")
	combat.tick = due - 1
	combat.step_weapon(run, {})
	check(state.ammo == 1, "Unlimited reserve does not bypass the loading interval.")
	combat.tick = due
	combat.step_weapon(run, {})
	check(state.ammo == int(rule.magazine) and state.reserve == -1 and state.reload_until == 0, "Reload fills exactly the original magazine and leaves reserve unlimited.")
	var ammo := growth.add_drop(run, {"content_id": rule.ammo_item, "source_id": "ammo." + weapon, "position": run.player})
	check(not growth.command("collect_nearby", {"item_ids": [ammo.id]}, run, profile).ok and state.reserve == -1 and run.items.has(ammo.id),
		"Picking up redundant ammo cannot turn unlimited reserve back into a finite balance.")
	var previous_weapon: String = run.equipped["2"]
	run.equipped.erase("2")
	run.items.erase(previous_weapon)
	var physical := growth.add_drop(run, {"content_id": weapon, "source_id": "device." + weapon, "position": run.player})
	if weapon == "weapon.smg":
		physical.state = growth._weapon_state(int(rule.magazine), int(rule.reserve))
	check(growth.command("collect_nearby", {"item_ids": [physical.id]}, run, profile).ok and physical.state.reserve == -1,
		"A later physical weapon acquires its saved entitlement on equip.")
	combat.free()


func _legacy_profile() -> void:
	var run := _fixture_run("legacy")
	run.phase = "SHELTER"
	var profile := {"profile_id": "qa.legacy", "unlimited": {"weapon.smg": true}, "legacy_smg_claim": true,
		"knowledge": {"blueprint.smg.i": {"old.source.i": true}, "blueprint.smg.ii": {"old.source.ii": true}}}
	growth.setup(run, profile)
	check(growth.device_research_status("weapon.smg", run, profile).legacy_claim, "Old browser imports retain their one legitimate smartphone claim.")
	check(growth.command("shelter_upgrade_weapon", {}, run, profile).ok and not profile.legacy_smg_claim and run.items[run.equipped["2"]].state.reserve == -1,
		"The legacy no-payload action issues exactly one existing smartphone.")
	check(not growth.command("shelter_upgrade_weapon", {}, run, profile).ok and profile.knowledge["blueprint.smg.i"].has("old.source.i"),
		"Legacy repeating claims are rejected without touching component sources.")
	check(not growth.device_research_status("weapon.shotgun", run, profile).unlimited, "A legacy phone entitlement does not unlock any other device.")


func _fixture_run(id: String) -> Dictionary:
	return {"expedition_id": id, "map_instance_id": id + "/1", "phase": "FIELD", "tier": 1, "tick": 0,
		"seed": 271828, "gold": 0, "player": [3.0, 0.0, 3.0]}


func _has_item(id: String) -> bool:
	return game.run.items.values().any(func(item: Dictionary) -> bool: return item.content_id == id)


func check(ok: bool, message: String) -> bool:
	checks += 1
	if not ok:
		failures += 1
		printerr("FAIL ", message)
	return ok
