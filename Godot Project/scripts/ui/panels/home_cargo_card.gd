extends Control

signal close_requested
signal staging_requested
signal discard_requested(id: String)
signal equipment_requested

const Text := preload("res://scripts/ui/office_text.gd")
const Controls := preload("res://scripts/core/control_bindings.gd")
const UI := preload("res://scripts/ui/expedition_theme.gd")
const CABIN := preload("res://assets/ui/fonts/Cabin.ttf")
const WAREHOUSE := preload("res://assets/ui/home/warehouse-card.png")
const WAREHOUSE_TAB := preload("res://assets/ui/home/warehouse-tab.png")
const BACKPACK := preload("res://assets/ui/home/backpack-card.png")
const BACKPACK_TAB := preload("res://assets/ui/home/backpack-tab.png")
const CLOSE := preload("res://assets/ui/hud/backpack-card-close.png")
const TRASH := preload("res://assets/ui/hud/backpack-card-trash.png")
const MOUSE := preload("res://assets/ui/hud/backpack-card-mouse.png")
const INK := Color("#46465e")
const CAPTIONS := ["移动单个道具", "旋转", "批量移动整叠"]

var area := "bag"
var _close: Button
var _staging: Button
var _trash: TrashTarget
var _instructions: Control
var _captions: Array[Label] = []
var _rotation: Label
var _equipment: Button
var _face := FontVariation.new()
var _staging_count := 0


func _ready() -> void:
	name = &"WarehouseCard" if area == "warehouse" else &"BackpackCard"
	mouse_filter = MOUSE_FILTER_STOP
	size = Vector2(248, 299)
	var warehouse := area == "warehouse"
	if warehouse:
		_texture(self, WAREHOUSE_TAB, Rect2(16, -45, 56, 61))
	else:
		_equipment = Button.new()
		_equipment.position = Vector2(28, -45)
		_equipment.size = Vector2(56, 45)
		_equipment.flat = true
		_equipment.mouse_default_cursor_shape = CURSOR_POINTING_HAND
		add_child(_equipment)
		_texture(_equipment, BACKPACK_TAB, Rect2(0, 0, 56, 61))
		_equipment.pressed.connect(func(): equipment_requested.emit())
	_texture(self, WAREHOUSE if warehouse else BACKPACK, Rect2(-7, -.5, 255.5, 308.5))
	_close = Button.new()
	_close.mouse_default_cursor_shape = CURSOR_POINTING_HAND
	_close.position = Vector2(227, -12 if warehouse else -9)
	_close.size = Vector2(28, 28)
	var empty := StyleBoxEmpty.new()
	for state: String in ["normal", "hover", "pressed", "hover_pressed", "disabled"]:
		_close.add_theme_stylebox_override(state, empty)
	add_child(_close)
	_texture(_close, CLOSE, Rect2(0, 0, 27, 28))
	_close.pressed.connect(func(): close_requested.emit())

	_face.base_font = CABIN
	_face.fallbacks = [UI._weighted_typeface(500)]
	_instructions = Control.new()
	_instructions.mouse_filter = MOUSE_FILTER_IGNORE
	_instructions.position = Vector2(16, 241)
	add_child(_instructions)
	for row: int in CAPTIONS.size():
		_texture(_instructions, MOUSE, Rect2(0, row * 16, 9, 15))
		_captions.append(_caption(Vector2(55, row * 16)))
	_rotation = _caption(Vector2(13, 16))
	_caption(Vector2(13, 32)).text = "+ Ctrl"

	_trash = TrashTarget.new()
	_trash.texture = TRASH
	_trash.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_trash.position = Vector2(192, 244)
	_trash.size = Vector2(40, 44)
	_trash.mouse_filter = MOUSE_FILTER_STOP if warehouse else MOUSE_FILTER_PASS
	add_child(_trash)
	_trash.accepts_items = warehouse
	_trash.received.connect(func(id: String): discard_requested.emit(id))
	if warehouse:
		_staging = Button.new()
		_staging.theme_type_variation = &"DeskButton"
		_staging.position = Vector2(16, 246)
		_staging.size = Vector2(160, 36)
		_staging.add_theme_font_override("font", _face)
		_staging.add_theme_font_size_override("font_size", 15)
		_staging.mouse_default_cursor_shape = CURSOR_POINTING_HAND
		add_child(_staging)
		_staging.pressed.connect(func(): staging_requested.emit())
		_staging.hide()
	refresh_locale()


func refresh_locale() -> void:
	for index: int in _captions.size():
		_captions[index].text = Text.line(CAPTIONS[index])
	_rotation.text = "+ " + Controls.caption(&"reload")
	_close.accessibility_name = Text.line("关闭面板")
	_close.tooltip_text = _close.accessibility_name
	_trash.tooltip_text = Text.line("拖入仓库物品进行处置" if area == "warehouse" else "先将物品存入仓库再处置")
	if _staging:
		_staging.text = Text.line("待整理 · %d 件") % _staging_count
	if _equipment:
		_equipment.tooltip_text = Text.line("装备槽")
		_equipment.accessibility_name = _equipment.tooltip_text


func set_staging(count: int) -> void:
	if not _staging:
		return
	_staging_count = count
	_staging.text = Text.line("待整理 · %d 件") % count
	_staging.visible = count > 0
	_instructions.visible = count == 0


func _caption(point: Vector2) -> Label:
	var label := Label.new()
	label.position = point
	label.mouse_filter = MOUSE_FILTER_IGNORE
	label.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	label.add_theme_font_override("font", _face)
	label.add_theme_font_size_override("font_size", 10)
	label.add_theme_color_override("font_color", INK)
	_instructions.add_child(label)
	return label


func _texture(parent: Control, art: Texture2D, bounds: Rect2) -> void:
	var picture := TextureRect.new()
	picture.texture = art
	picture.mouse_filter = MOUSE_FILTER_IGNORE
	picture.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	picture.position = bounds.position
	picture.size = bounds.size
	parent.add_child(picture)


class TrashTarget extends TextureRect:
	signal received(id: String)
	var accepts_items := false

	func _has_point(point: Vector2) -> bool:
		return point.distance_to(Vector2(20, 20)) <= 20.0

	func _can_drop_data(_point: Vector2, data: Variant) -> bool:
		return accepts_items and data is Dictionary and data.get("type") == "estd-item" and data.get("area") == "warehouse"

	func _drop_data(_point: Vector2, data: Variant) -> void:
		received.emit(String(data.id))
