extends Control

const FILL := preload("res://assets/ui/hud/health_bar/fill.png")
const SHADOW := preload("res://assets/ui/hud/health_bar/shadow.png")
const HEART := preload("res://assets/ui/hud/health_bar/heart.png")
const LEFT_OUTLINE := preload("res://assets/ui/hud/health_bar/outline-left.png")
const RIGHT_OUTLINE := preload("res://assets/ui/hud/health_bar/outline-right.png")
const PAPER_OUTLINE := preload("res://assets/ui/hud/health_bar/outline-paper.png")
const CABIN := preload("res://assets/ui/fonts/Cabin.ttf")
const TEXTURE_EFFECT := preload("res://assets/ui/hud/figma-paper-texture.gdshader")
const PAPER_NOISE := preload("res://assets/ui/hud/coin-noise.png")
const HEALTH := Color("#ac4f63")
const PAPER := Color("#f1e7e6")
const BOARD_WIDTH := 304.0
const FILL_RECT := Rect2(14.2, 22.2, 278.6, 27.6)
const HEART_RECT := Rect2(14.2, 22.2, 33.8, 27.6)
const LEFT_OUTLINE_RECT := Rect2(-1.25, 8.76, 20.0, 36.58)
const RIGHT_OUTLINE_RECT := Rect2(92.0, 9.43, 186.0, 27.57)
const PAPER_OUTLINE_RECT := Rect2(248.24, 30.30, 57.50, 27.70)
const AMOUNT_ORIGIN := Vector2(25.0, -12.0)
const AMOUNT_FONT_SIZE := 24
const AMOUNT_LINE_HEIGHT := 36.0

var fraction := 1.0
var _amount: Label
var _amount_group: CanvasGroup


func _ready() -> void:
	var face := FontVariation.new()
	face.base_font = CABIN
	face.variation_opentype = {"wght": 500}
	face.spacing_glyph = roundi(AMOUNT_FONT_SIZE * .08)

	_amount_group = CanvasGroup.new()
	var effect := ShaderMaterial.new()
	effect.shader = TEXTURE_EFFECT
	effect.set_shader_parameter("figma_noise", PAPER_NOISE)
	effect.set_shader_parameter("texture_radius", .8)
	_amount_group.material = effect
	add_child(_amount_group)

	_amount = Label.new()
	_amount.name = &"HealthAmount"
	_amount.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_amount.position = AMOUNT_ORIGIN
	_amount.size.y = AMOUNT_LINE_HEIGHT
	_amount.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_amount.add_theme_font_override("font", face)
	_amount.add_theme_font_size_override("font_size", AMOUNT_FONT_SIZE)
	_amount.add_theme_color_override("font_color", PAPER)
	_amount_group.add_child(_amount)
	resized.connect(_scale_amount)
	_scale_amount()


func _scale_amount() -> void:
	_amount_group.scale = Vector2.ONE * (size.x / BOARD_WIDTH)


func set_health(current: float, maximum: float) -> void:
	var remaining := clampf(current / maximum, 0.0, 1.0) if maximum > 0.0 else 0.0
	var current_text := String.num(maxf(current, 0.0), 2).trim_suffix(".0")
	var maximum_text := String.num(maxf(maximum, 0.0), 2).trim_suffix(".0")
	var caption := "%s / %s" % [current_text, maximum_text]
	if _amount.text != caption or not is_equal_approx(remaining, fraction):
		fraction = remaining
		_amount.text = caption
		queue_redraw()


func _draw() -> void:
	if size.x <= 0.0:
		return
	var unit := size.x / BOARD_WIDTH
	var font := _amount.get_theme_font("font")
	var amount_end := AMOUNT_ORIGIN.x + font.get_string_size(_amount.text, HORIZONTAL_ALIGNMENT_LEFT, -1, AMOUNT_FONT_SIZE).x
	var outline_start := clampf((amount_end + 5.0 - RIGHT_OUTLINE_RECT.position.x) / RIGHT_OUTLINE_RECT.size.x, 0.0, 1.0)
	draw_texture_rect(SHADOW, Rect2(Vector2(11.0, 22.2) * unit, SHADOW.get_size() * (.5 * unit)), false)
	_draw_span(LEFT_OUTLINE, LEFT_OUTLINE_RECT, 0.0, 1.0, unit)
	_draw_span(RIGHT_OUTLINE, RIGHT_OUTLINE_RECT, outline_start, 1.0, unit)
	_draw_span(PAPER_OUTLINE, PAPER_OUTLINE_RECT, 0.0, 1.0, unit)
	_draw_span(FILL, FILL_RECT, 0.0, fraction, unit, HEALTH)
	_draw_span(FILL, FILL_RECT, fraction, 1.0, unit, PAPER)
	var heart_fill := minf(fraction * FILL_RECT.size.x / HEART_RECT.size.x, 1.0)
	_draw_span(HEART, HEART_RECT, 0.0, heart_fill, unit)


func _draw_span(art: Texture2D, design: Rect2, left: float, right: float, unit: float, tint := Color.WHITE) -> void:
	var span := right - left
	if span <= 0.0:
		return
	var source_size := art.get_size()
	var source := Rect2(left * source_size.x, 0.0, span * source_size.x, source_size.y)
	var dest := Rect2(design.position + Vector2(left * design.size.x, 0.0),
		Vector2(span * design.size.x, design.size.y))
	draw_texture_rect_region(art, Rect2(dest.position * unit, dest.size * unit), source, tint)
