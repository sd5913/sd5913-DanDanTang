extends SceneTree

const Panels := preload("res://scripts/ui/panels/panels.gd")
const Growth := preload("res://scripts/progression/progression.gd")

var failures: Array[String] = []
var checks := 0
var last_mouse := Vector2.ZERO


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	root.size = Vector2i(1920, 1080)
	var host := PanelHost.new()
	root.add_child(host)
	host.prepare()
	var panel := Panels.new()
	root.add_child(panel)
	panel.setup(host)
	panel.show_panel("backpack")
	await process_frame
	await process_frame
	var token := _find_token(panel, host.wall_id)
	_check(is_instance_valid(token), "bag has an interactive token for the physical wall card")
	if not is_instance_valid(token):
		_finish()
		return
	var centre := token.get_global_rect().get_center()
	_click(centre)
	await process_frame
	var use := _find_button(panel, "选择落点")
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
	_check(is_instance_valid(_find_button(panel, "研究 · 50 金")), "research tab shows the actual first price")
	_click(_find_button(panel, "研究 · 50 金").get_global_rect().get_center())
	await process_frame
	_check(host.run.gold == 70 and not host.run.research.pools.tower.pending.is_empty(), "research purchase uses normal panel action")
	host.phase = "SHELTER"
	host.run.phase = "SHELTER"
	panel.show_panel("warehouse")
	await process_frame
	_check(is_instance_valid(_find_button(panel, "打开背包")), "warehouse tab opens cleanly")
	panel.show_panel("archive")
	await process_frame
	_check(is_instance_valid(_find_button(panel, "导出完整 JSON")) and is_instance_valid(_find_button(panel, "导入 JSON")),
		"archive UI exposes named file import and export actions")
	_finish()


func _find_token(node: Node, item_id: String) -> Control:
	if node is Button and "item_id" in node and node.item_id == item_id:
		return node
	for child: Node in node.get_children():
		var found := _find_token(child, item_id)
		if is_instance_valid(found):
			return found
	return null


func _find_button(node: Node, caption: String) -> Button:
	if node is Button and node.text == caption:
		return node
	for child: Node in node.get_children():
		var found := _find_button(child, caption)
		if is_instance_valid(found):
			return found
	return null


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
		if action == "research_buy":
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
