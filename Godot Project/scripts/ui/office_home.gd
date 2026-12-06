extends Control

signal title_started
signal preparation_started
signal settings_requested
signal guide_requested
signal staging_requested

const Text := preload("res://scripts/ui/office_text.gd")
const UI := preload("res://scripts/ui/expedition_theme.gd")
const CargoCard := preload("res://scripts/ui/panels/home_cargo_card.gd")
const ResearchTicket := preload("res://scripts/ui/panels/field_base_service.gd")
const CABIN := preload("res://assets/ui/fonts/Cabin.ttf")
const PAPER := preload("res://assets/ui/home/background-paper.png")
const DESK := preload("res://assets/ui/home/desk-illustration.png")
const TITLE := preload("res://assets/ui/home/title-mark.png")
const SUBTITLE := preload("res://assets/ui/home/title-en-mark.svg")
const START_ZH := preload("res://assets/ui/home/start-zh.svg")
const START_EN := preload("res://assets/ui/home/start-en.svg")
const DOCK_ART := [
	preload("res://assets/ui/home/dock-warehouse.png"),
	preload("res://assets/ui/home/dock-backpack.png"),
	preload("res://assets/ui/home/dock-research.png"),
]
const DOCK_NAMES := ["仓库", "背包", "研究"]
const DOCK_ENGLISH := ["Storehouse", "Backpack", "Research"]
const DOCK_POSITIONS := [28.0, 132.0, 232.0]
const BOARD_SIZE := Vector2(1440, 810)
const BAR := Color("#2b2929")
const PAPER_INK := Color("#d3c9c7")

var preparing := false
var warehouse: CargoCard
var backpack: CargoCard
var research: ResearchTicket

var _board: Control
var _title_page: Control
var _prepare_page: Control
var _desk: TextureRect
var _title: TextureRect
var _subtitle: TextureRect
var _title_start: StartButton
var _prepare_start: StartButton
var _settings: Button
var _guide: Button
var _dock: Array[Button] = []
var _dock_labels: Array[Label] = []


func _ready() -> void:
	name = &"OfficeHome"
	mouse_filter = MOUSE_FILTER_IGNORE
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var backdrop := ColorRect.new()
	backdrop.color = BAR
	backdrop.mouse_filter = MOUSE_FILTER_IGNORE
	add_child(backdrop)
	backdrop.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)

	_board = Control.new()
	_board.name = &"FigmaBoard"
	_board.mouse_filter = MOUSE_FILTER_IGNORE
	_board.size = BOARD_SIZE
	_board.clip_contents = true
	add_child(_board)
	_art(_board, PAPER, Rect2(Vector2.ZERO, BOARD_SIZE))
	# Match the Figma layer order: the fixed title sits under the office illustration on the first page.
	_subtitle = _art(_board, SUBTITLE, Rect2(95, 236, 614, 56))
	_title = _art(_board, TITLE, Rect2(36, 46, 878, 240))
	_desk = _art(_board, DESK, Rect2(393, 138, 1047, 672))
	_title_page = _layer("TitlePage")
	_prepare_page = _layer("PreparationPage")
	_title_start = _create_start(_title_page, false)
	_settings = _text_button(_title_page, Rect2(47, 553, 260, 62), func(): settings_requested.emit())
	_settings.name = &"Settings"
	_guide = _text_button(_title_page, Rect2(47, 619, 260, 62), func(): guide_requested.emit())
	_guide.name = &"Guide"

	_bar(Rect2(0, 0, 1440, 74))
	_bar(Rect2(0, 681, 1440, 129))
	# The preparation logo crosses the upper dark strip in the design.
	var prep_subtitle := _art(_prepare_page, SUBTITLE, Rect2(69.3, 153.3, 346.9, 31.6))
	prep_subtitle.name = &"PreparationSubtitle"
	_art(_prepare_page, TITLE, Rect2(35.9, 46, 496.1, 135.6))
	warehouse = CargoCard.new()
	warehouse.area = "warehouse"
	_prepare_page.add_child(warehouse)
	warehouse.position = Vector2(42, 306)
	warehouse.staging_requested.connect(func(): staging_requested.emit())
	backpack = CargoCard.new()
	backpack.area = "bag"
	_prepare_page.add_child(backpack)
	backpack.position = Vector2(339, 306)

	research = ResearchTicket.new()
	research.permanent_research = true
	_prepare_page.add_child(research)
	research.position = Vector2(543, 185)
	for index: int in DOCK_ART.size():
		_create_dock_button(index)
	_prepare_start = _create_start(_prepare_page, true)
	resized.connect(_layout)
	refresh_locale()
	set_preparing(false)
	_layout()


func set_preparing(value: bool) -> void:
	preparing = value
	_title_page.visible = not value
	_prepare_page.visible = value
	_title.visible = not value
	_subtitle.visible = not value
	_desk.modulate.a = .4 if value else 1.0
	for i: int in _dock.size():
		_set_dock_panel(false, i)


func focus_primary() -> void:
	var primary := _prepare_start if preparing else _title_start
	if is_visible_in_tree() and primary.is_visible_in_tree():
		primary.grab_focus(true)


func update_title_action(caption: String) -> void:
	_title_start.accessibility_name = caption
	_title_start.tooltip_text = caption


func refresh_locale() -> void:
	var english := Text.locale() == Text.ENGLISH
	for button: StartButton in [_title_start, _prepare_start]:
		button.update_art(START_EN if english else START_ZH, button == _prepare_start)
		button.accessibility_name = Text.line("开始")
	_settings.text = "SETTING" if english else "设置"
	_guide.text = "GUIDE" if english else "指南"
	for i: int in _dock.size():
		var caption: String = DOCK_ENGLISH[i] if english else Text.line(DOCK_NAMES[i])
		_dock_labels[i].text = caption
		_dock[i].accessibility_name = caption
		_dock[i].tooltip_text = caption
	warehouse.refresh_locale()
	backpack.refresh_locale()


func _layout() -> void:
	var factor := minf(size.x / BOARD_SIZE.x, size.y / BOARD_SIZE.y)
	if factor <= 0.0:
		return
	_board.position = (size - BOARD_SIZE * factor) * .5
	_board.scale = Vector2.ONE * factor


func _layer(layer_name: String) -> Control:
	var layer := Control.new()
	layer.name = layer_name
	layer.size = BOARD_SIZE
	layer.mouse_filter = MOUSE_FILTER_IGNORE
	_board.add_child(layer)
	return layer


func _bar(bounds: Rect2) -> void:
	var bar := ColorRect.new()
	bar.mouse_filter = MOUSE_FILTER_IGNORE
	bar.color = BAR
	bar.position = bounds.position
	bar.size = bounds.size
	_prepare_page.add_child(bar)


func _art(parent: Control, texture: Texture2D, bounds: Rect2) -> TextureRect:
	var art := TextureRect.new()
	art.mouse_filter = MOUSE_FILTER_IGNORE
	art.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	art.texture = texture
	art.position = bounds.position
	art.size = bounds.size
	parent.add_child(art)
	return art


func _text_button(parent: Control, bounds: Rect2, action: Callable) -> Button:
	var button := Button.new()
	button.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	button.mouse_default_cursor_shape = CURSOR_POINTING_HAND
	button.alignment = HORIZONTAL_ALIGNMENT_LEFT
	var face := FontVariation.new()
	face.base_font = CABIN
	face.fallbacks = [UI._weighted_typeface(700)]
	face.variation_opentype = {"wght": 700}
	button.add_theme_font_override("font", face)
	button.add_theme_font_size_override("font_size", 48)
	button.add_theme_color_override("font_color", PAPER_INK)
	for key: String in ["font_hover_color", "font_focus_color", "font_pressed_color"]:
		button.add_theme_color_override(key, UI.FOCUS)
	_clear_button(button)
	button.position = bounds.position
	button.size = bounds.size
	parent.add_child(button)
	button.pressed.connect(action)
	return button


func _create_start(parent: Control, prepare: bool) -> StartButton:
	var button := StartButton.new()
	button.name = &"Deploy" if prepare else &"Start"
	_clear_button(button)
	parent.add_child(button)
	button.release_finished.connect(_finish_start.bind(prepare))
	return button


func _finish_start(prepare: bool) -> void:
	if not is_visible_in_tree() or preparing != prepare:
		return
	if prepare:
		preparation_started.emit()
	else:
		title_started.emit()


func _create_dock_button(index: int) -> void:
	var button := AnimatedButton.new()
	button.name = StringName("Dock" + str(index))
	button.toggle_mode = true
	_clear_button(button)
	button.position = Vector2(DOCK_POSITIONS[index], 703)
	button.size = Vector2(87, 86)
	_prepare_page.add_child(button)
	_art(button.art_layer, DOCK_ART[index], Rect2(-2, -1, 90, 91))
	var copy := Label.new()
	copy.position = Vector2(2, 59)
	copy.size = Vector2(83, 20)
	copy.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	copy.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	copy.mouse_filter = MOUSE_FILTER_IGNORE
	copy.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	copy.add_theme_font_override("font", CABIN)
	copy.add_theme_font_size_override("font_size", 12)
	copy.add_theme_color_override("font_color", Color("#46465e"))
	button.art_layer.add_child(copy)
	_dock.append(button)
	_dock_labels.append(copy)
	button.toggled.connect(_set_dock_panel.bind(index))
	match index:
		0: warehouse.close_requested.connect(_close_from_panel.bind(index))
		1: backpack.close_requested.connect(_close_from_panel.bind(index))
		2: research.closed.connect(_close_from_panel.bind(index))


func _dock_panel(index: int) -> Control:
	return [warehouse, backpack, research][index]


func _set_dock_panel(open: bool, index: int) -> void:
	_dock_panel(index).visible = open
	_dock[index].set_pressed_no_signal(open)


func _close_from_panel(index: int) -> void:
	_set_dock_panel(false, index)
	_dock[index].grab_focus()


func _clear_button(button: Button) -> void:
	var empty := StyleBoxEmpty.new()
	for state: String in ["normal", "hover", "pressed", "hover_pressed", "disabled", "focus"]:
		button.add_theme_stylebox_override(state, empty)


class AnimatedButton extends Button:
	signal release_finished

	var art_layer: Control
	var _motion: Tween
	var _held := false
	var _busy := false

	func _ready() -> void:
		mouse_default_cursor_shape = CURSOR_POINTING_HAND
		art_layer = Control.new()
		art_layer.mouse_filter = MOUSE_FILTER_IGNORE
		add_child(art_layer)
		art_layer.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		art_layer.resized.connect(_center_art)
		_center_art()
		mouse_entered.connect(_idle_motion)
		mouse_exited.connect(_idle_motion)
		focus_entered.connect(_idle_motion)
		focus_exited.connect(_idle_motion)
		button_down.connect(_press_down)
		button_up.connect(_press_up)
		pressed.connect(_play_release)
		visibility_changed.connect(_reset_when_hidden)

	func _center_art() -> void:
		art_layer.pivot_offset = art_layer.size * .5

	func _press_down() -> void:
		_held = true
		if not _busy:
			_animate(.92, .07)

	func _press_up() -> void:
		_held = false
		_idle_motion.call_deferred()

	func _idle_motion() -> void:
		if is_visible_in_tree() and not _busy and not _held:
			var rest_scale := 1.04 if has_focus(true) else 1.0
			_animate(1.08 if is_hovered() else rest_scale, .19)

	func _reset_when_hidden() -> void:
		if not is_visible_in_tree():
			if _motion:
				_motion.kill()
			_busy = false
			_held = false
			art_layer.scale = Vector2.ONE

	func _animate(amount: float, duration: float) -> void:
		if _motion:
			_motion.kill()
		_motion = create_tween().set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
		_motion.tween_property(art_layer, "scale", Vector2.ONE * amount, duration)

	func _play_release() -> void:
		if _busy:
			return
		_busy = true
		_animate(1.12, .14)
		_motion.tween_property(art_layer, "scale", Vector2.ONE, .10).set_trans(Tween.TRANS_QUAD)
		_motion.finished.connect(_finish_release)

	func _finish_release() -> void:
		_busy = false
		release_finished.emit()


class StartButton extends AnimatedButton:
	var _face: TextureRect
	var _shadow: TextureRect

	func _ready() -> void:
		super._ready()
		_face = TextureRect.new()
		_face.mouse_filter = MOUSE_FILTER_IGNORE
		_face.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		art_layer.add_child(_face)
		_shadow = TextureRect.new()
		_shadow.mouse_filter = MOUSE_FILTER_IGNORE
		_shadow.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		_shadow.position = Vector2(0, 4)
		_shadow.modulate = Color(0, 0, 0, .22)
		_shadow.show_behind_parent = true
		_face.add_child(_shadow)

	func update_art(texture: Texture2D, prepare: bool) -> void:
		var factor := .587 if prepare else 1.0
		size = texture.get_size() * factor
		position = Vector2(1411.0 - size.x, 635.0) if prepare else Vector2(44, 405)
		_face.texture = texture
		_face.size = size
		_shadow.texture = texture
		_shadow.size = size
