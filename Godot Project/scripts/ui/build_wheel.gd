extends Control

signal picked(kind: String)

const OfficeText := preload("res://scripts/ui/office_text.gd")
const OfficeSkin := preload("res://scripts/combat/office_structure_skin.gd")
const UI := preload("res://scripts/ui/expedition_theme.gd")
const KINDS := ["wall", "base", "tower"]
const SECTORS := [
	preload("res://assets/ui/hud/build-sector-left.png"),
	preload("res://assets/ui/hud/build-sector-base.png"),
	preload("res://assets/ui/hud/build-sector-right.png"),
]
const SYMBOLS := [
	preload("res://assets/ui/hud/build-wall-symbol.png"),
	preload("res://assets/ui/hud/build-base-symbol.png"),
	preload("res://assets/ui/hud/build-tower-symbol.png"),
]
const DISK := preload("res://assets/ui/hud/build-disk.png")
const CENTERS := [Vector2(-135, -105), Vector2(0, -174), Vector2(135, -105)]
const BADGES := [Vector2(49, -17), Vector2(46, 27), Vector2(27, 36)]
const SECTOR_WIDTHS := [144.0, 148.0, 144.0]
const CAP := Color("#d3c9c7")

var host: Node
var hovered := -1
var _scale := 1.0
var _origin := Vector2.ZERO
var _masks: Array[BitMap] = []
var _offers: Array[Dictionary] = []
var _labels: Array[Label] = []
var _name_label: Label
var _description: Label
var _budget: Label
var _hint: Label
var _return_focus: Control


func setup(game: Node) -> void:
	host = game
	mouse_filter = Control.MOUSE_FILTER_STOP
	focus_mode = Control.FOCUS_ALL
	visibility_changed.connect(_restore_focus)
	for texture: Texture2D in SECTORS:
		var mask := BitMap.new()
		mask.create_from_image_alpha(texture.get_image())
		_masks.append(mask)
		_labels.append(_label(UI.PAPER_BLUE))
	_name_label = _label(UI.PAPER)
	_description = _label(UI.PAPER)
	_budget = _label(UI.PAPER)
	_hint = _label(UI.PAPER)
	_hint.add_theme_color_override("font_outline_color", Color("#15151e"))
	_hint.add_theme_constant_override("outline_size", 4)
	resized.connect(layout)
	hide()


func open() -> void:
	if not visible:
		_return_focus = get_viewport().gui_get_focus_owner()
	hovered = -1
	show()
	grab_focus()
	refresh()
	layout()


func _restore_focus() -> void:
	if visible:
		return
	var previous := _return_focus
	_return_focus = null
	if is_instance_valid(previous) and previous.is_visible_in_tree() and previous.focus_mode != Control.FOCUS_NONE:
		previous.grab_focus()


func refresh() -> void:
	var live: Array[Dictionary] = []
	for kind: String in KINDS:
		live.append(host.construction_offer(kind))
	_offers = live
	_update_text()


func layout() -> void:
	if not visible:
		return
	_scale = minf(1.28 * float(host.hud.ui_scale), minf(size.x / 525.0, size.y / 510.0))
	_origin = Vector2(size.x * .5, size.y * .57)
	_place(_name_label, Vector2(-99, -76), Vector2(198, 37), 20)
	_place(_description, Vector2(-91, -35), Vector2(182, 92), 16)
	_place(_hint, Vector2(-160, 108), Vector2(320, 38), 16)
	_layout_budget()
	for index: int in KINDS.size():
		var magnification := 1.16 if index == hovered else 1.0
		var badge_position: Vector2 = CENTERS[index] + BADGES[index] * magnification - Vector2(21, 13)
		_place(_labels[index], badge_position, Vector2(42, 26), 16)
	queue_redraw()


func _label(tint: Color) -> Label:
	var result := Label.new()
	result.mouse_filter = Control.MOUSE_FILTER_IGNORE
	result.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	result.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	result.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	result.add_theme_color_override("font_color", tint)
	add_child(result)
	return result


func _place(node: Label, point: Vector2, bounds: Vector2, font_size: int) -> void:
	node.add_theme_font_size_override("font_size", roundi(font_size * _scale))
	node.position = _origin + point * _scale
	node.size = bounds * _scale


func _update_text() -> void:
	UI.update_text(_hint, OfficeText.line("建造模式 · %s 关闭轮盘") % host.action_caption(&"cancel_target"))
	for index: int in _offers.size():
		var count := int(_offers[index].count)
		UI.update_text(_labels[index], "×%d" % count if count > 0 else "0")
	if hovered < 0:
		UI.update_text(_name_label, OfficeText.line("选择建筑"))
		UI.update_text(_description, OfficeText.line("悬停查看库存和预算，点击进入放置预览。"))
		_budget.hide()
	else:
		var kind: String = KINDS[hovered]
		var name_text := OfficeText.line("摸鱼据点")
		if kind == "wall":
			name_text = OfficeText.line("办公室门" if host.uses_directional_doors() else "防御桌")
		elif kind == "tower":
			name_text = OfficeSkin.form_name("form.basic")
		UI.update_text(_name_label, name_text)
		UI.update_text(_description, OfficeSkin.building_description(kind, "form.basic").split("\n")[0])
		var offer: Dictionary = _offers[hovered]
		_budget.visible = offer.count == 0
		if _budget.visible:
			var missing: bool = offer.missing > 0
			var template := OfficeText.line("预算还差 %d" if missing else "需要 %d 预算")
			UI.update_text(_budget, template % (offer.missing if missing else offer.cost))
			_budget.add_theme_color_override("font_color", UI.PAPER if missing else UI.PAPER_BLUE)
			_layout_budget()
	queue_redraw()


func _layout_budget() -> void:
	var scaled_size := roundi(15.0 * _scale)
	var measured := get_theme_default_font().get_string_size(_budget.text, HORIZONTAL_ALIGNMENT_LEFT, -1, scaled_size).x
	var width := clampf(measured / _scale + 24.0, 96.0, 176.0)
	_place(_budget, Vector2(-width * .5, 47), Vector2(width, 29), 15)


func _rect(index: int, active: bool) -> Rect2:
	var texture: Texture2D = SECTORS[index]
	var bounds: Vector2 = texture.get_size() * (SECTOR_WIDTHS[index] / texture.get_width()) * _scale
	if active:
		bounds *= 1.16
	return Rect2(_origin + CENTERS[index] * _scale - bounds * .5, bounds)


func _contains_sector(index: int, point: Vector2, expanded: bool) -> bool:
	var rect := _rect(index, expanded)
	if not rect.has_point(point):
		return false
	var normalized := (point - rect.position) / rect.size
	return _masks[index].get_bitv(Vector2i(normalized * Vector2(_masks[index].get_size())))


func _sector_at(point: Vector2) -> int:
	if hovered >= 0 and _contains_sector(hovered, point, true):
		return hovered
	for index: int in KINDS.size():
		if _contains_sector(index, point, false) or _labels[index].get_rect().has_point(point):
			return index
	return -1


func _set_hover(index: int) -> void:
	if hovered != index:
		hovered = index
		layout()
		_update_text()


func _gui_input(event: InputEvent) -> void:
	if event is InputEventKey:
		if _keyboard_selection(event):
			accept_event()
		return
	if event is InputEventMouseMotion:
		_set_hover(_sector_at(event.position))
	elif event is InputEventMouseButton and event.pressed:
		if event.is_action_pressed(&"cancel_target"):
			hide()
		elif event.is_action_pressed(&"fire"):
			var index := _sector_at(event.position)
			_set_hover(index)
			if index >= 0:
				picked.emit(KINDS[index])
		accept_event()


func _unhandled_key_input(event: InputEvent) -> void:
	if _keyboard_selection(event):
		get_viewport().set_input_as_handled()


func _keyboard_selection(event: InputEvent) -> bool:
	if not visible or not event.is_pressed() or event.is_echo():
		return false
	if event.is_action_pressed(&"ui_left") or event.is_action_pressed(&"ui_right"):
		var direction := -1 if event.is_action_pressed(&"ui_left") else 1
		_set_hover(0 if hovered < 0 else posmod(hovered + direction, KINDS.size()))
	elif event.is_action_pressed(&"ui_accept") and hovered >= 0:
		picked.emit(KINDS[hovered])
	else:
		return false
	return true


func _draw() -> void:
	if _offers.is_empty():
		return
	draw_rect(Rect2(Vector2.ZERO, size), Color("#14141a76"))
	var disk_size := Vector2.ONE * 214.0 * _scale
	draw_circle(_origin, disk_size.x * .499, Color("#25262df5"), true, -1.0, true)
	draw_texture_rect(DISK, Rect2(_origin - disk_size * .5, disk_size), false)
	for index: int in KINDS.size():
		if index != hovered:
			_draw_sector(index, false)
	if hovered >= 0:
		_draw_sector(hovered, true)
	if _budget.visible:
		var background := UI.PAPER_RED if _offers[hovered].missing > 0 else CAP
		_draw_pill(_budget.get_rect(), background)


func _draw_sector(index: int, active: bool) -> void:
	var rect := _rect(index, active)
	draw_texture_rect(SECTORS[index], rect, false, UI.PAPER_BLUE if active else UI.PAPER)
	var texture: Texture2D = SYMBOLS[index]
	var icon_size := texture.get_size() / 3.0 * _scale * (1.16 if active else 1.0)
	draw_texture_rect(texture, Rect2(rect.get_center() - icon_size * .5, icon_size), false,
		UI.PAPER if active else UI.PAPER_BLUE)
	_draw_pill(_labels[index].get_rect(), CAP)


func _draw_pill(rect: Rect2, tint: Color) -> void:
	var radius := rect.size.y * .5
	draw_rect(rect.grow_individual(-radius, 0, -radius, 0), tint)
	draw_circle(rect.position + Vector2(radius, radius), radius, tint, true, -1.0, true)
	draw_circle(rect.end - Vector2(radius, radius), radius, tint, true, -1.0, true)
