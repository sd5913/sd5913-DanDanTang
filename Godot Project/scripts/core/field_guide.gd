extends RefCounted

const Controls = preload("res://scripts/core/control_bindings.gd")
const VERSION := 1
const PROFILE_KEY := "field_guide"
const NUDGE_SECONDS := 25.0
const LESSONS := [
	"move", "aim", "mine_hit", "ore", "tower", "wall", "base", "income", "research", "blueprint",
	"refit", "element", "recovered", "backpack", "camp", "radio", "defend", "board", "archive",
]

static func done(profile: Dictionary, lesson: String) -> bool:
	var progress: Variant = profile.get(PROFILE_KEY)
	if not progress is Dictionary or progress.get("version") != VERSION: return false
	var steps: Variant = progress.get("done")
	return steps is Dictionary and steps.has(lesson)


static func record(profile: Dictionary, lesson: String) -> void:
	if lesson not in LESSONS or done(profile, lesson): return
	var progress: Variant = profile.get(PROFILE_KEY)
	if not progress is Dictionary or progress.get("version") != VERSION or not progress.get("done") is Dictionary:
		profile[PROFILE_KEY] = {"version": VERSION, "done": {}}
	profile[PROFILE_KEY].done[lesson] = true


static func view(profile: Dictionary, gold: int, tower_cost: int, base_cost: int) -> Dictionary:
	if profile.get("skip_guide", false): return {}
	if not done(profile, "ore") and not done(profile, "tower") and gold < tower_cost:
		if not done(profile, "move") and not done(profile, "mine_hit"):
			return hint("开路采矿", "%s%s%s%s 移动，%s打碎松土。" % [
				Controls.caption(&"move_up"), Controls.caption(&"move_left"), Controls.caption(&"move_down"),
				Controls.caption(&"move_right"), Controls.caption(&"fire")], -1.0, "move")
		return hint("开路采矿", "打碎松土赚金币。准星下显示还需几发。", float(gold) / tower_cost, "mine")
	if not done(profile, "tower"):
		if gold < tower_cost:
			return hint("筹备第一座塔", "再赚 %d 金就能建塔。继续开采近处松土。" % (tower_cost - gold), float(gold) / tower_cost, "mine")
		return hint("建立第一道防线", "按 %s 建塔。可见空地或土台，%d 金。" % [Controls.caption(&"build_tower"), tower_cost], 1.0, "tower")
	if not done(profile, "base"):
		if gold < base_cost:
			return hint("准备基地", "再赚 %d 金就能建基地。靠塔防守，继续采矿。" % (base_cost - gold), float(gold) / base_cost, "save_for_base")
		return hint("建立基地", "按 %s 花 %d 金建在可见空地。靠近后按 %s 使用基地。" % [
			Controls.caption(&"build_base"), base_cost, Controls.caption(&"interact")], 1.0, "base")
	return {}


static func hint(title: String, detail: String, progress: float = -1.0, id := "") -> Dictionary:
	return {"title": title, "detail": detail, "progress": progress, "id": id}


static func nudge(id: String) -> String:
	match id:
		"move", "mine", "save_for_base": return "贴近棕色松土再开火，瞄准时会显示还需几发。"
		"tower", "base": return "把准星移到亮处。可建时轮廓为青色，无法建造时可读到原因。"
		"wall": return "靠近需要封住的入口，脚边标亮的是当下可建墙的位置。"
		"research": return "打开基地研究页，只有点确认购买才会扣金币。"
		"refit", "element": return "拖到世界中看预览。中途可取消，无法放置时物品会保留。"
	return ""


static func help_topics() -> Array[Dictionary]:
	return [
		{"title": "开路", "detail": "%s%s%s%s 移动 · %s持续开火。不同土层的耐久与预计发数显示在准星下。" % [
			Controls.caption(&"move_up"), Controls.caption(&"move_left"), Controls.caption(&"move_down"),
			Controls.caption(&"move_right"), Controls.caption(&"fire")]},
		{"title": "战斗", "detail": "%s／%s 切换武器，%s 装填冲锋枪。围墙挡近身敌人，友军塔仍可隔墙射击。" % [
			Controls.caption(&"weapon_1"), Controls.caption(&"weapon_2"), Controls.caption(&"reload")]},
		{"title": "布防", "detail": "%s 塔 · %s 墙 · %s 基地。墙与回收须在可见近邻格。" % [
			Controls.caption(&"build_tower"), Controls.caption(&"build_wall"), Controls.caption(&"build_base")]},
		{"title": "研究与图纸", "detail": "靠近完好的基地开启研究。先付费再选择已保留的候选，打开和关闭面板不会刷新候选。"},
		{"title": "背包与卡牌", "detail": "按 %s 打开背包，拖到可见合法目标。松手失败会保留原物，队伍和敌人继续行动。" % Controls.caption(&"backpack")},
		{"title": "元素", "detail": "在合法塔旁用同类模块正交相接。实际生效的组合会在塔面板显示。"},
		{"title": "继续与带回", "detail": "毁营后可走北站继续深入。想把发现和物资带回安全屋，在基地呼叫电台，守点后实际登机。"},
	]

