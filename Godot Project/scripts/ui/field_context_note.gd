extends Control

const UI := preload("res://scripts/ui/expedition_theme.gd")
const CABIN := preload("res://assets/ui/fonts/Cabin.ttf")
const PAPER := preload("res://assets/ui/hud/context-note.png")
const FUNDS_PAPER := preload("res://assets/ui/hud/funds-note.png")
const ART_SCALE := 3.0
const PADDING := Vector2(19, 4)

var funds_receipt := false
var text := ""
var _paper: NinePatchRect
var _text_layer: Node2D
var _paragraph := TextParagraph.new()
var _face := FontVariation.new()
var _anchor := Vector2.ZERO
var _max_width := 158.0
var _font_size := 14
var _minimum_size := Vector2(158, 29)


func _ready() -> void:
	name = &"FundsFeedback" if funds_receipt else &"FieldContextNote"
	mouse_filter = Control.MOUSE_FILTER_IGNORE if funds_receipt else Control.MOUSE_FILTER_STOP
	if funds_receipt:
		_minimum_size = Vector2(124, 23)
		_font_size = 10

	_paper = NinePatchRect.new()
	_paper.texture = FUNDS_PAPER if funds_receipt else PAPER
	_paper.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_paper.position = Vector2(-1, -8 if funds_receipt else -9)
	_paper.scale = Vector2.ONE / ART_SCALE
	# Preserve the tape, rounded ends, and red shadow when the text changes size.
	_paper.patch_margin_left = 28 * int(ART_SCALE)
	_paper.patch_margin_right = 28 * int(ART_SCALE)
	_paper.patch_margin_top = (17 if funds_receipt else 19) * int(ART_SCALE)
	_paper.patch_margin_bottom = (14 if funds_receipt else 16) * int(ART_SCALE)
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
	_max_width = maxf(available_width / unit, PADDING.x * 2.0 + 1.0)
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
	var width := minf(_max_width, maxf(_minimum_size.x, ceilf(line_width) + PADDING.x * 2.0))
	_paragraph.clear()
	_paragraph.width = width - PADDING.x * 2.0
	_paragraph.add_string(text, _face, _font_size)
	var text_height := _paragraph.get_size().y
	size = Vector2(width, maxf(_minimum_size.y, text_height + PADDING.y * 2.0))
	_paper.size = _paper.texture.get_size() + (size - _minimum_size) * ART_SCALE
	position = _anchor if funds_receipt else _anchor - Vector2(size.x * .5, size.y) * scale
	_text_layer.queue_redraw()


func _draw_text() -> void:
	var start := Vector2(PADDING.x, (size.y - _paragraph.get_size().y) * .5)
	_paragraph.draw(_text_layer.get_canvas_item(), start, Color("#46465e"))
