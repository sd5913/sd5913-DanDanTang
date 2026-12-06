extends TextureButton

const ICON_SIDE := 48.0
const KEY_HEIGHT := 24.0
const KEY_FONT_SIZE := 18.0
const KEY_INK := Color("#4f4fac")

var _art: Texture2D
var _hover_art: Texture2D
var _key_paper: Texture2D
var _key_font: Font
var _key_text := ""
var _key_offset := Vector2.ZERO
var _key_width := 24.0
var _art_bleed := 0.0
var _figma_art_offset := Vector2.INF
var _art_frame := Rect2(0.0, 0.0, ICON_SIDE, ICON_SIDE)
var _diamond_hit_area := false
var _unit := 1.0


func setup(key_paper: Texture2D, key_font: Font, key: String, key_offset: Vector2,
		key_width: float, art_bleed: float) -> void:
	_key_paper = key_paper
	_key_font = key_font
	_key_offset = key_offset
	_key_width = key_width
	_art_bleed = art_bleed
	# Tab is a game shortcut, so field buttons keep the existing click focus.
	focus_mode = Control.FOCUS_CLICK
	mouse_entered.connect(queue_redraw)
	mouse_exited.connect(queue_redraw)
	set_shortcut_caption(key)


func set_shortcut_caption(key: String) -> void:
	var caption := key.to_upper()
	if caption == _key_text:
		return
	_key_text = caption
	_update_button_size()
	queue_redraw()


func set_hud_scale(unit: float) -> void:
	if is_equal_approx(unit, _unit):
		return
	_unit = unit
	_update_button_size()
	queue_redraw()


func set_art(normal: Texture2D, hover: Texture2D) -> void:
	if _art == normal and _hover_art == hover:
		return
	_art = normal
	_hover_art = hover
	queue_redraw()


func set_art_frame(frame: Rect2, diamond_hit_area: bool) -> void:
	_art_frame = frame
	_diamond_hit_area = diamond_hit_area
	_update_button_size()
	queue_redraw()


func set_figma_art_offset(offset: Vector2) -> void:
	_figma_art_offset = offset
	queue_redraw()


func _update_button_size() -> void:
	var key := _key_rect()
	custom_minimum_size = (_art_frame.end * _unit).max(key.end)


func _has_point(point: Vector2) -> bool:
	if _key_rect().has_point(point):
		return true
	var icon := Rect2(_art_frame.position * _unit, _art_frame.size * _unit)
	if not _diamond_hit_area:
		return icon.has_point(point)
	var distance := ((point - icon.get_center()) / (icon.size * .5)).abs()
	return distance.x + distance.y <= 1.0


func _key_rect() -> Rect2:
	var width := _key_width * _unit
	if _key_font != null:
		var font_size := maxi(1, roundi(KEY_FONT_SIZE * _unit))
		width = maxf(width, _key_font.get_string_size(_key_text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x + 10.0 * _unit)
	return Rect2(_key_offset * _unit, Vector2(width, KEY_HEIGHT * _unit))


func _draw() -> void:
	var art := _hover_art if is_hovered() else _art
	if art != null:
		var icon := Rect2(_art_frame.position * _unit, _art_frame.size * _unit)
		var art_bounds := Rect2(icon.position + _figma_art_offset * _unit, art.get_size() * (.5 * _unit)) \
			if _figma_art_offset.is_finite() else icon.grow(_art_bleed * _unit)
		draw_texture_rect(art, art_bounds, false)
	if _key_paper == null:
		return
	var key := _key_rect()
	var key_art := Rect2(key.position - Vector2(2, 1) * _unit, key.size + Vector2(3, 3) * _unit)
	draw_texture_rect(_key_paper, key_art, false)
	var font_size := maxi(1, roundi(KEY_FONT_SIZE * _unit))
	var baseline := key.get_center().y + (_key_font.get_ascent(font_size) - _key_font.get_descent(font_size)) * .5
	draw_string(_key_font, Vector2(key.position.x, baseline), _key_text,
		HORIZONTAL_ALIGNMENT_CENTER, key.size.x, font_size, KEY_INK)
