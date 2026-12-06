extends Control

signal close_requested
signal drop_requested(data: Dictionary)

const OfficeText := preload("res://scripts/ui/office_text.gd")
const UI := preload("res://scripts/ui/expedition_theme.gd")
const CABIN := preload("res://assets/ui/fonts/Cabin.ttf")
const PAPER := preload("res://assets/ui/hud/backpack-card.png")
const CLOSE := preload("res://assets/ui/hud/backpack-card-close.png")
const TRASH := preload("res://assets/ui/hud/backpack-card-trash.png")
const MOUSE := preload("res://assets/ui/hud/backpack-card-mouse.png")
const CAPTIONS := ["移动单个道具", "旋转", "批量移动整叠"]

var _paper: NinePatchRect
var _close: Button
var _trash: TrashTarget
var _instructions: Control
var _captions: Array[Label] = []
var _rotation: Label


func _ready() -> void:
	name = &"FieldBackpack"
	mouse_filter = MOUSE_FILTER_STOP
	_paper = NinePatchRect.new()
	_paper.texture = PAPER
	_paper.mouse_filter = MOUSE_FILTER_IGNORE
	for side: Side in [SIDE_LEFT, SIDE_TOP, SIDE_RIGHT, SIDE_BOTTOM]:
		_paper.set_patch_margin(side, 52)
	add_child(_paper)

	_close = Button.new()
	_close.focus_mode = FOCUS_CLICK
	_close.mouse_default_cursor_shape = CURSOR_POINTING_HAND
	for state: String in ["normal", "hover", "pressed", "hover_pressed", "focus"]:
		_close.add_theme_stylebox_override(state, StyleBoxEmpty.new())
	add_child(_close)
	_close.pressed.connect(func(): close_requested.emit())
	var close_art := _image(_close, CLOSE)
	close_art.position = Vector2(-3, 0)
	close_art.size = Vector2(27, 28)
	_close.size = Vector2(24, 24)

	_trash = TrashTarget.new()
	_trash.texture = TRASH
	_trash.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_trash.size = Vector2(40, 44)
	_trash.mouse_filter = MOUSE_FILTER_STOP
	add_child(_trash)
	_trash.received.connect(func(data: Dictionary): drop_requested.emit(data))

	_instructions = Control.new()
	_instructions.mouse_filter = MOUSE_FILTER_IGNORE
	add_child(_instructions)
	var font := FontVariation.new()
	font.base_font = CABIN
	font.fallbacks = [UI._weighted_typeface(500)]
	font.variation_opentype = {TextServerManager.get_primary_interface().name_to_tag("wght"): 500}
	for row: int in 3:
		var mouse := _image(_instructions, MOUSE)
		mouse.position = Vector2(0, row * 17)
		mouse.size = Vector2(9, 15)
		_captions.append(_caption(font, Vector2(56, row * 17)))
	_rotation = _caption(font, Vector2(13, 17))
	_caption(font, Vector2(13, 34)).text = "+ Ctrl"
	hide()


func refresh_copy(rotation_key: String) -> void:
	for index: int in CAPTIONS.size():
		_captions[index].text = OfficeText.line(CAPTIONS[index])
	_rotation.text = "+ " + rotation_key
	_close.tooltip_text = OfficeText.line("关闭面板")
	_trash.tooltip_text = OfficeText.line("拖入物品放到地面")


func place_card(grid_extent: Vector2i, unit: float, anchor: Vector2, available: Vector2, left_inset := 32.0) -> float:
	var grid_size := Vector2(grid_extent) * 56.0 - Vector2(8, 8)
	var face := grid_size + Vector2(32, 83)
	unit = minf(unit, minf((anchor.x - left_inset) / (face.x + 12.0), (available.y - 32.0) / face.y))
	_paper.position = Vector2(-15, -9.5) * unit
	_paper.size = (face + Vector2(16, 19)) * 2.0
	_paper.scale = Vector2.ONE * (.5 * unit)
	_close.scale = Vector2.ONE * unit
	_close.position = Vector2(-8, -9) * unit
	_trash.scale = Vector2.ONE * unit
	_trash.position = Vector2(face.x - 56, face.y - 50) * unit
	_instructions.scale = Vector2.ONE * unit
	_instructions.position = Vector2(16, grid_size.y + 24) * unit
	size = face * unit
	position = Vector2(anchor.x - 7.0 * unit - size.x, clampf(anchor.y, 12.0, available.y - size.y - 12.0))
	return unit


func _caption(font: Font, point: Vector2) -> Label:
	var label := Label.new()
	label.mouse_filter = MOUSE_FILTER_IGNORE
	label.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	label.add_theme_font_override("font", font)
	label.add_theme_font_size_override("font_size", 10)
	label.add_theme_color_override("font_color", Color("#46465e"))
	label.position = point
	_instructions.add_child(label)
	return label


func _image(parent: Control, art: Texture2D) -> TextureRect:
	var picture := TextureRect.new()
	picture.mouse_filter = MOUSE_FILTER_IGNORE
	picture.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	picture.texture = art
	parent.add_child(picture)
	return picture


class TrashTarget extends TextureRect:
	signal received(data: Dictionary)

	func _has_point(point: Vector2) -> bool:
		return point.distance_to(Vector2(20, 20)) <= 20.0

	func _can_drop_data(_position: Vector2, data: Variant) -> bool:
		return data is Dictionary and data.get("type") == "estd-item" and data.get("area") == "bag"

	func _drop_data(_position: Vector2, data: Variant) -> void:
		received.emit(data)
