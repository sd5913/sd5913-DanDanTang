extends VBoxContainer

const OfficeText := preload("res://scripts/ui/office_text.gd")

const Rules = preload("res://scripts/combat/combat_rules.gd")
const Content = preload("res://scripts/progression/progression_content.gd")
const OfficeSkin := preload("res://scripts/combat/office_structure_skin.gd")

var title: Label
var description: Label
var values: Array[Label] = []
var elements: Label
var terrain: Label
var final_values: Label


func setup(hud) -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	title = hud.label(self, "", 21, hud.TEAL)
	description = hud.label(self, "", 17)
	description.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	var grid := GridContainer.new()
	grid.columns = 4
	grid.mouse_filter = Control.MOUSE_FILTER_IGNORE
	grid.add_theme_constant_override("h_separation", 23)
	add_child(grid)
	for heading: String in ["来源", "伤害", "射程 / 格", "间隔 / 秒"]:
		hud.locale_label(grid, heading, 17, hud.DIM)
	for row: String in ["基础", "研究", "塔型"]:
		hud.locale_label(grid, row, 18)
		for col: int in 3:
			var value: Label = hud.label(grid, "", 18)
			value.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
			values.append(value)
	if Content.ELEMENTS_ENABLED:
		elements = hud.label(self, "", 17)
		elements.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	terrain = hud.label(self, "", 17)
	final_values = hud.label(self, "", 18, hud.TEAL)


func show_tower(tower: Dictionary) -> void:
	var base: Dictionary = Rules.FORMS["form.basic"]
	var stats: Dictionary = tower.stats
	title.text = OfficeSkin.form_name(tower.form)
	description.text = OfficeSkin.building_description("tower", tower.form)
	var basic := Vector3(base.damage, base.range, base.cooldown)
	var model := Vector3(stats.base_damage, stats.base_range, stats.base_cooldown)
	var final := Vector3(stats.damage, stats.range, stats.cooldown)
	var rows := [basic, final - model, model - basic]
	for row: int in rows.size():
		var vector: Vector3 = rows[row]
		for col: int in 3:
			var number := float(vector[col]) * (0.01 if col == 2 else 1.0)
			var prefix := "+" if row > 0 and number > 0 else ""
			values[row * 3 + col].text = prefix + String.num(number, 3)
	if Content.ELEMENTS_ENABLED:
		var effects: Array[String] = []
		for element: String in Rules.ELEMENTS:
			if tower.groups.has(element):
				effects.append(element_description(element, tower.groups[element], tower.form))
		elements.text = OfficeText.line("元素    ") + (OfficeText.line("无有效组合") if effects.is_empty() else OfficeText.line("、").join(effects))
	var support := OfficeText.line("土台") if tower.support == "soil" else OfficeText.line("空地")
	terrain.text = OfficeText.line("地貌    %s · %s · 当前高地护甲 %s") % [support, OfficeText.line("高地") if tower.highland else OfficeText.line("平地"), String.num(tower.active_high_hp, 2)]
	final_values.text = OfficeText.line("最终    伤害 %s    射程 %s 格    间隔 %s 秒") % [String.num(final.x, 3), String.num(final.y, 3), String.num(final.z * .01, 3)]


func element_description(element: String, shape: String, form: String) -> String:
	match element:
		"gold":
			if shape == "line": return OfficeText.line("金直线 · 穿透至多 %d 个目标") % Rules.GOLD_PIERCE_TARGETS
			var radius: float = Rules.SHOTGUN_GOLD_COVERAGE if form == "form.shotgun" else Rules.GOLD_RADIUS
			return OfficeText.line("金方阵 · 溅射半径 %s 格") % String.num(radius, 2)
	var shape_name := OfficeText.line("直线") if shape == "line" else (OfficeText.line("方阵") if shape == "square" else OfficeText.line("连通"))
	return "%s%s · %s" % [Content.label("element." + element), shape_name, Content.module_effect(element, shape)]
