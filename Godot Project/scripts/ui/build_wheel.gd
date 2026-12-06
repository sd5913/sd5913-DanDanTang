extends Control

signal picked(kind: String)

const OfficeText := preload("res://scripts/ui/office_text.gd")
const OfficeSkin := preload("res://scripts/combat/office_structure_skin.gd")
const UI := preload("res://scripts/ui/expedition_theme.gd")
const KINDS := ["wall", "base", "tower"]
const SECTORS := [
	[preload("res://assets/ui/hud/construction/wall.png"), preload("res://assets/ui/hud/construction/wall-hover.png")],
	[preload("res://assets/ui/hud/construction/base.png"), preload("res://assets/ui/hud/construction/base-hover.png")],
	[preload("res://assets/ui/hud/construction/tower.png"), preload("res://assets/ui/hud/construction/tower-hover.png")],
]
const DISK := preload("res://assets/ui/hud/construction/disk.png")
const BUDGET_COST := preload("res://assets/ui/hud/construction/budget-cost.png")
const BUDGET_SHORT := preload("res://assets/ui/hud/construction/budget-short.png")
const SECTOR_ORIGINS := [Vector2(-226, -200), Vector2(-96, -258), Vector2(34, -200)]
const COUNT_ORIGINS := [
	[Vector2(136.37, 72.51), Vector2(136.15, 64.07)],
	[Vector2(125.50, 115.50), Vector2(132.54, 108.94)],
	[Vector2(86.64, 136.87), Vector2(96.46, 138.73)],
]
const SECTOR_SIDE := 192.0
const BADGE_ART_SCALE := 2.0
const BUDGET_TEXT_INSET := 26.0

var host: Node
var hovered := -1
var _scale := 1.0
var _origin := Vector2.ZERO
var _masks: Array[Array] = []
var _offers: Array[Dictionary] = []
var _labels: Array[Label] = []
var _name_label: Label
var _description: Label
var _budget: Label
var _budget_rect := Rect2()
var _return_focus: Control


func setup(game: Node) -> void:
	host = game
	mouse_filter = Control.MOUSE_FILTER_STOP
	focus_mode = Control.FOCUS_ALL
	visibility_changed.connect(_restore_focus)
	for states: Array in SECTORS:
		var masks: Array[BitMap] = []
		for texture: Texture2D in states:
			var mask := BitMap.new()
			mask.create_from_image_alpha(texture.get_image())
			masks.append(mask)
		_masks.append(masks)
		_labels.append(_label(UI.PAPER_BLUE))
	_name_label = _label(UI.PAPER)
	_description = _label(UI.PAPER)
	_budget = _label(UI.PAPER)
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
	_place(_name_label, Vector2(-86, -80), Vector2(172, 27), 18)
	_place(_description, Vector2(-86, -39), Vector2(172, 65), 14)
	_layout_budget()
	for index: int in KINDS.size():
		var origin: Vector2 = SECTOR_ORIGINS[index] + COUNT_ORIGINS[index][int(index == hovered)]
		_place(_labels[index], origin, Vector2(29, 29), 14)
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
			var template := OfficeText.line("还差 %d 预算" if missing else "需要 %d 预算")
			UI.update_text(_budget, template % (offer.missing if missing else offer.cost))
			_budget.add_theme_color_override("font_color", UI.PAPER if missing else UI.PAPER_BLUE)
			_layout_budget()
	queue_redraw()


func _layout_budget() -> void:
	if not _budget.visible or hovered < 0:
		return
	var scaled_size := roundi(14.0 * _scale)
	var measured := _budget.get_theme_font("font").get_string_size(_budget.text, HORIZONTAL_ALIGNMENT_LEFT, -1, scaled_size).x
	var natural_width := _budget_art().get_width() / BADGE_ART_SCALE
	var width := maxf(natural_width, measured / _scale + BUDGET_TEXT_INSET + 7.0)
	var point := Vector2(-width * .5, 49.5)
	_budget_rect = Rect2(_origin + point * _scale, Vector2(width, 25) * _scale)
	_place(_budget, point + Vector2(BUDGET_TEXT_INSET, 0), Vector2(width - BUDGET_TEXT_INSET - 7.0, 25), 14)


func _rect(index: int) -> Rect2:
	return Rect2(_origin + SECTOR_ORIGINS[index] * _scale, Vector2.ONE * SECTOR_SIDE * _scale)


func _contains_sector(index: int, point: Vector2, expanded: bool) -> bool:
	var rect := _rect(index)
	if not rect.has_point(point):
		return false
	var normalized := (point - rect.position) / rect.size
	var mask: BitMap = _masks[index][int(expanded)]
	return mask.get_bitv(Vector2i(normalized * Vector2(mask.get_size())))


func _sector_at(point: Vector2) -> int:
	if hovered >= 0 and _contains_sector(hovered, point, true):
		return hovered
	for index: int in KINDS.size():
		if _contains_sector(index, point, false):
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
	var disk_size := DISK.get_size() * (_scale / BADGE_ART_SCALE)
	draw_texture_rect(DISK, Rect2(_origin - Vector2(107.8, 107) * _scale, disk_size), false)
	for index: int in KINDS.size():
		if index != hovered:
			_draw_sector(index, false)
	if hovered >= 0:
		_draw_sector(hovered, true)
	if _budget.visible:
		_draw_budget()


func _draw_sector(index: int, active: bool) -> void:
	draw_texture_rect(SECTORS[index][int(active)], _rect(index), false)


func _budget_art() -> Texture2D:
	return BUDGET_SHORT if _offers[hovered].missing > 0 else BUDGET_COST


func _draw_budget() -> void:
	# Stretch only the empty center, leaving the printed coin and rounded ends intact.
	var art := _budget_art()
	var source_width := art.get_width() / BADGE_ART_SCALE
	var width := _budget_rect.size.x / _scale
	var source_edges := [0.0, BUDGET_TEXT_INSET, source_width - 12.5, source_width]
	var edges := [0.0, BUDGET_TEXT_INSET, width - 12.5, width]
	for index: int in 3:
		var source := Rect2(source_edges[index], 0, source_edges[index + 1] - source_edges[index], 25)
		var target := Rect2(_budget_rect.position + Vector2(edges[index], 0) * _scale,
			Vector2(edges[index + 1] - edges[index], 25) * _scale)
		draw_texture_rect_region(art, target, Rect2(source.position * BADGE_ART_SCALE, source.size * BADGE_ART_SCALE))
