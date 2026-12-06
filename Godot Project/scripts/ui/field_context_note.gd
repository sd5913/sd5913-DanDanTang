extends Control

const UI := preload("res://scripts/ui/expedition_theme.gd")
const CABIN := preload("res://assets/ui/fonts/Cabin.ttf")
const PAPER := preload("res://assets/ui/hud/context-note.png")
const FUNDS_PAPER := preload("res://assets/ui/hud/funds-note.png")
const ALERT_PAPER := preload("res://assets/ui/hud/alert-note.png")
const FEEDBACK_PAPER := preload("res://assets/ui/hud/feedback-note.png")
const PAD_RIGHT := 19.0
const PAD_VERTICAL := 4.0

enum Kind { CONTEXT, FUNDS, ALERT, FEEDBACK }

var kind := Kind.CONTEXT
var text := ""
var _paper: NinePatchRect
var _text_layer: Node2D
var _paragraph := TextParagraph.new()
var _face := FontVariation.new()
var _anchor := Vector2.ZERO
var _max_width := 158.0
var _font_size := 14
var _minimum_size := Vector2(158, 29)
var _art_scale := 3.0
var _pad_left := 19.0


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_STOP if kind in [Kind.CONTEXT, Kind.ALERT] else Control.MOUSE_FILTER_IGNORE
	var texture := PAPER
	var paper_top := -9.0
	var patches := Vector4(28, 19, 28, 16)
	match kind:
		Kind.FUNDS, Kind.FEEDBACK:
			var funds := kind == Kind.FUNDS
			name = &"FundsFeedback" if funds else &"OperationFeedback"
			texture = FUNDS_PAPER if funds else FEEDBACK_PAPER
			_minimum_size = Vector2(124 if funds else 146, 23)
			_art_scale = 3.0 if funds else 2.0
			_font_size = 10
			paper_top = -8.0
			patches = Vector4(28, 17, 28, 14)
		Kind.ALERT:
			name = &"CombatAlert"
			texture = ALERT_PAPER
			_minimum_size = Vector2(219, 29)
			_art_scale = 2.0
			_pad_left = 49.0
			# Keep the warning badge and both pieces of tape outside the stretch region.
			patches = Vector4(44, 34, 28, 5)
		_:
			name = &"FieldContextNote"
	_paper = NinePatchRect.new()
	_paper.texture = texture
	_paper.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_paper.position = Vector2(-1, paper_top)
	_paper.scale = Vector2.ONE / _art_scale
	_paper.patch_margin_left = roundi(patches.x * _art_scale)
	_paper.patch_margin_top = roundi(patches.y * _art_scale)
	_paper.patch_margin_right = roundi(patches.z * _art_scale)
	_paper.patch_margin_bottom = roundi(patches.w * _art_scale)
	_max_width = _minimum_size.x
	add_child(_paper)

	_face.base_font = CABIN
	_face.fallbacks = [UI._weighted_typeface(500)]
	_face.variation_opentype = {"wght": 500}
	_face.spacing_glyph = 1
	_paragraph.alignment = HORIZONTAL_ALIGNMENT_CENTER
	_paragraph.break_flags = TextServer.BREAK_MANDATORY | TextServer.BREAK_WORD_BOUND | TextServer.BREAK_ADAPTIVE
	_text_layer = Node2D.new()
	_text_layer.draw.connect(_draw_text)
	add_child(_text_layer)
	hide()


func layout(anchor: Vector2, unit: float, available_width: float) -> void:
	if unit <= 0.0:
		return
	_anchor = anchor
	var caps := float(_paper.patch_margin_left + _paper.patch_margin_right) / _art_scale
	_max_width = maxf(available_width / unit, maxf(caps, _pad_left + PAD_RIGHT) + 1.0)
	scale = Vector2.ONE * unit
	if not text.is_empty():
		_fit_text()


func present(words: String) -> void:
	if text != words or not visible:
		text = words
		if not words.is_empty():
			_fit_text()
	visible = not words.is_empty()


func _fit_text() -> void:
	var line_width := 0.0
	for line: String in text.split("\n"):
		line_width = maxf(line_width, _face.get_string_size(line, HORIZONTAL_ALIGNMENT_LEFT, -1, _font_size).x)
	var padding := _pad_left + PAD_RIGHT
	var width := minf(_max_width, maxf(_minimum_size.x, ceilf(line_width) + padding))
	_paragraph.clear()
	_paragraph.width = width - padding
	_paragraph.add_string(text, _face, _font_size)
	var text_height := _paragraph.get_size().y
	size = Vector2(width, maxf(_minimum_size.y, text_height + PAD_VERTICAL * 2.0))
	_paper.size = _paper.texture.get_size() + (size - _minimum_size) * _art_scale
	var anchor_offset := Vector2(0.0 if kind == Kind.FUNDS else size.x * .5, size.y if kind == Kind.CONTEXT else 0.0)
	position = _anchor - anchor_offset * scale
	_text_layer.queue_redraw()


func _draw_text() -> void:
	var start := Vector2(_pad_left, (size.y - _paragraph.get_size().y) * .5)
	_paragraph.draw(_text_layer.get_canvas_item(), start, Color("#46465e"))
