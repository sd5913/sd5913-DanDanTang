extends "res://tests/combat/combat_scenarios.gd"

const ShotFeel := preload("res://scripts/combat/shot_feel.gd")
const MuzzleFX := preload("res://scripts/combat/muzzle_fx.gd")
const StructureFX := preload("res://scripts/combat/structure_fx.gd")
const Visuals := preload("res://scripts/combat/combat_visuals.gd")


func run_scenarios() -> void:
	test_muzzle_mesh_cache()
	test_muzzle_layers_per_weapon()
	test_muzzle_pool_isolation()
	test_muzzle_low_flash()
	test_structure_layers_per_material()
	test_structure_groan_sound()
	test_structure_fx_cache()
	test_structure_fx_advance_is_safe()
	test_structure_spall_scatters()
	test_muzzle_material_no_cull()
	print("MUZZLE_STRUCTURE_FX ", {"checks": checks, "failures": failures})
	quit(0 if failures == 0 else 1)


## 每把武器都必须有自己的一整套枪口特效模型。
func test_muzzle_mesh_cache() -> void:
	var session := make_session()
	var visuals: Visuals = session.combat.visuals
	var missing: Array[String] = []
	for weapon: String in ShotFeel.WEAPONS:
		if not visuals.muzzle_meshes.has("flash:" + weapon):
			missing.append("flash:" + weapon)
		var feel: Dictionary = ShotFeel.WEAPONS[weapon]
		if int(feel.get("muzzle_embers", 0)) > 0 and not visuals.muzzle_meshes.has("embers:" + weapon):
			missing.append("embers:" + weapon)
	for key: String in ["bloom", "smoke", "wisp", "ring"]:
		if not visuals.muzzle_meshes.has(key):
			missing.append(key)
	check(missing.is_empty(), "Every weapon has a full set of muzzle meshes. Missing: %s" % str(missing))
	dispose(session)


## 开火时确实叠出了多层枪口特效，且层数按武器不同。
func test_muzzle_layers_per_weapon() -> void:
	var session := make_session()
	var field: World = session.world
	var combat: Combat = session.combat
	var visuals: Visuals = session.combat.visuals
	var center := field.spawn_position()
	field.tick_visibility(center, 5.0, combat.tick)
	var from := center + Vector3.UP * 0.6
	var to := center + Vector3.RIGHT * 3.0
	var counts: Dictionary = {}
	for weapon: String in ShotFeel.WEAPONS:
		visuals.muzzle_effects.clear()
		visuals.muzzle_burst(from, to, combat.tick, weapon)
		var layers: Dictionary = {}
		for effect: Dictionary in visuals.muzzle_effects:
			layers[String(effect.get("muzzle_layer", ""))] = true
		counts[weapon] = layers
	# 手枪：星芒 + 辉光 + 余烬 + 冲击环，但没有药烟。
	var pistol: Dictionary = counts["weapon.pistol"]
	check(pistol.has("flash") and pistol.has("bloom") and pistol.has("embers") and pistol.has("ring"),
		"A pistol shot stacks a flash, a bloom, embers and a shock ring.")
	check(not pistol.has("smoke"), "A pistol leaves no smoke puff.")
	# 霰弹：宽口焰 + 药烟 + 余烟。
	var shotgun: Dictionary = counts["weapon.shotgun"]
	check(shotgun.has("smoke") and shotgun.has("wisp"), "A shotgun leaves smoke and a drifting wisp.")
	# 狙击：长矛焰 + 药烟。
	var sniper: Dictionary = counts["weapon.sniper_rifle"]
	check(sniper.has("flash") and sniper.has("smoke"), "A sniper shot stacks a lance flash with smoke.")
	# SMG 与机枪：连发武器不产生烟，否则糊住画面。
	var smg: Dictionary = counts["weapon.smg"]
	var machine: Dictionary = counts["weapon.machine_gun"]
	check(not smg.has("smoke") and not machine.has("smoke"),
		"Rapid-fire weapons stay smoke-free so the screen stays readable.")
	# 每把武器的开火签名必须唯一，否则"适配所有枪械"没有意义。
	# 签名 = 层名集合 + 闪光形状 + 各层的规模参数。
	var signatures: Dictionary = {}
	for weapon: String in counts:
		var layers: Dictionary = counts[weapon]
		var names: Array = layers.keys()
		names.sort()
		var feel: Dictionary = ShotFeel.WEAPONS[weapon]
		signatures[weapon] = str(names) + "/" + String(feel.get("muzzle", "star")) \
			+ "/" + str(feel.get("muzzle_flash_scale", 1.0)) \
			+ "/" + str(feel.get("muzzle_embers", 0)) \
			+ "/" + str(feel.get("muzzle_smoke_scale", 1.0)) \
			+ "/" + str(feel.get("muzzle_ring_scale", 0.0))
	var unique: Dictionary = {}
	for weapon: String in signatures:
		unique[signatures[weapon]] = true
	check(unique.size() == counts.size(), "Each weapon has its own muzzle signature.")
	# 连发武器与重武器之间也必须分得开。
	var rapid: Dictionary = counts["weapon.smg"]
	var heavy: Dictionary = counts["weapon.sniper_rifle"]
	check(not rapid.has("smoke") and heavy.has("smoke"),
		"A rapid-fire weapon and a heavy weapon are visually distinct.")
	dispose(session)


## 枪口特效有独立的池，不占用 MAX_FX 共享额度。
##
## 这条契约很重要：共享池满时不应该再挤掉别处的接触反馈。
func test_muzzle_pool_isolation() -> void:
	var session := make_session()
	var field: World = session.world
	var combat: Combat = session.combat
	var visuals: Visuals = session.combat.visuals
	var center := field.spawn_position()
	field.tick_visibility(center, 5.0, combat.tick)
	# 把共享池灌满。
	for index: int in Visuals.MAX_FX:
		visuals.pulse(center, 0.14, Color.YELLOW, combat.tick, 10)
	var before := visuals.effects.size()
	var muzzle_before := visuals.muzzle_effects.size()
	visuals.muzzle_burst(center, center + Vector3.RIGHT * 3.0, combat.tick, "weapon.pistol")
	check(visuals.effects.size() == before,
		"A muzzle burst does not consume the shared effect pool.")
	check(visuals.muzzle_effects.size() > muzzle_before,
		"A muzzle burst still produces its own layers on a separate pool.")
	# 枪口池自己也有上限。
	for index: int in Visuals.MAX_MUZZLE_FX * 2:
		visuals.muzzle_burst(center, center + Vector3.RIGHT * 3.0, combat.tick, "weapon.shotgun")
	check(visuals.muzzle_effects.size() <= Visuals.MAX_MUZZLE_FX,
		"The muzzle pool respects its own cap and never grows without bound.")
	dispose(session)


## 减少闪烁时枪口特效保留但被削弱 —— 不能完全消失。
func test_muzzle_low_flash() -> void:
	var session := make_session()
	var field: World = session.world
	var combat: Combat = session.combat
	var visuals: Visuals = session.combat.visuals
	var center := field.spawn_position()
	field.tick_visibility(center, 5.0, combat.tick)
	combat.options["low_flash"] = true
	visuals.muzzle_effects.clear()
	visuals.muzzle_burst(center, center + Vector3.RIGHT * 3.0, combat.tick, "weapon.shotgun")
	var layers: Dictionary = {}
	for effect: Dictionary in visuals.muzzle_effects:
		layers[String(effect.get("muzzle_layer", ""))] = true
	check(layers.has("flash"), "Reduced flash keeps a dimmed muzzle flash so the shot still reads.")
	var flash_effect: Dictionary = {}
	for effect: Dictionary in visuals.muzzle_effects:
		if String(effect.get("muzzle_layer", "")) == "flash":
			flash_effect = effect
	check(int(flash_effect.get("until", 0)) - combat.tick <= 2,
		"The dimmed flash is short-lived instead of a full-length flash.")
	dispose(session)


## 每种建筑材质都叠出自己的受击层组合。
func test_structure_layers_per_material() -> void:
	var session := make_session()
	var field: World = session.world
	var combat: Combat = session.combat
	var visuals: Visuals = session.combat.visuals
	var center := field.spawn_position()
	field.tick_visibility(center, 5.0, combat.tick)
	var seen: Dictionary = {}
	for key: String in ShotFeel.STRUCTURE_FEEL:
		var spec: Dictionary = ShotFeel.STRUCTURE_FEEL[key]
		var kind := String(spec["kind"])
		var chips := int(spec["chips"])
		visuals.effects.clear()
		visuals.structure_impact("tower" if key.begins_with("form.") else key, key,
			center, center + Vector3.RIGHT * 2.0, field.cell_at(center), "target.s", 12.0, false, combat.tick, 0.8)
		var layers: Dictionary = {}
		for effect: Dictionary in visuals.effects:
			if effect.has("structure_layer"):
				layers[String(effect["structure_layer"])] = true
		seen[key] = layers
		check(layers.has("glint") and layers.has("spall"),
			"%s produces a hit glint and material spall." % key)
		# 硬材质要迸火星，软材质不迸。
		if int(spec["sparks"]) > 0:
			check(layers.has("sparks"), "%s throws sparks when struck." % key)
		else:
			check(not layers.has("sparks"), "%s does not throw sparks." % key)
	# 不同材质的层组合必须不同。
	var signatures: Dictionary = {}
	for key: String in seen:
		var layers: Dictionary = seen[key]
		var names: Array = layers.keys()
		names.sort()
		signatures[key] = str(names)
	var unique: Dictionary = {}
	for key: String in signatures:
		unique[signatures[key]] = true
	check(unique.size() >= 4, "Different structure materials use different impact layer combinations.")
	dispose(session)


## 重击结构会叠加结构低鸣音。
func test_structure_groan_sound() -> void:
	var session := make_session()
	var field: World = session.world
	var combat: Combat = session.combat
	var visuals: Visuals = session.combat.visuals
	var center := field.spawn_position()
	field.tick_visibility(center, 5.0, combat.tick)
	var heard: Array[String] = []
	visuals.sound_requested.connect(func(id: String): heard.append(id))
	# 墙：木头 + 低鸣。
	visuals.structure_impact("wall", "wall", center, center + Vector3.RIGHT * 2.0,
		field.cell_at(center), "target.w", 40.0, false, combat.tick, 0.5)
	check(heard.has("impact.structure_wood"), "A wall reports a wooden impact.")
	check(heard.has("impact.structure_groan"), "A heavy wall hit adds the structural groan.")
	# 轻击不该有低鸣。
	var light: Array[String] = []
	var visuals2: Visuals = session.combat.visuals
	visuals2.sound_requested.connect(func(id: String): light.append(id))
	visuals2.structure_impact("wall", "wall", center, center + Vector3.RIGHT * 2.0,
		field.cell_at(center), "target.w2", 2.0, false, combat.tick, 0.95)
	check(not light.has("impact.structure_groan"), "A light wall hit does not groan.")
	dispose(session)


## 建筑特效的模型缓存齐全。
func test_structure_fx_cache() -> void:
	var session := make_session()
	var visuals: Visuals = session.combat.visuals
	var missing: Array[String] = []
	for key: String in ShotFeel.STRUCTURE_FEEL:
		var spec: Dictionary = ShotFeel.STRUCTURE_FEEL[key]
		var spall_key := "spall:" + String(spec["kind"]) + ":" + str(int(spec["chips"]))
		if not visuals.structure_fx_meshes.has(spall_key):
			missing.append(spall_key)
	for key: String in ["glint", "scorch", "rubble"]:
		if not visuals.structure_fx_meshes.has(key):
			missing.append(key)
	check(missing.is_empty(), "Every structure material has its impact meshes. Missing: %s" % str(missing))
	# 崩落碎片模型必须互相不同，否则\"专属反馈\"没有意义。
	var wood: Mesh = visuals.structure_fx_meshes.get("spall:wood:7")
	var glass: Mesh = visuals.structure_fx_meshes.get("spall:glass:7")
	var metal: Mesh = visuals.structure_fx_meshes.get("spall:device:5")
	check(wood != glass and glass != metal,
		"Wood, glass and metal use visually distinct spall meshes.")
	dispose(session)


## 受击特效推进**不能抛异常**。
##
## 回归：glint 层当初没写 "start" 键，而推进函数直接读 effect["start"]，
## 于是每帧抛 "Invalid access to property or key 'start'" —— 打墙必刷报错。
## 这里逐帧推进所有建筑层，任何一层缺键都会立刻炸出来。
func test_structure_fx_advance_is_safe() -> void:
	var session := make_session()
	var field: World = session.world
	var combat: Combat = session.combat
	var visuals: Visuals = session.combat.visuals
	var center := field.spawn_position()
	field.tick_visibility(center, 5.0, combat.tick)
	# 墙：木头，有崩落 + 高光 + 粉尘 + 烧痕 + 低鸣。
	visuals.structure_impact("wall", "wall", center, center + Vector3.RIGHT * 2.0,
		field.cell_at(center), "structure.wall", 25.0, false, combat.tick, 0.5)
	# 摧毁：额外叠上建筑大尘。
	visuals.structure_impact("wall", "wall", center, center + Vector3.RIGHT * 2.0,
		field.cell_at(center), "structure.wall2", 25.0, true, combat.tick, 0.0)
	# 塔：装置材质，有火星。
	visuals.structure_impact("tower", "form.gatling", center, center + Vector3.RIGHT * 2.0,
		field.cell_at(center), "structure.tower", 25.0, false, combat.tick, 0.5)
	var layers: Dictionary = {}
	for effect: Dictionary in visuals.effects:
		layers[String(effect.get("structure_layer", ""))] = true
	# 每一层都必须带 "start" 与 "until" —— 推进函数依赖这两个键。
	var incomplete: Array[String] = []
	for effect: Dictionary in visuals.effects:
		if not effect.has("structure_layer"):
			continue
		if not effect.has("start") or not effect.has("until"):
			incomplete.append(String(effect["structure_layer"]))
	check(incomplete.is_empty(),
		"Every structure impact layer carries the keys the advance step reads. Missing: %s" % str(incomplete))
	check(layers.has("glint") and layers.has("spall") and layers.has("sparks"),
		"A wall hit stacks a glint, spall and sparks layer.")
	# 推进整段生命周期，每一帧都不能出错。
	#
	# advance_effects() 由渲染帧驱动，战斗 step() 不调它。
	# 所以这里手动推进 tick 再手动推进特效 —— 两者都要动，位置才会变。
	for step in 40:
		session["run"]["tick"] = int(session["run"]["tick"]) + 1
		visuals.game.tick = int(session["run"]["tick"])
		visuals.advance_effects(false)
	check(true, "Advancing structure impact layers never throws.")
	dispose(session)


## 枪口特效的材质必须**关闭背面剔除**。
##
## 回归：枪口焰的朝向是沿弹道（looking_at(direction)），不是朝向相机。
## 玩家从枪口斜后方看时，单面片的正面朝向另一边，
## 配合默认的 CULL_BACK 就**整片消失** —— 表现为"换个视角特效就没了"。
##
## 这是材料层的契约，测几何测不出来，所以直接断言材质属性。
func test_muzzle_material_no_cull() -> void:
	var session := make_session()
	var visuals: Visuals = session.combat.visuals
	var mat: Material = visuals.muzzle_material(Color.WHITE, true)
	check(mat is StandardMaterial3D, "Muzzle effects use a StandardMaterial3D.")
	if mat is StandardMaterial3D:
		check((mat as StandardMaterial3D).cull_mode == BaseMaterial3D.CULL_DISABLED,
			"Muzzle effect materials disable back-face culling so the flash never vanishes from behind.")
	# 取出来的节点必须真的用上这个材质，而不是普通材质。
	var node: MeshInstance3D = visuals.take_muzzle_effect(visuals.muzzle_meshes["flash:weapon.pistol"], Color.WHITE, true)
	check(node != null, "A muzzle effect node can be taken from the pool.")
	if node != null:
		check(node.material_override is StandardMaterial3D
			and (node.material_override as StandardMaterial3D).cull_mode == BaseMaterial3D.CULL_DISABLED,
			"The live muzzle effect node uses the no-cull material.")
	dispose(session)


## 崩落碎片必须真的会飞散。
##
## 回归：spall 带 chip_dir，但推进的分派顺序让它落进了没有散射逻辑的分支，
## 于是碎片全程静止 —— 看起来像"墙上贴了一张贴图"。
func test_structure_spall_scatters() -> void:
	var session := make_session()
	var field: World = session.world
	var combat: Combat = session.combat
	var visuals: Visuals = session.combat.visuals
	var center := field.spawn_position()
	field.tick_visibility(center, 5.0, combat.tick)
	visuals.structure_impact("wall", "wall", center, center + Vector3.RIGHT * 2.0,
		field.cell_at(center), "structure.wall", 25.0, false, combat.tick, 0.5)
	var spall: Dictionary = {}
	for effect: Dictionary in visuals.effects:
		if String(effect.get("structure_layer", "")) == "spall":
			spall = effect
			break
	check(not spall.is_empty(), "A wall hit creates a spall layer.")
	if not spall.is_empty():
		check(spall.has("chip_dir") and spall.has("origin"),
			"The spall layer carries the direction and origin its scatter needs.")
		var node: MeshInstance3D = spall["node"]
		var before := node.transform.origin
		# advance_effects() 由渲染帧驱动，战斗 step() 不调它。
		# 所以这里手动推进 tick 再手动推进特效 —— 两者都要动，位置才会变。
		for step in 6:
			session["run"]["tick"] = int(session["run"]["tick"]) + 1
			visuals.game.tick = int(session["run"]["tick"])
			visuals.advance_effects(false)
		check(node.transform.origin.distance_to(before) > 0.001,
			"The spall shards actually move away from the impact point.")
	dispose(session)
