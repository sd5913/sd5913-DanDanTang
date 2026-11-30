extends Control

const Content := preload("res://scripts/progression/progression_content.gd")
const Growth := preload("res://scripts/progression/progression.gd")
const Pack := preload("res://scripts/inventory/pack_grid.gd")
const CELL := 65
const INK := Color("#e6efe6")
const DIM := Color("#a4bfbc")
const AMBER := Color("#f1ba63")
const TEAL := Color("#82d6bc")
const PANEL_NAMES := {"backpack": "背包", "research": "研究", "workshop": "制造", "warehouse": "仓库",
	"collection": "收藏", "archive": "档案"}
const WORLD_ITEMS := ["wall", "tower", "base", "form", "module", "repair", "signal", "explosive", "capacity"]

var host: Node
var _growth := Growth.new()
var _window: PanelContainer
var _target: WorldTarget
var _title: Label
var _tabs: HBoxContainer
var _scroll: ScrollContainer
var _body: VBoxContainer
var _workshop: VBoxContainer
var _workshop_rows: Dictionary = {}
var _workshop_progress: Dictionary = {}
var _workshop_price_cap := 0
var _workshop_signature := ""
var _notice: Label
var _active := ""
var _selected := ""
var _armed := ""
var _signature := ""
var _queued := false
var _refresh_force := false
var _drag_icon: Label
var _dragging := false
var _drag_pointer := Vector2.ZERO
var _press_in_window := false
var _dialog: FileDialog
var _confirm: ConfirmationDialog
var _confirmation: Callable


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
	_window.add_theme_stylebox_override("panel", _style(Color("#12262df8"), Color("#4a6970"), 16))
	add_child(_window)
	_window.anchor_right = 0.0
	_window.anchor_bottom = 1.0
	_window.offset_left = 25.0
	_window.offset_top = 145.0
	_window.offset_right = 551.0
	_window.offset_bottom = -137.0
	var column := _column(_window, 10)
	var header := _row(column)
	_title = _label(header, "", 30, TEAL)
	_title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var close := _button(header, "×", _hide_panel)
	close.tooltip_text = "关闭面板"
	_tabs = _row(column, 5)
	for id: String in PANEL_NAMES:
		var tab := _button(_tabs, PANEL_NAMES[id], show_panel.bind(id))
		tab.name = id
		tab.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_notice = _label(column, "", 18, AMBER)
	_notice.hide()
	_scroll = ScrollContainer.new()
	_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	column.add_child(_scroll)
	var pages := _column(_scroll, 0)
	pages.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_body = _column(pages, 9)
	_body.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_workshop = _column(pages, 9)
	_workshop.hide()
	_build_workshop()
	_dialog = FileDialog.new()
	_dialog.access = FileDialog.ACCESS_FILESYSTEM
	_dialog.filters = PackedStringArray(["*.json ; ESTD 档案"])
	_dialog.file_selected.connect(_file_selected)
	add_child(_dialog)
	_confirm = ConfirmationDialog.new()
	_confirm.confirmed.connect(_confirm_action)
	add_child(_confirm)
	visibility_changed.connect(_visibility)


func show_panel(id: String) -> void:
	if not PANEL_NAMES.has(id):
		return
	cancel_targeting()
	show()
	if id != _active:
		_selected = ""
		_scroll.scroll_vertical = 0
	_active = id
	_notice.hide()
	_title.text = PANEL_NAMES[id]
	for tab: Button in _tabs.get_children():
		tab.disabled = tab.name == id
	_queue_refresh(true)


func refresh() -> void:
	if visible and not _active.is_empty():
		_queue_refresh(false)


func targeting_id() -> String:
	if not _armed.is_empty():
		return _armed
	var data: Variant = get_viewport().gui_get_drag_data()
	if data is Dictionary and data.get("type") == "estd-item" and _can_target(String(data.id)):
		return String(data.id)
	return ""


func cancel_targeting() -> bool:
	var was_active := _dragging or not _armed.is_empty()
	if _dragging and get_viewport().gui_is_dragging():
		get_viewport().gui_cancel_drag()
	_armed = ""
	_dragging = false
	_target.mouse_filter = Control.MOUSE_FILTER_IGNORE
	if was_active:
		_notice.hide()
	return was_active


func _input(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		_press_in_window = event.pressed and visible and is_instance_valid(_window) \
			and _window.get_global_rect().has_point(event.position)
	if not visible or not is_instance_valid(_dialog) or _dialog.visible or _confirm.visible:
		return
	if _dragging and event is InputEventMouse:
		_drag_pointer = event.position
	if event is InputEventKey and event.pressed and not event.echo:
		if event.keycode == KEY_R and _dragging:
			var data: Variant = get_viewport().gui_get_drag_data()
			if data is Dictionary and data.get("type") == "estd-item":
				data.rotated = not bool(data.rotated)
				if is_instance_valid(_drag_icon):
					_drag_icon.rotation = PI / 2.0 if data.rotated else 0.0
			get_viewport().set_input_as_handled()
		elif event.keycode == KEY_ESCAPE and cancel_targeting():
			get_viewport().set_input_as_handled()
	elif event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_RIGHT:
		if cancel_targeting():
			get_viewport().set_input_as_handled()


func _notification(what: int) -> void:
	if what == NOTIFICATION_DRAG_END and is_instance_valid(_target):
		_dragging = false
		_drag_icon = null
		_target.mouse_filter = Control.MOUSE_FILTER_IGNORE if _armed.is_empty() else Control.MOUSE_FILTER_STOP
		refresh()


func _visibility() -> void:
	if not visible and is_instance_valid(_target):
		cancel_targeting()


func _hide_panel() -> void:
	cancel_targeting()
	hide()


func _queue_refresh(force: bool) -> void:
	_refresh_force = _refresh_force or force
	if not _queued:
		_queued = true
		_rebuild_if_changed.call_deferred()


func _rebuild_if_changed() -> void:
	_queued = false
	if not visible or _dragging or _active.is_empty() or not is_instance_valid(host):
		return
	# Button callbacks run on release. Keep the pressed control alive until
	# Godot has dispatched that release, even if the world changed meanwhile.
	if _press_in_window and Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT):
		return
	var signature := _state_signature()
	if _active == "workshop":
		_body.hide()
		_workshop.show()
		if signature != _workshop_signature or _refresh_force:
			_workshop_signature = signature
			_update_workshop()
		_refresh_force = false
		return
	_workshop.hide()
	_body.show()
	if signature == _signature and not _refresh_force:
		return
	_refresh_force = false
	_signature = signature
	for child: Node in _body.get_children():
		_body.remove_child(child)
		child.queue_free()
	match _active:
		"backpack": _build_backpack()
		"research": _build_research()
		"warehouse": _build_warehouse()
		"collection": _build_collection()
		"archive": _build_archive()


func _state_signature() -> String:
	var run: Dictionary = host.run
	var profile: Dictionary = host.profile
	var phase := String(host.phase)
	var view: Array = [_active, _selected, phase]
	match _active:
		"backpack":
			var rows := []
			for item: Dictionary in run.get("items", {}).values():
				if item.location in ["bag", "capacity", "equipped", "container", "container_ground"]:
					rows.append(item)
					if item.location == "container_ground":
						rows.append(_nearby(item.position))
			view.append(rows)
			view.append(run.get("weapon_slot", 1))
		"research":
			var research: Dictionary = run.get("research", {})
			view.append(research)
			view.append(run.get("stats", {}))
			if phase == "FIELD" and not research.is_empty():
				for pool: String in Content.POOLS:
					if research.pools[pool].pending.is_empty():
						view.append(int(run.gold) >= _growth.research_price(run, pool))
		"workshop", "collection":
			view.append(run.get("discovered", {}))
			view.append(run.get("stats", {}))
			view.append(profile.get("knowledge", {}))
			view.append(profile.get("legacy_forms", {}))
			view.append(profile.get("unlimited", {}))
			if _active == "workshop":
				view.append(mini(int(run.get("gold", 0)), _workshop_price_cap))
			else:
				view.append(run.get("gold", 0))
				view.append(_knowledge_in_pack(run))
				view.append(profile.get("titles", {}))
		"warehouse":
			view.append(profile.get("warehouse", {}))
			view.append(profile.get("staging", {}))
			view.append(profile.get("unlimited", {}))
			view.append(profile.get("knowledge", {}))
			view.append(profile.get("legacy_smg_claim", false))
			view.append([run.get("hp", 0), run.get("max_hp", 0), run.get("gold", 0)])
		"archive":
			view.append(profile.get("receipts", {}).size())
			for item: Dictionary in run.get("items", {}).values():
				view.append([item.id, item.location, item.content_id])
			for building: Dictionary in _manifest_buildings().values():
				view.append([building.id, building.kind, building.form])
	return str(view.hash())


func _build_backpack() -> void:
	var items: Dictionary = host.run.get("items", {})
	var equipped: Dictionary = host.run.get("equipped", {})
	var equipment := _row(_body, 7)
	for slot: String in ["1", "2"]:
		var weapon: Dictionary = items.get(equipped.get(slot, ""), {})
		if weapon.is_empty():
			_label(equipment, "副武器位空", 19, DIM)
			continue
		var state: Dictionary = weapon.state
		var reserve := "∞" if int(state.get("reserve", 0)) < 0 else str(state.get("reserve", 0))
		var words := "%s  %d / %s" % [Content.label(weapon.content_id), int(state.get("ammo", 0)), reserve]
		_button(equipment, words, _select.bind(weapon.id))
	var capacity := Pack.pack_cells(items).size()
	var occupied := Pack.occupied(items, "bag").size()
	_label(_body, "%d / %d 格" % [occupied, capacity], 20, DIM)
	_build_grid(items, "bag")
	var item: Dictionary = items.get(_selected, {})
	if not item.is_empty():
		_label(_body, _describe_item(item), 20)
		_backpack_actions(item)
	_build_ground_boxes(items, item)


func _backpack_actions(item: Dictionary) -> void:
	var phase := String(host.phase)
	var actions := _row(_body)
	var is_equipped: bool = item.location == "equipped" and item.content_id != "weapon.pistol"
	if item.location == "bag":
		if Pack.dimensions(item).x != Pack.dimensions(item).y:
			_button(actions, "旋转", _rotate.bind(item, "bag"))
		if _can_target(item.id):
			_button(actions, "选择落点", _arm.bind(item.id), true)
		if item.kind == "weapon":
			_button(actions, "装备", _dispatch.bind("item_equip", {"id": item.id}))
	if is_equipped:
		_button(actions, "卸下", _dispatch.bind("item_unequip", {"slot": 2}))
	if item.location == "capacity":
		_button(actions, "收回扩容格", _dispatch.bind("item_expand", {"id": item.id, "remove": true}))
	if item.location in ["bag", "capacity"] or is_equipped:
		if phase == "SHELTER":
			_button(actions, "存仓", _dispatch.bind("item_store", {"id": item.id}))
		elif phase == "FIELD":
			_button(actions, "放下", _dispatch.bind("item_drop", {"id": item.id}))
	if item.location == "bag" and item.kind == "capacity":
		_label(_body, "拖到相邻空格扩容。也可放在地面作一格储物箱。", 18, DIM)


func _build_ground_boxes(items: Dictionary, selected: Dictionary) -> void:
	var player: Array = host.run.get("player", [])
	if String(host.phase) != "FIELD" or player.size() != 3:
		return
	for box: Dictionary in items.values():
		if box.location != "container_ground":
			continue
		if not _nearby(box.position):
			continue
		var inside := {}
		for item: Dictionary in items.values():
			if item.get("container_id", "") == box.id:
				inside = item
				break
		var line := _row(_body)
		if inside.is_empty():
			_label(line, "地面箱为空", 19, DIM)
			if not selected.is_empty() and selected.location == "bag" and Pack.dimensions(selected) == Vector2i.ONE:
				_button(line, "存入所选物品", _dispatch.bind("container_store", {"id": selected.id, "container_id": box.id}))
		else:
			_label(line, "箱内 · " + Content.label(inside.content_id), 19, DIM)
			_button(line, "取出", _dispatch.bind("container_take", {"id": inside.id, "container_id": box.id}))


func _build_grid(items: Dictionary, area: String) -> void:
	var surface := GridTarget.new()
	surface.panels = self
	surface.area = area
	var size_px := Pack.PACK_SIZE if area == "bag" else Pack.WAREHOUSE_SIZE
	surface.custom_minimum_size = Vector2(size_px * CELL)
	_body.add_child(surface)
	var active := Pack.pack_cells(items) if area == "bag" else {}
	for y: int in range(size_px.y):
		for x: int in range(size_px.x):
			var cell := Vector2i(x, y)
			var usable := area == "warehouse" or active.has(cell)
			var expandable := not usable and Pack.can_expand(items, cell)
			if not usable and not expandable:
				continue
			var plate := Panel.new()
			plate.position = Vector2(cell * CELL)
			plate.size = Vector2(CELL - 4, CELL - 4)
			plate.mouse_filter = Control.MOUSE_FILTER_IGNORE
			plate.add_theme_stylebox_override("panel", _style(Color("#23383e") if usable else Color("#16282c"), Color("#48605f"), 2))
			surface.add_child(plate)
			if expandable:
				var plus := _label(plate, "+", 24, DIM)
				plus.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
				plus.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
				plus.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	for item: Dictionary in items.values():
		if item.location not in [area, "capacity"] or (item.location == "capacity" and area != "bag"):
			continue
		var token := ItemToken.new()
		token.panels = self
		token.item_id = item.id
		token.position = Vector2(Pack.cell_of(item) * CELL)
		var footprint := Pack.dimensions(item, bool(item.get("rotated", false)))
		token.size = Vector2(footprint * CELL) - Vector2(4, 4)
		token.item_area = area
		token.text = _short_label(item)
		token.tooltip_text = _describe_item(item)
		token.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		_style_button(token, _selected == item.id, 16)
		if item.location == "capacity":
			token.position += Vector2(3, 43)
			token.size = Vector2(CELL - 10, 17)
			token.add_theme_font_size_override("font_size", 12)
			token.text = "扩容格"
			token.z_index = 2
		surface.add_child(token)
		token.pressed.connect(_select.bind(item.id))


func _build_research() -> void:
	var run: Dictionary = host.run
	var research: Dictionary = run.get("research", {})
	if research.is_empty() or String(host.phase) != "FIELD":
		_label(_body, "出击后，在一座完好的基地使用研究。", 20, DIM)
		return
	for pool: String in Content.POOLS:
		var state: Dictionary = research.pools[pool]
		var line := _section(_body, Content.POOL_NAMES[pool])
		var price := _growth.research_price(run, pool)
		if state.pending.is_empty():
			var pay := _button(line, "研究 · %d 金" % price, _dispatch.bind("research_buy", {"pool": pool}), true)
			pay.disabled = int(run.gold) < price
		else:
			_label(line, "已支付 %d 金" % int(state.get("paid", 0)), 19, DIM)
			for choice: Dictionary in state.pending:
				var text := Content.label(choice.id)
				if choice.has("content_id"):
					text += "  ×%d" % int(choice.get("count", 1))
					if choice.has("value"):
						text += "  ·  补购 %d 金" % int(choice.value)
				else:
					text += "  Lv.%d → %d" % [run.stats[Content.RESEARCH[choice.id].stat], int(run.stats[Content.RESEARCH[choice.id].stat]) + 1]
				var pick := _button(_body, text, _dispatch.bind("research_choose", {"pool": pool, "id": choice.id}))
				pick.tooltip_text = String(Content.RESEARCH.get(choice.id, {}).get("effect", "从基地交付实体卡"))
		var levels: Array[String] = []
		for id: String in Content.POOLS[pool]:
			var stat := String(Content.RESEARCH[id].stat)
			if not stat.is_empty() and int(run.stats.get(stat, 0)) > 0:
				levels.append("%s %d" % [Content.label(id), run.stats[stat]])
		if not levels.is_empty():
			_label(_body, "  ·  ".join(levels), 18, DIM)


func _build_workshop() -> void:
	_section(_workshop, "基地制造")
	for id: String in Content.CONSUMABLES:
		_craft_row(id, int(Content.CONSUMABLES[id]))
	_section(_workshop, "塔型改造")
	for id: String in Content.FORMS:
		var manufacture := _craft_row(id, int(Content.FORMS[id].price))
		manufacture.tooltip_text = String(Content.FORMS[id].effect)
		_workshop_progress[id] = _label(_workshop, "", 18, DIM)
	_section(_workshop, "元素补购")
	for element: String in Content.ELEMENTS:
		_craft_row("module." + element.get_slice(".", 1), Content.ELEMENT_PRICE)
	_update_workshop()


func _update_workshop() -> void:
	var run: Dictionary = host.run
	var profile: Dictionary = host.profile
	var field: bool = host.phase == "FIELD"
	var gold := int(run.get("gold", 0))
	for id: String in Content.CONSUMABLES:
		_set_craft_available(_workshop_rows[id], field, gold)
	for id: String in Content.FORMS:
		var known := _growth.knowledge_count(id, run, profile)
		_set_craft_available(_workshop_rows[id], field and _growth.form_eligible(id, run, profile), gold)
		var requirements: Array[String] = []
		for stat: String in Content.FORMS[id].requirements:
			var level := int(Content.FORMS[id].requirements[stat])
			requirements.append("%s %d/%d" % [Content.STAT_NAMES[stat], int(run.get("stats", {}).get(stat, 0)), level])
		var progress: Label = _workshop_progress[id]
		var text := "蓝图 %d/4  ·  %s" % [known, "  ".join(requirements)]
		if progress.text != text:
			progress.text = text
	for element: String in Content.ELEMENTS:
		var known := _growth.knowledge_count(element, run, profile)
		var id := "module." + element.get_slice(".", 1)
		var entry: Dictionary = _workshop_rows[id]
		_set_craft_available(entry, field and known >= Content.KNOWLEDGE_REQUIRED, gold)
		var title: Label = entry.title
		var text := Content.label(id) + " · %d/4" % known
		if title.text != text:
			title.text = text


func _craft_row(id: String, price: int) -> Button:
	var row := _row(_workshop)
	var title := _label(row, Content.label(id), 20)
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var manufacture := _button(row, "制造 · %d 金" % price, _dispatch.bind("craft", {"id": id}))
	_workshop_rows[id] = {"title": title, "button": manufacture, "price": price}
	_workshop_price_cap = maxi(_workshop_price_cap, price)
	return manufacture


func _set_craft_available(entry: Dictionary, eligible: bool, gold: int) -> void:
	var button: Button = entry.button
	var disabled := not eligible or gold < int(entry.price)
	if button.disabled != disabled:
		button.disabled = disabled


func _build_warehouse() -> void:
	var profile: Dictionary = host.profile
	var run: Dictionary = host.run
	var warehouse: Dictionary = profile.get("warehouse", {})
	var staging: Dictionary = profile.get("staging", {})
	var shelter: bool = host.phase == "SHELTER"
	var mode_label := _section(_body, "%d / 36 格" % Pack.occupied(warehouse, "warehouse").size())
	_button(mode_label, "打开背包", show_panel.bind("backpack"))
	if not staging.is_empty():
		_section(_body, "待整理 · %d 件" % staging.size())
		for item: Dictionary in staging.values():
			var row := _row(_body)
			var name_label := _label(row, Content.label(item.content_id), 19)
			name_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			_button(row, "入库", _dispatch.bind("item_store", {"id": item.id})).disabled = not shelter
			_button(row, "处置", _confirm_discard.bind(item)).disabled = not shelter
	_build_grid(warehouse, "warehouse")
	if shelter and warehouse.has(_selected):
		var item: Dictionary = warehouse[_selected]
		_label(_body, _describe_item(item), 20)
		var actions := _row(_body)
		_button(actions, "取入背包", _dispatch.bind("item_take", {"id": item.id}), true)
		if Pack.dimensions(item).x != Pack.dimensions(item).y:
			_button(actions, "旋转", _rotate.bind(item, "warehouse"))
		var cost := _growth.repair_price(item)
		if cost > 0:
			var b := _button(actions, "整修 · %d 金" % cost, _dispatch.bind("shelter_repair", {"id": item.id}))
			b.disabled = int(run.get("gold", 0)) < cost
			var state: Dictionary = item.state
			b.tooltip_text = "恢复真实耐久 %.1f · 高地额度 %.1f" % [
				float(state.get("max_hp", 0)) - float(state.get("hp", 0)),
				float(state.get("high_max", 0)) - float(state.get("high_hp", 0)),
			]
		_button(actions, "处置", _confirm_discard.bind(item))
	var service := _section(_body, "安全屋终端")
	var heal := _button(service, "治疗 · 5 金", _dispatch.bind("shelter_heal", {}))
	heal.disabled = not shelter or float(run.get("hp", 0)) >= float(run.get("max_hp", 0)) or int(run.get("gold", 0)) < Content.SHELTER_HEAL_COST
	heal.tooltip_text = "恢复最多 %.1f 点真实生命" % (float(run.get("max_hp", 0)) * Content.SHELTER_HEAL_FRACTION)
	var parts := 0
	for part: String in Content.WEAPON_PARTS:
		if not profile.get("knowledge", {}).get(part, {}).is_empty():
			parts += 1
	var unlimited := bool(profile.get("unlimited", {}).get("weapon.smg", false))
	var legacy_claim := bool(profile.get("legacy_smg_claim", false))
	var status := "已研究 · 无限备弹" if unlimited else ("已集齐 · 待研究" if parts == 3 else "组件未集齐 · %d/3" % parts)
	_label(_body, "冲锋枪  %s" % status, 20, TEAL if unlimited else DIM)
	if shelter and (parts == 3 or legacy_claim):
		if legacy_claim:
			_button(_body, "领取旧版冲锋枪", _dispatch.bind("shelter_upgrade_weapon", {}), true)
		elif not unlimited:
			_button(_body, "研究无限备弹", _dispatch.bind("shelter_upgrade_weapon", {}), true)


func _build_collection() -> void:
	var run: Dictionary = host.run
	var profile: Dictionary = host.profile
	var packed := _knowledge_in_pack(run)
	var table := GridContainer.new()
	table.columns = 4
	table.add_theme_constant_override("h_separation", 10)
	table.add_theme_constant_override("v_separation", 6)
	_body.add_child(table)
	_collection_cell(table, "", INK)
	_collection_cell(table, "永久", TEAL)
	_collection_cell(table, "本次识读", AMBER)
	_collection_cell(table, "携带 / 可归档", DIM)
	for catalog: Dictionary in [{"塔型": Content.FORMS.keys()}, {"元素": Content.ELEMENTS}, {"冲锋枪": Content.WEAPON_PARTS}]:
		for title: String in catalog:
			_collection_cell(table, title, TEAL)
			for index: int in range(3):
				_collection_cell(table, "", TEAL)
			for id: String in catalog[title]:
				var cap := 1 if id in Content.WEAPON_PARTS else Content.KNOWLEDGE_REQUIRED
				var permanent := mini(cap, _growth.knowledge_count(id, run, profile, false))
				var expedition := mini(cap, run.get("discovered", {}).get(id, {}).size())
				var carried: Array = packed.get(id, [])
				var archive_ready := 0
				for source: String in carried:
					if not profile.get("knowledge", {}).get(id, {}).has(source):
						archive_ready += 1
				_collection_cell(table, Content.label(id), INK)
				_collection_cell(table, "%d/%d" % [permanent, cap], INK)
				_collection_cell(table, "%d/%d" % [expedition, cap], INK)
				_collection_cell(table, "%d / %d" % [carried.size(), archive_ready], DIM)
	for id: String in profile.get("titles", {}):
		_label(_body, Content.label(id), 20, TEAL)


func _collection_cell(table: GridContainer, value: String, color: Color) -> void:
	var label := _label(table, value, 18, color)
	label.autowrap_mode = TextServer.AUTOWRAP_OFF
	label.size_flags_horizontal = Control.SIZE_EXPAND_FILL


func _build_archive() -> void:
	var phase := String(host.phase)
	var row := _row(_body)
	_button(row, "导出完整 JSON", _open_file.bind(false), true)
	var importer := _button(row, "导入 JSON", _open_file.bind(true))
	importer.disabled = phase == "FIELD"
	if phase != "FIELD" or not host.run.has("items"):
		_label(_body, "确认导入后会切换档案。当前档案和导入原件均保留恢复副本。", 19, DIM)
		return
	var manifest := _growth.settlement_preview(host.run, host.profile, _manifest_buildings())
	_section(_body, "本次带回")
	if manifest.carried.is_empty():
		_label(_body, "暂无携带实物", 19, DIM)
	for item: Dictionary in manifest.carried:
		_label(_body, _describe_item(item), 19)
	_section(_body, "留在本图 · %d 件" % manifest.left.size())
	for item: Dictionary in manifest.left:
		_label(_body, _left_item_label(item), 18, DIM)


func _manifest_buildings() -> Dictionary:
	return host.combat.structures.by_id if host.phase == "FIELD" and is_instance_valid(host.combat) else {}


func _left_item_label(item: Dictionary) -> String:
	if item.location == "container_ground":
		return "地面箱"
	if item.location == "deployed":
		match item.kind:
			"tower": return Content.label(item.state.get("form", "form.basic"))
			"wall": return "围墙"
			"base": return "基地"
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
	_show_notice("在场景中选择落点 · 右键取消")


func _can_target(id: String) -> bool:
	if not is_instance_valid(host) or String(host.phase) != "FIELD":
		return false
	var item: Dictionary = host.run.get("items", {}).get(id, {})
	return not item.is_empty() and item.location == "bag" and item.kind in WORLD_ITEMS


func _world_target_allowed(screen: Vector2) -> bool:
	if _window.get_global_rect().has_point(screen):
		return false
	if "hud" in host and is_instance_valid(host.hud) and "field" in host.hud and is_instance_valid(host.hud.field):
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


func _start_drag(item_id: String, area: String, mouse_position: Vector2) -> Dictionary:
	var inventory: Dictionary = host.profile.get("warehouse", {}) if area == "warehouse" else host.run.get("items", {})
	var item: Dictionary = inventory.get(item_id, {})
	if item.is_empty() or item.location != area:
		return {}
	cancel_targeting()
	_selected = item_id
	_dragging = true
	_drag_pointer = get_viewport().get_mouse_position()
	if _can_target(item_id):
		_target.mouse_filter = Control.MOUSE_FILTER_STOP
	var offset := Vector2i(floori(mouse_position.x / CELL), floori(mouse_position.y / CELL))
	return {"type": "estd-item", "id": item_id, "area": area, "rotated": bool(item.get("rotated", false)), "offset": offset}


func _grid_drop(area: String, position: Vector2, data: Dictionary) -> void:
	var cell := Vector2i(floori(position.x / CELL), floori(position.y / CELL))
	var origin: Vector2i = cell - data.offset
	var action := "item_move"
	if area == "bag":
		var item: Dictionary = host.run.get("items", {}).get(data.id, {})
		if item.get("kind", "") == "capacity" and not Pack.pack_cells(host.run.items).has(origin):
			action = "item_expand"
	_dispatch(action, {"id": data.id, "area": area, "x": origin.x, "y": origin.y, "rotated": data.rotated})


func _nearby(position: Array) -> bool:
	var player: Array = host.run.get("player", [])
	if position.size() != 3 or player.size() != 3:
		return false
	var delta := Vector2(position[0] - player[0], position[2] - player[2])
	return absf(float(position[1]) - float(player[1])) <= Growth.MAX_NEAR_HEIGHT and delta.length() <= Growth.COLLECT_DISTANCE


func _describe_item(item: Dictionary) -> String:
	var footprint := Pack.dimensions(item, bool(item.get("rotated", false)))
	var words := Content.label(item.content_id)
	var form := String(item.state.get("form", ""))
	if item.kind == "tower" and not form.is_empty() and form != "form.basic":
		words = Content.label(form) + "卡"
	if item.kind in Growth.KNOWLEDGE_KINDS:
		words += "蓝图" if item.kind == "blueprint" else ("元素碎片" if item.kind == "element" else "")
	var durability := ""
	if item.state.has("max_hp"):
		durability = "  ·  耐久 %.1f / %.1f" % [float(item.state.get("hp", 0)), float(item.state.max_hp)]
	return "%s  ·  %d×%d%s" % [words, footprint.x, footprint.y, durability]


func _short_label(item: Dictionary) -> String:
	var words := Content.label(item.content_id)
	if item.kind == "blueprint":
		return words.left(2) + "图"
	if item.kind == "weapon_part":
		return item.content_id.get_slice(".", 2).to_upper()
	return words.left(3)


func _open_file(importing: bool) -> void:
	_dialog.file_mode = FileDialog.FILE_MODE_OPEN_FILE if importing else FileDialog.FILE_MODE_SAVE_FILE
	_dialog.title = "选择要导入的档案" if importing else "导出完整档案"
	_dialog.current_dir = OS.get_system_dir(OS.SYSTEM_DIR_DOCUMENTS)
	_dialog.current_file = "" if importing else "ESTD-%s.json" % Time.get_datetime_string_from_system().replace(":", "-")
	_dialog.popup_centered(Vector2i(850, 520))


func _file_selected(path: String) -> void:
	if _dialog.file_mode == FileDialog.FILE_MODE_SAVE_FILE:
		_dispatch("archive_export", {"path": path})
		return
	var reply := _dispatch("archive_import", {"path": path, "confirm": false})
	if not reply.get("ok", false):
		return
	var summary := "%s\n\n仓库 %d 件 · 暂存 %d 件。\n导入会切换当前档案，当前档案可从恢复副本取回。" % [
		reply.get("message", ""), int(reply.get("warehouse_count", 0)), int(reply.get("staging_count", 0))]
	_ask(summary, _dispatch.bind("archive_import", {"path": path, "digest": reply.get("digest", ""), "confirm": true}))


func _confirm_discard(item: Dictionary) -> void:
	_ask("处置 %s 后将无法取回。确定处置？" % Content.label(item.content_id),
		_dispatch.bind("item_discard", {"id": item.id, "confirm": true}))


func _ask(message: String, action: Callable) -> void:
	_confirmation = action
	_confirm.dialog_text = message
	_confirm.popup_centered()


func _confirm_action() -> void:
	var action := _confirmation
	_confirmation = Callable()
	if action.is_valid():
		action.call()


func _dispatch(action: String, payload: Dictionary) -> Dictionary:
	var reply: Dictionary = host.perform(action, payload)
	var message := String(reply.get("message", ""))
	if not message.is_empty():
		_show_notice(message)
	_queue_refresh(true)
	return reply


func _show_notice(message: String) -> void:
	_notice.text = message
	_notice.show()


func _style(fill: Color, border: Color, inset: int) -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.bg_color = fill
	style.border_color = border
	style.set_border_width_all(1)
	style.set_corner_radius_all(5)
	style.content_margin_left = inset
	style.content_margin_right = inset
	style.content_margin_top = inset
	style.content_margin_bottom = inset
	return style


func _style_button(control: Button, strong: bool, point_size: int) -> void:
	control.add_theme_font_size_override("font_size", point_size)
	control.add_theme_color_override("font_color", Color("#102b28") if strong else INK)
	control.add_theme_color_override("font_disabled_color", DIM)
	control.add_theme_stylebox_override("normal", _style(Color("#b5debc") if strong else Color("#263c42"), Color("#547071"), 4))
	control.add_theme_stylebox_override("hover", _style(Color("#385b5b"), TEAL, 4))
	control.add_theme_stylebox_override("pressed", _style(Color("#456a65"), AMBER, 4))
	control.add_theme_stylebox_override("disabled", _style(Color("#172c33"), Color("#385257"), 4))
	control.focus_mode = Control.FOCUS_NONE


func _label(parent: Control, words: String, point_size: int, hue: Color = INK) -> Label:
	var label := Label.new()
	label.text = words
	label.add_theme_font_size_override("font_size", point_size)
	label.add_theme_color_override("font_color", hue)
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	parent.add_child(label)
	return label


func _button(parent: Control, words: String, action: Callable, strong: bool = false) -> Button:
	var button := Button.new()
	button.text = words
	button.custom_minimum_size = Vector2(40, 34)
	_style_button(button, strong, 18)
	parent.add_child(button)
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

	func _get_drag_data(mouse_position: Vector2) -> Variant:
		var payload: Dictionary = panels._start_drag(item_id, item_area, mouse_position)
		if payload.is_empty():
			return null
		var caption := Label.new()
		caption.text = text
		caption.modulate = Color("#bcf0da")
		caption.add_theme_font_size_override("font_size", 24)
		panels._drag_icon = caption
		set_drag_preview(caption)
		return payload

	func _can_drop_data(_at_position: Vector2, data: Variant) -> bool:
		return data is Dictionary and data.get("type", "") == "estd-item" and data.area == item_area

	func _drop_data(_at_position: Vector2, data: Variant) -> void:
		var grid: Control = get_parent()
		panels._grid_drop(item_area, grid.get_global_transform_with_canvas().affine_inverse() * panels._drag_pointer, data)


class GridTarget extends Control:
	var panels: Control
	var area := ""

	func _can_drop_data(_at_position: Vector2, data: Variant) -> bool:
		return data is Dictionary and data.get("type", "") == "estd-item" and data.area == area

	func _drop_data(_at_position: Vector2, data: Variant) -> void:
		panels._grid_drop(area, get_global_transform_with_canvas().affine_inverse() * panels._drag_pointer, data)


class WorldTarget extends Control:
	var panels: Control

	func _can_drop_data(_at_position: Vector2, data: Variant) -> bool:
		return data is Dictionary and data.get("type", "") == "estd-item" and panels._can_target(String(data.id)) \
			and panels._world_target_allowed(panels._drag_pointer)

	func _drop_data(_at_position: Vector2, data: Variant) -> void:
		panels._apply_world(String(data.id), panels._drag_pointer)

	func _gui_input(event: InputEvent) -> void:
		if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT and event.pressed and not String(panels._armed).is_empty():
			panels._apply_world(String(panels._armed), get_global_transform_with_canvas() * event.position)
			accept_event()
