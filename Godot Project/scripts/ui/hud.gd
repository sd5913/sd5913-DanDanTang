extends CanvasLayer

const OfficeText := preload("res://scripts/ui/office_text.gd")
const OfficeSkin := preload("res://scripts/combat/office_structure_skin.gd")

const Atlas := preload("res://scripts/ui/atlas.gd")
const OfficeHome := preload("res://scripts/ui/office_home.gd")
const TowerRange := preload("res://scripts/ui/tower_range.gd")
const TowerInspection := preload("res://scripts/ui/tower_inspection.gd")
const Rules := preload("res://scripts/combat/combat_rules.gd")
const Alerts := preload("res://scripts/combat/alerts.gd")
const Content := preload("res://scripts/progression/progression_content.gd")
const Growth := preload("res://scripts/progression/progression.gd")
const Evacuation := preload("res://scripts/core/evacuation.gd")
const ExpeditionTheme := preload("res://scripts/ui/expedition_theme.gd")
const PhoneCatalog := preload("res://scripts/ui/office_phone_catalog.gd")
const ExpeditionOptions := preload("res://scripts/ui/expedition_options.gd")
const ExpeditionReceipt := preload("res://scripts/ui/expedition_receipt.gd")
const FieldHudHealth := preload("res://scripts/ui/field_hud_health.gd")
const FieldHudIcon := preload("res://scripts/ui/field_hud_icon.gd")
const FieldHudWeapon := preload("res://scripts/ui/field_hud_weapon.gd")
const FieldContextNote := preload("res://scripts/ui/field_context_note.gd")
const HUD_FONT := preload("res://assets/ui/fonts/Cabin.ttf")
const FUNDS_ICON := preload("res://assets/ui/hud/coin-yen.svg")
const FUNDS_NOISE := preload("res://assets/ui/hud/coin-noise.png")
const PAPER_TEXTURE := preload("res://assets/ui/hud/figma-paper-texture.gdshader")
const PAUSE_RUNNING := preload("res://assets/ui/hud/pause-running.png")
const PAUSE_RUNNING_HOVER := preload("res://assets/ui/hud/pause-running-hover.png")
const PAUSE_PAUSED := preload("res://assets/ui/hud/pause-paused.png")
const PAUSE_PAUSED_HOVER := preload("res://assets/ui/hud/pause-paused-hover.png")
const BACKPACK_DEFAULT := preload("res://assets/ui/hud/backpack-default.png")
const BACKPACK_HOVER := preload("res://assets/ui/hud/backpack-hover.png")
const BACKPACK_SELECTED := preload("res://assets/ui/hud/backpack-selected.png")
const BUILD_DEFAULT := preload("res://assets/ui/hud/build-default.png")
const BUILD_HOVER := preload("res://assets/ui/hud/build-hover.png")
const BUILD_SELECTED := preload("res://assets/ui/hud/build-selected.png")
const KEYCAP_SQUARE := preload("res://assets/ui/hud/keycap-square.png")
const DISCLOSURE_OPEN := preload("res://assets/ui/hud/disclosure-caret-down.svg")
const DISCLOSURE_CLOSED := preload("res://assets/ui/hud/disclosure-caret-right.svg")
const BRIEFING_PROGRESS_TRACK := preload("res://assets/ui/hud/briefing-progress-track.png")
const BRIEFING_PROGRESS_FILL := preload("res://assets/ui/hud/briefing-progress-fill.png")
const BRIEFING_TITLE_SIZE := 20
const BRIEFING_BODY_SIZE := 16
const BRIEFING_WIDTH := 224.0
const PauseMenu := preload("res://scripts/ui/pause_menu.gd")
const INK := ExpeditionTheme.TEXT
const DIM := ExpeditionTheme.MUTED
const AMBER := ExpeditionTheme.FOCUS
const TEAL := ExpeditionTheme.CONFIRM
const WAVE_SAMPLE_TICKS := 15
const WAVE_COMPACT_HEIGHT := 800.0
const WAVE_PHASES := {
	"gathering": "集结", "marching": "出征", "searching": "查岗",
	"fighting": "交战", "resting": "休整",
}
const RAID_PHASES := ["marching", "searching", "fighting"]
const DEPARTURE_WAIT := {
	"mustering": "驻军尚未集满", "active_raid": "等待本轮任务结束",
	"camp_alarm": "营地警戒，暂缓出征", "capacity": "等待空缺编制",
}
const CAMP_WARNINGS := {"under_attack": "营地受袭", "defending": "营地防卫"}
const WAVE_ROLES := {
	"soldier": "步兵", "medium": "中型", "heavy": "重型", "ranged": "枪手", "sapper": "工兵",
}

const WAVE_COMPACT_ROLES := {
	"soldier": "员工", "medium": "组长", "heavy": "强拆员", "ranged": "催工专员", "sapper": "维修员",
}

const LOCALE_BINDINGS := &"office_locale_bindings"

var host: Node
var root: Control
var home: Control
var field: Control
var pause_box: PauseMenu
var seed_edit: LineEdit
var objective: Button
var contextual: FieldContextNote
var inspection_box: PanelContainer
var inspection: TowerInspection
var feedback: FieldContextNote
var map: Control
var panels: Control
var notice_left := 0.0
var refresh_clock := 0.0
var confirm_box: ConfirmationDialog
var _flight_confirm: ConfirmationDialog
var legacy_row: HFlowContainer
var _legacy_heading: Label
var retry_button: Button
var report_button: Button
var report_box: PanelContainer
var _receipt: ExpeditionReceipt
var _report_warehouse: Button
var _end_button: Button
var settings_box: PanelContainer
var _preferences: ExpeditionOptions
var _help_box: PanelContainer
var _help_current: Label
var _topic_labels: Array[Label] = []
var _topic_titles: Array[Label] = []

var _home_menu: OfficeHome
var _home_tool_open := false
var _home_tool_return: PanelContainer
var _home_research_id := ""
var _home_growth := Growth.new()
var _settings_archive: HFlowContainer
var _settings_action: HFlowContainer
var _seed_row: HBoxContainer
var _help_topics: Array[Button] = []
var _help_entries: Array[Control] = []
var _help_links: HFlowContainer


var _language_pickers: Array[OptionButton] = []
var _notice_message: Dictionary = {}
var _license_box: PanelContainer
var _license_text: Label
var _modal_backdrop: ColorRect
var _overlay_stack: Array[PanelContainer] = []
var danger: Panel
var _shake_left := 0.0
var commit_overlay: ColorRect
var commit_label: Label
var ui_scale := 1.0
var _applied_scale := 0.0

var _objective_box: VBoxContainer
var _objective_meta: HBoxContainer
var _objective_stage: Label
var _objective_route: TextureRect
var _objective_detail: Label
var _objective_progress: TextureProgressBar
var _flight_steps: HBoxContainer
var _flight_labels: Array[Label] = []
var _boarding_manifest: Label
var _event_detail: Label
var _guide_box: VBoxContainer
var _pause_button: FieldHudIcon
var _map_box: Control
var _map_tracking: Label
var _life_box: FieldHudHealth
var _equip_box: VBoxContainer
var _weapon_slots: HBoxContainer
var _weapons: Array[FieldHudWeapon] = []
var _field_controls: VBoxContainer
var _backpack_button: FieldHudIcon
var _build_button: FieldHudIcon
var _build_wheel: Control
var _build_hud: Control
const FUNDS_FEEDBACK_SECONDS := 1.25
const FUNDS_FEEDBACK_LABELS := {
	"mining": "办公物资回收 +%d",
	"kills": "绩效奖金 +%d",
	"production": "部门拨款 +%d",
	"extraction": "设备回收收益 +%d",
	"camp": "撤销管理部门奖励 +%d",
	"redundant_blueprint": "重复图纸回收 +%d",
	"research_refund": "研发经费退回 +%d",
	"build.tower": "防御设备采购 -%d",
	"build.wall": "工位防护采购 -%d",
	"build.base": "设立临时部门 -%d",
	"research": "研发经费申请 -%d",
	"craft": "工坊制造支出 -%d",
	"shelter.heal": "医务支出 -%d",
	"shelter.repair": "设施整修支出 -%d",
}
var _funds_box: FieldContextNote
var _funds_badge: PanelContainer
var _funds_contents: HBoxContainer
var _funds_icon_slot: Control
var _funds_icon: TextureRect
var _funds_paper := StyleBoxFlat.new()
var _funds_texture := ShaderMaterial.new()
var _funds_shadow: ColorRect
var _funds_font := FontVariation.new()
var _shortcut_font := FontVariation.new()
var _funds_pending: Dictionary[String, int] = {}
var _funds_message := ""
var _funds_amount := 0
var _funds_remaining := 0.0
var _funds_dirty := false

var _gold: Label
var _field_actions: HFlowContainer
var _service_button: Button
var _radio_button: Button
var _signal_button: Button
var _abort_button: Button
var _context_box: FieldContextNote
var _alert_box: FieldContextNote
var _wave_box: VBoxContainer
var _wave_details: VBoxContainer
var _wave_summary: Label
var _wave_heading: Button
var _wave_strength: Label
var _wave_muster: Label
var _wave_wait: Label
var _wave_forecast: Label
var _wave_progress: TextureProgressBar
var _wave_scene_id := 0
var _wave_compact := false
var _wave_sample_tick := -WAVE_SAMPLE_TICKS
var _wave_destroyed := false
var _wave_available := false
var _pointer_surfaces: Array[Control] = []
var _range_preview: TowerRange


func label(parent: Control, words: String, font_size: int, tint := INK) -> Label:
	var result := Label.new()
	result.text = words
	ExpeditionTheme.size_text(result, font_size, ui_scale)
	result.add_theme_color_override("font_color", tint)
	result.mouse_filter = Control.MOUSE_FILTER_IGNORE
	parent.add_child(result)
	return result


func button(parent: Control, words: String, action: Callable, strong := false, icon_id := "") -> Button:
	var result := Button.new()
	result.text = words
	if strong:
		result.theme_type_variation = &"PrimaryButton"
	result.icon = ExpeditionTheme.icon(icon_id)
	result.expand_icon = true
	ExpeditionTheme.size_text(result, 22, ui_scale)
	result.custom_minimum_size.y = ExpeditionTheme.BUTTON_HEIGHT
	# Click focus gives feedback without allowing the backpack shortcut to
	# tab through the entire field HUD.
	result.focus_mode = Control.FOCUS_CLICK
	parent.add_child(result)
	result.pressed.connect(action)
	return result


func bind_locale_text(control: Node, property: StringName, content: Callable) -> void:
	var properties: Dictionary = control.get_meta(LOCALE_BINDINGS, {})
	properties[property] = content
	control.set_meta(LOCALE_BINDINGS, properties)
	control.set(property, content.call())


func locale_label(parent: Control, source: String, font_size: int, tint := INK) -> Label:
	var control := label(parent, "", font_size, tint)
	bind_locale_text(control, &"text", func() -> String: return OfficeText.line(source))
	return control


func _locale_button(parent: Control, source: String, action: Callable, strong := false, icon_id := "") -> Button:
	var control := button(parent, "", action, strong, icon_id)
	bind_locale_text(control, &"text", func() -> String: return OfficeText.line(source))
	return control


func _refresh_locale_bindings(node: Node) -> void:
	var properties: Dictionary = node.get_meta(LOCALE_BINDINGS, {})
	for property: StringName in properties:
		var content: Callable = properties[property]
		node.set(property, content.call())
	for child in node.get_children():
		_refresh_locale_bindings(child)


func _add_language_picker(parent: Control, picker_name: StringName, tint := DIM) -> void:
	var row := group(parent, false, 10)
	var heading := locale_label(row, "语言", 20, tint)
	heading.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var picker := OptionButton.new()
	picker.name = picker_name
	row.add_child(picker)
	_setup_language_picker(picker)


func _setup_language_picker(picker: OptionButton) -> void:
	picker.allow_reselect = true
	picker.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	picker.custom_minimum_size = Vector2(138, 42)
	ExpeditionTheme.size_text(picker, 20, ui_scale)
	picker.add_item("简体中文")
	picker.set_item_metadata(0, "zh_CN")
	picker.add_item("English")
	picker.set_item_metadata(1, "en")
	_language_pickers.append(picker)
	_sync_language_picker(picker)
	picker.item_selected.connect(func(index: int) -> void:
		host.set_player_locale(String(picker.get_item_metadata(index))))


func _sync_language_picker(picker: OptionButton) -> void:
	picker.select(1 if OfficeText.locale() == "en" else 0)



func _layout_home_tools() -> void:
	var workspace := Rect2(root.size * Vector2(.19, .10), root.size * Vector2(.62, .80))
	panels.set_home_workspace(workspace)


func group(parent: Control, vertical: bool, spacing: int) -> BoxContainer:
	var box: BoxContainer = VBoxContainer.new() if vertical else HBoxContainer.new()
	box.add_theme_constant_override("separation", spacing)
	box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	parent.add_child(box)
	return box


func flow(parent: Control) -> HFlowContainer:
	var box := HFlowContainer.new()
	box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	parent.add_child(box)
	return box


func area(parent: Control, variant: StringName, anchors: Vector4, offsets: Vector4) -> PanelContainer:
	var panel := PanelContainer.new()
	panel.theme_type_variation = variant
	parent.add_child(panel)
	panel.anchor_left = anchors.x
	panel.anchor_top = anchors.y
	panel.anchor_right = anchors.z
	panel.anchor_bottom = anchors.w
	_place(panel, offsets)
	return panel


func fill(parent: Node) -> Control:
	var control := Control.new()
	parent.add_child(control)
	control.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	control.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return control


func setup(game: Node, panel_script: Script) -> void:
	host = game
	root = fill(self)
	root.theme = ExpeditionTheme.build(ui_scale)
	_setup_home()
	_setup_field()
	panels = panel_script.new()
	root.add_child(panels)
	panels.setup(host)
	panels.install_home_inventory(_home_menu.warehouse, _home_menu.backpack)
	panels.hide()
	_setup_overlays()
	_funds_box.move_to_front()
	root.resized.connect(_layout_field)
	_funds_badge.minimum_size_changed.connect(_layout_funds_badge, CONNECT_DEFERRED)
	_guide_box.minimum_size_changed.connect(_layout_guide, CONNECT_DEFERRED)
	_guide_box.visibility_changed.connect(_layout_guide, CONNECT_DEFERRED)
	_map_box.resized.connect(_layout_right_side, CONNECT_DEFERRED)
	_pause_button.minimum_size_changed.connect(_layout_field, CONNECT_DEFERRED)
	_field_controls.minimum_size_changed.connect(_layout_right_side, CONNECT_DEFERRED)
	_field_controls.resized.connect(_layout_right_panels, CONNECT_DEFERRED)
	_equip_box.resized.connect(_layout_right_panels, CONNECT_DEFERRED)
	_build_wheel.visibility_changed.connect(_refresh_hud_buttons)
	inspection_box.visibility_changed.connect(_layout_field_notes)
	panels.visibility_changed.connect(refresh, CONNECT_DEFERRED)
	panels.visibility_changed.connect(_sync_home_tools)
	root.resized.connect(_layout_home_tools)
	panels.active_panel_changed.connect(_refresh_hud_buttons)
	_modal_backdrop.visibility_changed.connect(refresh, CONNECT_DEFERRED)
	_funds_box.resized.connect(_layout_top_notes, CONNECT_DEFERRED)
	_funds_box.visibility_changed.connect(_layout_top_notes, CONNECT_DEFERRED)
	apply_options()
	_home_menu.focus_primary.call_deferred()



func _setup_home() -> void:
	_home_menu = OfficeHome.new()
	root.add_child(_home_menu)
	home = _home_menu
	_home_menu.title_started.connect(_start_from_title)
	_home_menu.preparation_started.connect(_start_from_preparation)
	_home_menu.settings_requested.connect(show_settings)
	_home_menu.guide_requested.connect(_show_help)
	_home_menu.staging_requested.connect(_open_home_tool.bind("warehouse", null))
	_home_menu.backpack.equipment_requested.connect(_open_home_tool.bind("backpack", null))
	_home_menu.research.row_requested.connect(_choose_home_research)
	_home_menu.research.action_requested.connect(_purchase_home_research)


func _home_checkpoint() -> bool:
	return String(host.resume_data.get("phase", "")) in ["FIELD", "ARRIVAL"]


func _home_pending_save() -> bool:
	return not String(host.pending).is_empty() or String(host.resume_data.get("phase", "")).ends_with("_COMMIT_PENDING")


func _start_from_title() -> void:
	if _home_checkpoint() or _home_pending_save():
		host.perform("resume", {})
		return
	if not host.writable:
		notify(OfficeText.line("档案只读 · 请先关闭其他游戏窗口，或恢复备份"))
		return
	if host.phase == "RESULT" or host.run.is_empty():
		var reply: Dictionary = host.perform("prepare_next", {"seed": seed_edit.text})
		if not reply.ok:
			return
	seed_edit.clear()
	_set_home_preparation(true)


func _start_from_preparation() -> void:
	if not _home_growth.visible_staging(host.profile).is_empty():
		notify(OfficeText.line("请先整理结算暂存"))
		_home_menu.warehouse.set_staging(_home_growth.visible_staging(host.profile).size())
		_open_home_tool("warehouse", null)
		return
	host.perform("deploy", {})


func _set_home_preparation(active: bool) -> void:
	_home_menu.set_preparing(active)
	panels.set_home_inventory_active(active)
	if active:
		_refresh_home_research()
	_home_menu.focus_primary.call_deferred()


func _refresh_home_research() -> void:
	var rows: Array[Dictionary] = []
	for id: String in PhoneCatalog.IDS:
		var status := _home_growth.device_research_status(id, host.run, host.profile)
		if status.default_owned:
			continue
		var progress := "%d / %d" % [status.archived_count, status.parts.size()]
		var detail := OfficeText.line("无限备用耗材。弹匣容量和装填时间不变。")
		if status.unlimited and not status.legacy_claim:
			detail = OfficeText.line("已完成研究") + "\n" + detail
		elif int(status.archived_count) < status.parts.size():
			detail += "\n" + OfficeText.line("需先归档三个不同组件。")
		rows.append({"id": id, "name": PhoneCatalog.name_for(id), "price": -1, "progress": progress,
			"detail": detail, "status": status})
	if rows.is_empty():
		return
	var chosen := rows[0]
	for row: Dictionary in rows:
		if row.id == _home_research_id:
			chosen = row
			break
	_home_research_id = chosen.id
	var available: bool = host.can_use_device_research() and chosen.status.can_research
	var action := OfficeText.line("领取旧版冲锋枪" if chosen.status.legacy_claim else "永久研究")
	_home_menu.research.present("research", "", rows, _home_research_id, chosen,
		{"disabled": not available, "tooltip": chosen.detail, "name": action,
			"caption": "Research" if OfficeText.locale() == OfficeText.ENGLISH else "研究"})


func _choose_home_research(index: int) -> void:
	var ids := PhoneCatalog.IDS.filter(func(id: String) -> bool: return not Content.weapon_parts(id).is_empty())
	if index >= 0 and index < ids.size():
		_home_research_id = ids[index]
		_refresh_home_research()


func _purchase_home_research() -> void:
	host.perform("shelter_upgrade_weapon", {"weapon": _home_research_id})
	_refresh_home_research()
	panels.refresh_home_inventory()


func _sample_button(parent: Control, source: String, action: Callable, variant: StringName, icon_id := "") -> Button:
	var control := _locale_button(parent, source, action, false, icon_id)
	control.theme_type_variation = variant
	control.focus_mode = Control.FOCUS_ALL
	control.custom_minimum_size.y = 42
	ExpeditionTheme.size_text(control, 20, ui_scale)
	return control



func _sync_home_tools() -> void:
	_sync_modal_input()
	if panels.visible or not _home_tool_open:
		return
	_home_tool_open = false
	var restore := _home_tool_return
	_home_tool_return = null
	_sync_modal_input()
	if not home.visible:
		return
	if is_instance_valid(restore):
		_restore_home_tool.call_deferred(restore)
	else:
		_home_menu.focus_primary.call_deferred()


func _restore_home_tool(overlay: PanelContainer) -> void:
	if home.visible:
		_show_overlay(overlay, "settings" if overlay == settings_box else "help")


func _open_home_tool(id: String, source: PanelContainer) -> void:
	if source:
		_hide_overlay(source, "settings" if source == settings_box else "help")
	_home_tool_return = source
	_home_tool_open = true
	panels.show_home_tool(id)
	_sync_modal_input()


func _setup_field() -> void:
	field = fill(root)
	_range_preview = TowerRange.new()
	_range_preview.game = host
	_range_preview.mouse_filter = Control.MOUSE_FILTER_IGNORE
	field.add_child(_range_preview)
	_range_preview.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	danger = Panel.new()
	var edge := ExpeditionTheme.flat(Color.TRANSPARENT, Color(ExpeditionTheme.DANGER, 0.65), 0, 0, 0)
	edge.set_border_width_all(9)
	edge.draw_center = false
	danger.add_theme_stylebox_override("panel", edge)
	danger.mouse_filter = Control.MOUSE_FILTER_IGNORE
	field.add_child(danger)
	danger.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	danger.hide()

	_guide_box = group(field, true, 12)
	_objective_box = group(_guide_box, true, 4)
	var objective_group := group(_objective_box, true, 5)
	objective = _briefing_header(_objective_box, objective_group)
	_objective_meta = group(objective_group, false, 7)
	_objective_route = _icon(_objective_meta, "")
	_objective_route.hide()
	_objective_stage = _briefing_label(_objective_meta)
	_objective_stage.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_flight_steps = group(objective_group, false, 4)
	for source: String in ["电台", "信号", "守点", "登机"]:
		var caption := _briefing_label(_flight_steps)
		bind_locale_text(caption, &"text", func() -> String: return OfficeText.line(source))
		caption.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		_flight_labels.append(caption)
	_flight_steps.hide()
	_objective_detail = _briefing_label(objective_group)
	_objective_progress = _briefing_progress(objective_group)
	_boarding_manifest = _briefing_label(objective_group)
	_boarding_manifest.mouse_filter = Control.MOUSE_FILTER_PASS
	_boarding_manifest.hide()
	_event_detail = _briefing_label(objective_group)
	_field_actions = flow(objective_group)
	_service_button = _locale_button(_field_actions, "基地服务", open_panel.bind("workshop"), false, "research")
	_radio_button = _locale_button(_field_actions, "呼叫撤离", func(): host.perform("radio", {}), false, "radio")
	_signal_button = _locale_button(_field_actions, "信号", func(): host.perform("signal", {}))
	bind_locale_text(_signal_button, &"text", func() -> String:
		return OfficeText.line("发信号 · %s") % host.action_caption(&"signal"))
	bind_locale_text(_signal_button, &"tooltip_text", func() -> String: return host.action_caption(&"signal"))
	_abort_button = _locale_button(_field_actions, "中止航班", _ask_abort_flight)
	for action: Button in [_service_button, _radio_button, _signal_button, _abort_button]:
		ExpeditionTheme.size_text(action, BRIEFING_BODY_SIZE, ui_scale)
		_briefing_button_text(action)
		_pointer_surfaces.append(action)
	_objective_box.hide()
	_guide_box.hide()

	_map_box = Control.new()
	_map_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	field.add_child(_map_box)
	_map_box.set_anchors_preset(Control.PRESET_TOP_RIGHT)
	_pointer_surfaces.append(_map_box)
	map = Atlas.new()
	map.host = host
	map.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	map.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_map_box.add_child(map)
	map.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var compass := locale_label(_map_box, "↑ 北", 17, Color("#32333a"))
	compass.anchor_left = .23
	compass.anchor_right = .77
	compass.anchor_top = .04
	compass.anchor_bottom = .13
	compass.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	compass.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_map_tracking = label(_map_box, "", 16, Color("#32333a"))
	_map_tracking.anchor_left = .20
	_map_tracking.anchor_right = .80
	_map_tracking.anchor_top = .84
	_map_tracking.anchor_bottom = .93
	_map_tracking.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_map_tracking.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_map_tracking.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_map_tracking.hide()

	_life_box = FieldHudHealth.new()
	field.add_child(_life_box)
	_pointer_surfaces.append(_life_box)
	_shortcut_font.base_font = HUD_FONT
	_shortcut_font.variation_opentype = {"wght": 500}
	_pause_button = FieldHudIcon.new()
	_pause_button.setup(preload("res://assets/ui/hud/keycap-esc.png"), _shortcut_font,
		host.action_caption(&"cancel_action"), Vector2(40, 41), 46.0, 0.0)
	_pause_button.set_figma_art_offset(Vector2(-4, -2.2))
	field.add_child(_pause_button)
	_pause_button.pressed.connect(func(): host.perform("pause", {}))
	_pointer_surfaces.append(_pause_button)

	_equip_box = group(field, true, 6)
	_equip_box.set_anchors_preset(Control.PRESET_CENTER_BOTTOM)
	_equip_box.grow_vertical = Control.GROW_DIRECTION_BEGIN
	_weapon_slots = group(_equip_box, false, 21)
	_weapon_slots.alignment = BoxContainer.ALIGNMENT_CENTER
	for slot: int in [1, 2]:
		var weapon := FieldHudWeapon.new()
		var action := &"weapon_1" if slot == 1 else &"weapon_2"
		weapon.setup_weapon(KEYCAP_SQUARE, _shortcut_font, host.action_caption(action), slot == 1)
		_weapon_slots.add_child(weapon)
		weapon.pressed.connect(_switch_weapon.bind(slot))
		if slot == 2:
			weapon.mouse_entered.connect(func(): panels.hover_secondary_weapon(weapon))
		_pointer_surfaces.append(weapon)
		_weapons.append(weapon)
	_field_controls = group(field, true, 14)
	_field_controls.anchor_left = 1.0
	_field_controls.anchor_right = 1.0
	_backpack_button = FieldHudIcon.new()
	_backpack_button.setup(KEYCAP_SQUARE, _shortcut_font,
		host.action_caption(&"backpack"), Vector2(42, 40), 24.0, 0.0)
	_backpack_button.set_figma_art_offset(Vector2(-4, -1.3))
	_backpack_button.size_flags_horizontal = Control.SIZE_SHRINK_END
	_field_controls.add_child(_backpack_button)
	_backpack_button.pressed.connect(toggle_backpack)
	bind_locale_text(_backpack_button, &"tooltip_text", func() -> String: return OfficeText.line("打开背包 · ") + host.action_caption(&"backpack"))
	_build_button = FieldHudIcon.new()
	_build_button.setup(KEYCAP_SQUARE, _shortcut_font,
		host.action_caption(&"build_tower"), Vector2(42, 38), 24.0, 0.0)
	_build_button.set_figma_art_offset(Vector2(-4, -1.3))
	_build_button.size_flags_horizontal = Control.SIZE_SHRINK_END
	_field_controls.add_child(_build_button)
	_build_button.pressed.connect(host.toggle_construction)
	bind_locale_text(_build_button, &"tooltip_text", func() -> String:
		return OfficeText.line("%s 切换建造模式") % host.action_caption(&"build_tower"))
	_pointer_surfaces.append(_backpack_button)
	_pointer_surfaces.append(_build_button)

	_funds_badge = _field_surface(&"HudSurface", Vector4.ZERO)
	var badge_art := CanvasGroup.new()
	_funds_texture.shader = PAPER_TEXTURE
	_funds_texture.set_shader_parameter("figma_noise", FUNDS_NOISE)
	badge_art.material = _funds_texture
	field.add_child(badge_art)
	_funds_shadow = ColorRect.new()
	_funds_shadow.color = Color("#c25050")
	_funds_shadow.mouse_filter = Control.MOUSE_FILTER_IGNORE
	badge_art.add_child(_funds_shadow)
	_funds_badge.reparent(badge_art, false)
	_funds_paper.bg_color = Color("#f1e7e6")
	_funds_badge.add_theme_stylebox_override("panel", _funds_paper)
	_funds_contents = group(_funds_badge, false, 24)
	_funds_icon_slot = Control.new()
	_funds_icon_slot.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_funds_contents.add_child(_funds_icon_slot)
	_funds_icon = TextureRect.new()
	_funds_icon.texture = FUNDS_ICON
	_funds_icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_funds_icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_funds_icon.rotation_degrees = -8.26
	_funds_icon_slot.add_child(_funds_icon)
	bind_locale_text(_funds_badge, &"tooltip_text", func() -> String: return OfficeText.line("部门经费"))
	_gold = label(_funds_contents, "", 20, Color("#4f4fac"))
	_funds_font.base_font = HUD_FONT
	_funds_font.variation_opentype = {TextServerManager.get_primary_interface().name_to_tag("wght"): 700}
	_gold.add_theme_font_override("font", _funds_font)
	_gold.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_gold.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_gold.name = "FundsBalance"
	_funds_box = FieldContextNote.new()
	_funds_box.kind = FieldContextNote.Kind.FUNDS
	root.add_child(_funds_box)

	_build_wheel = preload("res://scripts/ui/build_wheel.gd").new()
	field.add_child(_build_wheel)
	_build_wheel.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_build_wheel.setup(host)
	_build_wheel.picked.connect(host.choose_construction)
	_pointer_surfaces.append(_build_wheel)
	_build_hud = preload("res://scripts/ui/field_build_hud.gd").new()
	field.add_child(_build_hud)
	_build_hud.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)

	_inspection_setup()
	_context_box = FieldContextNote.new()
	field.add_child(_context_box)
	contextual = _context_box
	_pointer_surfaces.append(_context_box)

	_alert_box = FieldContextNote.new()
	_alert_box.kind = FieldContextNote.Kind.ALERT
	field.add_child(_alert_box)
	_pointer_surfaces.append(_alert_box)
	_setup_wave()
	feedback = FieldContextNote.new()
	feedback.kind = FieldContextNote.Kind.FEEDBACK
	root.add_child(feedback)


func _setup_wave() -> void:
	_wave_box = group(_guide_box, true, 4)
	_wave_box.name = "WaveDispatch"
	var contents := group(_wave_box, true, 4)
	_wave_heading = _briefing_header(_wave_box, contents)
	_wave_heading.name = "WaveHeading"
	_wave_summary = _briefing_label(contents)
	_wave_details = group(contents, true, 4)
	_wave_strength = _briefing_label(_wave_details)
	_wave_strength.name = "WaveRoster"
	_wave_muster = _briefing_label(_wave_details)
	_wave_muster.name = "WaveMuster"
	_wave_wait = _briefing_label(_wave_details)
	_wave_wait.name = "WaveWait"
	_wave_forecast = _briefing_label(_wave_details)
	_wave_forecast.name = "WaveForecast"
	_wave_progress = _briefing_progress(_wave_details)
	_wave_details.hide()
	_wave_box.hide()


func _briefing_header(section: VBoxContainer, body: VBoxContainer) -> Button:
	var header := Button.new()
	header.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	header.alignment = HORIZONTAL_ALIGNMENT_LEFT
	header.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	header.focus_mode = Control.FOCUS_CLICK
	header.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	header.toggle_mode = true
	header.set_pressed_no_signal(true)
	header.icon = DISCLOSURE_OPEN
	header.add_theme_constant_override("h_separation", 8)
	var empty := StyleBoxEmpty.new()
	for state in ["normal", "pressed", "hover", "hover_pressed", "focus"]:
		header.add_theme_stylebox_override(state, empty)
	ExpeditionTheme.size_text(header, BRIEFING_TITLE_SIZE, ui_scale)
	_briefing_outline(header)
	_briefing_button_text(header)
	section.add_child(header)
	section.move_child(header, 0)
	header.toggled.connect(func(expanded: bool):
		header.icon = DISCLOSURE_OPEN if expanded else DISCLOSURE_CLOSED
		body.visible = expanded)
	_pointer_surfaces.append(header)
	return header


func _briefing_label(parent: Control) -> Label:
	var copy := label(parent, "", BRIEFING_BODY_SIZE)
	copy.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_briefing_outline(copy)
	return copy


func _briefing_outline(copy: Control) -> void:
	copy.add_theme_color_override("font_outline_color", Color("#172026"))
	copy.add_theme_constant_override("outline_size", 5)


func _briefing_button_text(control: Button) -> void:
	for role in ["font_color", "font_hover_color", "font_pressed_color", "font_hover_pressed_color", "font_focus_color", "font_disabled_color"]:
		control.add_theme_color_override(role, INK)


func _briefing_progress(parent: Control) -> TextureProgressBar:
	var bar := TextureProgressBar.new()
	bar.texture_under = BRIEFING_PROGRESS_TRACK
	bar.texture_progress = BRIEFING_PROGRESS_FILL
	bar.nine_patch_stretch = true
	bar.stretch_margin_left = 9
	bar.stretch_margin_right = 9
	bar.max_value = 1.0
	bar.step = 0.0
	bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	parent.add_child(bar)
	return bar


func _layout_wave_details() -> void:
	var flight := String(host.events.s.get("flight", "IDLE"))
	var pressure: bool = flight in ["DEFENDING", "BOARDING_WINDOW"] or host.alert_priority >= Alerts.PRIORITY.raid_departed
	_wave_details.visible = not pressure
	_wave_summary.visible = pressure and not _wave_summary.text.is_empty()


func _inspection_setup() -> void:
	inspection_box = _field_surface(&"HudSurface", Vector4(1, 0, 1, 0))
	var scroll := ScrollContainer.new()
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	inspection_box.add_child(scroll)
	inspection = TowerInspection.new()
	inspection.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(inspection)
	inspection.setup(self)
	inspection.terrain.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	inspection.final_values.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	inspection_box.hide()


func _setup_overlays() -> void:
	pause_box = PauseMenu.new()
	root.add_child(pause_box)
	pause_box.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	pause_box.setup(self)
	confirm_box = ConfirmationDialog.new()
	confirm_box.exclusive = true
	root.add_child(confirm_box)
	bind_locale_text(confirm_box, &"title", func() -> String: return OfficeText.line("结束远征"))
	bind_locale_text(confirm_box, &"dialog_text", func() -> String: return OfficeText.line("结束本次远征？未带回的物品与本次研究将丢失。"))
	bind_locale_text(confirm_box, &"ok_button_text", func() -> String: return OfficeText.line("结束远征"))
	bind_locale_text(confirm_box, &"cancel_button_text", func() -> String: return OfficeText.line("取消"))
	confirm_box.confirmed.connect(func(): host.perform("abandon", {}))
	_flight_confirm = ConfirmationDialog.new()
	_flight_confirm.exclusive = true
	root.add_child(_flight_confirm)
	bind_locale_text(_flight_confirm, &"dialog_text", func() -> String: return OfficeText.line("中止本次航班？守点进度将清零，可用新信号弹重新呼叫。"))
	bind_locale_text(_flight_confirm, &"ok_button_text", func() -> String: return OfficeText.line("中止航班"))
	bind_locale_text(_flight_confirm, &"cancel_button_text", func() -> String: return OfficeText.line("取消"))
	_flight_confirm.confirmed.connect(func(): host.perform("abort_flight", {}))
	_modal_backdrop = ColorRect.new()
	_modal_backdrop.color = Color(ExpeditionTheme.BACKGROUND, .62)
	_modal_backdrop.mouse_filter = Control.MOUSE_FILTER_STOP
	root.add_child(_modal_backdrop)
	_modal_backdrop.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_modal_backdrop.hide()
	settings_box = area(root, &"IntranetSurface", Vector4(.28, .11, .72, .89), Vector4.ZERO)
	settings_box.theme_type_variation = &"DeskPaper"
	var settings := _overlay_contents(settings_box, "设置", "settings")
	_add_language_picker(settings, &"SettingsLanguage", ExpeditionTheme.PAPER_INK)
	_preferences = ExpeditionOptions.new()
	settings.add_child(_preferences)
	_preferences.setup(self, host)
	_setup_home_settings(settings)
	root.move_child(_modal_backdrop, panels.get_index())
	_setup_report()
	_setup_help()
	commit_overlay = ColorRect.new()
	commit_overlay.color = Color(ExpeditionTheme.BACKGROUND, 0.67)
	root.add_child(commit_overlay)
	commit_overlay.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	commit_overlay.mouse_filter = Control.MOUSE_FILTER_STOP
	var commit_panel := area(commit_overlay, &"DeskPaper", Vector4(.29, .41, .71, .59), Vector4.ZERO)
	var commit_contents := group(commit_panel, true, 14)
	commit_contents.alignment = BoxContainer.ALIGNMENT_CENTER
	commit_label = label(commit_contents, "", 26, ExpeditionTheme.PAPER_INK)
	commit_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	commit_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	commit_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	var writing := _progress(commit_contents, &"ReceiptProgress")
	writing.indeterminate = true
	commit_overlay.hide()


func _setup_home_settings(settings: VBoxContainer) -> void:
	_settings_archive = flow(settings)
	for entry in [["档案", "archive"], ["整修", "maintenance"]]:
		_sample_button(_settings_archive, entry[0], _open_home_tool.bind(entry[1], settings_box), &"DeskButton")
	report_button = _sample_button(_settings_archive, "远征复盘", _show_report, &"DeskButton")
	_end_button = _sample_button(_settings_archive, "结束远征", ask_abandon, &"DeskLink")
	_settings_action = flow(settings)
	_seed_row = group(settings, false, 12)
	locale_label(_seed_row, "地形种子", 19, ExpeditionTheme.PAPER_INK)
	seed_edit = LineEdit.new()
	seed_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	bind_locale_text(seed_edit, &"placeholder_text", func() -> String: return OfficeText.line("随机"))
	bind_locale_text(seed_edit, &"accessibility_name", func() -> String: return OfficeText.line("地形种子"))
	ExpeditionTheme.size_text(seed_edit, 20, ui_scale)
	_seed_row.add_child(seed_edit)
	retry_button = _sample_button(_settings_action, "同种子再出击",
		func(): host.perform("deploy", {"seed": str(host.run.get("seed", 0))}), &"DeskLink")
	_legacy_heading = locale_label(settings, "本次传承", 20, ExpeditionTheme.PAPER_INK)
	legacy_row = flow(settings)


func _setup_report() -> void:
	report_box = area(root, &"DeskPaper", Vector4(.19, .095, .81, .905), Vector4.ZERO)
	var layout := group(report_box, true, 12)
	var header := group(layout, false, 10)
	var heading := locale_label(header, "远征复盘", 20, ExpeditionTheme.PAPER_MUTED)
	heading.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_report_warehouse = _sample_button(header, "整理仓库", _open_report_warehouse, &"DeskButton", "backpack")
	var back := _sample_button(header, "返回安全屋", _hide_overlay.bind(report_box, "report"), &"DeskPrimary")
	report_box.set_meta(&"back_button", back)
	var contents := _scroll_contents(layout, 12)
	_receipt = ExpeditionReceipt.new()
	_receipt.hud = self
	_receipt.add_theme_constant_override("separation", 12)
	contents.add_child(_receipt)
	report_box.hide()


func _scroll_contents(parent: Control, spacing: int) -> VBoxContainer:
	var scroll := ScrollContainer.new()
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.follow_focus = true
	parent.add_child(scroll)
	var contents := group(scroll, true, spacing) as VBoxContainer
	contents.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	return contents


func _overlay_contents(panel: PanelContainer, title: String, id: String) -> VBoxContainer:
	var layout := group(panel, true, 12)
	var header := group(layout, false, 10)
	var heading := locale_label(header, title, 35, ExpeditionTheme.PAPER_INK)
	heading.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var back := _sample_button(header, "返回", _hide_overlay.bind(panel, id), &"DeskButton")
	back.focus_mode = Control.FOCUS_ALL
	panel.set_meta(&"back_button", back)
	panel.hide()
	return _scroll_contents(layout, 14)



func _setup_help() -> void:
	_help_box = area(root, &"DeskPaper", Vector4(.22, .09, .78, .91), Vector4.ZERO)
	var contents := _overlay_contents(_help_box, "行动指南", "help")
	_help_current = label(contents, "", 21, ExpeditionTheme.PAPER_BLUE)
	_help_current.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	var columns := group(contents, false, 20)
	var navigation := group(columns, true, 8)
	var reading := group(columns, true, 10)
	reading.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var topics: Array[Dictionary] = host.help_topics()
	for index: int in topics.size():
		var topic := topics[index]
		var entry := group(reading, true, 10)
		_help_entries.append(entry)
		var tab := _sample_button(navigation, "", _select_help_topic.bind(index), &"DeskButton")
		tab.text = topic.title
		tab.alignment = HORIZONTAL_ALIGNMENT_LEFT
		_help_topics.append(tab)
		_topic_titles.append(label(entry, String(topic.title), 24, ExpeditionTheme.PAPER_INK))
		var detail := label(entry, topic.detail, 20, ExpeditionTheme.PAPER_MUTED)
		detail.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		_topic_labels.append(detail)
	_select_help_topic(0)
	_help_links = flow(contents)
	_sample_button(_help_links, "设备图鉴", _open_home_tool.bind("devices", _help_box), &"DeskButton")
	_sample_button(_help_links, "归档进度", _open_home_tool.bind("collection", _help_box), &"DeskButton")
	_sample_button(contents, "字体许可", _show_license, &"DeskLink")
	_license_box = area(root, &"DeskPaper", Vector4(.18, .09, .82, .91), Vector4.ZERO)
	var license_contents := _overlay_contents(_license_box, "Noto Sans SC 字体许可", "license")
	_license_text = label(license_contents, "", 19, ExpeditionTheme.PAPER_INK)
	_license_text.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART


func _select_help_topic(selected: int) -> void:
	for index: int in _help_entries.size():
		_help_entries[index].visible = index == selected
		_help_topics[index].theme_type_variation = &"DeskPrimary" if index == selected else &"DeskButton"


func _field_surface(variant: StringName, anchors: Vector4) -> PanelContainer:
	var panel := area(field, variant, anchors, Vector4.ZERO)
	_pointer_surfaces.append(panel)
	return panel


func _icon_label(parent: Control, icon_id: String, words: String, tint: Color) -> Label:
	var row := group(parent, false, 8)
	row.alignment = BoxContainer.ALIGNMENT_CENTER
	_icon(row, icon_id)
	var result := label(row, words, 22, tint)
	result.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	return result


func _icon(parent: Control, icon_id: String) -> TextureRect:
	var image := TextureRect.new()
	image.texture = ExpeditionTheme.icon(icon_id)
	image.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	image.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	image.custom_minimum_size = Vector2(27, 27)
	image.mouse_filter = Control.MOUSE_FILTER_IGNORE
	parent.add_child(image)
	return image


func _progress(parent: Control, variant: StringName) -> ProgressBar:
	var result := ProgressBar.new()
	result.theme_type_variation = variant
	result.max_value = 1.0
	result.step = 0.0
	result.show_percentage = false
	result.custom_minimum_size.y = 7.0
	result.mouse_filter = Control.MOUSE_FILTER_IGNORE
	parent.add_child(result)
	return result


func _layout_field() -> void:
	if not is_instance_valid(feedback) or root.size.x < 1.0 or root.size.y < 1.0:
		return
	var screen := root.size
	var compact_wave := screen.y < WAVE_COMPACT_HEIGHT
	if compact_wave != _wave_compact:
		_wave_compact = compact_wave
		_wave_sample_tick = -WAVE_SAMPLE_TICKS
	# Keep the exploration board's edge margins as the HUD scale changes.
	var board_scale := minf(screen.x / 1440.0, screen.y / 810.0)
	var unit := board_scale * ui_scale
	var margin := 45.0 * board_scale
	var top := 40.0 * board_scale
	var life_width := minf(304.0 * unit, screen.x * .24)
	var life_height := life_width * (56.0 / 304.0)
	_place(_life_box, Vector4(margin, top, margin + life_width, top + life_height))
	var pause_top := _life_box.get_rect().end.y + 26.0 * unit
	var spacing := roundi(1.44 * unit)
	if _shortcut_font.spacing_glyph != spacing:
		_shortcut_font.spacing_glyph = spacing
	_pause_button.set_hud_scale(unit)
	var pause_size := _pause_button.get_combined_minimum_size()
	_place(_pause_button, Vector4(margin, pause_top, margin + pause_size.x, pause_top + pause_size.y))
	_layout_guide()

	var map_width := minf(246.0 * unit, minf(screen.x * .23, screen.y * .40))
	var map_top := 39.0 * board_scale
	_place(_map_box, Vector4(-margin - map_width, map_top, -margin, map_top + map_width))
	for weapon: FieldHudWeapon in _weapons:
		weapon.set_hud_scale(unit)
	var separation := roundi(14.64 * unit)
	_weapon_slots.add_theme_constant_override("separation", separation)
	var equip_size := _equip_box.get_combined_minimum_size()
	var right_slot_x := _weapons[0].get_combined_minimum_size().x + separation
	var center := (_weapons[0].diamond_center_x() + right_slot_x + _weapons[1].diamond_center_x()) * .5
	var equip_bottom := -36.0 * board_scale
	_place(_equip_box, Vector4(-center, equip_bottom - equip_size.y, equip_size.x - center, equip_bottom))
	_layout_funds_badge()
	_layout_right_side()


func _layout_guide() -> void:
	var margin := _life_box.position.x
	var unit := margin / 45.0 * ui_scale
	var width := minf(BRIEFING_WIDTH * unit, root.size.x * .216)
	var top := _pause_button.get_rect().end.y + 48.0 * unit
	_objective_progress.custom_minimum_size.y = 8.0 * unit
	_wave_progress.custom_minimum_size.y = 8.0 * unit
	_place(_guide_box, Vector4(margin, top, margin + width, top))
	panels.set_guide_bottom(top + _guide_box.get_combined_minimum_size().y + 12.0 * unit if _guide_box.visible else 0.0)


func _layout_funds_badge() -> void:
	var unit := _life_box.position.x / 45.0 * ui_scale
	var coin_slot := 35.464 * unit
	var coin_side := 31.294 * unit
	_funds_icon_slot.custom_minimum_size = Vector2.ONE * coin_slot
	_funds_icon.size = Vector2.ONE * coin_side
	_funds_icon.pivot_offset = _funds_icon.size * .5
	_funds_icon.position = Vector2.ONE * ((coin_slot - coin_side) * .5)
	var separation := roundi(24.0 * unit)
	if _funds_contents.get_theme_constant("separation") != separation:
		_funds_contents.add_theme_constant_override("separation", separation)
	var margins := [7.0 * unit, unit, 14.0 * unit, unit]
	for side: Side in [SIDE_LEFT, SIDE_TOP, SIDE_RIGHT, SIDE_BOTTOM]:
		if not is_equal_approx(_funds_paper.get_content_margin(side), margins[side]):
			_funds_paper.set_content_margin(side, margins[side])
	var spacing := roundi(1.6 * unit)
	if _funds_font.spacing_glyph != spacing:
		_funds_font.spacing_glyph = spacing
	var font_size := maxi(1, roundi(20.0 * unit))
	if _gold.get_theme_font_size("font_size") != font_size:
		_gold.add_theme_font_size_override("font_size", font_size)
	var left := _life_box.get_rect().end.x + minf(31.0 * unit, root.size.x * .034)
	var width := _funds_badge.get_combined_minimum_size().x
	var height := _funds_badge.get_combined_minimum_size().y
	var top := _life_box.position.y + 17.0 * unit
	_place(_funds_badge, Vector4(left, top, left + width, top + height))
	_funds_shadow.position = _funds_badge.position + Vector2(-4, 4) * unit
	_funds_shadow.size = _funds_badge.size
	_funds_texture.set_shader_parameter("design_scale", unit)
	_funds_texture.set_shader_parameter("design_origin", Vector2(4, 1) - _funds_badge.position / unit)
	_layout_top_notes()


func _layout_top_notes() -> void:
	var board_scale := _life_box.position.x / 45.0
	var unit := board_scale * ui_scale
	var center := root.size.x * .5
	var funds := _funds_badge.get_rect()
	var receipt_left := funds.position.x - 2.0 * unit
	var receipt_width := maxf(124.0 * unit, center - _top_note_width(unit) * .5 - receipt_left - 12.0 * unit)
	_funds_box.layout(Vector2(receipt_left, funds.end.y + 18.54 * unit), unit, receipt_width)
	_place_top_note(_alert_box, 61.0 * board_scale, unit)
	_layout_top_feedback()


func _top_note_width(unit: float) -> float:
	var right_room := _map_box.position.x - root.size.x * .5
	return clampf(2.0 * (right_room - 12.0 * unit), 219.0 * unit, 405.0 * unit)


func _place_top_note(note: FieldContextNote, top: float, unit: float) -> void:
	var center := root.size.x * .5
	var width := _top_note_width(unit)
	note.layout(Vector2(center, top), unit, width)
	if not note.visible or unit <= 0.0:
		return
	var note_bounds := Rect2(note.position, note.size * unit).grow_individual(4.0 * unit, 9.0 * unit, 4.0 * unit, 0.0)
	var budget_bounds := _funds_badge.get_rect()
	if _funds_box.visible:
		budget_bounds = budget_bounds.merge(Rect2(_funds_box.position, _funds_box.size * unit))
	if note_bounds.intersects(budget_bounds):
		note.layout(Vector2(center, budget_bounds.end.y + 15.0 * unit), unit, width)


func _layout_top_feedback() -> void:
	var board_scale := _life_box.position.x / 45.0
	var unit := board_scale * ui_scale
	var top := 113.0 * board_scale
	if _alert_box.visible and field.visible:
		top = maxf(top, _alert_box.position.y + (_alert_box.size.y + 23.0) * unit)
	_place_top_note(feedback, top, unit)


func _layout_right_side() -> void:
	var screen := root.size
	var margin := _life_box.position.x
	var unit := margin / 45.0 * ui_scale
	_backpack_button.set_hud_scale(unit)
	_build_button.set_hud_scale(unit)
	var board_scale := margin / 45.0
	var width := maxf(66.0 * unit, _field_controls.get_combined_minimum_size().x)
	var top := maxf(screen.y * (329.0 / 810.0), _map_box.get_rect().end.y + 44.0 * board_scale)
	var right := -59.0 * board_scale
	_field_controls.add_theme_constant_override("separation", roundi(55.0 * board_scale))
	_place(_field_controls, Vector4(right - width, top, right, top))
	_layout_right_panels()


func _layout_right_panels() -> void:
	var gap := 12.0 * ui_scale
	var board_scale := minf(root.size.x / 1440.0, root.size.y / 810.0)
	var controls_bottom := _field_controls.position.y + _field_controls.get_combined_minimum_size().y
	_build_hud.layout(board_scale, board_scale * ui_scale, controls_bottom)
	_layout_field_notes()
	panels.set_backpack_anchor(_field_controls.position + _backpack_button.position, board_scale)
	panels.set_window_limits(_pause_button.get_rect().end.y + gap,
		_map_box.get_rect().end.y + gap, root.size.x - _field_controls.position.x + gap,
		root.size.y - _equip_box.position.y + gap)


func _layout_field_notes() -> void:
	var screen := root.size
	var margin := _life_box.position.x
	var gap := 12.0 * ui_scale
	var right_inset := margin + _field_controls.size.x + gap
	var width := minf(452.0 * ui_scale, screen.x * .32)
	var inspect_left := screen.x - right_inset - width
	var inspect_top := _map_box.get_rect().end.y + gap
	var inspect_bottom := minf(inspect_top + 315.0 * ui_scale, screen.y - margin - gap)
	_place(inspection_box, Vector4(-right_inset - width, inspect_top, -right_inset, maxf(inspect_top, inspect_bottom)))
	var unit := minf(screen.x / 1440.0, screen.y / 810.0) * ui_scale
	var context_width := minf(650.0 * unit, screen.x * .5)
	if inspection_box.is_visible_in_tree():
		context_width = minf(context_width, maxf(158.0 * unit, (inspect_left - screen.x * .5 - gap) * 2.0))
	var context_bottom: float = (_build_hud.badge_top() - 26.0 * unit) if host.construction_active else (_equip_box.position.y - 27.0 * unit)
	_context_box.layout(Vector2(screen.x * .5, context_bottom), unit, context_width)


func _place(control: Control, offsets: Vector4) -> void:
	control.offset_left = offsets.x
	control.offset_top = offsets.y
	control.offset_right = offsets.z
	control.offset_bottom = offsets.w


func _switch_weapon(slot: int) -> void:
	host.perform("weapon_slot", {"slot": slot})
	refresh()


func open_build_wheel() -> void:
	if host.construction_active and not panels.visible and not blocks_world_shortcuts():
		inspection_box.hide()
		_context_box.hide()
		_build_wheel.open()


func toggle_backpack() -> void:
	if panels.visible and panels.active_panel() == "backpack":
		if not panels.cancel_targeting(true):
			panels.close_panel()
		host.clear_pointer_input()
		refresh()
	else:
		open_panel("backpack")


func _show_report() -> void:
	_receipt.present(host.run)
	_report_warehouse.visible = host.phase == "SHELTER"
	_show_overlay(report_box, "report")


func _open_report_warehouse() -> void:
	_hide_overlay(report_box, "report")
	if settings_box.visible:
		_hide_overlay(settings_box, "settings")
	if host.phase == "SHELTER" and not _home_checkpoint() and not host.run.is_empty():
		_set_home_preparation(true)
	else:
		_open_home_tool("warehouse", null)


func show_results() -> void:
	if not host.run.get("debrief", "").is_empty():
		_show_report()


func _show_help() -> void:
	_refresh_help_text()
	_show_overlay(_help_box, "help")


func _refresh_help_text() -> void:
	var topics: Array[Dictionary] = host.help_topics()
	for index: int in mini(topics.size(), _topic_labels.size()):
		_help_topics[index].text = topics[index].title
		ExpeditionTheme.update_text(_topic_titles[index], String(topics[index].title))
		ExpeditionTheme.update_text(_topic_labels[index], String(topics[index].detail))
	_help_current.visible = host.phase == "FIELD"
	_help_links.visible = host.phase != "FIELD"
	if _help_current.visible:
		var mission: Dictionary = host.objective_view()
		ExpeditionTheme.update_text(_help_current, "%s\n%s" % [mission.title, mission.detail])


func _show_license() -> void:
	var path := "res://assets/ui/fonts/OFL.txt"
	if _license_text.text.is_empty():
		_license_text.text = FileAccess.get_file_as_string(path) if FileAccess.file_exists(path) else OfficeText.line("字体许可文件尚未加载。")
	_show_overlay(_license_box, "license")


func _show_overlay(panel: PanelContainer, id: String) -> void:
	if panel.visible:
		return
	host.clear_input()
	var origin := get_viewport().gui_get_focus_owner()
	if origin != null:
		panel.set_meta(&"return_focus", origin)
	panel.show()
	_overlay_stack.append(panel)
	_sync_modal_input()
	_focus_visible.call_deferred(panel.get_meta(&"back_button"))
	if host.capture:
		host.capture.mark("ui open " + id)


func _hide_overlay(panel: PanelContainer, id: String) -> void:
	if panel == settings_box:
		_preferences.flush_changes()
	panel.hide()
	_overlay_stack.erase(panel)
	_sync_modal_input()
	if panel.has_meta(&"return_focus"):
		_focus_visible.call_deferred(panel.get_meta(&"return_focus"))
		panel.remove_meta(&"return_focus")
	host.clear_input()
	if host.capture:
		host.capture.mark("ui close " + id)


func _sync_modal_input() -> void:
	var top: Control
	if not _overlay_stack.is_empty():
		top = _overlay_stack.back()
	elif _home_tool_open and panels.visible:
		top = panels
	var active := is_instance_valid(top)
	_modal_backdrop.visible = active
	for surface: Control in [home, field, panels, pause_box, settings_box, report_box, _help_box, _license_box]:
		var blocked := (active and surface != top) or (pause_box.visible and surface == field)
		surface.focus_behavior_recursive = Control.FOCUS_BEHAVIOR_DISABLED if blocked else Control.FOCUS_BEHAVIOR_INHERITED
		surface.mouse_behavior_recursive = Control.MOUSE_BEHAVIOR_DISABLED if blocked else Control.MOUSE_BEHAVIOR_INHERITED


func _focus_visible(control: Control) -> void:
	if is_instance_valid(control) and control.is_visible_in_tree() and control.get_focus_mode_with_override() != Control.FOCUS_NONE:
		control.grab_focus()


func hit_flash() -> void:
	var options: Dictionary = host.profile.get("options", {})
	if not options.get("low_flash", false):
		danger.modulate.a = 1.0
		_shake_left = 0.0 if options.get("low_shake", false) else .13
		danger.show()


func apply_options() -> void:
	var prefs: Dictionary = host.profile.get("options", {})
	ui_scale = ExpeditionTheme.scale_for(prefs)
	if ui_scale != _applied_scale:
		_applied_scale = ui_scale
		root.theme = ExpeditionTheme.build(ui_scale)
		var paper := ExpeditionTheme.home_form(ui_scale)
		settings_box.theme = paper
		_help_box.theme = paper
		_license_box.theme = paper
		confirm_box.theme = paper
		ExpeditionTheme.resize_text_tree(root, ui_scale)
		panels.apply_scale(ui_scale)
		_layout_field()
		_layout_home_tools()
		pause_box.set_ui_scale(ui_scale)
		_build_wheel.layout()
	_preferences.sync_options(prefs)
	if prefs.get("low_flash", false):
		danger.hide()
	if prefs.get("low_shake", false):
		_shake_left = 0.0
		danger.position = Vector2.ZERO


func show_settings() -> void:
	_refresh_home_settings()
	apply_options()
	_show_overlay(settings_box, "settings")


func ask_abandon() -> void:
	host.clear_input()
	if pause_box.visible:
		pause_box.open_confirmation()
		return
	confirm_box.popup_centered()
	confirm_box.get_cancel_button().grab_focus.call_deferred()


func open_panel(id: String) -> void:
	if host.paused_sim:
		return
	if host.construction_active:
		host.select_mode("fire")
	if id == "backpack":
		host.clear_pointer_input()
	else:
		host.clear_input()
	_build_wheel.hide()
	panels.show_panel(id)
	if host.capture:
		host.capture.mark("ui open " + id)
	refresh()


func dismiss() -> bool:
	if not _overlay_stack.is_empty():
		var overlay: PanelContainer = _overlay_stack.back()
		var ids := {_license_box: "license", _help_box: "help", report_box: "report", settings_box: "settings"}
		_hide_overlay(overlay, ids[overlay])
		return true
	if pause_box.dismiss_confirmation():
		return true
	if panels.station_open():
		panels.close_station()
		return true
	var surfaces: Dictionary = {panels.active_panel(): panels, "build": _build_wheel}
	for id: String in surfaces:
		var surface: Control = surfaces[id]
		if surface.visible:
			surface.hide()
			if host.capture:
				host.capture.mark("ui close " + id)
			return true
	if home.visible and _home_menu.preparing:
		_set_home_preparation(false)
		return true
	return false


func blocks_world_pointer(pos: Vector2) -> bool:
	if blocks_world_shortcuts():
		return true
	if panels.blocks_world_pointer(pos):
		return true
	for surface: Control in _pointer_surfaces:
		if _hits(surface, pos):
			return true
	return _hits(pause_box, pos)


func blocks_world_shortcuts() -> bool:
	return (pause_box.confirmation_open() or confirm_box.visible or _flight_confirm.visible
		or commit_overlay.visible or _modal_backdrop.visible)


func blocks_field_footsteps() -> bool:
	return panels.visible or _build_wheel.visible or blocks_world_shortcuts()


func _ask_abort_flight() -> void:
	host.clear_input()
	_flight_confirm.popup_centered()
	_flight_confirm.get_cancel_button().grab_focus.call_deferred()


func cancel_pointer_interaction() -> bool:
	return is_instance_valid(panels) and panels.cancel_targeting()


func _hits(control: Control, pos: Vector2) -> bool:
	if not control.is_visible_in_tree():
		return false
	var local := control.get_global_transform_with_canvas().affine_inverse() * pos
	if control == _map_box:
		return local.distance_to(control.size * .5) <= control.size.x * .5
	if control is FieldHudIcon:
		return control._has_point(local)
	return Rect2(Vector2.ZERO, control.size).has_point(local)


func notify(message: String) -> void:
	_notice_message = OfficeText.describe(message)
	feedback.present(OfficeText.render(_notice_message))
	_layout_top_feedback()
	notice_left = 4.0


func set_alert(message: String) -> void:
	if _alert_box.text == message:
		return
	_alert_box.present(message)
	_layout_top_notes()


func show_delivery(item_id: String) -> void:
	var item: Dictionary = host.run.get("items", {}).get(item_id, {})
	if item.get("location", "") != "ground":
		return
	panels.mark_station_delivery(item_id)
	_range_preview.show_delivery(item_id)
	notify(OfficeText.format("%s已交付到地面 · 靠近按 %s 拾取",
		[Content.label(item.content_id), host.action_caption(&"interact")]))


func clear_notice() -> void:
	_notice_message.clear()
	feedback.present("")
	notice_left = 0.0


func show_commit_progress(target: String) -> void:
	home.hide()
	field.hide()
	pause_box.hide()
	_flight_confirm.hide()
	panels.hide()
	_build_wheel.hide()
	settings_box.hide()
	report_box.hide()
	_help_box.hide()
	_license_box.hide()
	_overlay_stack.clear()
	_sync_modal_input()
	clear_notice()
	commit_label.text = _commit_text(target)
	commit_overlay.show()


func _commit_text(target: String) -> String:
	match target:
		"EXTRACT_COMMIT_PENDING": return OfficeText.line("正在归档撤离物资…")
		"TRANSIT_COMMIT_PENDING": return OfficeText.line("正在保存北站进度…")
		"ARRIVAL": return OfficeText.line("正在进入下一片矿区…")
		_: return OfficeText.line("正在保存远征结算…")


func sync() -> void:
	if host.transition_active:
		show_commit_progress(host.pending)
		return
	commit_overlay.hide()
	var in_field: bool = host.phase == "FIELD"
	if in_field and report_box.visible:
		_hide_overlay(report_box, "report")
	var entering_home := not home.visible and not in_field
	if in_field:
		while not _overlay_stack.is_empty():
			dismiss()
		seed_edit.clear()
		if _home_menu.preparing:
			_set_home_preparation(false)
	elif _home_checkpoint() and _home_menu.preparing:
		_set_home_preparation(false)
	var entering_pause: bool = not pause_box.visible and host.paused_sim and in_field
	home.visible = not in_field
	field.visible = in_field
	pause_box.visible = host.paused_sim and in_field
	var hud_alpha := 0.0 if pause_box.visible else 1.0
	field.modulate.a = hud_alpha
	_funds_box.modulate.a = hud_alpha
	feedback.modulate.a = hud_alpha
	_sync_modal_input()

	if not in_field:
		_refresh_home_settings()
		if entering_home and _overlay_stack.is_empty():
			_home_menu.focus_primary.call_deferred()
		if _home_menu.preparing:
			panels.refresh_home_inventory()
			_refresh_home_research()
	apply_options()
	panels.prepare_backpack()
	if not in_field or host.paused_sim:
		panels.hide()
		_build_wheel.hide()
	if entering_pause:
		_focus_visible.call_deferred(pause_box.continue_button)
	refresh()


func _refresh_home_settings() -> void:
	var in_home: bool = host.phase != "FIELD"
	var can_prepare: bool = in_home and not _home_checkpoint() and not _home_pending_save()
	_seed_row.visible = can_prepare and (host.run.is_empty() or host.phase == "RESULT")
	_settings_archive.visible = in_home
	_settings_action.visible = in_home
	retry_button.visible = host.phase == "RESULT" and host.run.has("seed")
	report_button.visible = not host.run.get("debrief", "").is_empty()
	_end_button.visible = in_home and not _home_pending_save() and host.phase != "RESULT" \
		and (_home_checkpoint() or not host.run.is_empty())
	for child: Node in legacy_row.get_children():
		legacy_row.remove_child(child)
		child.queue_free()
	var choices: Array = host.profile.get("pending_legacy_choices", [])
	_legacy_heading.visible = host.phase == "RESULT" and not choices.is_empty()
	if _legacy_heading.visible:
		for key: String in choices:
			var choice := _sample_button(legacy_row, "", func(): host.perform("legacy_select", {"stat": key}), &"DeskButton")
			bind_locale_text(choice, &"text", func() -> String:
				return OfficeText.line("传承 ") + OfficeText.line(str(Content.STAT_NAMES.get(key, key))))
	var caption := "重试上一次结算写入" if _home_pending_save() else ("继续存档" if _home_checkpoint() else "开始")
	_home_menu.update_title_action(OfficeText.line(caption))


func refresh_locale() -> void:
	if not is_instance_valid(root):
		return
	_refresh_locale_bindings(root)
	_layout_field()
	for picker in _language_pickers:
		_sync_language_picker(picker)
	pause_box.refresh_locale()
	_home_menu.refresh_locale()
	_refresh_help_text()
	_refresh_home_settings()
	if _home_menu.preparing:
		_refresh_home_research()
	if report_box.visible:
		_receipt.present(host.run)
	if _license_box.visible and not FileAccess.file_exists("res://assets/ui/fonts/OFL.txt"):
		_license_text.text = OfficeText.line("字体许可文件尚未加载。")
	if commit_overlay.visible:
		commit_label.text = _commit_text(String(host.pending))
	if notice_left > 0.0:
		feedback.present(OfficeText.render(_notice_message))
		_layout_top_feedback()
	_funds_dirty = true
	_refresh_funds_feedback(0.0)
	panels.refresh_locale()
	_wave_sample_tick = -WAVE_SAMPLE_TICKS
	refresh()


func refresh() -> void:
	if not field.visible or host.run.is_empty():
		return
	var started := Time.get_ticks_usec() if host.capture else 0
	var run: Dictionary = host.run
	_refresh_wave(run)
	_refresh_objective(run)
	_refresh_gear(run)
	_refresh_context(run)
	map.pull()
	if panels.visible:
		panels.refresh()
	if _build_wheel.visible:
		_build_wheel.refresh()
	if started:
		host.capture.last_hud += Time.get_ticks_usec() - started


func _refresh_wave(run: Dictionary) -> void:
	if not is_instance_valid(host.combat) or not is_instance_valid(host.combat.forces):
		_wave_scene_id = 0
		_wave_available = false
		return
	var scene: int = host.combat.get_instance_id()
	var tick := int(run.get("tick", 0))
	var destroyed: bool = run.get("camp_destroyed", false)
	if scene == _wave_scene_id and destroyed == _wave_destroyed and tick >= _wave_sample_tick and tick - _wave_sample_tick < WAVE_SAMPLE_TICKS:
		return
	_wave_scene_id = scene
	_wave_sample_tick = tick
	_wave_destroyed = destroyed
	var forces = host.combat.forces
	var view: Dictionary = forces.wave_hud_state() if forces.has_method("wave_hud_state") else {}
	var phase := String(view.get("phase", ""))
	var camp := String(view.get("camp_state", ""))
	destroyed = destroyed or phase == "destroyed" or camp == "destroyed"
	_wave_available = destroyed or WAVE_PHASES.has(phase)
	if not _wave_available:
		return
	var heading := OfficeText.line("管理部门已停工")
	var roster := ""
	var muster := ""
	var wait := ""
	var forecast := ""
	var summary := ""
	var required := int(view.get("required", 0))
	_wave_progress.visible = not destroyed and required > 0
	if destroyed:
		var assigned := int(view.get("raid_assigned", 0))
		if assigned > 0:
			roster = OfficeText.line("常规任务中 %d") % assigned
		summary = roster
		forecast = _wave_destroyed_events()
	else:
		var wave := int(view.get("wave", 0))
		var next_wave := int(view.get("next_wave", 0))
		heading = (OfficeText.line("第 %d 轮催工") % wave if wave > 0 else OfficeText.line("催工攻势")) + " · " + OfficeText.line(WAVE_PHASES[phase])
		if phase in RAID_PHASES and view.has("raid_living"):
			roster = OfficeText.line("本轮存活 %d/%d · 在执行 %d · 已离营 %d") % [
				view.raid_living, view.released, view.raid_assigned, view.raid_departed]
		if required > 0:
			var ready := int(view.get("garrison", 0))
			muster = OfficeText.line("第 %d 轮集结 %d/%d") % [next_wave, ready, required] \
				if phase != "gathering" and next_wave > 0 else OfficeText.line("待命驻军 %d/%d") % [ready, required]
			var progress := clampf(float(ready) / required, 0.0, 1.0)
			if _wave_progress.value != progress:
				_wave_progress.value = progress
		wait = _wave_wait_text(view, phase, camp)
		forecast = _wave_forecast_text(view.get("forecast", {}), next_wave)
		summary = muster
		if phase in RAID_PHASES and view.has("raid_departed"):
			summary = OfficeText.line("已离营 %d/%d") % [view.raid_departed, view.released]
		var timing := wait.get_slice(" · ", 0)
		if not timing.is_empty():
			summary += (" · " if not summary.is_empty() else "") + timing
	_wave_heading.text = heading
	_set_wave_line(_wave_strength, roster)
	_set_wave_line(_wave_muster, muster)
	_set_wave_line(_wave_wait, wait)
	_set_wave_line(_wave_forecast, forecast)
	ExpeditionTheme.update_text(_wave_summary, summary)


func _wave_wait_text(view: Dictionary, phase: String, camp: String) -> String:
	var details := PackedStringArray()
	var first_wait := int(view.get("first_departure_wait_ticks", 0))
	if phase == "gathering" and first_wait > 0:
		details.append(OfficeText.line("最早 %d 秒后出征") % ceili(float(first_wait) / Engine.physics_ticks_per_second))
	if phase == "resting":
		var remaining := int(view.get("rest_ticks", 0))
		details.append(OfficeText.line("休整 %d 秒") % ceili(float(remaining) / Engine.physics_ticks_per_second))
	if CAMP_WARNINGS.has(camp):
		details.append(OfficeText.line(CAMP_WARNINGS[camp]))
	var departure := String(view.get("departure_block", "none"))
	if DEPARTURE_WAIT.has(departure):
		var reason: String = "暂缓出征" if _wave_compact and departure == "camp_alarm" and CAMP_WARNINGS.has(camp) else DEPARTURE_WAIT[departure]
		details.append(OfficeText.line(reason))
	var queued := int(view.get("reinforcement_queued", 0))
	if queued > 0:
		details.append(OfficeText.line("补员队列 %d" if _wave_compact else "排队补员 %d") % queued)
	var production := String(view.get("production_block", "none"))
	if production == "active_capacity" and departure != "capacity":
		details.append(OfficeText.line("补员已达上限" if _wave_compact else "容量已满，补员暂停"))
	return " · ".join(details)


func _wave_forecast_text(roles: Dictionary, next_wave: int) -> String:
	var counts := PackedStringArray()
	for kind: String in WAVE_ROLES:
		var amount := int(roles.get(kind, 0))
		if amount > 0:
			var role := String(TranslationServer.translate(WAVE_COMPACT_ROLES[kind], &"wave_compact")) if _wave_compact else OfficeText.line(WAVE_ROLES[kind])
			counts.append("%s %d" % [role, amount])
	if counts.is_empty():
		return ""
	var prefix := OfficeText.line("第 %d 轮预估  ") % next_wave if next_wave > 0 and not _wave_compact else OfficeText.line("预计  ")
	return prefix + (" · " if _wave_compact else "   ").join(counts)


func _set_wave_line(line: Label, value: String) -> void:
	ExpeditionTheme.update_text(line, value)
	line.visible = not value.is_empty()


func _wave_destroyed_events() -> String:
	var state: Dictionary = host.events.s
	var cues := PackedStringArray()
	match state.get("demon", "WAIT"):
		"WARNING", "LANDING": cues.append(OfficeText.line("天魔预警"))
		"LANDED": cues.append(OfficeText.line("天魔已降临"))
	match state.get("flight", "IDLE"):
		"CALLED": cues.append(OfficeText.line("待发撤离信号"))
		"DEFENDING": cues.append(OfficeText.line("撤离防守"))
		"BOARDING_WINDOW": cues.append(OfficeText.line("可登机"))
	return "  ·  ".join(cues)


func _refresh_objective(run: Dictionary) -> void:
	var view: Dictionary = host.objective_view()
	var title := String(view.get("title", ""))
	var event_detail := String(view.get("event_detail", ""))
	var detail := String(view.get("base_detail", view.get("detail", "")))
	var progress := float(view.get("progress", -1.0))
	var is_guide := bool(view.get("is_guide", false))
	_objective_meta.visible = not is_guide
	ExpeditionTheme.update_text(_objective_stage, OfficeText.line("第 %d 阶") % int(run.get("tier", 1)))
	objective.text = title
	ExpeditionTheme.update_text(_objective_detail, detail)
	_objective_detail.visible = not detail.is_empty()
	_objective_progress.visible = progress >= 0.0
	if _objective_progress.visible:
		_objective_progress.value = clampf(progress, 0.0, 1.0)
	ExpeditionTheme.update_text(_event_detail, event_detail)
	_event_detail.visible = not event_detail.is_empty()
	var state: Dictionary = host.events.s
	var flight := String(state.get("flight", "IDLE"))
	_wave_box.visible = _wave_available
	_layout_wave_details()
	var route_icon := "helicopter" if flight != "IDLE" else ("north_station" if run.get("camp_destroyed", false) and int(run.get("tier", 1)) < 3 else "")
	_objective_route.visible = not route_icon.is_empty()
	if _objective_route.visible:
		_objective_route.texture = ExpeditionTheme.icon(route_icon)
	var near_base: bool = not host.paused_sim and host.near_base()
	_service_button.visible = near_base and not panels.station_open() \
		and (not panels.visible or panels.active_panel() == "backpack")
	_radio_button.visible = near_base and flight == "IDLE"
	_signal_button.visible = not host.paused_sim and host.events.can_signal() and host.landing_distance(host.point(run.player)) <= Evacuation.SIGNAL_RADIUS
	_signal_button.disabled = _signal_button.visible and not host.has_signal_flare()
	_signal_button.tooltip_text = OfficeText.line("需要一枚信号弹") if _signal_button.disabled else host.action_caption(&"signal")
	_abort_button.visible = not host.paused_sim and flight in ["DEFENDING", "BOARDING_WINDOW"]
	_refresh_evacuation(flight, near_base)
	_field_actions.visible = _service_button.visible or _radio_button.visible or _signal_button.visible or _abort_button.visible
	_objective_box.visible = not title.is_empty() or _objective_detail.visible or _field_actions.visible or _event_detail.visible
	_guide_box.visible = (_objective_box.visible or _wave_box.visible) and not host.paused_sim and not blocks_world_shortcuts()
	var landing: Array = state.get("landing", [])
	_map_tracking.visible = not landing.is_empty()
	if _map_tracking.visible:
		ExpeditionTheme.update_text(_map_tracking, OfficeText.line("落点 · %d 格") % ceili(host.landing_distance(host.point(run.player))))


func _refresh_evacuation(flight: String, near_base: bool) -> void:
	var current := int({"IDLE": 0, "CALLED": 1, "ABORTED": 1, "DEFENDING": 2, "BOARDING_WINDOW": 3}.get(flight, -1))
	_flight_steps.visible = current >= 0 and (near_base or flight != "IDLE")
	if _flight_steps.visible:
		for index: int in _flight_labels.size():
			var caption := _flight_labels[index]
			if index == current:
				caption.add_theme_font_override("font", ExpeditionTheme._weighted_typeface(700))
			elif caption.has_theme_font_override("font"):
				caption.remove_theme_font_override("font")
	_boarding_manifest.visible = flight == "BOARDING_WINDOW"
	if not _boarding_manifest.visible:
		return
	var manifest: Dictionary = host.boarding_manifest()
	var archive_count := 0
	for count: Variant in manifest.new_knowledge.values():
		archive_count += int(count)
	var copy := OfficeText.line("带回 %d · 新归档 %d · 遗留 %d") % [manifest.carried.size(), archive_count, manifest.left.size()]
	ExpeditionTheme.update_text(_boarding_manifest, copy)
	_boarding_manifest.tooltip_text = "\n".join([
		OfficeText.line("本次带回") + "  " + ExpeditionReceipt.manifest_line(ExpeditionReceipt.item_counts(manifest.carried, true)),
		OfficeText.line("新归档知识") + "  " + ExpeditionReceipt.manifest_line(manifest.new_knowledge, true),
		OfficeText.line("留在前线") + "  " + ExpeditionReceipt.manifest_line(ExpeditionReceipt.item_counts(manifest.left, true)),
	])


func _refresh_gear(run: Dictionary) -> void:
	var current := int(run.get("weapon_slot", 1))
	var equipped: Dictionary = run.get("equipped", {})
	var inventory: Dictionary = run.get("items", {})
	for index: int in _weapons.size():
		var slot := index + 1
		var item: Dictionary = inventory.get(equipped.get(str(slot), ""), {})
		var control := _weapons[index]
		var key: String = host.action_caption(&"weapon_1" if slot == 1 else &"weapon_2")
		control.set_shortcut_caption(key)
		var id := String(item.get("content_id", ""))
		var is_phone := PhoneCatalog.has(id)
		var weapon_name := OfficeText.line("空槽")
		if is_phone:
			weapon_name = PhoneCatalog.name_for(id)
		elif not item.is_empty():
			weapon_name = Content.label(id)
		var tooltip := weapon_name
		if is_phone:
			tooltip += "\n%s\n%s" % [PhoneCatalog.role_for(id), PhoneCatalog.description_for(id)]
		if slot == 2 and panels.visible and panels.active_panel() == "backpack":
			tooltip = ""
		if control.tooltip_text != tooltip:
			control.tooltip_text = tooltip
		control.set_weapon(id, slot == current)
		control.disabled = item.is_empty() or host.paused_sim
	var hp := float(run.hp)
	var maximum := float(run.max_hp)
	_life_box.set_health(hp, maximum)
	ExpeditionTheme.update_text(_gold, str(int(run.gold)))
	_refresh_hud_buttons()


func _refresh_hud_buttons() -> void:
	var paused: bool = host.paused_sim
	var pause_action: String = host.action_caption(&"cancel_action")
	_pause_button.set_shortcut_caption(pause_action)
	_pause_button.set_art(PAUSE_PAUSED if paused else PAUSE_RUNNING,
		PAUSE_PAUSED_HOVER if paused else PAUSE_RUNNING_HOVER)
	var tooltip := "%s · %s" % [OfficeText.line("继续" if paused else "暂停"), pause_action]
	if _pause_button.tooltip_text != tooltip:
		_pause_button.tooltip_text = tooltip
	_backpack_button.set_shortcut_caption(host.action_caption(&"backpack"))
	var bag_open: bool = panels.visible and panels.active_panel() == "backpack"
	_backpack_button.set_art(BACKPACK_SELECTED if bag_open else BACKPACK_DEFAULT,
		BACKPACK_SELECTED if bag_open else BACKPACK_HOVER)
	_build_button.set_shortcut_caption(host.action_caption(&"build_tower"))
	var mode := String(host.mode)
	var build_selected: bool = host.construction_active or mode.begins_with("build_") or mode == "recover"
	_build_button.set_art(BUILD_SELECTED if build_selected else BUILD_DEFAULT,
		BUILD_SELECTED if build_selected else BUILD_HOVER)
	var show_weapons: bool = not host.construction_active
	if _equip_box.visible != show_weapons:
		_equip_box.visible = show_weapons
		_layout_field_notes()
	_build_hud.present(host.construction_active, mode == "construction" and not _build_wheel.visible,
		not panels.visible, not _build_wheel.visible)


func _refresh_context(run: Dictionary) -> void:
	var structure: Dictionary = {}
	var visible_cell: bool = is_instance_valid(host.world) and host.world.is_cell_visible(host.selected)
	if visible_cell:
		structure = host.combat.building_summary(host.selected)
	inspection_box.visible = structure.has("stats") and not panels.visible and not host.construction_active and not host.paused_sim
	if inspection_box.visible:
		inspection.show_tower(structure)
	var words := ""
	if not host.paused_sim and not _build_wheel.visible and (not panels.visible or not panels.targeting_id().is_empty()):
		var target: Dictionary = run.get("items", {}).get(panels.targeting_id(), {})
		var blast_target: bool = host.mode == "explosive_target" or target.get("kind", "") == "explosive"
		if blast_target and not visible_cell:
			words = OfficeText.line("落点不可见" if host.world.is_explored(host.selected) else "落点未探索")
		elif not target.is_empty() and not visible_cell:
			words = OfficeText.line("目标不可见")
		elif String(host.mode).begins_with("build_") and not panels.visible:
			var preview: Dictionary = host.build_preview(host.selected)
			words = _build_preview_text(String(host.mode).trim_prefix("build_"), preview)
		elif host.construction_active:
			if host.mode == "recover":
				var preview: Dictionary = host.recovery_preview(host.selected)
				words = OfficeText.line("可回收") if preview.ok else String(preview.message)
		elif host.mode != "fire" or not structure.is_empty() or host.aim_on_camp or host.events.s.get("flight", "") == "BOARDING_WINDOW":
			words = host.context_text(structure)
		elif visible_cell and host.world.cell_kind(host.selected) in ["soil", "rock"]:
			words = host.context_text(structure)
		elif visible_cell:
			var cell: Vector2i = host.selected
			if cell == host.world.cell_at(host.world.north_position()):
				words = host.context_text(structure)
			else:
				for item: Dictionary in run.get("items", {}).values():
					if not Content.item_available(item) or not item.location in ["ground", "container_ground"]:
						continue
					var item_position: Vector3 = host.point(item.position)
					if host.world.cell_at(item_position) == cell and host.world.is_position_visible(item_position):
						words = host.growth.ground_item_info(item, run, host.profile, true)
						break
	_context_box.present(words)


func _build_preview_text(kind: String, preview: Dictionary) -> String:
	var message := String(preview.get("message", ""))
	if message.is_empty():
		return message
	if bool(preview.get("ok", false)):
		return message
	var title := OfficeSkin.form_name("form.basic") if kind == "tower" else Content.label("building." + kind)
	if kind == "wall" and host.uses_directional_doors():
		title = OfficeText.line("办公室门")
	if int(preview.cost) > 0:
		title = OfficeText.line("%s · 所需经费 %d") % [title, int(preview.cost)]
	return title + "\n" + message


# Keep one visible receipt and batch repeated changes by presentation source.
# Amounts arrive after the authoritative transaction and never affect the wallet.
func show_funds_change(source: String, delta: int) -> void:
	if delta == 0:
		return
	var fallback := "经费到账 +%d" if delta > 0 else "经费支出 -%d"
	var message := String(FUNDS_FEEDBACK_LABELS.get(source, fallback))
	if message == _funds_message and _funds_remaining > 0.0:
		_funds_amount += absi(delta)
		_funds_dirty = true
	elif delta < 0:
		# Confirm a purchase immediately. Any income that has not been shown
		# yet keeps its place in the pending receipts.
		if _funds_dirty and _funds_remaining > 0.0:
			_funds_pending[_funds_message] = _funds_amount
		_funds_message = message
		_funds_amount = absi(delta) + int(_funds_pending.get(message, 0))
		_funds_pending.erase(message)
		_funds_remaining = FUNDS_FEEDBACK_SECONDS
		_funds_dirty = true
	else:
		_funds_pending[message] = int(_funds_pending.get(message, 0)) + absi(delta)


func clear_funds_feedback() -> void:
	_funds_pending.clear()
	_funds_message = ""
	_funds_amount = 0
	_funds_remaining = 0.0
	_funds_dirty = false
	if is_instance_valid(_funds_box):
		_funds_box.hide()

func _refresh_funds_feedback(delta: float) -> void:
	if _funds_remaining == 0.0 and _funds_pending.is_empty():
		return
	_funds_remaining = maxf(0.0, _funds_remaining - delta)
	if _funds_remaining == 0.0 and not _funds_pending.is_empty():
		_funds_message = _funds_pending.keys()[0]
		_funds_amount = _funds_pending[_funds_message]
		_funds_pending.erase(_funds_message)
		_funds_remaining = FUNDS_FEEDBACK_SECONDS
		_funds_dirty = true
	if _funds_dirty and not _funds_message.is_empty():
		_funds_box.present(OfficeText.line(_funds_message) % _funds_amount)
		_funds_dirty = false
	_funds_box.visible = _funds_remaining > 0.0 and not commit_overlay.visible and not _build_wheel.visible and not panels.station_open()

func _process(delta: float) -> void:
	if not host:
		return
	if danger.visible:
		danger.modulate.a = maxf(0.0, danger.modulate.a - delta * 4.6)
		_shake_left = maxf(0.0, _shake_left - delta)
		danger.position = Vector2(roundf(sin(_shake_left * 97.0) * 2.0 * _shake_left / .13), 0)
		if danger.modulate.a <= 0.0:
			danger.hide()
	if notice_left > 0.0:
		notice_left -= delta
		if notice_left <= 0.0:
			clear_notice()
	_refresh_funds_feedback(delta)
	refresh_clock += delta
	if refresh_clock >= 0.15:
		refresh_clock = 0.0
		refresh()


func _unhandled_key_input(event: InputEvent) -> void:
	if host.phase != "FIELD" and event.is_action_pressed(&"cancel_action") and dismiss():
		host.clear_input()
		get_viewport().set_input_as_handled()
