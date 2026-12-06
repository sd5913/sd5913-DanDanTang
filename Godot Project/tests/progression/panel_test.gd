extends SceneTree

const Panels := preload("res://scripts/ui/panels/panels.gd")
const Growth := preload("res://scripts/progression/progression.gd")
const Controls := preload("res://scripts/core/control_bindings.gd")
const Pack := preload("res://scripts/inventory/pack_grid.gd")

var failures: Array[String] = []
var checks := 0
var last_mouse := Vector2.ZERO


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	Controls.install()
	root.size = Vector2i(1920, 1080)
	var host := PanelHost.new()
	root.add_child(host)
	host.prepare()
	var panel := Panels.new()
	root.add_child(panel)
	panel.setup(host)
	panel.set_backpack_anchor(Vector2(1760, 440), 1.0)
	panel.prepare_backpack()
	var prepared_token := _find_token(panel, host.wall_id)
	panel.show_panel("backpack")
	await process_frame
	await process_frame
	var token := _find_token(panel, host.wall_id)
	_check(is_instance_valid(token), "bag has an interactive token for the physical wall card")
	_check(is_instance_valid(prepared_token) and prepared_token == token,
		"first backpack open keeps the item control prepared before the page was displayed")
	if not is_instance_valid(token):
		_finish()
		return
	var centre := token.get_global_rect().get_center()
	_click(centre)
	await process_frame
	var use := _find_button(panel, "使用")
	_check(is_instance_valid(use), "clicking a card shows the world target action")
	if is_instance_valid(use):
		_click(use.get_global_rect().get_center())
		_check(panel.targeting_id() == host.wall_id, "click-select arms only the selected card")
		_click(Vector2(1040, 80))
		_check(host.actions.size() == 0 and host.run.items.has(host.wall_id), "clicking existing HUD rejects the target without using the card")
		_right_click(Vector2(820, 370))
		_check(panel.targeting_id().is_empty(), "right click cancels selected card targeting")
	var current := _find_token(panel, host.wall_id)
	if not is_instance_valid(current):
		_check(false, "card token remains available after cancel")
		_finish()
		return
	centre = current.get_global_rect().get_center()
	var scene := Vector2(840, 390)
	var minimap := Vector2(1040, 80)
	_mouse_button(centre, true)
	_mouse_motion(centre + Vector2(27, 1), MOUSE_BUTTON_MASK_LEFT)
	_mouse_motion(minimap, MOUSE_BUTTON_MASK_LEFT)
	_mouse_button(minimap, false)
	await process_frame
	_check(host.actions.is_empty() and host.run.items[host.wall_id].location == "bag"
		and panel._notice.text == String(tr("未放置，物品保留在原位")),
		"physical release on a HUD surface refuses transfer and reports that ownership is unchanged")
	centre = current.get_global_rect().get_center()
	_mouse_motion(centre, 0)
	_mouse_button(centre, true)
	_mouse_motion(centre + Vector2(27, 1), MOUSE_BUTTON_MASK_LEFT)
	_mouse_motion(scene, MOUSE_BUTTON_MASK_LEFT)
	_check(root.gui_is_dragging() and panel.targeting_id() == host.wall_id, "native viewport input starts a real Godot drag")
	_mouse_button(scene, false)
	await process_frame
	_check(host.actions.size() == 1 and host.actions[0].action == "item_use" and host.actions[0].payload.id == host.wall_id \
		and host.actions[0].payload.screen_position.is_equal_approx(scene),
		"drag release uses the physical card and projected viewport position: %s" % str(host.actions))
	panel.show_panel("research")
	await process_frame
	var quote := host.growth.research_price(host.run, "tower")
	var ticket: Control = panel._station
	var purchase: Button = ticket._stamp
	_check(purchase.is_visible_in_tree() and purchase.accessibility_name == String(tr("研究 · %d 金")) % quote,
		"research tab shows the actual first price")
	_check(host.run.research.pools.tower.pending.is_empty() and panel._station_rows.size() == Panels.Content.POOLS.tower.size(),
		"an unpaid pool displays available research previews and no paid draw")
	_click(purchase.get_global_rect().get_center())
	await process_frame
	var after_research := 120 - quote
	_check(host.run.gold == after_research and not host.run.research.pools.tower.pending.is_empty(), "research purchase uses normal panel action")
	var pending: Array = host.run.research.pools.tower.pending.duplicate(true)
	var shown := 0
	for slot: Dictionary in ticket._rows:
		if slot.button.is_visible_in_tree() and not slot.button.tooltip_text.is_empty():
			shown += 1
	_check(shown == pending.size(), "only actual paid choices have visible cards and individual effect text")
	var first_choice: Button = ticket._rows[0].button
	panel.hide()
	panel.show_panel("research")
	await process_frame
	_check(first_choice == ticket._rows[0].button
		and host.run.research.pools.tower.pending == pending and host.run.gold == after_research,
		"closing and reopening a paid pool reuses candidate controls and leaves the original draw and payment intact")
	panel.show_panel("workshop")
	await process_frame
	await process_frame
	var signal_button: Button = ticket._stamp
	var signal_id := signal_button.get_instance_id()
	_check(signal_button.is_visible_in_tree() and not signal_button.disabled, "workshop shows the available signal recipe")
	_click(signal_button.get_global_rect().get_center())
	await process_frame
	_check(host.run.gold == after_research - int(Panels.Content.CONSUMABLES["item.signal"])
		and host.run.items.values().any(func(item: Dictionary) -> bool: return item.content_id == "item.signal")
		and ticket._stamp.get_instance_id() == signal_id,
		"manufacture delivers the actual signal and keeps the original button")
	host.run.gold = 4
	panel.refresh()
	await process_frame
	_check(signal_button.disabled and signal_button.get_instance_id() == signal_id, "the affordability threshold updates the existing control")
	panel.show_panel("backpack")
	await process_frame
	_check(panel.station_open() and panel._field_backpack.is_visible_in_tree() and not panel._context_window.visible,
		"the ticket and backpack coexist without the pickup surface covering the ticket")
	panel.close_station()
	_check(panel._context_window.is_visible_in_tree() and is_instance_valid(_find_button(panel, "拾取附近物资")),
		"a physical delivery in reach opens the separate context with normal pickup")
	host.growth.add_drop(host.run, {"content_id": "item.explosive", "source_id": "test.far.explosive",
		"position": [35.0, 0.0, 35.0]})
	panel.refresh()
	await process_frame
	_check(not _contains_label(panel._context_window, "炸药"),
		"a ground item elsewhere on the map is absent from the pickup context")
	host.run.gold = 15
	panel.show_panel("workshop")
	await process_frame
	_check(signal_button.is_visible_in_tree() and not signal_button.disabled and signal_button.get_instance_id() == signal_id,
		"leaving and reopening the workshop retains its controls and updates affordability")
	var form := "form.extractor"
	var form_index := panel._station_rows.find_custom(func(entry: Dictionary) -> bool: return entry.id == form)
	ticket._rows[form_index].button.pressed.emit()
	_check(ticket._stamp.disabled, "the current workshop displays the locked form gate")
	host.profile.knowledge[form] = {"form.1": true, "form.2": true, "form.3": true, "form.4": true}
	for stat: String in Panels.Content.FORMS[form].requirements:
		host.run.stats[stat] = Panels.Content.FORMS[form].requirements[stat]
	panel.refresh()
	await process_frame
	_check(not ticket._stamp.disabled and ticket._detail_body.text.contains(String(tr("蓝图 %d/%d")) % [4, 4]),
		"archived knowledge and current research update the selected recipe and progress text")
	host.phase = "SHELTER"
	host.run.phase = "SHELTER"
	panel.refresh()
	await process_frame
	_check(not panel.station_open(), "the field-only ticket closes when leaving the field")
	panel.show_panel("warehouse")
	await process_frame
	_check(is_instance_valid(_find_button(panel, "打开背包")), "warehouse tab opens cleanly")
	panel.show_panel("archive")
	await process_frame
	_check(is_instance_valid(_find_button(panel, "导出完整 JSON")) and is_instance_valid(_find_button(panel, "导入 JSON")),
		"archive UI exposes named file import and export actions")
	await _check_backpack_expansion(panel, host)
	_finish()


func _check_backpack_expansion(panel: Control, host: PanelHost) -> void:
	host.phase = "FIELD"
	host.run.phase = "FIELD"
	panel.show_panel("backpack")
	var targets := [
		Vector2i(3, 0), Vector2i(3, 1), Vector2i(3, 2),
		Vector2i(0, 3), Vector2i(1, 3), Vector2i(2, 3), Vector2i(3, 3),
	]
	for target: Vector2i in targets:
		var card := host.growth._create_item(host.run, "item.capacity", "capacity", "bag")
		Pack.place(card, "bag", {"grid": [0, 0], "rotated": false})
		_check(host.perform("item_expand", {"id": card.id, "x": target.x, "y": target.y}).ok,
			"accepts an expansion in the current strip at %s" % str(target))
		panel.prepare_backpack()
		await process_frame
		var slots: Dictionary = panel._bag_grid._slots
		var corner_pending := target == Vector2i(2, 3)
		_check(slots.has(Vector2i(4, 0)) == (target.y >= 2 and not corner_pending),
			"the next column appears when the current column is full")
		_check(slots.has(Vector2i(0, 4)) == (target == Vector2i(3, 3)),
			"the next row waits for the current row, including the newly unlocked corner")
		if target == Vector2i(3, 0):
			var blocked := host.growth._create_item(host.run, "item.capacity", "capacity", "bag")
			Pack.place(blocked, "bag", {"grid": [0, 0], "rotated": false})
			_check(not host.perform("item_expand", {"id": blocked.id, "x": 4, "y": 0}).ok and blocked.location == "bag",
				"commands cannot bypass a column that has not been completed")
			host.run.items.erase(blocked.id)


func _find_token(node: Node, item_id: String) -> Control:
	if node is Button and "item_id" in node and node.item_id == item_id:
		return node
	for child: Node in node.get_children():
		var found := _find_token(child, item_id)
		if is_instance_valid(found):
			return found
	return null


func _find_button(node: Node, caption: String) -> Button:
	if node is Button and node.text == String(tr(caption)):
		return node
	for child: Node in node.get_children():
		var found := _find_button(child, caption)
		if is_instance_valid(found):
			return found
	return null


func _contains_label(node: Node, words: String) -> bool:
	if node is Label and node.is_visible_in_tree() and String(tr(words)) in node.text:
		return true
	for child: Node in node.get_children():
		if _contains_label(child, words):
			return true
	return false


func _click(position: Vector2) -> void:
	_mouse_motion(position, 0)
	_mouse_button(position, true)
	_mouse_button(position, false)


func _right_click(position: Vector2) -> void:
	_mouse_button(position, true, MOUSE_BUTTON_RIGHT)
	_mouse_button(position, false, MOUSE_BUTTON_RIGHT)


func _mouse_button(position: Vector2, pressed: bool, button: MouseButton = MOUSE_BUTTON_LEFT) -> void:
	var event := InputEventMouseButton.new()
	event.position = position
	event.global_position = position
	event.button_index = button
	event.pressed = pressed
	root.push_input(event, true)


func _mouse_motion(position: Vector2, mask: int) -> void:
	var event := InputEventMouseMotion.new()
	event.position = position
	event.global_position = position
	event.button_mask = mask
	event.relative = position - last_mouse
	last_mouse = position
	root.push_input(event, true)


func _check(condition: bool, message: String) -> void:
	checks += 1
	if not condition:
		failures.append(message)


func _finish() -> void:
	print("PANEL_RESULT checks=%d failures=%d" % [checks, failures.size()])
	for failure: String in failures:
		printerr(failure)
	quit(0 if failures.is_empty() else 1)


class PanelHost extends Node:
	const POS := [3.0, 0.0, 3.0]
	var phase := "FIELD"
	var hud := FakeHUD.new()
	var growth := Growth.new()
	var profile := {"profile_id": "profile.panel"}
	var run := {"expedition_id": "expedition.panel", "seed": 12, "tier": 1, "gold": 120, "tick": 0, "player": POS, "phase": "FIELD"}
	var actions: Array[Dictionary] = []
	var wall_id := ""

	func prepare() -> void:
		add_child(hud)
		hud.prepare()
		growth.setup(run, profile)
		var wall := growth.add_drop(run, {"content_id": "building.wall", "source_id": "test.wall", "position": POS})
		wall_id = wall.id
		growth.command("collect_nearby", {}, run, profile)

	func perform(action: String, payload: Dictionary = {}) -> Dictionary:
		actions.append({"action": action, "payload": payload.duplicate(true)})
		if action == "item_use":
			return {"ok": growth.mark_deployed(run, payload.id), "message": ""}
		if action in ["research_buy", "craft"]:
			payload.base_position = POS
		return growth.command(action, payload, run, profile)


class FakeHUD extends CanvasLayer:
	var field := Control.new()

	func prepare() -> void:
		add_child(field)
		field.mouse_filter = Control.MOUSE_FILTER_IGNORE
		var map := Control.new()
		map.position = Vector2(980, 30)
		map.size = Vector2(120, 110)
		field.add_child(map)
