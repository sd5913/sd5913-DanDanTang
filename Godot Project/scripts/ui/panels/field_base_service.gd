extends Control

signal closed
signal page_requested(page: String)
signal pool_requested(pool: String)
signal row_requested(index: int)
signal action_requested

const Text := preload("res://scripts/ui/office_text.gd")
const Content := preload("res://scripts/progression/progression_content.gd")
const UI := preload("res://scripts/ui/expedition_theme.gd")
const CABIN := preload("res://assets/ui/fonts/Cabin.ttf")
const TICKET := preload("res://assets/ui/hud/base_service/ticket.png")
const PREPARATION_TICKET := preload("res://assets/ui/home/prep-research-paper.png")
const COIN := preload("res://assets/ui/hud/base_service/coin.png")
const SIGNAL_ICON := preload("res://assets/ui/hud/base_service/signal.png")
const HEADINGS := {
	"workshop": preload("res://assets/ui/hud/base_service/craft-heading.png"),
	"research": preload("res://assets/ui/hud/base_service/research-heading.png"),
}
const TABS := {
	"workshop": [preload("res://assets/ui/hud/base_service/tab-craft-off.png"), preload("res://assets/ui/hud/base_service/tab-craft-on.png")],
	"research": [preload("res://assets/ui/hud/base_service/tab-research-off.png"), preload("res://assets/ui/hud/base_service/tab-research-on.png")],
}
const RIBBONS := [preload("res://assets/ui/hud/base_service/ribbon-off.png"), preload("res://assets/ui/hud/base_service/ribbon-on.png")]
const TAPE := [preload("res://assets/ui/hud/base_service/tape-off.png"), preload("res://assets/ui/hud/base_service/tape-on.png")]
const STAMP := preload("res://assets/ui/hud/base_service/stamp.png")
const HOVER := preload("res://assets/ui/hud/base_service/hover.png")
const SELECTED := preload("res://assets/ui/hud/base_service/selected.png")
const PAPER := Color("#f1e7e6")
const INK := Color("#46465e")
const YELLOW := Color("#ebc866")
const TICKET_SIZE := Vector2(447, 642)
const TICKET_BODY := Rect2(81, 0, 366, 642)

var permanent_research := false
var _body: Control
var _close: Button
var _heading: TextureRect
var _heading_en: Label
var _service_title: Label
var _tabs := {}
var _pools := {}
var _pool_divider: Control
var _list: ScrollContainer
var _entries: VBoxContainer
var _rows: Array[Dictionary] = []
var _hovered_row := -1
var _selected_row := -1
var _detail_body: RichTextLabel
var _detail_caption: Label
var _detail_icon: TextureRect
var _detail_price: Label
var _detail_coin: TextureRect
var _stamp: Button
var _stamp_caption: Label
var _regular := FontVariation.new()
var _bold := FontVariation.new()


func _ready() -> void:
	name = &"FieldBaseService"
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	size = TICKET_SIZE
	_regular.base_font = CABIN
	_regular.fallbacks = [UI._weighted_typeface(500)]
	_regular.variation_opentype = {"wght": 500}
	_bold.base_font = CABIN
	_bold.fallbacks = [UI._weighted_typeface(700)]
	_bold.variation_opentype = {"wght": 700}

	# The inactive label sits behind the paper. The selected label is drawn on top.
	_body = Control.new()
	add_child(_body)
	_place(_body, Rect2(81, 0, 366, 556) if permanent_research else TICKET_BODY)
	_art(_body, PREPARATION_TICKET if permanent_research else TICKET,
		Rect2(-4, -1, 371, 561 if permanent_research else 647))
	_heading = _art(_body, null, Rect2(115, 29, 144, 44))
	_heading_en = _label(_body, Rect2(36, 25, 294, 53), 41, PAPER, true)
	_heading_en.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_heading_en.modulate.a = .4
	_art(_body, preload("res://assets/ui/hud/base_service/sofa.png"), Rect2(145, 38, 83, 62))
	_service_title = _label(_body, Rect2(18, 100, 330, 27), 18, PAPER, true)
	_service_title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_close = _button(_body, Rect2(308, 15, 52, 50), func(): closed.emit())
	_art(_close, preload("res://assets/ui/hud/base_service/close.png"), Rect2(11, 10, 30, 30))
	for id: String in TABS:
		var tab := _button(self, Rect2(0, 0, 99, 49.5), func(): page_requested.emit(id))
		_tabs[id] = {"button": tab, "zh": _art(tab, null, Rect2(-4, 0, 107, 58)),
			"ribbon": _art(tab, null, Rect2(-1, 3, 101, 43)), "tape": _art(tab, null, Rect2(86.5, 0, 5, 50)),
			"label": _label(tab, Rect2(12, 7, 76, 36), 16, INK, true)}
		_tabs[id].label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER

	var pool_index := 0
	for pool: String in Content.POOLS:
		var pool_button := _button(_body, Rect2(13 + pool_index * 53, 146, 52, 30), func(): pool_requested.emit(pool))
		_pools[pool] = {"button": pool_button, "label": _label(pool_button, Rect2(0, 0, 52, 30), 14)}
		_pools[pool].label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		pool_index += 1
	_pool_divider = _dotted(_body, Rect2(13, 181, 338, 1), PAPER)

	_list = ScrollContainer.new()
	_list.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_list.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_SHOW_NEVER
	_list.follow_focus = true
	_body.add_child(_list)
	_entries = VBoxContainer.new()
	_entries.add_theme_constant_override("separation", 0)
	_list.add_child(_entries)

	_detail_icon = _art(_body, null, Rect2(33.5, 464.5, 29, 29))
	_detail_caption = _label(_body, Rect2(24, 455, 243, 48), 18, PAPER, true)
	_detail_price = _label(_body, Rect2(271, 455, 50, 48), 18)
	_detail_price.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_detail_coin = _art(_body, COIN, Rect2(326, 468.5, 21, 21))
	_detail_body = RichTextLabel.new()
	_detail_body.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	_detail_body.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_detail_body.add_theme_font_override("normal_font", _regular)
	_detail_body.add_theme_font_size_override("normal_font_size", 14)
	_detail_body.add_theme_color_override("default_color", PAPER)
	_detail_body.get_v_scroll_bar().modulate.a = 0.0
	_body.add_child(_detail_body)
	_place(_detail_body, Rect2(24, 509, 304, 50))
	_stamp = _button(_body, Rect2(287, 559, 69, 69), func(): action_requested.emit())
	_art(_stamp, STAMP, Rect2(-4, -4, 77, 77))
	_stamp_caption = _label(_stamp, Rect2(4, 0, 61, 69), 20, Color.BLACK)
	_stamp_caption.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_stamp_caption.pivot_offset = _stamp_caption.size * .5
	_stamp_caption.rotation_degrees = -15
	if permanent_research:
		_place(_detail_caption, Rect2(24, 371, 243, 44))
		_place(_detail_price, Rect2(264, 371, 58, 44))
		_place(_detail_body, Rect2(24, 413, 256, 71))
		_stamp.position.y = 467
	hide()


func layout(screen: Vector2, ui_scale: float) -> void:
	var board_scale := minf(screen.x / 1440.0, screen.y / 810.0)
	var inset := 30.0 * board_scale
	var center := TICKET_BODY.get_center()
	var fit_height := (screen.y - 2.0 * inset) / (TICKET_SIZE.y + 10.0)
	var fit_width := (screen.x - 2.0 * inset) / (2.0 * center.x + 8.0)
	scale = Vector2.ONE * minf(board_scale * ui_scale, minf(fit_height, fit_width))
	position = screen * .5 - center * scale


func covers(point: Vector2) -> bool:
	if not is_visible_in_tree():
		return false
	if _body.get_global_rect().has_point(point):
		return true
	for tab: Dictionary in _tabs.values():
		if tab.button.get_global_rect().has_point(point):
			return true
	return false


func reset_scroll() -> void:
	_hovered_row = -1
	_list.scroll_vertical = 0
	_detail_body.scroll_to_line(0)


func focus_page(page: String) -> void:
	_tabs[page].button.grab_focus()


func present(page: String, pool: String, entries: Array[Dictionary], current: String, detail: Dictionary, action: Dictionary) -> void:
	var research := page == "research"
	var english := Text.locale() == Text.ENGLISH
	_heading.texture = HEADINGS[page]
	_heading.visible = not english
	_heading_en.visible = english
	_heading_en.text = "Research" if research else "Crafting"
	_service_title.text = ("Permanent Research" if english else "永久研究") if permanent_research else Text.line("基地服务")
	_close.tooltip_text = Text.line("关闭面板")
	_close.accessibility_name = _close.tooltip_text
	for id: String in _tabs:
		var tab: Dictionary = _tabs[id]
		var active := int(id == page and not permanent_research)
		var button: Button = tab.button
		button.visible = not permanent_research or id == "research"
		button.disabled = permanent_research
		button.focus_mode = Control.FOCUS_NONE if permanent_research else Control.FOCUS_ALL
		button.position = Vector2(0 if active else 10, 28 if id == "workshop" else 62)
		if permanent_research:
			button.position = Vector2(54, 11)
		button.accessibility_name = Text.line("制造" if id == "workshop" else "研究")
		move_child(button, -1 if active or (permanent_research and id == "research") else 0)
		tab.zh.texture = TABS[id][active]
		tab.zh.visible = not english
		tab.ribbon.texture = RIBBONS[active]
		tab.ribbon.visible = english
		tab.tape.texture = TAPE[active]
		tab.tape.visible = english
		tab.label.text = "Crafting" if id == "workshop" else "Research"
		tab.label.visible = english
	for id: String in _pools:
		var entry: Dictionary = _pools[id]
		entry.button.visible = research and not permanent_research
		entry.label.text = Text.line(Content.POOL_NAMES[id])
		entry.button.accessibility_name = entry.label.text
		entry.label.add_theme_color_override("font_color", YELLOW if id == pool else PAPER)
	_pool_divider.visible = research and not permanent_research
	var top := 157.0 if permanent_research else (183.0 if research else 153.0)
	_place(_list, Rect2(24, top, 322, 220 if research and pool == "player" else 176))
	while _rows.size() < entries.size():
		_add_row(_rows.size())
	_selected_row = -1
	for i in _rows.size():
		var row: Dictionary = _rows[i]
		row.button.visible = i < entries.size()
		if i < entries.size():
			_present_row(row, entries[i])
			if entries[i].id == current:
				_selected_row = i
		if _hovered_row == i and (not row.button.visible or row.button.disabled):
			_hovered_row = -1
	_update_markers()
	_present_details(detail)
	_stamp.disabled = action.disabled
	_stamp.modulate.a = .5 if action.disabled else 1.0
	_stamp.tooltip_text = action.tooltip
	_stamp.accessibility_name = action.name
	_stamp_caption.text = action.caption
	_stamp_caption.add_theme_font_size_override("font_size", 15 if english else 20)


func _add_row(index: int) -> void:
	var button := _button(_entries, Rect2(0, 0, 322, 44), func(): row_requested.emit(index))
	button.custom_minimum_size = Vector2(322, 44)
	var marker := _art(button, HOVER, Rect2(4, 15, 12, 14))
	var title := _label(button, Rect2(23, 0, 240, 44), 14)
	var leader := _dotted(button, Rect2(82, 22, 184, 1), Color(PAPER, .43))
	var price := _label(button, Rect2(265, 0, 31, 44), 18)
	price.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	var coin := _art(button, COIN, Rect2(302, 11.5, 21, 21))
	_rows.append({"button": button, "marker": marker, "title": title, "leader": leader, "price": price, "coin": coin})
	button.mouse_entered.connect(_hover_row.bind(index, true))
	button.mouse_exited.connect(_hover_row.bind(index, false))


func _present_row(row: Dictionary, data: Dictionary) -> void:
	var title: Label = row.title
	title.text = data.name
	var label_width := minf(239.0, _regular.get_string_size(data.name, HORIZONTAL_ALIGNMENT_LEFT, -1, 14).x)
	title.size.x = label_width + 1.0
	var leader: Control = row.leader
	leader.position.x = title.position.x + label_width + 7.0
	leader.size.x = maxf(0.0, 268.0 - leader.position.x)
	leader.queue_redraw()
	var priced: bool = data.get("price", -1) >= 0
	row.price.text = str(data.price) if priced else String(data.get("progress", ""))
	if permanent_research:
		row.price.size.x = 57
	row.leader.visible = not row.price.text.is_empty()
	row.coin.visible = priced
	row.button.text = data.name
	row.button.tooltip_text = data.get("tooltip", data.detail)
	row.button.disabled = data.get("locked", false)
	var opacity := .5 if data.get("dimmed", false) else 1.0
	for content: Control in [title, leader, row.price, row.coin]:
		content.modulate.a = opacity


func _hover_row(index: int, entered: bool) -> void:
	if entered and not _rows[index].button.disabled:
		_hovered_row = index
	elif _hovered_row == index:
		_hovered_row = -1
	_update_markers()


func _update_markers() -> void:
	var marked_row := _hovered_row if _hovered_row >= 0 else _selected_row
	for i: int in _rows.size():
		var row := _rows[i]
		row.marker.visible = i == marked_row
		if i == marked_row:
			row.marker.texture = SELECTED if i == _selected_row else HOVER


func _present_details(detail: Dictionary) -> void:
	var category := String(detail.get("icon", ""))
	_detail_icon.texture = SIGNAL_ICON if category == "signal" else (UI.icon(category) if not category.is_empty() else null)
	_detail_caption.position.x = 79 if _detail_icon.texture else 24
	_detail_caption.size.x = 267 - _detail_caption.position.x
	_detail_caption.text = String(detail.get("detail_name", detail.get("name", "")))
	var priced: bool = detail.get("price", -1) >= 0
	_detail_price.text = str(detail.price) if priced else String(detail.get("progress", ""))
	_detail_coin.visible = priced
	var description := String(detail.get("detail", ""))
	if _detail_body.text != description:
		_detail_body.text = description
		_detail_body.scroll_to_line(0)


func _place(control: Control, bounds: Rect2) -> void:
	control.position = bounds.position
	control.size = bounds.size


func _button(parent: Control, bounds: Rect2, callback: Callable) -> Button:
	var control := Button.new()
	control.flat = true
	control.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	control.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	control.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	var empty := StyleBoxEmpty.new()
	for state in ["normal", "hover", "pressed", "disabled"]:
		control.add_theme_stylebox_override(state, empty)
	var focus := StyleBoxFlat.new()
	focus.draw_center = false
	focus.border_color = Color(YELLOW, .85)
	focus.set_border_width_all(1)
	control.add_theme_stylebox_override("focus", focus)
	control.add_theme_font_size_override("font_size", 14)
	for key in ["font_color", "font_hover_color", "font_pressed_color", "font_focus_color", "font_disabled_color", "font_hover_pressed_color"]:
		control.add_theme_color_override(key, Color.TRANSPARENT)
	control.pressed.connect(callback)
	parent.add_child(control)
	_place(control, bounds)
	return control


func _label(parent: Control, bounds: Rect2, points: int, tint := PAPER, bold := false) -> Label:
	var label := Label.new()
	label.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	label.clip_text = true
	label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	label.add_theme_font_override("font", _bold if bold else _regular)
	label.add_theme_font_size_override("font_size", points)
	label.add_theme_color_override("font_color", tint)
	parent.add_child(label)
	_place(label, bounds)
	return label


func _art(parent: Control, texture: Texture2D, bounds: Rect2) -> TextureRect:
	var art := TextureRect.new()
	art.mouse_filter = Control.MOUSE_FILTER_IGNORE
	art.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	art.texture = texture
	parent.add_child(art)
	_place(art, bounds)
	return art


func _dotted(parent: Control, bounds: Rect2, color: Color) -> Control:
	var rule := Control.new()
	rule.mouse_filter = Control.MOUSE_FILTER_IGNORE
	parent.add_child(rule)
	_place(rule, bounds)
	rule.draw.connect(func():
		if rule.size.x >= 2.0:
			rule.draw_dashed_line(Vector2.ZERO, Vector2(rule.size.x, 0), color, 1.0, 2.0, false))
	return rule
