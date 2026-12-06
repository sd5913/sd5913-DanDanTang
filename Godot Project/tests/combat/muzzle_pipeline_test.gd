extends "res://tests/combat/combat_scenarios.gd"

const ShotFeel := preload("res://scripts/combat/shot_feel.gd")
const Visuals := preload("res://scripts/combat/combat_visuals.gd")


func run_scenarios() -> void:
	test_shot_spawns_muzzle_layers()
	test_player_shot_has_no_tracer()
	test_shot_spawns_speech_too()
	test_muzzle_uses_muzzle_origin()
	test_pellet_shot_has_no_muzzle_flash()
	print("MUZZLE_PIPELINE ", {"checks": checks, "failures": failures})
	quit(0 if failures == 0 else 1)


## 走完整条开火管线，必须真的叠出枪口特效。
##
## 回归：这一段曾经整个消失。
## 队友把表现层从"枪口焰 + 曳光弹"改写成"飞行符号"，于是 visuals.shot()
## 里再也没人调用 muzzle_burst() —— 枪口特效的代码、模型、参数全都还在，
## 测试也照样通过（因为测试直接调 muzzle_burst()），但游戏里**开火没有火光**。
##
## 所以这里必须从 shot() 走一遍，而不是直接调 muzzle_burst()。
func test_shot_spawns_muzzle_layers() -> void:
	var session := make_session()
	var field: World = session.world
	var combat: Combat = session.combat
	var visuals: Visuals = session.combat.visuals
	var center := field.spawn_position()
	field.tick_visibility(center, 5.0, combat.tick)
	var from := center + Vector3.UP * 0.6
	var to := center + Vector3.RIGHT * 3.0
	for weapon: String in ShotFeel.WEAPONS:
		visuals.muzzle_effects.clear()
		visuals.shot({
			"impact": to, "tick": combat.tick, "weapon": weapon, "pellet_index": 0,
			"terrain": {}, "hit_id": "", "direction": (to - from).normalized(),
			"origin": from, "pivot": from, "muzzle_origin": from,
			"end": to, "impact_cue": "",
		})
		var layers: Dictionary = {}
		for effect: Dictionary in visuals.muzzle_effects:
			layers[String(effect.get("muzzle_layer", ""))] = true
		check(layers.has("flash"),
			"A player shot through the shot pipeline stacks a muzzle flash for %s." % weapon)
		check(layers.has("embers"),
			"A player shot through the shot pipeline stacks embers for %s." % weapon)
	dispose(session)


## 玩家射出的子弹**不该有曳光线**。
##
## 飞行符号本身就是弹道表现。再叠一条实心光线，等于"两只手都在开枪"，
## 读起来是重复的。曳光线仍留给防御塔射击与敌人瞄准预警。
func test_player_shot_has_no_tracer() -> void:
	var session := make_session()
	var field: World = session.world
	var combat: Combat = session.combat
	var visuals: Visuals = session.combat.visuals
	var center := field.spawn_position()
	field.tick_visibility(center, 5.0, combat.tick)
	var from := center + Vector3.UP * 0.6
	var to := center + Vector3.RIGHT * 3.0
	visuals.effects.clear()
	visuals.shot({
		"impact": to, "tick": combat.tick, "weapon": "weapon.pistol", "pellet_index": 0,
		"terrain": {}, "hit_id": "", "direction": (to - from).normalized(),
		"origin": from, "pivot": from, "muzzle_origin": from,
		"end": to, "impact_cue": "",
	})
	var has_tracer := false
	for effect: Dictionary in visuals.effects:
		if effect.has("line_from") and effect.has("line_to"):
			has_tracer = true
			break
	check(not has_tracer, "A player shot leaves no tracer line; the speech glyph is the projectile.")
	dispose(session)


## 说话字形与枪口特效**并存**。
##
## 说话字形表示弹道去哪，枪口特效表示从哪打出去 —— 两个问题，两个答案。
## 回归就是其中一条被整段删掉，只剩另一条。
func test_shot_spawns_speech_too() -> void:
	var session := make_session()
	var field: World = session.world
	var combat: Combat = session.combat
	var visuals: Visuals = session.combat.visuals
	var center := field.spawn_position()
	field.tick_visibility(center, 5.0, combat.tick)
	var from := center + Vector3.UP * 0.6
	var to := center + Vector3.RIGHT * 3.0
	visuals.muzzle_effects.clear()
	visuals.shot({
		"impact": to, "tick": combat.tick, "weapon": "weapon.pistol", "pellet_index": 0,
		"terrain": {}, "hit_id": "", "direction": (to - from).normalized(),
		"origin": from, "pivot": from, "muzzle_origin": from,
		"end": to, "impact_cue": "",
	})
	check(visuals.muzzle_effects.size() > 0, "The shot pipeline still stacks muzzle layers.")
	check(visuals.speech.active.size() > 0,
		"The shot pipeline still flies a speech glyph as the visible projectile.")
	dispose(session)


## 枪口特效必须长在**枪管末端**，不是角色肚子里。
func test_muzzle_uses_muzzle_origin() -> void:
	var session := make_session()
	var field: World = session.world
	var combat: Combat = session.combat
	var visuals: Visuals = session.combat.visuals
	var center := field.spawn_position()
	field.tick_visibility(center, 5.0, combat.tick)
	var pivot := center + Vector3.UP * 0.6
	var muzzle := pivot + Vector3.RIGHT * 0.9
	var to := center + Vector3.RIGHT * 3.0
	visuals.muzzle_effects.clear()
	visuals.shot({
		"impact": to, "tick": combat.tick, "weapon": "weapon.pistol", "pellet_index": 0,
		"terrain": {}, "hit_id": "", "direction": Vector3.RIGHT,
		"origin": pivot, "pivot": pivot, "muzzle_origin": muzzle,
		"end": to, "impact_cue": "",
	})
	var flash: Dictionary = {}
	for effect: Dictionary in visuals.muzzle_effects:
		if String(effect.get("muzzle_layer", "")) == "flash":
			flash = effect
			break
	check(not flash.is_empty(), "The shot pipeline creates a muzzle flash.")
	if not flash.is_empty():
		var node: MeshInstance3D = flash["node"]
		check(node.transform.origin.distance_to(muzzle) < 0.02,
			"The muzzle flash sits at the barrel tip, not at the player origin.")
	dispose(session)


## 霰弹的额外弹丸不该每一颗都炸一次枪口。
func test_pellet_shot_has_no_muzzle_flash() -> void:
	var session := make_session()
	var field: World = session.world
	var combat: Combat = session.combat
	var visuals: Visuals = session.combat.visuals
	var center := field.spawn_position()
	field.tick_visibility(center, 5.0, combat.tick)
	var from := center + Vector3.UP * 0.6
	var to := center + Vector3.RIGHT * 3.0
	visuals.muzzle_effects.clear()
	visuals.shot({
		"impact": to, "tick": combat.tick, "weapon": "weapon.shotgun", "pellet_index": 3,
		"terrain": {}, "hit_id": "", "direction": (to - from).normalized(),
		"origin": from, "pivot": from, "muzzle_origin": from,
		"end": to, "impact_cue": "",
	})
	var flashes := 0
	for effect: Dictionary in visuals.muzzle_effects:
		if String(effect.get("muzzle_layer", "")) == "flash":
			flashes += 1
	check(flashes == 0, "Extra shotgun pellets do not each spawn their own muzzle flash.")
	dispose(session)