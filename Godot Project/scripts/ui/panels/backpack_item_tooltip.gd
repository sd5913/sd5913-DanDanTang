extends Control

signal action_requested

const UI := preload("res://scripts/ui/expedition_theme.gd")
const CABIN := preload("res://assets/ui/fonts/Cabin.ttf")
const TAIL := preload("res://assets/ui/hud/item-tooltip-tail.svg")
const NOISE := preload("res://assets/ui/hud/item-tooltip-noise.png")
const TEXTURE_SHADER := preload("res://assets/ui/hud/figma-paper-texture.gdshader")
const PAPER := Color("#f1e7e6")
const SHADOW := Color("#c25050")
const WIDTH := 325.0
const TEXT_WIDTH := WIDTH - 28.0
const TAIL_HEIGHT := 19.0

var _group: CanvasGroup
var _paper: Paper
var _heading: Label
var _body: Label
var _action: Button


func _ready() -> void:
	name = &"BackpackItemTooltip"
	mouse_filter = Control.MOUSE_FILTER_STOP
	_group = CanvasGroup.new()
	var texture_effect := ShaderMaterial.new()
	texture_effect.shader = TEXTURE_SHADER
	texture_effect.set_shader_parameter("figma_noise", NOISE)
	texture_effect.set_shader_parameter("design_origin", Vector2(4, .8))
	texture_effect.set_shader_parameter("texture_radius", .8)
	_group.material = texture_effect
	add_child(_group)
	_paper = Paper.new()
	_group.add_child(_paper)
	var medium := _typeface(500)
	_heading = _label(_typeface(700), 18)
	_body = _label(medium, 14)

	_action = Button.new()
	_action.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	_action.add_theme_font_override("font", medium)
	_action.add_theme_font_size_override("font_size", 14)
	_action.custom_minimum_size = Vector2(44, 29)
	var active := UI.flat(Color("#ebc866"), Color.TRANSPARENT, 20, 7, 4)
	_action.add_theme_stylebox_override("normal", UI.flat(UI.PAPER_BLUE, Color.TRANSPARENT, 20, 7, 4))
	_action.add_theme_stylebox_override("disabled", UI.flat(Color("#7474a6"), Color.TRANSPARENT, 20, 7, 4))
	for state: String in ["hover", "pressed", "hover_pressed"]:
		_action.add_theme_stylebox_override(state, active)
	for state: String in ["font_color", "font_focus_color", "font_disabled_color"]:
		_action.add_theme_color_override(state, UI.PAPER)
	for state: String in ["font_hover_color", "font_pressed_color", "font_hover_pressed_color"]:
		_action.add_theme_color_override(state, UI.PAPER_BLUE)
	_group.add_child(_action)
	_action.pressed.connect(func(): action_requested.emit())
	hide()


func show_item(heading: String, body: String, action_label: String, unavailable: bool, ui_scale: float, available: Vector2) -> void:
	_heading.text = heading
	_heading.visible = not heading.is_empty()
	_heading.size = Vector2(TEXT_WIDTH, 0)
	_heading.position = Vector2(14, 12)
	_body.text = body
	_body.size = Vector2(TEXT_WIDTH, 0)
	_body.position = Vector2(14, 12.0 + (_heading.size.y + 2.0 if _heading.visible else 0.0))
	var paper_height := _body.position.y + _body.size.y + 12.0
	_action.visible = not action_label.is_empty()
	_action.disabled = unavailable
	_action.text = action_label
	_action.reset_size()
	_action.position = Vector2(WIDTH - 21.0 - _action.size.x, paper_height - 12.0)
	_paper.height = paper_height
	_paper.action_rect = _action.get_rect() if _action.visible else Rect2()
	_paper.queue_redraw()
	var design_size := Vector2(WIDTH, paper_height + TAIL_HEIGHT)
	var fit := minf(ui_scale, minf(available.x / design_size.x, available.y / design_size.y))
	_group.scale = Vector2.ONE * fit
	size = design_size * fit
	show()


func _label(face: Font, font_size: int) -> Label:
	var text := Label.new()
	text.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	text.mouse_filter = Control.MOUSE_FILTER_IGNORE
	text.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	text.add_theme_font_override("font", face)
	text.add_theme_color_override("font_color", UI.PAPER_BLUE)
	text.add_theme_font_size_override("font_size", font_size)
	text.add_theme_constant_override("line_spacing", 0)
	_group.add_child(text)
	text.size.x = TEXT_WIDTH
	return text


func _typeface(weight: int) -> Font:
	var chinese := UI._weighted_typeface(weight).duplicate() as FontVariation
	chinese.spacing_glyph = 1
	var face := FontVariation.new()
	face.base_font = CABIN
	face.fallbacks = [chinese]
	face.spacing_glyph = 1
	face.variation_opentype = {TextServerManager.get_primary_interface().name_to_tag("wght"): weight}
	return face


class Paper extends Node2D:
	const SHADOW_OFFSET := Vector2(-4, 4)
	var height := 0.0
	var action_rect := Rect2()
	var action_shadow := UI.flat(SHADOW, Color.TRANSPARENT, 20, 0, 0)

	func _draw() -> void:
		_draw_paper(SHADOW_OFFSET, SHADOW)
		if action_rect.has_area():
			draw_style_box(action_shadow, Rect2(action_rect.position + SHADOW_OFFSET, action_rect.size))
		_draw_paper(Vector2.ZERO, PAPER)

	func _draw_paper(offset: Vector2, color: Color) -> void:
		draw_rect(Rect2(offset, Vector2(WIDTH, height)), color)
		var tail_rect := Rect2(offset + Vector2(WIDTH - 24, height - 1), Vector2(24, 20))
		var tint := Color(color.r / PAPER.r, color.g / PAPER.g, color.b / PAPER.b)
		draw_texture_rect(TAIL, tail_rect, false, tint)
