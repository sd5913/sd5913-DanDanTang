extends CanvasLayer

const OfficeText := preload("res://scripts/ui/office_text.gd")

const Atlas := preload("res://scripts/ui/atlas.gd")
const Relief := preload("res://scripts/ui/relief.gd")
const TowerRange := preload("res://scripts/ui/tower_range.gd")
const TowerInspection := preload("res://scripts/ui/tower_inspection.gd")
const Rules := preload("res://scripts/combat/combat_rules.gd")
const Alerts := preload("res://scripts/combat/alerts.gd")
const Content := preload("res://scripts/progression/progression_content.gd")
const Evacuation := preload("res://scripts/core/evacuation.gd")
const ExpeditionTheme := preload("res://scripts/ui/expedition_theme.gd")
const ExpeditionOptions := preload("res://scripts/ui/expedition_options.gd")
const INK := ExpeditionTheme.TEXT
const DIM := ExpeditionTheme.MUTED
const AMBER := ExpeditionTheme.FOCUS
const TEAL := ExpeditionTheme.CONFIRM
const WAVE_SAMPLE_TICKS := 15
const WAVE_PHASES := {
	"gathering": "集结", "marching": "出征", "searching": "搜索",
	"fighting": "交战", "resting": "休整",
}
const CAMP_WARNINGS := {"under_attack": "营地受袭", "defending": "营地防卫"}
const WAVE_ROLES := {
	"soldier": "步兵", "medium": "中型", "heavy": "重型", "ranged": "枪手", "sapper": "工兵",
}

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
var _license_box: PanelContainer
var _license_text: Label
var _modal_backdrop: ColorRect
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
var _wave_heading: Label
var _wave_strength: Label
var _wave_forecast: Label
var _wave_progress: ProgressBar
var _wave_scene_id := 0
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
	root.resized.connect(_layout_field)
	_objective_box.resized.connect(_layout_inventory)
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
	var back := ColorRect.new()
	back.color = ExpeditionTheme.BACKGROUND
	home.add_child(back)
	back.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var art := Relief.new()
	home.add_child(art)
	art.setup(host)
	art.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	art.anchor_left = 0.49
	var banner := area(home, &"IntranetSurface", Vector4(.065, .12, .50, .88), Vector4.ZERO)
	home_box = _scroll_contents(banner, 14)
	var notice := PanelContainer.new()
	notice.theme_type_variation = &"NoticePaper"
	notice.mouse_filter = Control.MOUSE_FILTER_IGNORE
	home_box.add_child(notice)
	var notice_body := group(notice, true, 9)
	var title := label(notice_body, String(ProjectSettings.get_setting("application/config/name")), 50, ExpeditionTheme.NOTICE_INK)
	title.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	home_status = label(notice_body, "", 24, ExpeditionTheme.NOTICE_DETAIL)
	home_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	var seed_row := group(home_box, false, 14)
	label(seed_row, OfficeText.line("地形种子"), 20, DIM)
	seed_edit = LineEdit.new()
	seed_edit.placeholder_text = OfficeText.line("随机")
	seed_edit.custom_minimum_size = Vector2(190, 44)
	seed_row.add_child(seed_edit)
	_deploy_button = button(home_box, OfficeText.line("出击   →"), func(): host.perform("deploy", {"seed": seed_edit.text}), true)
	_resume_button = button(home_box, OfficeText.line("继续存档"), func(): host.perform("resume", {}), true, "save")
	var divider := HSeparator.new()
	divider.theme_type_variation = &"IntranetRule"
	divider.mouse_filter = Control.MOUSE_FILTER_IGNORE
	home_box.add_child(divider)
	var services := flow(home_box)
	for pair in [[OfficeText.line("仓库"), "warehouse", "backpack"], [OfficeText.line("整修"), "maintenance", "repair"], [OfficeText.line("研究"), "shelter_research", "research"],
			[OfficeText.line("收藏"), "collection", "blueprint"], [OfficeText.line("档案"), "archive", "save"]]:
		button(services, pair[0], open_panel.bind(pair[1]), false, pair[2])
	var options := flow(home_box)
	report_button = button(options, OfficeText.line("远征复盘"), _show_report)
	_end_button = button(options, OfficeText.line("结束远征"), ask_abandon)
	button(options, OfficeText.line("行动指南"), _show_help)
	button(options, OfficeText.line("设置"), show_settings)
	retry_button = button(home_box, OfficeText.line("同种子再出击"), func(): host.perform("deploy", {"seed": str(host.run.get("seed", 0))}))
	prepare_button = button(home_box, OfficeText.line("整备新远征"), func(): host.perform("prepare_next", {"seed": seed_edit.text}))
	legacy_row = flow(home_box)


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
	var help := button(objective_meta, OfficeText.line("帮助"), _show_help)
	help.custom_minimum_size.y = 41
	objective = label(objective_group, "", 26)
	objective.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_objective_detail = label(objective_group, "", 22, DIM)
	_objective_detail.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_objective_progress = _progress(objective_group, &"ObjectiveProgress")
	_field_actions = flow(objective_group)
	_service_button = button(_field_actions, OfficeText.line("基地服务"), open_panel.bind("workshop"), false, "research")
	_radio_button = button(_field_actions, OfficeText.line("电台"), func(): host.perform("radio", {}), false, "radio")
	_signal_button = button(_field_actions, OfficeText.line("信号"), func(): host.perform("signal", {}), true)
	_signal_button.tooltip_text = host.action_caption(&"signal")
	_abort_button = button(_field_actions, OfficeText.line("中止航班"), func(): host.perform("abort_flight", {}))

	_map_box = _field_surface(&"HudSurface", Vector4(1, 0, 1, 0))
	var map_group := group(_map_box, true, 4)
	var compass := _icon_label(map_group, "map", OfficeText.line("↑ 北"), DIM)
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
	var gear := group(_equip_box, true, 6)
	_ammo = label(gear, "", ExpeditionTheme.BODY, INK)
	_ammo.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	var slots := group(gear, false, 8)
	for slot: int in [1, 2]:
		var weapon := button(slots, "", _switch_weapon.bind(slot))
		weapon.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		_weapons.append(weapon)
	var bag := button(slots, OfficeText.line("背包"), open_panel.bind("backpack"), false, "backpack")
	bag.tooltip_text = OfficeText.line("打开背包 · ") + host.action_caption(&"backpack")

	_build_box = _field_surface(&"HudSurface", Vector4(1, 1, 1, 1))
	var building := group(_build_box, true, 6)
	_gold = _icon_label(building, "coin", "", AMBER)
	var access := group(building, false, 8)
	_build_button = button(access, OfficeText.line("建造"), _toggle_build_picker, false, "tower")
	_build_button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var pause := button(access, OfficeText.line("暂停"), func(): host.perform("pause", {}))
	pause.tooltip_text = host.action_caption(&"cancel_action")

	_build_picker = _field_surface(&"HudSurface", Vector4(1, 1, 1, 1))
	_build_choices = _scroll_contents(_build_picker, 8)
	_build_scroll = _build_choices.get_parent() as ScrollContainer
	for entry: Array in [["tower", OfficeText.line("基础塔")], ["wall", OfficeText.line("围墙")], ["base", OfficeText.line("基地")]]:
		var kind := String(entry[0])
		var mode := "build_" + kind
		var choice := button(_build_choices, OfficeText.line("%s  %d 金") % [entry[1], Rules.BUILDINGS[kind].cost], _choose_build.bind(mode), false, kind)
		choice.tooltip_text = host.action_caption(StringName(mode))
	button(_build_choices, OfficeText.line("回收"), _choose_build.bind("recover"), false, "reclaim")
	_build_subtitle = label(_build_choices, OfficeText.line("可部署实物"), ExpeditionTheme.SMALL, DIM)
	_build_subtitle.hide()
	_build_items = group(_build_choices, true, 5)
	_build_items.hide()
	_build_picker.hide()

	_inspection_setup()
	_context_box = _field_surface(&"QuietSurface", Vector4(.5, 1, .5, 1))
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
	_wave_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var contents := group(_wave_box, true, 3)
	var source := label(contents, OfficeText.line("管理部门调度"), ExpeditionTheme.SMALL, ExpeditionTheme.DISPATCH_INK)
	_wave_heading = label(contents, "", 26, INK)
	_wave_strength = label(contents, "", 20, INK)
	_wave_forecast = label(contents, "", ExpeditionTheme.SMALL, DIM)
	for line: Label in [source, _wave_heading, _wave_strength, _wave_forecast]:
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
	label(actions, OfficeText.line("远征暂停"), 40)
	button(actions, OfficeText.line("继续"), func(): host.perform("pause", {}), true)
	button(actions, OfficeText.line("保存并返回准备页"), func(): host.perform("save_exit", {}), false, "save")
	button(actions, OfficeText.line("显示与引导"), show_settings)
	button(actions, OfficeText.line("放弃本次远征"), ask_abandon)
	pause_box.hide()
	confirm_box = ConfirmationDialog.new()
	root.add_child(confirm_box)
	confirm_box.dialog_text = OfficeText.line("结束本次远征？未带回的物品与本次研究将丢失。")
	confirm_box.confirmed.connect(func(): host.perform("abandon", {}))
	_modal_backdrop = ColorRect.new()
	_modal_backdrop.color = Color(ExpeditionTheme.BACKGROUND, .62)
	_modal_backdrop.mouse_filter = Control.MOUSE_FILTER_STOP
	root.add_child(_modal_backdrop)
	_modal_backdrop.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_modal_backdrop.hide()
	settings_box = area(root, &"IntranetSurface", Vector4(.28, .11, .72, .89), Vector4.ZERO)
	var settings := _overlay_contents(settings_box, OfficeText.line("设置"), "settings")
	_preferences = ExpeditionOptions.new()
	settings.add_child(_preferences)
	_preferences.setup(self, host)
	report_box = area(root, &"IntranetSurface", Vector4(.22, .12, .78, .88), Vector4.ZERO)
	var report := _overlay_contents(report_box, OfficeText.line("远征复盘"), "report")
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
	var heading := label(header, title, 35)
	heading.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	button(header, OfficeText.line("返回"), _hide_overlay.bind(panel, id))
	panel.hide()
	return _scroll_contents(layout, 14)


func _setup_help() -> void:
	_help_box = area(root, &"HudSurface", Vector4(.22, .09, .78, .91), Vector4.ZERO)
	var contents := _overlay_contents(_help_box, OfficeText.line("行动指南"), "help")
	_help_current = label(contents, "", 23, AMBER)
	_help_current.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	for topic: Dictionary in host.help_topics():
		var card := PanelContainer.new()
		card.theme_type_variation = &"QuietSurface"
		contents.add_child(card)
		var entry := group(card, true, 7)
		label(entry, topic.title, 24, TEAL)
		var detail := label(entry, topic.detail, 22, DIM)
		detail.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		_topic_labels.append(detail)
	button(contents, OfficeText.line("字体许可"), _show_license)
	_license_box = area(root, &"HudSurface", Vector4(.18, .09, .82, .91), Vector4.ZERO)
	var license_contents := _overlay_contents(_license_box, OfficeText.line("Noto Sans SC 字体许可"), "license")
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
	var margin := ExpeditionTheme.SCREEN_MARGIN * ui_scale
	var objective_width := minf(446.0 * ui_scale, screen.x * .38)
	var side_width := minf(218.0 * ui_scale, screen.x * .19)
	var equip_width := minf(514.0 * ui_scale, screen.x * .48)
	var map_width := minf(182.0 * ui_scale, screen.x * .19)
	_top_note_width = minf(490.0 * ui_scale, maxf(180.0, screen.x - 2.0 * (objective_width + margin + 20.0)))
	var bottom_height := 105.0 * ui_scale
	_place(_objective_box, Vector4(margin, margin, margin + objective_width, margin))
	_place(_map_box, Vector4(-margin - map_width, margin, -margin, margin))
	map.custom_minimum_size.y = minf(226.0 * ui_scale, screen.y * .27)
	_place(_life_box, Vector4(margin, -margin - 82.0 * ui_scale, margin + side_width, -margin))
	_place(_equip_box, Vector4(-equip_width * .5, -margin - bottom_height, equip_width * .5, -margin))
	_place(_build_box, Vector4(-margin - side_width, -margin - bottom_height, -margin, -margin))
	var gap := 12.0 * ui_scale
	var left := margin + objective_width + gap
	var right := screen.x - margin - map_width - gap
	var half_screen := screen.x * .5
	var centered_width := 2.0 * minf(half_screen - left, right - half_screen)
	var width := minf(560.0 * ui_scale, maxf(0.0, right - left))
	var center := (left + right) * .5
	if centered_width >= 280.0 * ui_scale:
		width = minf(width, centered_width)
		center = half_screen
	else:
		center = clampf(half_screen, left + width * .5, right - width * .5)
	_place(_wave_box, Vector4(center - half_screen - width * .5, margin, center - half_screen + width * .5, margin))
	_layout_top_alert()
	_layout_field_notes()
	_layout_build_picker()
	_layout_inventory()


func _layout_top_alert() -> void:
	var top := ExpeditionTheme.SCREEN_MARGIN * ui_scale
	if _wave_box.is_visible_in_tree():
		top = _wave_box.get_rect().end.y + 9.0 * ui_scale
	_place(_alert_box, Vector4(-_top_note_width * .5, top, _top_note_width * .5, top))
	_layout_top_feedback()


func _layout_top_feedback() -> void:
	var top := _alert_box.get_rect().position.y + 61.0 * ui_scale
	if _alert_box.is_visible_in_tree():
		top = maxf(top, _alert_box.get_rect().end.y + 8.0 * ui_scale)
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
	_place(_context_box, Vector4(-half_context, -margin - dock - 98.0 * ui_scale, context_right, -margin - dock - 10.0))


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
	host.clear_input()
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
		button(_build_items, Content.label(card.content_id), _place_card.bind(card.id), false, String(card.kind))
	_build_subtitle.visible = not cards.is_empty()
	_build_items.visible = not cards.is_empty()
	_layout_build_picker()


func _place_card(id: String) -> void:
	open_panel("backpack")
	panels.focus_item(id)


func _show_report() -> void:
	report_text.text = host.run.get("debrief", "")
	_show_overlay(report_box, "report")


func _show_help() -> void:
	var topics: Array[Dictionary] = host.help_topics()
	for index: int in mini(topics.size(), _topic_labels.size()):
		ExpeditionTheme.update_text(_topic_labels[index], String(topics[index].detail))
	_help_current.visible = host.phase == "FIELD"
	if _help_current.visible:
		var mission: Dictionary = host.objective_view()
		ExpeditionTheme.update_text(_help_current, "%s\n%s" % [mission.title, mission.detail])
	_show_overlay(_help_box, "help")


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
		root.theme = ExpeditionTheme.build(ui_scale)
		ExpeditionTheme.resize_text_tree(root, ui_scale)
		panels.apply_scale(ui_scale)
		_layout_field()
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
	ExpeditionTheme.update_text(feedback, message)
	_feedback_box.visible = not message.is_empty()
	notice_left = 4.0


func show_delivery(item_id: String) -> void:
	var item: Dictionary = host.run.get("items", {}).get(item_id, {})
	if item.get("location", "") != "ground":
		return
	_range_preview.show_delivery(item_id)
	notify(OfficeText.line("%s已交付到地面 · 靠近按 %s 拾取") % [Content.label(item.content_id), host.action_caption(&"interact")])


func clear_notice() -> void:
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
	match target:
		"EXTRACT_COMMIT_PENDING": commit_label.text = OfficeText.line("正在归档撤离物资…")
		"TRANSIT_COMMIT_PENDING": commit_label.text = OfficeText.line("正在保存北站进度…")
		"ARRIVAL": commit_label.text = OfficeText.line("正在进入下一片矿区…")
		_: commit_label.text = OfficeText.line("正在保存远征结算…")
	commit_overlay.show()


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
		if not retrying:
			_resume_button.tooltip_text = OfficeText.line("回到最近一次保存的前线")
		else:
			_resume_button.tooltip_text = OfficeText.line("重试上一次结算写入")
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
		retry_button.visible = host.phase == "RESULT" and host.run.has("seed")
		report_button.visible = not host.run.get("debrief", "").is_empty()
		prepare_button.visible = host.phase == "RESULT" or (host.phase == "SHELTER" and host.run.is_empty() and host.profile.get("warehouse", {}).size() > 0)
		for child: Node in legacy_row.get_children():
			legacy_row.remove_child(child)
			child.queue_free()
		if host.phase == "RESULT":
			for key: String in host.profile.get("pending_legacy_choices", []):
				button(legacy_row, OfficeText.line("传承 ") + OfficeText.line(str(Content.STAT_NAMES.get(key, key))), func(): host.perform("legacy_select", {"stat": key}))
	apply_options()
	panels.prepare_backpack()
	if not in_field or host.paused_sim:
		panels.hide()
		_build_picker.hide()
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
	var active := maxi(0, int(view.get("active", 0)))
	var heading := OfficeText.line("管理部门已停工")
	var strength := OfficeText.line("在役 %d") % active if not destroyed or active > 0 else ""
	var forecast := ""
	var tone := TEAL
	var required := maxi(0, int(view.get("required", 0)))
	_wave_progress.visible = not destroyed and required > 0
	if destroyed:
		forecast = _wave_destroyed_events()
	else:
		var wave := int(view.get("wave", 0))
		heading = (OfficeText.line("第 %d 轮催工") % wave if wave > 0 else OfficeText.line("催工攻势")) + " · " + OfficeText.line(WAVE_PHASES[phase])
		if CAMP_WARNINGS.has(camp):
			heading += " · " + OfficeText.line(CAMP_WARNINGS[camp])
		tone = ExpeditionTheme.DANGER if camp == "under_attack" else (AMBER if camp == "defending" else INK)
		var garrison := maxi(0, int(view.get("garrison", 0)))
		if required > 0:
			strength += OfficeText.line("  ·  下批驻军 %d/%d") % [garrison, required]
			var progress := clampf(float(garrison) / required, 0.0, 1.0)
			if _wave_progress.value != progress:
				_wave_progress.value = progress
		if phase == "resting":
			var remaining := maxi(0, int(view.get("rest_ticks", 0)))
			strength += OfficeText.line("  ·  剩余 %d 秒") % ceili(float(remaining) / Engine.physics_ticks_per_second)
		var roles: Dictionary = view.get("forecast", {})
		var counts := PackedStringArray()
		for kind: String in WAVE_ROLES:
			var amount := int(roles.get(kind, 0))
			if amount > 0:
				counts.append("%s %d" % [OfficeText.line(WAVE_ROLES[kind]), amount])
		if not counts.is_empty():
			forecast = OfficeText.line("预计  ") + "   ".join(counts)
	ExpeditionTheme.update_text(_wave_heading, heading)
	if tone != _wave_heading_color:
		_wave_heading_color = tone
		_wave_heading.add_theme_color_override("font_color", tone)
	ExpeditionTheme.update_text(_wave_strength, strength)
	ExpeditionTheme.update_text(_wave_forecast, forecast)
	_wave_strength.visible = not strength.is_empty()
	_wave_forecast.visible = not forecast.is_empty()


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
		var weapon_name := Content.label(String(item.content_id)) if not item.is_empty() else OfficeText.line("空槽")
		var title := "%s  %s" % [key, weapon_name] if not key.is_empty() else weapon_name
		if control.text != title:
			control.text = title
			control.icon = ExpeditionTheme.icon(ExpeditionTheme.item_icon(item))
			control.tooltip_text = weapon_name
		control.disabled = item.is_empty() or host.paused_sim
		var style: StringName = &"SelectedButton" if slot == current else &"Button"
		if control.theme_type_variation != style:
			control.theme_type_variation = style
		if slot == current:
			ExpeditionTheme.update_text(_ammo, "%s   %s" % [weapon_name, ExpeditionTheme.weapon_ammo(item, int(run.tick))])
	ExpeditionTheme.update_text(_life, OfficeText.line("生命 %s / %s") % [String.num(float(run.hp), 1), String.num(float(run.max_hp), 1)])
	_life_progress.value = float(run.hp) / maxf(1.0, float(run.max_hp))
	ExpeditionTheme.update_text(_gold, OfficeText.line("金币   %d") % int(run.gold))
	var mode := String(host.mode)
	var build_word := OfficeText.line("建造")
	if mode.begins_with("build_"):
		build_word = {"build_tower": OfficeText.line("建造 · 塔"), "build_wall": OfficeText.line("建造 · 墙"), "build_base": OfficeText.line("建造 · 基地")}.get(mode, OfficeText.line("建造"))
	elif mode == "recover":
		build_word = OfficeText.line("建造 · 回收")
	if _build_button.text != build_word:
		_build_button.text = build_word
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
			words = String(preview.get("message", ""))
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
					if not item.location in ["ground", "container_ground"]:
						continue
					var item_position: Vector3 = host.point(item.position)
					if host.world.cell_at(item_position) == cell and host.world.is_position_visible(item_position):
						words = OfficeText.line("%s · 靠近后按 %s 拾取") % [host.growth.ground_item_info(item, run, host.profile), host.action_caption(&"interact")]
						break
	ExpeditionTheme.update_text(contextual, words)
	_context_box.visible = not words.is_empty()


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
	refresh_clock += delta
	if refresh_clock >= 0.15:
		refresh_clock = 0.0
		refresh()


func _unhandled_key_input(event: InputEvent) -> void:
	if host.phase != "FIELD" and event.is_action_pressed(&"cancel_action") and dismiss():
		host.clear_input()
		get_viewport().set_input_as_handled()
