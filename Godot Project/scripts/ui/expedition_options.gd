extends VBoxContainer

const OfficeText := preload("res://scripts/ui/office_text.gd")

const ExpeditionTheme := preload("res://scripts/ui/expedition_theme.gd")
const SCALES := [1.0, 1.25, 1.5]

var _host: Node
var _scale_choices: Array[Button] = []
var _volume_sliders: Dictionary = {}
var _volume_labels: Dictionary = {}
var _toggles: Dictionary = {}
var _dragging: Dictionary = {}
var _pending: Dictionary = {}
var _volume_timer: Timer


func setup(hud: CanvasLayer, host: Node) -> void:
	_host = host
	var layout: BoxContainer = hud.group(self, false, 12)
	var scale_title: Label = hud.locale_label(layout, "界面缩放", 22, ExpeditionTheme.PAPER_INK)
	scale_title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var choices := ButtonGroup.new()
	for scale: float in SCALES:
		var choice: Button = hud.button(layout, "%d%%" % roundi(scale * 100.0), _scale_selected.bind(scale))
		choice.focus_mode = Control.FOCUS_ALL
		choice.custom_minimum_size.x = 94.0
		choice.toggle_mode = true
		choice.button_group = choices
		_scale_choices.append(choice)
	_volume_timer = Timer.new()
	_volume_timer.one_shot = true
	_volume_timer.wait_time = .22
	add_child(_volume_timer)
	_volume_timer.timeout.connect(flush_changes)
	for audio: Array in [["总音量", "master_volume"], ["音效音量", "sfx_volume"]]:
		_add_volume(hud, audio[0], audio[1])
	for option: Array in [["low_flash", "减少闪烁"], ["low_shake", "减少屏幕震动"],
			["sparse_text", "降低浮字密度"], ["skip_guide", "跳过新手引导"]]:
		var check := CheckButton.new()
		var source := String(option[1])
		hud.bind_locale_text(check, &"text", func() -> String: return OfficeText.line(source))
		check.custom_minimum_size.y = 47.0
		add_child(check)
		_toggles[option[0]] = check
		check.toggled.connect(_change_toggle.bind(option[0]))


func sync_options(prefs: Dictionary) -> void:
	var current := ExpeditionTheme.scale_for(prefs)
	for index: int in _scale_choices.size():
		var choice := _scale_choices[index]
		var active: bool = SCALES[index] == current
		choice.set_pressed_no_signal(active)
		choice.theme_type_variation = &"SelectedButton" if active else &"Button"
	for key: String in _toggles:
		var value: bool = prefs.get(key, _host.profile.get("skip_guide", false) if key == "skip_guide" else false)
		_toggles[key].set_pressed_no_signal(value)
	for key: String in _volume_sliders:
		if _dragging.has(key) or _pending.has(key):
			continue
		var value := clampi(int(prefs.get(key, 100)), 0, 100)
		_volume_sliders[key].set_value_no_signal(value)
		ExpeditionTheme.update_text(_volume_labels[key], "%d%%" % value)


func flush_changes() -> void:
	_volume_timer.stop()
	for key: String in _pending.keys():
		var value: int = _pending[key]
		_pending.erase(key)
		_host.perform("option", {"key": key, "value": value})


func _add_volume(hud: CanvasLayer, title: String, key: String) -> void:
	var group: VBoxContainer = hud.group(self, true, 4)
	var heading: BoxContainer = hud.group(group, false, 10)
	var name: Label = hud.locale_label(heading, title, 22, ExpeditionTheme.PAPER_INK)
	name.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_volume_labels[key] = hud.label(heading, "100%", 20, ExpeditionTheme.PAPER_MUTED)
	var slider := HSlider.new()
	slider.min_value = 0.0
	slider.max_value = 100.0
	slider.step = 5.0
	slider.value = 100.0
	slider.custom_minimum_size.y = 38.0
	hud.bind_locale_text(slider, &"tooltip_text", func() -> String: return OfficeText.line(title))
	group.add_child(slider)
	_volume_sliders[key] = slider
	slider.drag_started.connect(_volume_started.bind(key))
	slider.value_changed.connect(_volume_changed.bind(key))
	slider.drag_ended.connect(_volume_ended.bind(key))


func _scale_selected(scale: float) -> void:
	_host.perform("option", {"key": "ui_scale", "value": scale})


func _change_toggle(enabled: bool, key: String) -> void:
	_host.perform("option", {"key": key, "value": enabled})


func _volume_started(key: String) -> void:
	_dragging[key] = true


func _volume_changed(value: float, key: String) -> void:
	ExpeditionTheme.update_text(_volume_labels[key], "%d%%" % int(value))
	if not _dragging.has(key):
		_pending[key] = int(value)
		_volume_timer.start()


func _volume_ended(changed: bool, key: String) -> void:
	_dragging.erase(key)
	if changed:
		_pending[key] = int(_volume_sliders[key].value)
		flush_changes()
