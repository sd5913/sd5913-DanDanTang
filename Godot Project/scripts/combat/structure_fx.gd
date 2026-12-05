extends RefCounted

# 建筑物受击的特效几何。**全部程序化生成。**
#
# 与敌人受击（combat_visuals 的碎屑）的区别：
#   敌人 → 肉/布/甲的碎裂，强调"生物被击中"
#   建筑 → 材质崩解，强调"结构被破坏"
#
# 材质语言：
#   wood   木屑 + 顺纹裂片（长条、顺木纹方向飞）
#   cloth  布料鼓包 + 纤维絮（软、小、飘）
#   device 金属火花 + 掉漆片（硬、亮、弹开）
#   metal  装甲板凹陷 + 火星（最硬，反弹角大）
#   glass  玻璃碎片（锐利细长、透明感高）
#   paper  纸屑（薄片、轻、飘忽）
#   water  水花（短促、散开）
#   coffee 咖啡液滴（圆润、粘稠）
#   gear   齿轮崩齿（方块 + 火星）
#   prism  棱镜碎晶（几何切面、彩色泛光）

const Art := preload("res://scripts/core/art.gd")


## 材质崩解的碎片模型。
##
## kind 决定形状语言，chips 决定碎片数，tint 是主色。
static func spall_mesh(kind: String, chips: int, tint: Color) -> ArrayMesh:
	var model := Art.Geometry.new()
	var ink := Color("38241d")
	for index in chips:
		# 黄金角散布，确定性且分布均匀。
		var angle := TAU * float(index) / float(maxi(chips, 1)) * 2.39996
		var axis := Vector2.from_angle(angle)
		match kind:
			"wood":
				# 顺纹长裂片：沿一个方向拉长，像木头被劈开。
				spall_shard(model, axis * 0.15, angle, Vector2(0.34, 0.046), tint, ink)
			"cloth":
				# 纤维絮：更小更钝，边缘软。
				spall_shard(model, axis * 0.14, angle, Vector2(0.11, 0.095), tint, ink)
			"device", "metal":
				# 掉漆片：硬质小方块。
				spall_shard(model, axis * 0.18, angle, Vector2(0.13, 0.088), tint, ink)
			"glass":
				# 玻璃：锐利细片。比木屑短，但比布料长。
				spall_shard(model, axis * 0.19, angle, Vector2(0.24, 0.026), tint, ink)
			"paper":
				# 纸屑：薄片，宽度极窄。
				spall_shard(model, axis * 0.21, angle, Vector2(0.21, 0.022), tint, ink)
			"water":
				spall_shard(model, axis * 0.17, angle, Vector2(0.12, 0.082), tint, ink)
			"coffee":
				spall_shard(model, axis * 0.16, angle, Vector2(0.11, 0.098), tint, ink)
			"gear":
				# 崩齿：方块加一点厚度。
				spall_shard(model, axis * 0.19, angle, Vector2(0.135, 0.075), tint, ink)
			"prism":
				# 棱镜碎晶：菱形切面。
				spall_shard(model, axis * 0.22, angle, Vector2(0.185, 0.060), tint, ink)
			_:
				spall_shard(model, axis * 0.20, angle, Vector2(0.18, 0.080), tint, ink)
	return model.mesh()


## 一片崩落碎片。外框墨色勾边，内芯亮色。
static func spall_shard(model: Art.Geometry, center: Vector2, angle: float, size: Vector2, fill: Color, ink: Color) -> void:
	var direction := Vector2.from_angle(angle)
	var along := direction * size.x
	var across := Vector2(-direction.y, direction.x) * size.y
	shard_quad(model, center, along, across, 0.0, ink)
	shard_quad(model, center, along * 0.62, across * 0.54, 0.010, fill)


static func shard_quad(model: Art.Geometry, center: Vector2, along: Vector2, across: Vector2, depth: float, tint: Color) -> void:
	var tail := center - along * 0.5
	var crest := center - along * 0.06 + across * 0.5
	var tip := center + along * 0.5
	var lip := center - along * 0.06 - across * 0.5
	model.quad(Vector3(tail.x, tail.y, depth), Vector3(crest.x, crest.y, depth),
		Vector3(tip.x, tip.y, depth), Vector3(lip.x, lip.y, depth), tint)


## 金属/齿轮的火星。撞上硬表面时向四周迸出的亮屑。
##
## 与枪口火星不同：这里没有方向性，是**各向同性**的散射。
static func spark_burst_mesh(count: int, tint: Color, core: Color) -> ArrayMesh:
	var model := Art.Geometry.new()
	for index in count:
		var angle := TAU * float(index) / float(maxi(count, 1)) * 2.39996
		var axis := Vector2.from_angle(angle)
		var length := 0.055 + 0.030 * float(index % 3) / 2.0
		var start := Vector3(axis.x * 0.012, axis.y * 0.012, 0.0)
		var end := Vector3(axis.x * length, axis.y * length, 0.028 * float(index % 2))
		model.tube(start, end, 0.0075, tint, 4, 0.18)
		model.tube(start, start.lerp(end, 0.45), 0.0105, core, 4, 0.30)
	return model.mesh()


## 材质粉尘。撞击瞬间扬起的细颗粒云。
static func dust_puff_mesh(count: int, tint: Color) -> ArrayMesh:
	var model := Art.Geometry.new()
	for index in count:
		var angle := TAU * float(index) / float(maxi(count, 1)) * 2.39996
		var axis := Vector2.from_angle(angle)
		var radius := 0.030 + 0.022 * float(index % 3) / 2.0
		var center := Vector3(axis.x * radius, axis.y * radius * 0.55, 0.026 * float(index % 2))
		var size := 0.021 + 0.010 * float(index % 2)
		model.block(center, Vector3(size, size * 0.82, size), tint, 0.30)
	return model.mesh()


## 墙面/桌面的弹着烧痕。持久留在表面上的暗色污迹。
##
## 这是"弹痕"而不是"碎片"—— 它不飞散，而是贴在受击面上。
static func scorch_mark_mesh(tint: Color) -> ArrayMesh:
	var model := Art.Geometry.new()
	# 不规则的一团，用几片不同大小的扁块叠出来。
	model.block(Vector3(0, 0, 0), Vector3(0.085, 0.080, 0.006), tint, 0.42)
	model.block(Vector3(0.026, 0.018, 0.002), Vector3(0.058, 0.052, 0.006), tint, 0.40)
	model.block(Vector3(-0.024, -0.020, 0.002), Vector3(0.050, 0.046, 0.006), tint, 0.40)
	model.block(Vector3(0.008, -0.030, 0.001), Vector3(0.034, 0.030, 0.006), tint, 0.38)
	return model.mesh()


## 结构崩解时扬起的建筑尘（大颗粒、灰白、向上飘）。
static func rubble_dust_mesh(count: int, tint: Color) -> ArrayMesh:
	var model := Art.Geometry.new()
	for index in count:
		var angle := TAU * float(index) / float(maxi(count, 1)) * 2.39996
		var axis := Vector2.from_angle(angle)
		var radius := 0.055 + 0.040 * float(index % 3) / 2.0
		var center := Vector3(axis.x * radius, 0.020 + 0.024 * float(index % 2), axis.y * radius)
		var size := 0.030 + 0.016 * float(index % 2)
		model.block(center, Vector3(size, size * 0.70, size), tint, 0.20)
	return model.mesh()


## 受击瞬间的高光"亮点"。贴在表面上的一枚小亮斑。
##
## 与枪口辉光不同，这个是**朝着相机**的一枚亮圆，
## 作用是让"打到了"这件事在那一瞬间无法被忽略。
static func hit_glint_mesh(tint: Color) -> ArrayMesh:
	var model := Art.Geometry.new()
	var radius := 0.030
	for index in 6:
		var angle := TAU * float(index) / 6.0
		var next := TAU * float(index + 1) / 6.0
		var a := Vector3(cos(angle) * radius, sin(angle) * radius, 0.0)
		var b := Vector3(cos(next) * radius, sin(next) * radius, 0.0)
		model.tube(a, b, 0.0105, tint, 4, 1.0)
	return model.mesh()
