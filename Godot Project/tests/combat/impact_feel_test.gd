extends "res://tests/combat/combat_scenarios.gd"

const ShotFeel := preload("res://scripts/combat/shot_feel.gd")
const FieldShake := preload("res://scripts/core/field_shake.gd")
const Visuals := preload("res://scripts/combat/combat_visuals.gd")


func run_scenarios() -> void:
	test_shake_trauma()
	test_shake_accessible()
	test_damage_tiers()
	test_structure_damage_number()
	test_structure_direction()
	test_tower_shot_audio()
	test_float_pop_and_drift()
	test_enemy_impact_forms()
	print("IMPACT_FEEL ", {"checks": checks, "failures": failures})
	quit(0 if failures == 0 else 1)


## 创伤值模型：累加、钳制、平方曲线、自然结束。
func test_shake_trauma() -> void:
	var shake := FieldShake.new()
	shake.add(0.15)
	shake.add(0.15)
	check(is_equal_approx(shake.trauma, 0.30), "Two events accumulate trauma instead of overriding it.")
	shake.add(5.0)
	check(is_equal_approx(shake.trauma, 1.0), "Trauma stays clamped to one.")
	# 平方曲线：小创伤的位移远小于大创伤。
	var small := FieldShake.new()
	small.add(0.1)
	small._time = 0.37
	var small_offset := small.offset().length()
	var large := FieldShake.new()
	large.add(0.5)
	large._time = 0.37
	var large_offset := large.offset().length()
	check(small_offset > 0.0 and large_offset > small_offset * 8.0,
		"The squared curve keeps a light event nearly still while a heavy one punches.")
	# 自然结束：推进两秒后 trauma 归零，位移也归零。
	var decay := FieldShake.new()
	decay.add(0.8)
	for step in 120:
		decay.advance(1.0 / 60.0)
	check(is_equal_approx(decay.trauma, 0.0) and decay.offset() == Vector3.ZERO,
		"Trauma decays to zero on its own and the shake ends with it.")


## 无障碍：减少震动时输出按比例缩减，且完全关闭 roll。
func test_shake_accessible() -> void:
	var normal := FieldShake.new()
	normal.add(0.6)
	normal._time = 0.21
	var reduced := FieldShake.new()
	reduced.set_accessible(true)
	reduced.add(0.6)
	reduced._time = 0.21
	check(reduced.offset().length() < normal.offset().length() * 0.5,
		"Reduced shake scales the trauma output down.")
	check(is_equal_approx(reduced.roll(), 0.0) and absf(normal.roll()) > 0.0,
		"Reduced shake disables roll entirely while the normal shake keeps it.")


## 伤害分档：轻击 / 重击 / 暴击 / 击杀。
func test_damage_tiers() -> void:
	check(ShotFeel.tier(2.0, false) == "light", "Small damage stays a light hit.")
	check(ShotFeel.tier(10.0, false) == "heavy", "Mid damage becomes a heavy hit.")
	check(ShotFeel.tier(30.0, false) == "critical", "Large damage becomes a critical hit.")
	check(ShotFeel.tier(2.0, true) == "kill", "A lethal hit is always a kill.")
	check(ShotFeel.impact_trauma("light") == 0.0 and ShotFeel.impact_trauma("critical") > 0.0,
		"A light hit never shakes the camera while a critical one does.")
	check(ShotFeel.weapon_trauma("weapon.smg") < ShotFeel.weapon_trauma("weapon.sniper_rifle"),
		"Automatic weapons shake less than a sniper rifle.")


## 结构体第一次拥有伤害数字，且颜色与敌人的暖橙区分。
func test_structure_damage_number() -> void:
	var session := make_session()
	var field: World = session.world
	var combat: Combat = session.combat
	var visuals: Visuals = combat.visuals
	var center := field.spawn_position()
	field.tick_visibility(center, 5.0, combat.tick)
	var cell := field.cell_at(center)
	var built: Dictionary = combat.structures.create_building("tower", cell, "test.tower", "test.tower", {}, session.run)
	if built.is_empty():
		dispose(session)
		return
	var tower_id := String(built.get("id", ""))
	var tower: Dictionary = combat.structures.by_id.get(tower_id, {})
	if tower.is_empty():
		dispose(session)
		return
	var at: Vector3 = field.center(tower["cell"])
	combat.damage_structure(tower_id, 5.0, session.run, "test", at + Vector3.RIGHT * 1.0)
	var found := false
	for key: Vector2i in visuals.floaters.keys():
		var floater: Dictionary = visuals.floaters[key]
		if String(floater.get("style", "")) == "structure":
			found = true
			var label: Label3D = floater["node"]
			check(label.modulate.r < label.modulate.b,
				"Structure damage numbers use a cool tint that separates them from enemy damage.")
	check(found, "A damaged structure reports its own damage number.")
	dispose(session)


## 结构体受击的碎片朝受击方向飞溅。
func test_structure_direction() -> void:
	var session := make_session()
	var field: World = session.world
	var combat: Combat = session.combat
	var visuals: Visuals = combat.visuals
	var center := field.spawn_position()
	field.tick_visibility(center, 5.0, combat.tick)
	var cell := field.cell_at(center)
	var built: Dictionary = combat.structures.create_building("tower", cell, "test.tower", "test.tower", {}, session.run)
	if built.is_empty():
		dispose(session)
		return
	var tower_id := String(built.get("id", ""))
	var tower: Dictionary = combat.structures.by_id.get(tower_id, {})
	if tower.is_empty():
		dispose(session)
		return
	var at: Vector3 = field.center(tower["cell"])
	var origin := at + Vector3.RIGHT * 1.0
	combat.damage_structure(tower_id, 3.0, session.run, "test", origin)
	var directed := false
	for effect: Dictionary in visuals.effects:
		if effect.has("chip_dir"):
			var heading: Vector3 = effect["chip_dir"]
			if heading.length_squared() > 0.0001:
				directed = true
				# 碎片方向是 (受击点 - 来源点) 的归一化，即**背离**伤害来源。
				# 来源在 at + RIGHT，所以碎片朝 -RIGHT 飞，点积为负。
				check(heading.dot(Vector3.RIGHT) < 0.0,
					"The debris flies away from the source of the damage.")
				break
	check(directed, "A structure hit from a known origin scatters its debris along that direction.")
	dispose(session)


## 塔开火有声。此前塔开火完全无声。
func test_tower_shot_audio() -> void:
	var session := make_session()
	var field: World = session.world
	var combat: Combat = session.combat
	var visuals: Visuals = combat.visuals
	var center := field.spawn_position()
	field.tick_visibility(center, 5.0, combat.tick)
	var heard: Array[String] = []
	visuals.sound_requested.connect(func(id: String): heard.append(id))
	var cell := field.cell_at(center)
	var built: Dictionary = combat.structures.create_building("tower", cell, "test.tower", "test.tower", {}, session.run)
	if built.is_empty():
		dispose(session)
		return
	var tower_id := String(built.get("id", ""))
	var tower: Dictionary = combat.structures.by_id.get(tower_id, {})
	if tower.is_empty():
		dispose(session)
		return
	var at: Vector3 = field.center(tower["cell"])
	visuals.tower_shot(tower_id, at, at + Vector3.RIGHT * 2.0, combat.tick)
	check(heard.has("tower_basic"), "A basic tower announces its shot with its own sound.")
	dispose(session)


## 伤害数字的弹出缩放与水平散开。
func test_float_pop_and_drift() -> void:
	var session := make_session()
	var field: World = session.world
	var combat: Combat = session.combat
	var visuals: Visuals = combat.visuals
	var center := field.spawn_position()
	field.tick_visibility(center, 5.0, combat.tick)
	var cell := field.cell_at(center)
	visuals.damage_text(center, 5.0, combat.tick, Color.WHITE, 0.0, "critical", cell, "target.a")
	var floater: Dictionary = visuals.floaters.get(cell, {})
	if floater.is_empty():
		check(false, "A critical hit produces a damage number.")
		dispose(session)
		return
	var label: Label3D = floater["node"]
	var start_scale := label.scale.x
	check(start_scale > 1.4, "A critical number starts enlarged so it pops.")
	combat.tick += 8
	visuals.advance_effects(false)
	check(label.scale.x < start_scale, "The number settles back to its resting size.")
	# 不同 tick 的数字落在不同的水平位置，避免完全重叠。
	var first := visuals.float_drift(10, 0.16)
	var second := visuals.float_drift(11, 0.16)
	check(not is_equal_approx(first, second), "Stacked numbers drift apart instead of overlapping.")
	dispose(session)


## 每类敌人与每座塔都有专属的受击碎屑模型。
func test_enemy_impact_forms() -> void:
	var session := make_session()
	var combat: Combat = session.combat
	var visuals: Visuals = combat.visuals
	var kinds: Dictionary = {}
	for role: String in Visuals.ENEMY_IMPACT:
		kinds["enemy:" + role] = true
	for form: String in Visuals.TOWER_IMPACT:
		kinds["tower:" + form] = true
	for kind: String in Visuals.STRUCTURE_IMPACT:
		kinds["structure:" + kind] = true
	var missing: Array[String] = []
	for key: String in kinds:
		if not visuals.chip_meshes.has(key):
			missing.append(key)
	check(missing.is_empty(), "Every enemy, tower and structure has its own impact mesh. Missing: %s" % str(missing))
	# 不同形态必须用不同的模型，否则"专属反馈"没有意义。
	var soldier: Mesh = visuals.chip_meshes.get("enemy:soldier")
	var heavy: Mesh = visuals.chip_meshes.get("enemy:heavy")
	var glass: Mesh = visuals.chip_meshes.get("tower:form.lookout")
	check(soldier != heavy and heavy != glass,
		"Different enemies and towers use visually distinct impact meshes.")
	dispose(session)
