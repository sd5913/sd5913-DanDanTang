extends RefCounted

const OfficeText := preload("res://scripts/ui/office_text.gd")

const KEYS := {
	&"move_up": [KEY_W],
	&"move_down": [KEY_S],
	&"move_left": [KEY_A],
	&"move_right": [KEY_D],
	&"cancel_action": [KEY_ESCAPE],
	&"backpack": [KEY_B, KEY_TAB],
	&"interact": [KEY_E],
	&"reload": [KEY_R],
	&"weapon_1": [KEY_1],
	&"weapon_2": [KEY_2],
	&"build_tower": [KEY_T],
	&"build_wall": [KEY_Y],
	&"rotate_wall": [KEY_Q],
	&"build_base": [KEY_U],
	&"build_recover": [KEY_X],
	&"throw_explosive": [KEY_G],
	&"signal": [KEY_F],
	&"quick_save": [KEY_F5],
}

static func install() -> void:
	for action: StringName in KEYS:
		if InputMap.has_action(action): continue
		InputMap.add_action(action)
		for key: int in KEYS[action]:
			var event := InputEventKey.new()
			event.keycode = key
			InputMap.action_add_event(action, event)
	install_mouse(&"fire", MOUSE_BUTTON_LEFT)
	install_mouse(&"cancel_target", MOUSE_BUTTON_RIGHT)

static func install_mouse(action: StringName, button: MouseButton) -> void:
	if InputMap.has_action(action): return
	InputMap.add_action(action)
	var event := InputEventMouseButton.new()
	event.button_index = button
	InputMap.action_add_event(action, event)

static func caption(action: StringName) -> String:
	for binding: InputEvent in InputMap.action_get_events(action):
		if binding is InputEventKey:
			var code: int = binding.keycode if binding.keycode != 0 else binding.physical_keycode
			return "Esc" if code == KEY_ESCAPE else OS.get_keycode_string(code)
		if binding is InputEventMouseButton:
			match binding.button_index:
				MOUSE_BUTTON_LEFT: return OfficeText.line("左键")
				MOUSE_BUTTON_RIGHT: return OfficeText.line("右键")
	return OfficeText.line("未绑定")

