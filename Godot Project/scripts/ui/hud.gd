extends CanvasLayer

const OfficeText := preload("res://scripts/ui/office_text.gd")
const OfficeSkin := preload("res://scripts/combat/office_structure_skin.gd")
const FieldGuide := preload("res://scripts/core/field_guide.gd")

const Atlas := preload("res://scripts/ui/atlas.gd")
const Relief := preload("res://scripts/ui/relief.gd")
const OfficeHomeTerminal := preload("res://scripts/ui/office_home_terminal.gd")
const TowerRange := preload("res://scripts/ui/tower_range.gd")
const TowerInspection := preload("res://scripts/ui/tower_inspection.gd")
const Rules := preload("res://scripts/combat/combat_rules.gd")
const Alerts := preload("res://scripts/combat/alerts.gd")
const Content := preload("res://scripts/progression/progression_content.gd")
const Evacuation := preload("res://scripts/core/evacuation.gd")
const ExpeditionTheme := preload("res://scripts/ui/expedition_theme.gd")
const PhoneCatalog := preload("res://scripts/ui/office_phone_catalog.gd")
const ExpeditionOptions := preload("res://scripts/ui/expedition_options.gd")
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
var pause_box: Control
var home_box: VBoxContainer
var seed_edit: LineEdit
var home_status: Label
var objective: Label
var contextual: Label
var inspection_box: PanelContainer
var inspection: TowerInspection
var feedback: Label
var alert_line: Label
var map: Control
var panels: Control
var notice_left := 0.0
var refresh_clock := 0.0
var confirm_box: ConfirmationDialog
var legacy_row: HFlowContainer
var retry_button: Button
var prepare_button: Button
var report_button: Button
var report_box: PanelContainer
var report_text: Label
var _resume_button: Button
var _deploy_button: Button
var _end_button: Button
var settings_box: PanelContainer
var _preferences: ExpeditionOptions
var _help_box: PanelContainer
var _help_current: Label
var _topic_labels: Array[Label] = []
var _topic_titles: Array[Label] = []
var _home_relief: Relief
var _home_language_box: PanelContainer
var _home_services: HFlowContainer
var _home_catalog_button: Button
var _language_pickers: Array[OptionButton] = []
var _notice_message: Dictionary = {}
var _license_box: PanelContainer
var _license_text: Label
var _modal_backdrop: ColorRect
var danger: Panel
var _shake_left := 0.0
var commit_overlay: ColorRect
var commit_label: Label
var ui_scale := 1.0
var _applied_scale := 0.0
var _top_scale := 0.0

var _objective_box: PanelContainer
var _objective_stage: Label
var _objective_route: TextureRect
var _objective_detail: Label
var _objective_progress: ProgressBar
var _map_box: PanelContainer
var _map_tracking: Label
var _life_box: PanelContainer
var _life: Label
var _life_progress: ProgressBar
var _equip_box: PanelContainer
var _ammo: Label
var _weapons: Array[Button] = []
var _build_box: PanelContainer
var _build_button: Button
var _build_picker: PanelContainer
var _build_items: VBoxContainer
var _build_signature := 0
var _build_subtitle: Label
var _build_scroll: ScrollContainer
var _build_choices: VBoxContainer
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
var _funds_box: PanelContainer
var _funds_feedback: Label
var _funds_title: Label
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
var _context_box: PanelContainer
var _feedback_box: PanelContainer
var _alert_box: PanelContainer
var _alert_icon: TextureRect
var _wave_box: PanelContainer
var _wave_source: Label
var _wave_heading: Label
var _wave_strength: Label
var _wave_muster: Label
var _wave_wait: Label
var _wave_forecast: Label
var _wave_progress: ProgressBar
var _wave_scene_id := 0
var _wave_compact := false
var _wave_sample_tick := -WAVE_SAMPLE_TICKS
var _wave_destroyed := false
var _wave_heading_color := INK
var _top_note_width := 0.0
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


func _add_language_picker(parent: Control, picker_name: StringName) -> void:
	var row := group(parent, false, 10)
	var heading := locale_label(row, "语言", 20, DIM)
	heading.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var picker := OptionButton.new()
	picker.name = picker_name
	picker.allow_reselect = true
	picker.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	picker.custom_minimum_size = Vector2(138, 42)
	ExpeditionTheme.size_text(picker, 20, ui_scale)
	picker.add_item("简体中文")
	picker.set_item_metadata(0, "zh_CN")
	picker.add_item("English")
	picker.set_item_metadata(1, "en")
	row.add_child(picker)
	_language_pickers.append(picker)
	_sync_language_picker(picker)
	picker.item_selected.connect(func(index: int) -> void:
		host.set_player_locale(String(picker.get_item_metadata(index))))


func _sync_language_picker(picker: OptionButton) -> void:
	picker.select(1 if OfficeText.locale() == "en" else 0)


func _layout_home_language() -> void:
	var margin := ExpeditionTheme.SCREEN_MARGIN * ui_scale
	var right := -maxf(home.size.x * 0.054, margin)
	_place(_home_language_box, Vector4(right - 228.0 * ui_scale, margin, right, margin + 58.0 * ui_scale))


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
	panels.hide()
	_setup_overlays()
	_funds_box.move_to_front()
	root.resized.connect(_layout_field)
	_objective_box.resized.connect(_layout_inventory)
	_equip_box.resized.connect(_layout_field_notes, CONNECT_DEFERRED)
	_build_box.resized.connect(_layout_field, CONNECT_DEFERRED)
	_map_box.resized.connect(_layout_inventory)
	_map_box.resized.connect(_layout_field_notes)
	_map_box.resized.connect(_layout_build_picker)
	_build_choices.minimum_size_changed.connect(_layout_build_picker)
	inspection_box.visibility_changed.connect(_layout_field_notes)
	_wave_box.resized.connect(_layout_top_alert, CONNECT_DEFERRED)
	_wave_box.visibility_changed.connect(_layout_top_alert, CONNECT_DEFERRED)
	_alert_box.resized.connect(_layout_top_feedback, CONNECT_DEFERRED)
	_alert_box.visibility_changed.connect(_layout_top_feedback, CONNECT_DEFERRED)
	apply_options()


func _setup_home() -> void:
	home = fill(root)
	home.name = &"OfficeHome"
	var back := ColorRect.new()
	back.color = ExpeditionTheme.BACKGROUND
	back.mouse_filter = Control.MOUSE_FILTER_IGNORE
	home.add_child(back)
	back.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)

	var workstations := area(home, &"IntranetSurface", Vector4(.545, .21, .946, .92), Vector4.ZERO)
	workstations.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var workstation_box := group(workstations, true, 12)
	locale_label(workstation_box, "工作站", 30)
	_home_relief = OfficeHomeTerminal.new()
	_home_relief.name = &"HomeWorkstations"
	_home_relief.size_flags_vertical = Control.SIZE_EXPAND_FILL
	workstation_box.add_child(_home_relief)
	_home_relief.setup(host)

	var banner := area(home, &"IntranetSurface", Vector4(.054, .112, .523, .92), Vector4.ZERO)
	home_box = _scroll_contents(banner, 12)
	locale_label(home_box, "员工工作台", 20, AMBER)
	var title := locale_label(home_box, "摸鱼保卫战", 54)
	title.name = &"HomeStaffTitle"
	title.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART

	var launch_row := group(home_box, false, 14)
	var launch_actions := group(launch_row, true, 6)
	launch_actions.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	launch_actions.alignment = BoxContainer.ALIGNMENT_END
	var seed_column := group(launch_row, true, 4)
	locale_label(seed_column, "地形种子", 20, DIM)
	seed_edit = LineEdit.new()
	bind_locale_text(seed_edit, &"placeholder_text", func() -> String: return OfficeText.line("随机"))
	seed_edit.custom_minimum_size = Vector2(200, 44)
	seed_column.add_child(seed_edit)
	_deploy_button = _locale_button(launch_actions, "出击   →", func(): host.perform("deploy", {"seed": seed_edit.text}), true)
	_resume_button = _locale_button(launch_actions, "继续存档", func(): host.perform("resume", {}), true, "save")
	_deploy_button.custom_minimum_size.y = 60
	_resume_button.custom_minimum_size.y = 60

	var divider := HSeparator.new()
	divider.theme_type_variation = &"IntranetRule"
	divider.mouse_filter = Control.MOUSE_FILTER_IGNORE
	home_box.add_child(divider)
	_home_services = flow(home_box)
	_home_services.name = &"HomeServices"
	for pair in [["仓库", "warehouse", "backpack"], ["整修", "maintenance", "repair"], ["研究", "shelter_research", "research"],
			["收藏", "collection", "blueprint"], ["档案", "archive", "save"]]:
		_locale_button(_home_services, pair[0], open_panel.bind(pair[1]), false, pair[2])
	var options := flow(home_box)
	report_button = _locale_button(options, "远征复盘", _show_report)
	_end_button = _locale_button(options, "结束远征", ask_abandon)
	_locale_button(options, "行动指南", _show_help)
	_locale_button(options, "设置", show_settings)
	retry_button = _locale_button(home_box, "同种子再出击", func(): host.perform("deploy", {"seed": str(host.run.get("seed", 0))}))
	prepare_button = _locale_button(home_box, "整备新远征", func(): host.perform("prepare_next", {"seed": seed_edit.text}))
	legacy_row = flow(home_box)
	var notice := PanelContainer.new()
	notice.theme_type_variation = &"NoticePaper"
	notice.mouse_filter = Control.MOUSE_FILTER_IGNORE
	home_box.add_child(notice)
	home_status = label(notice, "", 23, ExpeditionTheme.NOTICE_DETAIL)
	home_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART

	_home_language_box = area(home, &"HudSurface", Vector4(1, 0, 1, 0), Vector4.ZERO)
	_home_language_box.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	_add_language_picker(_home_language_box, &"HomeLanguage")
	home.resized.connect(_layout_home_language)


func add_home_catalog_button(action: Callable) -> Button:
	if not is_instance_valid(_home_catalog_button):
		_home_catalog_button = _locale_button(_home_services, "设备图鉴", action, false, "map")
		_home_catalog_button.name = &"InventoryCatalog"
	return _home_catalog_button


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

	_objective_box = _field_surface(&"IntranetSurface", Vector4.ZERO)
	var objective_group := group(_objective_box, true, 5)
	var objective_meta := group(objective_group, false, 7)
	_objective_route = _icon(objective_meta, "")
	_objective_route.hide()
	_objective_stage = label(objective_meta, "", ExpeditionTheme.SMALL, AMBER)
	_objective_stage.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var help := _locale_button(objective_meta, "帮助", _show_help)
	help.custom_minimum_size.y = 41
	objective = label(objective_group, "", 26)
	objective.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_objective_detail = label(objective_group, "", 22, DIM)
	_objective_detail.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_objective_progress = _progress(objective_group, &"ObjectiveProgress")
	_field_actions = flow(objective_group)
	_service_button = _locale_button(_field_actions, "基地服务", open_panel.bind("workshop"), false, "research")
	_radio_button = _locale_button(_field_actions, "电台", func(): host.perform("radio", {}), false, "radio")
	_signal_button = _locale_button(_field_actions, "信号", func(): host.perform("signal", {}), true)
	bind_locale_text(_signal_button, &"tooltip_text", func() -> String: return host.action_caption(&"signal"))
	_abort_button = _locale_button(_field_actions, "中止航班", func(): host.perform("abort_flight", {}))

	_map_box = _field_surface(&"HudSurface", Vector4(1, 0, 1, 0))
	var map_group := group(_map_box, true, 4)
	var compass := _icon_label(map_group, "map", "", DIM)
	bind_locale_text(compass, &"text", func() -> String: return OfficeText.line("↑ 北"))
	compass.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	map = Atlas.new()
	map.host = host
	map.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	map.mouse_filter = Control.MOUSE_FILTER_IGNORE
	map_group.add_child(map)
	_map_tracking = label(map_group, "", ExpeditionTheme.SMALL, AMBER)
	_map_tracking.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER

	_life_box = _field_surface(&"EmployeeSurface", Vector4(0, 1, 0, 1))
	var life_group := group(_life_box, true, 6)
	_life = _icon_label(life_group, "health", "", TEAL)
	_life_progress = _progress(life_group, &"")

	_equip_box = _field_surface(&"EmployeeSurface", Vector4(.5, 1, .5, 1))
	_equip_box.grow_vertical = Control.GROW_DIRECTION_BEGIN
	var gear := group(_equip_box, true, 6)
	_ammo = label(gear, "", ExpeditionTheme.BODY, INK)
	_ammo.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	var slots := group(gear, false, 8)
	for slot: int in [1, 2]:
		var weapon := button(slots, "", _switch_weapon.bind(slot))
		weapon.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		weapon.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		_weapons.append(weapon)
	var bag := _locale_button(slots, "背包", open_panel.bind("backpack"), false, "backpack")
	bind_locale_text(bag, &"tooltip_text", func() -> String: return OfficeText.line("打开背包 · ") + host.action_caption(&"backpack"))

	_build_box = _field_surface(&"HudSurface", Vector4(1, 1, 1, 1))
	_build_box.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	_build_box.grow_vertical = Control.GROW_DIRECTION_BEGIN
	var building := group(_build_box, true, 6)
	var account := group(building, false, 8)
	var stamp := _icon(account, "coin")
	var account_text := group(account, true, 0)
	_funds_title = locale_label(account_text, "部门经费", 17, INK)
	stamp.custom_minimum_size = Vector2(30, 30)
	_funds_title.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	account_text.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_gold = label(account_text, "", 20, AMBER)
	_gold.name = "FundsBalance"
	_funds_box = area(root, &"QuietSurface", Vector4(1, 1, 1, 1), Vector4.ZERO)
	_funds_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_funds_feedback = label(_funds_box, "", 18)
	_funds_feedback.name = "FundsFeedback"
	_funds_feedback.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_funds_feedback.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_funds_box.hide()
	var access := group(building, false, 8)
	_build_button = _locale_button(access, "建造", _toggle_build_picker, false, "tower")
	_build_button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var pause := _locale_button(access, "暂停", func(): host.perform("pause", {}))
	bind_locale_text(pause, &"tooltip_text", func() -> String: return host.action_caption(&"cancel_action"))

	_build_picker = _field_surface(&"HudSurface", Vector4(1, 1, 1, 1))
	_build_choices = _scroll_contents(_build_picker, 8)
	_build_scroll = _build_choices.get_parent() as ScrollContainer
	for entry: Array in [["tower", "基础塔"], ["wall", "围墙"], ["base", "基地"]]:
		var kind := String(entry[0])
		var mode := "build_" + kind
		var title := String(entry[1])
		var choice := button(_build_choices, "", _choose_build.bind(mode), false, kind)
		bind_locale_text(choice, &"text", func() -> String:
			var label_text := OfficeSkin.form_name("form.basic") if kind == "tower" else OfficeText.line(title)
			if kind == "wall" and is_instance_valid(host.world) and host.world.recipe_version() >= 7:
				label_text = OfficeText.line("办公室门")
			return OfficeText.line("%s  %d 金") % [label_text, Rules.BUILDINGS[kind].cost])
		bind_locale_text(choice, &"tooltip_text", func() -> String:
			var detail := OfficeSkin.building_description(kind, "form.basic")
			if kind == "wall" and is_instance_valid(host.world) and host.world.recipe_version() < 7:
				detail = OfficeText.line("公司提倡开放式办公，你仍然可以设防。\n关闭后阻挡通行；可打开让单位通过。")
			var placement := FieldGuide.build_tip(kind, host.uses_directional_doors())
			return "%s\n%s\n%s" % [host.action_caption(StringName(mode)), detail, placement])
	_locale_button(_build_choices, "回收", _choose_build.bind("recover"), false, "reclaim")
	_build_subtitle = locale_label(_build_choices, "可部署实物", ExpeditionTheme.SMALL, DIM)
	_build_subtitle.hide()
	_build_items = group(_build_choices, true, 5)
	_build_items.hide()
	_build_picker.hide()

	_inspection_setup()
	_context_box = _field_surface(&"QuietSurface", Vector4(.5, 1, .5, 1))
	_context_box.grow_vertical = Control.GROW_DIRECTION_BEGIN
	contextual = label(_context_box, "", ExpeditionTheme.SMALL, DIM)
	contextual.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	contextual.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_context_box.hide()

	_setup_wave()
	_alert_box = _field_surface(&"AlertSurface", Vector4(.5, 0, .5, 0))
	alert_line = _icon_label(_alert_box, "warning", "", INK)
	_alert_icon = alert_line.get_parent().get_child(0)
	alert_line.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_alert_box.hide()
	_feedback_box = area(root, &"ToastSurface", Vector4(.5, 0, .5, 0), Vector4.ZERO)
	_feedback_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	feedback = label(_feedback_box, "", 22, AMBER)
	feedback.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	feedback.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_feedback_box.hide()


func _setup_wave() -> void:
	_wave_box = area(field, &"DispatchSurface", Vector4(.5, 0, .5, 0), Vector4.ZERO)
	_wave_box.name = "WaveDispatch"
	_wave_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var contents := group(_wave_box, true, 3)
	_wave_source = locale_label(contents, "管理部门调度", ExpeditionTheme.SMALL, ExpeditionTheme.DISPATCH_INK)
	_wave_heading = label(contents, "", 25, INK)
	_wave_heading.name = "WaveHeading"
	_wave_strength = label(contents, "", 19, INK)
	_wave_strength.name = "WaveRoster"
	_wave_muster = label(contents, "", 18, INK)
	_wave_muster.name = "WaveMuster"
	_wave_wait = label(contents, "", ExpeditionTheme.SMALL, AMBER)
	_wave_wait.name = "WaveWait"
	_wave_forecast = label(contents, "", ExpeditionTheme.SMALL, DIM)
	_wave_forecast.name = "WaveForecast"
	for line: Label in [_wave_source, _wave_heading, _wave_strength, _wave_muster, _wave_wait, _wave_forecast]:
		line.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_wave_progress = _progress(contents, &"DispatchProgress")
	_wave_progress.custom_minimum_size.y = 6
	_wave_box.hide()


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
	pause_box = area(root, &"IntranetSurface", Vector4(.35, .20, .65, .80), Vector4.ZERO)
	var actions := group(pause_box, true, 15)
	actions.alignment = BoxContainer.ALIGNMENT_CENTER
	locale_label(actions, "远征暂停", 40)
	_locale_button(actions, "继续", func(): host.perform("pause", {}), true)
	_locale_button(actions, "保存并返回准备页", func(): host.perform("save_exit", {}), false, "save")
	_add_language_picker(actions, &"PauseLanguage")
	_locale_button(actions, "显示与引导", show_settings)
	_locale_button(actions, "放弃本次远征", ask_abandon)
	pause_box.hide()
	confirm_box = ConfirmationDialog.new()
	root.add_child(confirm_box)
	bind_locale_text(confirm_box, &"dialog_text", func() -> String: return OfficeText.line("结束本次远征？未带回的物品与本次研究将丢失。"))
	bind_locale_text(confirm_box, &"ok_button_text", func() -> String: return OfficeText.line("确定"))
	bind_locale_text(confirm_box, &"cancel_button_text", func() -> String: return OfficeText.line("取消"))
	confirm_box.confirmed.connect(func(): host.perform("abandon", {}))
	_modal_backdrop = ColorRect.new()
	_modal_backdrop.color = Color(ExpeditionTheme.BACKGROUND, .62)
	_modal_backdrop.mouse_filter = Control.MOUSE_FILTER_STOP
	root.add_child(_modal_backdrop)
	_modal_backdrop.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_modal_backdrop.hide()
	settings_box = area(root, &"IntranetSurface", Vector4(.28, .11, .72, .89), Vector4.ZERO)
	var settings := _overlay_contents(settings_box, "设置", "settings")
	_add_language_picker(settings, &"SettingsLanguage")
	_preferences = ExpeditionOptions.new()
	settings.add_child(_preferences)
	_preferences.setup(self, host)
	report_box = area(root, &"IntranetSurface", Vector4(.22, .12, .78, .88), Vector4.ZERO)
	var report := _overlay_contents(report_box, "远征复盘", "report")
	report_text = label(report, "", 25)
	report_text.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_setup_help()
	commit_overlay = ColorRect.new()
	commit_overlay.color = Color(ExpeditionTheme.BACKGROUND, 0.67)
	root.add_child(commit_overlay)
	commit_overlay.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	commit_overlay.mouse_filter = Control.MOUSE_FILTER_STOP
	var commit_panel := area(commit_overlay, &"HudSurface", Vector4(.5, .5, .5, .5), Vector4(-260, -48, 260, 48))
	commit_label = label(commit_panel, "", 26)
	commit_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	commit_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	commit_overlay.hide()


func _scroll_contents(parent: Control, spacing: int) -> VBoxContainer:
	var scroll := ScrollContainer.new()
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	parent.add_child(scroll)
	var contents := group(scroll, true, spacing) as VBoxContainer
	contents.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	return contents


func _overlay_contents(panel: PanelContainer, title: String, id: String) -> VBoxContainer:
	var layout := group(panel, true, 12)
	var header := group(layout, false, 10)
	var heading := locale_label(header, title, 35)
	heading.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_locale_button(header, "返回", _hide_overlay.bind(panel, id))
	panel.hide()
	return _scroll_contents(layout, 14)


func _setup_help() -> void:
	_help_box = area(root, &"HudSurface", Vector4(.22, .09, .78, .91), Vector4.ZERO)
	var contents := _overlay_contents(_help_box, "行动指南", "help")
	_help_current = label(contents, "", 23, AMBER)
	_help_current.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	for topic: Dictionary in host.help_topics():
		var card := PanelContainer.new()
		card.theme_type_variation = &"QuietSurface"
		contents.add_child(card)
		var entry := group(card, true, 7)
		_topic_titles.append(label(entry, String(topic.title), 24, TEAL))
		var detail := label(entry, topic.detail, 22, DIM)
		detail.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		_topic_labels.append(detail)
	_locale_button(contents, "字体许可", _show_license)
	_license_box = area(root, &"HudSurface", Vector4(.18, .09, .82, .91), Vector4.ZERO)
	var license_contents := _overlay_contents(_license_box, "Noto Sans SC 字体许可", "license")
	_license_text = label(license_contents, "", 19)
	_license_text.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART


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
	if not is_instance_valid(_feedback_box):
		return
	var screen := root.size
	var top_scale := minf(ui_scale, maxf(1.0, screen.y / 660.0))
	var compact_wave := screen.y < WAVE_COMPACT_HEIGHT
	var wave_density_changed := compact_wave != _wave_compact
	_wave_compact = compact_wave
	_apply_top_scale(top_scale, wave_density_changed)
	if wave_density_changed:
		_wave_source.visible = not compact_wave
		_wave_sample_tick = -WAVE_SAMPLE_TICKS
	var margin := ExpeditionTheme.SCREEN_MARGIN * ui_scale
	var top_margin := ExpeditionTheme.SCREEN_MARGIN * top_scale
	var objective_width := minf(446.0 * top_scale, screen.x * .38)
	var side_width := minf(218.0 * ui_scale, screen.x * .19)
	var map_width := minf(182.0 * top_scale, screen.x * .19)
	_top_note_width = minf(490.0 * top_scale, maxf(180.0, screen.x - 2.0 * (objective_width + top_margin + 20.0)))
	var bottom_height := 105.0 * ui_scale
	_place(_objective_box, Vector4(top_margin, top_margin, top_margin + objective_width, top_margin))
	_place(_map_box, Vector4(-top_margin - map_width, top_margin, -top_margin, top_margin))
	map.custom_minimum_size.y = minf(226.0 * top_scale, screen.y * .27)
	_place(_life_box, Vector4(margin, -margin - 82.0 * ui_scale, margin + side_width, -margin))
	var account_height := bottom_height + 17.0 * ui_scale
	_place(_build_box, Vector4(-margin - side_width, -margin - account_height, -margin, -margin))
	_fit_funds_title(side_width)
	var half_screen := screen.x * .5
	var dock_gap := 12.0 * ui_scale
	var dock_left := _life_box.get_rect().end.x + dock_gap
	var dock_right := _build_box.get_rect().position.x - dock_gap
	var dock_space := maxf(0.0, 2.0 * minf(half_screen - dock_left, dock_right - half_screen))
	var equip_width := minf(minf(514.0 * ui_scale, screen.x * .48), dock_space)
	_place(_equip_box, Vector4(-equip_width * .5, -margin - bottom_height, equip_width * .5, -margin))
	var funds_width := minf(400.0 * ui_scale, screen.x * .40)
	var funds_bottom := -margin - account_height - 8.0 * ui_scale
	_place(_funds_box, Vector4(-margin - funds_width, funds_bottom - 48.0 * ui_scale, -margin, funds_bottom))
	var gap := 12.0 * top_scale
	var left := top_margin + objective_width + gap
	var right := screen.x - top_margin - map_width - gap
	var centered_width := 2.0 * minf(half_screen - left, right - half_screen)
	var width := minf(560.0 * top_scale, maxf(0.0, right - left))
	var center := (left + right) * .5
	if centered_width >= 280.0 * top_scale:
		width = minf(width, centered_width)
		center = half_screen
	else:
		center = clampf(half_screen, left + width * .5, right - width * .5)
	_place(_wave_box, Vector4(center - half_screen - width * .5, top_margin, center - half_screen + width * .5, top_margin))
	_layout_top_alert()
	_layout_field_notes()
	_layout_build_picker()
	_layout_inventory()


func _apply_top_scale(scale: float, wave_density_changed: bool) -> void:
	if is_equal_approx(scale, _top_scale) and not wave_density_changed:
		return
	_top_scale = scale
	var compact_theme := ExpeditionTheme.build(scale) if scale < ui_scale else null
	for box: PanelContainer in [_objective_box, _wave_box, _map_box, _alert_box, _feedback_box]:
		box.theme = compact_theme
		var text_scale := maxf(1.0, scale * 0.94) if box == _wave_box and _wave_compact else scale
		ExpeditionTheme.resize_text_tree(box, text_scale)


func _fit_funds_title(width: float) -> void:
	var font := _funds_title.get_theme_font("font")
	var font_size := roundi(17.0 * ui_scale)
	var available := maxf(70.0, width - 32.0 * ui_scale - 38.0)
	var full_width := font.get_string_size(_funds_title.text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x
	if full_width > available:
		font_size = maxi(12, floori(font_size * available / full_width))
	_funds_title.add_theme_font_size_override("font_size", font_size)

func _layout_top_alert() -> void:
	var top := ExpeditionTheme.SCREEN_MARGIN * _top_scale
	if _wave_box.is_visible_in_tree():
		top = _wave_box.get_rect().end.y + 9.0 * _top_scale
	_place(_alert_box, Vector4(-_top_note_width * .5, top, _top_note_width * .5, top))
	_layout_top_feedback()


func _layout_top_feedback() -> void:
	var top := _alert_box.get_rect().position.y + 61.0 * _top_scale
	if _alert_box.is_visible_in_tree():
		top = maxf(top, _alert_box.get_rect().end.y + 8.0 * _top_scale)
	_place(_feedback_box, Vector4(-_top_note_width * .5, top, _top_note_width * .5, top))


func _layout_field_notes() -> void:
	if not is_instance_valid(_context_box):
		return
	var screen := root.size
	var margin := ExpeditionTheme.SCREEN_MARGIN * ui_scale
	var gap := 12.0 * ui_scale
	var dock := 105.0 * ui_scale
	var width := minf(452.0 * ui_scale, screen.x * .39)
	var inspect_left := screen.x - margin - width
	var inspect_top := _map_box.get_rect().end.y + gap
	var inspect_bottom := minf(inspect_top + 315.0 * ui_scale, screen.y - margin - dock - gap)
	_place(inspection_box, Vector4(-margin - width, inspect_top, -margin, maxf(inspect_top, inspect_bottom)))
	var half_context := minf(650.0 * ui_scale, screen.x * .47) * .5
	var context_right := half_context
	if inspection_box.is_visible_in_tree():
		context_right = minf(context_right, inspect_left - screen.x * .5 - gap)
	# Anchor to the actual equipment bar so wrapped instructions expand away from it.
	var context_bottom := _equip_box.get_rect().position.y - screen.y - gap
	var account := _build_box.get_rect()
	if account.position.y < screen.y + context_bottom + gap:
		context_right = minf(context_right, account.position.x - screen.x * .5 - gap)
	_place(_context_box, Vector4(-half_context, context_bottom, context_right, context_bottom))


func _layout_inventory() -> void:
	if is_instance_valid(panels):
		var gap := 12.0 * ui_scale
		panels.set_window_limits(_objective_box.get_rect().end.y + gap, _map_box.get_rect().end.y + gap)


func _layout_build_picker() -> void:
	if not _build_picker.visible:
		return
	var margin := ExpeditionTheme.SCREEN_MARGIN * ui_scale
	var gap := 12.0 * ui_scale
	var bottom := _build_box.get_rect().position.y - gap
	var available := maxf(0.0, bottom - _map_box.get_rect().end.y - gap)
	var margins := _build_picker.get_theme_stylebox("panel").get_minimum_size().y
	var height := minf(_build_choices.get_combined_minimum_size().y + margins, available)
	var width := minf(290.0 * ui_scale, root.size.x * .28)
	var bottom_offset := bottom - root.size.y
	_place(_build_picker, Vector4(-margin - width, bottom_offset - height, -margin, bottom_offset))


func _place(control: Control, offsets: Vector4) -> void:
	control.offset_left = offsets.x
	control.offset_top = offsets.y
	control.offset_right = offsets.z
	control.offset_bottom = offsets.w


func _switch_weapon(slot: int) -> void:
	host.perform("weapon_slot", {"slot": slot})
	refresh()


func _toggle_build_picker() -> void:
	host.clear_pointer_input()
	if panels.visible:
		panels.hide()
	_build_picker.visible = not _build_picker.visible
	if _build_picker.visible:
		inspection_box.hide()
		_refresh_build_items()
		_layout_build_picker()
		_build_scroll.scroll_vertical = 0


func _choose_build(mode: String) -> void:
	_build_picker.hide()
	host.select_mode(mode)


func _refresh_build_items() -> void:
	var cards: Array[Dictionary] = []
	for item: Dictionary in host.run.get("items", {}).values():
		if item.location == "bag" and item.kind in ["base", "tower", "wall"]:
			cards.append({"id": item.id, "content_id": item.content_id, "kind": item.kind})
	var signature := cards.hash()
	if signature == _build_signature:
		return
	_build_signature = signature
	for child: Node in _build_items.get_children():
		_build_items.remove_child(child)
		child.queue_free()
	for card: Dictionary in cards:
		var content_id := String(card.content_id)
		var choice := button(_build_items, "", _place_card.bind(card.id), false, String(card.kind))
		bind_locale_text(choice, &"text", func() -> String: return Content.label(content_id))
		if card.kind == "base":
			bind_locale_text(choice, &"tooltip_text", func() -> String: return OfficeText.line(FieldGuide.BASE_GRANT_NOTE))
	_build_subtitle.visible = not cards.is_empty()
	_build_items.visible = not cards.is_empty()
	_layout_build_picker()


func _place_card(id: String) -> void:
	open_panel("backpack")
	panels.focus_item(id)


func _show_report() -> void:
	report_text.text = OfficeText.history(String(host.run.get("debrief", "")), Content.legacy_element_label)
	_show_overlay(report_box, "report")


func _show_help() -> void:
	_refresh_help_text()
	_show_overlay(_help_box, "help")


func _refresh_help_text() -> void:
	var topics: Array[Dictionary] = host.help_topics()
	for index: int in mini(topics.size(), _topic_labels.size()):
		ExpeditionTheme.update_text(_topic_titles[index], String(topics[index].title))
		ExpeditionTheme.update_text(_topic_labels[index], String(topics[index].detail))
	_help_current.visible = host.phase == "FIELD"
	if _help_current.visible:
		var mission: Dictionary = host.objective_view()
		ExpeditionTheme.update_text(_help_current, "%s\n%s" % [mission.title, mission.detail])


func _show_license() -> void:
	var path := "res://assets/ui/fonts/OFL.txt"
	if _license_text.text.is_empty():
		_license_text.text = FileAccess.get_file_as_string(path) if FileAccess.file_exists(path) else OfficeText.line("字体许可文件尚未加载。")
	_show_overlay(_license_box, "license")


func _show_overlay(panel: PanelContainer, id: String) -> void:
	host.clear_input()
	panel.show()
	_modal_backdrop.show()
	if host.capture:
		host.capture.mark("ui open " + id)


func _hide_overlay(panel: PanelContainer, id: String) -> void:
	if panel == settings_box:
		_preferences.flush_changes()
	panel.hide()
	_modal_backdrop.visible = _help_box.visible or _license_box.visible or settings_box.visible or report_box.visible
	host.clear_input()
	if host.capture:
		host.capture.mark("ui close " + id)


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
		_top_scale = 0.0
		root.theme = ExpeditionTheme.build(ui_scale)
		ExpeditionTheme.resize_text_tree(root, ui_scale)
		panels.apply_scale(ui_scale)
		_layout_field()
		_layout_home_language()
	_preferences.sync_options(prefs)
	if prefs.get("low_flash", false):
		danger.hide()
	if prefs.get("low_shake", false):
		_shake_left = 0.0
		danger.position = Vector2.ZERO


func show_settings() -> void:
	apply_options()
	_show_overlay(settings_box, "settings")


func ask_abandon() -> void:
	host.clear_input()
	confirm_box.popup_centered()


func open_panel(id: String) -> void:
	if host.paused_sim:
		return
	if id == "backpack":
		host.clear_pointer_input()
	else:
		host.clear_input()
	_build_picker.hide()
	panels.show_panel(id)
	if host.capture:
		host.capture.mark("ui open " + id)
	refresh()


func dismiss() -> bool:
	var overlays := {"license": _license_box, "help": _help_box, "report": report_box, "settings": settings_box}
	for id: String in overlays:
		var overlay: PanelContainer = overlays[id]
		if overlay.visible:
			_hide_overlay(overlay, id)
			return true
	var surfaces: Dictionary = {panels.active_panel(): panels, "build": _build_picker}
	for id: String in surfaces:
		var surface: Control = surfaces[id]
		if surface.visible:
			surface.hide()
			if host.capture:
				host.capture.mark("ui close " + id)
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
	return confirm_box.visible or commit_overlay.visible or _modal_backdrop.visible


func cancel_pointer_interaction() -> bool:
	return is_instance_valid(panels) and panels.cancel_targeting()


func _hits(control: Control, pos: Vector2) -> bool:
	if not control.is_visible_in_tree():
		return false
	var local := control.get_global_transform_with_canvas().affine_inverse() * pos
	return Rect2(Vector2.ZERO, control.size).has_point(local)


func notify(message: String) -> void:
	_notice_message = OfficeText.describe(message)
	ExpeditionTheme.update_text(feedback, OfficeText.render(_notice_message))
	_feedback_box.visible = not message.is_empty()
	notice_left = 4.0


func show_delivery(item_id: String) -> void:
	var item: Dictionary = host.run.get("items", {}).get(item_id, {})
	if item.get("location", "") != "ground":
		return
	_range_preview.show_delivery(item_id)
	notify(OfficeText.format("%s已交付到地面 · 靠近按 %s 拾取",
		[Content.label(item.content_id), host.action_caption(&"interact")]))


func clear_notice() -> void:
	_notice_message.clear()
	ExpeditionTheme.update_text(feedback, "")
	_feedback_box.hide()
	notice_left = 0.0


func show_commit_progress(target: String) -> void:
	home.hide()
	field.hide()
	pause_box.hide()
	panels.hide()
	_build_picker.hide()
	settings_box.hide()
	report_box.hide()
	_help_box.hide()
	_license_box.hide()
	_modal_backdrop.hide()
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
	home.visible = not in_field
	field.visible = in_field
	pause_box.visible = host.paused_sim and in_field
	if not in_field:
		var saved: String = String(host.resume_data.get("phase", ""))
		var retrying: bool = not String(host.pending).is_empty() or saved.ends_with("_COMMIT_PENDING")
		var has_checkpoint := retrying or saved in ["FIELD", "ARRIVAL"]
		_resume_button.visible = has_checkpoint
		_deploy_button.visible = not has_checkpoint
		_end_button.visible = not retrying and host.phase != "RESULT" and (has_checkpoint or not host.run.is_empty())
		_update_home_text(retrying, has_checkpoint)
		retry_button.visible = host.phase == "RESULT" and host.run.has("seed")
		report_button.visible = not host.run.get("debrief", "").is_empty()
		prepare_button.visible = host.phase == "RESULT" or (host.phase == "SHELTER" and host.run.is_empty() and host.profile.get("warehouse", {}).size() > 0)
		for child: Node in legacy_row.get_children():
			legacy_row.remove_child(child)
			child.queue_free()
		if host.phase == "RESULT":
			for key: String in host.profile.get("pending_legacy_choices", []):
				var choice := button(legacy_row, "", func(): host.perform("legacy_select", {"stat": key}))
				bind_locale_text(choice, &"text", func() -> String:
					return OfficeText.line("传承 ") + OfficeText.line(str(Content.STAT_NAMES.get(key, key))))
	apply_options()
	panels.prepare_backpack()
	if not in_field or host.paused_sim:
		panels.hide()
		_build_picker.hide()
	refresh()


func _update_home_text(retrying: bool, has_checkpoint: bool) -> void:
	_resume_button.tooltip_text = OfficeText.line("重试上一次结算写入") if retrying \
		else OfficeText.line("回到最近一次保存的前线")
	var status := ""
	if retrying:
		status = OfficeText.line("等待保存")
	elif host.phase == "RESULT":
		status = OfficeText.line("远征结束")
	elif has_checkpoint:
		status = OfficeText.line("前线存档")
	elif host.run.get("debrief", "") != "":
		status = OfficeText.line("返回安全屋")
	var detail: String = host.shelter_text()
	if not status.is_empty():
		detail = status + "\n" + detail
	ExpeditionTheme.update_text(home_status, detail)


func refresh_locale() -> void:
	if not is_instance_valid(root):
		return
	_refresh_locale_bindings(root)
	_fit_funds_title(_build_box.size.x)
	for picker in _language_pickers:
		_sync_language_picker(picker)
	_home_relief.queue_redraw()
	_refresh_help_text()
	if home.visible:
		var saved: String = String(host.resume_data.get("phase", ""))
		var retrying: bool = not String(host.pending).is_empty() or saved.ends_with("_COMMIT_PENDING")
		_update_home_text(retrying, retrying or saved in ["FIELD", "ARRIVAL"])
	if report_box.visible:
		report_text.text = OfficeText.history(String(host.run.get("debrief", "")), Content.legacy_element_label)
	if _license_box.visible and not FileAccess.file_exists("res://assets/ui/fonts/OFL.txt"):
		_license_text.text = OfficeText.line("字体许可文件尚未加载。")
	if commit_overlay.visible:
		commit_label.text = _commit_text(String(host.pending))
	if notice_left > 0.0:
		ExpeditionTheme.update_text(feedback, OfficeText.render(_notice_message))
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
	_alert_box.visible = not alert_line.text.is_empty()
	if _alert_box.visible:
		var urgent: bool = host.alert_priority >= Alerts.PRIORITY.raid_departed
		var kind: StringName = &"AlertSurface" if urgent else &"QuietSurface"
		if _alert_box.theme_type_variation != kind:
			_alert_box.theme_type_variation = kind
		_alert_icon.visible = urgent
	if panels.visible:
		panels.refresh()
	if _build_picker.visible:
		_refresh_build_items()
	if started:
		host.capture.last_hud += Time.get_ticks_usec() - started


func _refresh_wave(run: Dictionary) -> void:
	if not is_instance_valid(host.combat) or not is_instance_valid(host.combat.forces):
		_wave_scene_id = 0
		_wave_box.hide()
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
	_wave_box.visible = destroyed or WAVE_PHASES.has(phase)
	if not _wave_box.visible:
		return
	var heading := OfficeText.line("管理部门已停工")
	var roster := ""
	var muster := ""
	var wait := ""
	var forecast := ""
	var tone := TEAL
	var required := int(view.get("required", 0))
	_wave_progress.visible = not destroyed and required > 0
	if destroyed:
		var assigned := int(view.get("raid_assigned", 0))
		if assigned > 0:
			roster = OfficeText.line("常规任务中 %d") % assigned
		forecast = _wave_destroyed_events()
	else:
		var wave := int(view.get("wave", 0))
		var next_wave := int(view.get("next_wave", 0))
		heading = (OfficeText.line("第 %d 轮催工") % wave if wave > 0 else OfficeText.line("催工攻势")) + " · " + OfficeText.line(WAVE_PHASES[phase])
		tone = ExpeditionTheme.DANGER if camp == "under_attack" else (AMBER if camp == "defending" else INK)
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
	ExpeditionTheme.update_text(_wave_heading, heading)
	if tone != _wave_heading_color:
		_wave_heading_color = tone
		_wave_heading.add_theme_color_override("font_color", tone)
	_set_wave_line(_wave_strength, roster)
	_set_wave_line(_wave_muster, muster)
	_set_wave_line(_wave_wait, wait)
	_set_wave_line(_wave_forecast, forecast)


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
	ExpeditionTheme.update_text(_objective_stage, OfficeText.line("第 %d 阶") % int(run.get("tier", 1)))
	ExpeditionTheme.update_text(objective, String(view.get("title", "")))
	var detail := String(view.get("detail", "")).replace(OfficeText.line(" 移动。"), OfficeText.line("\u00a0移动。\n"))
	ExpeditionTheme.update_text(_objective_detail, detail)
	_objective_detail.visible = not detail.is_empty()
	var progress := float(view.get("progress", -1.0))
	_objective_progress.visible = progress >= 0.0
	if progress >= 0.0:
		_objective_progress.value = clampf(progress, 0.0, 1.0)
	var state: Dictionary = host.events.s
	var flight := String(state.get("flight", "IDLE"))
	var route_icon := "helicopter" if flight != "IDLE" else ("north_station" if run.get("camp_destroyed", false) and int(run.get("tier", 1)) < 3 else "")
	_objective_route.visible = not route_icon.is_empty()
	if _objective_route.visible:
		_objective_route.texture = ExpeditionTheme.icon(route_icon)
	var near_base: bool = not host.paused_sim and host.near_base()
	_service_button.visible = near_base and not panels.visible
	_radio_button.visible = near_base and flight == "IDLE"
	_signal_button.visible = not host.paused_sim and host.events.can_signal() and host.landing_distance(host.point(run.player)) <= Evacuation.SIGNAL_RADIUS
	_abort_button.visible = not host.paused_sim and flight in ["DEFENDING", "BOARDING_WINDOW"]
	_field_actions.visible = _service_button.visible or _radio_button.visible or _signal_button.visible or _abort_button.visible
	var landing: Array = state.get("landing", [])
	_map_tracking.visible = not landing.is_empty()
	if _map_tracking.visible:
		ExpeditionTheme.update_text(_map_tracking, OfficeText.line("落点 · %d 格") % ceili(host.landing_distance(host.point(run.player))))


func _refresh_gear(run: Dictionary) -> void:
	var current := int(run.get("weapon_slot", 1))
	var equipped: Dictionary = run.get("equipped", {})
	var inventory: Dictionary = run.get("items", {})
	for index: int in _weapons.size():
		var slot := index + 1
		var item: Dictionary = inventory.get(equipped.get(str(slot), ""), {})
		var control := _weapons[index]
		var key: String = host.action_caption(&"weapon_1" if slot == 1 else &"weapon_2")
		var id := String(item.get("content_id", ""))
		var is_phone := PhoneCatalog.has(id)
		var weapon_name := OfficeText.line("空槽")
		if is_phone:
			weapon_name = PhoneCatalog.name_for(id)
		elif not item.is_empty():
			weapon_name = Content.label(id)
		var title := "%s  %s" % [key, weapon_name] if not key.is_empty() else weapon_name
		if control.text != title:
			control.text = title
		var icon := PhoneCatalog.icon_for(id) if is_phone else ExpeditionTheme.icon(ExpeditionTheme.item_icon(item))
		if control.icon != icon:
			control.icon = icon
		var tooltip := weapon_name
		if is_phone:
			tooltip += "\n%s\n%s" % [PhoneCatalog.role_for(id), PhoneCatalog.description_for(id)]
		if control.tooltip_text != tooltip:
			control.tooltip_text = tooltip
		control.disabled = item.is_empty() or host.paused_sim
		var style: StringName = &"SelectedButton" if slot == current else &"Button"
		if control.theme_type_variation != style:
			control.theme_type_variation = style
		if slot == current:
			var summary := weapon_name if item.is_empty() else "%s   %s" % [weapon_name, ExpeditionTheme.weapon_ammo(item, int(run.tick))]
			ExpeditionTheme.update_text(_ammo, summary)
	ExpeditionTheme.update_text(_life, OfficeText.line("生命 %s / %s") % [String.num(float(run.hp), 1), String.num(float(run.max_hp), 1)])
	_life_progress.value = float(run.hp) / maxf(1.0, float(run.max_hp))
	ExpeditionTheme.update_text(_gold, OfficeText.line("经费 %d") % int(run.gold))
	var mode := String(host.mode)
	var build_style: StringName = &"SelectedButton" if mode.begins_with("build_") or mode == "recover" else &"Button"
	if _build_button.theme_type_variation != build_style:
		_build_button.theme_type_variation = build_style


func _refresh_context(run: Dictionary) -> void:
	var structure: Dictionary = {}
	var visible_cell: bool = is_instance_valid(host.world) and host.world.is_cell_visible(host.selected)
	if visible_cell:
		structure = host.combat.building_summary(host.selected)
	inspection_box.visible = structure.has("stats") and not panels.visible and not _build_picker.visible and not host.paused_sim
	if inspection_box.visible:
		inspection.show_tower(structure)
	var words := ""
	if not host.paused_sim and (not panels.visible or not panels.targeting_id().is_empty()):
		var target: Dictionary = run.get("items", {}).get(panels.targeting_id(), {})
		var blast_target: bool = host.mode == "explosive_target" or target.get("kind", "") == "explosive"
		if blast_target and not visible_cell:
			words = OfficeText.line("已探索，可尝试投掷 · 落点不可见") if host.world.is_explored(host.selected) else OfficeText.line("先探索，再选择投掷点")
		elif not target.is_empty() and not visible_cell:
			words = OfficeText.line("请选择当前可见的目标")
		elif String(host.mode).begins_with("build_") and not panels.visible:
			var preview: Dictionary = host.build_preview(host.selected)
			words = _build_preview_text(String(host.mode).trim_prefix("build_"), preview)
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
						words = OfficeText.line("%s · 靠近后按 %s 拾取") % [host.growth.ground_item_info(item, run, host.profile), host.action_caption(&"interact")]
						break
	ExpeditionTheme.update_text(contextual, words)
	_context_box.visible = not words.is_empty()


func _build_preview_text(kind: String, preview: Dictionary) -> String:
	var message := String(preview.get("message", ""))
	if message.is_empty():
		return message
	var directional: bool = host.uses_directional_doors()
	var tip := FieldGuide.build_tip(kind, directional)
	if bool(preview.get("ok", false)):
		if kind == "wall" and directional:
			return message
		return message + "\n" + tip
	var title := OfficeSkin.form_name("form.basic") if kind == "tower" else Content.label("building." + kind)
	if kind == "wall" and directional:
		title = OfficeText.line("办公室门")
	return OfficeText.line("%s · 所需经费 %d") % [title, int(preview.cost)] + "\n" + message + "\n" + tip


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
	_funds_box.visible = _funds_remaining > 0.0 and not commit_overlay.visible and not _build_picker.visible
	if _funds_dirty and not _funds_message.is_empty():
		ExpeditionTheme.update_text(_funds_feedback, OfficeText.line(_funds_message) % _funds_amount)
		_funds_dirty = false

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
