extends RefCounted

# 开火特效的几何生成。**全部程序化生成，不依赖任何外部美术资源。**
#
# 为什么不用贴图/粒子：
#   1. 本项目是 100Hz 确定性 tick + 回放。GPUParticles3D 依赖渲染帧率，会破坏回放一致性。
#   2. 现有美术是程序化低多边形（平面着色 + 墨色勾边）。外部贴图会与风格冲突。
#   3. 无版权/署名风险。
#
# 所有模型都是**一次性建好并缓存**的静态网格，运行时只改变换与缩放。
# 网格本地空间约定：+Z 为枪口朝向（沿弹道方向），原点在枪口。

const Art := preload("res://scripts/core/art.gd")

# 枪口星芒的尖角数量。4 芒是最常见的"星形闪光"读法。
const STAR_POINTS := 4
# 烟团由几片交叉的软片组成，交叉才能从任何角度看都有体积感。
const SMOKE_PLANES := 3
# 枪口特效的整体放大系数。
#
# 实战相机的视野宽 16.2m。按真实尺寸（约 0.2m）的枪口焰在屏幕上
# 只有二十几个像素，看起来就是"一点亮斑"，完全没有开火的存在感。
# 所以这里的几何是**表现尺度**，不是物理尺度 ——
# 就像动画里的枪口焰永远比真实的大好几倍。
const MUZZLE_SCALE := 2.8


## 一片双面片。
##
## 普通 quad() 只生成一个朝向的面片。配合默认的 CULL_BACK 材质，
## 从背面看就是**完全消失** —— 枪口焰会"换个角度就没了"。
##
## 这里把同样的四边形生成两次（反向绕序），让片子从正反两面都能看见。
static func double_quad(model: Art.Geometry, a: Vector3, b: Vector3, c: Vector3, d: Vector3, tint: Color) -> void:
	model.quad(a, b, c, d, tint)
	model.quad(a, d, c, b, tint)


## 枪口星芒闪光。经典的"星形爆闪"——比单个圆锥更像枪口焰。
##
## shape 控制尖角数量：
##   "star"  四芒星（手枪/步枪通用）
##   "lance" 长矛形（狙击枪的细长喷焰）
##   "cone"  宽锥（霰弹枪的双向张口）
##   "dot"   紧凑小点（连发武器）
##
## **所有形状都必须从任何角度看都成立。**
## 早期版本用平面四边形做尖角，从背面看整个闪光会消失。
## 现在尖角是双面片 + 实心锥体，绕任意轴旋转都能读到形状。
static func muzzle_flash_mesh(shape: String, tint: Color, core: Color) -> ArrayMesh:
	var model := Art.Geometry.new()
	match shape:
		"lance":
			# 狙击：细长向前的一束喷焰，带两道侧向细刺。
			model.tube(Vector3.ZERO, Vector3(0, 0, -0.30), 0.026, core, 6, 0.18)
			model.tube(Vector3(0, 0, -0.03), Vector3(0, 0, -0.15), 0.052, tint, 6, 0.12)
			for side: float in [-1.0, 1.0]:
				model.tube(Vector3(0, 0, -0.02), Vector3(side * 0.075, side * 0.028, -0.13), 0.012, tint, 4, 0.2)
		"cone":
			# 霰弹：宽而短的张口，外加一层更淡的外焰。
			# 所有顶点必须留在 z <= 0 —— 枪口焰不能穿到枪身后方。
			# 侧向尖刺要足够靠前，否则管状体的斜截面会溢出到 z > 0。
			model.tube(Vector3(0, 0, -0.030), Vector3(0, 0, -0.135), 0.088, core, 7, 0.30)
			model.tube(Vector3(0, 0, -0.030), Vector3(0, 0, -0.175), 0.125, tint, 7, 0.16)
			for side: float in [-1.0, 1.0]:
				model.tube(Vector3(0, 0, -0.055), Vector3(side * 0.115, 0.0, -0.105), 0.026, tint, 5, 0.2)
		"dot":
			# 连发武器的紧凑小点：一枚短促的圆斑 + 一圈更短的尖刺。
			# 它必须明显小于星形 —— 连发时画面会叠满闪光，小一点才不糊。
			model.tube(Vector3(0, 0, -0.010), Vector3(0, 0, -0.058), 0.040, core, 6, 0.45)
			for index in 4:
				var angle := TAU * float(index) / 4.0 + PI * 0.25
				var axis := Vector2.from_angle(angle)
				var tip := Vector3(axis.x * 0.062, axis.y * 0.062, -0.024)
				var wide := Vector3(-axis.y * 0.020, axis.x * 0.020, 0.0)
				# 双面片：从正面和背面都看得见这根刺。
				double_quad(model, Vector3(0, 0, -0.008), Vector3(wide.x, wide.y, -0.008),
					Vector3(tip.x, tip.y, tip.z), Vector3(-wide.x, -wide.y, -0.008), tint)
		_:
			# 星形：一圈向外的尖角，中心一圈实心。
			# 尖角半径刻意小于霰弹的宽口 —— 星形要显得"聚拢"，宽口要显得"张开"。
			for index in STAR_POINTS:
				var angle := TAU * float(index) / float(STAR_POINTS) + PI * 0.25
				var axis := Vector2.from_angle(angle)
				var tip := Vector3(axis.x * 0.108, axis.y * 0.108, -0.035)
				var wide := Vector3(-axis.y * 0.030, axis.x * 0.030, 0.0)
				# 双面片 + 一根实心细刺：两者叠加，从任何角度都读得到星形。
				double_quad(model, Vector3(0, 0, -0.012), Vector3(wide.x, wide.y, -0.012),
					Vector3(tip.x, tip.y, tip.z), Vector3(-wide.x, -wide.y, -0.012), tint)
				# 实心刺的起点必须够靠前 —— tube() 的斜截面会让顶点溢出起点。
				model.tube(Vector3(0, 0, -0.020), tip, 0.011, tint, 4, 0.25)
			model.tube(Vector3.ZERO, Vector3(0, 0, -0.075), 0.046, core, 7, 0.42)
	return scaled_mesh(model, MUZZLE_SCALE)


## 枪口药烟。由几片交叉的软片组成，交叉后从任何角度看都有体积。
##
## tint 需要 alpha，材质走 vertex_color_use_as_albedo。
static func muzzle_smoke_mesh(tint: Color) -> ArrayMesh:
	var model := Art.Geometry.new()
	for index in SMOKE_PLANES:
		var angle := TAU * float(index) / float(SMOKE_PLANES)
		var axis := Vector2.from_angle(angle)
		# 每片烟是一块宽而短的软片。三片交叉成一个近似球体的壳，
		# 加上中心再补两片小片，中心才不会看起来是空的。
		var reach := 0.150
		var half := Vector3(-axis.y * reach, axis.x * reach, 0.0)
		var up := Vector3(0.0, 0.0, 0.105)
		var center := Vector3.ZERO + Vector3(0, 0, 0.020)
		# 双面片：烟团从任何角度看都要在。单面片会有一半角度直接消失。
		double_quad(model, center - half + up, center + half + up,
			center + half * 0.40 - up, center - half * 0.40 - up, tint)
	# 中心补两片朝前的浓烟核，让中心有实心感。
	for index in 2:
		var angle := TAU * float(index) / 2.0
		var axis := Vector2.from_angle(angle)
		var reach := 0.085
		var half := Vector3(-axis.y * reach, axis.x * reach, 0.0)
		double_quad(model, Vector3(-half.x, -half.y, 0.055), Vector3(half.x, half.y, 0.055),
			Vector3(half.x * 0.5, half.y * 0.5, -0.045), Vector3(-half.x * 0.5, -half.y * 0.5, -0.045), tint)
	return scaled_mesh(model, MUZZLE_SCALE)


## 枪口冲击环。沿弹道方向的扁环，扩散快、消失快。
##
## 与 pulse() 的地面环不同，这个是**立在枪口、朝向目标**的环，
## 视觉上是"空气被推开"，而不是"地面泛起涟漪"。
##
## 环要**小**。它标的是枪口位置，不是"我打中了那边"。
## 基础半径 0.045（× MUZZLE_SCALE 后 0.126m），
## 再乘扩张系数，峰值约 0.3m —— 略大于一个墙格，肉眼能看见但不会糊住画面。
static func muzzle_ring_mesh(tint: Color) -> ArrayMesh:
	var model := Art.Geometry.new()
	# 用六段细管拼一个环，平面朝向 +Z。
	var radius := 0.045
	for index in 8:
		var angle := TAU * float(index) / 8.0
		var next := TAU * float(index + 1) / 8.0
		var a := Vector3(cos(angle) * radius, sin(angle) * radius, 0.0)
		var b := Vector3(cos(next) * radius, sin(next) * radius, 0.0)
		model.tube(a, b, 0.0055, tint, 4, 1.0)
	return scaled_mesh(model, MUZZLE_SCALE)


## 枪口余烬/火星簇。沿弹道向前散开的细长碎片。
##
## count 决定火星数量，spread 决定散开的角度范围。
##
## 火星要**细**。粗火星在实战视野下会变成一根根粗棍子，
## 看起来像"射出的长矛"而不是溅出的火星。
## 所以这里用细管（半径 0.0042/0.0058），长度也压到 0.055–0.075。
static func muzzle_ember_mesh(count: int, tint: Color, core: Color) -> ArrayMesh:
	var model := Art.Geometry.new()
	for index in count:
		# 用固定的黄金角散布，避免随机数破坏回放一致性。
		var angle := TAU * float(index) / float(maxi(count, 1)) * 1.61803 + float(index) * 0.41
		var lift := -0.34 + 0.68 * float(index % 3) / 2.0
		var axis := Vector2.from_angle(angle)
		var length := 0.055 + 0.020 * float(index % 2)
		var start := Vector3(axis.x * 0.012, axis.y * 0.012, -0.012)
		var end := Vector3(axis.x * 0.036, axis.y * 0.036 + lift * 0.013, -length)
		model.tube(start, end, 0.0042, tint, 4, 0.2)
		# 每颗火星的根部有一小段更亮的芯。
		model.tube(start, start.lerp(end, 0.42), 0.0058, core, 4, 0.35)
	return scaled_mesh(model, MUZZLE_SCALE)


## 枪口焰的"药饼"辉光。极短的一个亮盘，强化"火药点燃"的瞬间。
static func muzzle_bloom_mesh(tint: Color) -> ArrayMesh:
	var model := Art.Geometry.new()
	var radius := 0.046
	for index in 6:
		var angle := TAU * float(index) / 6.0
		var next := TAU * float(index + 1) / 6.0
		var a := Vector3(cos(angle) * radius, sin(angle) * radius, -0.004)
		var b := Vector3(cos(next) * radius, sin(next) * radius, -0.004)
		model.tube(a, b, 0.0125, tint, 4, 1.0)
	return scaled_mesh(model, MUZZLE_SCALE)


## 枪口残留烟的"余烟"——比主烟更小、更淡、飘得更远。
static func muzzle_wisp_mesh(tint: Color) -> ArrayMesh:
	var model := Art.Geometry.new()
	for index in 3:
		var offset := Vector3(0.0, 0.0, -0.10 * float(index))
		var radius := 0.030 + 0.012 * float(index)
		for side in 4:
			var angle := TAU * float(side) / 4.0 + float(index) * 0.5
			var next := TAU * float(side + 1) / 4.0 + float(index) * 0.5
			var a := Vector3(cos(angle) * radius, sin(angle) * radius, 0.0) + offset
			var b := Vector3(cos(next) * radius, sin(next) * radius, 0.0) + offset
			model.tube(a, b, 0.0075, tint, 4, 1.0)
	return scaled_mesh(model, MUZZLE_SCALE)


## 把生成好的几何整体放大。
##
## 枪口特效需要"表现尺度"而不是"物理尺度" —— 见 MUZZLE_SCALE 的说明。
## 这里直接改写顶点，法线保持不变（等比缩放不改变法线方向）。
static func scaled_mesh(model: Art.Geometry, factor: float) -> ArrayMesh:
	if not is_equal_approx(factor, 1.0):
		for index in model.vertices.size():
			model.vertices[index] *= factor
	return model.mesh()
