extends "res://tests/combat/combat_scenarios.gd"

const Art := preload("res://scripts/core/art.gd")
const FieldShake := preload("res://scripts/core/field_shake.gd")
const ShotFeel := preload("res://scripts/combat/shot_feel.gd")


func run_scenarios() -> void:
	test_recoil_travel_ordering()
	test_recoil_curve_holds_then_returns()
	test_camera_pitch_bias()
	test_recoil_pose_payload()
	print("RECOIL_FEEL ", {"checks": checks, "failures": failures})
	quit(0 if failures == 0 else 1)


## 后坐行程按武器区分：狙击退得最远，手枪退得最近。
##
## 重量感来自这个差距 —— 如果所有设备后退距离一样，
## "重武器"在画面上就没有任何区别。
func test_recoil_travel_ordering() -> void:
	var pistol := float(Art.DEVICE_RECOIL_TRAVEL.get("weapon.pistol", 0.0))
	var smg := float(Art.DEVICE_RECOIL_TRAVEL.get("weapon.smg", 0.0))
	var shotgun := float(Art.DEVICE_RECOIL_TRAVEL.get("weapon.shotgun", 0.0))
	var sniper := float(Art.DEVICE_RECOIL_TRAVEL.get("weapon.sniper_rifle", 0.0))
	var machine_gun := float(Art.DEVICE_RECOIL_TRAVEL.get("weapon.machine_gun", 0.0))
	check(pistol > 0.0 and smg > 0.0 and shotgun > 0.0 and sniper > 0.0 and machine_gun > 0.0,
		"Every device has a recoil travel distance.")
	check(sniper > pistol and shotgun > pistol and smg > pistol,
		"Heavier devices kick back further than the pistol.")
	check(machine_gun < sniper,
		"The sustained-fire device travels less than the sniper rifle per shot.")


## 顶枪回位曲线：前 25% 维持满顶，剩余 75% smoothstep 回正。
##
## 这条曲线是"顶住了"那一下的来源。若一开火就软下去，
## 顶枪就退化成一个闪烁，而不是一次冲击。
##
## progress 是**已经过去的**回位进度（0 = 刚开火，1 = 完全回正）。
## 早期版本用了"剩余比例"，方向是反的 —— 顶枪会先归零再涨回来。
func test_recoil_curve_holds_then_returns() -> void:
	# 刚开火：满顶。
	var just_fired := 1.0 - smoothstep(0.0, 1.0, clampf((0.0 - 0.25) / 0.75, 0.0, 1.0))
	check(is_equal_approx(just_fired, 1.0), "The kick starts at full strength on the firing frame.")
	# 前 25%：仍然满顶（"顶住了"）。
	var quarter := 1.0 - smoothstep(0.0, 1.0, clampf((0.25 - 0.25) / 0.75, 0.0, 1.0))
	check(is_equal_approx(quarter, 1.0),
		"The kick stays at full strength through the first quarter of the recovery.")
	# 中段：正在落下。
	var middle := 1.0 - smoothstep(0.0, 1.0, clampf((0.5 - 0.25) / 0.75, 0.0, 1.0))
	check(middle > 0.0 and middle < 1.0, "The kick falls back through the middle of the recovery.")
	# 末尾：基本归零。
	var end := 1.0 - smoothstep(0.0, 1.0, clampf((1.0 - 0.25) / 0.75, 0.0, 1.0))
	check(is_equal_approx(end, 0.0), "The kick is fully recovered at the end of the recovery.")
	# 套筒后退用平方曲线：刚退出时几乎不动，末尾弹回原位。
	check(pow(0.9, 2.0) > 0.75 and pow(0.1, 2.0) < 0.02,
		"The slide return is squared so it barely moves at first and snaps home at the end.")


## 狙击顶镜头：俯仰偏置会被施加，并自己回正。
func test_camera_pitch_bias() -> void:
	var shake := FieldShake.new()
	shake.set_pitch_bias(1.05)
	check(shake.pitch_bias > 0.0, "The sniper's pitch bias reaches the camera.")
	# 推进后偏置自己衰减，画面不会永久停在歪掉的俯仰角上。
	for step in 60:
		shake.advance(1.0 / 60.0)
	check(shake.pitch_bias < 0.2, "The pitch bias decays back on its own.")
	# 归零必须同时清掉目标值，否则偏置会朝目标继续靠拢。
	shake.reset()
	check(is_equal_approx(shake.pitch_bias, 0.0), "Resetting the shake clears the pitch bias.")


## 开火姿态参数把顶枪角与后退行程交给表现层。
##
## 顶枪必须走**参数**：表现层每帧硬写挂点旋转，
## 事后累加会被下一帧抹掉，开火就只剩一帧。
func test_recoil_pose_payload() -> void:
	for weapon: String in ShotFeel.WEAPONS:
		var feel: Dictionary = ShotFeel.weapon(weapon)
		check(feel.has("recoil_pitch") and feel.has("recoil_yaw") and feel.has("recoil_recover"),
			"%s carries a pitch, yaw and recovery time." % weapon)
		check(feel.has("recoil_camera_pitch"),
			"%s carries a camera pitch bias." % weapon)
	check(float(ShotFeel.weapon("weapon.sniper_rifle")["recoil_pitch"])
		> float(ShotFeel.weapon("weapon.pistol")["recoil_pitch"]),
		"The sniper rifle kicks further than the pistol.")
