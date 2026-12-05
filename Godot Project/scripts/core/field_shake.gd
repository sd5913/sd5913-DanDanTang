extends RefCounted

# 创伤值镜头震动。
#
# 模型：事件累加 trauma[0,1]，每帧线性衰减，实际位移 = trauma²。
# 平方曲线让小事件几乎不晃、大事件很猛，且震动总能自行结束。
#
# 约束：只输出位移偏移，由调用方加到 camera.position。
# 绝不写回 camera_lead（否则鼠标静止后画面永久漂移）。
#
# 无障碍：low_shake 时 trauma 输出按比例缩减，并完全关闭 roll（防晕眩）。

const DECAY_PER_SECOND := 1.85     # trauma 从 1 到 0 约需 0.54s
const MAX_OFFSET := 0.052          # 约 3.2 px @720p（16.2m 视野宽）
const MAX_ROLL_DEGREES := 1.6
const PITCH_DECAY_PER_SECOND := 4.2  # 俯仰偏置回正速度
const PITCH_RESPONSE := 14.0        # 俯仰偏置的跟随速度

var trauma := 0.0
var scale := 1.0                   # 无障碍缩放：low_shake 时为 0.30
var roll_enabled := true
var _time := 0.0
var _seed := 0.0
# 相机俯仰偏置（度）。狙击的"顶镜头"来自这里。
var pitch_bias := 0.0
var _pitch_target := 0.0


## 累加创伤值。amount 为 0..1，超出上限的部分被丢弃。
func add(amount: float) -> void:
	if amount <= 0.0:
		return
	trauma = minf(1.0, trauma + amount)


## 每渲染帧推进。delta 为渲染帧时间（秒）。
func advance(delta: float) -> void:
	_time += delta
	trauma = maxf(0.0, trauma - DECAY_PER_SECOND * delta)
	# 俯仰偏置向目标靠拢，目标本身每帧衰减 —— 狙击的"顶镜头"会自己回正。
	_pitch_target = maxf(0.0, _pitch_target - PITCH_DECAY_PER_SECOND * delta)
	pitch_bias = lerpf(pitch_bias, _pitch_target, 1.0 - exp(-PITCH_RESPONSE * delta))


## 设置相机俯仰偏置（度）。用于狙击顶镜头。
func set_pitch_bias(degrees: float) -> void:
	_pitch_target = maxf(_pitch_target, degrees)
	pitch_bias = maxf(pitch_bias, degrees)


## 当前应施加的位移偏移（世界米）。
func offset() -> Vector3:
	if trauma <= 0.0 or scale <= 0.0:
		return Vector3.ZERO
	# 平方曲线：小创伤几乎不晃，大创伤接近满幅。
	var shake := trauma * trauma
	# 用多频正弦叠加，避免 rand() 每帧刷新造成的"蜂鸣感"。
	var t := _time
	var x := sin(t * 47.0 + _seed) * 0.55 + sin(t * 91.0 + _seed * 2.1) * 0.45
	var y := sin(t * 53.0 + _seed * 1.7) * 0.55 + sin(t * 103.0 + _seed) * 0.45
	var z := sin(t * 41.0 + _seed * 2.9) * 0.55 + sin(t * 79.0 + _seed * 1.3) * 0.45
	return Vector3(x, y, z) * (MAX_OFFSET * scale) * shake


## 当前应施加的 roll（弧度）。低强度时几乎不产生，避免晕眩。
func roll() -> float:
	if trauma <= 0.0 or not roll_enabled or scale <= 0.0:
		return 0.0
	var shake := trauma * trauma
	return sin(_time * 37.0 + _seed * 1.9) * deg_to_rad(MAX_ROLL_DEGREES) * scale * shake


## 是否正在震动。
func active() -> bool:
	return trauma > 0.0


## 立即清零（暂停、读档、场景切换时）。
func reset() -> void:
	trauma = 0.0
	# 俯仰偏置也必须清零 —— 否则狙击留下的"顶镜头"会带进下一个场景，
	# 而且 pitch_bias 会一直朝 _pitch_target 靠拢，画面停在歪掉的俯仰角上。
	pitch_bias = 0.0
	_pitch_target = 0.0


## 设置无障碍缩放。
func set_accessible(reduced: bool) -> void:
	scale = 0.30 if reduced else 1.0
	roll_enabled = not reduced
