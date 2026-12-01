# Weekly Progress

I use these reports to record the design choices, implementations and tests behind the desktop browser prototype and the native Godot edition. The original index dates the early retrospectives to 20 November 2026. I revised their evidence and links on 26 November 2026. Dates and ISO weeks use Asia/Shanghai time (UTC+08:00). A dated design, a Git checkpoint, a scheduled review, and a test record establish different milestones.

| ISO week | Dates in 2026 | Focus and evidence |
| --- | --- | --- |
| [2026-W43](2026-W43.md) | 19–25 October | Concept exploration. The reported start and early ideas come from recollection. |
| [2026-W44](2026-W44.md) | 26 October–1 November | GDD v0.2 dated 31 October. Excavation, numeric walls, building cards, and the initial prototype plan. |
| [2026-W45](2026-W45.md) | 2–8 November | First working interaction scheduled in the course template. Team delivery and review remain unverified. |
| [2026-W46](2026-W46.md) | 9–15 November | Integrated experience scheduled in the course template. Team delivery and review remain unverified. |
| [2026-W47](2026-W47.md) | 16–22 November | Inspectable prototype checkpoints on 19–21 November. Challenge, manual merging, evacuation, and evolved tower targeting. |
| [2026-W48](2026-W48.md) | 23–29 November | Reconstructed armored wall charge and P0-L terrain-mounted towers. Timing, usability, and balance await human playtesting. |
| [2026-W49](2026-W49.md) | 30 November–6 December | Recorded through 1 December. R1 and R2 browser development, v1.2 enemy and opening updates, and the first native Godot Windows package with extraction, recovery and frame-time verification. |

## Development at a glance

| Stage | What changed and where it stands |
| --- | --- |
| Concept and core design | I moved from a survival and building loop toward one shared excavated map for player and enemies. GDD v0.2 dated the grid design, northern progression, and the numeric wall rule. The first concept date comes from recollection. [W43](2026-W43.md) · [W44](2026-W44.md) |
| Greybox and expedition | I expanded the 24 × 32 test room through fixed 24 × 96 corridors to a seeded 40 × 96 expedition. The course history shows terrain HP, movement, enemy routes, tool research, terrain tiers, biomes, and fog. [W47 implementation and records](2026-W47.md) |
| Construction and pressure | I combined nearby construction, paid cards, run-wide research, and connected building upgrades with a zero-resource Challenge. I kept one player entry while testing pace, wall durability, armored units, and income in separate comparisons. [W47 Challenge and tower decisions](2026-W47.md) |
| Tower specializations and evacuation | I made the tower shape determine Piercing or Burst, gave the player control over merge timing, and used a defended extraction to close the run. The course baseline at the time was P0-J-FIX02 (`f4321b8`). [W47 evacuation and targeting](2026-W47.md#evacuation-and-targeting) |
| Armored wall charge | The documented P0-K rules have been reconstructed from the course baseline. The 900 ms timing and balance await human playtesting. P0-K-FIX01 remains a proposal. [W48 candidate and its limits](2026-W48.md) |
| Terrain-mounted towers | P0-L uses solid soil foundations, exposed side barrels, straight automatic Piercing, and nearby dismantling with card recovery. [W48 terrain-tower checks](2026-W48.md#p0-l-terrain-towers-and-passages) |
| Native Windows expedition | The Godot release adds traversable height, three map tiers, helicopter extraction and a persistent warehouse. Windows input and frame-time checks are recorded for the packaged build. Human playtesting remains open. [W49 native development and release](2026-W49.md#1-december) |

## Ideas without dated implementation milestones

I considered regional outposts and loot, fishing, additional mining and explosive options, larger maps and more ways to build or defend. The weekly entries record the map dimensions and region effects that shipped. The native edition already has a craftable explosive. The additional ideas above have no dated implementation milestone.

Recorded contributor attribution and AI assistance are in the consolidated credits. [Project credits](../CREDITS.md)
