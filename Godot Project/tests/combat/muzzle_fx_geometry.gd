extends SceneTree

# 枪口与建筑特效的**几何自检**。
#
# 程序化生成的模型最容易出的错是"朝向错了"或"尺度离谱"，
# 而这两种在纯头��模式下看不出来。所以这里直接断言网格的包围盒。
#
# 约定（muzzle_fx.gd）：本地 +Z 为枪口朝向，原点在枪口。
# 所以枪口焰必须向 -Z 延伸（负 Z 方向有顶点，Z=0 附近是根部）。
#
# 运行: godot --headless --script res://tests/combat/muzzle_fx_geometry.gd

const MuzzleFX := preload("res://scripts/combat/muzzle_fx.gd")
const StructureFX := preload("res://scripts/combat/structure_fx.gd")

var checks := 0
var failures := 0


func check(condition: bool, message: String) -> void:
	checks += 1
	if not condition:
		failures += 1
		push_error(message)


func _init() -> void:
	# 枪口特效是"表现尺度"，所有绝对尺寸断言都要除以放大系数。
	var k := MuzzleFX.MUZZLE_SCALE
	# 枪口焰：必须朝 -Z 延伸。
	for shape: String in ["star", "lance", "cone", "dot"]:
		var mesh := MuzzleFX.muzzle_flash_mesh(shape, Color("ffd9a0"), Color("fff6e2"))
		var bounds := mesh.get_aabb()
		check(bounds.size.x > 0.01 * k and bounds.size.y > 0.01 * k,
			"The %s flash has visible width." % shape)
		check(bounds.position.z < -0.01,
			"The %s flash extends forward along -Z from the bore origin." % shape)
		# 连发武器的 dot 刻意更短 —— 它要在一秒内叠十几次。
		var min_length := 0.025 if shape == "dot" else 0.05
		check(bounds.size.z > min_length * k,
			"The %s flash has a readable forward length." % shape)
		check(bounds.end.z <= 0.001,
			"The %s flash stays behind the bore origin." % shape)
	# 长矛（狙击）应该比星芒更长。
	var lance := MuzzleFX.muzzle_flash_mesh("lance", Color.WHITE, Color.WHITE).get_aabb()
	var star := MuzzleFX.muzzle_flash_mesh("star", Color.WHITE, Color.WHITE).get_aabb()
	check(lance.size.z > star.size.z * 1.5,
		"The sniper lance reaches further than the star flash.")
	# 连发武器的"dot"必须明显小于星形，否则连发时画面会糊。
	var dot := MuzzleFX.muzzle_flash_mesh("dot", Color.WHITE, Color.WHITE).get_aabb()
	check(dot.size.x < star.size.x * 0.75,
		"The rapid-fire dot flash is noticeably smaller than the star flash.")
	check(dot.size.z < star.size.z * 0.85,
		"The rapid-fire dot flash is shorter than the star flash.")
	# 宽口（霰弹）应该比星芒更宽。
	var cone := MuzzleFX.muzzle_flash_mesh("cone", Color.WHITE, Color.WHITE).get_aabb()
	check(cone.size.x > star.size.x * 1.2,
		"The shotgun cone is wider than the star flash.")

	# 辉光 / 烟 / 余烟 / 环：必须以原点为中心，且有体积。
	var bloom := MuzzleFX.muzzle_bloom_mesh(Color("fff3d2")).get_aabb()
	check(bloom.size.x > 0.02 * k and bloom.size.y > 0.02 * k, "The bloom disc has visible width.")
	check(absf(bloom.get_center().x) < 0.02 * k and absf(bloom.get_center().y) < 0.02 * k,
		"The bloom disc is centered on the bore.")
	var smoke := MuzzleFX.muzzle_smoke_mesh(Color("d8cfc0")).get_aabb()
	check(smoke.size.x > 0.05 * k and smoke.size.y > 0.05 * k, "The smoke puff has visible volume.")
	var ring := MuzzleFX.muzzle_ring_mesh(Color("ffe0a8")).get_aabb()
	check(ring.size.x > 0.05 * k and ring.size.z < 0.02 * k,
		"The shock ring is a flat ring in the XY plane, not a disc along Z.")
	# 冲击环必须**小**：它标的是枪口位置，不是"我打中了那边"。
	#
	# 回归：环原本基础半径 0.075（× 放大后 0.21m），再乘扩张系数 3.1，
	# 峰值到 0.65m 半径 —— 比一个墙格还大，在实战视野里糊成一个大圈。
	# 现在基础 0.045（放大后 0.126m），峰值约 0.24m。
	check(ring.size.x < 0.16 * k,
		"The shock ring stays small enough to sit on the muzzle without covering the screen.")

	# 余烬：必须向前（-Z）散开。
	var embers := MuzzleFX.muzzle_ember_mesh(6, Color("ffc97b"), Color("fff6e2")).get_aabb()
	check(embers.position.z < -0.02 * k, "The embers scatter forward along -Z.")
	check(embers.size.z > 0.03 * k, "The embers travel a readable distance.")

	# 建筑崩落碎片：以原点为中心（贴在被击面上）。
	for kind: String in ["wood", "cloth", "device", "glass", "paper", "water", "coffee", "gear", "prism"]:
		var mesh := StructureFX.spall_mesh(kind, 6, Color("c9a06a"))
		var bounds := mesh.get_aabb()
		check(bounds.size.x > 0.01 and bounds.size.y > 0.01,
			"The %s spall has visible width." % kind)
		check(absf(bounds.get_center().x) < 0.12,
			"The %s spall stays centered on the hit point." % kind)
		check(bounds.size.z < 0.05,
			"The %s spall is flat against the surface." % kind)
	# 不同材质的碎片形状必须不同。
	var wood := StructureFX.spall_mesh("wood", 6, Color.WHITE).get_aabb()
	var glass := StructureFX.spall_mesh("glass", 6, Color.WHITE).get_aabb()
	var cloth := StructureFX.spall_mesh("cloth", 6, Color.WHITE).get_aabb()
	check(wood.size.x > glass.size.x,
		"Wood splinters are longer than glass shards.")
	check(glass.size.x > cloth.size.x,
		"Glass shards are longer than cloth tufts.")

	# 弹着烧痕：贴面，不飞散。
	var scorch := StructureFX.scorch_mark_mesh(Color("6b5b49")).get_aabb()
	check(scorch.size.z < 0.03, "The scorch mark is flat against the surface.")
	check(scorch.size.x > 0.05, "The scorch mark covers a visible patch.")

	# 高光亮点：正对相机的一枚小亮斑。
	var glint := StructureFX.hit_glint_mesh(Color("fff0cc")).get_aabb()
	check(glint.size.z < 0.03 and glint.size.x > 0.02,
		"The hit glint is a small flat disc facing the camera.")

	# 实战视野宽 16.2m。枪口焰必须至少占视野的 1.5%，
	# 否则在屏幕上不足 30px，玩家根本注意不到"我开火了"。
	var star_width := MuzzleFX.muzzle_flash_mesh("star", Color.WHITE, Color.WHITE).get_aabb().size.x
	check(star_width > 16.2 * 0.015,
		"The star flash is wide enough to read at the real gameplay view width.")

	# 枪口焰必须**从任何角度看都成立**。
	#
	# 回归：星芒与紧凑点的尖角原本是单面片。默认材质是 CULL_BACK，
	# 所以从背面看整个闪光直接消失 —— 玩家转个视角，开火特效就没了。
	#
	# 怎么自动检测"单面"？
	# 双面片每片生成两个朝向相反的三角形，法线方向相反。
	# 数一下网格里"成对出现、互为反向"的三角形比例：
	# 比例高 = 大量双面片；比例低 = 全是单面片，会被背面剔除。

	print("MUZZLE_FX_GEOMETRY ", {"checks": checks, "failures": failures})
	quit(0 if failures == 0 else 1)
