extends SceneTree

const Main := preload("res://scenes/main.tscn")
const PhoneCatalog := preload("res://scripts/ui/office_phone_catalog.gd")
const OfficeText := preload("res://scripts/ui/office_text.gd")
const Rules := preload("res://scripts/combat/combat_rules.gd")
const SLOT_TEXTURES := {
	"weapon.pistol": "nokia",
	"weapon.smg": "smartphone",
	"weapon.shotgun": "desk-phone",
	"weapon.sniper_rifle": "orchard",
	"weapon.machine_gun": "android",
}

var game: Node
var failures := 0
var checks := 0


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var tag := ""
	for arg: String in OS.get_cmdline_user_args():
		if arg.begins_with("--test-profile="):
			tag = arg.trim_prefix("--test-profile=")
	if not tag.is_valid_identifier() or tag.length() > 72 or DirAccess.dir_exists_absolute("user://qa/" + tag):
		printerr("Use a fresh --test-profile=identifier after the -- separator.")
		quit(2)
		return
	game = Main.instantiate()
	root.add_child(game)
	game.set_process(false)
	game.set_physics_process(false)
	if not _check(game.writable and game.phase == "SHELTER", "a new isolated profile opens the employee terminal"):
		_finish()
		return
	game.set_player_locale("en")
	game.hud.open_panel("devices")
	await process_frame
	_check(game.hud.panels.active_panel() == "devices", "the terminal opens the device catalog")
	_check(_labels("weapon.pistol").has("Nokia Brick"), "the terminal shows the localized starter device")
	_check(_labels("weapon.smg").has(OfficeText.line("待发现")), "starter and undiscovered states differ")
	_check(_labels("weapon.pistol").has(OfficeText.line("已解锁 · 标配")), "starter is known before the first shift")
	for id: String in PhoneCatalog.IDS:
		var labels := _labels(id)
		_check(labels.has(PhoneCatalog.role_for(id)) and labels.has(PhoneCatalog.description_for(id)), "the catalog gives a role and brief for " + id)
	game.set_player_locale("zh_CN")
	await process_frame
	_check(_labels("weapon.pistol").has("诺基亚板砖"), "the open catalog updates device language immediately")
	game.hud.dismiss()
	if not _check(game.perform("deploy", {"seed": "12"}).ok, "the normal first shift enters the field"):
		_finish()
		return
	game.hud._refresh_gear(game.run)
	var starter: TextureButton = game.hud._weapons[0]
	_check(starter.tooltip_text.begins_with("诺基亚板砖") and _slot_art_is(starter, SLOT_TEXTURES["weapon.pistol"] + "-active"),
		"active starter slot shows the localized name and authored Nokia artwork")
	_check(_slot_art_is(game.hud._weapons[1], "empty"), "empty secondary slot uses the blank diamond")
	game.set_player_locale("en")
	game.hud.open_panel("backpack")
	_check(game.hud.panels._field_backpack.is_visible_in_tree(), "field backpack uses the authored compact inventory")
	_check(not game.hud.panels._tabs.get_node("devices").is_visible_in_tree(), "the compact inventory keeps the generic tab strip hidden")
	game.hud.open_panel("research")
	_check(game.hud.panels._tabs.get_node("devices").is_visible_in_tree(), "station research has a visible device catalog tab")
	game.hud.panels._tabs.get_node("devices").pressed.emit()
	_check(game.hud.panels.active_panel() == "devices" and game.hud.panels._tabs.get_node("research").visible,
		"the catalog keeps the station research return tab when opened with its tab control")
	game.hud.dismiss()
	for id: String in PhoneCatalog.IDS:
		if id == "weapon.pistol":
			continue
		var item := _fixture(id, "equipped")
		game.run.items[item.id] = item
		game.run.equipped["2"] = item.id
		_check(game.perform("weapon_slot", {"slot": 2}).ok and game.run.weapon == id, "slot 2 selects " + id)
		game.hud._refresh_gear(game.run)
		var control: TextureButton = game.hud._weapons[1]
		_check(control.tooltip_text.begins_with(PhoneCatalog.name_for(id)), "paper slot tooltip shows the full name for " + id)
		control.set_weapon("", false)
		game.hud._refresh_gear(game.run)
		_check(_slot_art_is(control, SLOT_TEXTURES[id] + "-active"), "slot refresh restores the active Figma texture for " + id)
		_check(game.perform("weapon_slot", {"slot": 1}).ok, "switching back selects the starter")
		game.hud._refresh_gear(game.run)
		_check(_slot_art_is(control, SLOT_TEXTURES[id] + "-idle"), "the equipped secondary slot shows its inactive Figma texture")
		game.hud.open_panel("backpack")
		_check(game.hud.panels._hover_item_action(item) == "unequip", "equipped device can be removed through the inventory tooltip")
		game.hud.dismiss()
		game.run.items.erase(item.id)
		game.run.equipped.erase("2")
	var ground := _fixture("weapon.shotgun", "ground")
	ground.position = game.run.player
	game.run.items[ground.id] = ground
	var carried := _fixture("weapon.sniper_rifle", "bag")
	game.run.items[carried.id] = carried
	var stored := _fixture("weapon.machine_gun", "warehouse")
	game.profile.warehouse[stored.id] = stored
	game.profile.unlimited["weapon.smg"] = true
	game.hud.open_panel("devices")
	await process_frame
	_check(_labels("weapon.shotgun").has(OfficeText.line("待发现")), "a spawned ground drop does not masquerade as possession")
	_check(_labels("weapon.sniper_rifle").has(OfficeText.line("已持有")), "the catalog reads carried devices")
	_check(_labels("weapon.machine_gun").has(OfficeText.line("已入库")), "the catalog reads device ownership in storage")
	_check(_labels("weapon.smg").has(OfficeText.line("已解锁 · 无限备弹")), "the existing phone unlock uses real profile data")
	_finish()


func _slot_art_is(control: TextureButton, name: String) -> bool:
	var texture: Texture2D = control.get("_art")
	return texture != null and texture.resource_path == "res://assets/ui/hud/weapon_slots/%s.png" % name


func _fixture(content_id: String, location: String) -> Dictionary:
	var id := "ui.fixture." + content_id
	var item: Dictionary = game.growth._make_item(id, content_id, id, location)
	var rule := Rules.weapon_definition(content_id)
	item.state = game.growth._weapon_state(int(rule.magazine), int(rule.reserve))
	return item


func _labels(id: String) -> PackedStringArray:
	var card: Node = game.hud.panels._body.find_child(id.get_slice(".", 1), true, false)
	var result := PackedStringArray()
	if card != null:
		for label: Label in card.find_children("*", "Label", true, false):
			result.append(label.text)
	return result


func _check(passed: bool, message: String) -> bool:
	checks += 1
	if not passed:
		failures += 1
		printerr("FAIL ", message)
	return passed


func _finish() -> void:
	root.remove_child(game)
	game.free()
	print("PHONE_UI checks=", checks, " failures=", failures)
	quit(0 if failures == 0 else 1)
