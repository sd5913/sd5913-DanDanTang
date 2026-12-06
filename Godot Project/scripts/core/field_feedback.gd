extends Node3D

const Art := preload("res://scripts/core/art.gd")
const Phone := preload("res://scripts/ui/office_phone_catalog.gd")
const ShotFeel := preload("res://scripts/combat/shot_feel.gd")
const VOICE_COUNT := 4
const FIRST_AMBIENT_VOICE := 1
const Content := preload("res://scripts/progression/progression_content.gd")
const OfficeSkin := preload("res://scripts/combat/office_structure_skin.gd")

const WEAPON_SHOTS := {
	"weapon.pistol": "pistol_shot",
	"weapon.smg": "smg_shot",
	"weapon.shotgun": "shotgun_shot",
	"weapon.sniper_rifle": "sniper_rifle_shot",
	"weapon.machine_gun": "machine_gun_shot",
}
# 防御塔的开火音效。塔不能占用 weapon_voice，那是玩家的前景声道。
const TOWER_SHOTS := {
	"form.basic": "tower_basic",
	"form.shotgun": "tower_shotgun",
	"form.gatling": "tower_gatling",
	"form.sniper": "tower_sniper",
}
const SOUND_MIX_RATE := 22050
const PICKUP_WARM_COUNT := 12
const PICKUP_POOL_SIZE := 48
const SOUND_SPACING := {"hurt": 9, "pistol_shot": 1, "smg_shot": 1, "soil": 10, "soil_break": 10,
	"wall": 16, "breach": 10, "rock": 12, "ground": 12, "body_hit": 8, "kill": 15,
	"shotgun_shot": 1, "sniper_rifle_shot": 1, "machine_gun_shot": 1,
	# 塔音效按形态独立限流，避免多塔同屏时刷屏。
	"tower_basic": 12, "tower_shotgun": 8, "tower_gatling": 6, "tower_sniper": 10,
	# 敌人受击按分档使用不同音色，各自独立限流。
	"body_hit_light": 4, "body_hit_heavy": 6, "body_hit_armor": 10,
	# 结构体受击按材质区分。
	"structure_wood": 8, "structure_cloth": 8, "structure_device": 8,
	"structure_groan": 14,
	"tower_paper": 8, "tower_water": 8, "tower_coffee": 8,
	"tower_glass": 10, "tower_gear": 8, "tower_prism": 10}
const SOUND_LEVEL := {"hurt": -11.0, "pistol_shot": -14.0, "smg_shot": -16.0, "soil": -20.0, "soil_break": -14.0,
	"wall": -17.0, "breach": -13.0, "rock": -20.0, "ground": -23.0, "body_hit": -20.0,
	"kill": -16.0, "pickup": -16.0, "build": -17.0,
	"shotgun_shot": -13.0, "sniper_rifle_shot": -14.0, "machine_gun_shot": -17.0,
	# 塔音效比玩家枪声低 6dB：塔是背景，玩家枪声是前景。
	"tower_basic": -20.0, "tower_shotgun": -19.0, "tower_gatling": -22.0, "tower_sniper": -20.0,
	"body_hit_light": -21.0, "body_hit_heavy": -18.0, "body_hit_armor": -17.0,
	"structure_wood": -19.0, "structure_cloth": -19.0, "structure_device": -19.0,
	"structure_groan": -17.0,
	"tower_paper": -20.0, "tower_water": -20.0, "tower_coffee": -20.0,
	"tower_glass": -19.0, "tower_gear": -20.0, "tower_prism": -20.0}
const IMPACT_LEVEL := {"soil": -14.0, "soil_break": -10.0, "rock": -15.0, "wall": -15.0,
	"camp": -14.0, "body_hit": -14.0, "kill": -10.0, "ground": -23.0,
	"body_hit_light": -16.0, "body_hit_heavy": -12.0, "body_hit_armor": -12.0,
	"structure_wood": -15.0, "structure_cloth": -15.0, "structure_device": -15.0,
	"structure_groan": -13.0,
	"tower_paper": -15.0, "tower_water": -15.0, "tower_coffee": -15.0,
	"tower_glass": -15.0, "tower_gear": -15.0, "tower_prism": -15.0}
# 顶枪维持满顶的时间占比（0..1）。
#
# 开火后的前 25% 保持抬枪不动 —— 那是"顶住了"的那一下。
# 剩下的 75% 用 smoothstep 落回原位。
const RECOIL_HOLD_SHARE := 0.25
const SMG_IMPACT_SPACING := 18
const SMG_IMPACT_ATTENUATION := 6.0
const SMG_BODY_HIT_ATTENUATION := 2.0

var host: Node
var markers: Dictionary = {}
var marker_pool: Array[MeshInstance3D] = []
var marker_meshes: Dictionary = {}
var mini_office_props: Dictionary = {}
var pickup_halo: Mesh
var pickup_halo_material: StandardMaterial3D
var pickup_time := 0.0
var pickup_accumulator := 0.0
var scout_badge_mesh: Mesh
var scout_badge_material: StandardMaterial3D
var sounds: Dictionary = {}
const OfficeAmbience := preload("res://scripts/world/office_ambience.gd")

var _office_ambience: OfficeAmbience
var voices: Array[AudioStreamPlayer] = []
var weapon_voice: AudioStreamPlayer
var sound_ready_at: Dictionary = {}
var next_voice := FIRST_AMBIENT_VOICE
var smg_impact_ready_at := 0
var priority_impact_playing := false
var sfx_gain := 1.0
var marker_visibility := -1
var pulsing_device := ""
var pulse_remaining := 0.0
var pulse_duration := 0.0
var device_kick := Vector2.ZERO
# 顶枪（开火上抬）的当前状态。
#
# 峰值来自 shot_feel.gd，回位过程是"前 25% 维持满顶、剩余 75% smoothstep 回正"，
# 这样才有"顶住了"的那一下，而不是刚开火就软下去。
var recoil_kick_pitch := 0.0
var recoil_kick_yaw := 0.0
var recoil_kick_max_pitch := 0.0
var recoil_kick_max_yaw := 0.0
var recoil_remaining := 0.0
var recoil_duration := 0.0
var recoil_travel := 0.0
var recoil_travel_max := 0.0


static func make_tone(hz: float, length: float, fall: float, grain: float, noise_seed := 271) -> AudioStreamWAV:
	var samples := int(SOUND_MIX_RATE * length)
	var bytes := PackedByteArray()
	bytes.resize(samples * 2)
	var signal_phase := 0.0
	var noise := noise_seed
	var filtered_noise := 0.0
	for index in samples:
		var elapsed := float(index) / samples
		noise = (noise * 1664525 + 1013904223) & 0xffffffff
		filtered_noise = lerpf(filtered_noise, float(noise) / 2147483648.0 - 1.0, 0.58)
		signal_phase += TAU * hz * (1.0 - fall * elapsed) / SOUND_MIX_RATE
		var wave := (sin(signal_phase) * 0.82 + sin(signal_phase * 2.0) * 0.16) * (1.0 - grain)
		wave += filtered_noise * grain
		var envelope := minf(1.0, float(index) / 32.0) * pow(1.0 - elapsed, 3.0)
		bytes.encode_s16(index * 2, roundi(wave * envelope * 17000.0))
	return pcm_stream(bytes)


static func pcm_stream(bytes: PackedByteArray) -> AudioStreamWAV:
	var stream := AudioStreamWAV.new()
	stream.format = AudioStreamWAV.FORMAT_16_BITS
	stream.mix_rate = SOUND_MIX_RATE
	stream.data = bytes
	return stream


static func mix_impact(layers: Array) -> AudioStreamWAV:
	var samples := PackedFloat32Array()
	# Layers specify a source, an onset in seconds, and a linear gain.
	for layer: Array in layers:
		var source: AudioStreamWAV = layer[0]
		var offset := roundi(float(layer[1]) * SOUND_MIX_RATE)
		var gain: float = layer[2]
		var data := source.data
		var count := data.size() >> 1
		if samples.size() < offset + count:
			samples.resize(offset + count)
		for index in count:
			samples[offset + index] += data.decode_s16(index * 2) * gain
	var bytes := PackedByteArray()
	bytes.resize(samples.size() * 2)
	for index in samples.size():
		bytes.encode_s16(index * 2, clampi(roundi(samples[index]), -32768, 32767))
	return pcm_stream(bytes)


static func make_syllable(pitch: float, duration: float, bend: float) -> AudioStreamWAV:
	var count := roundi(SOUND_MIX_RATE * duration)
	var bytes := PackedByteArray()
	bytes.resize(count * 2)
	var phase := 0.0
	for index in count:
		var progress := float(index) / count
		phase += TAU * pitch * (1.0 + bend * progress) / SOUND_MIX_RATE
		var vowel := sin(phase) * 0.61 + sin(phase * 2.0) * 0.24 + sin(phase * 4.0) * 0.10
		var elapsed := float(index) / SOUND_MIX_RATE
		var onset := smoothstep(0.0, 0.004, elapsed)
		var envelope := onset * (1.0 - smoothstep(0.47, 1.0, progress))
		bytes.encode_s16(index * 2, roundi(23000.0 * vowel * envelope))
	return pcm_stream(bytes)


static func shape_chatter(clip: AudioStreamWAV) -> void:
	var bytes := clip.data
	for index in bytes.size() >> 1:
		var elapsed := float(index) / SOUND_MIX_RATE
		# Keep the distinct onset and tail, leaving the middle for coincident contact sounds.
		var contact_window := smoothstep(0.006, 0.012, elapsed) * (1.0 - smoothstep(0.050, 0.082, elapsed))
		var sample := float(bytes.decode_s16(index * 2))
		bytes.encode_s16(index * 2, roundi(sample * lerpf(1.0, 0.15, contact_window)))
	clip.data = bytes


static func sound_bank() -> Dictionary:
	var confirm := make_tone(560.0, 0.077, -0.19, 0.14)
	var dirt := make_tone(145.0, 0.084, 0.52, 0.49)
	var grit := make_tone(580.0, 0.045, 0.71, 0.94, 731)
	var crack := make_tone(880.0, 0.026, 0.58, 0.73, 197)
	var rubble := make_tone(112.0, 0.149, 0.44, 0.82, 431)
	var chip := make_tone(1270.0, 0.039, 0.66, 0.88, 613)
	var rock_ring := make_tone(1715.0, 0.058, 0.36, 0.28, 809)
	var wall_ring := make_tone(925.0, 0.069, 0.44, 0.32, 503)
	var camp_ring := make_tone(555.0, 0.104, 0.26, 0.26, 1229)
	var body := make_tone(205.0, 0.089, 0.39, 0.36, 887)
	var body_snap := make_tone(1130.0, 0.023, 0.39, 0.84, 953)
	var body_weight := make_tone(182.0, 0.035, 0.39, 0.32, 787)
	var body_thump := make_tone(470.0, 0.060, 0.46, 0.51, 853)
	var kill_first := make_tone(495.0, 0.071, -0.10, 0.10, 769)
	var kill_second := make_tone(660.0, 0.103, -0.05, 0.11, 641)
	# 敌人受击分档音色：轻击短促，暴击厚重，装甲带金属泛音。
	var hit_light_low := make_tone(200.0, 0.050, 0.52, 0.42, 1301)
	var hit_light_high := make_tone(900.0, 0.018, 0.44, 0.76, 1459)
	var hit_heavy_low := make_tone(150.0, 0.100, 0.38, 0.44, 1511)
	var hit_heavy_high := make_tone(1250.0, 0.024, 0.52, 0.72, 1613)
	var hit_heavy_tail := make_tone(400.0, 0.120, -0.62, 0.20, 1697)
	var armor_metal := make_tone(420.0, 0.090, 0.26, 0.30, 1741)
	var armor_low := make_tone(130.0, 0.075, 0.40, 0.46, 1823)
	var armor_bright := make_tone(1800.0, 0.040, 0.34, 0.52, 1879)
	# 结构体受击音色：木质 / 布料 / 装置。
	var wood_crack := make_tone(360.0, 0.058, 0.52, 0.60, 2011)
	var wood_body := make_tone(168.0, 0.072, 0.46, 0.44, 2063)
	var cloth_thud := make_tone(120.0, 0.082, 0.44, 0.72, 2113)
	var cloth_ring := make_tone(520.0, 0.038, 0.50, 0.42, 2161)
	var device_clank := make_tone(700.0, 0.056, 0.44, 0.46, 2213)
	var device_low := make_tone(210.0, 0.066, 0.48, 0.38, 2267)
	# 结构低鸣：建筑被撼动的沉闷共振。频率很低、衰减很慢。
	var groan_core := make_tone(78.0, 0.34, 0.22, 0.20, 3121)
	var groan_overtone := make_tone(157.0, 0.26, 0.28, 0.14, 3167)
	var groan_creak := make_tone(640.0, 0.14, 0.46, 0.30, 3211)
	# 塔受击音色：纸 / 水 / 咖啡 / 玻璃 / 齿轮 / 棱镜。
	var paper_tear := make_tone(2400.0, 0.085, 0.56, 0.86, 2311)
	var paper_body := make_tone(520.0, 0.050, 0.52, 0.52, 2357)
	var water_burst := make_tone(3200.0, 0.090, 0.60, 0.90, 2411)
	var water_body := make_tone(300.0, 0.062, 0.54, 0.62, 2467)
	var coffee_pour := make_tone(150.0, 0.078, 0.40, 0.74, 2521)
	var coffee_ceramic := make_tone(1650.0, 0.044, 0.50, 0.44, 2579)
	var glass_crack := make_tone(2900.0, 0.062, 0.52, 0.72, 2633)
	var glass_buzz := make_tone(4600.0, 0.038, 0.40, 0.40, 2687)
	var gear_clank := make_tone(240.0, 0.066, 0.48, 0.52, 2741)
	var gear_bright := make_tone(1800.0, 0.048, 0.46, 0.48, 2797)
	var prism_shatter := make_tone(3400.0, 0.070, 0.54, 0.60, 2851)
	var prism_hum := make_tone(1200.0, 0.090, -0.30, 0.18, 2909)
	# 崩落尾巴：碎片落地/滑落的细碎声。
	#
	# 没有这一层，受击音听起来像"敲了一下"，而不是"打碎了"。
	# 撞击音是瞬时的，尾巴说明后果还在继续。
	var debris_wood := make_tone(760.0, 0.130, 0.66, 0.82, 3907)
	var debris_soft := make_tone(300.0, 0.110, 0.62, 0.74, 3943)
	var debris_metal := make_tone(1950.0, 0.110, 0.64, 0.80, 3979)
	var debris_glass := make_tone(4200.0, 0.090, 0.62, 0.72, 4013)
	var debris_grain := make_tone(1250.0, 0.100, 0.68, 0.86, 4051)
	# 结构崩塌：木头/金属断裂 + 低频坍塌 + 碎屑落地。
	var collapse_break := make_tone(520.0, 0.140, 0.58, 0.78, 4087)
	var collapse_fall := make_tone(88.0, 0.400, 0.24, 0.42, 4133)
	var collapse_rubble := make_tone(210.0, 0.320, 0.36, 0.76, 4177)
	var collapse_debris := make_tone(1650.0, 0.180, 0.66, 0.82, 4219)
	# 塔开火音色：送纸 / 水压 / 齿轮连射 / 光束贯穿。
	var tower_paper_feed := make_tone(180.0, 0.080, 0.44, 0.40, 2953)
	var tower_paper_shot := make_tone(2400.0, 0.160, 0.58, 0.84, 3001)
	var tower_water_press := make_tone(150.0, 0.120, 0.44, 0.56, 3049)
	var tower_water_jet := make_tone(3200.0, 0.180, 0.62, 0.88, 3109)
	var tower_gear_burst := make_tone(200.0, 0.060, 0.44, 0.50, 3167)
	var tower_gear_tick := make_tone(1800.0, 0.090, 0.54, 0.52, 3221)
	var tower_beam_low := make_tone(90.0, 0.200, 0.30, 0.26, 3283)
	var tower_beam_high := make_tone(5200.0, 0.050, 0.50, 0.44, 3337)
	var tower_beam_hum := make_tone(1400.0, 0.250, -0.24, 0.16, 3391)
	var bank := {
		"hurt": make_tone(178.0, 0.12, 0.47, 0.32),
		"pistol_shot": make_syllable(214.0, 0.105, 0.24),
		"smg_shot": make_syllable(352.0, 0.062, -0.20),
		"shotgun_shot": mix_impact([[make_syllable(163.0, 0.149, -0.25), 0.0, 0.96],
			[make_syllable(294.0, 0.105, 0.21), 0.022, 0.55]]),
		"sniper_rifle_shot": mix_impact([[make_syllable(542.0, 0.048, -0.10), 0.0, 0.68],
			[make_syllable(206.0, 0.161, -0.21), 0.027, 0.89]]),
		"machine_gun_shot": mix_impact([[make_syllable(286.0, 0.045, -0.13), 0.0, 0.89],
			[make_syllable(192.0, 0.036, -0.16), 0.026, 0.55]]),
		"soil": make_tone(322.0, 0.091, 0.53, 0.74),
		"soil_break": make_tone(152.0, 0.21, 0.32, 0.83),
		"wall": make_tone(440.0, 0.097, 0.43, 0.31),
		"breach": mix_impact([[collapse_break, 0.0, 0.92], [collapse_fall, 0.008, 1.0],
			[collapse_rubble, 0.030, 0.84], [collapse_debris, 0.060, 0.52]]),
		"rock": make_tone(653.0, 0.084, 0.56, 0.44),
		"ground": make_tone(204.0, 0.065, 0.63, 0.88),
		"body_hit": make_tone(273.0, 0.070, 0.69, 0.55),
		"kill": make_tone(410.0, 0.115, 0.17, 0.42),
		"pickup": make_tone(710.0, 0.14, -0.46, 0.047),
		"build": make_tone(292.0, 0.135, -0.51, 0.25),
		"hover": make_tone(680.0, 0.048, 0.23, 0.30),
		"click": confirm,
		"confirm": confirm,
		"cancel": make_tone(440.0, 0.079, 0.44, 0.13),
		"invalid": make_tone(211.0, 0.093, 0.26, 0.20),
		"research": make_tone(486.0, 0.19, -0.87, 0.05),
		"impact.soil": mix_impact([[dirt, 0.0, 1.0], [grit, 0.009, 0.95], [grit, 0.027, 0.37]]),
		"impact.soil_break": mix_impact([[crack, 0.0, 0.94], [rubble, 0.013, 1.23], [grit, 0.030, 0.79],
			[chip, 0.064, 0.60], [grit, 0.098, 0.43]]),
		"impact.rock": mix_impact([[chip, 0.0, 1.0], [rock_ring, 0.006, 0.85], [chip, 0.023, 0.45]]),
		"impact.wall": mix_impact([[crack, 0.0, 0.78], [wall_ring, 0.008, 0.90], [chip, 0.026, 0.38]]),
		"impact.camp": mix_impact([[crack, 0.0, 0.78], [camp_ring, 0.007, 0.91], [wall_ring, 0.023, 0.40]]),
		"impact.body_hit": mix_impact([[body_snap, 0.011, 1.23], [body_weight, 0.013, 0.39],
			[body_thump, 0.018, 1.49]]),
		"impact.kill": mix_impact([[body, 0.0, 0.79], [kill_first, 0.013, 0.85], [kill_second, 0.062, 0.78]]),
		# 敌人受击分档。
		"impact.body_hit_light": mix_impact([[hit_light_high, 0.0, 1.0], [hit_light_low, 0.003, 0.86]]),
		"impact.body_hit_heavy": mix_impact([[hit_heavy_high, 0.0, 1.0], [hit_heavy_low, 0.004, 1.05],
			[hit_heavy_tail, 0.026, 0.58]]),
		"impact.body_hit_armor": mix_impact([[armor_bright, 0.0, 0.92], [armor_metal, 0.006, 1.02],
			[armor_low, 0.010, 0.88]]),
		# 结构体受击（按材质）。每层都是"撞击 + 材质共鸣 + 崩落尾巴"。
		"impact.structure_wood": mix_impact([[wood_crack, 0.0, 0.94], [wood_body, 0.008, 0.82],
			[debris_wood, 0.026, 0.46]]),
		"impact.structure_cloth": mix_impact([[cloth_thud, 0.0, 1.0], [cloth_ring, 0.014, 0.46],
			[debris_soft, 0.022, 0.30]]),
		"impact.structure_device": mix_impact([[device_clank, 0.0, 0.90], [device_low, 0.007, 0.86],
			[debris_metal, 0.024, 0.44]]),
		# 结构低鸣：建筑被重击时的沉闷共振。与清脆的材质撞击音叠加。
		"impact.structure_groan": mix_impact([[groan_core, 0.0, 1.0], [groan_overtone, 0.010, 0.72],
			[groan_creak, 0.006, 0.34]]),
		# 塔受击（按形态）。
		"impact.tower_paper": mix_impact([[paper_tear, 0.0, 0.92], [paper_body, 0.010, 0.60],
			[debris_grain, 0.024, 0.38]]),
		"impact.tower_water": mix_impact([[water_burst, 0.0, 0.88], [water_body, 0.008, 0.74],
			[debris_soft, 0.028, 0.32]]),
		"impact.tower_coffee": mix_impact([[coffee_ceramic, 0.0, 0.86], [coffee_pour, 0.005, 0.90],
			[debris_soft, 0.026, 0.28]]),
		"impact.tower_glass": mix_impact([[glass_crack, 0.0, 0.94], [glass_buzz, 0.011, 0.48],
			[debris_glass, 0.020, 0.50]]),
		"impact.tower_gear": mix_impact([[gear_bright, 0.0, 0.88], [gear_clank, 0.005, 0.96],
			[debris_metal, 0.022, 0.46]]),
		"impact.tower_prism": mix_impact([[prism_shatter, 0.0, 0.90], [prism_hum, 0.014, 0.52],
			[debris_glass, 0.024, 0.40]]),
		# 塔开火。
		"tower_basic": mix_impact([[tower_paper_feed, 0.0, 0.92], [tower_paper_shot, 0.012, 0.88]]),
		"tower_shotgun": mix_impact([[tower_water_press, 0.0, 0.96], [tower_water_jet, 0.010, 0.84]]),
		"tower_gatling": mix_impact([[tower_gear_burst, 0.0, 1.0], [tower_gear_tick, 0.008, 0.78]]),
		"tower_sniper": mix_impact([[tower_beam_high, 0.0, 0.86], [tower_beam_low, 0.004, 0.94],
			[tower_beam_hum, 0.016, 0.62]]),
	}
	for id: String in WEAPON_SHOTS.values():
		shape_chatter(bank[id])
	return bank


func setup(game: Node) -> void:
	host = game
	scout_badge_mesh = Art.scouting_badge(true)
	scout_badge_material = Art.scouting_badge_material(Color("#a7dfdf"))
	for cue in [["blueprint", "#89bcdb"], ["element", "#9dbf79"], ["module", "#ad9ac1"],
			["weapon_part", "#ddae65"], ["container", "#7cafae"], ["ammo", "#e7bf78"],
			["repair", "#96c6b1"], ["other", "#dcb883"]]:
		marker_meshes[cue[0]] = pickup_model(cue[0], Color(cue[1]))
	var halo := TorusMesh.new()
	halo.inner_radius = 0.215
	halo.outer_radius = 0.25
	halo.rings = 20
	halo.ring_segments = 4
	pickup_halo = halo
	pickup_halo_material = Art.scouting_badge_material(Color("#acd8cb"))
	for index in PICKUP_WARM_COUNT:
		var marker := new_pickup(marker_meshes.other)
		marker.hide()
		marker_pool.append(marker)
	for index in VOICE_COUNT:
		var voice := AudioStreamPlayer.new()
		add_child(voice)
		voices.append(voice)
	weapon_voice = AudioStreamPlayer.new()
	add_child(weapon_voice)
	sounds = game.tones
	game.combat.visuals.sound_requested.connect(sound)
	game.combat.player_shot_resolved.connect(shot)
	if ProjectSettings.get_setting("estd/presentation/office", false) and DisplayServer.get_name() != "headless":
		_office_ambience = OfficeAmbience.new()
		_office_ambience.name = "OfficeVentilation"
		add_child(_office_ambience)
	apply_options()


func apply_options() -> void:
	var options: Dictionary = host.profile.get("options", {})
	sfx_gain = clampf(float(options.get("sfx_volume", 100.0)) * 0.01, 0.0, 1.0)
	if float(options.get("master_volume", 100.0)) <= 0.0:
		sfx_gain = 0.0
	if _office_ambience != null:
		_office_ambience.set_sfx_gain(sfx_gain)
	if sfx_gain <= 0.0:
		for voice in voices:
			voice.stop()
		weapon_voice.stop()


func sound(id: String) -> bool:
	return play_sound(id, int(host.run.tick))


func play_sound(id: String, tick: int) -> bool:
	var cue := id.trim_prefix("impact.")
	if sfx_gain <= 0.0 or not sounds.has(id) or tick < int(sound_ready_at.get(cue, -1)):
		return false
	sound_ready_at[cue] = tick + int(SOUND_SPACING.get(cue, 9))
	var voice := weapon_voice
	if not id.ends_with("_shot"):
		voice = voices[next_voice]
		next_voice = FIRST_AMBIENT_VOICE if next_voice + 1 == VOICE_COUNT else next_voice + 1
	play_voice(voice, sounds[id], float(SOUND_LEVEL.get(cue, -24.0)))
	return true


func play_impact(cue: String, smg: bool, tick: int, variant := "") -> String:
	if sfx_gain <= 0.0 or not IMPACT_LEVEL.has(cue):
		return ""
	var voice := voices[0]
	var priority := cue == "soil_break" or cue == "kill"
	if not priority and ((priority_impact_playing and voice.playing) or (smg and tick < smg_impact_ready_at)):
		return ""
	var sound_cue := variant if cue == "body_hit" and IMPACT_LEVEL.has(variant) else cue
	var level: float = IMPACT_LEVEL[sound_cue]
	if smg:
		smg_impact_ready_at = tick + SMG_IMPACT_SPACING
		if not priority:
			level -= SMG_BODY_HIT_ATTENUATION if cue == "body_hit" else SMG_IMPACT_ATTENUATION
	var sound_id := "ground" if sound_cue == "ground" else "impact." + sound_cue
	play_voice(voice, sounds[sound_id], level)
	priority_impact_playing = priority
	return cue


func play_voice(voice: AudioStreamPlayer, stream: AudioStream, level: float) -> void:
	voice.stream = stream
	voice.volume_db = level + linear_to_db(sfx_gain)
	voice.play()


func _exit_tree() -> void:
	for voice in voices:
		if is_instance_valid(voice):
			voice.stop()
			voice.stream = null
	if is_instance_valid(weapon_voice):
		weapon_voice.stop()
		weapon_voice.stream = null


## 防御塔开火。塔不能占用 weapon_voice（那是玩家的前景声道），走环境轮转声道。
func tower_shot(form: String, tick: int) -> bool:
	var sound_id: String = TOWER_SHOTS.get(form, "")
	if sound_id.is_empty():
		return false
	return play_sound(sound_id, tick)


## 命中反馈音效。cue 使用 impact.* 的命名（不含前缀）。
##
## light/heavy 是敌人受击分档；armor 用于重甲单位。
## structure_* 与 tower_* 是按材质区分的结构体受击。
func impact_sound(cue: String, tick: int) -> bool:
	if cue.is_empty() or not sounds.has("impact." + cue):
		return false
	if sfx_gain <= 0.0 or tick < int(sound_ready_at.get(cue, -1)):
		return false
	sound_ready_at[cue] = tick + int(SOUND_SPACING.get(cue, 8))
	play_voice(voices[0], sounds["impact." + cue], float(IMPACT_LEVEL.get(cue, -16.0)))
	return true


## 累积一次创伤值震动。
func shake(amount: float) -> void:
	request_shake(amount)


## 请求一次镜头震动。host 没有震动接口时静默跳过（例如单元测试的桩）。
func request_shake(amount: float) -> void:
	if amount <= 0.0 or not is_instance_valid(host):
		return
	if host.has_method("add_shake"):
		host.add_shake(amount)


## 当前的开火姿态偏移（度）。
##
## main.gd 每帧调用 Art.pose_device 时要带上它 —— 顶枪是**参数**，
## 因为 pose_device 每帧硬写 mount.rotation，事后累加会被抹掉。
func recoil_pose() -> Dictionary:
	return {
		"kick": Vector2(deg_to_rad(recoil_kick_pitch), deg_to_rad(recoil_kick_yaw)),
		"travel": recoil_travel,
	}


func camera_offset() -> Vector3:
	return Vector3.ZERO


func shot(event: Dictionary) -> void:
	var id: String = event["weapon"]
	var rapid := id == "weapon.smg" or id == "weapon.machine_gun"
	var tick: int = event["tick"]
	var feel := ShotFeel.weapon(id)
	if not pulsing_device.is_empty() and pulsing_device != id:
		Art.pulse_device(host.actor, pulsing_device, 0.0)
		Art.recoil_device(host.actor, pulsing_device, 0.0)
	pulsing_device = id
	pulse_duration = float(feel["recoil_recover"]) / 1000.0
	pulse_remaining = pulse_duration
	device_kick = Vector2(deg_to_rad(float(feel["recoil_pitch"])), deg_to_rad(float(feel["recoil_yaw"])))
	Art.pulse_device(host.actor, id, 1.0, device_kick)
	# 顶枪：开火瞬间立刻施加满顶。
	#
	# 顶枪是**参数**传入 pose_device 的，因为 pose_device 每帧都会硬写
	# mount.rotation。事后累加会被下一帧抹掉，表现为顶枪只闪现一帧，
	# 或者回位时把瞄准角一起减掉（枪口永久偏低）。
	recoil_kick_max_pitch = float(feel.get("recoil_pitch", 0.0))
	recoil_kick_max_yaw = float(feel.get("recoil_yaw", 0.0))
	recoil_kick_pitch = recoil_kick_max_pitch
	recoil_kick_yaw = recoil_kick_max_yaw
	recoil_duration = pulse_duration
	recoil_remaining = recoil_duration
	# 套筒后退：开火瞬间推到底，再按同样的回位曲线弹回。
	recoil_travel_max = Art.DEVICE_RECOIL_TRAVEL.get(id, 0.052)
	recoil_travel = recoil_travel_max
	Art.recoil_device(host.actor, id, 1.0)
	event["device_pulse_usec"] = Time.get_ticks_usec()
	event["recoil_usec"] = event["device_pulse_usec"] # Existing feedback latency observers.
	var sound_id: String = WEAPON_SHOTS.get(id, "pistol_shot")
	event["audio_usec"] = Time.get_ticks_usec() if play_sound(sound_id, tick) else 0
	request_shake(float(feel.get("trauma", 0.05)))
	# 相机俯仰偏置：狙击顶镜头。它只改相机朝向，不改弹道。
	var camera_pitch := float(feel.get("recoil_camera_pitch", 0.0))
	if camera_pitch > 0.0 and host.has_method("add_shake_pitch"):
		host.add_shake_pitch(camera_pitch)
	var impact_cue := String(event.get("feedback_cue", event.get("impact_cue", "")))
	event["impact_audio_cue"] = "" if bool(event.get("one_shot_replaces_impact", false)) \
		else play_impact(impact_cue, rapid, tick, String(event.get("impact_audio_variant", "")))


func _process(delta: float) -> void:
	if not is_instance_valid(host) or host.phase != "FIELD":
		return
	if pulse_remaining > 0.0:
		pulse_remaining = maxf(0.0, pulse_remaining - delta)
		var return_fraction := pulse_remaining / pulse_duration
		Art.pulse_device(host.actor, pulsing_device, return_fraction * return_fraction, device_kick)
	# 顶枪回位：前 25% 时间维持满顶（体现"顶住了"），剩余 75% 用 smoothstep 回正。
	#
	# progress 是**已经过去的**回位进度（0 = 刚开火，1 = 完全回正）。
	# 早期版本用了"剩余比例"，方向是反的 —— 顶枪会先归零再涨回来，
	# 看起来像"顶了一下又弹出去"，而不是"顶住再慢慢落下"。
	if recoil_remaining > 0.0:
		recoil_remaining = maxf(0.0, recoil_remaining - delta)
		var progress := 1.0 - recoil_remaining / maxf(recoil_duration, 0.0001)
		# 前 25% 维持满顶，所以 held 从 0.25 才开始动。
		var held := clampf((progress - RECOIL_HOLD_SHARE) / (1.0 - RECOIL_HOLD_SHARE), 0.0, 1.0)
		var falloff := 1.0 - smoothstep(0.0, 1.0, held)
		recoil_kick_pitch = recoil_kick_max_pitch * falloff
		recoil_kick_yaw = recoil_kick_max_yaw * falloff
		# 套筒后退用平方曲线回位：刚退出时几乎不动，末尾弹回原位。
		var fraction := recoil_remaining / maxf(recoil_duration, 0.0001)
		recoil_travel = recoil_travel_max * fraction * fraction
		Art.recoil_device(host.actor, pulsing_device, fraction * fraction)
	else:
		recoil_kick_pitch = 0.0
		recoil_kick_yaw = 0.0
		recoil_travel = 0.0
	if host.world.scouting_revision != marker_visibility:
		refresh_ground()
	if markers.is_empty():
		return
	pickup_accumulator += minf(delta, 0.05)
	if pickup_accumulator >= 1.0 / 24.0:
		pickup_time += pickup_accumulator
		pickup_accumulator = 0.0
		for marker: MeshInstance3D in markers.values():
			animate_pickup(marker)


func pickup_model(kind: String, tint: Color) -> ArrayMesh:
	var model := Art.Geometry.new()
	match kind:
		"container":
			model.block(Vector3(0, 0.14, 0), Vector3(0.44, 0.26, 0.37), Art.INK, 0.17)
			model.block(Vector3(0, 0.27, 0), Vector3(0.46, 0.094, 0.38), tint, 0.18, 0.91)
			for side: float in [-1.0, 1.0]:
				model.block(Vector3(side * 0.11, 0.20, 0.197), Vector3(0.064, 0.105, 0.028), Art.CREAM)
		"blueprint":
			model.block(Vector3(0, 0.075, 0), Vector3(0.25, 0.14, 0.32), Art.INK, 0.12)
			model.block(Vector3(0, 0.153, 0), Vector3(0.215, 0.025, 0.28), tint, 0.13)
			model.block(Vector3(0, 0.169, -0.078), Vector3(0.12, 0.026, 0.06), Art.CREAM)
		"ammo":
			for slot: float in [-0.095, 0.0, 0.095]:
				model.tube(Vector3(slot, 0.035, 0.0), Vector3(slot, 0.167, 0.0), 0.032, tint, 7)
		"repair":
			model.block(Vector3(0, 0.085, 0), Vector3(0.27, 0.14, 0.25), Art.INK, 0.16)
			model.block(Vector3(0, 0.16, 0), Vector3(0.19, 0.018, 0.040), tint)
			model.block(Vector3(0, 0.16, 0), Vector3(0.044, 0.018, 0.19), tint)
		"element":
			model.block(Vector3(0, 0.05, 0), Vector3(0.23, 0.10, 0.23), Art.INK, 0.17)
			model.tube(Vector3(0, 0.093, 0), Vector3(0, 0.262, 0), 0.107, tint, 5, 0.43)
			model.block(Vector3(0, 0.261, 0), Vector3(0.05, 0.028, 0.053), Art.CREAM)
		_:
			model.block(Vector3(0, 0.075, 0), Vector3(0.25, 0.15, 0.23), Art.INK, 0.16)
			model.block(Vector3(0, 0.143, 0), Vector3(0.23, 0.12, 0.21), tint, 0.18, 0.74)
			model.block(Vector3(0, 0.21, 0), Vector3(0.11, 0.025, 0.062), Art.CREAM, 0.16)
	return model.mesh()


func new_pickup(model: Mesh) -> MeshInstance3D:
	var marker := MeshInstance3D.new()
	add_child(marker)
	var pivot := Node3D.new()
	pivot.name = "FloatPivot"
	marker.add_child(pivot)
	var prop := Art.mesh_model(pivot, model)
	prop.name = "VisualItem"
	Art.OfficeOutline.draw_on(prop, &"pickup")
	prop.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var halo := Art.mesh_model(marker, pickup_halo)
	halo.name = "GroundHalo"
	halo.material_override = pickup_halo_material
	halo.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	halo.position.y = 0.023
	var badge := Art.mesh_model(marker, scout_badge_mesh)
	badge.name = "ScoutedPickup"
	badge.material_override = scout_badge_material
	badge.position.y = 0.63
	return marker


func animate_pickup(marker: MeshInstance3D) -> void:
	var pivot := marker.get_node(^"FloatPivot") as Node3D
	var phase: float = marker.get_meta(&"pickup_phase", 0.0)
	pivot.position.y = 0.23 + sin(pickup_time * 2.65 + phase) * 0.055
	pivot.rotation.y = fposmod(pickup_time * 0.83 + phase, TAU)


func pickup_prop(item: Dictionary) -> Dictionary:
	var kind := String(item.kind)
	var key := kind
	var asset: PackedScene
	var path := NodePath("Mesh")
	match kind:
		"tower":
			key = String(item.get("state", {}).get("form", "form.basic"))
			asset = OfficeSkin.TOWER_SCENES.get(key)
		"base":
			asset = OfficeSkin.BASE_SEATS[0]
		"wall":
			if item.get("state", {}).has("door_axis"):
				key = "directional_wall"
				asset = OfficeSkin.DOOR
				path = ^"Door"
			else:
				asset = OfficeSkin.WALL_DESK
	if asset == null:
		return {}
	if not mini_office_props.has(key):
		mini_office_props[key] = OfficeSkin.mini_prop(asset, 0.29, path)
	return mini_office_props[key]


func refresh_ground() -> void:
	marker_visibility = host.world.scouting_revision
	var active: Dictionary = {}
	var camera: Camera3D = host.camera
	for item in host.run.items.values():
		if not Content.item_available(item) or not item.location in ["ground", "container_ground"]:
			continue
		var at: Vector3 = host.point(item.position)
		if not host.world.is_position_visible(at):
			continue
		var id: String = item.id
		active[id] = true
		var kind: String = "container" if item.location == "container_ground" else str(item.kind)
		if item.content_id == "item.repair":
			kind = "repair"
		elif item.content_id == "item.smg_ammo":
			kind = "ammo"
		var original := pickup_prop(item)
		var model: Mesh = original.get("mesh", marker_meshes.get(kind, marker_meshes.other))
		var marker: MeshInstance3D = markers.get(id)
		if marker == null:
			if marker_pool.is_empty():
				marker = new_pickup(model)
			else:
				marker = marker_pool.pop_back()
				marker.show()
			marker.set_meta(&"pickup_phase", float(posmod(id.hash(), 628)) * 0.01)
			markers[id] = marker
			animate_pickup(marker)
		var pivot := marker.get_node(^"FloatPivot") as Node3D
		var prop := pivot.get_node(^"VisualItem") as MeshInstance3D
		var content_id := String(item.content_id)
		var device_pickup := kind == "weapon" and Phone.has(content_id)
		var device := pivot.get_node_or_null(^"CommunicationsDevice") as Node3D
		if device_pickup and (device == null or device.get_meta(&"content_id") != content_id):
			if device != null:
				pivot.remove_child(device)
				device.queue_free()
			device = Art.attach_device(pivot, content_id, 0.31)
			device.name = "CommunicationsDevice"
			device.set_meta(&"content_id", content_id)
		if device != null:
			device.visible = device_pickup
		prop.visible = not device_pickup
		if prop.mesh != model:
			prop.mesh = model
		prop.transform = original.get("transform", Transform3D.IDENTITY)
		prop.material_override = original.get("material", Art.baked_material if original.is_empty() else null)
		if marker.position != at:
			marker.position = at
		if is_instance_valid(camera):
			var badge := marker.get_node("ScoutedPickup") as MeshInstance3D
			badge.global_basis = camera.global_transform.basis
	for id: String in markers.keys():
		if active.has(id):
			continue
		var marker: MeshInstance3D = markers[id]
		markers.erase(id)
		marker.hide()
		if marker_pool.size() < PICKUP_POOL_SIZE:
			marker_pool.append(marker)
		else:
			marker.queue_free()
