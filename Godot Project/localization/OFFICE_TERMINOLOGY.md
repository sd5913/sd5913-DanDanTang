# Office terminology

The official title is Slack Off: Office Siege. The Simplified Chinese title is 摸鱼保卫战. Player-facing English uses US spelling and direct instructions. Menus, enemy announcements, and results carry the workplace humor.

## Menus and results

| English | Simplified Chinese | Meaning in play |
| --- | --- | --- |
| Clock In | 开始摸鱼 | Enter the field for a new run |
| Continue | 继续上次行动 | Resume the saved field checkpoint |
| Coffee Break | 茶歇中 | Pause screen title |
| Clock Out | 下班撤离 | Call for a helicopter, defend the landing zone, and board |
| Clocked Out! | 安全撤离 | Successful extraction and settlement |
| Overtime Won. | 行动结束 | A run ended without extraction |
| Employee Hideout | 员工藏身处 | Preparation, storage, and permanent progress |
| Equipment Research | 设备研究 | Paid upgrades at a working Slacker HQ |
| Furniture Salvage | 家具回收 | Break furniture to earn Department Funds |
| Department Funds | 部门经费 | Spendable run resource. Short HUD label: Funds / 经费. |
| Available Funds | 经费数量 | Current balance on purchase and safehouse screens. |
| Required Funds | 所需经费 | Price of a construction purchase. |
| Funds Spent | 经费支出 | Completed expenditure. |
| Funds Received | 经费到账 | Confirmed income. Specific credits name their source. |
| Budget Module | 预算模块 | Element module bought with Funds. Never 金 (gold). |
| Budget square | 预算方阵 | Module placement shape. Never 金方阵. |
| Budget line | 预算直线 | Module placement shape. Never 金直线. |

Currency is always 经费 or 预算. The older 金 (gold) wording is gone from
player-facing text.

Pause and Resume are the controls for entering and leaving a Coffee Break. Deploy is used for equipment placement. The landing zone is the marked area used during Clock Out.

## The run, the shift, and the desk

A run is a work shift. The Chinese word for it is 工作, never 远征 (expedition): the
player is a slacker working a shift, not a hero on a quest. English uses shift
and run interchangeably depending on the line, and both mean the same thing.

| English | Simplified Chinese | Meaning in play |
| --- | --- | --- |
| Shift | 工作 | One run of the game, from Clock In to Clock Out |
| Shift Report | 工作复盘 | The end-of-run summary screen |
| Time on shift | 工作用时 | How long the current run lasted |
| Desk No. | 工位号 | The per-run seed, shown as the player's desk number |
| Worked Past Clocking Out | 工作超时 | The run ended with the player downed |
| End Run | 结束行动 | Button that abandons the current run |

The Chinese PO msgid is still the old source string, so existing code that
passes the literal keeps resolving. Only the visible translation changes.

## The office-absurd vocabulary

Both catalogs carry the same voice. When one language uses a word, the other
uses its office equivalent, so a player switching languages reads the same joke.

| Fantasy / military wording | Office wording | English | Simplified Chinese |
| --- | --- | --- | --- |
| Expedition | Work shift | Shift | 工作 |
| Battlefield | Office floor | Time is live | 楼层时间照常流动 |
| Mission / task | Job assignment | Shift | 工作 |
| Enemy unit | Coworker | an enemy | 加班同事 |
| Raid | Shift | Shift | 工作 |
| Kill | Performance review | Performance Bonus | 绩效奖金 |
| Damage | Processing volume | damage | 处理量 |
| Supplies | Office stock | Office Supplies | 办公物料 |
| Ammo supply | Spare consumables | Ammo supply | 备用耗材 |
| Gold | Budget | Budget | 预算 |

Rules:

- Chinese never shows 远征, 阵亡, 战场, 敌人, 单位, 物资, 伤害, 击杀, 补给,
  出击, 金, 金模块, 金方阵, or 金直线 in visible text. The English catalog
  likewise avoids Expedition, Casualt, Raid, Kill, Gold Module, Gold square,
  and Gold line. The `locale_default_test` suite enforces both lists.
- Chinese keeps the established 楼层 (floor), 存档 (save), and 种子 (seed)
  wording so it stays consistent with the rest of the interface. Only the
  fantasy vocabulary is replaced, never a teammate's house style.
- The Chinese msgid stays the legacy source literal, so code that passes the
  old string keeps resolving. Only the msgstr changes.

## Buildings and office roles

| English | Simplified Chinese | Meaning in play |
| --- | --- | --- |
| Slacker HQ | 摸鱼据点 | Player-built base for production, crafting, research, and radio calls |
| Barricade | 防御桌 | Player-built wall with an openable gate |
| Management HQ | 管理部门总部 | Enemy camp and source of overtime waves |
| Management Dispatch | 管理部门调度 | Live wave status in the field HUD |
| Overtime Wave | 催工攻势 | An enemy wave sent out by Management HQ |
| Corporate Compliance | 总部审计组 | Late third-party threat. Its legacy source key also appears as 天魔. |
| Office Staff | 加班员工 | Ordinary enemy |
| Team Lead | 催工组长 | Medium close-range enemy |
| Overtime Officer | 催工专员 | Ranged enemy |
| Demolition Crew | 强拆员 | Heavy enemy |
| Facility Technician | 设施维修员 | Sapper |
| Department Director | 部门总监 | Field boss |
| North Station | 北站 | Progression from one tier to the next |
| Service Hall | 后勤走廊 | Office wayfinding on an existing passage |
| Records Hall | 档案走廊 | Wayfinding toward records and storage |
| Executive Hall | 管理层走廊 | Wayfinding in deeper office areas |

## Tower forms and equipment

| English | Simplified Chinese | Meaning in play |
| --- | --- | --- |
| Basic Tower | 基础塔 | Generic reference to the starting tower form |
| Printer Tower | 打印机塔 | Historical name displayed on older receipts |
| Planter Tower | 盆栽防御塔 | Basic form in the current office maps |
| Shotgun Printer | 打印机霰弹塔 | Shotgun form in the current office maps |
| Coffee Maker Extractor | 咖啡机提取塔 | Extractor form in the current office maps |
| Gatling Water Cooler | 饮水机连射塔 | Gatling form in the current office maps |
| Spread Copier | 散射复印机 | Legacy Shotgun form label |
| Budget Shredder | 预算碎纸机 | Legacy Extractor form label |
| High-Speed Copier | 高速复印机 | Legacy Gatling form label |
| Long-Range Stapler | 远程订书机 | Sniper form |
| Watch Switchboard | 值班电话台 | Lookout form |

## Player communication devices

| Internal rule ID | English | Simplified Chinese | Field role |
| --- | --- | --- | --- |
| `weapon.pistol` | Nokia Brick | 诺基亚板砖 | Steady single shot |
| `weapon.smg` | Smartphone | 智能手机 | Rapid fire |
| `weapon.shotgun` | Office Desk Phone | 办公室座机 | Close spread |
| `weapon.sniper_rifle` | Orchard Pro | 果系商务机 | Long-range precision |
| `weapon.machine_gun` | Droid Flagship | 安卓旗舰终端 | Sustained fire |

The Staff Terminal (员工工作台) presents the device catalog and existing staff services. Field Checkpoint is 办公区存档 and Equipment Room is 设备储藏室. The old weapon words are legacy display keys. Profiles and rule IDs continue to resolve them, and historical records can still be displayed in either language. Tier identifies progression, and tiles measure distance and placement.

## Communication device research

The Nokia Brick is standard issue and requires no research. Each of the four other devices needs its own components I, II, and III in the permanent archive. Completing the matching research grants unlimited spare supplies. Magazine size and reload time stay the same. The research panel, collection, catalog, and backpack share the device names above.

| English component series | Simplified Chinese component series | Stable component IDs |
| --- | --- | --- |
| Smartphone Part I, II, III | 智能手机组件 I、II、III | `blueprint.smg.i`, `blueprint.smg.ii`, `blueprint.smg.iii` |
| Office Desk Phone Component I, II, III | 办公室座机组件 I、II、III | `blueprint.shotgun.i`, `blueprint.shotgun.ii`, `blueprint.shotgun.iii` |
| Orchard Pro Component I, II, III | 果系商务机组件 I、II、III | `blueprint.sniper_rifle.i`, `blueprint.sniper_rifle.ii`, `blueprint.sniper_rifle.iii` |
| Droid Flagship Component I, II, III | 安卓旗舰终端组件 I、II、III | `blueprint.machine_gun.i`, `blueprint.machine_gun.ii`, `blueprint.machine_gun.iii` |

| English | Simplified Chinese | Meaning in play |
| --- | --- | --- |
| Permanent Reserve Research | 永久备弹研究 | Employee Hideout research for a specific device |
| Parts Archived | 归档组件 | Distinct components in the permanent archive |
| Research Complete | 已完成研究 | Unlimited spare supplies are active for that device |
| Archived | 永久归档 | Discoveries that survived settlement and entered the permanent archive |
| This Run | 本次识读 | Knowledge acquired during the current run |
| Carried / New | 携带 / 增量 | Current carried entries and distinct sources eligible to add to the permanent archive |
| Communication Devices | 通讯设备 | Collection group for the four device component series |

The three Smartphone Part display keys and their historical component IDs remain compatible with old profiles. Collection still lists the five specialist tower blueprint lines. Paid upgrades at a working Slacker HQ continue to use Equipment Research.

## Current devices and doors

| English | 简体中文 | Mechanic |
| --- | --- | --- |
| Printer Tower | 打印机防御塔 | Basic single-target defense. |
| Water Cooler Shotgun | 饮水机霰弹塔 | Desktop close-range area attack. |
| Coffee Maker Extractor | 咖啡机提取塔 | Recovers Department Funds from eligible targets and terrain. |
| Monitor Lookout | 显示器瞭望塔 | Reconnaissance and support. |
| Typewriter Gatling | 打字机连射塔 | Ground-mounted sustained fire. |
| Projector Sniper | 投影仪狙击塔 | Long-range attack. |
| Office Door | 办公室门 | On new maps a closed door blocks crossing its marked grid edge. |
| Slacker HQ | 摸鱼据点 | Produces Department Funds and provides services. |
