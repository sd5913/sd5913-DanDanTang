extends RefCounted

# 打击感表现参数表。**不包含任何战斗规则数值。**
#
# 战斗规则（伤害、射速、弹匣、射程、弹丸数）在 combat_rules.gd 的 WEAPONS / FORMS 中，
# 本文件只描述"表现"：震动、后坐、音色分层、视觉权重。
#
# 层级：
#   trauma_*   → 创伤值震动（0..1，平方曲线后成为实际位移比例）
#   recoil_*   → 后坐顶枪（度 / 毫秒）
#   audio_*    → 音效分层增益
#   visual_*   → 视觉权重（相对倍率）
#
# 约束：时长字段全部为整数毫秒，频率为整数 Hz，保证 100Hz 物理步下可稳定复现。

const WEAPONS := {
	"weapon.pistol": {
		"trauma": 0.05, "shake_scale": 0.35,
		"recoil_pitch": 0.45, "recoil_yaw": 0.10, "recoil_recover": 120,
		"recoil_camera_pitch": 0.18,
		"audio_low": 0.90, "audio_high": 0.70, "audio_tail": 0.18,
		"audio_tail_decay": 90, "audio_pitch": 1.00,
		"visual_flash": 1.00, "visual_flash_ticks": 6,
		"visual_tracer": 1.00, "visual_tracer_ticks": 7,
		"visual_tracer_width": 1.00, "visual_color": "ffc97b",
		"visual_sparks": 3, "visual_spark_life": 9, "visual_ring": 0.13,
		# 开火特效层。muzzle 决定闪光的形状语言。
		# "star" 四芒星 / "lance" 狙击长矛 / "cone" 霰弹宽口 / "dot" 紧凑小点
		"muzzle": "star",
		"muzzle_flash_ticks": 6, "muzzle_flash_scale": 1.00,
		"muzzle_bloom": 0.85, "muzzle_bloom_ticks": 3,
		"muzzle_embers": 4, "muzzle_ember_life": 8, "muzzle_ember_scale": 0.72,
		"muzzle_smoke": 0.0, "muzzle_smoke_ticks": 0, "muzzle_smoke_scale": 1.0,
		"muzzle_wisp": 0.0, "muzzle_wisp_ticks": 0,
		"muzzle_ring_scale": 0.85, "muzzle_ring_ticks": 7,
		"muzzle_tint": "ffd9a0", "muzzle_core": "fff6e2",
	},
	"weapon.smg": {
		"trauma": 0.05, "shake_scale": 0.30,
		"recoil_pitch": 0.22, "recoil_yaw": 0.06, "recoil_recover": 90,
		"recoil_camera_pitch": 0.09,
		"audio_low": 0.72, "audio_high": 0.62, "audio_tail": 0.12,
		"audio_tail_decay": 55, "audio_pitch": 1.12,
		"visual_flash": 0.66, "visual_flash_ticks": 4,
		"visual_tracer": 0.61, "visual_tracer_ticks": 5,
		"visual_tracer_width": 0.61, "visual_color": "fff4c9",
		"visual_sparks": 2, "visual_spark_life": 6, "visual_ring": 0.0,
		# SMG 每 100ms 一发。烟与余烟都关掉，否则会糊住画面。
		"muzzle": "dot",
		"muzzle_flash_ticks": 4, "muzzle_flash_scale": 0.62,
		"muzzle_bloom": 0.42, "muzzle_bloom_ticks": 2,
		"muzzle_embers": 2, "muzzle_ember_life": 5, "muzzle_ember_scale": 0.45,
		"muzzle_smoke": 0.0, "muzzle_smoke_ticks": 0, "muzzle_smoke_scale": 1.0,
		"muzzle_wisp": 0.0, "muzzle_wisp_ticks": 0,
		"muzzle_ring_scale": 0.0, "muzzle_ring_ticks": 0,
		"muzzle_tint": "ffeec4", "muzzle_core": "ffffff",
	},
	"weapon.shotgun": {
		"trauma": 0.14, "shake_scale": 0.75,
		"recoil_pitch": 1.60, "recoil_yaw": 0.35, "recoil_recover": 240,
		"recoil_camera_pitch": 0.65,
		"audio_low": 1.20, "audio_high": 0.85, "audio_tail": 0.34,
		"audio_tail_decay": 220, "audio_pitch": 0.86,
		"visual_flash": 1.12, "visual_flash_ticks": 5,
		"visual_tracer": 0.87, "visual_tracer_ticks": 6,
		"visual_tracer_width": 0.87, "visual_color": "ffcc96",
		"visual_sparks": 6, "visual_spark_life": 13, "visual_ring": 0.18,
		# 霰弹：宽口焰 + 大量药烟 + 明显余烟。
		"muzzle": "cone",
		"muzzle_flash_ticks": 6, "muzzle_flash_scale": 1.20,
		"muzzle_bloom": 0.95, "muzzle_bloom_ticks": 3,
		"muzzle_embers": 8, "muzzle_ember_life": 11, "muzzle_ember_scale": 0.95,
		"muzzle_smoke": 1.0, "muzzle_smoke_ticks": 13, "muzzle_smoke_scale": 0.95,
		"muzzle_wisp": 1.0, "muzzle_wisp_ticks": 20,
		"muzzle_ring_scale": 1.05, "muzzle_ring_ticks": 9,
		"muzzle_tint": "ffcf94", "muzzle_core": "fff2d6",
	},
	"weapon.sniper_rifle": {
		"trauma": 0.22, "shake_scale": 1.00,
		"recoil_pitch": 2.40, "recoil_yaw": 0.45, "recoil_recover": 380,
		"recoil_camera_pitch": 1.05,
		"audio_low": 1.35, "audio_high": 0.55, "audio_tail": 0.52,
		"audio_tail_decay": 340, "audio_pitch": 0.78,
		"visual_flash": 0.90, "visual_flash_ticks": 6,
		"visual_tracer": 0.84, "visual_tracer_ticks": 10,
		"visual_tracer_width": 0.84, "visual_color": "d8edff",
		"visual_sparks": 4, "visual_spark_life": 10, "visual_ring": 0.22,
		# 狙击：细长喷焰 + 强药烟 + 长余烟。视觉上"这一发很重"。
		"muzzle": "lance",
		"muzzle_flash_ticks": 8, "muzzle_flash_scale": 1.05,
		"muzzle_bloom": 1.0, "muzzle_bloom_ticks": 4,
		"muzzle_embers": 6, "muzzle_ember_life": 14, "muzzle_ember_scale": 0.88,
		"muzzle_smoke": 1.0, "muzzle_smoke_ticks": 20, "muzzle_smoke_scale": 1.75,
		"muzzle_wisp": 1.0, "muzzle_wisp_ticks": 30,
		"muzzle_ring_scale": 1.15, "muzzle_ring_ticks": 10,
		"muzzle_tint": "e8f4ff", "muzzle_core": "ffffff",
	},
	"weapon.machine_gun": {
		"trauma": 0.05, "shake_scale": 0.28,
		"recoil_pitch": 0.16, "recoil_yaw": 0.05, "recoil_recover": 80,
		"recoil_camera_pitch": 0.07,
		"audio_low": 0.80, "audio_high": 0.68, "audio_tail": 0.14,
		"audio_tail_decay": 50, "audio_pitch": 0.96,
		"visual_flash": 0.76, "visual_flash_ticks": 4,
		"visual_tracer": 0.74, "visual_tracer_ticks": 5,
		"visual_tracer_width": 0.74, "visual_color": "f6d694",
		"visual_sparks": 2, "visual_spark_life": 6, "visual_ring": 0.0,
		# 机枪每 80ms 一发 —— 最克制的开火表现。
		"muzzle": "dot",
		"muzzle_flash_ticks": 4, "muzzle_flash_scale": 0.70,
		"muzzle_bloom": 0.50, "muzzle_bloom_ticks": 2,
		"muzzle_embers": 3, "muzzle_ember_life": 5, "muzzle_ember_scale": 0.50,
		"muzzle_smoke": 0.0, "muzzle_smoke_ticks": 0, "muzzle_smoke_scale": 1.0,
		"muzzle_wisp": 0.0, "muzzle_wisp_ticks": 0,
		"muzzle_ring_scale": 0.0, "muzzle_ring_ticks": 0,
		"muzzle_tint": "ffe2a4", "muzzle_core": "fffaf0",
	},
}

# 防御塔形态的表现参数。塔没有"顶枪"（不是手持武器），只有出口闪光与炮口后坐。
const TOWERS := {
	"form.basic": {"trauma": 0.03, "recoil": 0.020, "recoil_recover": 120,
		"spark": "paper", "ring": 0.12, "color": "f2ead2"},
	"form.shotgun": {"trauma": 0.07, "recoil": 0.026, "recoil_recover": 140,
		"spark": "water", "ring": 0.14, "color": "a8d8ea"},
	"form.extractor": {"trauma": 0.03, "recoil": 0.014, "recoil_recover": 100,
		"spark": "coffee", "ring": 0.0, "color": "8a5a3c"},
	"form.lookout": {"trauma": 0.03, "recoil": 0.012, "recoil_recover": 100,
		"spark": "glass", "ring": 0.0, "color": "cfe6ef"},
	"form.gatling": {"trauma": 0.07, "recoil": 0.022, "recoil_recover": 110,
		"spark": "gear", "ring": 0.12, "color": "e8b06a"},
	"form.sniper": {"trauma": 0.10, "recoil": 0.030, "recoil_recover": 180,
		"spark": "prism", "ring": 0.16, "color": "c9b6f0"},
}

# 建筑物受击的表现参数。按材质区分崩解方式与音色。
#
# kind      → 碎片形状语言（对应 structure_fx.spall_mesh）
# chips     → 崩落碎片数
# sparks    → 迸出的火星数（0 表示该材质不迸火星）
# dust      → 扬起的粉尘数
# glint     → 受击瞬间的高光强度（0..1）
# scorch    → 是否留下弹着烧痕
# groan     → 是否叠加结构低鸣音
# tint      → 主色
const STRUCTURE_FEEL := {
	"wall": {"kind": "wood", "chips": 7, "sparks": 0, "dust": 3, "glint": 0.55,
		"scorch": true, "groan": true, "tint": "c9a06a", "sound": "structure_wood"},
	"base": {"kind": "cloth", "chips": 6, "sparks": 0, "dust": 2, "glint": 0.42,
		"scorch": false, "groan": true, "tint": "d8d2c0", "sound": "structure_cloth"},
	"tower": {"kind": "device", "chips": 5, "sparks": 5, "dust": 2, "glint": 0.78,
		"scorch": true, "groan": true, "tint": "b6c1c5", "sound": "structure_device"},
	"form.basic": {"kind": "paper", "chips": 6, "sparks": 1, "dust": 2, "glint": 0.62,
		"scorch": false, "groan": false, "tint": "f4efdc", "sound": "tower_paper"},
	"form.shotgun": {"kind": "water", "chips": 6, "sparks": 0, "dust": 2, "glint": 0.60,
		"scorch": false, "groan": false, "tint": "9fd4e8", "sound": "tower_water"},
	"form.extractor": {"kind": "coffee", "chips": 5, "sparks": 0, "dust": 1, "glint": 0.48,
		"scorch": false, "groan": false, "tint": "6f4429", "sound": "tower_coffee"},
	"form.lookout": {"kind": "glass", "chips": 7, "sparks": 2, "dust": 1, "glint": 0.88,
		"scorch": false, "groan": false, "tint": "d6ecf4", "sound": "tower_glass"},
	"form.gatling": {"kind": "gear", "chips": 6, "sparks": 6, "dust": 2, "glint": 0.82,
		"scorch": true, "groan": true, "tint": "e8b06a", "sound": "tower_gear"},
	"form.sniper": {"kind": "prism", "chips": 6, "sparks": 3, "dust": 1, "glint": 0.92,
		"scorch": false, "groan": false, "tint": "c9b6f0", "sound": "tower_prism"},
}

# 命中伤害分档阈值。
const TIER_LIGHT := 8.0
const TIER_CRITICAL := 25.0

# 创伤值：不同事件类别的基础量。
const TRAUMA := {
	"weapon_light": 0.05,
	"weapon_medium": 0.14,
	"weapon_heavy": 0.22,
	"tower_light": 0.03,
	"tower_medium": 0.07,
	"tower_heavy": 0.10,
	"enemy_light": 0.00,
	"enemy_heavy": 0.10,
	"enemy_critical": 0.22,
	"structure": 0.14,
	"explosion": 0.30,
}


## 伤害分档。lethal 为致命一击时优先返回 kill。
static func tier(amount: float, lethal: bool) -> String:
	if lethal:
		return "kill"
	if amount >= TIER_CRITICAL:
		return "critical"
	if amount >= TIER_LIGHT:
		return "heavy"
	return "light"


static func enemy_audio(actual_damage: float, kind: String) -> String:
	if kind == "heavy":
		return "body_hit_armor"
	return "body_hit_light" if tier(actual_damage, false) == "light" else "body_hit_heavy"


static func weapon(id: String) -> Dictionary:
	return WEAPONS.get(id, WEAPONS["weapon.pistol"])


static func tower(form: String) -> Dictionary:
	return TOWERS.get(form, TOWERS["form.basic"])


## 建筑物受击的表现参数。
##
## key 是建筑 kind（wall/base/tower）或塔的 form（form.xxx）。
static func structure(key: String) -> Dictionary:
	return STRUCTURE_FEEL.get(key, STRUCTURE_FEEL["wall"])


## 玩家武器的创伤值。未知武器按最轻的手枪处理。
static func weapon_trauma(id: String) -> float:
	return float(weapon(id).get("trauma", 0.05))


## 防御塔的创伤值。
static func tower_trauma(form: String) -> float:
	return float(tower(form).get("trauma", 0.03))


## 命中事件对应的创伤值。
static func impact_trauma(tier_name: String) -> float:
	match tier_name:
		"light": return float(TRAUMA["enemy_light"])
		"heavy": return float(TRAUMA["enemy_heavy"])
		"critical": return float(TRAUMA["enemy_critical"])
		"kill": return float(TRAUMA["enemy_critical"])
	return 0.0
