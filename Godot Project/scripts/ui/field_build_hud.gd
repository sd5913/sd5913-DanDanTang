extends Control

const OfficeText := preload("res://scripts/ui/office_text.gd")
const UI := preload("res://scripts/ui/expedition_theme.gd")
const CABIN := preload("res://assets/ui/fonts/Cabin.ttf")
const BADGE := preload("res://assets/ui/hud/construction/mode.png")
const BADGE_BLANK := preload("res://assets/ui/hud/construction/mode-blank.png")
const OPEN_MENU := preload("res://assets/ui/hud/construction/hint-menu.png")
const CANCEL := preload("res://assets/ui/hud/construction/hint-cancel.png")
const ROTATE := preload("res://assets/ui/hud/construction/hint-rotate.png")
const REMOVE := preload("res://assets/ui/hud/construction/hint-remove.png")
const ART_SCALE := 2.0
const CAP_REGION := Rect2(5, 0, 37, 35)

var _font := FontVariation.new()
var _board_scale := 1.0
var _unit := 1.0
var _hint_unit := 1.0
var _hint_top := 0.0
var _open_menu := true
var _actions_visible := true
var _tools_visible := true
var _english := false


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_font.base_font = CABIN
	_font.variation_opentype = {"wght": 700}
	_font.spacing_glyph = 2
	resized.connect(queue_redraw)
	hide()


func layout(board_scale: float, unit: float, controls_bottom: float) -> void:
	_board_scale = board_scale
	_unit = unit
	var first_clear_row := controls_bottom + 10.0 * board_scale
	var available_height := size.y - 15.0 * board_scale - first_clear_row
	_hint_unit = minf(unit, maxf(available_height, 0.0) / 139.0)
	_hint_top = maxf(first_clear_row, size.y - 67.0 * board_scale - 136.0 * _hint_unit)
	queue_redraw()


func present(active: bool, open_menu: bool, show_actions: bool, show_tools: bool) -> void:
	visible = active
	var english := OfficeText.locale() == OfficeText.ENGLISH
	if _open_menu != open_menu or _actions_visible != show_actions or _tools_visible != show_tools or _english != english:
		_open_menu = open_menu
		_actions_visible = show_actions
		_tools_visible = show_tools
		_english = english
		queue_redraw()


func _draw() -> void:
	var center_x := size.x * .5 + 9.5 * _unit
	var badge := Vector2(center_x - 83.5 * _unit, size.y - 37.0 * _board_scale - 46.0 * _unit)
	var art := BADGE_BLANK if _english else BADGE
	draw_texture_rect(art, Rect2(badge - Vector2.ONE * _unit, art.get_size() * (_unit / ART_SCALE)), false)
	if _english:
		var point := badge + Vector2(51, 23) * _unit
		var font_size := maxi(1, roundi(19.0 * _unit))
		_draw_caption(OfficeText.line("建造模式"), point, font_size, Color("#32333a"))
	if not _actions_visible or _hint_unit <= 0.0:
		return
	var right := size.x - 31.0 * _board_scale
	_draw_hint(OPEN_MENU if _open_menu else CANCEL, OfficeText.line("打开建造菜单" if _open_menu else "取消"), right, _hint_top)
	if _tools_visible:
		_draw_hint(ROTATE, OfficeText.line("旋转"), right, _hint_top + 52.0 * _hint_unit)
		_draw_hint(REMOVE, OfficeText.line("拆除"), right, _hint_top + 104.0 * _hint_unit, UI.PAPER_RED)


func _draw_hint(art: Texture2D, caption: String, right: float, top: float, ink := UI.PAPER) -> void:
	var art_size := art.get_size() * (_hint_unit / ART_SCALE)
	if not _english:
		draw_texture_rect(art, Rect2(right - art_size.x, top - _hint_unit, art_size.x, art_size.y), false)
		return
	var font_size := maxi(1, roundi(24.0 * _hint_unit))
	var width := _font.get_string_size(caption, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x
	var text_position := Vector2(right - 8.0 * _hint_unit - width, top + 16.0 * _hint_unit)
	var cap_position := Vector2(text_position.x - 56.0 * _hint_unit, top - _hint_unit)
	draw_texture_rect_region(art, Rect2(cap_position, CAP_REGION.size * _hint_unit),
		Rect2(CAP_REGION.position * ART_SCALE, CAP_REGION.size * ART_SCALE))
	_draw_caption(caption, text_position, font_size, ink)


func _draw_caption(caption: String, center: Vector2, font_size: int, ink: Color) -> void:
	var baseline := center + Vector2(0, (_font.get_ascent(font_size) - _font.get_descent(font_size)) * .5)
	draw_string(_font, baseline, caption, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size, ink)
