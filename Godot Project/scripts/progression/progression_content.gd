extends RefCounted

const Phone := preload("res://scripts/ui/office_phone_catalog.gd")

const OfficeText := preload("res://scripts/ui/office_text.gd")
const WeaponRules := preload("res://scripts/combat/combat_rules.gd")

const RESEARCH_ALGORITHM := "lcg32-numerical-recipes-v1"
const RESEARCH_SALT := 0x52325f52
const RESEARCH_WINDOW := 5
const KNOWLEDGE_REQUIRED := 4
const REDUNDANT_BLUEPRINT_GOLD := 2
const STARTING_HP := 5.0
const TRIAL_AMMO := int(WeaponRules.WEAPONS["weapon.smg"]["reserve"])
const AMMO_PACK_ROUNDS := int(WeaponRules.WEAPONS["weapon.smg"]["ammo_pack"])
const PISTOL_MAGAZINE := int(WeaponRules.WEAPONS["weapon.pistol"]["magazine"])
const SMG_MAGAZINE := int(WeaponRules.WEAPONS["weapon.smg"]["magazine"])
const SHELTER_HEAL_COST := 5
const SHELTER_HEAL_FRACTION := 0.25
const REPAIR_FRACTION := 0.5
const LEGACY_STATS := ["mining", "movement", "health", "wall"]
# The browser importer still recognizes only these historical smartphone IDs.
const WEAPON_PARTS := ["blueprint.smg.i", "blueprint.smg.ii", "blueprint.smg.iii"]
const WEAPON_RESEARCH := {
	"weapon.smg": {"id": "research.device.smg.unlimited_reserve", "parts": WEAPON_PARTS},
	"weapon.shotgun": {"id": "research.device.shotgun.unlimited_reserve",
		"parts": ["blueprint.shotgun.i", "blueprint.shotgun.ii", "blueprint.shotgun.iii"]},
	"weapon.sniper_rifle": {"id": "research.device.sniper_rifle.unlimited_reserve",
		"parts": ["blueprint.sniper_rifle.i", "blueprint.sniper_rifle.ii", "blueprint.sniper_rifle.iii"]},
	"weapon.machine_gun": {"id": "research.device.machine_gun.unlimited_reserve",
		"parts": ["blueprint.machine_gun.i", "blueprint.machine_gun.ii", "blueprint.machine_gun.iii"]},
}
# Supplemental rewards are appended after existing weapon/supply rewards.
# All entries are guaranteed at their site until that component is archived.
const DEVICE_PART_SITES := {
	"field.supplies.south": ["blueprint.shotgun.i"],
	"field.armory.smg.ii": ["blueprint.shotgun.ii"],
	"red.armory": ["blueprint.shotgun.iii", "blueprint.machine_gun.i"],
	"field.supplies.mid": ["blueprint.sniper_rifle.i"],
	"field.armory.smg.iii": ["blueprint.sniper_rifle.ii"],
	"red.vault": ["blueprint.sniper_rifle.iii", "blueprint.machine_gun.ii"],
	"red.siege": ["blueprint.machine_gun.iii"],
}
const COMPONENT_MARKS := ["Ⅰ", "Ⅱ", "Ⅲ"]
const ELEMENTS_ENABLED := false
const ELEMENTS := ["element.gold", "element.wood", "element.water", "element.fire", "element.earth"]
const FORMS := {
	"form.shotgun": {"requirements": {"attack": 3}, "price": 10, "effect": "近距离群体爆发"},
	"form.extractor": {"requirements": {"speed": 3}, "price": 10, "effect": "从目标有限提取金币"},
	"form.lookout": {"requirements": {"range": 3}, "price": 10, "effect": "侦察与恐慌 · 持续 10 秒 / 冷却 30 秒"},
	"form.gatling": {"requirements": {"attack": 5, "speed": 5}, "price": 10, "effect": "近距离连续压制"},
	"form.sniper": {"requirements": {"attack": 5, "range": 5}, "price": 20, "effect": "远距离优先攻击危险敌人"},
}
const ELEMENT_PRICE := 15
const ELEMENT_PACK_COUNT := 4
const EXTRACTOR_YIELD_PER_LEVEL := 0.25
const BUILDING_COSTS := {
	"wall": WeaponRules.BUILDINGS["wall"]["cost"],
	"tower": WeaponRules.BUILDINGS["tower"]["cost"],
	"base": WeaponRules.BUILDINGS["base"]["cost"],
}
const CONSUMABLES := {"item.signal": 5, "item.repair": 5, "item.explosive": 8}
const POOLS := {
	"tower": ["research.tower.attack", "research.tower.speed", "research.tower.range", "research.tower.wall"],
	"player": ["research.player.vision", "research.player.mining", "research.player.movement", "research.player.health",
		"research.player.reload", "research.player.capacity"],
	"economy": ["research.economy.mining", "research.economy.kills", "research.economy.production", "research.economy.extraction"],
}
const RESEARCH := {
	"research.tower.attack": {"stat": "attack", "cap": 10, "direction": "firepower", "effect": "提高塔的攻击伤害"},
	"research.tower.speed": {"stat": "speed", "cap": 10, "direction": "firepower", "effect": "缩短塔的攻击间隔"},
	"research.tower.range": {"stat": "range", "cap": 10, "direction": "coverage", "effect": "扩大塔的锁定范围"},
	"research.tower.wall": {"stat": "wall", "cap": 5, "direction": "fortify", "effect": "围墙最大耐久 +10，保留已受损伤"},
	"research.player.vision": {"stat": "vision", "cap": 3, "direction": "survey", "effect": "扩大可见范围"},
	"research.player.mining": {"stat": "mining", "cap": 3, "direction": "survey", "effect": "每次有效对土命中 +1 伤害"},
	"research.player.movement": {"stat": "movement", "cap": 3, "direction": "mobility", "effect": "移动速度 +10% 基础值"},
	"research.player.health": {"stat": "health", "cap": 3, "direction": "survival", "effect": "最大生命和当前生命 +2"},
	"research.player.reload": {"stat": "reload", "cap": 5, "direction": "firepower", "effect": "装填时间缩短 5%"},
	"research.player.capacity": {"stat": "", "cap": 0, "direction": "cargo", "effect": "实体扩容格 ×1"},
	"research.economy.mining": {"stat": "mining_reward", "cap": 3, "direction": "mining", "effect": "采空土格金币 +1"},
	"research.economy.kills": {"stat": "kill_reward", "cap": 3, "direction": "combat", "effect": "玩家和炮塔的有效击杀金币 +1"},
	"research.economy.production": {"stat": "production", "cap": 3, "direction": "industry", "effect": "缩短基地生产周期"},
	"research.economy.extraction": {"stat": "extraction", "cap": 3, "direction": "extraction", "effect": "提高捞钱塔的提取效率"},
}
const STAT_NAMES := {
	"attack": "塔攻击", "speed": "塔攻速", "range": "塔射程", "wall": "围墙耐久",
	"vision": "视野", "mining": "采掘伤害", "movement": "移动速度", "health": "生命",
	"reload": "快速装填", "mining_reward": "开采收益", "kill_reward": "击杀收益",
	"production": "基地生产", "extraction": "提取效率",
}
const LABELS := {
	"weapon.pistol": "手枪", "weapon.smg": "冲锋枪",
	"weapon.shotgun": "霰弹枪", "weapon.sniper_rifle": "狙击枪", "weapon.machine_gun": "机关枪",
	"blueprint.smg.i": "冲锋枪组件 I", "blueprint.smg.ii": "冲锋枪组件 II", "blueprint.smg.iii": "冲锋枪组件 III",
	"form.basic": "基础塔", "form.shotgun": "霰弹塔", "form.extractor": "捞钱塔",
	"form.lookout": "瞭望塔", "form.gatling": "加特林塔", "form.sniper": "狙击塔",
	"element.gold": "金", "element.wood": "木", "element.water": "水", "element.fire": "火", "element.earth": "土",
	"module.gold": "金模块", "module.wood": "木模块", "module.water": "水模块", "module.fire": "火模块",
	"module.earth": "土模块", "building.tower": "塔卡", "building.wall": "墙卡", "building.base": "基地卡",
	"item.signal": "信号弹", "item.explosive": "炸药", "item.repair": "修墙卡", "item.capacity": "扩容格",
	"item.smg_ammo": "冲锋枪备弹", "item.shotgun_ammo": "霰弹枪备弹",
	"item.sniper_rifle_ammo": "狙击枪备弹", "item.machine_gun_ammo": "机关枪备弹",
	"item.title.warden": "称号 · 破阵者",
}
const POOL_NAMES := {"tower": "防御", "player": "个人", "economy": "经济"}


static func content_available(content_id: String) -> bool:
	return ELEMENTS_ENABLED or not (content_id in ELEMENTS \
		or (content_id.begins_with("module.") and "element." + content_id.trim_prefix("module.") in ELEMENTS))


static func item_available(item: Dictionary) -> bool:
	return not item.is_empty() and content_available(String(item.get("content_id", "")))


static func site_available(site: Dictionary) -> bool:
	if ELEMENTS_ENABLED or site.get("kind") not in ["element", "modules"]:
		return true
	for reward: String in site.get("reward_ids", []):
		if content_available(reward):
			return true
	return false

static func legacy_element_label(text: String) -> bool:
	if ELEMENTS_ENABLED:
		return false
	if text == "Gold":
		return true
	for id: String in ELEMENTS:
		var key: String = LABELS[id]
		var module_key: String = LABELS["module." + id.get_slice(".", 1)]
		for candidate: String in [key, module_key]:
			if text in [candidate, OfficeText.in_locale(candidate, "en"), OfficeText.in_locale(candidate, "zh_CN")]:
				return true
	return false

static func label(content_id: String) -> String:
	if Phone.has(content_id):
		return Phone.name_for(content_id)
	var part_weapon := weapon_for_part(content_id)
	if not part_weapon.is_empty() and not LABELS.has(content_id):
		return OfficeText.line("%s组件 %s") % [Phone.name_for(part_weapon), COMPONENT_MARKS[WEAPON_RESEARCH[part_weapon].parts.find(content_id)]]
	if RESEARCH.has(content_id):
		return OfficeText.line(String(STAT_NAMES.get(RESEARCH[content_id].stat, OfficeText.line("扩容"))))
	return OfficeText.line(String(LABELS.get(content_id, content_id)))


static func kind_for(content_id: String) -> String:
	if FORMS.has(content_id):
		return "blueprint"
	if content_id in ELEMENTS:
		return "element"
	if not weapon_for_part(content_id).is_empty():
		return "weapon_part"
	if not LABELS.has(content_id):
		return ""
	if content_id.begins_with("weapon."):
		return "weapon"
	if content_id.begins_with("module."):
		return "module"
	if content_id.begins_with("item.") and content_id.ends_with("_ammo"):
		return "ammo"
	if content_id == "item.title.warden":
		return "title"
	return content_id.get_slice(".", 1) if content_id.begins_with("item.") or content_id.begins_with("building.") else ""


static func weapon_parts(weapon_id: String) -> Array[String]:
	var parts: Array[String] = []
	parts.assign(WEAPON_RESEARCH.get(weapon_id, {}).get("parts", []))
	return parts


static func weapon_for_part(part_id: String) -> String:
	if part_id.begins_with("blueprint."):
		for weapon_id: String in WEAPON_RESEARCH:
			if part_id in WEAPON_RESEARCH[weapon_id].parts:
				return weapon_id
	return ""


static func part_archived(profile: Dictionary, part_id: String) -> bool:
	return not profile.get("knowledge", {}).get(part_id, {}).is_empty()


static func component_rewards_for_site(site_id: String) -> Array:
	return DEVICE_PART_SITES.get(site_id, [])


static func reward_rarity(content_id: String, danger: int) -> int:
	if kind_for(content_id) in ["blueprint", "element", "weapon_part"]:
		if danger >= 4:
			return 3
		if danger >= 2:
			return 2
	return 1


static func module_effect(element: String, shape: String) -> String:
	match element:
		"gold": return OfficeText.line("有限穿透") if shape == "line" else OfficeText.line("命中后范围伤害")
		"fire": return OfficeText.line("命中施加灼烧") if shape == "line" else OfficeText.line("周围灼烧场")
		"water": return OfficeText.line("命中施加减速") if shape == "line" else OfficeText.line("周围减速场")
		"wood": return OfficeText.line("连线治疗")
		"earth": return OfficeText.line("附近采掘支援")
	return ""


static func next_random(state: int) -> int:
	return (1664525 * state + 1013904223) & 0xffffffff
