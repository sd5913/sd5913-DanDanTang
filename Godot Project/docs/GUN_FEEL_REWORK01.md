# 枪械打击感设计方案 (GUN_FEEL_REWORK01)

> 状态：设计稿（未实现）
> 适用范围：`Godot Project/scripts/combat/combat.gd`、`combat_visuals.gd`、`core/field_feedback.gd`、`core/art.gd`、`core/main.gd`
> 约束：**不改动任何战斗规则数值**（伤害、cooldown_ticks、弹匣、射程、弹丸数、击退逻辑一律保持原样）。本方案只新增"表现层"。

---

## 0. 结论摘要（TL;DR）

现有代码已经有相当完整的视觉与听觉资产，但**四层反馈中缺了"玩家自身感受"这一环**：

| 反馈层 | 现状 | 缺失 |
|---|---|---|
| 视觉（枪口闪光/曳光/命中碎片） | 已有且质量不错 | 缺分级权重；`low_flash` 一刀切关闭代价过大 |
| 听觉 | 已有程序化音色 | 单层音色，无低频冲击层/尾音层；枪声与画面错 1 帧 |
| 物理（后座动画） | 只有 Slide 后座 | 枪口不上扬、不顶玩家、不影响下一次瞄准 |
| **镜头** | **完全没有** | 开火无震屏；`field_feedback.camera_offset()` 是死代码 |

**本方案的核心主张**：打击感的本质不是"加更多特效"，而是**让玩家的操作产生物理后果**。
一次开枪应当让玩家感受到三件事同时发生：
1. **枪把自己顶了一下**（后坐顶枪 → 视野上抬 → 需要手动压枪）
2. **画面被撞了一下**（镜头震动 → 世界坐标系抖动）
3. **声音有重量**（分层音效 → 低频冲击 + 高频爆裂 + 空间尾音）

这三件事必须**分层分级**：手枪轻、狙击重、霰弹散、机枪密。分级维度见 §4。

---

## 1. 现有射击链路（实现基线）

```
main.gd:_input / _unhandled_input
   └─> pending_shot = {aim_world, aim_mining, aim_yaw, input_usec}
        └─> physics_step()  (固定 100Hz, TICK_SECONDS = 0.01)
             └─> combat.step(run, input)
                  └─> combat.step_weapon()
                       ├─ 冷却/装填判定 (state.shot_until)
                       ├─ player_shot_path() → _trace_player_shot()  (枪口点起算, 遮挡检测)
                       ├─ fire_ray()
                       │    ├─ _find_player_contact()   → shot.hit_id / shot.impact
                       │    ├─ _apply_player_contact()  → 扣血 + 决定 impact_cue
                       │    └─ _draw_player_ray() → visuals.shot(shot)   ← 视觉在此
                       └─ player_shot_resolved.emit(shot)
                            └─> field_feedback.shot(event)              ← 听觉/后座动画在此
```

**关键时序事实**（决定了后面所有同步方案）：

- `visuals.shot()` 在 `field_feedback.shot()` **之前**执行 → 画面先出，声音后到。两者相差同一物理步内，但**音画在同一渲染帧内是错开的**（Godot 音频混合在帧末）。
- `TICK_SECONDS = 0.01` → 1 tick = 10ms。10 tick = 100ms = 一发 SMG 的射速间隔。
- 相机更新在 `_process()` 的 `update_field_camera()`，即**渲染帧率**，与 100Hz 物理步解耦。
- 摄像机为正交/透视可切（`configure_field_camera`），俯角 53°，方位 35°，宽 16.2。

### 1.1 已有的反馈资产清单（设计时必须复用，不得重复造）

| 资产 | 位置 | 复用方式 |
|---|---|---|
| 枪口闪光 `flash_model()` | `combat_visuals.gd:793` | 加分级参数 |
| 曳光 `tracer()` | `combat_visuals.gd:1264` | 已有 5 枪分色分粗细 |
| 身体命中 3 帧动画 `body_hit` | `combat_visuals.gd:814` | 已有 |
| 受击挤压缩放 `PLAYER_REACTION_TICKS` | `combat_visuals.gd:28` | 已有 |
| 材质撞击火花 | `combat_visuals.gd:804` | 已有 7 种 cue |
| 伤害数字 `damage_text()` | `combat_visuals.gd:1322` | 已有 |
| 5 枪程序化音色 | `field_feedback.gd:115` | 需分层 |
| 7 种材质撞击音 | `field_feedback.gd:154` | 已有 |
| 优先级抢占 + SMG 节流 | `field_feedback.gd:230` | 已有，勿破坏 |
| Slide 后座动画 `recoil_weapon()` | `art.gd:326` | 已有 |
| `camera_offset()` 死代码 | `field_feedback.gd:269` | **本次启用** |
| `low_shake` 选项 | `main.gd:1276` | **本次接入** |
| `low_flash` 选项 | `main.gd:1276` | 需降级为"减弱"而非"全关" |

---

## 2. 缺失分析：为什么现在"打起来没劲"

按玩家感知的时间顺序拆解一枪：

| 时刻 | 玩家期望 | 现状 | 差距 |
|---|---|---|---|
| T-0 按下 | 明确的"我开火了" | Slide 后座动画开始 | ✅ 有，但只有模型内部动画，玩家视角无感 |
| T+0 开火 | 屏幕被撞、枪口跳 | 无 | ❌ **最大缺口** |
| T+0 开火 | 声音有"炸开"感 | 单层音色 | ⚠️ 弱 |
| T+30ms 命中 | 敌人被打飞/闪烁 | 已有挤压缩放+3帧碎片 | ✅ 好 |
| T+30ms 命中 | 世界"顿一下" | 无 | ❌ 缺 Hitstop |
| T+100ms | 枪口还没完全复位，玩家需要压枪 | 枪口纹丝不动 | ❌ 缺顶枪 |
| T+300ms | 声音在空间里衰减 | 无尾音 | ⚠️ 缺 |

**关键洞察**：现有代码把"打击感"理解成了**"打中敌人的时候要有反馈"**（命中反馈做得很好），但缺失了**"开枪的时候自己要有感觉"**（开火反馈）。后者才是枪械类游戏的根基 —— 玩家 90% 的时间在开火，而不是在命中。

---

## 3. 设计方案总览

```
                     ┌───────────────── 开火瞬间 (Fire Event) ─────────────────┐
                     │                                                            │
   武器配置表 ──────>│  ① 后坐顶枪 (Recoil Kick)      ② 镜头震动 (Shake)       │
   (新增)          │     → 枪口上扬 + 屏幕抬升            → 相机位移              │
                     │     → 影响下一次弹道               → 与朝向相关           │
                     │                                                            │
                     └───────────────┬────────────────────────────────────────────┘
                                     │
                    ┌────────────────┴─────────────────┐
                    │                                  │
            ┌───────▼────────┐              ┌─────────▼─────────┐
            │ ④ 分层音效      │              │ ⑤ 打击感分级      │
            │  Low/High/Tail │              │  Light/Heavy/Kill │
            │  尾音+空间衰减  │              │  视觉权重三档     │
            └────────────────┘              └───────────────────┘
```

---

## 4. 武器打击感分级表（核心参数）

这是全案的**单一数据源**。所有震动幅度、顶枪量、音色分层、视觉权重都从这里读。

### 4.1 分级定义

| 档位 | 名称 | 判定 | 玩家体验 |
|---|---|---|---|
| L0 | 轻量 |  pistol / smg / machine_gun | 干净利落，连发不糊屏 |
| L1 | 中量 |  shotgun | 一记闷响，明显推开镜头 |
| L2 | 重量 |  sniper_rifle | 肩上一沉，需要压枪，屏幕被砸 |
| K  | 击杀 | 任意武器命中致命一击 | 额外一层"确认"反馈（不属于重量档） |

> 击杀档是**叠加层**，不是第四个重量档。一发狙击击杀 = L2 开火 + K 确认。

### 4.2 参数总表

> 单位：位移为**世界米**；角度为**度**；时间为**毫秒**（括号内为 tick，1 tick = 10ms）。
> **所有 tick 值必须落在"能被 100Hz 物理步表达"的整数上**，否则震动会抖。

| 参数 | pistol | smg | shotgun | sniper_rifle | machine_gun | 说明 |
|---|---|---|---|---|---|---|
| **镜头震动** | | | | | | |
| `shake_amplitude` (m) | 0.012 | 0.008 | 0.030 | 0.045 | 0.007 | 相机位移的最大幅度 |
| `shake_rotate` (deg) | 0.35 | 0.22 | 0.90 | 1.30 | 0.20 | 相机 roll 抖动 |
| `shake_duration` (ms) | 90 | 60 | 180 | 260 | 55 | 震动总时长 |
| `shake_falloff` | exp | exp | exp | exp | linear | 衰减曲线 |
| `shake_freq` (Hz) | 26 | 30 | 17 | 12 | 32 | 抖动频率，越低越"闷" |
| `shake_axis` | all | all | all | pitch+yaw | all | 狙击带俯仰（顶镜头） |
| **后坐顶枪** | | | | | | |
| `recoil_pitch` (deg) | 0.45 | 0.22 | 1.60 | 2.40 | 0.16 | 枪口上扬角（视觉） |
| `recoil_yaw` (deg) | 0.10 | 0.06 | 0.35 | 0.45 | 0.05 | 随机水平偏移（种子决定，可复现） |
| `recoil_recover` (ms) | 120 | 90 | 240 | 380 | 80 | 回正时间 |
| `recoil_recover_curve` | smooth | smooth | smooth | smooth | linear | 回正曲线 |
| `recoil_camera_pitch` (deg) | 0.18 | 0.09 | 0.65 | 1.05 | 0.07 | **跟随顶枪的相机抬升**（与震动叠加但用不同衰减） |
| `recoil_aim_drift` (m) | 0.00 | 0.00 | 0.00 | 0.00 | 0.00 | **默认 0**：不改弹道，见 §4.3 |
| **音效分层** | | | | | | |
| `shot_low_gain` | 0.90 | 0.72 | 1.20 | 1.35 | 0.80 | 低频冲击层增益（枪口"炸开"） |
| `shot_high_gain` | 0.70 | 0.62 | 0.85 | 0.55 | 0.68 | 高频爆裂层增益（金属/火药） |
| `shot_tail_gain` | 0.18 | 0.12 | 0.34 | 0.52 | 0.14 | 尾音层增益（空间衰减） |
| `shot_tail_decay` (ms) | 90 | 55 | 220 | 340 | 50 | 尾音长度 |
| `shot_pitch_shift` | 1.00 | 1.12 | 0.86 | 0.78 | 0.96 | 音高缩放（低=闷，高=脆） |
| **视觉权重** | | | | | | |
| `flash_size` | 1.00 | 0.66 | 1.12 | 0.90 | 0.76 | 现有值，微调狙击 |
| `flash_ticks` | 6 | 4 | 5 | 6 | 4 | 现有值 |
| `tracer_width` | 0.031 | 0.019 | 0.027 | 0.026 | 0.023 | 现有值 |
| `tracer_ticks` | 7 | 5 | 6 | 10 | 5 | 现有值 |
| `hitstop_ticks` | 0 | 0 | 1 | 2 | 0 | **不实现**，见 §4.3 |

### 4.3 为什么不改弹道 / 不做 Hitstop（决策记录）

这三项在战斗设计中很常见，但在**本项目**中应明确排除：

| 项 | 排除理由 |
|---|---|
| `recoil_aim_drift` 顶枪改弹道 | 本作是**俯视角点击射击**（`aim_world` 由鼠标指向决定），不是 FPS。顶枪若改弹道= 玩家没瞄准也打不准，会破坏"点击即命中"的直觉，直接违背 `player_targeting` / `native_acceptance` 的一堆既有断言（`aim_world` 命中契约）。**顶枪只做视觉与相机抬升，不动 `direction`。** |
| Hitstop | 100Hz 固定步 + `Engine.get_physics_interpolation_fraction()` 插值体系下，全局减速会让 `run.tick` 与渲染帧脱节，破坏 `night_replay` / `night_camera_equiv` 的帧等价断言。Hitstop 是**动作游戏**的解法，本作是**战棋/塔防射击**，收益低、风险高。 |
| 击杀档独立震动 | 击杀已经在 L2 开火震动之后发生，若叠加第三次震动会过抖。击杀改为**声音 + 数字 + 敌人倒地**三重确认（已有 `enemy_fall` + `impact.kill` 音色 + 伤害数字），不重复震动。 |

> **本方案严格遵守"保持现有战斗规则不变"的约束**：所有新参数只影响相机、模型、音色，不触碰 `Rules.WEAPONS`、`Rules.ENEMIES`、命中判定与伤害计算。

---

## 5. 模块一：镜头震动（Shake）

### 5.1 设计原则

1. **位移而非旋转为主**。正交相机下，微小的世界位移 = 清晰的画面抖动，且不破坏瞄准（玩家看到的世界没变，只是相机晃了）。
2. **震屏不能影响瞄准输入**。震动只改 `camera.position`，**绝不改 `camera.transform` 的朝向基准**，也不改 `aim_world`。
3. **震动幅度与"枪口到目标的距离"无关**，只与武器有关 —— 简化规则，易调。
4. **震动在渲染帧更新**（`_process`），不在物理步更新。因为相机本身是渲染帧驱动的。

### 5.2 实现路径

#### 5.2.1 新增 `scripts/core/field_shake.gd`

```gdscript
extends RefCounted
# 镜头震动器。纯表现层，不参与任何规则判定。
#
# 设计约束（务必保持）：
#  - 只输出一个 world-space 位移偏移量，由调用方加到 camera.position 上。
#  - 不修改相机朝向，不修改瞄准点，不写回任何 run/state 数据。
#  - 所有时长以 tick(10ms) 为单位表达，保证在 100Hz 物理步上可稳定复现。

const TICK_SECONDS := 0.01

var _offset := Vector3.ZERO      # 当前应施加的位移偏移
var _roll := 0.0                 # 当前应施加的 roll（弧度）
var _elapsed := 0.0              # 已播放时间(秒)
var _duration := 0.0             # 本次震动总时长(秒)
var _amplitude := 0.0            # 位移幅度(米)
var _rotate := 0.0               # roll 幅度(弧度)
var _frequency := 26.0           # 抖动频率(Hz)
var _seed := 0                   # 抖动种子，保证可复现
var _pitch_bias := 0.0           # 俯仰偏置(狙击顶镜头用)

## 触发一次震动。
## spec 取自武器打击感分级表，键名见 §4.2。
func fire(spec: Dictionary) -> void:
	_amplitude = float(spec.get("shake_amplitude", 0.0))
	_rotate = deg_to_rad(float(spec.get("shake_rotate", 0.0)))
	_duration = float(spec.get("shake_duration", 0)) * 0.001
	_frequency = float(spec.get("shake_freq", 26.0))
	_pitch_bias = deg_to_rad(float(spec.get("shake_camera_pitch", 0.0)))
	# 叠加而非覆盖：多发快速射击时震动会累积但被总幅度钳制。
	_amplitude = minf(_amplitude + _offset.length(), _amplitude * 1.6)
	_elapsed = 0.0
	_seed = (int(spec.get("shake_seed", 0)) * 7919 + 13) & 0xffff

## 每渲染帧推进。delta 为渲染帧时间(秒)。
func advance(delta: float) -> void:
	if _duration <= 0.0:
		_offset = Vector3.ZERO
		_roll = 0.0
		return
	_elapsed += delta
	if _elapsed >= _duration:
		_duration = 0.0
		_offset = Vector3.ZERO
		_roll = 0.0
		return
	var t := _elapsed / _duration
	# 指数衰减：开头最猛，快速归零，避免"回弹两次"的廉价感。
	var falloff := pow(1.0 - t, 2.2)
	var phase := _elapsed * _frequency
	# 用两个不同频率的正弦叠加，得到不规则但连续、无随机跳变的抖动。
	var wobble_x := sin(phase * TAU + float(_seed))
	var wobble_y := sin(phase * TAU * 1.37 + float(_seed) * 0.7)
	var wobble_z := sin(phase * TAU * 0.83 + float(_seed) * 1.3)
	_offset = Vector3(wobble_x, wobble_y + _pitch_bias * 3.0, wobble_z) * _amplitude * falloff
	_roll = sin(phase * TAU * 1.11 + float(_seed)) * _rotate * falloff

## 当前应施加的位移偏移(世界空间, 米)。
func offset() -> Vector3:
	return _offset

## 当前应施加的 roll(弧度)。
func roll() -> float:
	return _roll

## 是否正在震动。
func active() -> bool:
	return _duration > 0.0
```

#### 5.2.2 接入 `main.gd`

在 `update_field_camera()` 末尾接入：

```gdscript
func update_field_camera(delta: float, mouse: Vector2, pointer_in_field: bool) -> void:
	# ... 原有 look-ahead 计算不变 ...
	var camera_base := _field_camera_follow.smooth_follow(actor.position, delta, paused_sim)
	# 震动偏移叠加在最后，且不参与 look-ahead 反馈回路。
	camera.position = camera_base + field_camera_focus_offset + camera_lead + offsets + _field_shake.offset()
```

> **注意**：震动偏移绝不能加进 `camera_lead`，否则会污染 look-ahead 的插值状态，导致鼠标静止后画面仍漂移。

#### 5.2.3 触发时机

震动在 **`player_shot_resolved`** 信号回调中触发（即 `field_feedback.shot()` 内），而不是在 `combat.step_weapon()` 内。理由：
- `player_shot_resolved` 已经携带了 `weapon` 字段，且是所有消费者（`field_feedback` / `observer` / 测试）的统一入口。
- 保证"只有真正开出去的一枪才震动"——被冷却/装填挡下的输入不产生震动。

### 5.3 震动与 `low_shake` 选项

`low_shake` 目前只影响 HUD 红框抖动。本次扩展为**全局减弱**：

| 模式 | 行为 |
|---|---|
| 正常 | 100% 幅度 |
| `low_shake` 开启 | 幅度 × 0.35，roll × 0.3，频率不变（保持"闷"感而非"抖"感） |

`low_shake` 不完全关闭震动，理由：完全关闭会让"开火有反馈"这件事本身消失，是比"震动太强烈"更严重的问题。

---

## 6. 模块二：后坐顶枪（Recoil Kick）

### 6.1 三层递进

| 层 | 表现 | 实现位置 | 参数 |
|---|---|---|---|
| L1 模型层 | 枪械模型绕枢轴上扬 | `art.gd` 武器节点 rotation | `recoil_pitch` |
| L2 角色层 | 角色整体微微后仰 | `art.gd` 角色节点 | `recoil_pitch * 0.25` |
| L3 相机层 | 相机俯仰抬升 | `field_shake` 的 `_pitch_bias` | `recoil_camera_pitch` |

L1+L3 已足够，L2 作为锦上添花，幅度必须很小（角色是像素风格的低多边形，过度后仰会破坏剪影可读性 —— `impact_visual_test.gd` 对敌人剪影有像素级断言，对玩家也应保持克制）。

### 6.2 恢复曲线

```
顶枪瞬间：pitch = recoil_pitch (100%)
保持：    前 25% 时间维持（体现"顶住了"）
回正：    剩余 75% 用 smoothstep 从 100% → 0%
```

`recoil_recover` 时长映射：
- pistol 120ms / smg 90ms / shotgun 240ms / sniper 380ms / machine_gun 80ms

> 狙击 380ms 的回正意味着：**开完一枪后有 0.38 秒视野是偏的**，这是狙击"重"的来源，且不伤害平衡（因为不改弹道）。

### 6.3 视觉模型上扬的实现

现有 `pose_weapon()` 已经处理了 `mount.rotation.x`（瞄准俯仰）和 `mount.rotation.y`（朝向）：

```gdscript
static func pose_weapon(actor: Node3D, direction: Vector3, travel: float = -1.0) -> void:
	# ... 原有逻辑 ...
	mount.rotation.x = atan2(direction.y, planar.length())
```

**改造点**：`pose_weapon` 计算出的 `rotation.x` 是瞄准角。顶枪应在此基础上**叠加**一个 recoil 偏移量：

```gdscript
# art.gd 新增
static var _recoil_pitch := 0.0   # 当前累积的顶枪角(度)
static var _recoil_yaw := 0.0

## 设置当前武器的顶枪姿态。amount: 0=完全复位, 1=满顶枪。
static func recoil_pitch_weapon(actor: Node3D, id: String, amount: float) -> void:
	var spec := RECOIL_PITCH.get(id, {})
	if spec.is_empty():
		return
	# 见 §4.2 参数表
	...
```

> **实现约束**：`Art` 是纯静态工具类（`extends RefCounted` 的静态方法集合）。顶枪状态应当放在 `field_feedback.gd` 实例上（它已经是实例节点且每帧 `_process`），由它调用 `Art` 的静态方法施加姿态。这样避免静态可变状态污染（`Art` 已被多个系统共用）。

### 6.4 顶枪与 `pose_weapon` 的调用顺序

现有 `field_feedback.shot()` 顺序：

```gdscript
Art.pose_weapon(host.actor, event["direction"], event["travel"])   # 先摆正
Art.recoil_weapon(host.actor, id, 1.0)                              # 再推 Slide
```

改造后：

```gdscript
Art.pose_weapon(host.actor, event["direction"], event["travel"])   # 摆正到瞄准方向
_apply_recoil_pitch(1.0)                                            # 立刻叠加顶枪
Art.recoil_weapon(host.actor, id, 1.0)                              # 推 Slide
```

并在 `_process()` 里推进恢复：

```gdscript
func _process(delta: float) -> void:
	# ... 原有 Slide 回正逻辑 ...
	_advance_recoil_pitch(delta)
```

**关键**：`_advance_recoil_pitch` 每帧都要**重新施加**顶枪角，因为 `pose_weapon()` 会在瞄准变化时重置 `rotation.x`。所以恢复逻辑必须在 `pose_weapon` 之后生效 —— 做法是：`pose_weapon` 内部改为读取一个由 `field_feedback` 注入的"当前顶枪角"。

> **最简实现方案**（推荐，避免侵入 `art.gd` 的静态状态）：
> 在 `field_feedback` 中维护 `recoil_pitch_now: float`，每帧 `_process` 末尾调用
> `Art.pose_weapon(host.actor, _last_direction, _last_travel)` 之后再叠加偏移。
> 但这会重复调用 `pose_weapon`，可能导致武器"抖动"。
>
> **替代方案（更干净）**：给 `Art.pose_weapon` 增加一个可选参数 `recoil_pitch_deg: float = 0.0`，
> 由 `field_feedback` 在调用时传入。`pose_weapon` 内部：
> ```gdscript
> mount.rotation.x = atan2(direction.y, planar.length()) + deg_to_rad(recoil_pitch_deg)
> ```
> `field_feedback` 在 `_process` 中每帧重新调用一次 `pose_weapon` 以刷新顶枪（因为 `_last_direction` 会被缓存）。
> 这也顺带解决了"瞄准变化时顶枪被清零"的问题 —— 顶枪角由 `field_feedback` 独立持有。

---

## 7. 模块三：分层音效

### 7.1 现状问题

`field_feedback.sound_bank()` 用 `make_tone()` 生成**单层**音色：正弦 + 噪声 + 包络。问题：

1. **缺低频冲击**。当前 `pistol_shot` 是 `make_tone(188.0, 0.111, 0.73, 0.67)` —— 188Hz 起振、0.73 的快速衰减，听感是"啪"而不是"砰"。真实枪声的能量集中在 60-120Hz。
2. **缺空间尾音**。`sniper_rifle_shot` 已有两层（1184Hz 高频 + 227Hz 低频），但没有尾音衰减层。
3. **音画错位**。`visuals.shot()`（画面）在 `field_feedback.shot()`（声音）之前，但因为都在同一个物理步内、音频混合在帧末，实际听感是可接受的。**不需要改**。

### 7.2 三层结构

```
枪声 = Low Layer（低频冲击）  +  High Layer（高频爆裂）  +  Tail Layer（空间尾音）
         ↑ 身体的"重"                        ↑ 火药的"脆"          ↑ 空间的"远"
```

### 7.3 各枪三层参数

| 武器 | Low 层 | High 层 | Tail 层 |
|---|---|---|---|
| pistol | 105Hz / 0.11s / grain 0.30 | 640Hz / 0.045s / grain 0.85 | 300Hz→160Hz / 0.09s / 衰减尾 |
| smg | 118Hz / 0.070s / grain 0.26 | 780Hz / 0.030s / grain 0.90 | 220Hz→140Hz / 0.055s |
| shotgun | 88Hz / 0.17s / grain 0.44 | 520Hz / 0.055s / grain 0.92 | 260Hz→120Hz / 0.22s |
| sniper_rifle | 72Hz / 0.24s / grain 0.32 | 1350Hz / 0.028s / grain 0.62 | 200Hz→90Hz / 0.34s |
| machine_gun | 112Hz / 0.068s / grain 0.30 | 820Hz / 0.026s / grain 0.88 | 210Hz→130Hz / 0.050s |

> 所有低频层 `hz` 都低于 130Hz，这是"枪声有重量"的关键频段。

### 7.4 实现方式

复用现有的 `mix_impact()`（已支持多层 + offset + gain）：

```gdscript
"pistol_shot": mix_impact([
	[make_tone(105.0, 0.11, 0.55, 0.30, 271), 0.000, 1.00],   # Low
	[make_tone(640.0, 0.045, 0.58, 0.85, 331), 0.000, 0.72],  # High
	[make_tone(300.0, 0.09, 0.62, 0.18, 391), 0.012, 0.20],   # Tail
]),
```

> `mix_impact` 的 `offset` 参数让 High/Tail 层有 0~12ms 的延迟，这正是真实枪声的"高频先到、低频后补"的物理特性。

### 7.5 播放策略（重要）

`field_feedback` 的 `play_sound()` 已经实现了**限流**（`SOUND_SPACING`）和**独占声道**（`weapon_voice`）。改造时必须保持：

| 规则 | 原因 | 现有代码 |
|---|---|---|
| 枪声独占 `weapon_voice` | 枪声是主角，不能被环境音抢占 | ✅ 已有 |
| 枪声限流 `SOUND_SPACING[id] = 1` | 每 tick 最多一次 | ✅ 已有 |
| 撞击音走 `voices[0]` 预留声道 | 优先级抢占（soil_break/kill） | ✅ 已有 |
| SMG 撞击音节流 `SMG_IMPACT_SPACING = 18` | 防止密集命中糊成一片 | ✅ 已有，**勿改** |
**新增**：三层音色应**预合成为单个 AudioStreamWAV**（用 `mix_impact`），而非三路独立播放。因为：
- `AudioStreamPlayer` 数量有限（当前 4 个 voice + 1 weapon_voice）。
- 预合成可以精确控制层间增益（`shot_low_gain` 等参数）。
- 采样率 22050Hz、长度 < 0.35s，单声道 16bit ≈ 15KB，5 把枪共 ~75KB，完全可接受。

### 7.6 与 `low_flash` / `sfx_volume` 的关系

音效分层**不受** `low_flash` 影响（那是视觉选项）。但 `sfx_volume = 0` 时全部静音 —— 这是现有行为，保持。

**新增可访问性考量**：建议后续增加独立的"枪声强度"选项（本次不实现，因为要动 UI 与 profile schema）。当前用 `sfx_volume` 统一控制即可。

---

## 8. 模块四：打击感分级（视觉权重）

### 8.1 现状问题

`combat_visuals.shot()` 里的 `match weapon:` 分支已经区分了 5 枪的 `trace_color / trace_ticks / trace_width / flash_size / flash_ticks`。但：

1. **`flash_size` 与 `flash_ticks` 是"绝对值"而非"分级"**，无法统一调节。
2. **`low_flash` 一刀切**：`muzzle_flash()` 里 `game.reduce_flash()` 直接 `return false` —— 闪光、曳光、命中碎片**全部消失**。这在光敏敏感上是正确的，但会让"降低闪烁"的用户完全失去开火确认。

### 8.2 分级改造：把绝对值变成相对值

```gdscript
# combat_visuals.gd
# 视觉打击感分级：每枪只存"相对权重"，绝对值由基线推导。
const SHOT_VISUAL := {
	"weapon.pistol":      {"flash": 1.00, "flash_ticks": 6, "tracer": 1.00, "tracer_ticks": 7,  "tracer_width": 1.00, "color": "ffc97b"},
	"weapon.smg":         {"flash": 0.66, "flash_ticks": 4, "tracer": 0.61, "tracer_ticks": 5,  "tracer_width": 0.61, "color": "fff4c9"},
	"weapon.shotgun":     {"flash": 1.12, "flash_ticks": 5, "tracer": 0.87, "tracer_ticks": 6,  "tracer_width": 0.87, "color": "ffcc96"},
	"weapon.sniper_rifle":{"flash": 0.90, "flash_ticks": 6, "tracer": 0.84, "tracer_ticks": 10, "tracer_width": 0.84, "color": "d8edff"},
	"weapon.machine_gun": {"flash": 0.76, "flash_ticks": 4, "tracer": 0.74, "tracer_ticks": 5,  "tracer_width": 0.74, "color": "f6d694"},
}
```

这样：
- 调平衡时改一处基线即可。
- `low_flash` 可以改成"降到 30% 幅度"而不是"完全关闭"。

### 8.3 `low_flash` 的降级策略（建议，但需谨慎）

**当前行为**：`low_flash` → 无枪口闪光、无曳光、命中用 matte chip、无敌人剪影脉冲。

**建议行为**（保留光敏安全，但保留开火确认）：

| 元素 | `low_flash` 关闭 | `low_flash` 开启（现状） | `low_flash` 开启（建议） |
|---|---|---|---|
| 枪口闪光 | 100% | 0% | **40% 幅度，持续 3 tick**（保留"有东西发出去了"的确认） |
| 曳光弹 | 100% | 0% | **保留 100%**（曳光是细线，不是大面积闪光，光敏风险低，且是"我打中了哪"的唯一线索） |
| 命中碎片 | 100% | matte 静态 chip | 不变 |
| 敌人剪影脉冲 | 淡出至象牙白 | 不变 | 不变 |
| 击杀闪烁 | 全屏白 | 无 | 不变 |

> ⚠️ **注意**：现有测试 `impact_visual_test.gd:80` 明确断言：
> ```gdscript
> check(event.impact_fx_queued and not event.flash_queued and not event.tracer_queued,
> 	"Reduced flash keeps one muted contact and suppresses the muzzle flash and tracer.")
> ```
> 如果采纳"建议行为"，**该测试必须同步修改**。这是一个明确的行为变更，需要你确认是否接受。
>
> **保守方案**：本次不动 `low_flash` 语义（保持零风险），仅在 §8.2 做分级重构。`low_flash` 的降级列为 **P2 后续项**。

### 8.4 击杀确认（三重确认）

击杀的反馈已经存在但比较弱。强化方案（不改规则）：

| 层 | 现状 | 建议强化 |
|---|---|---|
| 声音 | `impact.kill` 音色（已有，优先抢占） | 保持；可略微提升 `kill` 的低频 |
| 视觉 | 敌人倒地白痕（`enemy_fall`，24 tick）+ 伤害数字 | **保持** |
| 数字 | 伤害数字弹跳（36 tick） | 建议击杀时数字用**不同颜色**（当前 `forces.gd:2401` 统一 `Color(1.0, 0.61, 0.32)`），如 `Color(1.0, 0.93, 0.72)` 偏白 |

> 数字配色改动会影响 `player_impacts.gd` 之类的断言吗？目前没有对数字颜色的断言（只断言了 `label.text == "2"`）。**安全**。

---

## 9. 实施顺序与工作量

| 阶段 | 内容 | 涉及文件 | 风险 | 预估 |
|---|---|---|---|---|
| **P0** | 镜头震动（新 `field_shake.gd` + `main.gd` 接入 + `field_feedback` 触发 + `low_shake` 接入） | 新增 1 文件，改 3 文件 | 低 | 中 |
| **P0** | 音效分层（`sound_bank()` 改造，用 `mix_impact`） | `field_feedback.gd` | 中（需回归 `impact_audio_test.gd`） | 小 |
| **P1** | 后坐顶枪（`art.gd` 扩参 + `field_feedback` 状态机） | `art.gd`、`field_feedback.gd` | 中（需回归 `native_acceptance`） | 中 |
| **P1** | 视觉分级重构（`SHOT_VISUAL` 表） | `combat_visuals.gd` | 低 | 小 |
| **P2** | 击杀数字配色 | `forces.gd` | 低 | 极小 |
| **P2** | `low_flash` 降级语义 | `combat_visuals.gd` + 测试 | **中（需改测试）** | 小 |

**建议先做 P0 两项** —— 震动和分层音效是投入产出比最高的，能立刻让"开枪"这件事有身体感。

---

## 10. 测试方案

### 10.1 新增测试

建议新增 `tests/combat/gun_feel_test.gd`：

| 测试项 | 断言 |
|---|---|
| 震动触发 | 开火后 `field_shake.active() == true` |
| 震动幅度分级 | sniper 的幅度 > shotgun > pistol > smg |
| 震动衰减 | 震动时长结束后 `offset() == Vector3.ZERO` |
| 震动不污染 look-ahead | 开火后 `camera_lead` 不变 |
| `low_shake` | 开启时幅度 ≤ 正常值的 0.4 |
| 顶枪分级 | sniper 的 `recoil_pitch` > pistol 的 |
| 顶枪恢复 | `recoil_recover` 后回到 0 |
| 顶枪不改弹道 | 开火后 `shot.direction` 与开火前一致 |
| 音效分层 | 每枪的 `*_shot` 波形在 60-130Hz 频段能量 > 旧版 |
| 音效限流不变 | SMG 连发时 `weapon_voice` 仍每 tick 一次 |

### 10.2 必须回归的现有测试

| 测试 | 风险点 |
|---|---|
| `tests/combat/impact_audio_test.gd` | 音效分层会改变波形 RMS。`check_body_over_gun` 断言 body_hit 在 12-49ms 窗口比枪声高 3dB/6dB —— **新的枪声低频层可能抬高 gun_rms，导致该断言失败**。需重新标定 margin 或把枪声低频层加在 12ms 之后。 |
| `tests/combat/impact_visual_test.gd` | 若改 `low_flash` 语义会失败（见 §8.3）。不改则安全。 |
| `tests/acceptance/native_acceptance.gd` | `pose_weapon` 加参数后，瞄准契约测试需确认弹道未变。 |
| `tests/combat/player_impacts.gd` | 震动/顶枪不应影响 `shot.hit_id` / `impact_cue` / `hit_visible` 任何断言。 |
| `tests/combat/wave_lifecycle.gd` | 击杀数字配色不影响。 |

> ⚠️ **关键提示**：`impact_audio_test.gd` 的 `check_body_over_gun` 是一个**声学竞争**断言（撞击音 vs 枪声谁更响）。音效分层改动**必然**影响它。建议在实现 P0 音效分层时，同步重新设计该断言 —— 例如改为比较"撞击音 vs 枪声低频层"而非全频带。

---

## 11. 危险设计清单（AI 主动列举）

以下是本方案在实现时最容易踩的坑，逐一列出：

| # | 危险 | 后果 | 规避 |
|---|---|---|---|
| 1 | **震动加进 `camera_lead`** | 鼠标静止后画面永久漂移 | 震动偏移只在最后叠加，不回写 `camera_lead` |
| 2 | **顶枪改了 `shot.direction`** | 点击射击变成"打不准"，破坏核心操作直觉 | 顶枪纯视觉，`direction` 绝不改 |
| 3 | **音效分层后 body_hit 被枪声盖住** | 命中的反馈感消失（比没有反馈更糟） | 低频层放 12ms 之后，或降低 `shot_low_gain` |
| 4 | **震动幅度用随机数** | 每次不同 → 无法调试、无法测试、无法复现回放 | 用**种子化**的确定性伪随机（`shake_seed` 由 `run.tick` 派生） |
| 5 | **顶枪与 `pose_weapon` 抢 `rotation.x`** | 武器朝向抖动/角度错误 | 顶枪角由 `field_feedback` 持有，`pose_weapon` 接收参数而非自己读全局 |
| 6 | **震动在物理步更新** | 与渲染帧解耦 → 高帧率下抖动被采样成阶梯 | 震动在 `_process` 更新 |
| 7 | **Hitstop 介入 `run.tick`** | 破坏回放等价性与存档 tick 语义 | 本方案明确不做 |
| 8 | **`low_flash` 保留曳光但砍闪光** | 违反"降低闪烁"的用户预期 | 本方案 P0 不改 `low_flash` 语义 |
| 9 | **顶枪恢复期间玩家移动** | 相机偏移与移动叠加 → 漂移 | 顶枪的相机部分用**绝对角度**而非相对位移 |
| 10 | **霰弹 9 弹丸各触发一次震动** | 一次开火震 9 次 → 剧烈抖动 | **震动只在 `pellet_index == 0` 触发**（`combat_visuals.shot()` 已有此分支，震动应挂在 `player_shot_resolved` 的主 shot 上） |
| 11 | **`machine_gun` 80ms 连发 → 震动累积** | 持续抖动不可读 | 震动累积时钳制到 1.6 倍上限，且 `machine_gun` 幅度最小（0.007） |
| 12 | **改动 `Rules.WEAPONS` 里的数值** | 违反"保持现有战斗规则不变"的约束 | 新参数全部放在**新的** `SHOT_FEEL` 表，不动 `WEAPONS` |

---

## 12. 参数总表（供实现直接引用）

> 建议新增文件 `scripts/combat/shot_feel.gd`，作为**唯一**数据源。
> `combat_rules.gd` 保持不变（战斗规则与表现分离）。

```gdscript
extends RefCounted
# 枪械表现层参数表。**不包含任何战斗规则数值。**
#
# 层级：
#   shake_*     → 镜头震动（世界米 / 度 / 毫秒）
#   recoil_*    → 后坐顶枪（度 / 毫秒）
#   audio_*     → 音效分层增益
#   visual_*    → 视觉权重（相对倍率）
#
# 约束：时长字段全部为整数毫秒，频率为整数 Hz，保证 100Hz 物理步下可稳定复现。

const TABLE := {
	"weapon.pistol": {
		"tier": "light",
		"shake_amplitude": 0.012, "shake_rotate": 0.35, "shake_duration": 90,
		"shake_freq": 26, "shake_seed": 11,
		"recoil_pitch": 0.45, "recoil_yaw": 0.10, "recoil_recover": 120,
		"recoil_camera_pitch": 0.18,
		"audio_low": 0.90, "audio_high": 0.70, "audio_tail": 0.18,
		"audio_tail_decay": 90, "audio_pitch": 1.00,
		"visual_flash": 1.00, "visual_flash_ticks": 6,
		"visual_tracer": 1.00, "visual_tracer_ticks": 7,
		"visual_tracer_width": 1.00, "visual_color": "ffc97b",
	},
	"weapon.smg": {
		"tier": "light",
		"shake_amplitude": 0.008, "shake_rotate": 0.22, "shake_duration": 60,
		"shake_freq": 30, "shake_seed": 23,
		"recoil_pitch": 0.22, "recoil_yaw": 0.06, "recoil_recover": 90,
		"recoil_camera_pitch": 0.09,
		"audio_low": 0.72, "audio_high": 0.62, "audio_tail": 0.12,
		"audio_tail_decay": 55, "audio_pitch": 1.12,
		"visual_flash": 0.66, "visual_flash_ticks": 4,
		"visual_tracer": 0.61, "visual_tracer_ticks": 5,
		"visual_tracer_width": 0.61, "visual_color": "fff4c9",
	},
	"weapon.shotgun": {
		"tier": "medium",
		"shake_amplitude": 0.030, "shake_rotate": 0.90, "shake_duration": 180,
		"shake_freq": 17, "shake_seed": 37,
		"recoil_pitch": 1.60, "recoil_yaw": 0.35, "recoil_recover": 240,
		"recoil_camera_pitch": 0.65,
		"audio_low": 1.20, "audio_high": 0.85, "audio_tail": 0.34,
		"audio_tail_decay": 220, "audio_pitch": 0.86,
		"visual_flash": 1.12, "visual_flash_ticks": 5,
		"visual_tracer": 0.87, "visual_tracer_ticks": 6,
		"visual_tracer_width": 0.87, "visual_color": "ffcc96",
	},
	"weapon.sniper_rifle": {
		"tier": "heavy",
		"shake_amplitude": 0.045, "shake_rotate": 1.30, "shake_duration": 260,
		"shake_freq": 12, "shake_seed": 53,
		"recoil_pitch": 2.40, "recoil_yaw": 0.45, "recoil_recover": 380,
		"recoil_camera_pitch": 1.05,
		"audio_low": 1.35, "audio_high": 0.55, "audio_tail": 0.52,
		"audio_tail_decay": 340, "audio_pitch": 0.78,
		"visual_flash": 0.90, "visual_flash_ticks": 6,
		"visual_tracer": 0.84, "visual_tracer_ticks": 10,
		"visual_tracer_width": 0.84, "visual_color": "d8edff",
	},
	"weapon.machine_gun": {
		"tier": "light",
		"shake_amplitude": 0.007, "shake_rotate": 0.20, "shake_duration": 55,
		"shake_freq": 32, "shake_seed": 71,
		"recoil_pitch": 0.16, "recoil_yaw": 0.05, "recoil_recover": 80,
		"recoil_camera_pitch": 0.07,
		"audio_low": 0.80, "audio_high": 0.68, "audio_tail": 0.14,
		"audio_tail_decay": 50, "audio_pitch": 0.96,
		"visual_flash": 0.76, "visual_flash_ticks": 4,
		"visual_tracer": 0.74, "visual_tracer_ticks": 5,
		"visual_tracer_width": 0.74, "visual_color": "f6d694",
	},
}


static func spec(weapon: String) -> Dictionary:
	return TABLE.get(weapon, TABLE["weapon.pistol"])
```

---

## 13. 已知取舍与未覆盖项

| 项 | 状态 | 说明 |
|---|---|---|
| 命中停顿 (Hitstop) | **不做** | 见 §4.3，架构不兼容 |
| 顶枪改弹道 | **不做** | 见 §4.3，破坏点击射击契约 |
| 手柄震动 | **未覆盖** | 当前无手柄输入绑定（`control_bindings.gd` 只有键鼠）。若将来接入，需通过 `Input.start_joy_vibration()` |
| 敌人"受击硬直" | 已有，不改 | `PLAYER_REACTION_TICKS=20` 的挤压缩放已经是很好的受击反馈 |
| 塔的射击手感 | 不在本次范围 | `tower_shot()` 已有各自特效 |
| 霰弹的多弹丸视觉 | 不改 | 已有 `[3,4,7,8]` 的对称弹道显示 |

---

## 14. 后续验证建议

实现后建议做一次 **手感盲测**：
1. 录制 5 把枪各 10 发的画面 + 音频。
2. 让 3-5 人闭眼听音，判断武器身份（是否听得出狙击和机枪的区别）。
3. 让同批人看画面，判断"哪一枪最重"。
4. 若听不出武器差异 → 提高 `audio_low` 增益差与 `audio_pitch` 差。
5. 若看不出轻重 → 提高 `shake_amplitude` 与 `recoil_pitch` 的分级比（当前 sniper/pistol ≈ 3.75× / 5.3×，可考虑拉到 5× / 8×）。

> 项目已有 `observation.gd` 的 `--feel-observation` 机制（记录 `shot` / `post_draw` / `trajectory` 到 jsonl），可直接用于采集实现后的开火时间线，验证"声音事件与渲染帧的对齐"是否正确。
