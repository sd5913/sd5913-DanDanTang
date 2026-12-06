extends Control

signal active_panel_changed

const OfficeText := preload("res://scripts/ui/office_text.gd")
const Controls := preload("res://scripts/core/control_bindings.gd")

const Content := preload("res://scripts/progression/progression_content.gd")
const Rules := preload("res://scripts/combat/combat_rules.gd")
const Growth := preload("res://scripts/progression/progression.gd")
const Pack := preload("res://scripts/inventory/pack_grid.gd")
const ExpeditionTheme := preload("res://scripts/ui/expedition_theme.gd")
const PhoneCatalog := preload("res://scripts/ui/office_phone_catalog.gd")
const BackpackItemTooltip := preload("res://scripts/ui/panels/backpack_item_tooltip.gd")
const FieldBackpack := preload("res://scripts/ui/panels/field_backpack.gd")
const FieldBaseService := preload("res://scripts/ui/panels/field_base_service.gd")
const BackpackArt := preload("res://scripts/ui/panels/backpack_art.gd")
const BAG_SLOT := preload("res://assets/ui/hud/backpack-slot.png")
const BAG_SLOT_PLUS := preload("res://assets/ui/hud/backpack-slot-plus.png")
const INVENTORY_INK := Color("#46465e")
const INVENTORY_CELL := Color("#b1a7a0")
const INVENTORY_ACCENT := Color("#ebc866")
const TRASH_ICON := preload("res://assets/ui/hud/inventory-trash.png")
const CLOSE_ICON := preload("res://assets/ui/hud/inventory-close.png")
const BUILD_ICONS := {
	"wall": preload("res://assets/ui/hud/build-wall-symbol.png"),
	"base": preload("res://assets/ui/hud/build-base-symbol.png"),
	"tower": preload("res://assets/ui/hud/build-tower-symbol.png"),
}
const INK := ExpeditionTheme.TEXT
const DIM := ExpeditionTheme.MUTED
const AMBER := ExpeditionTheme.FOCUS
const TEAL := ExpeditionTheme.CONFIRM
const PANEL_NAMES := {"backpack": "背包", "devices": "设备图鉴", "research": "研究", "workshop": "制造", "warehouse": "仓库",
	"collection": "收藏", "archive": "档案", "maintenance": "整修", "shelter_research": "研究"}
const DEVICE_LOCATION_PRIORITY := {"staging": 1, "warehouse": 2, "bag": 3, "equipped": 4}
const DEVICE_POSSESSION_LABELS := ["待发现", "暂存", "已入库", "已持有", "已装备"]
const WORLD_ITEMS := ["wall", "tower", "base", "form", "module", "repair", "signal", "explosive", "capacity"]

var host: Node
var _growth := Growth.new()
var _window: PanelContainer
var _close: Button
var _context_window: PanelContainer
var _target: WorldTarget
var _title: Label
var _tabs: HFlowContainer
var _scroll: ScrollContainer
var _pages: VBoxContainer
var _body: VBoxContainer
var _backpack: VBoxContainer
var _bag_grid: GridTarget
var _bag_weapons: Array[Button] = []
var _bag_count: Label
var _bag_detail: Label
var _bag_actions: HFlowContainer
var _bag_buttons: Dictionary = {}
var _bag_expansion_hint: Label
var _bag_field_hint: Label
var _bag_drag_hint: Label
var _bag_ground: VBoxContainer
var _bag_ground_signature := ""
var _bag_signature := ""
var _field_backpack: FieldBackpack
var _backpack_anchor := Vector2.ZERO
var _backpack_board_scale := 1.0
var _item_tooltip: BackpackItemTooltip
var _hover_delay: Timer
var _hover_token: BaseButton
var _hover_id := ""
var _pointer_position := Vector2.ZERO
var _hover_cursor := Vector2.ZERO
var _station: FieldBaseService
var _station_page := ""
var _station_signature := 0
var _station_notice := {}
var _station_rows: Array[Dictionary] = []
var _research_pool := "tower"
var _research_preview := ""
var _craft_selected := ""
var _notice: Label
var _notice_message: Dictionary = {}
var _confirm_message: Dictionary = {}
var _locale_updates: Array[Callable] = []
var _locale_restore_pending := false
var _active := ""
var _selected := ""
var _armed := ""
var _signature := ""
var _queued := false
var _refresh_force := false
var _drag_icon: Control
var _dragging := false
var _drag_pointer := Vector2.ZERO
var _press_in_window := false
var _dialog: FileDialog
var _confirm: ConfirmationDialog
var _confirmation: Callable
var _ui_scale := 1.0
var _window_width := 494.0
var _field_top := 0.0
var _context_top := 0.0
var _guide_bottom := 0.0
var _context_inset := 0.0
var _field_bottom_inset := 0.0
var _home_workspace := Rect2()
var _home_warehouse: GridTarget
var _home_backpack: GridTarget
var _home_item_menu: PopupMenu
var _home_tooltip: BackpackItemTooltip
var _home_inventory_active := false
var _home_tool := false
var _delivery_item := ""
var _delivery_map := ""
var _delivery_position: Array = []


func setup(p_host: Node) -> void:
	host = p_host
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_target = WorldTarget.new()
	_target.panels = self
	add_child(_target)
	_target.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_target.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_window = PanelContainer.new()
	_window.theme_type_variation = &"HudSurface"
	add_child(_window)
	_window.anchor_right = 0.0
	_window.anchor_bottom = 1.0
	if get_parent() is not Control:
		theme = ExpeditionTheme.build(_ui_scale)
	var column := _column(_window, 10)
	var header := _row(column)
	_title = _label(header, "", 30, TEAL)
	_title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_close = _button(header, "×", close_panel)
	_keep_inventory_art_colors(_close)
	_bind_locale_text(_close, &"tooltip_text", func() -> String: return OfficeText.line("关闭面板"))
	_tabs = HFlowContainer.new()
	column.add_child(_tabs)
	for id: String in PANEL_NAMES:
		var tab := _button(_tabs, OfficeText.line(PANEL_NAMES[id]), _switch_tab.bind(id))
		tab.name = id
	_notice = _label(column, "", 18, AMBER)
	_notice.hide()
	_scroll = ScrollContainer.new()
	_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	column.add_child(_scroll)
	_bag_field_hint = _label(column, "", ExpeditionTheme.SMALL, INVENTORY_INK)
	_bag_field_hint.hide()
	_bag_drag_hint = _label(column, "", ExpeditionTheme.SMALL, INVENTORY_INK)
	_bag_drag_hint.hide()
	_bind_locale_text(_bag_field_hint, &"text", func() -> String:
		return OfficeText.line("拖动整理 · %s 旋转 · %s 取消 · 战场仍在继续") % [
			Controls.caption(&"reload"), Controls.caption(&"cancel_action")])
	_pages = _column(_scroll, 0)
	_pages.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_body = _column(_pages, 9)
	_body.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_context_window = PanelContainer.new()
	_context_window.theme_type_variation = &"HudSurface"
	add_child(_context_window)
	_context_window.anchor_left = 1.0
	_context_window.anchor_right = 1.0
	_context_window.anchor_bottom = 1.0
	_context_window.hide()
	_dialog = FileDialog.new()
	_dialog.access = FileDialog.ACCESS_FILESYSTEM
	_dialog.filters = PackedStringArray([OfficeText.line("*.json ; ESTD 档案")])
	_dialog.file_selected.connect(_file_selected)
	add_child(_dialog)
	_confirm = ConfirmationDialog.new()
	_confirm.exclusive = true
	_confirm.confirmed.connect(_confirm_action)
	add_child(_confirm)
	_field_backpack = FieldBackpack.new()
	add_child(_field_backpack)
	_field_backpack.close_requested.connect(close_panel)
	_field_backpack.drop_requested.connect(_drop_into_trash)
	_station = FieldBaseService.new()
	add_child(_station)
	_station.closed.connect(close_station)
	_station.page_requested.connect(_show_station)
	_station.pool_requested.connect(_select_research_pool)
	_station.row_requested.connect(_activate_station_row)
	_station.action_requested.connect(_purchase_station_selection)
	_item_tooltip = BackpackItemTooltip.new()
	add_child(_item_tooltip)
	_item_tooltip.action_requested.connect(_use_hovered_item)
	_hover_delay = Timer.new()
	_hover_delay.one_shot = true
	_hover_delay.wait_time = float(ProjectSettings.get_setting("gui/timers/tooltip_delay_sec"))
	_hover_delay.timeout.connect(_show_delayed_item_tooltip)
	add_child(_hover_delay)
	_scroll.get_v_scroll_bar().value_changed.connect(func(_value: float): _hide_item_tooltip())
	_bind_locale_text(_confirm, &"ok_button_text", func() -> String: return OfficeText.line("确定"))
	_bind_locale_text(_confirm, &"cancel_button_text", func() -> String: return OfficeText.line("取消"))
	visibility_changed.connect(_visibility)
	resized.connect(_layout)
	resized.connect(_hide_item_tooltip)
	_layout()


func show_panel(id: String) -> void:
	if not PANEL_NAMES.has(id):
		return
	if id in ["research", "workshop"]:
		if host.phase == "FIELD":
			_show_station(id)
		return
	if id != "backpack" and station_open():
		_station.hide()
	cancel_targeting()
	var changed_panel := id != _active
	var opening := not visible
	if changed_panel:
		_hide_item_tooltip()
		_selected = ""
		_scroll.scroll_vertical = 0
	_active = id
	_window.visible = not _compact_backpack()
	_field_backpack.visible = _compact_backpack()
	_layout()
	_notice.hide()
	_title.text = OfficeText.line("归档进度" if _home_tool and id == "collection" else PANEL_NAMES[id])
	var allowed := ["backpack", "devices", "warehouse", "maintenance", "shelter_research", "collection", "archive"]
	var in_field: bool = host.phase == "FIELD"
	var paper := id == "backpack"
	_window.theme_type_variation = &"DeskPaper" if _home_tool else (&"InventoryPaper" if paper else &"HudSurface")
	_window.theme = ExpeditionTheme.home_form(_ui_scale) if _home_tool else null
	_title.add_theme_color_override("font_color", INVENTORY_INK if paper or _home_tool else TEAL)
	_notice.add_theme_color_override("font_color", INVENTORY_INK if paper or _home_tool else AMBER)
	_bag_field_hint.visible = paper and in_field
	_close.text = "" if paper else "×"
	_close.icon = CLOSE_ICON if paper else null
	_close.expand_icon = paper
	_close.theme_type_variation = &"DeskLink" if paper else &"Button"
	if in_field:
		allowed = ["backpack", "devices", "collection", "archive"]
	_close.focus_mode = Control.FOCUS_CLICK if in_field else Control.FOCUS_ALL
	for tab: Button in _tabs.get_children():
		tab.visible = not _home_tool and String(tab.name) in allowed
		tab.theme_type_variation = &"SelectedButton" if tab.name == id else &"Button"
		if paper:
			tab.theme_type_variation = &"DeskPrimary" if tab.name == id else &"DeskButton"
		tab.focus_mode = _close.focus_mode
	if id == "backpack":
		prepare_backpack()
		_body.hide()
		_backpack.show()
		_context_window.visible = _bag_ground.visible and not station_open()
		_refresh_force = false
	else:
		_context_window.hide()
		if is_instance_valid(_backpack):
			_backpack.hide()
		_queue_refresh(true)
	show()
	if opening and not in_field:
		_close.grab_focus()
	if changed_panel:
		active_panel_changed.emit()


func _switch_tab(id: String) -> void:
	if id != _active:
		show_panel(id)


func _show_station(page: String) -> void:
	var opening := not station_open()
	if opening:
		cancel_targeting()
		_hide_item_tooltip()
		_craft_selected = ""
		_research_preview = ""
	if not visible or not _compact_backpack():
		_active = ""
		_window.hide()
		_field_backpack.hide()
	_context_window.hide()
	if opening or _station_page != page:
		_station_notice.clear()
		_station.reset_scroll()
	_station_page = page
	_station.show()
	show()
	if opening and _compact_backpack():
		_bag_signature = ""
		prepare_backpack()
	_refresh_station(true)
	active_panel_changed.emit()
	if opening:
		_station.focus_page(page)


func station_open() -> bool:
	return is_instance_valid(_station) and _station.is_visible_in_tree()


func close_station() -> void:
	if not station_open():
		return
	_station.hide()
	if _active.is_empty():
		hide()
	elif _compact_backpack():
		_bag_signature = ""
		prepare_backpack()
		_context_window.visible = _bag_ground.visible
	if host.has_method("clear_pointer_input"):
		host.clear_pointer_input()
	if "capture" in host and host.capture:
		host.capture.mark("ui close " + _station_page)
	active_panel_changed.emit()


func mark_station_delivery(item_id: String) -> void:
	_delivery_item = item_id
	_delivery_map = String(host.run.get("map_instance_id", ""))
	_delivery_position = host.run.get("items", {}).get(item_id, {}).get("position", []).duplicate()
	if station_open():
		_queue_refresh(true)


func _station_delivery_text() -> String:
	var item: Dictionary = host.run.get("items", {}).get(_delivery_item, {})
	if _delivery_map != host.run.get("map_instance_id", "") or item.is_empty():
		return ""
	var title := Content.label(item.content_id)
	if item.location == "ground" and host.point(item.position).is_equal_approx(host.point(_delivery_position)):
		return OfficeText.line("%s · 已交付到据点旁，靠近按 %s 拾取") % [title, Controls.caption(&"interact")]
	return OfficeText.line("%s · 已领取") % title


func apply_scale(scale: float) -> void:
	_hide_item_tooltip()
	_ui_scale = scale
	_bag_signature = ""
	_layout()
	if is_instance_valid(_backpack):
		_prepare_backpack_text()
	_queue_refresh(true)


func set_backpack_anchor(anchor: Vector2, board_scale: float) -> void:
	if anchor.is_equal_approx(_backpack_anchor) and is_equal_approx(board_scale, _backpack_board_scale):
		return
	_backpack_anchor = anchor
	_backpack_board_scale = board_scale
	_bag_signature = ""
	if visible and _compact_backpack():
		_hide_item_tooltip()
		_queue_refresh(true)


func _compact_backpack() -> bool:
	return _active == "backpack" and host.phase == "FIELD"


func set_window_limits(left_top: float, right_top: float, right_inset: float, bottom_inset: float) -> void:
	if _field_top == left_top and _context_top == right_top and _context_inset == right_inset \
			and _field_bottom_inset == bottom_inset:
		return
	_field_top = left_top
	_context_top = right_top
	_context_inset = right_inset
	_field_bottom_inset = bottom_inset
	_layout()


func field_window_right() -> float:
	return ExpeditionTheme.SCREEN_MARGIN * _ui_scale + minf(494.0 * _ui_scale, size.x * .44)


func set_guide_bottom(bottom: float) -> void:
	if is_equal_approx(_guide_bottom, bottom):
		return
	_guide_bottom = bottom
	if _compact_backpack():
		_layout()


func set_home_workspace(rect: Rect2) -> void:
	_home_workspace = rect
	_layout()


func show_home_tool(id: String) -> void:
	_home_tool = true
	show_panel(id)


func home_tool_active() -> bool:
	return visible and _home_tool


func install_home_inventory(warehouse: Control, backpack: Control) -> void:
	_home_warehouse = _new_grid(warehouse, "warehouse")
	_home_backpack = _new_grid(backpack, "bag")
	_home_warehouse.name = &"WarehouseGrid"
	_home_backpack.name = &"BackpackGrid"
	for grid: GridTarget in [_home_warehouse, _home_backpack]:
		grid.home_card = true
		grid.position = Vector2(16, 16)
	warehouse.discard_requested.connect(func(id: String):
		var item: Dictionary = host.profile.get("warehouse", {}).get(id, {})
		if not item.is_empty():
			_confirm_discard(item))
	_home_item_menu = PopupMenu.new()
	_home_item_menu.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	_home_item_menu.id_pressed.connect(func(id: int): _home_item_menu.get_item_metadata(id).call())
	add_child(_home_item_menu)
	_home_tooltip = BackpackItemTooltip.new()
	host.hud.root.add_child(_home_tooltip)
	_home_tooltip.mouse_filter = Control.MOUSE_FILTER_IGNORE


func set_home_inventory_active(active: bool) -> void:
	_home_inventory_active = active
	if not active:
		_hide_item_tooltip()
		_home_item_menu.hide()
		return
	refresh_home_inventory()


func refresh_home_inventory() -> void:
	if not _home_inventory_active or _dragging:
		return
	_sync_grid(_home_warehouse, host.profile.get("warehouse", {}))
	_sync_grid(_home_backpack, host.run.get("items", {}))
	_home_warehouse.get_parent().set_staging(_growth.visible_staging(host.profile).size())


func _select_home_item(token: ItemToken) -> void:
	var inventory: Dictionary = host.profile.get("warehouse", {}) if token.item_area == "warehouse" else host.run.get("items", {})
	var item: Dictionary = inventory.get(token.item_id, {})
	if item.is_empty():
		return
	_hide_item_tooltip()
	_selected = token.item_id
	refresh_home_inventory()
	_home_item_menu.clear()
	if token.item_area == "warehouse":
		_home_item_action("取入背包", _dispatch.bind("item_take", {"id": item.id}))
		_home_item_action("处置", _confirm_discard.bind(item))
	else:
		_home_item_action("存仓", _dispatch.bind("item_store", {"id": item.id}))
		if item.kind == "weapon":
			_home_item_action("装备", _dispatch.bind("item_equip", {"id": item.id}))
		if item.location == "capacity":
			_home_item_action("收回扩容格", _dispatch.bind("item_expand", {"id": item.id, "remove": true}))
	if item.location != "capacity" and Pack.dimensions(item).x != Pack.dimensions(item).y:
		_home_item_action("旋转", _rotate.bind(item, token.item_area))
	var point := Vector2i(token.get_global_rect().end)
	point.x = mini(point.x, roundi(get_viewport_rect().size.x) - 210)
	_home_item_menu.popup(Rect2i(point, Vector2i(195, 0)))


func _home_item_action(label: String, action: Callable) -> void:
	_home_item_menu.add_item(OfficeText.line(label))
	_home_item_menu.set_item_metadata(_home_item_menu.item_count - 1, action)


func _layout() -> void:
	if not is_instance_valid(_window) or size.x < 1.0:
		return
	var margin := ExpeditionTheme.SCREEN_MARGIN * _ui_scale
	var width := field_window_right() - margin
	var in_field: bool = host.phase == "FIELD"
	_window.offset_left = margin
	_window.offset_right = margin + width
	_window.offset_top = minf(maxf(192.0 * _ui_scale, _field_top), size.y * .43) if in_field else margin
	_window.offset_bottom = -maxf(margin, _field_bottom_inset) if in_field else -margin
	var old_ticket_edge := _station.position.x + _station.size.x * _station.scale.x
	_station.layout(size, _ui_scale)
	var ticket_edge := _station.position.x + _station.size.x * _station.scale.x
	if station_open() and _compact_backpack() and not is_equal_approx(old_ticket_edge, ticket_edge):
		_bag_signature = ""
		_queue_refresh(true)
	if not in_field and _home_workspace.has_area():
		width = _home_workspace.size.x
		_window.offset_left = _home_workspace.position.x
		_window.offset_right = _home_workspace.end.x
		_window.offset_top = _home_workspace.position.y
		_window.offset_bottom = _home_workspace.end.y - size.y
	var contextual_width := minf(344.0 * _ui_scale, size.x * .28)
	var right_inset := maxf(margin, _context_inset) if in_field else margin
	_context_window.offset_left = -right_inset - contextual_width
	_context_window.offset_right = -right_inset
	_context_window.offset_top = minf(maxf(310.0 * _ui_scale, _context_top), size.y * .52)
	_context_window.offset_bottom = -maxf(margin, _field_bottom_inset) if in_field else -margin - 120.0 * _ui_scale
	if _compact_backpack():
		_context_window.offset_left = margin - size.x
		_context_window.offset_right = margin + contextual_width - size.x
		_context_window.offset_top = maxf(_context_window.offset_top, _guide_bottom)
	if width != _window_width:
		_window_width = width
		_bag_signature = ""
		_queue_refresh(true)


func focus_item(id: String) -> void:
	_select(id)
	_arm(id)


func active_panel() -> String:
	return _station_page if _active.is_empty() and station_open() else _active


func blocks_world_pointer(position: Vector2) -> bool:
	if not is_visible_in_tree():
		return false
	if _dialog.visible or _confirm.visible:
		return true
	return (_hits(_window, position) or _hits(_context_window, position) or _hits(_item_tooltip, position)
		or _hits(_field_backpack, position) or _hits(_field_backpack._close, position) or _station.covers(position))


func _hits(surface: Control, position: Vector2) -> bool:
	if not surface.is_visible_in_tree():
		return false
	var local := surface.get_global_transform_with_canvas().affine_inverse() * position
	return Rect2(Vector2.ZERO, surface.size).has_point(local)


func refresh() -> void:
	if visible and (not _active.is_empty() or station_open()):
		_queue_refresh(false)


func targeting_id() -> String:
	if not _armed.is_empty():
		return _armed
	var data: Variant = get_viewport().gui_get_drag_data()
	if data is Dictionary and data.get("type") == "estd-item" and not data.get("stack", false) and _can_target(String(data.id)):
		return String(data.id) if _world_target_allowed(_drag_pointer) else ""
	return ""


func cancel_targeting(show_feedback: bool = false) -> bool:
	var was_active := _dragging or not _armed.is_empty()
	var cancel_drag := _dragging and get_viewport().gui_is_dragging()
	_armed = ""
	_dragging = false
	if cancel_drag:
		get_viewport().gui_cancel_drag()
	_target.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_clear_drag_feedback()
	if was_active and show_feedback:
		_show_notice(OfficeText.line("已取消，物品保留在原位"))
	elif was_active:
		_notice.hide()
	return was_active


func _input(event: InputEvent) -> void:
	if event is InputEventMouse:
		_pointer_position = event.position
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		_press_in_window = event.pressed and visible and is_instance_valid(_window) and blocks_world_pointer(event.position)
	if (not visible and not _home_inventory_active) or not is_instance_valid(_dialog) or _dialog.visible or _confirm.visible:
		return
	if _home_tooltip and _home_tooltip.visible and event is InputEventMouse:
		if event is InputEventMouseButton or not _hover_token_valid() or not _hover_token.get_global_rect().has_point(event.position):
			_hide_item_tooltip()
		elif event is InputEventMouseMotion:
			_place_home_tooltip(event.position)
	if _item_tooltip.visible and event is InputEventMouse:
		var on_paper := _hits(_item_tooltip, event.position)
		if event is InputEventMouseButton and event.pressed and not on_paper:
			_hide_item_tooltip()
		elif event is InputEventMouseMotion and not _item_tooltip_pointer_area().has_point(event.position):
			_hide_item_tooltip()
	if _dragging and event is InputEventMouse:
		_drag_pointer = event.position
		_update_drag_feedback()
	if event is InputEventKey and event.pressed and not event.echo:
		if _dragging and event.is_action_pressed(&"reload"):
			var data: Variant = get_viewport().gui_get_drag_data()
			if data is Dictionary and data.get("type") == "estd-item":
				_rotate_drag(data)
			get_viewport().set_input_as_handled()
		elif event.is_action_pressed(&"cancel_action") and cancel_targeting(true):
			get_viewport().set_input_as_handled()
	elif event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_RIGHT:
		if cancel_targeting(true):
			get_viewport().set_input_as_handled()


func _notification(what: int) -> void:
	if what == NOTIFICATION_DRAG_END and is_instance_valid(_target):
		var missed := _dragging and not get_viewport().gui_is_drag_successful()
		_dragging = false
		_drag_icon = null
		_clear_drag_feedback()
		_target.mouse_filter = Control.MOUSE_FILTER_IGNORE if _armed.is_empty() else Control.MOUSE_FILTER_STOP
		if missed and (is_visible_in_tree() or _home_inventory_active):
			_show_notice(OfficeText.line("未放置，物品保留在原位"))
		refresh()
		refresh_home_inventory()


func _visibility() -> void:
	if not visible and is_instance_valid(_target):
		_home_tool = false
		_hide_item_tooltip()
		cancel_targeting()
		if is_instance_valid(_station):
			_station.hide()


func close_panel() -> void:
	var closed_panel := _active
	cancel_targeting()
	_hide_item_tooltip()
	if station_open():
		_window.hide()
		_field_backpack.hide()
		_context_window.hide()
		_active = ""
		active_panel_changed.emit()
	else:
		hide()
	if host.has_method("clear_input"):
		host.clear_input()
	if "capture" in host and host.capture:
		host.capture.mark("ui close " + closed_panel)


func refresh_locale() -> void:
	_field_backpack.refresh_copy(Controls.caption(&"reload"))
	for update in _locale_updates:
		update.call()
	if not _active.is_empty():
		_title.text = OfficeText.line("归档进度" if _home_tool and _active == "collection" else PANEL_NAMES[_active])
	for tab: Button in _tabs.get_children():
		tab.text = OfficeText.line(PANEL_NAMES[String(tab.name)])
	if _notice.visible:
		_notice.text = OfficeText.render(_notice_message)
	if _dialog.visible:
		_update_file_dialog_text(_dialog.file_mode == FileDialog.FILE_MODE_OPEN_FILE)
	if _confirm.visible:
		_confirm.dialog_text = OfficeText.render(_confirm_message)
	_bag_signature = ""
	_bag_ground_signature = ""
	_locale_restore_pending = visible
	_refresh_force = true
	_rebuild_if_changed()
	refresh_home_inventory()


func _queue_refresh(force: bool) -> void:
	_refresh_force = _refresh_force or force
	if not _queued:
		_queued = true
		_rebuild_if_changed.call_deferred()


func _rebuild_if_changed() -> void:
	_queued = false
	if not visible or _dragging or not is_instance_valid(host):
		return
	# Button callbacks run on release. Keep the pressed control alive until
	# Godot has dispatched that release, even if the world changed meanwhile.
	if _press_in_window and Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT):
		return
	if station_open() and host.phase != "FIELD":
		close_station()
	if station_open():
		_refresh_station(_refresh_force)
	if _active.is_empty():
		_refresh_force = false
		_locale_restore_pending = false
		return
	if _active == "backpack":
		prepare_backpack()
		_refresh_force = false
		_locale_restore_pending = false
		return
	var signature := _state_signature()
	_body.show()
	if signature == _signature and not _refresh_force:
		return
	_refresh_force = false
	_signature = signature
	var old_scroll := _scroll.scroll_vertical if _locale_restore_pending else -1
	var focus_path: Array = _body_focus_path() if _locale_restore_pending else []
	_locale_restore_pending = false
	for child: Node in _body.get_children():
		_body.remove_child(child)
		child.queue_free()
	match _active:
		"warehouse": _build_warehouse()
		"collection": _build_collection()
		"devices": _build_devices()
		"archive": _build_archive()
		"maintenance": _build_maintenance()
		"shelter_research": _build_shelter_research()
	if old_scroll >= 0:
		_restore_locale_position.call_deferred(_active, old_scroll, focus_path)


func _body_focus_path() -> Array[int]:
	var focus := get_viewport().gui_get_focus_owner()
	var path: Array[int] = []
	if focus == null or not _body.is_ancestor_of(focus):
		return path
	var node: Node = focus
	while node != _body:
		path.push_front(node.get_index())
		node = node.get_parent()
	return path


func _restore_locale_position(panel: String, scroll: int, focus_path: Array) -> void:
	if panel != _active or not visible:
		return
	_scroll.scroll_vertical = scroll
	if focus_path.is_empty() or get_viewport().gui_get_focus_owner() != null:
		return
	var node: Node = _body
	for index: int in focus_path:
		if index >= node.get_child_count():
			return
		node = node.get_child(index)
	if node is Control and node.is_visible_in_tree():
		node.grab_focus()


func _state_signature() -> String:
	var run: Dictionary = host.run
	var profile: Dictionary = host.profile
	var phase := String(host.phase)
	var view: Array = [_active, _selected, phase]
	match _active:
		"devices":
			view.append(_device_possession(run, profile))
			view.append(profile.get("unlimited", {}))
		"collection":
			view.append(run.get("discovered", {}))
			view.append(profile.get("knowledge", {}))
			view.append(profile.get("legacy_forms", {}))
			view.append(_knowledge_in_pack(run))
			view.append(profile.get("titles", {}))
		"warehouse", "maintenance", "shelter_research":
			view.append(profile.get("warehouse", {}))
			view.append(profile.get("staging", {}))
			view.append(profile.get("unlimited", {}))
			view.append(profile.get("knowledge", {}))
			view.append(profile.get("legacy_smg_claim", false))
			if _active == "shelter_research":
				view.append([_can_use_device_research(), run.get("phase", ""), run.get("equipped", {}).has("2")])
			view.append([run.get("hp", 0), run.get("max_hp", 0), run.get("gold", 0)])
		"archive":
			view.append(profile.get("receipts", {}))
			for item: Dictionary in run.get("items", {}).values():
				view.append([item.id, item.location, item.content_id])
			for building: Dictionary in _manifest_buildings().values():
				view.append([building.id, building.kind, building.form])
	return str(view.hash())


func prepare_backpack() -> void:
	if not is_instance_valid(_backpack):
		_mark_backpack("setup begin")
		_setup_backpack()
		_mark_backpack("setup end")
	var grid_parent: Control = _field_backpack if _compact_backpack() else _backpack
	if _bag_grid.get_parent() != grid_parent:
		_bag_grid.reparent(grid_parent, false)
		if grid_parent == _backpack:
			_backpack.move_child(_bag_grid, 1)
		else:
			_field_backpack.refresh_copy(Controls.caption(&"reload"))
		_bag_signature = ""
	var run: Dictionary = host.run
	var items: Dictionary = run.get("items", {})
	var near_boxes := _nearby_contents(items)
	var rows: Array = [host.phase, _selected, run.get("equipped", {})]
	for item: Dictionary in items.values():
		if item.location in ["bag", "capacity", "equipped"]:
			rows.append(item)
	rows.append(near_boxes)
	var signature := str(rows.hash())
	if signature == _bag_signature:
		return
	_mark_backpack("rebuild begin")
	_bag_signature = signature
	_update_backpack(items, run, near_boxes)
	_mark_backpack("rebuild end")


func _setup_backpack() -> void:
	_backpack = _column(_pages, 9)
	_backpack.hide()
	_bag_count = _label(_backpack, "", 20, DIM)
	_bag_grid = _new_grid(_backpack, "bag")
	# Expanded cells can carry one item in addition to the expansion card itself.
	var maximum_tokens := 2 * Pack.PACK_LIMIT - Pack.pack_cells({}).size()
	for index: int in maximum_tokens:
		_add_grid_token(_bag_grid)
	_bag_detail = _label(_backpack, "", 20)
	_bag_actions = HFlowContainer.new()
	_backpack.add_child(_bag_actions)
	for action: Array in [["rotate", "旋转"], ["arm", "选择落点"], ["equip", "装备"],
			["unequip", "卸下"], ["contract", "收回扩容格"], ["store", "存仓"], ["drop", "放下"]]:
		var kind := String(action[0])
		var source := String(action[1])
		var control := _button(_bag_actions, "", _backpack_action.bind(kind), kind == "arm")
		_bind_locale_text(control, &"text", func() -> String: return OfficeText.line(source))
		_bag_buttons[kind] = control
	_bag_buttons.drop.icon = TRASH_ICON
	_bag_buttons.drop.expand_icon = true
	_keep_inventory_art_colors(_bag_buttons.drop)
	_bind_locale_text(_bag_buttons.drop, &"tooltip_text", func() -> String: return OfficeText.line("放到地面，可再次拾取。"))
	_bag_expansion_hint = _locale_label(_backpack, "拖到带「＋」的格子扩容。也可放在地面作一格储物箱。", 18, DIM)
	var equipment := HFlowContainer.new()
	_backpack.add_child(equipment)
	for slot: String in ["1", "2"]:
		var weapon := _button(equipment, OfficeText.line("副武器位空"), _select_weapon.bind(slot))
		weapon.expand_icon = true
		_bag_weapons.append(weapon)
	var context_scroll := ScrollContainer.new()
	context_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_context_window.add_child(context_scroll)
	_bag_ground = _column(context_scroll, 8)
	_bag_ground.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_prepare_backpack_text()


func _prepare_backpack_text() -> void:
	_mark_backpack("text prepare begin")
	ExpeditionTheme.prepare_label_glyphs(_title, OfficeText.line(PANEL_NAMES.backpack))
	ExpeditionTheme.prepare_label_glyphs(_tabs.get_node("backpack"), OfficeText.line("背包收藏档案仓库×"))
	var starter_summary := "%s   %s" % [PhoneCatalog.name_for("weapon.pistol"), OfficeText.line("∞ · 无需换弹")]
	ExpeditionTheme.prepare_label_glyphs(_bag_weapons[0], starter_summary)
	ExpeditionTheme.prepare_label_glyphs(_bag_weapons[1], OfficeText.line("副武器位空0123456789 /"))
	ExpeditionTheme.prepare_label_glyphs(_bag_count, OfficeText.line("已用 0123456789 / 格"))
	ExpeditionTheme.prepare_label_glyphs(_bag_field_hint, _bag_field_hint.text)
	_mark_backpack("text prepare end")


func _mark_backpack(operation: String) -> void:
	if "capture" in host and host.capture:
		host.capture.mark("backpack " + operation)


func _select_weapon(slot: String) -> void:
	var id := String(host.run.get("equipped", {}).get(slot, ""))
	if not id.is_empty():
		_select(id)


func _update_backpack(items: Dictionary, run: Dictionary, nearby: Array[Dictionary]) -> void:
	var equipped: Dictionary = run.get("equipped", {})
	for copy: Label in [_bag_count, _bag_detail, _bag_expansion_hint, _bag_field_hint]:
		copy.add_theme_color_override("font_color", INVENTORY_INK)
	for kind: String in _bag_buttons:
		_bag_buttons[kind].theme_type_variation = &"DeskPrimary" if kind == "arm" else &"DeskButton"
	for index: int in _bag_weapons.size():
		var control := _bag_weapons[index]
		var weapon: Dictionary = items.get(equipped.get(str(index + 1), ""), {})
		var style: StringName = &"DeskPrimary" if not weapon.is_empty() and _selected == weapon.id else &"DeskButton"
		control.disabled = weapon.is_empty()
		if control.theme_type_variation != style:
			control.theme_type_variation = style
		var id := String(weapon.get("content_id", ""))
		var is_phone := PhoneCatalog.has(id)
		var words := OfficeText.line("副武器位空")
		if not weapon.is_empty():
			var displayed_name := PhoneCatalog.name_for(id) if is_phone else Content.label(id)
			words = "%s   %s" % [displayed_name, ExpeditionTheme.weapon_ammo(weapon, int(run.get("tick", 0)))]
		if control.text != words:
			control.text = words
		var icon := PhoneCatalog.icon_for(id) if is_phone else ExpeditionTheme.icon(ExpeditionTheme.item_icon(weapon))
		if control.icon != icon:
			control.icon = icon
		var tooltip := PhoneCatalog.description_for(id) if is_phone else ""
		if control.tooltip_text != tooltip:
			control.tooltip_text = tooltip
	var occupied := Pack.occupied(items, "bag").size()
	ExpeditionTheme.update_text(_bag_count, OfficeText.line("已用 %d / %d 格") % [occupied, Pack.pack_cells(items).size()])
	_bag_grid.compact = _compact_backpack()
	_sync_grid(_bag_grid, items)
	if _item_tooltip.visible:
		_show_item_tooltip()
	var item: Dictionary = items.get(_selected, {})
	_show_backpack_actions(item)
	_sync_ground_boxes(nearby, item)
	_context_window.visible = _active == "backpack" and _bag_ground.visible and not station_open()


func _show_backpack_actions(item: Dictionary) -> void:
	_bag_detail.visible = not item.is_empty()
	if _bag_detail.visible:
		ExpeditionTheme.update_text(_bag_detail, _describe_item(item))
	var location := String(item.get("location", ""))
	var kind := String(item.get("kind", ""))
	var in_bag := location == "bag"
	var swappable: bool = location == "equipped" and item.get("content_id") != "weapon.pistol"
	var movable := in_bag or location == "capacity" or swappable
	var dimensions := Pack.dimensions(item)
	_bag_buttons.rotate.visible = in_bag and dimensions.x != dimensions.y
	_bag_buttons.arm.visible = in_bag and _can_target(_selected)
	_bag_buttons.equip.visible = in_bag and kind == "weapon"
	_bag_buttons.unequip.visible = swappable
	_bag_buttons.contract.visible = location == "capacity"
	_bag_buttons.store.visible = movable and host.phase == "SHELTER"
	_bag_buttons.drop.visible = movable and host.phase == "FIELD"
	_bag_actions.visible = not item.is_empty()
	_bag_expansion_hint.visible = in_bag and kind == "capacity"


func _backpack_action(action: String) -> void:
	var item: Dictionary = host.run.get("items", {}).get(_selected, {})
	if item.is_empty():
		return
	match action:
		"rotate": _rotate(item, "bag")
		"arm": _arm(item.id)
		"equip": _dispatch("item_equip", {"id": item.id})
		"unequip": _dispatch("item_unequip", {"slot": 2})
		"contract": _dispatch("item_expand", {"id": item.id, "remove": true})
		"store": _dispatch("item_store", {"id": item.id})
		"drop":
			_ask(OfficeText.format("把 %s 放到脚边的地面？", [Content.label(item.content_id)]),
				_dispatch.bind("item_drop", {"id": item.id}))


func _queue_item_tooltip(token: ItemToken) -> void:
	_queue_backpack_hover(token, token.item_id)


func hover_secondary_weapon(control: BaseButton) -> void:
	if is_visible_in_tree() and _compact_backpack():
		_queue_backpack_hover(control, String(host.run.get("equipped", {}).get("2", "")))


func _queue_backpack_hover(control: BaseButton, item_id: String) -> void:
	if (_active != "backpack" and not _home_hover(control)) or item_id.is_empty() or _dragging or not _armed.is_empty():
		return
	if control == _hover_token and item_id == _hover_id:
		return
	_hide_item_tooltip()
	_hover_token = control
	_hover_id = item_id
	_hover_delay.start()


func _show_delayed_item_tooltip() -> void:
	if _hover_token_valid() and _hover_token.is_hovered():
		_show_item_tooltip()
	else:
		_hide_item_tooltip()


func _show_item_tooltip() -> void:
	if _home_hover(_hover_token):
		_show_home_tooltip()
		return
	var item: Dictionary = host.run.get("items", {}).get(_hover_id, {})
	if not _hover_token_valid() or item.is_empty() or _dragging or not _armed.is_empty():
		_hide_item_tooltip()
		return
	var lines := _item_description(item)
	var action := _hover_item_action(item)
	var blocked: bool = action == "equip" and host.run.get("equipped", {}).has("2")
	var captions := {"equip": "装备", "unequip": "卸下", "contract": "收回扩容格", "arm": "使用"}
	var caption := OfficeText.line(captions[action]) if captions.has(action) else ""
	var detail := lines[1] + ("\n" + OfficeText.line("请先卸下当前副武器。") if blocked else "")
	var tooltip_scale := _bag_grid.edge / 56.0 if _compact_backpack() else _ui_scale
	if not _item_tooltip.visible:
		# Capture the pointer once so the player can move into the paper to click an action.
		_hover_cursor = _pointer_position
	_item_tooltip.show_item(lines[0], detail, caption, blocked, tooltip_scale, size - Vector2(16, 16))
	var to_panel := get_global_transform_with_canvas().affine_inverse()
	var origin: Vector2
	if _compact_backpack():
		origin = to_panel * _hover_cursor - _item_tooltip.size
	else:
		var anchor := to_panel * _hover_token.get_global_transform_with_canvas()
		origin = anchor * Vector2(_hover_token.size.x, 0) + Vector2(8, 0)
		if origin.x + _item_tooltip.size.x > size.x - 8:
			origin.x = anchor.origin.x - _item_tooltip.size.x - 8
	_item_tooltip.position = origin.clamp(Vector2(8, 8), size - _item_tooltip.size - Vector2(8, 8))


func _hover_token_valid() -> bool:
	if not (is_instance_valid(_hover_token) and _hover_token.is_visible_in_tree()):
		return false
	if _home_hover(_hover_token):
		return _hover_token.item_id == _hover_id
	if not (is_visible_in_tree() and _active == "backpack"):
		return false
	if _hover_token is ItemToken:
		return _hover_token.item_id == _hover_id
	return host.run.get("equipped", {}).get("2", "") == _hover_id


func _item_tooltip_pointer_area() -> Rect2:
	var card := _item_tooltip.get_global_transform_with_canvas() * Rect2(Vector2.ZERO, _item_tooltip.size)
	if not _hover_token_valid():
		return card
	var token := _hover_token.get_global_transform_with_canvas() * Rect2(Vector2.ZERO, _hover_token.size)
	return token.merge(card)


func _hide_item_tooltip() -> void:
	_hover_delay.stop()
	_item_tooltip.hide()
	if _home_tooltip:
		_home_tooltip.hide()
	_hover_token = null
	_hover_id = ""


func _home_hover(token: BaseButton) -> bool:
	return _home_inventory_active and not visible and is_instance_valid(token) and token is ItemToken \
		and (token.get_parent() as GridTarget).home_card and not _home_item_menu.visible


func _show_home_tooltip() -> void:
	var token := _hover_token as ItemToken
	var inventory: Dictionary = host.profile.get("warehouse", {}) if token.item_area == "warehouse" else host.run.get("items", {})
	var item: Dictionary = inventory.get(token.item_id, {})
	if item.is_empty() or _dragging:
		_hide_item_tooltip()
		return
	var lines := _item_description(item)
	var factor := token.get_global_transform_with_canvas().get_scale().x
	var available := size - Vector2(16, 16)
	# Narrow the paper near the left edge when there is room to keep the tip on
	# the pointer. Below this width, preserve legibility and clamp the paper.
	available.x = minf(available.x, maxf(192.0 * factor, _pointer_position.x - 8.0))
	_home_tooltip.show_item(lines[0], lines[1], "", false, factor, available)
	_place_home_tooltip(_pointer_position)


func _place_home_tooltip(point: Vector2) -> void:
	_home_tooltip.position = (point - _home_tooltip.size).clamp(Vector2(8, 8), size - _home_tooltip.size - Vector2(8, 8))


func _hover_item_action(item: Dictionary) -> String:
	if _compact_backpack() and item.get("location") == "capacity":
		return "contract"
	if _compact_backpack() and item.get("location") == "equipped" and host.run.get("equipped", {}).get("2", "") == item.id:
		return "unequip"
	if item.get("location") != "bag":
		return ""
	if _can_target(item.id):
		return "arm"
	return "equip" if item.get("kind") == "weapon" else ""


func _use_hovered_item() -> void:
	var item: Dictionary = host.run.get("items", {}).get(_hover_id, {})
	if not _item_tooltip.visible or not _hover_token_valid() or item.is_empty():
		_hide_item_tooltip()
		return
	var action := _hover_item_action(item)
	_hide_item_tooltip()
	if not action.is_empty():
		_select(item.id)
		_backpack_action(action)


func _drop_into_trash(data: Dictionary) -> void:
	var item := _drag_item(data)
	if _compact_backpack() and not item.is_empty() and item.location == "bag":
		_dispatch("item_drop", {"id": item.id, "stack": data.get("stack", false)})


func _nearby_contents(items: Dictionary) -> Array[Dictionary]:
	var nearby: Array[Dictionary] = []
	if host.phase != "FIELD":
		return nearby
	for item: Dictionary in items.values():
		if not Content.item_available(item) or item.location not in ["ground", "container_ground"] or not _nearby(item.position):
			continue
		if host.has_method("accessible_point") and not host.accessible_point(host.point(host.run.player), host.point(item.position), Growth.COLLECT_DISTANCE):
			continue
		if item.location == "ground":
			nearby.append({"drop": item})
			continue
		var inside := {}
		for contents: Dictionary in items.values():
			if contents.get("container_id", "") == item.id and Content.item_available(contents):
				inside = contents
				break
		nearby.append({"id": item.id, "inside": inside})
	return nearby


func _sync_ground_boxes(nearby: Array[Dictionary], selected: Dictionary) -> void:
	var eligible: bool = selected.get("location") == "bag" and Pack.dimensions(selected) == Vector2i.ONE
	var signature := str([nearby, _selected if eligible else ""].hash())
	if signature == _bag_ground_signature:
		return
	_bag_ground_signature = signature
	for child: Node in _bag_ground.get_children():
		_bag_ground.remove_child(child)
		child.queue_free()
	_bag_ground.visible = not nearby.is_empty()
	var has_drops := false
	if _bag_ground.visible:
		_label(_bag_ground, OfficeText.line("附近物资"), 27, TEAL)
	for box: Dictionary in nearby:
		if box.has("drop"):
			has_drops = true
			var item: Dictionary = box.drop
			_label(_bag_ground, _growth.ground_item_info(item, host.run, host.profile), 20, DIM)
			continue
		var line := _row(_bag_ground)
		var inside: Dictionary = box.inside
		if inside.is_empty():
			_label(line, OfficeText.line("地面箱为空"), 19, DIM)
			if eligible:
				_button(line, OfficeText.line("存入所选物品"), _dispatch.bind("container_store", {"id": selected.id, "container_id": box.id}))
		else:
			_label(line, OfficeText.line("箱内 · ") + Content.label(inside.content_id), 19, DIM)
			_button(line, OfficeText.line("取出"), _dispatch.bind("container_take", {"id": inside.id, "container_id": box.id}))
	if has_drops:
		_button(_bag_ground, OfficeText.line("拾取附近物资"), _dispatch.bind("collect_nearby", {}), true)


func _build_grid(items: Dictionary, area: String) -> void:
	var surface := _new_grid(_body, area)
	_sync_grid(surface, items)


func _new_grid(parent: Control, area: String) -> GridTarget:
	var surface := GridTarget.new()
	surface.panels = self
	surface.area = area
	parent.add_child(surface)
	surface.setup_preview()
	return surface


func _sync_grid(surface: GridTarget, items: Dictionary) -> void:
	var area := surface.area
	var dimensions := Pack.PACK_SIZE if area == "bag" else Pack.WAREHOUSE_SIZE
	var active := Pack.pack_cells(items) if area == "bag" else {}
	var expansion_targets := Pack.expansion_targets(active)
	var extent := Vector2i.ONE
	var cells: Dictionary = {}
	for y: int in dimensions.y:
		for x: int in dimensions.x:
			var cell := Vector2i(x, y)
			var usable := area == "warehouse" or active.has(cell)
			if not usable and not expansion_targets.has(cell):
				continue
			cells[cell] = usable
			extent = Vector2i(maxi(extent.x, x + 1), maxi(extent.y, y + 1))
	if surface.compact or (surface.home_card and area == "bag"):
		extent = extent.max(Vector2i(4, 4))
	var available := maxf(180.0, _window_width - 48.0 * _ui_scale)
	var paper := area == "bag" or surface.home_card
	var edge := minf((72.0 if paper else 82.0) * _ui_scale, floorf(available / float(extent.x)))
	if surface.home_card:
		edge = minf(224.0 / float(extent.x), 224.0 / float(extent.y))
	elif surface.compact:
		var left_inset := 32.0
		if station_open():
			left_inset = _station.position.x + _station.size.x * _station.scale.x + 20.0 * _backpack_board_scale
			left_inset = clampf(left_inset, 32.0, maxf(32.0, _backpack_anchor.x - 32.0))
		var unit := _field_backpack.place_card(extent, _backpack_board_scale * _ui_scale, _backpack_anchor, size, left_inset)
		surface.position = Vector2(16, 16) * unit
		edge = 56.0 * unit
	surface.set_slots(cells, extent, edge, 1.0 if surface.home_card else _ui_scale, paper)
	var count := 0
	var shared := {}
	var occupied := Pack.occupied(items, "bag") if surface.compact else {}
	for item: Dictionary in items.values():
		if not Content.item_available(item) or item.location not in [area, "capacity"] or (item.location == "capacity" and area != "bag"):
			continue
		if item.location == "capacity" and occupied.has(Pack.cell_of(item)):
			continue
		var stack_size := Pack.stack_members(items, item).size()
		if stack_size > 1:
			var cell := Pack.cell_of(item)
			if shared.has(cell):
				continue
			shared[cell] = true
		var token := _add_grid_token(surface) if count == surface.tokens.size() else surface.tokens[count]
		_present_grid_token(token, item, surface)
		token.stack_size = stack_size
		token.queue_redraw()
		count += 1
	for index: int in range(count, surface.tokens.size()):
		var token := surface.tokens[index]
		token.item_id = ""
		token.hide()


func _add_grid_token(surface: GridTarget) -> ItemToken:
	var token := ItemToken.new()
	token.panels = self
	token.item_area = surface.area
	token.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_style_button(token, false, ExpeditionTheme.SMALL)
	for state: String in ["font_color", "font_hover_color", "font_pressed_color", "font_hover_pressed_color", "font_focus_color"]:
		token.add_theme_color_override(state, Color.TRANSPARENT)
	surface.add_child(token)
	surface.tokens.append(token)
	token.pressed.connect(token.activate)
	token.mouse_entered.connect(token.queue_redraw)
	token.mouse_exited.connect(token.queue_redraw)
	if surface.area == "bag" or surface.home_card:
		token.mouse_entered.connect(_queue_item_tooltip.bind(token))
	token.hide()
	var contents := VBoxContainer.new()
	contents.mouse_filter = Control.MOUSE_FILTER_IGNORE
	contents.alignment = BoxContainer.ALIGNMENT_CENTER
	contents.add_theme_constant_override("separation", 4)
	token.add_child(contents)
	contents.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	contents.offset_left = 4.0
	contents.offset_right = -4.0
	token.item_image = TextureRect.new()
	token.item_image.mouse_filter = Control.MOUSE_FILTER_IGNORE
	token.item_image.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	token.item_image.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	contents.add_child(token.item_image)
	token.caption = _label(contents, "", ExpeditionTheme.SMALL, INK)
	token.caption.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	token.caption.autowrap_mode = TextServer.AUTOWRAP_OFF
	token.caption.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	token.rarity_badge = _label(token, "", ExpeditionTheme.SMALL, AMBER)
	token.rarity_badge.set_anchors_and_offsets_preset(Control.PRESET_TOP_RIGHT)
	return token


func _present_grid_token(token: ItemToken, item: Dictionary, surface: GridTarget) -> void:
	token.item_id = item.id
	var edge := surface.edge
	var is_expansion: bool = item.location == "capacity"
	var compact_expansion := (surface.compact or surface.home_card) and is_expansion
	var words := OfficeText.line("扩容格") if is_expansion else _short_label(item)
	if token.text != words:
		token.text = words
		token.caption.text = words
	token.tooltip_text = "" if surface.area == "bag" or surface.home_card else _describe_item(item)
	var style: StringName = &"SelectedItemButton" if _selected == item.id else &"ItemButton"
	token.paper = surface.paper and not is_expansion
	token.paper_selected = _selected == item.id
	token.paper_rotated = bool(item.get("rotated", false)) and item.kind != "base"
	if token.paper or compact_expansion:
		style = &"PaperItemButton"
	if token.theme_type_variation != style:
		token.theme_type_variation = style
	var footprint := Pack.dimensions(item, bool(item.get("rotated", false)))
	var origin := Vector2(Pack.cell_of(item)) * edge
	token.item_image.visible = not is_expansion
	token.item_image.texture = ExpeditionTheme.icon(ExpeditionTheme.item_icon(item))
	token.item_image.get_parent().visible = not token.paper and not compact_expansion
	token.backpack_art = BackpackArt.for_item(item) if token.paper else null
	token.paper_texture = token.backpack_art
	if token.paper_texture == null:
		token.paper_texture = BUILD_ICONS.get(item.kind) if BUILD_ICONS.has(item.kind) else token.item_image.texture
	token.paper_tint_icon = not PhoneCatalog.has(String(item.content_id))
	token.caption.visible = not token.paper or token.paper_texture == null
	if token.paper and token.paper_texture == null:
		token.item_image.get_parent().show()
	token.item_image.custom_minimum_size.y = 24.0 * _ui_scale
	token.position = origin
	token.size = Vector2(footprint) * edge - Vector2.ONE * surface.gap()
	if is_expansion and not compact_expansion:
		token.position += Vector2(3, edge - 30.0 * _ui_scale)
		token.size = Vector2(edge - 10, 26.0 * _ui_scale)
	token.z_index = 2 if is_expansion else 0
	var rarity := int(item.get("rarity", 1))
	token.rarity_badge.visible = rarity > 1
	if rarity > 1:
		ExpeditionTheme.update_text(token.rarity_badge, "II" if rarity == 2 else "III")
		token.rarity_badge.offset_left = -token.rarity_badge.get_minimum_size().x - 7.0
		token.rarity_badge.offset_top = 3.0
	token.rarity_badge.add_theme_color_override("font_color", INVENTORY_INK if token.paper else AMBER)
	token.show()
	token.queue_redraw()


func _refresh_station(force: bool) -> void:
	var run: Dictionary = host.run
	var profile: Dictionary = host.profile
	var near := _base_near()
	var delivery := _base_has_delivery(near)
	var delivery_text := _station_delivery_text()
	var research: bool = _station_page == "research"
	var state: Dictionary = run.get("research", {}).get("pools", {}).get(_research_pool, {})
	var price := _growth.research_price(run, _research_pool) if not state.is_empty() else 0
	var gold := int(run.get("gold", 0))
	var locations := {} if research else _inventory_locations()
	var signature := [_station_page, _research_pool, _research_preview, _craft_selected, state, run.get("stats", {}),
		mini(gold, price if research else 20), near, delivery, delivery_text, locations, _station_notice,
		run.get("discovered", {}), profile.get("knowledge", {})].hash()
	if not force and _station_signature == signature:
		return
	_station_signature = signature
	var reason := ""
	var caption := ""
	var action_name := ""
	var selection := ""
	if research:
		var pending := _growth.visible_research_choices(state.get("pending", []))
		var paid := not pending.is_empty()
		_station_rows = _station_research_rows(pending, run, price, delivery)
		selection = _research_preview
		caption = "Research" if OfficeText.locale() == OfficeText.ENGLISH else "研究"
		action_name = OfficeText.line("研究 · %d 金") % price
		if paid:
			reason = OfficeText.line("已支付 %d 金 · %d 个候选") % [int(state.get("paid", 0)), pending.size()]
		elif not near:
			reason = OfficeText.line("靠近完好的基地")
		elif gold < price:
			reason = OfficeText.line("金币还差 %d") % (price - gold)
	else:
		_station_rows = _station_craft_rows(run, profile, near, delivery, locations)
		selection = _craft_selected
		caption = "Craft" if OfficeText.locale() == OfficeText.ENGLISH else "制作"
	var detail: Dictionary = {}
	for entry: Dictionary in _station_rows:
		if detail.is_empty() or entry.id == selection:
			detail = entry
	if not detail.is_empty():
		detail = detail.duplicate()
		if not research:
			reason = detail.reason
			action_name = OfficeText.line("制造 · %d 金") % int(detail.price)
		var notes := PackedStringArray()
		if not _station_notice.is_empty():
			notes.append(OfficeText.render(_station_notice))
		elif not reason.is_empty():
			notes.append(reason)
		if not research and host.run.get("items", {}).get(_delivery_item, {}).get("content_id", "") == detail.id and not delivery_text.is_empty():
			notes.append(delivery_text)
		notes.append(detail.detail)
		detail.detail = "\n".join(notes)
	var ready_hint: String = OfficeText.line("支付后，从本次候选中选择一项。") if research else detail.get("detail", "")
	_station.present(_station_page, _research_pool, _station_rows, selection, detail,
		{"caption": caption, "name": action_name, "disabled": detail.is_empty() or not reason.is_empty(),
			"tooltip": reason if not reason.is_empty() else ready_hint})


func _station_craft_rows(run: Dictionary, profile: Dictionary, near: bool, delivery: bool, locations: Dictionary) -> Array[Dictionary]:
	var rows: Array[Dictionary] = []
	var gold := int(run.get("gold", 0))
	var delivery_reason := OfficeText.line("靠近完好的基地") if not near else (OfficeText.line("腾出基地旁的可达空地") if not delivery else "")
	var consumable_hints := {
		"item.signal": "前往撤离落点使用，启动守点。",
		"item.explosive": "投向已探索位置。",
		"item.repair": "用于修复受损防御设施。",
	}
	for id: String in consumable_hints:
		var detail := OfficeText.line(consumable_hints[id]) + "\n" + OfficeText.format(
			"物品交付到据点旁，关闭后按 %s 拾取。", [Controls.caption(&"interact")])
		rows.append(_craft_entry(id, Content.CONSUMABLES[id], detail, delivery_reason, gold, locations))
	for id: String in Content.FORMS:
		var rule: Dictionary = Content.FORMS[id]
		var known := _growth.knowledge_count(id, run, profile)
		var permanent := _growth.knowledge_count(id, run, profile, false)
		var knowledge := OfficeText.line("蓝图 %d/%d") % [known, Content.KNOWLEDGE_REQUIRED]
		var archive := OfficeText.line("永久掌握") if permanent >= Content.KNOWLEDGE_REQUIRED else OfficeText.line("永久归档 %d/%d") % [permanent, Content.KNOWLEDGE_REQUIRED]
		var reason := knowledge if known < Content.KNOWLEDGE_REQUIRED else ""
		var requirements := PackedStringArray()
		for stat: String in rule.requirements:
			var required := int(rule.requirements[stat])
			var current := int(run.get("stats", {}).get(stat, 0))
			var stat_name := OfficeText.line(Content.STAT_NAMES[stat])
			requirements.append("%s %d/%d" % [stat_name, current, required])
			if reason.is_empty() and current < required:
				reason = OfficeText.line("%s研究还差 %d 级") % [stat_name, required - current]
		var detail := "%s\n%s · %s\n%s" % [OfficeText.line(rule.effect), knowledge, archive, "  ".join(requirements)]
		rows.append(_craft_entry(id, rule.price, detail, reason, gold, locations))
	if Content.ELEMENTS_ENABLED:
		for element: String in Content.ELEMENTS:
			var known := _growth.knowledge_count(element, run, profile)
			var detail := OfficeText.line("元素识读 %d/%d") % [known, Content.KNOWLEDGE_REQUIRED]
			var reason := detail if known < Content.KNOWLEDGE_REQUIRED else ""
			rows.append(_craft_entry("module." + element.get_slice(".", 1), Content.ELEMENT_PRICE, detail, reason, gold, locations))
	return rows


func _craft_entry(id: String, price: int, detail: String, blocked: String, gold: int, locations: Dictionary) -> Dictionary:
	var reason := blocked
	if reason.is_empty() and price > gold:
		reason = OfficeText.line("金币还差 %d") % (price - gold)
	if locations.has(id):
		detail += "\n" + locations[id]
	var icon := "signal" if id == "item.signal" else ExpeditionTheme.item_icon({"content_id": id, "kind": Content.kind_for(id)})
	return {"id": id, "name": Content.label(id), "price": price, "detail": detail, "reason": reason,
		"tooltip": reason if not reason.is_empty() else detail,
		"dimmed": not reason.is_empty(), "icon": icon}


func _station_research_rows(pending: Array, run: Dictionary, price: int, delivery: bool) -> Array[Dictionary]:
	var rows: Array[Dictionary] = []
	var choices: Array = pending
	if choices.is_empty():
		choices = Content.POOLS[_research_pool].map(func(id: String) -> Dictionary: return {"id": id})
	for choice: Dictionary in choices:
		var id := String(choice.id)
		var label := Content.label(id)
		var blocked := ""
		var capped := false
		var rule: Dictionary = Content.RESEARCH.get(id, {})
		var detail := OfficeText.line(String(rule.get("effect", "可接入塔的实体模块")))
		var description := label
		if choice.has("content_id"):
			label = "%s  ×%d" % [Content.label(choice.content_id), int(choice.get("count", 1))]
			description = label
			detail += OfficeText.line(" · 在基地旁领取")
			if not delivery:
				blocked = OfficeText.line("到有空位的完好基地领取")
		elif not String(rule.get("stat", "")).is_empty():
			var stat := String(rule.stat)
			var level := int(run.get("stats", {}).get(stat, 0))
			var cap := int(rule.cap)
			capped = level >= cap
			label += "  Lv.%d" % level
			description = label if capped else label + " → %d" % (level + 1)
			detail = detail if capped else _research_change(stat, level, run, detail)
			detail += "  " + OfficeText.line("上限 %d 级") % cap
		rows.append({"id": id, "name": label, "detail_name": description, "price": price if pending.is_empty() else -1,
			"detail": detail, "tooltip": blocked if not blocked.is_empty() else detail,
			"dimmed": capped or not blocked.is_empty(), "locked": not blocked.is_empty()})
	return rows


func _select_research_pool(pool: String) -> void:
	if pool == _research_pool:
		return
	_research_pool = pool
	_research_preview = ""
	_station_notice.clear()
	_station.reset_scroll()
	_refresh_station(true)


func _activate_station_row(index: int) -> void:
	if index >= _station_rows.size():
		return
	var entry: Dictionary = _station_rows[index]
	_station_notice.clear()
	if _station_page == "workshop":
		_craft_selected = entry.id
	elif not host.run.research.pools[_research_pool].pending.is_empty():
		if _dispatch("research_choose", {"pool": _research_pool, "id": entry.id}).ok:
			_research_preview = entry.id
		return
	else:
		_research_preview = entry.id
	_refresh_station(true)


func _purchase_station_selection() -> void:
	if _station_page == "workshop":
		if not _station_rows.is_empty():
			var id := String(_station_rows[0].id) if _craft_selected.is_empty() else _craft_selected
			_dispatch("craft", {"id": id})
	else:
		if _dispatch("research_buy", {"pool": _research_pool}).ok:
			_research_preview = ""



func _research_change(stat: String, level: int, run: Dictionary, effect: String) -> String:
	if stat in ["vision", "extraction"] and host.has_method("research_choice_value"):
		var before: String = host.research_choice_value(stat, level)
		var after: String = host.research_choice_value(stat, level + 1)
		return "%s · %s → %s" % [effect, before, after]
	if not ("combat" in host) or not is_instance_valid(host.combat) or stat not in ["attack", "range", "speed", "production"]:
		return effect
	var upgraded := run.duplicate()
	upgraded.stats = run.stats.duplicate()
	upgraded.stats[stat] = level + 1
	if stat == "production":
		return OfficeText.line("%s · %d → %d 经费/秒") % [
			effect, host.combat.structures.base_production_rate(run), host.combat.structures.base_production_rate(upgraded)]
	var tower := {"form": "form.basic", "highland": false, "high_hp": 0}
	var old_values: Dictionary = host.combat.structures.tower_stats(tower, run)
	var new_values: Dictionary = host.combat.structures.tower_stats(tower, upgraded)
	var field: String = {"attack": "damage", "range": "range", "speed": "cooldown"}[stat]
	var scale := 1.0 / Engine.physics_ticks_per_second if stat == "speed" else 1.0
	var unit: String = {"attack": OfficeText.line("伤害"), "range": OfficeText.line("格"), "speed": OfficeText.line("秒")}[stat]
	return OfficeText.line("%s · 基础塔 %s → %s %s") % [effect,
		String.num(float(old_values[field]) * scale, 3), String.num(float(new_values[field]) * scale, 3), unit]


func _base_near() -> bool:
	return host.phase == "FIELD" and (not host.has_method("near_base") or host.near_base())


func _base_has_delivery(near: bool) -> bool:
	if not near:
		return false
	if not host.has_method("base_delivery"):
		return true
	var point: Vector3 = host.base_delivery(host.point(host.run.get("player", [])))
	return point.is_finite()


func _inventory_locations() -> Dictionary:
	var counts: Dictionary = {}
	var owned_locations := {"bag": OfficeText.line("背包"), "warehouse": OfficeText.line("仓库"), "staging": OfficeText.line("暂存"), "ground": OfficeText.line("可见地面")}
	for item_set: Dictionary in [host.run.get("items", {}), host.profile.get("warehouse", {}), host.profile.get("staging", {})]:
		for item: Dictionary in item_set.values():
			var id := String(item.content_id)
			var location := String(item.location)
			if not owned_locations.has(location):
				continue
			if not Content.item_available(item) or (not Content.CONSUMABLES.has(id) and not Content.FORMS.has(id) and not id.begins_with("module.")):
				continue
			if location == "ground" and not _visible_ground(item):
				continue
			if not counts.has(id):
				counts[id] = {}
			counts[id][location] = int(counts[id].get(location, 0)) + 1
	var result: Dictionary = {}
	for id: String in counts:
		var places: PackedStringArray = []
		for location: String in counts[id]:
			places.append("%s ×%d" % [owned_locations[location], int(counts[id][location])])
		result[id] = "  ·  ".join(places)
	return result


func _visible_ground(item: Dictionary) -> bool:
	return host.phase == "FIELD" and "world" in host and is_instance_valid(host.world) \
		and host.world.is_position_visible(host.point(item.position))


func _card(parent: Control, variant: StringName = &"QuietSurface") -> VBoxContainer:
	var panel := PanelContainer.new()
	panel.theme_type_variation = variant
	panel.mouse_filter = Control.MOUSE_FILTER_PASS
	parent.add_child(panel)
	return _column(panel, 5)


func _build_warehouse() -> void:
	var profile: Dictionary = host.profile
	var run: Dictionary = host.run
	var warehouse: Dictionary = profile.get("warehouse", {})
	var staging := _growth.visible_staging(profile)
	var shelter: bool = host.phase == "SHELTER"
	var mode_label := _section(_body, OfficeText.line("已用 %d / %d 格") % [
		Pack.occupied(warehouse, "warehouse").size(), Pack.WAREHOUSE_SIZE.x * Pack.WAREHOUSE_SIZE.y])
	_button(mode_label, OfficeText.line("打开背包"), show_panel.bind("backpack"))
	if not staging.is_empty():
		_section(_body, OfficeText.line("待整理 · %d 件") % staging.size())
		for item: Dictionary in staging:
			var row := _row(_body)
			var name_label := _label(row, Content.label(item.content_id), 19)
			name_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			_button(row, OfficeText.line("入库"), _dispatch.bind("item_store", {"id": item.id})).disabled = not shelter
			_button(row, OfficeText.line("处置"), _confirm_discard.bind(item)).disabled = not shelter
	_build_grid(warehouse, "warehouse")
	if shelter and warehouse.has(_selected):
		var item: Dictionary = warehouse[_selected]
		_label(_body, _describe_item(item), 20)
		var actions := HFlowContainer.new()
		_body.add_child(actions)
		_button(actions, OfficeText.line("取入背包"), _dispatch.bind("item_take", {"id": item.id}), true)
		if Pack.dimensions(item).x != Pack.dimensions(item).y:
			_button(actions, OfficeText.line("旋转"), _rotate.bind(item, "warehouse"))
		var cost := _growth.repair_price(item)
		if cost > 0:
			var b := _button(actions, OfficeText.line("整修 · %d 金") % cost, _dispatch.bind("shelter_repair", {"id": item.id}))
			b.disabled = int(run.get("gold", 0)) < cost
			var state: Dictionary = item.state
			b.tooltip_text = OfficeText.line("恢复真实耐久 %.1f · 高地额度 %.1f") % [
				float(state.get("max_hp", 0)) - float(state.get("hp", 0)),
				float(state.get("high_max", 0)) - float(state.get("high_hp", 0)),
			]
		_button(actions, OfficeText.line("处置"), _confirm_discard.bind(item))


func _build_maintenance() -> void:
	var run: Dictionary = host.run
	var gold := int(run.get("gold", 0))
	var shelter: bool = host.phase == "SHELTER"
	var health := float(run.get("hp", 0.0))
	var maximum := float(run.get("max_hp", 0.0))
	_label(_body, OfficeText.line("经费数量 · %d") % gold, 20, AMBER)
	var medic := _card(_body)
	var row := _section(medic, OfficeText.line("生命 %s / %s") % [String.num(health, 1), String.num(maximum, 1)])
	var cost := Content.SHELTER_HEAL_COST
	var heal := _button(row, OfficeText.line("治疗 · %d 金") % cost, _dispatch.bind("shelter_heal", {}))
	var reason := ""
	if not shelter:
		reason = OfficeText.line("返回安全屋后可以治疗")
	elif health >= maximum:
		reason = OfficeText.line("目前无需治疗")
	elif gold < cost:
		reason = OfficeText.line("金币还差 %d") % (cost - gold)
	heal.disabled = not reason.is_empty()
	var restores := minf(maximum - health, maximum * Content.SHELTER_HEAL_FRACTION)
	_label(medic, reason if not reason.is_empty() else OfficeText.line("恢复 %s 点生命") % String.num(restores, 1), 18, DIM)
	var damaged := 0
	for item: Dictionary in host.profile.get("warehouse", {}).values():
		var repair_cost := _growth.repair_price(item)
		if repair_cost <= 0:
			continue
		damaged += 1
		var repairs := _card(_body)
		var item_line := _section(repairs, Content.label(item.content_id))
		var repair := _button(item_line, OfficeText.line("整修 · %d 金") % repair_cost, _dispatch.bind("shelter_repair", {"id": item.id}))
		repair.disabled = not shelter or gold < repair_cost
		var detail := OfficeText.line("金币还差 %d") % (repair_cost - gold) if gold < repair_cost else _describe_item(item)
		_label(repairs, detail, 18, DIM)
	if damaged == 0:
		_label(_body, OfficeText.line("仓库没有需要整修的设施。"), 20, DIM)


func _can_use_device_research() -> bool:
	return host.phase == "SHELTER" \
		and (not host.has_method("can_use_device_research") or bool(host.can_use_device_research()))


func _build_shelter_research() -> void:
	var profile: Dictionary = host.profile
	var run: Dictionary = host.run
	var allowed := _can_use_device_research()
	_label(_body, OfficeText.line("永久备弹研究"), 22, TEAL)
	for id: String in PhoneCatalog.IDS:
		var status := _growth.device_research_status(id, run, profile)
		var card := _card(_body)
		card.name = "DeviceResearch" + id.get_slice(".", 1).capitalize().replace(" ", "")
		var identity := _device_identity(card, id)
		_label(identity, PhoneCatalog.role_for(id), 18, AMBER)
		if status.default_owned:
			_label(card, OfficeText.line("已解锁 · 标配") + "  ·  " + OfficeText.line("∞ · 无需换弹"), 18, TEAL)
			continue
		var parts: Array = status.parts
		_label(card, OfficeText.line("归档组件 %d/%d") % [int(status.archived_count), parts.size()], 19, INK)
		for part: Dictionary in parts:
			var part_id := String(part.id)
			var row := _row(card, 6)
			row.name = "Part" + part_id.get_slice(".", 2).capitalize()
			_entry_icon(row, PhoneCatalog.component_icon_for(part_id), 26.0)
			_entry_name(row, Content.label(part_id), 17)
			var archived := bool(part.archived)
			var label := _label(row, OfficeText.line("已归档") if archived else OfficeText.line("尚未归档"), 16, TEAL if archived else DIM)
			label.name = "PartArchiveStatus"
		_label(card, OfficeText.line("无限备用耗材。弹匣容量和装填时间不变。"), 17, DIM)
		if status.unlimited and not status.legacy_claim:
			_label(card, OfficeText.line("已完成研究"), 19, TEAL).name = "ResearchComplete"
			continue
		var source := "领取旧版冲锋枪" if status.legacy_claim else "永久研究"
		var research := _button(card, OfficeText.line(source), _dispatch.bind("shelter_upgrade_weapon", {"weapon": id}), true)
		research.name = "ResearchDevice"
		research.disabled = not status.can_research or not allowed
		if status.legacy_claim and allowed and not status.can_research and run.get("equipped", {}).has("2"):
			research.tooltip_text = OfficeText.line("请先腾出副武器位。")
		if research.disabled and not status.legacy_claim and int(status.archived_count) < parts.size():
			_label(card, OfficeText.line("需先归档三个不同组件。"), 16, AMBER)


func _build_collection() -> void:
	var run: Dictionary = host.run
	var profile: Dictionary = host.profile
	var packed := _knowledge_in_pack(run)
	var table := GridContainer.new()
	table.name = "CollectionProgress"
	table.columns = 4
	table.add_theme_constant_override("h_separation", 8)
	table.add_theme_constant_override("v_separation", 7)
	_body.add_child(table)
	_collection_cell(table, "", INK).custom_minimum_size.x = roundf(_window_width * 0.38)
	_collection_cell(table, OfficeText.line("永久归档"), TEAL, 15)
	_collection_cell(table, OfficeText.line("本次识读"), AMBER, 15)
	_collection_cell(table, OfficeText.line("携带 / 增量"), DIM, 15)
	_collection_group(table, OfficeText.line("塔型"))
	for id: String in Content.FORMS:
		_collection_blueprint(table, id, run, profile, packed)
	if Content.ELEMENTS_ENABLED:
		_collection_group(table, OfficeText.line("元素"))
		for id: String in Content.ELEMENTS:
			_collection_blueprint(table, id, run, profile, packed)
	_collection_group(table, OfficeText.line("通讯设备"))
	for id: String in PhoneCatalog.IDS:
		var status := _growth.device_research_status(id, run, profile)
		if status.parts.is_empty():
			continue
		_collection_group(table, PhoneCatalog.name_for(id), PhoneCatalog.icon_for(id))
		var parts: Array = status.parts
		for index in parts.size():
			var part: Dictionary = parts[index]
			var part_id := String(part.id)
			var compact := OfficeText.line("组件 %s") % Content.COMPONENT_MARKS[index]
			_collection_row(table, part_id, int(part.archived), int(part.discovered), 1,
				int(part.carried), int(part.increment), PhoneCatalog.component_icon_for(part_id), compact)
	for id: String in profile.get("titles", {}):
		_label(_body, Content.label(id), 20, TEAL)


func _collection_blueprint(table: GridContainer, id: String, run: Dictionary, profile: Dictionary, packed: Dictionary) -> void:
	var cap := Content.KNOWLEDGE_REQUIRED
	var archived := mini(cap, _growth.knowledge_count(id, run, profile, false))
	var observed := mini(cap, run.get("discovered", {}).get(id, {}).size())
	var carried: Array = packed.get(id, [])
	var seal: Dictionary = profile.get("knowledge", {}).get(id, {})
	var increment := 0
	for source: String in carried:
		if not seal.has(source):
			increment += 1
	_collection_row(table, id, archived, observed, cap, carried.size(), increment)


func _collection_group(table: GridContainer, title: String, texture: Texture2D = null) -> void:
	var row := _row(table, 5)
	row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	if texture != null:
		_entry_icon(row, texture, 23.0)
	_entry_name(row, title, 18, TEAL)
	for index: int in range(3):
		_collection_cell(table, "", TEAL)


func _collection_row(table: GridContainer, id: String, archived: int, observed: int, cap: int,
		carried: int, increment: int, texture: Texture2D = null, compact: String = "") -> void:
	var row := _row(table, 5)
	row.name = id.replace(".", "_")
	row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	if texture != null:
		_entry_icon(row, texture, 21.0)
	var full_name := Content.label(id)
	if not compact.is_empty():
		row.tooltip_text = full_name
	_entry_name(row, full_name if compact.is_empty() else compact, 17)
	_collection_cell(table, "%d/%d" % [archived, cap], TEAL if archived == cap else INK).name = String(row.name) + "_archived"
	_collection_cell(table, "%d/%d" % [observed, cap], AMBER if observed > 0 else DIM).name = String(row.name) + "_observed"
	_collection_cell(table, "%d / %d" % [carried, increment], INK if carried > 0 else DIM).name = String(row.name) + "_carried"


func _device_possession(run: Dictionary, profile: Dictionary) -> Dictionary:
	var possession: Dictionary = {}
	for inventory: Dictionary in [run.get("items", {}), profile.get("warehouse", {}), profile.get("staging", {})]:
		for item: Dictionary in inventory.values():
			var priority := int(DEVICE_LOCATION_PRIORITY.get(item.get("location", ""), 0))
			if priority == 0:
				continue
			var id := String(item.get("content_id", ""))
			if PhoneCatalog.has(id) and priority > int(possession.get(id, 0)):
				possession[id] = priority
	return possession


func _build_devices() -> void:
	var profile: Dictionary = host.profile
	var run: Dictionary = host.run
	var possession := _device_possession(run, profile)
	for id: String in PhoneCatalog.IDS:
		var status := _growth.device_research_status(id, run, profile)
		var card := _card(_body)
		card.name = id.get_slice(".", 1)
		var identity := _device_identity(card, id)
		var rank := int(possession.get(id, 0))
		var label_key: String = DEVICE_POSSESSION_LABELS[rank]
		if rank == 0:
			if status.default_owned:
				label_key = "已解锁 · 标配"
			elif status.unlimited:
				label_key = "已解锁 · 无限备弹"
		_label(identity, OfficeText.line(label_key), 18, DIM if label_key == "待发现" else TEAL)
		if rank > 0 and status.unlimited and not status.default_owned:
			_label(identity, OfficeText.line("已研究 · 无限备弹"), 17, TEAL)
		_label(card, PhoneCatalog.role_for(id), 18, AMBER)
		_label(card, PhoneCatalog.description_for(id), 18, DIM)


func _device_identity(card: VBoxContainer, id: String) -> VBoxContainer:
	var row := _row(card, 8)
	_entry_icon(row, PhoneCatalog.icon_for(id), 40.0)
	var identity := _column(row, 1)
	identity.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_label(identity, PhoneCatalog.name_for(id), 23, TEAL)
	return identity


func _entry_icon(parent: Control, texture: Texture2D, extent: float) -> void:
	var icon := TextureRect.new()
	icon.texture = texture
	icon.custom_minimum_size = Vector2.ONE * extent * _ui_scale
	icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	icon.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
	parent.add_child(icon)


func _entry_name(row: HBoxContainer, text: String, point_size: int, hue: Color = INK) -> void:
	var item := _label(row, text, point_size, hue)
	item.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	item.size_flags_horizontal = Control.SIZE_EXPAND_FILL


func _collection_cell(table: GridContainer, value: String, color: Color, point_size: int = 17) -> Label:
	var label := _label(table, value, point_size, color)
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	return label


func _build_archive() -> void:
	var phase := String(host.phase)
	var row := HFlowContainer.new()
	_body.add_child(row)
	_button(row, OfficeText.line("导出完整 JSON"), _open_file.bind(false), true)
	var importer := _button(row, OfficeText.line("导入 JSON"), _open_file.bind(true))
	importer.disabled = phase == "FIELD"
	if phase != "FIELD" or not host.run.has("items"):
		var receipt_id := String(host.run.get("map_instance_id", "")) + "/extract"
		var receipt: Dictionary = host.profile.get("receipts", {}).get(receipt_id, {})
		if not receipt.is_empty():
			_section(_body, OfficeText.line("已带回 · 第 %d 阶") % int(receipt.tier))
			var returned := PackedStringArray()
			for raw_label in receipt.get("returned", []):
				if not Content.legacy_element_label(str(raw_label)):
					returned.append(OfficeText.display(str(raw_label)))
			_label(_body, OfficeText.line("、").join(returned) if not returned.is_empty() else OfficeText.line("无随身实物"), 20)
			_label(_body, OfficeText.line("仓库 %d 件 · 暂存 %d 件 · 遗留 %d 件") % [
				receipt.get("stored", []).size(), receipt.get("staged", []).size(), int(receipt.get("left_count", 0))], 19, DIM)
			_list_knowledge(receipt.get("new_knowledge", {}), OfficeText.line("已永久归档"))
		_label(_body, OfficeText.line("确认导入后会切换档案。当前档案和导入原件均保留恢复副本。"), 19, DIM)
		return
	var manifest := _growth.settlement_preview(host.run, host.profile, _manifest_buildings())
	_section(_body, OfficeText.line("登机并保存后可带回"))
	if manifest.carried.is_empty():
		_label(_body, OfficeText.line("暂无携带实物"), 19, DIM)
	for item: Dictionary in manifest.carried:
		_label(_body, _describe_item(item), 19)
	_list_knowledge(manifest.new_knowledge, OfficeText.line("可归档增量"))
	_section(_body, OfficeText.line("留在本图 · %d 件") % manifest.left.size())
	for item: Dictionary in manifest.left:
		_label(_body, _left_item_label(item), 18, DIM)


func _list_knowledge(knowledge: Dictionary, heading: String) -> void:
	var visible_ids := knowledge.keys().filter(Content.content_available)
	if visible_ids.is_empty():
		return
	_section(_body, heading)
	for id: String in visible_ids:
		_label(_body, "%s ×%d" % [Content.label(id), int(knowledge[id])], 19, DIM)


func _manifest_buildings() -> Dictionary:
	return host.combat.structures.by_id if host.phase == "FIELD" and is_instance_valid(host.combat) else {}


func _left_item_label(item: Dictionary) -> String:
	if item.location == "container_ground":
		return OfficeText.line("地面箱")
	if item.location == "deployed":
		match item.kind:
			"tower": return Content.label(item.state.get("form", "form.basic"))
			"wall": return OfficeText.line("围墙")
			"base": return OfficeText.line("基地")
	return Content.label(item.content_id)


func _knowledge_in_pack(run: Dictionary) -> Dictionary:
	var result := {}
	for item: Dictionary in run.get("items", {}).values():
		if item.kind in Growth.KNOWLEDGE_KINDS and item.location == "bag":
			if not result.has(item.content_id):
				result[item.content_id] = []
			result[item.content_id].append(item.source_id)
	return result


func _select(id: String) -> void:
	_selected = id
	_queue_refresh(true)


func _rotate(item: Dictionary, area: String) -> void:
	var cell := Pack.cell_of(item)
	_dispatch("item_move", {"id": item.id, "area": area, "x": cell.x, "y": cell.y, "rotated": not bool(item.get("rotated", false))})


func _arm(id: String) -> void:
	if not _can_target(id):
		return
	_armed = id
	_target.mouse_filter = Control.MOUSE_FILTER_STOP
	_show_notice(OfficeText.line("在场景中选择落点 · 右键取消"))


func _can_target(id: String) -> bool:
	if not is_instance_valid(host) or String(host.phase) != "FIELD":
		return false
	var item: Dictionary = host.run.get("items", {}).get(id, {})
	return not item.is_empty() and item.location == "bag" and item.kind in WORLD_ITEMS


func _world_target_allowed(screen: Vector2) -> bool:
	if blocks_world_pointer(screen):
		return false
	if "hud" in host and is_instance_valid(host.hud) and "field" in host.hud and is_instance_valid(host.hud.field):
		if host.hud.has_method("blocks_world_pointer"):
			return not host.hud.blocks_world_pointer(screen)
		for control: Node in host.hud.field.get_children():
			if (control is Control and control.mouse_filter != Control.MOUSE_FILTER_IGNORE
					and control.is_visible_in_tree() and control.get_global_rect().has_point(screen)):
				return false
	return true


func _apply_world(id: String, position: Vector2) -> void:
	if not _can_target(id) or not _world_target_allowed(position):
		return
	_armed = ""
	var item: Dictionary = host.run.items[id]
	_target.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var action := "container_place" if item.kind == "capacity" else "item_use"
	_dispatch(action, {"id": id, "screen_position": position})


func _start_drag(item_id: String, area: String, mouse_position: Vector2, edge: float) -> Dictionary:
	var inventory: Dictionary = host.profile.get("warehouse", {}) if area == "warehouse" else host.run.get("items", {})
	var item: Dictionary = inventory.get(item_id, {})
	if item.is_empty() or item.location != area:
		return {}
	_hide_item_tooltip()
	cancel_targeting()
	_selected = item_id
	_dragging = true
	_drag_pointer = get_viewport().get_mouse_position()
	var whole_stack := area == "bag" and Input.is_key_pressed(KEY_CTRL) and Pack.stack_members(inventory, item).size() > 1
	if _can_target(item_id) and not whole_stack:
		_target.mouse_filter = Control.MOUSE_FILTER_STOP
	var offset := Vector2i(floori(mouse_position.x / edge), floori(mouse_position.y / edge))
	return {"type": "estd-item", "id": item_id, "area": area, "rotated": bool(item.get("rotated", false)),
		"offset": offset, "stack": whole_stack}


func _drag_item(data: Dictionary) -> Dictionary:
	var items: Dictionary = host.profile.get("warehouse", {}) if data.area == "warehouse" else host.run.get("items", {})
	return items.get(data.id, {})


func _rotate_drag(data: Dictionary) -> void:
	var item := _drag_item(data)
	var footprint := Pack.dimensions(item, bool(data.rotated))
	if footprint.x == footprint.y:
		return
	var previous: Vector2i = data.offset
	data.offset = Vector2i(previous.y, footprint.x - 1 - previous.x) if data.rotated else Vector2i(footprint.y - 1 - previous.y, previous.x)
	data.rotated = not bool(data.rotated)
	if is_instance_valid(_drag_icon):
		_drag_icon.queue_redraw()
	_update_drag_feedback()


func _update_drag_feedback() -> void:
	var data: Variant = get_viewport().gui_get_drag_data()
	if not data is Dictionary or data.get("type") != "estd-item":
		return
	if data.get("home", false):
		_update_home_drag_feedback(data)
		return
	if data.area != "bag":
		return
	var surface := _bag_grid
	var local: Vector2 = surface.get_global_transform_with_canvas().affine_inverse() * _drag_pointer
	var grid_rect := Rect2(Vector2.ZERO, surface.custom_minimum_size)
	var over_grid := surface.is_visible_in_tree() and grid_rect.has_point(local) \
		and (surface.compact or _scroll.get_global_rect().has_point(_drag_pointer))
	_bag_drag_hint.visible = over_grid
	_bag_field_hint.visible = not over_grid and host.phase == "FIELD"
	if not over_grid:
		surface.show_destination(Rect2(), false)
		return
	var cell := Vector2i((local / surface.edge).floor()) - Vector2i(data.offset)
	var items: Dictionary = host.run.get("items", {})
	var item: Dictionary = items.get(data.id, {})
	var valid := _valid_grid_destination(items, item, cell, data.rotated)
	var footprint := Pack.dimensions(item, data.rotated)
	surface.show_destination(Rect2(Vector2(cell) * surface.edge,
		Vector2(footprint) * surface.edge - Vector2.ONE * surface.gap()), valid)
	ExpeditionTheme.update_text(_bag_drag_hint, OfficeText.line("松手放到这里") if valid else OfficeText.line("格子不可用 · 松手保留原位"))
	_bag_drag_hint.add_theme_color_override("font_color", INVENTORY_INK if valid else ExpeditionTheme.PAPER_RED)


func _clear_drag_feedback() -> void:
	for surface: GridTarget in [_home_warehouse, _home_backpack]:
		if is_instance_valid(surface):
			surface.show_destination(Rect2(), false)
	if is_instance_valid(_bag_grid):
		_bag_grid.show_destination(Rect2(), false)
		_bag_drag_hint.hide()
		_bag_field_hint.visible = _active == "backpack" and host.phase == "FIELD"


func _valid_grid_destination(items: Dictionary, item: Dictionary, cell: Vector2i, rotated: bool) -> bool:
	if item.is_empty():
		return false
	if item.kind == "capacity" and not Pack.pack_cells(items).has(cell):
		return Pack.can_expand(items, cell)
	return Pack.can_place(items, "bag", item, cell, rotated)


func _grid_drop(area: String, position: Vector2, data: Dictionary, edge: float) -> void:
	var cell := Vector2i(floori(position.x / edge), floori(position.y / edge))
	var origin: Vector2i = cell - data.offset
	var action := "item_move"
	if area != data.area and data.get("home", false):
		action = "item_take" if area == "bag" else "item_store"
	elif area == "bag":
		var item: Dictionary = host.run.get("items", {}).get(data.id, {})
		if item.get("kind", "") == "capacity" and not Pack.pack_cells(host.run.items).has(origin):
			action = "item_expand"
	_dispatch(action, {"id": data.id, "area": area, "x": origin.x, "y": origin.y,
		"rotated": data.rotated, "stack": data.get("stack", false)})


func _update_home_drag_feedback(data: Dictionary) -> void:
	var item := _drag_item(data)
	if item.is_empty():
		return
	for surface: GridTarget in [_home_warehouse, _home_backpack]:
		var local := surface.get_global_transform_with_canvas().affine_inverse() * _drag_pointer
		if not surface.is_visible_in_tree() or not Rect2(Vector2.ZERO, surface.custom_minimum_size).has_point(local):
			surface.show_destination(Rect2(), false)
			continue
		var cell := Vector2i((local / surface.edge).floor()) - Vector2i(data.offset)
		var items: Dictionary = host.profile.get("warehouse", {}) if surface.area == "warehouse" else host.run.get("items", {})
		var valid := _valid_grid_destination(items, item, cell, data.rotated) if data.area == "bag" and surface.area == "bag" \
			else Pack.can_place(items, surface.area, item, cell, data.rotated)
		var footprint := Pack.dimensions(item, data.rotated)
		surface.show_destination(Rect2(Vector2(cell) * surface.edge,
			Vector2(footprint) * surface.edge - Vector2.ONE * surface.gap()), valid)


func _nearby(position: Array) -> bool:
	var player: Array = host.run.get("player", [])
	if position.size() != 3 or player.size() != 3:
		return false
	var delta := Vector2(position[0] - player[0], position[2] - player[2])
	return absf(float(position[1]) - float(player[1])) <= Growth.MAX_NEAR_HEIGHT and delta.length() <= Growth.COLLECT_DISTANCE


func _describe_item(item: Dictionary) -> String:
	var fields := _item_description(item)
	return fields[0] + "  ·  " + fields[1]


func _item_description(item: Dictionary) -> PackedStringArray:
	var footprint := Pack.dimensions(item, bool(item.get("rotated", false)))
	var words := Content.label(item.content_id)
	var form := String(item.state.get("form", ""))
	if item.kind == "tower" and not form.is_empty() and form != "form.basic":
		words = Content.label(form) + OfficeText.line("卡")
	if item.kind in Growth.KNOWLEDGE_KINDS:
		words += OfficeText.line("蓝图") if item.kind == "blueprint" else (OfficeText.line("元素碎片") if item.kind == "element" else "")
	var durability := ""
	if item.state.has("max_hp"):
		durability = OfficeText.line("  ·  耐久 %.1f / %.1f") % [float(item.state.get("hp", 0)), float(item.state.max_hp)]
	var details := "%d×%d%s" % [footprint.x, footprint.y, durability]
	var hint: String = Rules.weapon_definition(String(item.content_id)).get("hint", "")
	if not hint.is_empty():
		details += "\n" + OfficeText.line(hint)
	return PackedStringArray([words, details])


func _short_label(item: Dictionary) -> String:
	var words := Content.label(item.content_id)
	if item.kind == "blueprint":
		return words.left(2) + OfficeText.line("图")
	if item.kind == "weapon_part":
		return item.content_id.get_slice(".", 2).to_upper()
	return words.left(3)


func _open_file(importing: bool) -> void:
	_dialog.theme = ExpeditionTheme.home_form(_ui_scale) if host.phase != "FIELD" else null
	_dialog.file_mode = FileDialog.FILE_MODE_OPEN_FILE if importing else FileDialog.FILE_MODE_SAVE_FILE
	_update_file_dialog_text(importing)
	_dialog.current_dir = OS.get_system_dir(OS.SYSTEM_DIR_DOCUMENTS)
	_dialog.current_file = "" if importing else "ESTD-%s.json" % Time.get_datetime_string_from_system().replace(":", "-")
	_dialog.popup_centered(Vector2i(850, 520))


func _update_file_dialog_text(importing: bool) -> void:
	_dialog.title = OfficeText.line("选择要导入的档案") if importing else OfficeText.line("导出完整档案")
	_dialog.ok_button_text = OfficeText.line("打开") if importing else OfficeText.line("保存")
	_dialog.cancel_button_text = OfficeText.line("取消")
	var file := _dialog.current_file
	_dialog.filters = PackedStringArray([OfficeText.line("*.json ; ESTD 档案")])
	_dialog.current_file = file


func _file_selected(path: String) -> void:
	if _dialog.file_mode == FileDialog.FILE_MODE_SAVE_FILE:
		_dispatch("archive_export", {"path": path})
		return
	var reply := _dispatch("archive_import", {"path": path, "confirm": false})
	if not reply.get("ok", false):
		return
	var summary := OfficeText.format("%s\n\n仓库 %d 件 · 暂存 %d 件。\n导入会切换当前档案，当前档案可从恢复副本取回。",
		[OfficeText.display(String(reply.get("message", ""))), int(reply.get("warehouse_count", 0)), int(reply.get("staging_count", 0))])
	_ask(summary, _dispatch.bind("archive_import", {"path": path, "digest": reply.get("digest", ""), "confirm": true}), "导入 JSON")


func _confirm_discard(item: Dictionary) -> void:
	_ask(OfficeText.format("处置 %s 后将无法取回。确定处置？", [Content.label(item.content_id)]),
		_dispatch.bind("item_discard", {"id": item.id, "confirm": true}), "处置")


func _ask(message: String, action: Callable, title := "确定") -> void:
	_confirmation = action
	_confirm_message = OfficeText.describe(message)
	_confirm.title = OfficeText.line(title)
	_confirm.theme = ExpeditionTheme.home_form(_ui_scale) if host.phase != "FIELD" else null
	_confirm.dialog_text = OfficeText.render(_confirm_message)
	_confirm.popup_centered()
	_confirm.get_cancel_button().grab_focus.call_deferred()


func _confirm_action() -> void:
	var action := _confirmation
	_confirmation = Callable()
	if action.is_valid():
		action.call()


func _dispatch(action: String, payload: Dictionary) -> Dictionary:
	var reply: Dictionary = host.perform(action, payload)
	var message := String(reply.get("message", ""))
	if station_open() and action in ["craft", "research_buy", "research_choose"]:
		_station_notice = {} if reply.get("ok", false) else OfficeText.describe(message)
	elif not message.is_empty():
		_show_notice(message)
	_queue_refresh(true)
	refresh_home_inventory()
	return reply


func _show_notice(message: String) -> void:
	if _home_inventory_active and not visible:
		host.hud.notify(message)
		return
	_notice_message = OfficeText.describe(message)
	_notice.text = OfficeText.render(_notice_message)
	_notice.show()


func _style_button(control: Button, strong: bool, point_size: int) -> void:
	ExpeditionTheme.size_text(control, point_size, _ui_scale)
	control.theme_type_variation = &"PrimaryButton" if strong else &"Button"
	control.focus_mode = Control.FOCUS_CLICK


func _keep_inventory_art_colors(control: Button) -> void:
	for state: String in ["icon_normal_color", "icon_pressed_color", "icon_hover_color", "icon_focus_color", "icon_hover_pressed_color"]:
		control.add_theme_color_override(state, Color.WHITE)


func _bind_locale_text(control: Node, property: StringName, content: Callable) -> void:
	var update := func() -> void: control.set(property, content.call())
	_locale_updates.append(update)
	update.call()


func _locale_label(parent: Control, source: String, point_size: int, hue: Color = INK) -> Label:
	var control := _label(parent, "", point_size, hue)
	_bind_locale_text(control, &"text", func() -> String: return OfficeText.line(source))
	return control


func _locale_section(parent: Control, source: String) -> void:
	var row := _row(parent)
	var title := _locale_label(row, source, 22, TEAL)
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL


func _label(parent: Control, words: String, point_size: int, hue: Color = INK) -> Label:
	if _home_tool:
		hue = ExpeditionTheme.PAPER_BLUE if hue in [AMBER, TEAL] else (ExpeditionTheme.PAPER_MUTED if hue == DIM else ExpeditionTheme.PAPER_INK)
	var label := Label.new()
	label.text = words
	ExpeditionTheme.size_text(label, point_size, _ui_scale)
	label.add_theme_color_override("font_color", hue)
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	if parent is VBoxContainer:
		label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	parent.add_child(label)
	return label


func _button(parent: Control, words: String, action: Callable, strong: bool = false) -> Button:
	var button := Button.new()
	button.text = words
	button.custom_minimum_size = Vector2(40, ExpeditionTheme.BUTTON_HEIGHT if strong else 42)
	_style_button(button, strong, 18)
	parent.add_child(button)
	if action.is_valid():
		button.pressed.connect(action)
	return button


func _section(parent: Control, words: String) -> HBoxContainer:
	var row := _row(parent)
	var title := _label(row, words, 22, TEAL)
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	return row


func _row(parent: Control, separation: int = 8) -> HBoxContainer:
	var container := HBoxContainer.new()
	container.add_theme_constant_override("separation", separation)
	parent.add_child(container)
	return container


func _column(parent: Control, separation: int) -> VBoxContainer:
	var container := VBoxContainer.new()
	container.add_theme_constant_override("separation", separation)
	parent.add_child(container)
	return container


class ItemToken extends Button:
	var panels: Control
	var item_id := ""
	var item_area := ""
	var item_image: TextureRect
	var caption: Label
	var rarity_badge: Label
	var paper := false
	var paper_selected := false
	var paper_rotated := false
	var paper_texture: Texture2D
	var backpack_art: Texture2D
	var paper_tint_icon := true
	var stack_size := 1
	var quantity_style := StyleBoxFlat.new()

	func activate() -> void:
		if not item_id.is_empty():
			if (get_parent() as GridTarget).home_card:
				panels._select_home_item(self)
				return
			panels._select(item_id)
			if item_area == "bag" and panels._compact_backpack() and not panels._dragging and panels._armed.is_empty():
				panels._queue_item_tooltip(self)
				panels._hover_delay.stop()
				panels._show_item_tooltip()

	func _draw() -> void:
		if not paper:
			return
		draw_rect(Rect2(Vector2.ZERO, size), INVENTORY_CELL)
		var pointer := is_hovered()
		var accent := INVENTORY_ACCENT if paper_selected else ExpeditionTheme.PAPER_BLUE
		var unit := (get_parent() as GridTarget).edge / 56.0
		if paper_selected or pointer:
			_draw_accent(unit, accent)
		if backpack_art:
			BackpackArt.draw_icon(self, backpack_art, Rect2(Vector2.ZERO, size), unit, paper_rotated)
		elif paper_texture:
			var longest := maxf(paper_texture.get_width(), paper_texture.get_height())
			var bounds := paper_texture.get_size() * (minf(size.x, size.y) * .76 / longest)
			draw_set_transform(size * .5, PI * .5 if paper_rotated else 0.0)
			var ink := ExpeditionTheme.PAPER_BLUE if paper_selected or pointer else INVENTORY_INK
			draw_texture_rect(paper_texture, Rect2(-bounds * .5, bounds), false, ink if paper_tint_icon else Color.WHITE)
			draw_set_transform(Vector2.ZERO)
		if stack_size > 1:
			var ink := INVENTORY_ACCENT if paper_selected else (ExpeditionTheme.PAPER_BLUE if pointer else INVENTORY_INK)
			var font := get_theme_default_font()
			var label := str(stack_size)
			var point_size := maxi(1, roundi(10.0 * unit))
			var padding := 6.0 if pointer and not paper_selected else 4.0
			var width := maxf(14.0 * unit, font.get_string_size(label, HORIZONTAL_ALIGNMENT_LEFT, -1, point_size).x + padding * unit)
			var badge := Rect2(size + Vector2(3.0 * unit - width, -11.0 * unit), Vector2(width, 14.0 * unit))
			quantity_style.bg_color = ink
			quantity_style.set_corner_radius_all(roundi(5.0 * unit))
			draw_style_box(quantity_style, badge)
			draw_string(font, badge.position + Vector2(0, (14.0 * unit + font.get_ascent(point_size) - font.get_descent(point_size)) * .5),
				label, HORIZONTAL_ALIGNMENT_CENTER, width, point_size,
				ExpeditionTheme.PAPER_BLUE if paper_selected else ExpeditionTheme.PAPER)

	func _draw_accent(unit: float, accent: Color) -> void:
		var depth := 18.0 * unit
		var band := 4.0 * unit
		var fade := Color(accent, 0.0)
		var edge_color := Color(accent, .5 if paper_selected else .7)
		if paper_rotated:
			draw_polygon(PackedVector2Array([Vector2.ZERO, Vector2(depth, 0), Vector2(depth, size.y), Vector2(0, size.y)]),
				PackedColorArray([edge_color, fade, fade, edge_color]))
			draw_rect(Rect2(0, 0, band, size.y), accent)
		else:
			var top := size.y - depth
			draw_polygon(PackedVector2Array([Vector2(0, top), Vector2(size.x, top), size, Vector2(0, size.y)]),
				PackedColorArray([fade, fade, edge_color, edge_color]))
			draw_rect(Rect2(0, size.y - band, size.x, band), accent)

	func _get_drag_data(mouse_position: Vector2) -> Variant:
		var grid := get_parent() as GridTarget
		var payload: Dictionary = panels._start_drag(item_id, item_area, mouse_position, grid.edge)
		if payload.is_empty():
			return null
		payload["home"] = grid.home_card
		var preview := DragGhost.new()
		preview.mouse_filter = Control.MOUSE_FILTER_IGNORE
		preview.data = payload
		preview.item = panels._drag_item(payload)
		var rendered_scale := grid.get_global_transform_with_canvas().get_scale().x
		preview.edge = grid.edge * rendered_scale
		preview.gap = grid.gap() * rendered_scale
		preview.texture = paper_texture
		preview.authored = backpack_art != null
		preview.tint = INVENTORY_INK if paper_tint_icon else Color.WHITE
		preview.stack_size = stack_size if payload.stack else 1
		panels._drag_icon = preview
		set_drag_preview(preview)
		return payload

	func _can_drop_data(_at_position: Vector2, data: Variant) -> bool:
		return (get_parent() as GridTarget)._can_drop_data(_at_position, data)

	func _drop_data(_at_position: Vector2, data: Variant) -> void:
		var grid := get_parent() as GridTarget
		panels._grid_drop(item_area, grid.get_global_transform_with_canvas().affine_inverse() * panels._drag_pointer, data, grid.edge)


class DragGhost extends Control:
	var data: Dictionary
	var item: Dictionary
	var texture: Texture2D
	var authored := false
	var tint: Color
	var edge: float
	var gap: float
	var stack_size := 1

	func _draw() -> void:
		var footprint := Pack.dimensions(item, data.rotated)
		var bounds := Vector2(footprint) * edge - Vector2.ONE * gap
		var origin := -Vector2(data.offset) * edge - Vector2.ONE * (edge - gap) * .5
		draw_rect(Rect2(origin, bounds), Color(INVENTORY_CELL, .82))
		draw_rect(Rect2(origin, bounds), INVENTORY_ACCENT, false, 2.0)
		if authored:
			BackpackArt.draw_icon(self, texture, Rect2(origin, bounds), edge / 56.0,
				bool(data.rotated) and item.kind != "base")
		elif texture:
			var icon := texture.get_size() * (edge * .61 / maxf(texture.get_width(), texture.get_height()))
			draw_set_transform(origin + bounds * .5, PI * .5 if data.rotated else 0.0)
			draw_texture_rect(texture, Rect2(-icon * .5, icon), false, tint)
			draw_set_transform(Vector2.ZERO)
		if stack_size > 1:
			var font := get_theme_default_font()
			var font_size := maxi(10, roundi(edge * .22))
			draw_string(font, origin + bounds - Vector2(edge * .32, edge * .09), str(stack_size),
				HORIZONTAL_ALIGNMENT_LEFT, -1, font_size, INVENTORY_INK)


class GridTarget extends Control:
	var panels: Control
	var area := ""
	var edge := 82.0
	var paper := false
	var compact := false
	var home_card := false
	var tokens: Array[ItemToken] = []
	var _slots: Dictionary = {}
	var _slot_scale := 0.0
	var _regular_slot: StyleBoxFlat
	var _expansion_slot: StyleBoxFlat
	var _preview_layer: Control
	var _destination := Rect2()
	var _destination_valid := false

	func setup_preview() -> void:
		_preview_layer = Control.new()
		_preview_layer.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_preview_layer.z_index = 3
		add_child(_preview_layer)
		_preview_layer.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		_preview_layer.draw.connect(_draw_destination)

	func gap() -> float:
		return edge * (8.0 / 56.0) if paper else 4.0

	func set_slots(slots: Dictionary, extent: Vector2i, pixel_edge: float, ui_scale: float, use_paper: bool) -> void:
		if _slots == slots and edge == pixel_edge and _slot_scale == ui_scale and paper == use_paper:
			return
		_slots = slots
		edge = pixel_edge
		paper = use_paper
		if _slot_scale != ui_scale:
			_slot_scale = ui_scale
			_regular_slot = ExpeditionTheme.flat(ExpeditionTheme.RAISED.darkened(.24), ExpeditionTheme.EDGE, 9, 0, 0, ui_scale)
			_expansion_slot = ExpeditionTheme.flat(ExpeditionTheme.BACKGROUND, ExpeditionTheme.EDGE, 9, 0, 0, ui_scale)
		custom_minimum_size = Vector2(extent) * edge
		queue_redraw()

	func show_destination(rect: Rect2, valid: bool) -> void:
		_destination = rect
		_destination_valid = valid
		_preview_layer.queue_redraw()

	func _draw_destination() -> void:
		var bounds := _destination.intersection(Rect2(Vector2.ZERO, custom_minimum_size - Vector2.ONE * gap()))
		if not bounds.has_area():
			return
		var ink := Color("#409276") if _destination_valid else ExpeditionTheme.PAPER_RED
		_preview_layer.draw_rect(bounds, Color(ink, .32))
		_preview_layer.draw_rect(bounds, ink, false, 3.0)

	func _draw() -> void:
		if _slots.is_empty():
			return
		var font := get_theme_default_font()
		var point_size := roundi(21.0 * _slot_scale)
		var baseline := (edge - gap() - font.get_height(point_size)) * 0.5 + font.get_ascent(point_size)
		for cell: Vector2i in _slots:
			var rect := Rect2(Vector2(cell) * edge, Vector2.ONE * (edge - gap()))
			var usable: bool = _slots[cell]
			if compact or home_card:
				draw_texture_rect(BAG_SLOT if usable else BAG_SLOT_PLUS, rect.grow(edge / 56.0), false)
				continue
			if paper:
				draw_rect(rect, INVENTORY_CELL if usable else Color("#bbb0ac"))
				if not usable:
					draw_rect(rect, Color("#958985"), false, 1.0)
			else:
				draw_style_box(_regular_slot if usable else _expansion_slot, rect)
			if not usable:
				var start := rect.position + Vector2(0, baseline)
				draw_string(font, start, "+", HORIZONTAL_ALIGNMENT_CENTER, rect.size.x, point_size, INVENTORY_INK if paper else DIM)

	func _can_drop_data(_at_position: Vector2, data: Variant) -> bool:
		return data is Dictionary and data.get("type", "") == "estd-item" \
			and (data.area == area or (home_card and data.get("home", false)))

	func _drop_data(_at_position: Vector2, data: Variant) -> void:
		panels._grid_drop(area, get_global_transform_with_canvas().affine_inverse() * panels._drag_pointer, data, edge)


class WorldTarget extends Control:
	var panels: Control

	func _can_drop_data(_at_position: Vector2, data: Variant) -> bool:
		return data is Dictionary and data.get("type", "") == "estd-item" and not data.get("stack", false) and panels._can_target(String(data.id)) \
			and panels._world_target_allowed(panels._drag_pointer)

	func _drop_data(_at_position: Vector2, data: Variant) -> void:
		panels._apply_world(String(data.id), panels._drag_pointer)

	func _gui_input(event: InputEvent) -> void:
		if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT and event.pressed and not String(panels._armed).is_empty():
			panels._apply_world(String(panels._armed), get_global_transform_with_canvas() * event.position)
			accept_event()
