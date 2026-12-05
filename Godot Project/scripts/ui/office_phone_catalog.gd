extends RefCounted
## Localized field equipment presentation. Weapon and save IDs are owned by the combat rules.

const OfficeText := preload("res://scripts/ui/office_text.gd")
const IDS: Array[String] = [
	"weapon.pistol",
	"weapon.smg",
	"weapon.shotgun",
	"weapon.sniper_rifle",
	"weapon.machine_gun",
]

const DEVICES := {
	"weapon.pistol": {
		"name": "诺基亚板砖",
		"role": "稳定单发",
		"description": "基层员工最后的尊严。不用补话费，有话一句一句说。",
		"icon": preload("res://assets/office_devices/nokia_brick.svg"),
		"model": preload("res://assets/office_devices/nokia_brick.glb"),
	},
	"weapon.smg": {
		"name": "智能手机",
		"role": "快速连发",
		"description": "群聊已静音。话可以快说，想插嘴的先排队。",
		"icon": preload("res://assets/office_devices/smartphone.svg"),
		"model": preload("res://assets/office_devices/smartphone.glb"),
	},
	"weapon.shotgun": {
		"name": "办公室座机",
		"role": "近距群攻",
		"description": "会议免提已打开。坐在近处的每个人都有机会听清。",
		"icon": preload("res://assets/office_devices/office_desk_phone.svg"),
		"model": preload("res://assets/office_devices/office_desk_phone.glb"),
	},
	"weapon.sniper_rifle": {
		"name": "果系商务机",
		"role": "远程精确",
		"description": "审美很高端，批评很精准，报价同样直击部门经费。",
		"icon": preload("res://assets/office_devices/orchard_pro.svg"),
		"model": preload("res://assets/office_devices/orchard_pro.glb"),
	},
	"weapon.machine_gun": {
		"name": "安卓旗舰终端",
		"role": "持续压制",
		"description": "消息还在刷屏。可以长时间压制，补话费时请耐心等候。",
		"icon": preload("res://assets/office_devices/droid_flagship.svg"),
		"model": preload("res://assets/office_devices/droid_flagship.glb"),
	},
}

const COMPONENT_ICONS := {
	"blueprint.smg.i": preload("res://assets/office_devices/part_smartphone_i.svg"),
	"blueprint.smg.ii": preload("res://assets/office_devices/part_smartphone_ii.svg"),
	"blueprint.smg.iii": preload("res://assets/office_devices/part_smartphone_iii.svg"),
	"blueprint.shotgun.i": preload("res://assets/office_devices/part_office_desk_phone_i.svg"),
	"blueprint.shotgun.ii": preload("res://assets/office_devices/part_office_desk_phone_ii.svg"),
	"blueprint.shotgun.iii": preload("res://assets/office_devices/part_office_desk_phone_iii.svg"),
	"blueprint.sniper_rifle.i": preload("res://assets/office_devices/part_orchard_pro_i.svg"),
	"blueprint.sniper_rifle.ii": preload("res://assets/office_devices/part_orchard_pro_ii.svg"),
	"blueprint.sniper_rifle.iii": preload("res://assets/office_devices/part_orchard_pro_iii.svg"),
	"blueprint.machine_gun.i": preload("res://assets/office_devices/part_droid_flagship_i.svg"),
	"blueprint.machine_gun.ii": preload("res://assets/office_devices/part_droid_flagship_ii.svg"),
	"blueprint.machine_gun.iii": preload("res://assets/office_devices/part_droid_flagship_iii.svg"),
}

const CHATTER_SYMBOLS: Array[String] = ["!", "?", "@", "#", "%", "&", "*", "()", "_", "+", "=", "~", "."]
const CHATTER_COLORS: Array[Color] = [
	Color("#ffe6a0"), Color("#f5aeb1"), Color("#a2e7ed"), Color("#c4e4a1"),
	Color("#d1c3f5"), Color("#ffc5a1"), Color("#f6dfec"),
]
const CHATTER_INK := Color("#1b253b")


static func has(id: String) -> bool:
	return DEVICES.has(id)


static func name_for(id: String) -> String:
	return _localized(id, "name")


static func role_for(id: String) -> String:
	return _localized(id, "role")


static func description_for(id: String) -> String:
	return _localized(id, "description")


static func icon_for(id: String) -> Texture2D:
	return DEVICES.get(id, {}).get("icon") as Texture2D


static func component_icon_for(id: String) -> Texture2D:
	return COMPONENT_ICONS.get(id) as Texture2D


static func model_for(id: String) -> PackedScene:
	return DEVICES.get(id, {}).get("model") as PackedScene


static func chatter_symbol(visual_roll: int) -> String:
	return CHATTER_SYMBOLS[posmod(visual_roll, CHATTER_SYMBOLS.size())]


static func chatter_color(visual_roll: int) -> Color:
	return CHATTER_COLORS[posmod(visual_roll, CHATTER_COLORS.size())]


static func _localized(id: String, field: String) -> String:
	var key := String(DEVICES.get(id, {}).get(field, ""))
	return OfficeText.line(key) if not key.is_empty() else ""
