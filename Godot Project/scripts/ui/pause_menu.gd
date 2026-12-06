extends Control

const OfficeText := preload("res://scripts/ui/office_text.gd")
const UI := preload("res://scripts/ui/expedition_theme.gd")
const PHONE := preload("res://assets/ui/hud/pause-phone.png")
const CABIN := preload("res://assets/ui/fonts/Cabin.ttf")
const CONFIRM_PAPER := preload("res://assets/ui/hud/pause-confirm-paper.png")
const CONFIRM_NOISE := preload("res://assets/ui/hud/pause-confirm-noise.png")
const CONFIRM_TEXTURE := preload("res://assets/ui/hud/figma-paper-texture.gdshader")
const STAGE_SIZE := Vector2(1440, 810)
const STAGE_CONTENT := Vector2(830, 720)
const DANGER := Color("#ac4f63")
const CONFIRM_INK := Color("#46465e")
const CONFIRM_RECT := Rect2(583, 310, 293, 136)
const CONFIRM_PADDING := 16.0
const CONFIRM_ROW_WIDTH := 199.0
const NOTE_FONT_SIZE := 31
const NOTE_TEXT_LEFT := 26.0
const NOTE_TEXT_RIGHT := 12.0
# The second pair provides the authored paper without the Chinese lettering for localized labels.
const NOTE_ART := {
	"resume": [
		preload("res://assets/ui/hud/pause_notes/resume.png"),
		preload("res://assets/ui/hud/pause_notes/resume-hover.png"),
		preload("res://assets/ui/hud/pause_notes/resume-blank.png"),
		preload("res://assets/ui/hud/pause_notes/resume-hover-blank.png"),
	],
	"save": [
		preload("res://assets/ui/hud/pause_notes/save.png"),
		preload("res://assets/ui/hud/pause_notes/save-hover.png"),
		preload("res://assets/ui/hud/pause_notes/save-blank.png"),
		preload("res://assets/ui/hud/pause_notes/save-hover-blank.png"),
	],
	"help": [
		preload("res://assets/ui/hud/pause_notes/help.png"),
		preload("res://assets/ui/hud/pause_notes/help-hover.png"),
		preload("res://assets/ui/hud/pause_notes/help-blank.png"),
		preload("res://assets/ui/hud/pause_notes/help-hover-blank.png"),
	],
	"abandon": [
		preload("res://assets/ui/hud/pause_notes/abandon.png"),
		preload("res://assets/ui/hud/pause_notes/abandon-hover.png"),
		preload("res://assets/ui/hud/pause_notes/abandon-blank.png"),
		preload("res://assets/ui/hud/pause_notes/abandon-hover-blank.png"),
	],
	"language-zh": [
		preload("res://assets/ui/hud/pause_notes/language-zh.png"),
		preload("res://assets/ui/hud/pause_notes/language-zh-hover.png"),
	],
	"language-en": [
		preload("res://assets/ui/hud/pause_notes/language-en.png"),
		preload("res://assets/ui/hud/pause_notes/language-en-hover.png"),
	],
}

var continue_button: Button
var language_button: Button
var _hud: CanvasLayer
var _stage: Control
var _save_button: Button
var _help_button: Button
var _abandon_button: Button
var _save_error: Label
var _confirmation_layer: Control
var _confirmation_group: CanvasGroup
var _confirmation: Control
var _confirmation_paper: NinePatchRect
var _confirmation_text: Label
var _confirm_abandon: Button
var _confirm_cancel: Button
var _ui_scale := 1.0
var _keyboard_focus := false


func setup(hud: CanvasLayer) -> void:
	_hud = hud
	name = &"PausePhoneMenu"
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	var dim := ColorRect.new()
	dim.color = Color("#1d1d1df7")
	dim.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(dim)
	dim.set_anchors_and_offsets_preset(PRESET_FULL_RECT)

	_stage = Control.new()
	_stage.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_stage.size = STAGE_SIZE
	add_child(_stage)
	_stage.theme = _build_theme()

	var phone := TextureRect.new()
	phone.name = &"FlipPhone"
	phone.texture = PHONE
	phone.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	phone.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	phone.mouse_filter = Control.MOUSE_FILTER_IGNORE
	phone.position = Vector2(330, 86)
	phone.size = Vector2(368, 659)
	_stage.add_child(phone)

	continue_button = _note_button("继续", func(): _hud.host.perform("pause", {}))
	_save_button = _note_button("保存并返回主界面", _save_and_exit)
	language_button = _note_button("", _toggle_language)
	language_button.name = &"PauseLanguage"
	language_button.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	_help_button = _note_button("帮助", _hud._show_help)
	_help_button.name = &"PauseHelp"
	_abandon_button = _note_button("放弃", _hud.ask_abandon)
	_save_error = _hud.label(_stage, "", 20, UI.PAPER)
	_save_error.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_save_error.hide()
	_setup_confirmation()

	resized.connect(_layout)
	visibility_changed.connect(_update_on_open)
	refresh_locale()
	hide()


func set_ui_scale(ui_scale: float) -> void:
	_ui_scale = ui_scale
	_layout()


func refresh_locale() -> void:
	var english := OfficeText.locale() == OfficeText.ENGLISH
	language_button.text = "Language: English" if english else "语言：简体中文"
	_apply_note_art(continue_button, "resume", english)
	_apply_note_art(_save_button, "save", english)
	_apply_note_art(language_button, "language-en" if english else "language-zh")
	_apply_note_art(_help_button, "help", english)
	_apply_note_art(_abandon_button, "abandon", english)
	_layout()


func _toggle_language() -> void:
	var next := OfficeText.CHINESE if OfficeText.locale() == OfficeText.ENGLISH else OfficeText.ENGLISH
	_hud.host.set_player_locale(next)


func _update_on_open() -> void:
	if visible:
		_save_error.hide()
		refresh_locale()
	else:
		_close_confirmation(false)


func open_confirmation() -> void:
	_save_error.hide()
	_stage.focus_behavior_recursive = Control.FOCUS_BEHAVIOR_DISABLED
	_stage.mouse_behavior_recursive = Control.MOUSE_BEHAVIOR_DISABLED
	_confirmation_layer.show()
	_confirm_cancel.grab_focus()


func confirmation_open() -> bool:
	return _confirmation_layer.is_visible_in_tree()


func dismiss_confirmation() -> bool:
	if not confirmation_open():
		return false
	_close_confirmation(true)
	return true


func _close_confirmation(restore_focus: bool) -> void:
	_confirmation_layer.hide()
	_stage.focus_behavior_recursive = Control.FOCUS_BEHAVIOR_INHERITED
	_stage.mouse_behavior_recursive = Control.MOUSE_BEHAVIOR_INHERITED
	if restore_focus:
		_abandon_button.grab_focus()


func _setup_confirmation() -> void:
	_confirmation_layer = Control.new()
	_confirmation_layer.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(_confirmation_layer)
	_confirmation_layer.set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	_confirmation_layer.hide()

	_confirmation_group = CanvasGroup.new()
	var texture_effect := ShaderMaterial.new()
	texture_effect.shader = CONFIRM_TEXTURE
	texture_effect.set_shader_parameter("figma_noise", CONFIRM_NOISE)
	_confirmation_group.material = texture_effect
	_confirmation_layer.add_child(_confirmation_group)
	_confirmation = Control.new()
	_confirmation.name = &"AbandonConfirmation"
	_confirmation_group.add_child(_confirmation)

	# The 2x Figma export already contains the clipped watermark and drop shadow.
	_confirmation_paper = NinePatchRect.new()
	_confirmation_paper.texture = CONFIRM_PAPER
	_confirmation_paper.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_confirmation_paper.patch_margin_left = 208
	_confirmation_paper.patch_margin_right = 64
	_confirmation_paper.position = Vector2(-4, -1)
	_confirmation_paper.scale = Vector2.ONE * .5
	_confirmation.add_child(_confirmation_paper)

	var chinese_face := UI._weighted_typeface(700).duplicate() as FontVariation
	chinese_face.spacing_glyph = 1
	var face := FontVariation.new()
	face.base_font = CABIN
	face.fallbacks = [chinese_face]
	face.variation_opentype = {TextServerManager.get_primary_interface().name_to_tag("wght"): 700}
	face.spacing_glyph = 1
	var dialog_theme := Theme.new()
	dialog_theme.default_font = face
	dialog_theme.default_font_size = 18
	_confirmation.theme = dialog_theme

	_confirmation_text = _hud.locale_label(_confirmation, "结束本次行动？未带回的物品\n与本次研究将丢失。", 18, CONFIRM_INK)
	_confirmation_text.remove_meta(&"base_font_size")
	_confirmation_text.add_theme_font_size_override("font_size", 18)
	_confirmation_text.add_theme_constant_override("line_spacing", 0)
	_confirmation_text.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_confirmation_text.max_lines_visible = 2
	_confirmation_text.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_confirm_abandon = _confirmation_button("确认", DANGER, _confirm_and_abandon)
	_confirm_cancel = _confirmation_button("取消", CONFIRM_INK, dismiss_confirmation)
	for control: Button in [_confirm_abandon, _confirm_cancel]:
		var other := _confirm_cancel if control == _confirm_abandon else _confirm_abandon
		var path := control.get_path_to(other)
		control.focus_next = path
		control.focus_previous = path
		control.focus_neighbor_left = path
		control.focus_neighbor_right = path


func _confirmation_button(source: String, color: Color, action: Callable) -> Button:
	var control: Button = _hud._locale_button(_confirmation, source, action)
	control.remove_meta(&"base_font_size")
	control.focus_mode = Control.FOCUS_ALL
	control.custom_minimum_size = Vector2(58, 35)
	control.add_theme_font_size_override("font_size", 18)
	control.add_theme_stylebox_override("normal", UI.flat(color, Color.TRANSPARENT, 15, 10, 4))
	control.add_theme_stylebox_override("pressed", control.get_theme_stylebox("normal"))
	for state: String in ["hover", "hover_pressed"]:
		control.add_theme_stylebox_override(state, UI.flat(UI.PAPER_BLUE, Color.TRANSPARENT, 15, 10, 4))
	control.add_theme_stylebox_override("focus", StyleBoxEmpty.new())
	for state: String in ["font_color", "font_hover_color", "font_pressed_color", "font_focus_color", "font_hover_pressed_color"]:
		control.add_theme_color_override(state, UI.PAPER)
	_add_focus_marker(control)
	return control


func _confirm_and_abandon() -> void:
	if not confirmation_open():
		return
	_close_confirmation(true)
	_show_action_error(_hud.host.perform("abandon", {}))


func _note_button(source: String, action: Callable) -> Button:
	var note: Button = _hud.button(_stage, "", action)
	if not source.is_empty():
		_hud.bind_locale_text(note, &"text", func() -> String: return OfficeText.line(source))
	note.remove_meta(&"base_font_size")
	note.add_theme_stylebox_override("focus", StyleBoxEmpty.new())
	note.focus_mode = Control.FOCUS_ALL
	_add_focus_marker(note)
	return note


func _add_focus_marker(control: Button) -> void:
	control.draw.connect(func():
		if _keyboard_focus and control.has_focus():
			var at := Vector2(5, control.size.y * .49)
			control.draw_colored_polygon(PackedVector2Array([
				at + Vector2(-5, 0), at + Vector2(0, -5), at + Vector2(5, 0), at + Vector2(0, 5),
			]), UI.PAPER))


func _input(event: InputEvent) -> void:
	var previous := _keyboard_focus
	if event is InputEventMouse:
		_keyboard_focus = false
	elif event is InputEventKey and event.pressed:
		_keyboard_focus = true
	if visible and previous != _keyboard_focus:
		for control: Button in [continue_button, _save_button, language_button, _help_button, _abandon_button, _confirm_abandon, _confirm_cancel]:
			control.queue_redraw()


func _save_and_exit() -> void:
	_show_action_error(_hud.host.perform("save_exit", {}))


func _show_action_error(reply: Dictionary) -> void:
	if not reply.get("ok", false):
		_save_error.text = String(reply.get("message", ""))
		_save_error.visible = not _save_error.text.is_empty()


func _layout() -> void:
	if size.x <= 0.0 or size.y <= 0.0 or not is_instance_valid(_save_error):
		return
	var fit := minf(size.y / STAGE_SIZE.y, size.x / 1120.0)
	var content_fit := minf(size.x / STAGE_CONTENT.x, size.y / STAGE_CONTENT.y)
	var stage_fit := minf(fit * _ui_scale, content_fit)
	_stage.scale = Vector2.ONE * stage_fit
	_stage.position = (size - STAGE_SIZE * stage_fit) * .5

	# Positions and rotations are the five instance transforms on the Figma pause artboard.
	_place_note(continue_button, Vector2(638, 91.484), -10.0)
	_place_note(_save_button, Vector2(684, 230.330), -5.0)
	_place_note(language_button, Vector2(719, 356), 0.0)
	_place_note(_help_button, Vector2(723.757, 495), 5.0)
	_place_note(_abandon_button, Vector2(702.455, 630), 10.0)
	var right_edge := (STAGE_SIZE.x + size.x / stage_fit) * .5
	_save_error.position = Vector2(703.0, 746.0)
	_save_error.size.x = minf(470.0, right_edge - 735.0)
	_layout_confirmation(fit)


func _layout_confirmation(fit: float) -> void:
	var width := 345.0 if OfficeText.locale() == OfficeText.ENGLISH else CONFIRM_RECT.size.x
	_confirmation_text.position = Vector2.ONE * CONFIRM_PADDING
	_confirmation_text.size = Vector2(width - 2.0 * CONFIRM_PADDING, 54)
	var dialog_size := Vector2(width, CONFIRM_RECT.size.y)
	var zoom := fit * _ui_scale
	_confirmation.size = dialog_size
	_confirmation_paper.size = (dialog_size + Vector2(8, 9)) * 2.0
	_confirmation_group.scale = Vector2.ONE * zoom
	_confirmation_group.position = (size - STAGE_SIZE * fit) * .5 + CONFIRM_RECT.get_center() * fit - dialog_size * zoom * .5

	_confirm_abandon.reset_size()
	_confirm_cancel.reset_size()
	var row_left := (width - CONFIRM_ROW_WIDTH) * .5
	_confirm_abandon.position = Vector2(row_left, 85)
	_confirm_cancel.position = Vector2(width - row_left - _confirm_cancel.size.x, 85)


func _place_note(note: Button, at: Vector2, tilt: float) -> void:
	note.rotation_degrees = tilt
	note.position = at


func _build_theme() -> Theme:
	var local_theme := Theme.new()
	var text_face := FontVariation.new()
	text_face.base_font = CABIN
	text_face.fallbacks = [_hud.root.theme.default_font]
	text_face.spacing_glyph = 2
	local_theme.default_font = text_face
	return local_theme


func _apply_note_art(note: Button, option: String, localized: bool = false) -> void:
	var textures: Array = NOTE_ART[option]
	var face_index := 2 if localized else 0
	var texture: Texture2D = textures[face_index]
	var logical_size := texture.get_size() * .5 - Vector2(4, 5)
	var normal := _note_face(texture, logical_size)
	var hover := _note_face(textures[face_index + 1], logical_size)
	for state: String in ["normal", "pressed", "disabled"]:
		note.add_theme_stylebox_override(state, normal)
	for state: String in ["hover", "hover_pressed"]:
		note.add_theme_stylebox_override(state, hover)
	var ink := UI.PAPER if option == "abandon" else UI.PAPER_BLUE
	for state: String in ["font_color", "font_focus_color", "font_pressed_color", "font_disabled_color"]:
		note.add_theme_color_override(state, ink if localized else Color.TRANSPARENT)
	for state: String in ["font_hover_color", "font_hover_pressed_color"]:
		note.add_theme_color_override(state, UI.PAPER if localized else Color.TRANSPARENT)
	var font_size := NOTE_FONT_SIZE
	if localized:
		var font := note.get_theme_font("font")
		var width := font.get_string_size(note.text, HORIZONTAL_ALIGNMENT_LEFT, -1, NOTE_FONT_SIZE).x
		var available_width := logical_size.x - NOTE_TEXT_LEFT - NOTE_TEXT_RIGHT
		if width > available_width:
			font_size = floori(NOTE_FONT_SIZE * available_width / width)
	note.add_theme_font_size_override("font_size", font_size)
	note.custom_minimum_size = logical_size
	note.size = logical_size


func _note_face(texture: Texture2D, logical_size: Vector2) -> StyleBoxTexture:
	var paper := StyleBoxTexture.new()
	paper.texture = texture
	paper.set_expand_margin(SIDE_TOP, 1.0)
	paper.set_expand_margin(SIDE_RIGHT, 4.0)
	paper.set_expand_margin(SIDE_BOTTOM, texture.get_height() * .5 - logical_size.y - 1.0)
	paper.set_content_margin(SIDE_LEFT, NOTE_TEXT_LEFT)
	paper.set_content_margin(SIDE_RIGHT, NOTE_TEXT_RIGHT)
	paper.set_content_margin(SIDE_BOTTOM, 9.0)
	return paper
