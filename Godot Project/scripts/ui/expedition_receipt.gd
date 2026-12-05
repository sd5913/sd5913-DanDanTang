extends VBoxContainer

const OfficeText := preload("res://scripts/ui/office_text.gd")
const Content := preload("res://scripts/progression/progression_content.gd")
const UI := preload("res://scripts/ui/expedition_theme.gd")
const DEFEAT_SOURCES := {"soldier": "步兵", "heavy": "重装兵", "ranged": "远程兵", "medic": "支援兵",
	"boss": "攻城巨兽", "demon": "天魔", "pioneer": "破土先锋"}

var hud: CanvasLayer


static func item_counts(items: Array, keep_card_type := false) -> Dictionary:
	var counts := {}
	for item: Dictionary in items:
		var id := String(item.get("content_id", ""))
		if id == "building.tower":
			id = String(item.get("state", {}).get("form", "form.basic"))
		if not id.is_empty():
			if keep_card_type and item.get("kind") == "blueprint":
				id = "blueprint/" + id
			elif keep_card_type and item.get("location") == "deployed":
				id = "deployed/" + id
			counts[id] = int(counts.get(id, 0)) + 1
	return counts


static func capture(state: Dictionary, outcome: String, manifest: Dictionary, receipt: Dictionary, warehouse_size: int) -> Dictionary:
	var earned := 0
	var spent := 0
	for key: String in state.get("ledger", {}):
		var amount := int(state.ledger[key])
		if key.begins_with("gain.") or key.begins_with("income."):
			earned += amount
		else:
			spent += amount
	return {
		"outcome": outcome, "tier": int(state.tier), "seed": int(state.seed),
		"map_seed": int(state.get("map_seed", state.seed)), "tick": int(state.tick),
		"gold": int(state.gold), "earned": earned, "spent": spent,
		"defeat_source": String(state.get("last_damage_source", "")),
		"completed_expedition": outcome == "evacuated" and int(state.tier) == 3 and bool(state.get("camp_destroyed", false)),
		"breach_tick": int(state.get("first_breach_tick", -1)),
		"losses": state.get("structure_losses", {}).duplicate(),
		"forms": state.get("turret_forms_used", {}).keys(),
		"carried": item_counts(manifest.carried, true), "left": item_counts(manifest.left, true),
		"archived": receipt.get("new_knowledge", {}).duplicate(),
		"returned": receipt.get("returned", []).size(), "left_count": int(receipt.get("left_count", 0)),
		"stored": receipt.get("stored", []).size(), "staged": receipt.get("staged", []).size(),
		"warehouse_size": warehouse_size,
	}


static func duration(ticks: int) -> String:
	var total := floori(float(ticks) / Engine.physics_ticks_per_second)
	return "%02d:%02d" % [floori(float(total) / 60.0), total % 60]


static func defeat_reason(source: String) -> String:
	return OfficeText.line("被 %s 击倒") % OfficeText.line(String(DEFEAT_SOURCES.get(source, "敌方单位")))


static func manifest_line(counts: Dictionary, archived := false) -> String:
	var items := PackedStringArray()
	for key: String in counts:
		var id := key.trim_prefix("blueprint/").trim_prefix("deployed/")
		var item_name := Content.label(id)
		if key.begins_with("blueprint/") or (archived and Content.FORMS.has(id)):
			item_name = OfficeText.line("%s 蓝图") % item_name
		elif key.begins_with("deployed/"):
			if id == "building.base":
				item_name = OfficeText.line("摸鱼据点")
			elif id == "building.wall":
				item_name = OfficeText.line("防御桌")
			item_name = OfficeText.line("%s（已部署）") % item_name
		items.append("%s ×%d" % [item_name, int(counts[key])])
	return OfficeText.line("、").join(items) if not items.is_empty() else OfficeText.line("无")


func present(run: Dictionary) -> void:
	for child: Node in get_children():
		remove_child(child)
		child.queue_free()
	var data: Variant = run.get("debrief_data")
	if not data is Dictionary or not data.get("outcome") in ["evacuated", "abandoned", "defeated"]:
		_copy(self, OfficeText.history(String(run.get("debrief", "")), Content.legacy_element_label), 22, UI.PAPER_INK)
		return
	var evacuated: bool = data.outcome == "evacuated"
	var headline := "安全撤离" if evacuated else ("主动结束远征" if data.outcome == "abandoned" else "远征阵亡")
	_copy(self, OfficeText.line(headline), 44, UI.PAPER_BLUE if evacuated else UI.PAPER_RED)
	var subtitle := OfficeText.line("第 %d 阶 · 远征种子 %d") % [int(data.tier), int(data.seed)]
	if int(data.map_seed) != int(data.seed):
		subtitle += "  ·  " + OfficeText.line("地图种子 %d") % int(data.map_seed)
	_copy(self, subtitle, 21, UI.PAPER_MUTED)
	if data.get("completed_expedition", false):
		_copy(self, OfficeText.line("第三阶远征已完成。"), 20, UI.PAPER_INK)
	if data.outcome == "defeated":
		_copy(self, defeat_reason(String(data.get("defeat_source", ""))), 20, UI.PAPER_INK)
	var highlights: HFlowContainer = hud.flow(self)
	_metric(highlights, "远征用时", duration(int(data.tick)))
	_metric(highlights, "办公余额", str(int(data.gold)))
	if evacuated:
		_metric(highlights, "本次带回", str(int(data.returned)))
		_metric(highlights, "留在前线", str(int(data.left_count)))
	else:
		var lost := 0
		for amount: Variant in data.carried.values():
			lost += int(amount)
		_metric(highlights, "遗失物资", str(lost))
		_metric(highlights, "仓库保留", str(int(data.warehouse_size)))

	if evacuated:
		_section("本次带回", manifest_line(data.carried))
		_copy(self, OfficeText.line("入库 %d 件 · 待整理 %d 件") % [int(data.stored), int(data.staged)], 19, UI.PAPER_MUTED)
		_section("新归档知识", manifest_line(data.archived, true))
		_section("留在前线", manifest_line(data.left))
	else:
		_section("遗失的随身物资", manifest_line(data.carried))
		_copy(self, OfficeText.line("此前归档的知识与留在安全屋的库存可在整备时使用。"), 19, UI.PAPER_MUTED)
	var damage := {}
	for kind: String in data.losses:
		damage["building." + kind] = int(data.losses[kind])
	var forms := PackedStringArray()
	for form: String in data.forms:
		forms.append(Content.label(form))
	var breach := int(data.breach_tick)
	var details := PackedStringArray([
		OfficeText.line("总收入 %d 金   ·   总支出 %d 金") % [int(data.earned), int(data.spent)],
		OfficeText.line("首次破墙 %s") % (duration(breach) if breach >= 0 else OfficeText.line("未发生")),
		OfficeText.line("阵地损失   ") + manifest_line(damage),
		OfficeText.line("实战塔型   ") + (OfficeText.line("、").join(forms) if not forms.is_empty() else OfficeText.line("无")),
	])
	_section("战局统计", "\n".join(details))


func _metric(parent: Control, source: String, value: String) -> void:
	var tile: PanelContainer = hud.area(parent, &"DeskStatus", Vector4.ZERO, Vector4.ZERO)
	tile.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var column: VBoxContainer = hud.group(tile, true, 2)
	_copy(column, OfficeText.line(source), 18, UI.PAPER_MUTED)
	_copy(column, value, 29, UI.PAPER_INK)


func _section(source: String, body: String) -> void:
	_copy(self, OfficeText.line(source), 22, UI.PAPER_BLUE)
	_copy(self, body, 20, UI.PAPER_INK)


func _copy(parent: Control, words: String, points: int, tint: Color) -> void:
	var line: Label = hud.label(parent, words, points, tint)
	line.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
