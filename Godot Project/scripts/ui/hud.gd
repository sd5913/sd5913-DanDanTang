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
const ExpeditionReceipt := preload("res://scripts/ui/expedition_receipt.gd")
const FieldHudHealth := preload("res://scripts/ui/field_hud_health.gd")
const FieldHudIcon := preload("res://scripts/ui/field_hud_icon.gd")
const FieldHudWeapon := preload("res://scripts/ui/field_hud_weapon.gd")
const HUD_FONT := preload("res://assets/ui/fonts/Cabin.ttf")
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
const PAUSE_PHONE := preload("res://assets/ui/hud/pause-phone.png")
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
var _flight_confirm: ConfirmationDialog
var legacy_row: HFlowContainer
var _legacy_heading: Label
var retry_button: Button
var prepare_button: Button
var report_button: Button
var report_box: PanelContainer
var _receipt: ExpeditionReceipt
var _report_warehouse: Button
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
var _home_page: PanelContainer
var _home_status_title: Label
var _home_primary: Button
var _home_panel_return: Control
var _home_language_box: PanelContainer
var _home_services: GridContainer
var _home_catalog_button: Button
var _language_pickers: Array[OptionButton] = []
var _notice_message: Dictionary = {}
var _license_box: PanelContainer
var _license_text: Label
var _modal_backdrop: ColorRect
var _overlay_stack: Array[PanelContainer] = []
var _pause_layout: Control
var _pause_continue: Button
var danger: Panel
var _shake_left := 0.0
var commit_overlay: ColorRect
var commit_label: Label
var ui_scale := 1.0
var _applied_scale := 0.0

var _objective_box: PanelContainer
var _objective_stage: Label
var _objective_route: TextureRect
var _objective_detail: Label
var _objective_progress: ProgressBar
var _flight_steps: HBoxContainer
var _flight_status: Array[PanelContainer] = []
var _flight_labels: Array[Label] = []
var _boarding_manifest: Label
var _event_detail: Label
var _guide_box: VBoxContainer
var _guide_title: Label
var _guide_detail: Label
var _guide_progress: ProgressBar
var _pause_button: FieldHudIcon
var _help_button: Button
var _top_stack: VBoxContainer
var _map_box: Control
var _map_tracking: Label
var _life_box: FieldHudHealth
var _equip_box: VBoxContainer
var _weapon_slots: HBoxContainer
var _ammo: Label
var _weapons: Array[FieldHudWeapon] = []
var _field_controls: VBoxContainer
var _backpack_button: FieldHudIcon
var _build_button: FieldHudIcon
var _build_wheel: Control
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
var _funds_badge: PanelContainer
var _funds_contents: HBoxContainer
var _funds_icon_slot: Control
var _funds_icon: TextureRect
var _funds_paper := StyleBoxTexture.new()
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
var _context_box: PanelContainer
var _feedback_box: PanelContainer
var _alert_box: PanelContainer
var _alert_icon: TextureRect
var _wave_box: PanelContainer
var _wave_details: VBoxContainer
var _wave_summary: Label
var _wave_toggle: Button
var _wave_expanded := false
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
var _wave_available := false
var _wave_heading_color := INK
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
	var workspace := Rect2(home.size * Vector2(.054, .145), home.size * Vector2(.469, .775))
	_home_services.columns = 3 if workspace.size.x >= 570.0 * ui_scale else 2
	if is_instance_valid(panels):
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
	panels.hide()
	_setup_overlays()
	_funds_box.move_to_front()
	root.resized.connect(_layout_field)
	_funds_badge.minimum_size_changed.connect(_layout_funds_badge, CONNECT_DEFERRED)
	_guide_box.minimum_size_changed.connect(_layout_guide, CONNECT_DEFERRED)
	_map_box.resized.connect(_layout_right_side, CONNECT_DEFERRED)
	_pause_button.minimum_size_changed.connect(_layout_field, CONNECT_DEFERRED)
	_field_controls.minimum_size_changed.connect(_layout_right_side, CONNECT_DEFERRED)
	_field_controls.resized.connect(_layout_right_panels, CONNECT_DEFERRED)
	_equip_box.resized.connect(_layout_right_panels, CONNECT_DEFERRED)
	_build_wheel.visibility_changed.connect(_refresh_hud_buttons)
	inspection_box.visibility_changed.connect(_layout_field_notes)
	panels.visibility_changed.connect(refresh, CONNECT_DEFERRED)
	panels.visibility_changed.connect(_sync_home_workspace)
	panels.active_panel_changed.connect(_refresh_hud_buttons)
	_modal_backdrop.visibility_changed.connect(refresh, CONNECT_DEFERRED)
	_top_stack.minimum_size_changed.connect(_layout_top_stack, CONNECT_DEFERRED)
	_top_stack.resized.connect(_layout_top_feedback, CONNECT_DEFERRED)
	apply_options()


func _setup_home() -> void:
	home = fill(root)
	home.name = &"OfficeHome"
	var back := ColorRect.new()
	back.color = ExpeditionTheme.DESK
	back.mouse_filter = Control.MOUSE_FILTER_IGNORE
	home.add_child(back)
	back.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)

	var workstations := area(home, &"DeskSurface", Vector4(.545, .145, .946, .92), Vector4.ZERO)
	workstations.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var workstation_box := group(workstations, true, 12)
	locale_label(workstation_box, "工作站", 30)
	_home_relief = OfficeHomeTerminal.new()
	_home_relief.name = &"HomeWorkstations"
	_home_relief.size_flags_vertical = Control.SIZE_EXPAND_FILL
	workstation_box.add_child(_home_relief)
	_home_relief.setup(host)

	_home_page = area(home, &"DeskPaper", Vector4(.054, .145, .523, .92), Vector4.ZERO)
	home_box = _scroll_contents(_home_page, 14)
	home_box.size_flags_vertical = Control.SIZE_EXPAND_FILL
	locale_label(home_box, "员工工作台", 20, ExpeditionTheme.PAPER_BLUE)
	var title := locale_label(home_box, "摸鱼保卫战", 56, ExpeditionTheme.PAPER_INK)
	title.name = &"HomeStaffTitle"
	title.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART

	var launch := group(home_box, true, 6)
	var notice := area(launch, &"DeskStatus", Vector4.ZERO, Vector4.ZERO)
	var status_contents := group(notice, true, 4)
	_home_status_title = label(status_contents, "", 22, ExpeditionTheme.PAPER_BLUE)
	home_status = label(status_contents, "", 20, ExpeditionTheme.PAPER_INK)
	home_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_deploy_button = _sample_button(launch, "出击   →", func(): host.perform("deploy", {"seed": seed_edit.text}), &"DeskPrimary")
	_resume_button = _sample_button(launch, "继续存档", func(): host.perform("resume", {}), &"DeskPrimary")
	prepare_button = _sample_button(launch, "整备新远征", func(): host.perform("prepare_next", {"seed": seed_edit.text}), &"DeskPrimary")
	for primary: Button in [_deploy_button, _resume_button, prepare_button]:
		primary.custom_minimum_size.y = 62
		primary.alignment = HORIZONTAL_ALIGNMENT_LEFT
		ExpeditionTheme.size_text(primary, 26, ui_scale)

	var options := flow(launch)
	var toggle_seed := func() -> void:
		seed_edit.visible = not seed_edit.visible
		if seed_edit.visible:
			seed_edit.grab_focus()
	var seed_toggle := _sample_button(options, "地形种子", toggle_seed, &"DeskLink")
	seed_toggle.toggle_mode = true
	retry_button = _sample_button(options, "同种子再出击", func(): host.perform("deploy", {"seed": str(host.run.get("seed", 0))}), &"DeskLink")
	seed_edit = LineEdit.new()
	bind_locale_text(seed_edit, &"placeholder_text", func() -> String: return OfficeText.line("随机"))
	bind_locale_text(seed_edit, &"accessibility_name", func() -> String: return OfficeText.line("地形种子"))
	ExpeditionTheme.size_text(seed_edit, 20, ui_scale)
	launch.add_child(seed_edit)
	seed_edit.hide()
	_resume_button.visibility_changed.connect(func():
		seed_toggle.visible = not _resume_button.visible
		seed_toggle.set_pressed_no_signal(false)
		seed_edit.hide())

	locale_label(home_box, "安全屋服务", 22, ExpeditionTheme.PAPER_INK)
	_home_services = GridContainer.new()
	_home_services.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_home_services.name = &"HomeServices"
	home_box.add_child(_home_services)
	for pair in [["仓库", "warehouse", "backpack"], ["整修", "maintenance", "repair"], ["研究", "shelter_research", "research"],
			["收藏", "collection", "blueprint"], ["档案", "archive", "save"]]:
		_home_service_button(pair[0], open_panel.bind(pair[1]), pair[2])
	_legacy_heading = locale_label(home_box, "本次传承", 22, ExpeditionTheme.PAPER_INK)
	_legacy_heading.hide()
	legacy_row = flow(home_box)
	var spacer := Control.new()
	spacer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	spacer.size_flags_vertical = Control.SIZE_EXPAND_FILL
	home_box.add_child(spacer)
	var tools := flow(home_box)
	report_button = _sample_button(tools, "远征复盘", _show_report, &"DeskLink")
	_end_button = _sample_button(tools, "结束远征", ask_abandon, &"DeskLink")
	_sample_button(tools, "行动指南", _show_help, &"DeskLink")
	_sample_button(tools, "设置", show_settings, &"DeskLink")

	_home_language_box = area(home, &"DeskSurface", Vector4(1, 0, 1, 0), Vector4.ZERO)
	_home_language_box.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	_add_language_picker(_home_language_box, &"HomeLanguage")
	home.resized.connect(_layout_home_language)


func add_home_catalog_button(action: Callable) -> Button:
	if not is_instance_valid(_home_catalog_button):
		_home_catalog_button = _home_service_button("设备图鉴", action, "map")
		_home_catalog_button.name = &"InventoryCatalog"
	return _home_catalog_button


func _home_service_button(source: String, action: Callable, icon_id: String) -> Button:
	var control := _sample_button(_home_services, source, action, &"DeskButton", icon_id)
	control.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	control.custom_minimum_size.y = 65
	control.alignment = HORIZONTAL_ALIGNMENT_LEFT
	return control


func _sample_button(parent: Control, source: String, action: Callable, variant: StringName, icon_id := "") -> Button:
	var control := _locale_button(parent, source, action, false, icon_id)
	control.theme_type_variation = variant
	control.focus_mode = Control.FOCUS_ALL
	control.custom_minimum_size.y = 42
	ExpeditionTheme.size_text(control, 20, ui_scale)
	return control


func activate_home_primary() -> void:
	if is_instance_valid(_home_primary) and _home_primary.is_visible_in_tree() and not _home_primary.disabled:
		_home_primary.pressed.emit()


func home_launch_caption() -> String:
	if is_instance_valid(_home_primary) and _home_primary != _deploy_button:
		return _home_primary.text
	return OfficeText.line("出击")


func _sync_home_workspace() -> void:
	if not home.visible:
		return
	_home_page.visible = not panels.visible
	if not panels.visible:
		var target := _home_panel_return if is_instance_valid(_home_panel_return) else _home_primary
		_home_panel_return = null
		_focus_visible.call_deferred(target)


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

	_top_stack = group(field, true, 8)
	_objective_box = area(_top_stack, &"IntranetSurface", Vector4.ZERO, Vector4.ZERO)
	_pointer_surfaces.append(_objective_box)
	var objective_group := group(_objective_box, true, 5)
	var objective_meta := group(objective_group, false, 7)
	_objective_route = _icon(objective_meta, "")
	_objective_route.hide()
	_objective_stage = label(objective_meta, "", ExpeditionTheme.SMALL, AMBER)
	_objective_stage.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_flight_steps = group(objective_group, false, 4)
	for source: String in ["电台", "信号", "守点", "登机"]:
		var badge := area(_flight_steps, &"FlightStep", Vector4.ZERO, Vector4.ZERO)
		badge.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		badge.mouse_filter = Control.MOUSE_FILTER_IGNORE
		var caption := locale_label(badge, source, 16, DIM)
		caption.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		_flight_status.append(badge)
		_flight_labels.append(caption)
	_flight_steps.hide()
	objective = label(objective_group, "", 24)
	objective.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_objective_detail = label(objective_group, "", 19, DIM)
	_objective_detail.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_objective_progress = _progress(objective_group, &"ObjectiveProgress")
	_boarding_manifest = label(objective_group, "", 17, ExpeditionTheme.PAPER)
	_boarding_manifest.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_boarding_manifest.mouse_filter = Control.MOUSE_FILTER_PASS
	_boarding_manifest.hide()
	_event_detail = label(objective_group, "", 18, AMBER)
	_event_detail.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_field_actions = flow(objective_group)
	_service_button = _locale_button(_field_actions, "基地服务", open_panel.bind("workshop"), false, "research")
	_radio_button = _locale_button(_field_actions, "呼叫撤离", func(): host.perform("radio", {}), false, "radio")
	_signal_button = _locale_button(_field_actions, "信号", func(): host.perform("signal", {}), true)
	bind_locale_text(_signal_button, &"text", func() -> String:
		return OfficeText.line("发信号 · %s") % host.action_caption(&"signal"))
	bind_locale_text(_signal_button, &"tooltip_text", func() -> String: return host.action_caption(&"signal"))
	_abort_button = _locale_button(_field_actions, "中止航班", _ask_abort_flight)
	_objective_box.hide()

	_guide_box = group(field, true, 6)
	_guide_title = label(_guide_box, "", 24)
	_guide_detail = label(_guide_box, "", 20)
	for copy: Label in [_guide_title, _guide_detail]:
		copy.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		copy.add_theme_color_override("font_outline_color", Color("#172026"))
		copy.add_theme_constant_override("outline_size", 5)
	_guide_progress = _progress(_guide_box, &"ObjectiveProgress")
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
		host.action_caption(&"cancel_action"), Vector2(52, 53), 61.0, 2.2)
	field.add_child(_pause_button)
	_pause_button.pressed.connect(func(): host.perform("pause", {}))
	_pointer_surfaces.append(_pause_button)
	_help_button = _locale_button(field, "帮助", _show_help)
	_pointer_surfaces.append(_help_button)

	_equip_box = group(field, true, 6)
	_equip_box.set_anchors_preset(Control.PRESET_CENTER_BOTTOM)
	_equip_box.grow_vertical = Control.GROW_DIRECTION_BEGIN
	var ammo_panel := area(_equip_box, &"QuietSurface", Vector4.ZERO, Vector4.ZERO)
	_pointer_surfaces.append(ammo_panel)
	_ammo = label(ammo_panel, "", 20, INK)
	_ammo.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_ammo.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_weapon_slots = group(_equip_box, false, 21)
	_weapon_slots.alignment = BoxContainer.ALIGNMENT_CENTER
	for slot: int in [1, 2]:
		var weapon := FieldHudWeapon.new()
		var action := &"weapon_1" if slot == 1 else &"weapon_2"
		weapon.setup_weapon(KEYCAP_SQUARE, _shortcut_font, host.action_caption(action), slot == 1)
		_weapon_slots.add_child(weapon)
		weapon.pressed.connect(_switch_weapon.bind(slot))
		_pointer_surfaces.append(weapon)
		_weapons.append(weapon)
	_field_controls = group(field, true, 14)
	_field_controls.anchor_left = 1.0
	_field_controls.anchor_right = 1.0
	_backpack_button = FieldHudIcon.new()
	_backpack_button.setup(KEYCAP_SQUARE, _shortcut_font,
		host.action_caption(&"backpack"), Vector2(54, 52), 32.0, 1.3)
	_backpack_button.size_flags_horizontal = Control.SIZE_SHRINK_END
	_field_controls.add_child(_backpack_button)
	_backpack_button.pressed.connect(toggle_backpack)
	bind_locale_text(_backpack_button, &"tooltip_text", func() -> String: return OfficeText.line("打开背包 · ") + host.action_caption(&"backpack"))
	_build_button = FieldHudIcon.new()
	_build_button.setup(KEYCAP_SQUARE, _shortcut_font,
		host.action_caption(&"build_tower"), Vector2(54, 48), 32.0, 1.3)
	_build_button.size_flags_horizontal = Control.SIZE_SHRINK_END
	_field_controls.add_child(_build_button)
	_build_button.pressed.connect(host.toggle_construction)
	bind_locale_text(_build_button, &"tooltip_text", func() -> String:
		return OfficeText.line("%s 切换建造模式") % host.action_caption(&"build_tower"))
	_pointer_surfaces.append(_backpack_button)
	_pointer_surfaces.append(_build_button)

	_funds_badge = _field_surface(&"HudSurface", Vector4.ZERO)
	_funds_paper.texture = preload("res://assets/ui/hud/coin-paper.png")
	_funds_badge.add_theme_stylebox_override("panel", _funds_paper)
	_funds_contents = group(_funds_badge, false, 24)
	_funds_icon_slot = Control.new()
	_funds_icon_slot.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_funds_contents.add_child(_funds_icon_slot)
	_funds_icon = _icon(_funds_icon_slot, "coin")
	_funds_icon.custom_minimum_size = Vector2.ZERO
	bind_locale_text(_funds_badge, &"tooltip_text", func() -> String: return OfficeText.line("部门经费"))
	_gold = label(_funds_contents, "", 24, Color("#4f4fac"))
	_funds_font.base_font = HUD_FONT
	_funds_font.variation_opentype = {"wght": 700}
	_gold.add_theme_font_override("font", _funds_font)
	_gold.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_gold.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_gold.name = "FundsBalance"
	_funds_box = area(root, &"QuietSurface", Vector4.ZERO, Vector4.ZERO)
	_funds_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_funds_feedback = label(_funds_box, "", 18)
	_funds_feedback.name = "FundsFeedback"
	_funds_feedback.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_funds_box.hide()

	_build_wheel = preload("res://scripts/ui/build_wheel.gd").new()
	field.add_child(_build_wheel)
	_build_wheel.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_build_wheel.setup(host)
	_build_wheel.picked.connect(host.choose_construction)
	_pointer_surfaces.append(_build_wheel)

	_inspection_setup()
	_context_box = _field_surface(&"QuietSurface", Vector4(.5, 1, .5, 1))
	_context_box.grow_vertical = Control.GROW_DIRECTION_BEGIN
	contextual = label(_context_box, "", ExpeditionTheme.SMALL, DIM)
	contextual.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	contextual.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_context_box.hide()

	_alert_box = area(_top_stack, &"AlertSurface", Vector4.ZERO, Vector4.ZERO)
	_pointer_surfaces.append(_alert_box)
	alert_line = _icon_label(_alert_box, "warning", "", INK)
	_alert_icon = alert_line.get_parent().get_child(0)
	alert_line.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_alert_box.hide()
	_setup_wave()
	_feedback_box = area(root, &"ToastSurface", Vector4.ZERO, Vector4.ZERO)
	_feedback_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	feedback = label(_feedback_box, "", 22, AMBER)
	feedback.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	feedback.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_feedback_box.hide()


func _setup_wave() -> void:
	_wave_box = area(_top_stack, &"DispatchSurface", Vector4.ZERO, Vector4.ZERO)
	_wave_box.name = "WaveDispatch"
	_wave_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var contents := group(_wave_box, true, 4)
	var header := group(contents, false, 8)
	_wave_heading = label(header, "", 22, INK)
	_wave_heading.name = "WaveHeading"
	_wave_heading.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_wave_toggle = button(header, "", _toggle_wave_details)
	_wave_toggle.custom_minimum_size.y = 32.0
	ExpeditionTheme.size_text(_wave_toggle, ExpeditionTheme.SMALL, ui_scale)
	bind_locale_text(_wave_toggle, &"text", func() -> String:
		return OfficeText.line("收起" if _wave_expanded else "调度详情"))
	_pointer_surfaces.append(_wave_toggle)
	_wave_summary = label(contents, "", ExpeditionTheme.SMALL, DIM)
	_wave_details = group(contents, true, 4)
	_wave_strength = label(_wave_details, "", 19, INK)
	_wave_strength.name = "WaveRoster"
	_wave_muster = label(_wave_details, "", 18, INK)
	_wave_muster.name = "WaveMuster"
	_wave_wait = label(_wave_details, "", ExpeditionTheme.SMALL, AMBER)
	_wave_wait.name = "WaveWait"
	_wave_forecast = label(_wave_details, "", ExpeditionTheme.SMALL, DIM)
	_wave_forecast.name = "WaveForecast"
	for line: Label in [_wave_heading, _wave_summary, _wave_strength, _wave_muster, _wave_wait, _wave_forecast]:
		line.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_wave_progress = _progress(_wave_details, &"DispatchProgress")
	_wave_progress.custom_minimum_size.y = 6
	_wave_details.hide()
	_wave_box.hide()


func _toggle_wave_details() -> void:
	_wave_expanded = not _wave_expanded
	_refresh_locale_bindings(_wave_toggle)
	_layout_wave_details()


func _layout_wave_details() -> void:
	var flight := String(host.events.s.get("flight", "IDLE"))
	var pressure: bool = flight in ["DEFENDING", "BOARDING_WINDOW"] or host.alert_priority >= Alerts.PRIORITY.raid_departed
	_wave_toggle.visible = not pressure and not panels.visible and not host.paused_sim
	_wave_details.visible = _wave_toggle.visible and _wave_expanded
	_wave_summary.visible = not _wave_details.visible and not _wave_summary.text.is_empty()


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
	pause_box = fill(root)
	pause_box.name = &"PausePhoneMenu"
	var dim := ColorRect.new()
	dim.color = Color("#15151edc")
	dim.mouse_filter = Control.MOUSE_FILTER_STOP
	pause_box.add_child(dim)
	dim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var columns := group(pause_box, false, 24)
	_pause_layout = columns
	columns.set_anchors_preset(Control.PRESET_CENTER)
	var phone := TextureRect.new()
	phone.name = &"FlipPhone"
	phone.texture = PAUSE_PHONE
	phone.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	phone.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	phone.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	phone.size_flags_stretch_ratio = .75
	phone.mouse_filter = Control.MOUSE_FILTER_IGNORE
	columns.add_child(phone)
	var scroll := ScrollContainer.new()
	scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.follow_focus = true
	columns.add_child(scroll)
	var actions := group(scroll, true, 8)
	actions.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	actions.size_flags_vertical = Control.SIZE_EXPAND_FILL
	actions.alignment = BoxContainer.ALIGNMENT_CENTER
	locale_label(actions, "远征暂停", 36, ExpeditionTheme.PAPER).autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_pause_continue = _sample_button(actions, "继续", func(): host.perform("pause", {}), &"PausePrimary")
	var save := _sample_button(actions, "保存并返回准备页", func(): host.perform("save_exit", {}), &"PauseNote")
	var language := area(actions, &"PauseLanguagePaper", Vector4.ZERO, Vector4.ZERO)
	_add_language_picker(language, &"PauseLanguage", ExpeditionTheme.PAPER_MUTED)
	var settings_entry := _sample_button(actions, "显示与引导", show_settings, &"PauseNote")
	var abandon := _sample_button(actions, "放弃本次远征", ask_abandon, &"PauseDanger")
	for note: Button in [_pause_continue, save, settings_entry, abandon]:
		note.custom_minimum_size.y = 64
		note.alignment = HORIZONTAL_ALIGNMENT_LEFT
		ExpeditionTheme.size_text(note, 24 if note == _pause_continue else 21, ui_scale)
	pause_box.resized.connect(_layout_pause)
	pause_box.hide()
	confirm_box = ConfirmationDialog.new()
	confirm_box.exclusive = true
	root.add_child(confirm_box)
	bind_locale_text(confirm_box, &"dialog_text", func() -> String: return OfficeText.line("结束本次远征？未带回的物品与本次研究将丢失。"))
	bind_locale_text(confirm_box, &"ok_button_text", func() -> String: return OfficeText.line("确定"))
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
	var settings := _overlay_contents(settings_box, "设置", "settings")
	_add_language_picker(settings, &"SettingsLanguage")
	_preferences = ExpeditionOptions.new()
	settings.add_child(_preferences)
	_preferences.setup(self, host)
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


func _layout_pause() -> void:
	var width := minf(960.0 * ui_scale, pause_box.size.x * .89)
	var height := minf(700.0 * ui_scale, pause_box.size.y * .82)
	_place(_pause_layout, Vector4(-width * .5, -height * .5, width * .5, height * .5))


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
	var heading := locale_label(header, title, 35)
	heading.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var back := _locale_button(header, "返回", _hide_overlay.bind(panel, id))
	back.focus_mode = Control.FOCUS_ALL
	panel.set_meta(&"back_button", back)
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
	if not is_instance_valid(_feedback_box) or root.size.x < 1.0 or root.size.y < 1.0:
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
	var spacing := roundi(1.92 * unit)
	if _shortcut_font.spacing_glyph != spacing:
		_shortcut_font.spacing_glyph = spacing
	_pause_button.set_hud_scale(unit)
	var pause_size := _pause_button.get_combined_minimum_size()
	_place(_pause_button, Vector4(margin, pause_top, margin + pause_size.x, pause_top + pause_size.y))
	var help_left := _pause_button.get_rect().end.x + 8.0 * unit
	_place(_help_button, Vector4(help_left, pause_top, help_left, pause_top + 48.0 * unit))
	_layout_guide()

	var map_width := minf(246.0 * unit, minf(screen.x * .23, screen.y * .40))
	_place(_map_box, Vector4(-margin - map_width, top, -margin, top + map_width))
	for weapon: FieldHudWeapon in _weapons:
		weapon.set_hud_scale(unit)
	_weapon_slots.add_theme_constant_override("separation", roundi(20.57 * unit))
	_equip_box.add_theme_constant_override("separation", roundi(8.0 * unit))
	var equip_size := _equip_box.get_combined_minimum_size()
	var equip_bottom := -36.0 * board_scale
	_place(_equip_box, Vector4(-equip_size.x * .5, equip_bottom - equip_size.y, equip_size.x * .5, equip_bottom))
	_layout_funds_badge()
	_layout_right_side()


func _layout_guide() -> void:
	var margin := _life_box.position.x
	var unit := margin / 45.0 * ui_scale
	var width := minf(280.0 * unit, root.size.x * .27)
	var top := _pause_button.get_rect().end.y + 24.0 * unit
	_place(_guide_box, Vector4(margin, top, margin + width, top))


func _layout_funds_badge() -> void:
	var unit := _life_box.position.x / 45.0 * ui_scale
	var coin_slot := 35.464 * unit
	var coin_side := 31.294 * unit
	_funds_icon_slot.custom_minimum_size = Vector2.ONE * coin_slot
	_funds_icon.size = Vector2.ONE * coin_side
	_funds_icon.position = Vector2.ONE * ((coin_slot - coin_side) * .5)
	var separation := roundi(24.0 * unit)
	if _funds_contents.get_theme_constant("separation") != separation:
		_funds_contents.add_theme_constant_override("separation", separation)
	var margins := [7.0 * unit, 4.0 * unit, 14.0 * unit, 4.0 * unit]
	for side: Side in [SIDE_LEFT, SIDE_TOP, SIDE_RIGHT, SIDE_BOTTOM]:
		if not is_equal_approx(_funds_paper.get_content_margin(side), margins[side]):
			_funds_paper.set_content_margin(side, margins[side])
		if not is_equal_approx(_funds_paper.get_expand_margin(side), unit):
			_funds_paper.set_expand_margin(side, unit)
	var spacing := roundi(1.92 * unit)
	if _funds_font.spacing_glyph != spacing:
		_funds_font.spacing_glyph = spacing
	var font_size := maxi(1, roundi(24.0 * unit))
	if _gold.get_theme_font_size("font_size") != font_size:
		_gold.add_theme_font_size_override("font_size", font_size)
	var left := _life_box.get_rect().end.x + minf(47.0 * unit, root.size.x * .034)
	var width := _funds_badge.get_combined_minimum_size().x
	var height := _funds_badge.get_combined_minimum_size().y
	var top := _life_box.position.y + maxf(0.0, (_life_box.size.y - height) * .5)
	_place(_funds_badge, Vector4(left, top, left + width, top + height))
	_layout_top_stack()


func _layout_top_stack() -> void:
	var gap := 12.0 * ui_scale
	var left := maxf(_funds_badge.get_rect().end.x, panels.field_window_right()) + gap
	var right := _map_box.position.x - gap
	var width := minf(475.0 * ui_scale, maxf(0.0, right - left))
	var x := clampf((root.size.x - width) * .5, left, maxf(left, right - width))
	var top := _life_box.position.y
	_place(_top_stack, Vector4(x, top, x + width, top))
	var funds := _funds_badge.get_rect()
	var funds_top := funds.end.y + gap
	_place(_funds_box, Vector4(funds.position.x, funds_top, x - gap, funds_top))
	_layout_top_feedback()


func _layout_top_feedback() -> void:
	var bounds := _top_stack.get_rect()
	var top := bounds.end.y + 9.0 * ui_scale
	_place(_feedback_box, Vector4(bounds.position.x, top, bounds.end.x, top))


func _layout_right_side() -> void:
	var screen := root.size
	var margin := _life_box.position.x
	var unit := margin / 45.0 * ui_scale
	var gap := 12.0 * ui_scale
	_backpack_button.set_hud_scale(unit)
	_build_button.set_hud_scale(unit)
	var width := maxf(108.0 * unit, _field_controls.get_combined_minimum_size().x)
	var top := maxf(screen.y * (321.0 / 810.0), _map_box.get_rect().end.y + gap)
	_field_controls.add_theme_constant_override("separation", roundi(31.0 * unit))
	_place(_field_controls, Vector4(-margin - width, top, -margin, top))
	_layout_right_panels()


func _layout_right_panels() -> void:
	_layout_field_notes()
	var gap := 12.0 * ui_scale
	panels.set_window_limits(_pause_button.get_rect().end.y + gap,
		_map_box.get_rect().end.y + gap, root.size.x - _field_controls.position.x + gap,
		root.size.y - _equip_box.position.y + gap, _equip_box.position.x)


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
	var half_context := minf(650.0 * ui_scale, screen.x * .45) * .5
	var context_right := half_context
	if inspection_box.is_visible_in_tree():
		context_right = minf(context_right, inspect_left - screen.x * .5 - gap)
	var context_bottom := _equip_box.position.y - screen.y - gap
	_place(_context_box, Vector4(-half_context, context_bottom - 68.0 * ui_scale, context_right, context_bottom))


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
			panels.hide()
		host.clear_pointer_input()
		refresh()
	else:
		open_panel("backpack")


func _show_report() -> void:
	_receipt.present(host.run)
	_report_warehouse.visible = host.phase == "SHELTER"
	if is_instance_valid(_home_primary):
		report_box.set_meta(&"return_focus", _home_primary)
	_show_overlay(report_box, "report")


func _open_report_warehouse() -> void:
	_hide_overlay(report_box, "report")
	open_panel("warehouse")


func show_results() -> void:
	if not host.run.get("debrief", "").is_empty():
		_show_report()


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
	var active := not _overlay_stack.is_empty()
	_modal_backdrop.visible = active
	var top: PanelContainer = _overlay_stack.back() if active else null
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
		ExpeditionTheme.resize_text_tree(root, ui_scale)
		panels.apply_scale(ui_scale)
		_layout_field()
		_layout_home_language()
		_layout_pause()
		_build_wheel.layout()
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
	if home.visible and not panels.visible:
		_home_panel_return = get_viewport().gui_get_focus_owner()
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
	var surfaces: Dictionary = {panels.active_panel(): panels, "build": _build_wheel}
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
	return confirm_box.visible or _flight_confirm.visible or commit_overlay.visible or _modal_backdrop.visible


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
	ExpeditionTheme.update_text(feedback, OfficeText.render(_notice_message))
	_feedback_box.visible = not message.is_empty()
	notice_left = 4.0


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
	ExpeditionTheme.update_text(feedback, "")
	_feedback_box.hide()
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
	if home.visible and in_field:
		seed_edit.clear()
	var entering_pause: bool = not pause_box.visible and host.paused_sim and in_field
	home.visible = not in_field
	field.visible = in_field
	pause_box.visible = host.paused_sim and in_field
	_sync_modal_input()
	if not in_field:
		var saved: String = String(host.resume_data.get("phase", ""))
		var retrying: bool = not String(host.pending).is_empty() or saved.ends_with("_COMMIT_PENDING")
		var has_checkpoint := retrying or saved in ["FIELD", "ARRIVAL"]
		var has_result: bool = host.phase == "RESULT"
		var can_prepare: bool = not has_checkpoint and host.run.is_empty() and not host.profile.get("warehouse", {}).is_empty()
		var primary := _resume_button if has_checkpoint else (prepare_button if has_result or can_prepare else _deploy_button)
		var focus_primary := entering_home or _home_primary != primary
		_home_primary = primary
		for entry: Button in [_resume_button, _deploy_button, prepare_button]:
			entry.visible = entry == primary
		if focus_primary:
			_home_relief.queue_redraw()
			_focus_visible.call_deferred(primary)
		_end_button.visible = not retrying and host.phase != "RESULT" and (has_checkpoint or not host.run.is_empty())
		_update_home_text(retrying, has_checkpoint)
		retry_button.visible = host.phase == "RESULT" and host.run.has("seed")
		report_button.visible = not host.run.get("debrief", "").is_empty()
		for child: Node in legacy_row.get_children():
			legacy_row.remove_child(child)
			child.queue_free()
		var choices: Array = host.profile.get("pending_legacy_choices", [])
		_legacy_heading.visible = has_result and not choices.is_empty()
		if _legacy_heading.visible:
			for key: String in choices:
				var choice := _sample_button(legacy_row, "", func(): host.perform("legacy_select", {"stat": key}), &"DeskButton")
				bind_locale_text(choice, &"text", func() -> String:
					return OfficeText.line("传承 ") + OfficeText.line(str(Content.STAT_NAMES.get(key, key))))
	apply_options()
	panels.prepare_backpack()
	if not in_field or host.paused_sim:
		panels.hide()
		_build_wheel.hide()
	if entering_pause:
		_focus_visible.call_deferred(_pause_continue)
	refresh()


func _update_home_text(retrying: bool, has_checkpoint: bool) -> void:
	_resume_button.tooltip_text = OfficeText.line("重试上一次结算写入") if retrying \
		else OfficeText.line("回到最近一次保存的前线")
	var status := OfficeText.line("出击准备")
	if retrying:
		status = OfficeText.line("等待保存")
	elif host.phase == "RESULT":
		status = OfficeText.line("远征结束")
	elif has_checkpoint:
		status = OfficeText.line("前线存档")
	elif host.run.get("debrief", "") != "":
		status = OfficeText.line("返回安全屋")
	ExpeditionTheme.update_text(_home_status_title, status)
	ExpeditionTheme.update_text(home_status, host.shelter_text())


func refresh_locale() -> void:
	if not is_instance_valid(root):
		return
	_refresh_locale_bindings(root)
	_layout_field()
	for picker in _language_pickers:
		_sync_language_picker(picker)
	_home_relief.queue_redraw()
	_refresh_help_text()
	if home.visible:
		var saved: String = String(host.resume_data.get("phase", ""))
		var retrying: bool = not String(host.pending).is_empty() or saved.ends_with("_COMMIT_PENDING")
		_update_home_text(retrying, retrying or saved in ["FIELD", "ARRIVAL"])
	if report_box.visible:
		_receipt.present(host.run)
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
	var tone := TEAL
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
		summary = muster
		if phase in RAID_PHASES and view.has("raid_departed"):
			summary = OfficeText.line("已离营 %d/%d") % [view.raid_departed, view.released]
		var timing := wait.get_slice(" · ", 0)
		if not timing.is_empty():
			summary += (" · " if not summary.is_empty() else "") + timing
	ExpeditionTheme.update_text(_wave_heading, heading)
	if tone != _wave_heading_color:
		_wave_heading_color = tone
		_wave_heading.add_theme_color_override("font_color", tone)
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
	_guide_box.visible = is_guide and not host.paused_sim and not panels.visible and not blocks_world_shortcuts()
	if _guide_box.visible:
		ExpeditionTheme.update_text(_guide_title, title)
		ExpeditionTheme.update_text(_guide_detail, detail)
		_guide_detail.visible = not detail.is_empty()
		_guide_progress.visible = progress >= 0.0
		if _guide_progress.visible:
			_guide_progress.value = clampf(progress, 0.0, 1.0)
	ExpeditionTheme.update_text(_objective_stage, OfficeText.line("第 %d 阶") % int(run.get("tier", 1)))
	ExpeditionTheme.update_text(objective, title)
	objective.visible = not is_guide and not title.is_empty()
	ExpeditionTheme.update_text(_objective_detail, detail)
	_objective_detail.visible = not is_guide and not detail.is_empty()
	_objective_progress.visible = not is_guide and progress >= 0.0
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
	_service_button.visible = near_base and not panels.visible
	_radio_button.visible = near_base and flight == "IDLE"
	_signal_button.visible = not host.paused_sim and host.events.can_signal() and host.landing_distance(host.point(run.player)) <= Evacuation.SIGNAL_RADIUS
	_signal_button.disabled = _signal_button.visible and not host.has_signal_flare()
	_signal_button.tooltip_text = OfficeText.line("需要一枚信号弹") if _signal_button.disabled else host.action_caption(&"signal")
	_abort_button.visible = not host.paused_sim and flight in ["DEFENDING", "BOARDING_WINDOW"]
	_refresh_evacuation(flight, near_base)
	_field_actions.visible = _service_button.visible or _radio_button.visible or _signal_button.visible or _abort_button.visible
	_objective_box.visible = objective.visible or _objective_detail.visible or _field_actions.visible or _event_detail.visible
	var objective_style: StringName = &"AlertSurface" if flight in ["DEFENDING", "BOARDING_WINDOW"] else &"IntranetSurface"
	if _objective_box.theme_type_variation != objective_style:
		_objective_box.theme_type_variation = objective_style
	var landing: Array = state.get("landing", [])
	_map_tracking.visible = not landing.is_empty()
	if _map_tracking.visible:
		ExpeditionTheme.update_text(_map_tracking, OfficeText.line("落点 · %d 格") % ceili(host.landing_distance(host.point(run.player))))


func _refresh_evacuation(flight: String, near_base: bool) -> void:
	var current := int({"IDLE": 0, "CALLED": 1, "ABORTED": 1, "DEFENDING": 2, "BOARDING_WINDOW": 3}.get(flight, -1))
	_flight_steps.visible = current >= 0 and (near_base or flight != "IDLE")
	if _flight_steps.visible:
		for index: int in _flight_status.size():
			var selected := index == current
			var finished := index < current
			_flight_status[index].theme_type_variation = &"FlightCurrent" if selected else (&"FlightDone" if finished else &"FlightStep")
			_flight_labels[index].add_theme_color_override("font_color", ExpeditionTheme.PAPER if selected or finished else DIM)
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
		if control.tooltip_text != tooltip:
			control.tooltip_text = tooltip
		var active := slot == current
		var icon := PhoneCatalog.icon_for(id) if is_phone else ExpeditionTheme.icon(ExpeditionTheme.item_icon(item))
		control.set_weapon(icon, active)
		control.disabled = item.is_empty() or host.paused_sim
		if active:
			var summary := weapon_name if item.is_empty() else "%s   %s" % [weapon_name, ExpeditionTheme.weapon_ammo(item, int(run.tick))]
			ExpeditionTheme.update_text(_ammo, summary)
	var hp := float(run.hp)
	var maximum := float(run.max_hp)
	_life_box.set_health(hp, maximum, OfficeText.line("生命 %s / %s") % [String.num(hp, 1), String.num(maximum, 1)])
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
			words = OfficeText.line("已探索，可尝试投掷 · 落点不可见") if host.world.is_explored(host.selected) else OfficeText.line("先探索，再选择投掷点")
		elif not target.is_empty() and not visible_cell:
			words = OfficeText.line("请选择当前可见的目标")
		elif String(host.mode).begins_with("build_") and not panels.visible:
			var preview: Dictionary = host.build_preview(host.selected)
			words = _build_preview_text(String(host.mode).trim_prefix("build_"), preview)
			if host.construction_active:
				words += "\n" + _construction_hint(false)
		elif host.construction_active:
			if host.mode == "recover":
				var preview: Dictionary = host.recovery_preview(host.selected)
				words = OfficeText.line("左键拆除附近设施") if preview.ok else String(preview.message)
				words += "\n"
			words += _construction_hint(host.mode == "construction")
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
	var rotate_action := &"reload" if host.construction_active else &"rotate_wall"
	var tip := FieldGuide.build_tip(kind, directional, rotate_action)
	if bool(preview.get("ok", false)):
		if kind == "wall" and directional:
			return message
		return message + "\n" + tip
	var title := OfficeSkin.form_name("form.basic") if kind == "tower" else Content.label("building." + kind)
	if kind == "wall" and directional:
		title = OfficeText.line("办公室门")
	if int(preview.cost) > 0:
		title = OfficeText.line("%s · 所需经费 %d") % [title, int(preview.cost)]
	return title + "\n" + message + "\n" + tip


func _construction_hint(ready: bool) -> String:
	var mouse: String = host.action_caption(&"cancel_target")
	if ready:
		return OfficeText.line("建造模式 · 时间暂停  /  %s 打开轮盘  /  %s 拆除  /  %s 返回探索") % [
			mouse, host.action_caption(&"build_recover"), host.action_caption(&"build_tower")]
	return OfficeText.line("建造模式 · %s 取消预览") % mouse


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
	_funds_box.visible = _funds_remaining > 0.0 and not commit_overlay.visible and not _build_wheel.visible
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
