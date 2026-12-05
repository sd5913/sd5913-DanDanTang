extends RefCounted

const Content := preload("res://scripts/progression/progression_content.gd")

const OfficeText := preload("res://scripts/ui/office_text.gd")

const Controls = preload("res://scripts/core/control_bindings.gd")
const VERSION := 1
const PROFILE_KEY := "field_guide"
const NUDGE_SECONDS := 25.0
const BASE_GRANT_NOTE := "所有摸鱼据点共享一份部门拨款，增建据点不会提高产出。"
const LESSONS := [
	"move", "aim", "mine_hit", "ore", "tower", "wall", "base", "income", "research", "blueprint",
	"refit", "element", "recovered", "backpack", "camp", "radio", "defend", "board", "archive", "first_wave",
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
	var need_tower := not done(profile, "tower")
	var need_base := not done(profile, "base")
	if need_tower and need_base and not done(profile, "mine_hit") and (not done(profile, "move") or not done(profile, "aim")):
		return hint(OfficeText.line("移动与瞄准"),
			OfficeText.line("用 %s/%s/%s/%s 移动，鼠标瞄准。按住 %s 拆家具，回收部门经费。") % [
				Controls.caption(&"move_up"), Controls.caption(&"move_left"), Controls.caption(&"move_down"),
				Controls.caption(&"move_right"), Controls.caption(&"fire")], -1.0, "move")
	if need_tower and need_base and gold >= maxi(tower_cost, base_cost):
		if gold >= tower_cost + base_cost:
			return hint(OfficeText.line("用开局经费布防"),
				OfficeText.line("现有经费足够先建一个据点和一台打印机。%s 预览据点（%d 经费），%s 预览打印机塔（%d 经费）。") % [
					Controls.caption(&"build_base"), base_cost, Controls.caption(&"build_tower"), tower_cost], -1.0, "build")
		return hint(OfficeText.line("选择布防起点"),
			OfficeText.line("%s 预览打印机塔（%d 经费），掩护入口。%s 预览摸鱼据点（%d 经费），开启拨款。") % [
				Controls.caption(&"build_tower"), tower_cost, Controls.caption(&"build_base"), base_cost], -1.0, "build")
	if need_base and gold >= base_cost:
		return hint(OfficeText.line("设立摸鱼据点"),
			OfficeText.line("按 %s 在可见空地建造，花费 %d 预算。靠近后按 %s 打开工坊。") % [
				Controls.caption(&"build_base"), base_cost, Controls.caption(&"interact")], -1.0, "base")
	if need_tower and gold >= tower_cost:
		return hint(OfficeText.line("架设打印机塔"),
			OfficeText.line("按 %s 预览，在窄口旁点选可建位置。花费 %d 预算。") % [Controls.caption(&"build_tower"), tower_cost],
			-1.0, "tower")
	if need_tower or need_base:
		var cost := tower_cost if need_tower else base_cost
		var title := "筹备打印机塔" if need_tower else "筹备摸鱼据点"
		return hint(OfficeText.line(title),
			OfficeText.line("还差 %d 预算。继续回收附近的家具。") % (cost - gold),
			clampf(float(gold) / maxi(1, cost), 0.0, 1.0), "mine")
	return {}


static func first_wave_hint(directional_doors: bool) -> Dictionary:
	var detail := OfficeText.line("靠打印机塔守住窄口。躲开近战前摇，别让敌人绕到据点旁。")
	if directional_doors:
		detail = OfficeText.line("用打印机塔掩护窄口。预览办公室门时按 %s，让标线横断敌人的来路。") % Controls.caption(&"rotate_wall")
	return hint(OfficeText.line("抵御第一轮催工攻势"), detail, -1.0, "first_wave")


static func research_hint(price: int) -> Dictionary:
	return hint(OfficeText.line("研究强化"),
		OfficeText.line("在摸鱼据点旁按 %s 打开工坊，选设备研究。最低费用 %d 经费，付费后选一项。") % [
			Controls.caption(&"interact"), price], -1.0, "research")


static func exploration_hint() -> Dictionary:
	return hint(OfficeText.line("寻找武器与蓝图"),
		OfficeText.line("探索办公室补给点。靠近可见的物资或蓝图，按 %s 拾取。") % Controls.caption(&"interact"),
		-1.0, "explore")


static func extraction_hint() -> Dictionary:
	return hint(OfficeText.line("准备下班撤离"),
		OfficeText.line("在完好的摸鱼据点旁使用电台，制造并拾取信号弹。到标记位置后再点火。"),
		-1.0, "radio")


static func build_tip(kind: String, directional_doors: bool) -> String:
	match kind:
		"tower":
			return OfficeText.line("放在可见空地或合适桌面，让打印机覆盖窄口。")
		"base":
			return OfficeText.line("选可见的平坦空地。靠近据点可研究和制造。")
		"wall":
			if directional_doors:
				return OfficeText.line("选身边的可达空地。按 %s 旋转，让标线横断来路。") % Controls.caption(&"rotate_wall")
			return OfficeText.line("靠近窄口，把防御桌摆在可达空地。")
	return ""


static func hint(title: String, detail: String, progress: float = -1.0, id := "") -> Dictionary:
	return {"title": title, "detail": detail, "progress": progress, "id": id}


static func nudge(id: String, directional_doors: bool = false) -> String:
	match id:
		"move": return OfficeText.line("沿可见空地接近家具，先从近处开路。")
		"mine", "save_for_base": return OfficeText.line("从近处可拆家具开始。准星显示还需几发。")
		"build", "tower", "base": return OfficeText.line("把准星移到可见格。预览会标出是否可建。")
		"wall":
			if directional_doors:
				return OfficeText.line("靠近窄口放置办公室门。先旋转，再让标线横断来路。")
			return OfficeText.line("贴近窄口。预览会标出身边可放防御桌的位置。")
		"research": return OfficeText.line("从摸鱼据点打开设备研究。已付费的候选会保留。")
		"refit", "element": return OfficeText.line("拖到世界中看预览。中途可取消，无法放置时物品会保留。")
	return ""


static func help_topics(directional_doors: bool = false) -> Array[Dictionary]:
	var build_detail := OfficeText.line("打印机塔 %s，防御桌 %s，摸鱼据点 %s。选身边可见格堵窄口或回收设施。") % [
		Controls.caption(&"build_tower"), Controls.caption(&"build_wall"), Controls.caption(&"build_base")]
	if directional_doors:
		build_detail = OfficeText.line("打印机塔 %s，办公室门 %s，摸鱼据点 %s。门预览时按 %s 旋转，让标线横断来路。") % [
			Controls.caption(&"build_tower"), Controls.caption(&"build_wall"), Controls.caption(&"build_base"), Controls.caption(&"rotate_wall")]
	var topics: Array[Dictionary] = [
		{"title": OfficeText.line("家具回收"),
			"detail": OfficeText.line("用 %s/%s/%s/%s 移动，按住 %s 拆家具赚取办公预算。准星显示所需发数。") % [
			Controls.caption(&"move_up"), Controls.caption(&"move_left"), Controls.caption(&"move_down"),
			Controls.caption(&"move_right"), Controls.caption(&"fire")]},
		{"title": OfficeText.line("战斗"), "detail": OfficeText.line("%s／%s 切换已装备武器，%s 装填当前武器。补给点和武器库可找到新武器与备弹。") % [
			Controls.caption(&"weapon_1"), Controls.caption(&"weapon_2"), Controls.caption(&"reload")]},
		{"title": OfficeText.line("布防"),
			"detail": build_detail + "\n" + OfficeText.line(BASE_GRANT_NOTE)},
		{"title": OfficeText.line("设备研究与蓝图"),
			"detail": OfficeText.line("靠近可见图纸按 %s 拾取。在摸鱼据点的设备研究页付费后选一项，候选会保留。") %
				Controls.caption(&"interact")},
		{"title": OfficeText.line("背包与卡牌"), "detail": OfficeText.line("按 %s 打开背包，拖到可见合法目标。松手失败会保留原物，队伍和敌人继续行动。") % Controls.caption(&"backpack")},
		{"title": OfficeText.line("深入与下班撤离"),
			"detail": OfficeText.line("摧毁管理部门总部后可走北站。想带回图纸和物资，到摸鱼据点用电台，点信号弹、守点并登机。")},
	]
	if Content.ELEMENTS_ENABLED:
		topics.insert(topics.size() - 1,
			{"title": OfficeText.line("元素"), "detail": OfficeText.line("在合法塔旁用同类模块正交相接。实际生效的组合会在塔面板显示。")})
	return topics

