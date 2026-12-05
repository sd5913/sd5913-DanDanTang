# 枪械打击感扩展设计 (GUN_FEEL_REWORK02)

> 状态：**设计稿，待审核**（未实现）
> 前置文档：`GUN_FEEL_REWORK01.md`（玩家武器打击感：镜头震动 / 顶枪 / 分层音效 / 分级）
> 本文覆盖：**敌人与物品受击反馈强化** + **防御塔打击感平权** + **开火特效**
> 约束：**不改动任何战斗规则数值**（伤害、cooldown_ticks、弹匣、射程、击退逻辑一律不变）

---

## 0. 需求回顾与本方案要点

| 需求 | 本方案的解法 | 章节 |
|---|---|---|
| 敌人受击反馈不够 | 6 类敌人各配 **专属受击特效**（不只是通用碎片）+ 伤害数字分级 | §3 |
| 物品受击反馈不够 | 墙体/基地/塔/土壤/岩 各配 **专属材质反馈**；**结构体首次加入伤害数字** | §4 |
| 增加开火特效 | 玩家 **5 枪 × 3 层开火特效**（闪光 + 火星 + 冲击环） | §5 |
| 敌人受击的 UI 数字反馈 | 伤害数字系统全面升级：**弹出缩放 + 扇形散开 + 暴击字号 + 来源标记** | §6 |
| 打击感同样作用于防御塔 | **塔的开火**获得完整开火反馈（震动/顶枪/音效/特效）；**塔受击**获得与敌人同级反馈 | §7 |

**核心原则**：**同一次命中，无论来自玩家还是塔，无论打中敌人还是建筑，都必须走同一条反馈管线**。这是"打击感平权"的技术含义。

---

## 1. 现状深度诊断

### 1.1 敌人的受击反馈：一条路径，两种待遇

`forces.damage_enemy()` 是**所有**敌人受击的唯一入口（玩家开火、塔开火、爆炸、火焰都走这里）：

```gdscript
game.visuals.damage_text(point, damage, game.tick, Color(1.0, 0.61, 0.32), Rules.ENEMIES[unit["kind"]]["radius"])
if float(unit["hp"]) > 0.0:
    if source != "player":
        game.visuals.enemy_hit(point, game.tick)   # ← 玩家开火时【不】走这里
    return
```

**关键发现**：`enemy_hit()` 只在 `source != "player"` 时调用。也就是说：

| 来源 | 伤害数字 | 局部脉冲 | 挤压缩放 | 剪影闪白 |
|---|---|---|---|---|
| **玩家开火** | ✅ | ❌ | ✅ | ✅ |
| **塔开火** | ✅ | ✅ | ✅ | ✅ |
| **爆炸** | ✅ | ✅ | ✅ | ✅ |

**玩家打出的伤害反而少了局部脉冲** —— 因为 `combat_visuals.shot()` 里的 `body_hit` 路径（更精细的碎片动画）已经承担了这个职责，所以设计上不算错。

**但真正的缺口是**：塔开火和爆炸走的是 `enemy_hit()` → `pulse()` 这个**极简路径**（一个 0.10 半径的环，8 tick）。玩家看到塔打中敌人，只有一个小圆环，**完全不知道发生了什么**。

### 1.2 物品（结构体）的受击反馈：几乎没有

`structures.damage()` 的全部反馈：

```gdscript
game.visuals.structure_feedback(effect_at + Vector3.UP * 0.28, game.tick, float(structure["hp"]) <= 0.0)
```

而 `structure_feedback()` 是：

```gdscript
func structure_feedback(point: Vector3, tick: int, destroyed: bool) -> void:
    if not field_visible(point):
        return
    sound_requested.emit("breach" if destroyed else "wall")
    scuff(point, tick, 0.72 if destroyed else 0.24, 22 if destroyed else 10, Color("b6c1c5"))
```

**缺口清单**：

| 缺失 | 影响 |
|---|---|
| **没有伤害数字** | 玩家完全不知道自己的塔/墙掉了多少血。塔的血条只有 `0.55` 宽的小条，且 `bar.visible` 需要 `health < 0.999` 才显示 |
| **没有局部受击特效** | 只有一团灰色碎石（`rubble` 模型），所有结构体、所有材质**共用同一个视觉** |
| **没有方向性** | 不知道是从哪个方向被打的 |
| **没有材质区分** | 木质墙桌 / 打印机塔 / 混凝土基地的反馈完全相同 |
| **没有血量分级** | 掉 1 点和掉 30 点视觉一样 |
| **音效共用** | `wall` / `breach` 两音覆盖所有结构体 |

### 1.3 防御塔的开火：几乎是隐形的

`combat_visuals.tower_shot()` 是塔的开火表现：

| 形态 | 现有表现 |
|---|---|
| `form.basic`（打印机） | 一张纸飞过去 |
| `form.gatling`（打字机） | 一张小纸飞过去（更小） |
| `form.shotgun`（饮水机） | 水流扇形 |
| `form.sniper`（投影仪） | 一条曳光 |
| `form.extractor`（咖啡机） | 咖啡杯飞出（不是攻击） |
| `form.lookout`（显示器） | 不攻击 |

**问题**：
1. **没有开火闪光**。玩家不知道塔什么时候开火了（除了一条飞行的纸）。
2. **没有开火音效**。`tower_shot()` **完全不调用 `sound_requested`**。这是最大的问题 —— 塔开火是**无声的**。
3. **没有开火震动**。塔开火时相机纹丝不动。
4. 纸飞行的速度是 `duration` tick 决定的，**与射程无关**，看起来不像"射击"更像"投递"。

### 1.4 玩家开火特效的现状

已有：枪口闪光（一个锥形 mesh，`FLASH_LENGTH = 0.15`）+ 曳光弹（一个拉伸的 box）。

**缺口**：
1. **闪光没有粒子/火星**，只有一个锥体。在俯视角下几乎看不到。
2. **没有冲击环**（开火瞬间向外扩散的圆环），这是"能量释放"的通用视觉语言。
3. **枪口没有烟**。连续射击时没有"连续开火"的累积感。
4. `low_flash` 一次性关掉全部，粒子的缺失让关闭后的手感更空。

### 1.5 伤害数字系统的现状

`damage_text()` 的实现：

```gdscript
func damage_text(position: Vector3, amount: float, tick: int, color: Color, body_radius := 0.0) -> void:
    if game.float_density() <= 0 or not field_visible(position):
        return
    var cell := world.cell_at(position)
    if floaters.has(cell):
        active["amount"] += amount           # 同格合并累加
        active["node"].text = formatted_damage(...)
        active["until"] = tick + 35
        return
    ...
    label.offset.y = ...                     # 只做了垂直偏移避开剪影
    label.position = position + Vector3.UP * 0.22
    floaters[cell] = {...}
```

**缺口**：
| 缺失 | 业界标准做法 |
|---|---|
| **无弹出缩放** | 数字出现时放大到 1.3× 再缩回 1.0×（"pop"），这是数字反馈的灵魂 |
| **无扇形散开** | 连续命中时数字应水平随机偏移，避免完全重叠（reference 明确提到 "randomize the horizontal drift so stacked hits fan out"） |
| **无暴击区分** | 大额伤害应更大字号 / 特殊颜色 / 描边加粗 |
| **无来源区分** | 玩家打的 vs 塔打的应该视觉可辨 |
| **无击杀区分** | 致命一击应特殊颜色（当前统一 `Color(1.0, 0.61, 0.32)`） |
| **无上升动画** | 数字应该向上飘并淡出，当前是**固定不动**，360ms 后直接消失 |
| **合并过于激进** | 同格累加 → 玩家看不出"我打了几枪" |

---

## 2. 行业做法调研结论

我检索了 game juice / hit feedback 的业界实践，与本项目对照：

### 2.1 创伤值（Trauma）模型 —— 应替换我上一版的震动模型

Squirrel Eiserloh 的 GDC "camera juice" 模型是当前公认标准：

> Track a single `trauma` value in `[0, 1]`. Events **add** trauma; it **decays** linearly each frame. The actual shake amount is `trauma²` (or `trauma³`).
> - small/frequent events barely nudge the screen (low trauma, squared → tiny),
> - big events punch hard (high trauma, squared → near full),
> - shake **always ends** on its own because trauma decays to 0.
>
> Sampling a noise function or summed sines across time — **never a fresh `rand()` per frame**, which produces a harsh buzz instead of a shake.

**对比我上一版设计**：我用的是"单次震动 + 叠加钳制"，本质上是**覆盖式**。创伤值模型是**累加式**，且平方曲线让"小事件几乎不晃、大事件很猛"自动成立。

**决策：改用创伤值模型。** 这是一个明确的设计升级。

| 特性 | 上一版（覆盖式） | 本版（创伤值） |
|---|---|---|
| 多次命中 | 钳制在 1.6× | `trauma += amount`，钳制在 1.0 |
| 强度曲线 | 线性衰减 | `trauma²`（小事件几乎不晃） |
| 自然结束 | 需要显式时长 | 衰减到 0 自然结束 |
| 累积性 | 弱 | 强（两次命中比一次更明显） |

### 2.2 反馈配方表（来自 awesome-gamedev-agent-skills / feedback-recipes.md）

> - **Flash:** tint the sprite/material white for 1–3 frames on hit, then tween back. Cheap, hugely legible.
> - **Number/text pop:** spawn a damage number that rises, fades, and eases out; **randomize the horizontal drift so stacked hits fan out.**
> - **Particles:** a short burst at the contact point (sparks, dust, debris). **Pool them** — do not instance-and-free per hit.
> - **Freeze frame:** 0.04 s light → 0.15 s heavy. *(本项目已排除，见 GUN_FEEL_REWORK01 §4.3)*
> - **Accessibility:** Reduce screen shake (scale trauma output by a 0–100% setting). Reduce/disable flashing — replace white flashes with a static tint.

**本项目适配点**：
- 数字"上升 + 淡出 + 扇形散开" → 直接采纳 §6。
- 粒子必须池化 → 项目已有 `effect_pool` / `MAX_FX = 72` 的池化机制，复用即可，**不引入 GPUParticles3D**。
- `low_flash` 应"替换为静态色调"而非"完全消失" → 采纳。

### 2.3 冲击特效的幅度分级（Sense Central / 按事件大小分类）

| Event | 安全起始值 | 规则 |
|---|---|---|
| 小型敌人受击 | 1–3 px / 0.05–0.08 s | 仅短促迸发 |
| 重型攻击 | 4–8 px / 0.08–0.14 s | 加衰减，避免重复叠加 |
| 爆炸 | 8–14 px / 0.10–0.20 s | 慎用，保留可读性 |
| UI / 菜单 | 0–1 px / 0.03–0.05 s | 微妙或不用 |

> **"Screen shake works best as punctuation, not wallpaper. The bigger the shake, the rarer it should be."**

### 2.4 Godot 4 冲击特效技术要点

检索到的 `GPUParticles3D` 最佳实践（Impact Spark 标准做法）：
- `One Shot` = On, `Explosiveness` = 1.0, `Lifetime` 短（0.45s）
- `Emission Shape` = Sphere, Radius 0.02 —— **点发射器看起来太干净，小球体才有真实散布**
- `Local Coords` = Off —— 粒子留在世界空间
- `Fixed FPS` = 0 —— 默认 30 在快速迸发时会卡顿
- QuadMesh + `Blend Mode = Add` + `Shading Mode = Unshaded` + `Vertex Color Use as Albedo`

**本项目决策：不引入 GPUParticles3D。** 理由：
1. 项目是**固定 100Hz tick + 严格池化 + 预热（prewarm）** 的架构（见 `prepare_effects()`），粒子系统会破坏 tick 确定性（`night_replay` / `night_camera_equiv` 依赖帧等价）。
2. `effect_pool` 已能提供一次性迸发，用 `Art.Geometry` 程序化 mesh（项目现有风格）完全可行，且**保持像素/低多边形的美术语言一致**。
3. 项目的 `MAX_FX = 72` / `SCUFF_LIMIT = 54` 池上限已经过性能验证。

---

## 3. 敌人受击反馈强化

### 3.1 设计原则

**敌人种类 = 反馈人格化**。当前 7 种敌人（soldier / medium / heavy / ranged / sapper / boss / demon）共用同一套碎片模型（`body_impact_model`），只有 `radius` 影响尺寸。玩家无法从受击反馈区分"我打的是重型单位还是远程兵"。

**新原则**：每类敌人有**专属的受击视觉签名**，且**伤害数字反映伤害来源与量级**。

### 3.2 六类敌人的受击特效签名

> 全部用程序化 `Art.Geometry` 生成，风格与现有低多边形一致。
> "碎屑数"指迸发的碎片数量。

| 敌人 | 受击视觉签名 | 碎片数 | 迸发时长 | 附加效果 |
|---|---|---|---|---|
| `soldier` 普通兵 | 现有的象牙白**十字爆裂**（保留） | 4 片 | 180ms | 剪影闪白至象牙色（已有） |
| `medium` 中坚 | 象牙白爆裂 + **较长的冲击拖尾**（沿弹道方向） | 5 片 | 200ms | 拖尾 0.12m |
| `heavy` 重装 | **厚重块状崩裂**（大块、低速、留存更久） | 6 片（大块） | 260ms | 剪影闪白更慢（已有 `reaction_scale=0.5`） |
| `ranged` 远程 | **锐利细片**（细长、快速） | 6 片（细长） | 140ms | 无拖尾 |
| `sapper` 工兵 | **尘土迸发**（土色碎片，向上飘） | 7 片 | 220ms | 碎片带向上初速 |
| `boss` 攻城巨兽 | **大范围冲击环 + 裂纹爆裂** | 8 片 + 环 | 320ms | 局部地面冲击环 r=0.42 |
| `demon` 恶魔 | **紫色余烬迸发** + 冲击环 | 8 片 | 300ms | 紫色余烬上飘 + 环 r=0.36 |

### 3.3 受击反馈的三档分级（按伤害量）

研究明确建议"**scale the effect to the event**"。敌人受击按实际伤害分三档：

| 档 | 判定 | 视觉权重 | 冲击环 | 震动 trauma |
|---|---|---|---|---|
| **L0 轻击** | 伤害 < 8 | 基础碎片 | 无 | 0.00（不震） |
| **L1 重击** | 8 ≤ 伤害 < 25 | 碎片 ×1.35 尺寸 | 无 | 0.10 |
| **L2 暴击** | 伤害 ≥ 25 | 碎片 ×1.7 尺寸 + 加白描边 | r=0.20 | 0.22 |

> **注意**：这个分级**只影响表现**，不影响伤害计算。`damage_enemy()` 传入的实际 `damage`（已被 `minf(hp, amount)` 钳制）用于判定。

**为什么 L0 不震动**：手枪打小兵（2 点伤害）如果也震屏，10 连发的 SMG 会让屏幕疯掉。感知表明确指出："Small enemy hit: **Short burst only**"。

### 3.4 敌人受击音效分级

当前所有敌人受击只有一条 `body_hit` 音色（273Hz / 0.070s），**听不出轻重**。

**新增分级音色**（保持与 `impact.body_hit` 的向后兼容）：

| 音色 ID | 触发 | 低频 | 高频 | 尾部 | 总长 |
|---|---|---|---|---|---|
| `body_hit_light` | L0 轻击 | 200Hz/0.05s | 900Hz/0.018s | — | 0.050s |
| `body_hit_heavy` | L2 暴击 | 150Hz/0.10s | 1250Hz/0.024s | 400→180Hz/0.12s | 0.220s |
| `body_hit_armor` | `heavy`/`boss`/`demon` | 420Hz 金属泛音 + 低频 130Hz | 1800Hz | 金属尾音 0.15s | 0.190s |

> `body_hit_armor` 是**按敌人类型**而非伤害量触发的 —— 打重甲和打布衣在听感上就该不同。

**兼容性**：`impact.body_hit` 保留为默认，L0 用 `body_hit_light`（可复用原音色避免生成过多）。`impact_audio_test.gd` 的 `check_body_over_gun` 断言的是 `tones["impact.body_hit"]`，**必须保持该 key 存在且波形不变**，否则测试失败。

---

## 4. 物品（结构体）受击反馈强化

### 4.1 三类结构体的专属受击反馈

`structures.damage()` 只有一个 `kind`（wall / base / tower），但每个 kind 有不同 `form`（塔有 6 种形态）。**反馈应按具体形态区分**。

| 结构 | 受击视觉 | 音效 | 伤害数字 |
|---|---|---|---|
| **墙 wall**（木桌） | 木屑迸发（暖褐 `#c9a06a`）+ 木片弹开 | `wall`（现有）+ 新增 `wall_chip` 木质裂响 | ✅ 新增 |
| **基地 base**（沙发） | 布料/填充物迸发（灰白 `#d8d2c0`）+ 坐垫压陷 | `wall` → 新增 `base_hit` 低沉闷响 | ✅ 新增 |
| **塔 tower** | **按 form 区分**（见下表） | **按 form 区分** | ✅ 新增 |
| **土壤 soil** | 现有 `soil` / `soil_break`（挖土不是"受击"，保持） | 现有 | ✅ 已无（挖掘反馈不同） |

### 4.2 塔的六种形态 —— 受击反馈专属化

这是"打击感同样作用于各种防御塔"的关键部分。塔是玩家**最心疼的资产**（花了 10~40 金币），受击时必须有强烈反馈。

| 形态 | 装置 | 受击视觉 | 受击音效 | 特色 |
|---|---|---|---|---|
| `form.basic` 打印机 | 打印机 | 纸屑迸发（白）+ 墨粉黑点 | `tower_print` 纸张撕扯 + 机械咔哒 | 打印纸飞舞 |
| `form.shotgun` 饮水机 | 饮水机 | 水花迸发（蓝）+ 塑料碎屑 | `tower_water` 水爆 + 塑料 | 水花飞溅 |
| `form.extractor` 咖啡机 | 咖啡机 | 咖啡液泼溅（深褐）+ 碎瓷 | `tower_ceramic` 陶瓷碎裂 + 液体 | **唯一"贵重"感** |
| `form.lookout` 显示器 | 显示器 | 屏幕裂痕（网格状白线）+ 玻璃碎 | `tower_glass` 玻璃裂 + 电流滋滋 | 屏幕裂纹 |
| `form.gatling` 打字机 | 打字机 | 纸带迸发 + 齿轮火花（橙） | `tower_mech` 齿轮撞击 + 打字机键 | 机械火花 |
| `form.sniper` 投影仪 | 投影仪 | 镜片碎裂 + 光束散逸（紫） | `tower_optic` 玻璃高频碎 + 嗡鸣 | 棱镜色散 |

> **设计依据**：每个形态对应一种**材质**（纸/水/陶瓷/玻璃/金属/光学）。材质决定碎裂方式、颜色与音色 —— 这是"读懂物理"的通用设计语言。

### 4.3 结构体伤害数字

**结构体目前完全没有伤害数字**。这是最大的信息缺口。

**设计**：

| 元素 | 规格 |
|---|---|
| 显示位置 | 结构体中心上方，**避开血条**（血条在 `bar_center`，需错开垂直距离） |
| 数字颜色 | 结构的伤害用**冷色** `#8fb8d6`（与敌人暖橙 `1.0, 0.61, 0.32` 区分） |
| 字号 | 与敌人相同（`game.float_font()`），不因是建筑就缩小 |
| 生命值百分比 | **额外显示**：如 `12/30`，让玩家一眼知道还剩多少 |
| 合并规则 | **同结构合并**（同格），但**结构体血条已经显示数值**，所以只显示**本次伤害值** |
| 何时显示 | 只在**血量实际下降**时显示 |
| 濒毁警告 | 血量 < 30% 时数字变红 `#e87562` |

**为什么结构体数字用冷色**：暖橙 = "我造成的伤害"（敌人），冷蓝 = "我的资产受损"（建筑）。玩家扫一眼屏幕就能区分战损和战果。

### 4.4 结构体受击的方向性

当前 `structure_feedback(point, ...)` **不知道伤害从哪个方向来**。`structures.damage()` 的签名是：

```gdscript
func damage(id: String, amount: float, run: Dictionary, cause: String = "") -> void:
```

**没有 `origin` 参数**。这是信息缺失。

**改造**：增加 `origin: Vector3 = Vector3.INF` 参数，由 `combat.damage_structure()` 传入已有的 `origin`：

```gdscript
func damage_structure(id: String, amount: float, run: Dictionary, cause: String = "", origin := Vector3.INF) -> void:
	structures.damage(id, amount, run, cause, origin)
```

**所有调用点的可用来源（已逐一核查）**：

| 调用点 | 来源 | 可用 origin |
|---|---|---|
| `combat.gd:746` `damage_structure()` | 转发 | ✅ 透传 |
| `combat.gd:905` `resolve_bolt()`（塔/敌人的箭矢） | `job["from"]` | ✅ 有 |
| `forces.gd:1856` 敌人近战砸墙 | `unit["position"]`（同一 `swing` 分支内，攻击者位置即来源） | ✅ 有 |
| `forces.gd:1987` `resolve_major_attack()` 横扫 | `source`（函数签名已有此参数） | ✅ 有 |
| `tests/combat/wall_blocker_cache.gd:56` | 测试直接调用 | ✅ 默认值兜底 |

**结论**：**5 个调用点全部可提供 origin**，且 `origin` 用默认值 `Vector3.INF` 保证向后兼容 —— 旧调用点自动得到"无方向"行为（碎片随机散布而非定向飞溅），不会报错。

> **`combat.gd:743` 的 `damage_structure()` 已有 `cause` 参数但没有 `origin`** —— 这正是缺口所在：`cause` 告诉你"是什么打的"（demon / 敌人种类），但不告诉你"从哪个方向打的"。
>
> **额外收获**：`forces.gd:1972` 的 `resolve_major_attack()` 已经接收 `source: Vector3` 参数并用于 `damage_player(attack, source, ...)` —— 说明**作者原本就想传递方向**，只是 `damage_structure()` 这条路径漏了。这进一步印证了方向性反馈的缺失是疏漏而非设计。

---

## 5. 开火特效设计

### 5.1 玩家开火特效：三层结构

研究建议："Create **small, tight bursts** at origin. Add tight bursts on impact. Avoid huge noisy particles."

现有：1 个锥形闪光 mesh + 1 条曳光。
**新设计**：每个开火由 **3 层**组成，全部程序化生成、池化复用。

```
第 1 层：核心闪光 (Core Flash)
   └─ 现有锥形 mesh，扩大 + 增加内核亮片
第 2 层：枪口火星 (Muzzle Sparks)
   └─ 3~6 片小碎片，沿枪口向前小角度散射，寿命 0.12s
第 3 层：冲击环 (Shock Ring)
   └─ 枪口处向外扩散的细环，寿命 0.10s
```

| 武器 | 闪光尺寸 | 火星数 | 火星寿命 | 冲击环 | 环半径 |
|---|---|---|---|---|---|
| pistol | 1.00 | 3 | 0.09s | ✅ | 0.13 |
| smg | 0.66 | 2 | 0.06s | ❌（太密） | — |
| shotgun | 1.12 | 6 | 0.13s | ✅ | 0.18 |
| sniper_rifle | 0.90 | 4 | 0.10s | ✅ | 0.22 |
| machine_gun | 0.76 | 2 | 0.06s | ❌ | — |

> **SMG / 机枪不加冲击环**：每 100ms / 80ms 一发，环会连成一片糊住画面。Sense Central 的 "avoid stacking without clamping" 原则。

### 5.2 连续射击的累积感（枪口烟）

研究建议："tiny tight bursts"、"avoid huge noisy particles"。

**设计**：连续射击时，在枪口位置**累积一层薄烟**，随开火次数增长，随停火消散。

| 参数 | 值 |
|---|---|
| 累积 | 每发 +1 层透明度，总共最多 3 层 |
| 消散 | 停火后每 100ms 减 1 层 |
| 表现 | 半透明灰白小片，尺寸随层数微增（0.05 → 0.09） |
| 上限 | 最多 2 个并发烟片（避免堆积） |

**实现**：在 `field_feedback` 中追踪 `muzzle_smoke_level: int` 与 `last_fire_tick`，在 `_process` 中更新；烟片用 `effect_pool` 的普通 mesh（不新增节点类型）。

### 5.3 防御塔的开火特效（打击感平权 · 上半场）

**当前塔开火完全无声、无闪光。** 这是最刺眼的缺口。

**新设计：塔的开火获得与玩家武器同构的反馈**（但视角不同 —— 塔没有"顶枪"，因为那属于第一人称）。

| 层 | 玩家 | 塔 |
|---|---|---|
| 开火闪光 | ✅ 枪口锥形 | 🆕 **装置出口闪光**（用 `visual_device_outlet` 的位置） |
| 曳光/弹道 | ✅ | ✅ 已有（纸/水/曳光） |
| 火星迸发 | ✅ | 🆕 纸屑/水花/齿轮火花（按形态） |
| 冲击环 | 🆕 | 🆕 轻量版（r=0.12） |
| 开火音效 | ✅ | 🆕 **完全缺失，本次补上** |
| 镜头震动 | ✅ | 🆕 **塔开火也要有**（trauma，但更小） |
| 顶枪 | ✅ | ❌ 不适用（塔不是手持） |
| 后坐动画 | ✅ Slide | 🆕 **炮口后坐**（装置整体后退一点再弹回） |

### 5.4 塔的开火音效（6 形态）

**这是本次最重要的音频补充** —— 塔开火完全无声。

| 形态 | 音效设计 | 低频 | 高频 | 尾部 |
|---|---|---|---|---|
| `form.basic` 打印机 | 机械送纸 + 打印"唰" | 180Hz/0.08s | 2400Hz 纸张摩擦/0.16s | — |
| `form.shotgun` 饮水机 | 水压喷射 | 150Hz/0.12s | 3200Hz 喷水/0.18s | 水滴/0.10s |
| `form.extractor` 咖啡机 | （不攻击，仅提取时"咝咝"） | — | — | — |
| `form.lookout` 显示器 | （不攻击） | — | — | — |
| `form.gatling` 打字机 | 齿轮连射 | 200Hz/0.06s | 1800Hz 机械/0.09s | — |
| `form.sniper` 投影仪 | 光束贯穿"嗡" | 90Hz/0.20s | 5200Hz 高频/0.05s | 光学嗡鸣/0.25s |

**播放策略（关键约束）**：
- 塔**不能**占用 `weapon_voice`（那是玩家的枪声道）。
- 塔音效走 `voices[]` 环境轮转声道（`FIRST_AMBIENT_VOICE = 1` 起，共 3 个）。
- **必须有频率限制**：`form.basic` 冷却 55 tick、`form.gatling` 冷却 28 tick —— 多塔同屏时会刷屏。**每形态独立限流**：`SOUND_SPACING` 新增 `tower_basic: 12` / `tower_gatling: 6` 等。

### 5.5 塔受击反馈（打击感平权 · 下半场）

见 §4.2。塔受击的视觉/音效按形态专属化。

**关键**：塔受击时应该有**创伤值震动**（trauma 0.14），因为玩家需要立刻意识到"我的塔被打掉了"。

### 5.6 塔的伤害数字

见 §4.3。塔是玩家资产，**必须**有伤害数字。

---

## 6. 伤害数字系统升级（UI 反馈）

### 6.1 目标

当前数字"固定不动、360ms 后消失、无缩放、无散开"。目标是实现业界标准的 **pop + rise + fan-out**。

### 6.2 新增参数

```gdscript
# combat_visuals.gd
func damage_text(position: Vector3, amount: float, tick: int, color: Color, body_radius := 0.0,
		style := "normal") -> void:
```

`style` 参数控制表现：

| style | 触发场景 | 颜色 | 字号倍率 | 缩放弹出 | 散开 |
|---|---|---|---|---|---|
| `normal` | 普通敌人受击 | `#ff9c52`（现有橙） | 1.00 | 1.30 → 1.00 | 横向 ±0.10m 随机 |
| `critical` | 伤害 ≥ 25 | `#ffe08a` 金 + 加粗描边 | 1.35 | 1.55 → 1.00 | 横向 ±0.16m |
| `kill` | 致命一击 | `#fff4d6` 近白 | 1.20 | 1.60 → 1.00 | 横向 ±0.14m |
| `structure` | 建筑/塔受损 | `#8fb8d6` 冷蓝 | 1.00 | 1.25 → 1.00 | 横向 ±0.08m |
| `structure_critical` | 建筑血量 < 30% | `#e87562` 红 | 1.15 | 1.45 → 1.00 | 横向 ±0.10m |
| `player` | 玩家受伤 | `#f68172`（现有） | 1.15 | 1.40 → 1.00 | 横向 ±0.12m |
| `blocked` | 玩家格挡/无效 | `#9aa3a8` 灰 | 0.90 | 1.00 | 无 |

### 6.3 弹出缩放（Pop）

实现方式：`Label3D` 没有缩放属性，需要用 `font_size` 动态变化或用 `pixel_size` 缩放。

**推荐**：用 `label.pixel_size` 做缩放（不影响字体的像素锐度）。

```gdscript
# 数字出现后的前 8 tick：从 1.55 缩到 1.00
var age := float(tick - int(floater["start"]))
var pop := 1.55
if age < 8.0:
    pop = lerpf(1.55, 1.00, ease(age / 8.0, 0.35))   # ease-out
```

由于 `floaters` 在 `advance_effects()` 中每帧更新位置，缩放也应在那里统一更新（见 §6.4）。

### 6.4 上升 + 淡出

当前 `advance_effects()` 里的浮字更新只有位置：

```gdscript
effect["node"].position = p + Vector3.UP * (0.18 + 0.006 * (float(game.tick) - int(effect["start"])))
```

**新行为**：

| 阶段 | tick | 行为 |
|---|---|---|
| 弹出 | 0–8 | 缩放 1.55→1.00，位置上移 0.06m |
| 停滞 | 8–20 | 位置上移减缓（0.004/tick） |
| 淡出 | 20–36 | `modulate.a` 从 1.0 → 0.0（最后 6 tick 加速淡出） |

**同时**：数字**在上升过程中略微向后飘**（沿远离镜头的方向），增强空间感。

### 6.5 扇形散开（Fan-out）

**问题**：同一敌人连续被击中时，数字会**完全重叠**成一团（虽然 `floaters` 按 cell 合并了累加值，但塔的多目标、霰弹的 9 弹丸、爆炸的多目标都会产生同格数字）。

**解决**：每个新浮字分配一个**确定性的水平偏移**：

```gdscript
# 用 tick 派生，保证可复现（回放一致）
var drift := float((int(tick) * 37) % 100) / 100.0 - 0.5   # -0.5 .. +0.5
var lateral := drift * float(style_drift) * 2.0
```

**方向**：偏移应沿**屏幕水平轴**（相机右方向），而不是世界 X 轴 —— 否则俯视角下偏移方向会随相机方位角变化而歪斜。

```gdscript
var camera := get_viewport().get_camera_3d()
var right := camera.global_transform.basis.x if camera else Vector3.RIGHT
label.position = position + Vector3.UP * 0.22 + right * lateral
```

### 6.6 合并策略修正

当前：`floaters` 按 **cell** 合并 → 同格伤害累加为一个数字。

**问题**：这让玩家无法知道"我打了几枪、每枪多少"。而且累加后的数字与"伤害总量"混淆。

**新策略**：

| 场景 | 策略 |
|---|---|
| 同敌人、300ms 内、同一来源 | **合并累加**（保持现状，避免刷屏） |
| 不同来源（玩家 vs 塔） | **不合并**，各自显示 |
| 暴击 / 击杀 | **永不合并**，独占显示 |
| 结构体 | **不合并**（每个伤害事件一个数字）—— 结构体血条已显示总量 |

**实现**：`floaters` 的 key 从 `Vector2i` 改为复合键 `Vector3(cell.x, cell.y, style_group)`，其中 `style_group` 区分来源。

> **兼容性**：`impact_visual_test.gd:33` 断言：
> ```gdscript
> combat.forces.damage_enemy(unit.id, 1, "player", center, session.run)
> check(visuals.floaters.size() == 1 and label.text == "2", "Repeated hits share the existing damage number.")
> ```
> 同来源合并**必须保留**，否则该测试失败。

### 6.7 来源标记

玩家打的伤害 vs 塔打的伤害应该可辨。

**方案**：不改变数字颜色（颜色已用于表达档位），而是**在数字左侧加一个小图标**：
- 玩家武器命中 → 无图标（默认，玩家最常看到，不需要标记）
- 塔命中 → 小塔图标（8px）
- 爆炸 → 小爆图标

**理由**：玩家打的是主要来源，加图标反而增加噪音。塔/爆炸是"次要来源"，标记它们的价值在于"哦，我的塔在开火打它"。

> **实现**：`Label3D` 不支持富文本混排，需改为**两个 Label3D**（图标 + 数字）或用 `RichTextLabel`。**推荐**：用两个 Label3D，图标用现有的 `Art.scouting_badge()` 或新建一个极简 mesh 贴在数字左侧。
>
> **成本评估**：增加 1 个 Label3D 池（`MAX_TEXT` 从 18 → 36）。可接受。

### 6.8 伤害数字与敌人剪影的关系

`impact_visual_test.gd:31` 有一个重要断言：

```gdscript
check((label.offset.y - label.font_size * 0.5) * label.pixel_size > radius and floater.from == contact,
	"The enemy's number clears its silhouette while fog still uses the original contact.")
```

**必须保留**：`label.offset.y` 的剪影避让逻辑。

新方案的浮动位置（上升 + 散开）必须**继续以 `label.offset.y` 为基准**，而不是直接改 `label.position.y`。否则数字会在上升过程中重新压到敌人身上。

**做法**：保持 `label.offset.y` 不变（负责避让剪影），只改 `label.position`（负责上升与散开）。两者是叠加的，这正是现有代码的结构。

---

## 7. 打击感平权：统一反馈管线

### 7.1 现状的反馈入口分裂

```
玩家开火 → combat.fire_ray() → _apply_player_contact() → visuals.shot()  ← 精细路径
                                    └── 敌人被伤害 → forces.damage_enemy() → damage_text() + (不调 enemy_hit)

塔开火   → structures.strike() → forces.damage_enemy() → damage_text() + enemy_hit()  ← 简陋路径
                    └── visuals.tower_shot()  ← 无声、无闪光

敌人攻击 → forces 内部 → structures.damage() → structure_feedback()  ← 极简路径
```

### 7.2 目标：统一管线

**核心改造**：新增 `combat_visuals.impact()` 作为**唯一的命中反馈入口**：

```gdscript
# combat_visuals.gd 新增
## 统一的命中反馈入口。
## 无论命中来自玩家武器、防御塔、爆炸还是敌方单位，都走这里。
## kind: "enemy" | "structure" | "terrain"
## tier: "light" | "heavy" | "critical" | "kill"
func impact(kind: String, tier: String, point: Vector3, direction: Vector3,
		cell: Vector2i, target_id: String, form := "") -> void:
```

调用方：

```gdscript
# forces.gamage_enemy() 末尾
game.visuals.impact("enemy", _damage_tier(damage, lethal), point, direction_from_origin, cell, unit["id"], unit["kind"])

# structures.damage() 中
game.visuals.impact("structure", tier, effect_at, direction_from_origin, cell, id, structure["form"])

# combat._apply_player_contact() 中
visuals.shot(shot)   # 保持（玩家开火已有专用精细路径）
```

**收益**：塔、爆炸、敌人攻击的命中反馈立刻与玩家开火同级，且**未来加新特效只需改一处**。

### 7.2.1 `damage_enemy()` 的 origin 已经可用

`damage_enemy()` 的签名**已经有 `origin: Vector3`** 参数：

```gdscript
func damage_enemy(id: String, amount: float, source: String, origin: Vector3, run: Dictionary, attacker_id: String = "") -> void:
```

且 `point := aim_position(unit)` 已算出受击点。所以方向 = `(point - origin).normalized()` **开箱即用**，无需改签名。

**origin 语义已正确**（三处调用都传对了）：

| 来源 | origin 传入值 | 方向是否正确 |
|---|---|---|
| 玩家开火 | `combat._apply_player_contact()` 传 `pivot`（枪口枢轴） | ✅ |
| 塔开火 | `structures.strike()` 传 `from`（炮口） | ✅ |
| 敌人攻击 | `forces.gd:1848` 传 `aim_position(unit)`（攻击者位置） | ✅ |

**这是本方案能低成本落地方向性反馈的关键** —— 方向数据早就存在，只是没被用上。

### 7.2.2 防止玩家开火反馈重复（重要）

玩家开火**已经**通过 `combat_visuals.shot()` 走了一条精细路径（3 帧碎片 + 挤压缩放 + 剪影闪白）。

**若同时调用 `impact()`，同一次命中会播两遍碎片。**

**解决方案（明确的分工）**：

| 路径 | 触发条件 | 负责的反馈 |
|---|---|---|
| `visuals.shot()` | **仅玩家开火** | 3 帧碎片、挤压缩放、剪影闪白、曳光、枪口特效 |
| `visuals.impact()` | **塔开火 / 爆炸 / 敌方单位 / 火焰** | 形态化碎片、冲击环、方向性迸发、创伤值震动 |

**具体实现**：在 `damage_enemy()` 中沿用现有的来源判断：

```gdscript
# 玩家开火已有 visuals.shot() 的精细路径，不再重复播碎片。
if source != "player":
    game.visuals.impact("enemy", tier, point, direction, cell, unit["id"], unit["kind"])
```

> **注意**：当前代码的 `enemy_hit()` 已经是同样的 `source != "player"` 判断 —— 本方案是把这个判断**升级**为完整的 `impact()` 调用，**不是新增一条重复路径**。

### 7.3 创伤值震动的统一管理

所有震动源（玩家开火、塔开火、敌人受击、爆炸、建筑受击）统一走一个创伤值累加器。

**新增** `scripts/core/field_shake.gd`（创伤值模型，替换上一版的覆盖式）：

```gdscript
extends RefCounted
# 创伤值镜头震动。
#
# 模型：事件累加 trauma[0,1]，每帧线性衰减，实际位移 = trauma²。
# 平方曲线让小事件几乎不晃、大事件很猛，且震动总能自行结束。
#
# 约束：只输出位移偏移，由调用方加到 camera.position。
# 绝不写回 camera_lead（否则鼠标静止后画面永久漂移）。

const TICK_SECONDS := 0.01
const DECAY_PER_SECOND := 1.85     # trauma 从 1 到 0 约需 0.54s

var trauma := 0.0
var _time := 0.0
var _seed := 0.0

## 累加创伤值。amount 为 0..1。超出上限的部分被丢弃。
func add(amount: float) -> void:
	if amount <= 0.0:
		return
	trauma = minf(1.0, trauma + amount)

## 每渲染帧推进。
func advance(delta: float) -> void:
	_time += delta
	trauma = maxf(0.0, trauma - DECAY_PER_SECOND * delta)

## 当前应施加的位移偏移(世界米)。
func offset() -> Vector3:
	if trauma <= 0.0:
		return Vector3.ZERO
	var shake := trauma * trauma          # ← 关键：平方曲线
	var max_offset := 0.052               # 上限约 3.2 px @720p（16.2m 视野宽）
	# 用多频正弦叠加，避免 rand() 每帧刷新造成的"蜂鸣感"。
	var t := _time
	var x := sin(t * 47.0 + _seed) * 0.55 + sin(t * 91.0 + _seed * 2.1) * 0.45
	var y := sin(t * 53.0 + _seed * 1.7) * 0.55 + sin(t * 103.0 + _seed) * 0.45
	var z := sin(t * 41.0 + _seed * 2.9) * 0.55 + sin(t * 79.0 + _seed * 1.3) * 0.45
	return Vector3(x, y, z) * max_offset * shake

## 当前应施加的 roll(弧度)。低强度时几乎不产生，避免晕眩。
func roll() -> float:
	if trauma <= 0.0:
		return 0.0
	var shake := trauma * trauma
	return sin(_time * 37.0 + _seed * 1.9) * deg_to_rad(1.6) * shake

## 立即清零（暂停、读档、场景切换时）。
func reset() -> void:
	trauma = 0.0
```

**创伤值来源表**：

| 事件 | trauma | 说明 |
|---|---|---|
| 玩家开火（pistol/smg/machine_gun） | 0.05 | 轻武器几乎不震 |
| 玩家开火（shotgun） | 0.14 | |
| 玩家开火（sniper） | 0.22 | 重武器 |
| 塔开火（basic/lookout/extractor） | 0.03 | 很轻 |
| 塔开火（shotgun/gatling） | 0.07 | |
| 塔开火（sniper） | 0.10 | |
| 敌人 L1 重击受击 | 0.10 | |
| 敌人 L2 暴击受击 | 0.22 | |
| 建筑/塔受击 | 0.14 | 玩家资产受损，需要注意 |
| 爆炸 | 0.30 | 慎用 |
| 玩家受伤 | 0.26 | 现有 HUD 红框抖动可保留 |

**低强度不震屏**：trauma 0.05 → 平方后 0.0025 → 实际位移 0.13mm。**等于不震**。这是平方曲线的天然效果，正是我们要的。

### 7.4 `low_shake` 的接入

| 模式 | trauma 缩放 | roll |
|---|---|---|
| 正常 | 1.00 | 1.00 |
| `low_shake` 开启 | **0.30** | 0.0（完全关闭 roll，防晕眩） |

> 研究明确建议："Reduce screen shake (scale trauma output by a 0–100% setting, default ~60–80%)" 与 "Reduce camera motion — cut shake roll and zoom punches"。
> 本项目 `low_shake` 已存在，只需接入。

### 7.5 `low_flash` 的降级语义（修订上一版的保留决定）

上一版我建议 P0 不动 `low_flash`。本次**因为要引入大量新特效，必须重新决策**。

**研究依据**：
> "Reduce/disable flashing (photosensitivity) — **replace white flashes with a static tint**."
> "keep any large-area flash at or under three flashes in any one-second window (WCAG 2.3.1)"

**新设计**：`low_flash` 开启时：

| 元素 | 关闭 `low_flash` | 开启 `low_flash`（修订后） |
|---|---|---|
| 枪口闪光 | 100% 幅度 | **保留 25% 幅度、2 tick**（静态色调，不闪） |
| 枪口火星 | 100% | **保留**（小碎片，不是大面积闪光） |
| 冲击环 | 100% | **保留**（细环） |
| 曳光 | 100% | 保留 100%（细线，非大面积闪光） |
| 敌人剪影闪白 | 淡出至象牙 | 不变（已是淡出，非闪烁） |
| 命中碎片 | 3 帧动画 | matte 静态 chip（现有） |
| 击杀全屏闪 | 无 | 无 |

**为什么保留部分**：完全关掉会让"我开火了"这件事**消失**，这比"闪得太厉害"更糟。研究也指出减少闪烁的正确做法是**替换为静态色调**而非删除。

> ⚠️ **必须同步修改的测试**：`impact_visual_test.gd:80`
> ```gdscript
> check(event.impact_fx_queued and not event.flash_queued and not event.tracer_queued,
> 	"Reduced flash keeps one muted contact and suppresses the muzzle flash and tracer.")
> ```
> 修订后 `flash_queued` 会为 true。**需改为**：
> ```gdscript
> check(event.impact_fx_queued and event.flash_queued and event.tracer_queued,
> 	"Reduced flash keeps a muted contact with a dimmed muzzle flash and its tracer.")
> ```
> 并增加对"闪光幅度被降低"的断言。

---

## 8. 塔的打击感平权 —— 完整清单

> 用户需求："我希望我的所有打击感同样作用于我的各种防御塔"

### 8.1 开火侧（塔 → 敌人）

| 反馈层 | 现状 | 本方案 |
|---|---|---|
| 开火音效 | ❌ **完全无声** | ✅ 6 形态专属音色 + 独立限流 |
| 出口闪光 | ❌ | ✅ 按形态（纸/水/咖啡/玻璃/齿轮/棱镜） |
| 火星迸发 | ❌ | ✅ 按形态 |
| 冲击环 | ❌ | ✅ 轻量版 r=0.12 |
| 炮口后坐 | ❌ | ✅ 装置整体后退 0.02m 后弹回（0.12s） |
| 创伤值震动 | ❌ | ✅ 0.03~0.10 |
| 弹道 | ✅ 已有 | 保留 |
| 命中反馈 | ⚠️ 只有小圆环 | ✅ 走统一 `impact()` 管线，与玩家同级 |

### 8.2 受击侧（敌人/爆炸 → 塔）

| 反馈层 | 现状 | 本方案 |
|---|---|---|
| 受击视觉 | ⚠️ 灰色碎石，全形态相同 | ✅ 6 形态专属（纸/水/咖啡液/玻璃/齿轮/棱镜） |
| 受击音效 | ⚠️ 只有 `wall`/`breach` | ✅ 6 形态专属音色 |
| 伤害数字 | ❌ **完全没有** | ✅ 冷蓝 `#8fb8d6`，血量 < 30% 转红 |
| 方向性 | ❌ 不知道从哪被打 | ✅ 碎片朝受击方向飞溅（需补 `origin` 参数） |
| 创伤值震动 | ❌ | ✅ 0.14 |
| 血条 | ✅ 已有 | 保留 |

### 8.3 塔的六形态视觉签名（汇总）

| 形态 | 开火特效 | 受击特效 | 开火音效 | 受击音效 |
|---|---|---|---|---|
| basic 打印机 | 纸屑飞舞（已有）+ 白光 | 纸屑 + 墨粉点 | 送纸 + 打印唰 | 撕纸 + 咔哒 |
| shotgun 饮水机 | 水流（已有）+ 水花 | 水花 + 塑料碎 | 水压喷射 | 水爆 + 塑料 |
| extractor 咖啡机 | （不攻击） | 咖啡液泼溅 + 碎瓷 | （提取时咝咝） | 陶瓷碎 + 液体 |
| lookout 显示器 | （不攻击） | 屏幕裂纹 + 玻璃碎 | （无） | 玻璃裂 + 电流 |
| gatling 打字机 | 纸带（已有）+ 齿轮火花 | 纸带 + 齿轮火花 | 齿轮连射 | 齿轮撞击 + 打字键 |
| sniper 投影仪 | 曳光（已有）+ 棱镜散光 | 镜片碎 + 光束散逸 | 光束贯穿嗡 | 光学碎 + 嗡鸣 |

---

## 9. 参数表（供实现直接引用）

### 9.1 新增文件：`scripts/combat/shot_feel.gd`

> **唯一数据源**。包含玩家武器 + 塔形态的全部表现参数。**不含任何战斗规则数值**。

```gdscript
extends RefCounted
# 打击感表现参数表。**不包含任何战斗规则数值。**
#
# 层级：
#   trauma_*   → 创伤值震动（0..1）
#   recoil_*   → 后坐顶枪（度 / 毫秒）
#   audio_*    → 音效分层增益
#   visual_*   → 视觉权重（相对倍率）
#
# 约束：时长字段全部为整数毫秒，保证 100Hz 物理步下可稳定复现。

const WEAPONS := {
	"weapon.pistol": {
		"trauma": 0.05, "shake_scale": 0.35,
		"recoil_pitch": 0.45, "recoil_yaw": 0.10, "recoil_recover": 120,
		"recoil_camera_pitch": 0.18,
		"audio_low": 0.90, "audio_high": 0.70, "audio_tail": 0.18,
		"audio_tail_decay": 90, "audio_pitch": 1.00,
		"visual_flash": 1.00, "visual_flash_ticks": 6,
		"visual_tracer": 1.00, "visual_tracer_ticks": 7,
		"visual_tracer_width": 1.00, "visual_color": "ffc97b",
		"visual_sparks": 3, "visual_spark_life": 9, "visual_ring": 0.13,
	},
	"weapon.smg": {
		"trauma": 0.05, "shake_scale": 0.30,
		"recoil_pitch": 0.22, "recoil_yaw": 0.06, "recoil_recover": 90,
		"recoil_camera_pitch": 0.09,
		"audio_low": 0.72, "audio_high": 0.62, "audio_tail": 0.12,
		"audio_tail_decay": 55, "audio_pitch": 1.12,
		"visual_flash": 0.66, "visual_flash_ticks": 4,
		"visual_tracer": 0.61, "visual_tracer_ticks": 5,
		"visual_tracer_width": 0.61, "visual_color": "fff4c9",
		"visual_sparks": 2, "visual_spark_life": 6, "visual_ring": 0.0,
	},
	"weapon.shotgun": {
		"trauma": 0.14, "shake_scale": 0.75,
		"recoil_pitch": 1.60, "recoil_yaw": 0.35, "recoil_recover": 240,
		"recoil_camera_pitch": 0.65,
		"audio_low": 1.20, "audio_high": 0.85, "audio_tail": 0.34,
		"audio_tail_decay": 220, "audio_pitch": 0.86,
		"visual_flash": 1.12, "visual_flash_ticks": 5,
		"visual_tracer": 0.87, "visual_tracer_ticks": 6,
		"visual_tracer_width": 0.87, "visual_color": "ffcc96",
		"visual_sparks": 6, "visual_spark_life": 13, "visual_ring": 0.18,
	},
	"weapon.sniper_rifle": {
		"trauma": 0.22, "shake_scale": 1.00,
		"recoil_pitch": 2.40, "recoil_yaw": 0.45, "recoil_recover": 380,
		"recoil_camera_pitch": 1.05,
		"audio_low": 1.35, "audio_high": 0.55, "audio_tail": 0.52,
		"audio_tail_decay": 340, "audio_pitch": 0.78,
		"visual_flash": 0.90, "visual_flash_ticks": 6,
		"visual_tracer": 0.84, "visual_tracer_ticks": 10,
		"visual_tracer_width": 0.84, "visual_color": "d8edff",
		"visual_sparks": 4, "visual_spark_life": 10, "visual_ring": 0.22,
	},
	"weapon.machine_gun": {
		"trauma": 0.05, "shake_scale": 0.28,
		"recoil_pitch": 0.16, "recoil_yaw": 0.05, "recoil_recover": 80,
		"recoil_camera_pitch": 0.07,
		"audio_low": 0.80, "audio_high": 0.68, "audio_tail": 0.14,
		"audio_tail_decay": 50, "audio_pitch": 0.96,
		"visual_flash": 0.76, "visual_flash_ticks": 4,
		"visual_tracer": 0.74, "visual_tracer_ticks": 5,
		"visual_tracer_width": 0.74, "visual_color": "f6d694",
		"visual_sparks": 2, "visual_spark_life": 6, "visual_ring": 0.0,
	},
}

const TOWERS := {
	"form.basic":     {"trauma": 0.03, "recoil": 0.020, "recoil_recover": 120, "spark": "paper",  "ring": 0.12, "color": "f2ead2"},
	"form.shotgun":   {"trauma": 0.07, "recoil": 0.026, "recoil_recover": 140, "spark": "water",  "ring": 0.14, "color": "a8d8ea"},
	"form.extractor": {"trauma": 0.03, "recoil": 0.014, "recoil_recover": 100, "spark": "coffee", "ring": 0.0,  "color": "8a5a3c"},
	"form.lookout":   {"trauma": 0.03, "recoil": 0.012, "recoil_recover": 100, "spark": "glass",  "ring": 0.0,  "color": "cfe6ef"},
	"form.gatling":   {"trauma": 0.07, "recoil": 0.022, "recoil_recover": 110, "spark": "gear",   "ring": 0.12, "color": "e8b06a"},
	"form.sniper":    {"trauma": 0.10, "recoil": 0.030, "recoil_recover": 180, "spark": "prism",  "ring": 0.16, "color": "c9b6f0"},
}

## 命中伤害分档阈值。
const TIER_LIGHT := 8.0
const TIER_CRITICAL := 25.0

## 伤害分档。
static func tier(amount: float, lethal: bool) -> String:
	if lethal:
		return "kill"
	if amount >= TIER_CRITICAL:
		return "critical"
	if amount >= TIER_LIGHT:
		return "heavy"
	return "light"

static func weapon(id: String) -> Dictionary:
	return WEAPONS.get(id, WEAPONS["weapon.pistol"])

static func tower(form: String) -> Dictionary:
	return TOWERS.get(form, TOWERS["form.basic"])
```

### 9.2 敌人受击视觉签名

```gdscript
# combat_visuals.gd
const ENEMY_IMPACT := {
	"soldier": {"chips": 4, "size": 1.00, "life": 18, "kind": "burst",  "trail": 0.00, "ring": 0.00},
	"medium":  {"chips": 5, "size": 1.15, "life": 20, "kind": "burst",  "trail": 0.12, "ring": 0.00},
	"heavy":   {"chips": 6, "size": 1.45, "life": 26, "kind": "chunk",  "trail": 0.00, "ring": 0.22},
	"ranged":  {"chips": 6, "size": 0.85, "life": 14, "kind": "shard",  "trail": 0.00, "ring": 0.00},
	"sapper":  {"chips": 7, "size": 1.05, "life": 22, "kind": "dust",   "trail": 0.00, "ring": 0.00},
	"boss":    {"chips": 8, "size": 1.70, "life": 32, "kind": "chunk",  "trail": 0.16, "ring": 0.42},
	"demon":   {"chips": 8, "size": 1.55, "life": 30, "kind": "ember",  "trail": 0.10, "ring": 0.36},
}
```

### 9.3 结构体受击视觉签名

```gdscript
const STRUCTURE_IMPACT := {
	"wall":  {"chips": 6, "size": 1.00, "life": 20, "tint": "c9a06a", "kind": "wood"},
	"base":  {"chips": 7, "size": 1.15, "life": 22, "tint": "d8d2c0", "kind": "cloth"},
	"tower": {"chips": 5, "size": 1.00, "life": 18, "tint": "b6c1c5", "kind": "device"},
}
const TOWER_IMPACT := {
	"form.basic":     {"tint": "f4efdc", "kind": "paper"},
	"form.shotgun":   {"tint": "9fd4e8", "kind": "water"},
	"form.extractor": {"tint": "6f4429", "kind": "coffee"},
	"form.lookout":   {"tint": "d6ecf4", "kind": "glass"},
	"form.gatling":   {"tint": "e8b06a", "kind": "gear"},
	"form.sniper":    {"tint": "c9b6f0", "kind": "prism"},
}
```

### 9.4 伤害数字样式表

```gdscript
const FLOAT_STYLES := {
	"normal":             {"color": "ff9c52", "scale": 1.00, "pop": 1.30, "drift": 0.10, "life": 36},
	"critical":           {"color": "ffe08a", "scale": 1.35, "pop": 1.55, "drift": 0.16, "life": 40},
	"kill":               {"color": "fff4d6", "scale": 1.20, "pop": 1.60, "drift": 0.14, "life": 44},
	"structure":          {"color": "8fb8d6", "scale": 1.00, "pop": 1.25, "drift": 0.08, "life": 34},
	"structure_critical": {"color": "e87562", "scale": 1.15, "pop": 1.45, "drift": 0.10, "life": 36},
	"player":             {"color": "f68172", "scale": 1.15, "pop": 1.40, "drift": 0.12, "life": 34},
	"blocked":            {"color": "9aa3a8", "scale": 0.90, "pop": 1.00, "drift": 0.00, "life": 28},
}
```

---

## 10. 实施计划

| 阶段 | 内容 | 文件 | 风险 | 工作量 |
|---|---|---|---|---|
| **P0** | 创伤值震动器 + 相机接入 + `low_shake` | 新 `field_shake.gd`、改 `main.gd` | 低 | 中 |
| **P0** | 统一 `impact()` 管线 + 敌人 L0/L1/L2 分档 | `combat_visuals.gd`、`forces.gd` | 中 | 中 |
| **P0** | 结构体伤害数字 + `origin` 参数 | `structures.gd`、`combat_visuals.gd` | 中 | 小 |
| **P1** | 伤害数字全面升级（pop/rise/fan-out/样式） | `combat_visuals.gd` | 中（需改测试） | 中 |
| **P1** | 敌人 7 类专属受击特效 | `combat_visuals.gd` | 低 | 大 |
| **P1** | 塔受击 6 形态专属反馈 + 音效 | `combat_visuals.gd`、`field_feedback.gd` | 低 | 中 |
| **P1** | 塔开火音效 + 出口闪光 + 炮口后坐 | `combat_visuals.gd`、`field_feedback.gd` | 低 | 中 |
| **P2** | 玩家开火三层特效 + 枪口烟 | `combat_visuals.gd`、`field_feedback.gd` | 低 | 中 |
| **P2** | 来源标记图标 | `combat_visuals.gd` | 低 | 小 |
| **P2** | `low_flash` 降级语义 | `combat_visuals.gd` + 测试 | **中（需改测试）** | 小 |

**建议顺序**：P0（震动 + 统一管线 + 结构体数字）先落地 → P1（敌人/塔的形态化反馈）→ P2（玩家开火特效、来源标记、low_flash 修订）。

**理由**：P0 三项是"信息缺失"类问题（结构体没有伤害数字、塔开火无声、反馈不同级），收益最大且不改变任何已有视觉语言。P1 是"锦上添花"的表现细化。P2 涉及 `low_flash` 语义变更，需要你确认（见 §12）。

---

## 11. 测试方案

### 11.1 新增 `tests/combat/impact_feel_test.gd`

| 测试项 | 断言 |
|---|---|
| 创伤值累加 | 两次 `add(0.15)` → trauma 0.30（不是 0.15） |
| 创伤值钳制 | `add(1.0)` 多次 → trauma ≤ 1.0 |
| 平方曲线 | trauma 0.1 的位移 < trauma 0.5 的位移 的 1/10 |
| 自然结束 | 推进 1 秒后 trauma == 0，offset == Vector3.ZERO |
| 不污染 lead | 震动后 `camera_lead` 不变 |
| `low_shake` | 开启时 trauma 输出 ≤ 正常 0.3×，roll == 0 |
| 结构体伤害数字 | 塔受击后 `floaters` 有一个冷蓝数字 |
| 结构体 origin | 碎片朝受击方向飞溅 |
| 塔开火有声 | `tower_shot` 后 `sound_requested` 被发出 |
| 塔开火限流 | 同形态在限流窗口内只发一次 |
| 伤害数字 pop | 第 0 tick 字号 > 第 8 tick 字号 |
| 伤害数字扇形 | 连续伤害的数字水平位置不同 |
| 伤害数字合并 | 同来源同格仍合并（保护现有测试） |
| 暴击样式 | 伤害 ≥ 25 用 `critical` 样式 |
| 击杀样式 | 致命一击用 `kill` 样式 |

### 11.2 必须回归的现有测试

| 测试 | 风险点 | 需要的修改 |
|---|---|---|
| `tests/combat/impact_audio_test.gd` | `check_body_over_gun` 是声学竞争断言；音效分层会抬高枪声能量 | 重新标定 margin，或把比较改为"撞击音 vs 枪声低频层" |
| `tests/combat/impact_audio_test.gd` | `check_samples()` 断言 7 个 `impact.*` 音色互不相同 | **保留 `impact.body_hit` key 不变**，新增的用新 key |
| `tests/combat/impact_visual_test.gd` | `low_flash` 语义修订 | 见 §7.5，需改断言 |
| `tests/combat/impact_visual_test.gd` | `check(visuals.floaters.size() == 1 and label.text == "2")` | **必须保留同来源合并** |
| `tests/combat/impact_visual_test.gd` | `(label.offset.y - label.font_size*0.5) * label.pixel_size > radius` | **必须保留 `offset.y` 剪影避让**，上升动画只能改 `position` |
| `tests/combat/player_impacts.gd` | `shot.impact_cue` / `hit_visible` 契约 | 不应受影响（新管线不改变 cue 语义） |
| `tests/combat/wave_lifecycle.gd` | 击杀流程 | 不应受影响 |
| `tests/acceptance/native_acceptance.gd` | 瞄准/弹道契约 | **顶枪不得改 `direction`** |

---

## 12. 待你确认的决策点

以下 4 项需要你拍板，其余我按推荐执行。

### 决策 1：`low_flash` 语义修订

| 选项 | 说明 |
|---|---|
| **A（推荐）** | `low_flash` 开启时保留 25% 幅度的枪口闪光 + 火星 + 曳光，砍掉大面积闪白。需修改 `impact_visual_test.gd` 的一个断言。 |
| B | 保持现状（`low_flash` = 完全关闭所有枪口相关视觉）。零测试风险，但该选项的用户会完全失去开火确认。 |

### 决策 2：塔开火音效的响度

塔可能同屏 10+ 个，`form.basic` 冷却 55 tick（约 0.55s）。10 个塔齐射 = 每 0.55 秒 10 声。

| 选项 | 说明 |
|---|---|
| **A（推荐）** | 塔音效比玩家枪声低 **6 dB**，且每形态独立限流（`basic: 12 tick`, `gatling: 6 tick`）。塔是背景，玩家枪声是前景。 |
| B | 塔音效与玩家枪声同响度。更"热闹"，但可能盖住玩家自己的枪声。 |
| C | 只给 `sniper` / `gatling` / `shotgun` 三个有攻击性的形态加音效，`basic` / `lookout` / `extractor` 保持安静。 |

### 决策 3：结构体伤害数字的信息量

| 选项 | 说明 |
|---|---|
| **A（推荐）** | 只显示本次伤害值（冷蓝）。血条已经显示总量，数字只补充"刚才掉了多少"。 |
| B | 显示 `伤害/当前HP`，如 `12/30`。信息更全，但数字更长、更容易遮挡。 |
| C | 只在血量跨越阈值时显示（低血量警告），不显示每次伤害。最克制，但玩家仍难知道每次掉多少。 |

### 决策 4：来源标记的实现复杂度

| 选项 | 说明 |
|---|---|
| **A（推荐）** | 塔/爆炸来源在数字左侧加一个 8px 图标。需要 `MAX_TEXT` 池从 18 → 36，多一个 Label3D 池。 |
| B | 不加图标，改用**数字颜色**区分来源（玩家橙 / 塔青 / 爆炸紫）。零额外节点，但颜色预算被占用（档位与来源混用）。 |
| C | 不做来源区分。最小改动。 |

---

## 13. 危险设计清单

| # | 危险 | 后果 | 规避 |
|---|---|---|---|
| 1 | **塔开火音效刷屏** | 10 个塔同屏 → 音频墙，盖住玩家枪声 | 每形态独立限流 + 塔音量低于玩家 6dB（决策 2） |
| 2 | **震屏伤害 `native_acceptance` 的弹道断言** | 回归失败 | 震动只改 `camera.position`，绝不影响 `aim_world` / `shot.direction` |
| 3 | **结构体 `damage()` 改签名破坏调用点** | 运行时报错 | `origin` 参数必须有默认值 `Vector3.INF`，旧调用点自动兼容 |
| 4 | **伤害数字上升后压住敌人剪影** | 违反 `impact_visual_test` 的避让断言 | 上升只改 `label.position`，避让靠 `label.offset.y` 不动 |
| 5 | **浮字 key 改为复合键破坏现有测试** | `floaters.size() == 1` 断言失败 | 同来源合并逻辑必须保留；复合键只区分来源 |
| 6 | **暴击阈值误伤正常伤害** | 普通怪常触发金字大数字 → 视觉噪音 | 阈值 25.0 需实测：手��� 2 点、SMG 2 点、狙击 30 点 → 只有狙击是暴击 |
| 7 | **`low_flash` 修订后闪光仍太快** | 光敏风险 | 闪光改 25% 幅度 + 2 tick（20ms），远低于 WCAG 的 3次/秒 |
| 8 | **统一 `impact()` 管线导致玩家开火反馈重复** | 同一次命中播两次碎片 | `impact()` **只在 `source != "player"` 时调用**；玩家开火继续走 `visuals.shot()` 精细路径（见 §7.2.2） |
| 9 | **创伤值在读档/切场景后残留** | 进入新战斗时莫名震动 | `restore()` / `transition()` 时调 `shake.reset()` |
| 10 | **塔受击特效用 `scuff()` 共用碎石模型** | 6 形态看起来一样 | 新增形态专属 mesh，`scuff()` 保留给土壤 |
| 11 | **枪口烟在长时间连射后堆积** | 遮住视野 | 硬上限 2 片并发 + 停火即消散 |
| 12 | **粒子/碎片数量超出 `MAX_FX = 72` 池** | 特效被静默丢弃（`take_effect` 扩容会 `new_effect()`，有性能代价） | 碎片用**一次多片 mesh**（一个 mesh 内含 N 片）而非 N 个独立节点 —— 沿用现有 `body_impact_model` 的做法 |
| 13 | **结构体数字与血条重叠** | 视觉冲突 | 数字位置比血条高 0.18m |

---

## 14. 已知取舍与未覆盖项

| 项 | 状态 | 说明 |
|---|---|---|
| 命中停顿 (Hitstop) | **不做** | 架构不兼容（见 GUN_FEEL_REWORK01 §4.3） |
| 顶枪改弹道 | **不做** | 破坏点击射击契约 |
| GPUParticles3D 粒子系统 | **不引入** | 破坏 tick 确定性 + 美术语言不一致 |
| 敌人击退 (Knockback) | **不做** | 敌人位置由 `forces` 的导航网格驱动，位移会影响寻路与占用；`unit["position"]` 是规则数据 |
| 手柄震动 | **未覆盖** | 当前无手柄绑定 |
| 屏幕后处理（暗角/色差） | **未覆盖** | 项目未使用 `WorldEnvironment` 后处理链，引入成本高 |
| 全屏击杀闪白 | **不做** | 光敏风险；已有声音+数字+倒地三重确认 |

---

## 15. 与 GUN_FEEL_REWORK01 的整合

两份文档需合并实施。整合后的最终模块清单：

| 模块 | 文件 | 来自 |
|---|---|---|
| 创伤值震动器 | `scripts/core/field_shake.gd` | 02 §7.3（**替换** 01 §5 的覆盖式模型） |
| 表现参数表 | `scripts/combat/shot_feel.gd` | 02 §9.1（**合并** 01 §12） |
| 后坐顶枪 | `art.gd` + `field_feedback.gd` | 01 §6 |
| 玩家音效分层 | `field_feedback.gd` | 01 §7 |
| 统一命中管线 | `combat_visuals.gd` | 02 §7.2 |
| 敌人形态化受击 | `combat_visuals.gd` | 02 §3 |
| 结构体形态化受击 | `combat_visuals.gd` | 02 §4 |
| 伤害数字升级 | `combat_visuals.gd` | 02 §6 |
| 塔开火反馈 | `combat_visuals.gd` + `field_feedback.gd` | 02 §5.3 |
| 玩家开火特效 | `combat_visuals.gd` | 02 §5.1 |
| `low_shake` 接入 | `main.gd` | 01 §5.3 |
| `low_flash` 修订 | `combat_visuals.gd` | 02 §7.5（**修订** 01 §8.3 的保留决定） |
