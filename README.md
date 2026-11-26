# Excavation Survival Tower Defense

Excavation Survival Tower Defense (ESTD) is a top-down desktop browser game prototype for course playtesters and players who enjoy planning defenses around terrain. In each run, dig through a seeded 40 × 96 map, earn resources, build defenses, and push north while enemies enter from the south.

I wanted each route you dig to matter for both exploration and defense. A passage that gives you room to build or speeds up your advance can also give enemies a way in.

## Play locally

Use Node.js 22.18 or later in the 22.x series, or Node.js 24 or later, with npm. Run these commands from the project directory.

```sh
npm ci
npm run dev
```

Open the local address printed by Vite to start the course Playtest Build. Add `?seed=12` for a repeatable map. In Windows PowerShell, substitute `npm.cmd` if the shell blocks `npm.ps1`. To serve the production build locally, run `npm run build` and then `npm run preview`. A hosted course build is not documented.

| Input | Action |
| --- | --- |
| WASD | Move. |
| Hold left mouse button | Dig an adjacent tile. After clearing it, keep holding and use WASD to continue in that direction. |
| Select a building card, then click the map | Place towers on visible unexcavated soil and other buildings on visible empty ground in the eight surrounding cells. Hold Shift to continue placing or Esc to cancel. |
| Click a ready building, then choose **合成** (Merge) | Inspect the result and merge when you are next to any of the four participating buildings. |
| Click a nearby tower, then choose **拆卸** (Dismantle) | Cease fire and recover one base card, or four from a merged tower, when its current attack cooldown ends. |
| E or **启动撤离装置** | Activate the evacuation device from its tile or an orthogonally adjacent tile. |
| R or **重试当前种子** | Restart with the current world seed. |
| **新开一局** | Start with a different world seed. |
| G | Toggle the grid. |

## Current course Playtest Build

I chose Challenge, W25, and Combined for a single course playtest configuration, with standard timing and fog of war. The build combines P0-L terrain-mounted towers with the reconstructed P0-K armored wall charge.

Research the level-two tool and dig to the northern goal. Activate the evacuation device, then keep both yourself and the 6 HP device alive until all 32 final enemies have spawned and resolved. They enter from the south in batches of 12 and 20 and follow passages you excavated. Starting evacuation stops new ordinary waves. Ordinary enemies already in play continue acting.

You start with a level-one tool and no currency, cards, or structures. Each point of actual terrain damage earns 0.1 currency. Select **建造科技设施** and place it on a legal neighboring tile for 10 currency. Level-two tool research costs 20. At least one of the first three paid crafts yields a wall or tower. The first wave brings eight enemies after 60 seconds. Rebuilding a lost facility preserves research completed during the run.

Walls start at 25 HP. Ordinary enemies collide once and are removed immediately. Armored enemies stop at physical contact outside the wall and charge for 900 ms. Towers can damage them during that window. A surviving attacker hits for twice the original wall damage at full health, scaled by remaining health, rounded up, and capped by the wall's durability. Economy and technology buildings have 1 HP and remain attackable. Enemies pursue the player or reachable targets, including the device during evacuation. Soil under mounted towers remains solid.

Four orthogonally connected level-one walls, towers, or producers of the same kind become ready to merge. The upgrade retains the oldest building's position. A wall or producer merge clears the other three tiles. A tower merge clears only their tower slots, with the soil and its HP intact. A level-two wall has 50 HP and carries forward lost HP. A level-two producer doubles its output per cycle. Towers retain their cooldown, and producers retain time spent on their current cycle.

I chose to build towers above the soil so that carving a passage and placing a defense can be separate decisions. A straight row or column of four towers makes a Piercing Tower. Other connected shapes make a Burst Tower. The tower profile shows its firing zones and exposed side barrels. The wall and producer merge preview still warns when three released ground tiles change a route.

| Candidate tower | Attack | Interval | Base range |
| --- | --- | ---: | ---: |
| Piercing Tower Lv.2 | Aims from one exposed side barrel and fires a single straight beam for 5 damage each to up to four enemies. | 750 ms | 7 tiles |
| Burst Tower Lv.2 | Deals 4 damage to its target and 2 to nearby enemies within 2 tiles of the impact. | 650 ms | 5 tiles |

All mounted towers fire through open water and friendly walls. Undug soil, rock, and other blocking structures stop the centerline. The visible barrel sets the firing origin, shifting the reach by roughly half a tile compared with its former center. Highland adds 2 tiles to either evolved tower's range. A site with no exposed side can still hold a tower and shows that no barrel is available. A mounted tower protects its soil from digging until dismantled. Terrain HP and passability carry through mounting, merging, and recovery.

Combined targets 200, 150, then 100 ms between releases as waves advance. An occupied southern entrance delays the next spawn. From the second depth stage, about a quarter of planned enemies are gold-ringed armored units with 14 HP, with the count rounded to the nearest whole enemy. Card crafts 1–3 cost 3, crafts 4–8 cost 6, and later crafts cost 9. Within each spawning wave or final batch, the first eight tower kills pay 2 currency each and later kills pay 1. Wall impacts earn no kill reward.

Recorded browser checks cover desktop Microsoft Edge on Windows. Play uses a keyboard and mouse, and the interface is in Simplified Chinese. Other browsers, platforms, and touch controls remain unverified. Difficulty and long-session balance still await human playtesting.

## Armored wall charge

I kept the 900 ms charge from the original P0-K candidate. The on-screen estimate shows the nominal impact if the enemy survives. The wave summary reports tower kills, wall blocks, and the nominal reduction on resolved armored impacts. A tower kill during the charge still earns the normal kill reward. Timing, queue pressure, and the readability of the cue remain open for human playtesting. [P0-K weekly report](docs/progress/2026-W48.md)

## Build and test

```sh
npm test
npm run typecheck
npm run build
npm run test:browser -- --playtest
npm run test:browser -- --legacy-playtest
npm run test:browser
npm run preview
```

The current player check covers paid soil-tower construction and merges, evacuation victory and defeat, and a southern-defense replay. The historical player suite builds the earlier placement rules in a temporary test directory. Run `node tests/terrain-tower-matrix.mjs` for the equal-budget staging and combat comparison.

The build writes the player distribution to `dist/`. Use `--playtest` to test this production output in a locally installed Edge. The historical browser suite builds its own temporary diagnostic artifact. Use `--normal-round` for standard-timing regression, or `--challenge`, `--building-balance`, `--contacts`, and `--midgame` for targeted suites. The tower evolution suite is available with `--tower-evolution`. The standalone test scripts `tests/browser-stress.mjs` and `tests/browser-midgame-perf.mjs` measure short load and sustained defense. Run `node tests/tower-specialization.mjs` for the matched radius and cooldown experiments and `node tests/tower-space-comparison.mjs` for the equal-cost construction comparison. Run `node tests/merge-timing.mjs` to compare automatic, early, and delayed merges. Use `node tests/browser-merge-performance.mjs --record` to measure selection and route previews under load in Edge. The historical tower load test remains available through `node tests/browser-tower-evolution-perf.mjs`. Run `node tests/browser-tower-targeting.mjs --record` for the targeting comparison and fogged performance in Edge. Run `node tests/tower-wall-matrix.mjs` for the matched wall, range, and economy comparisons. Run `node tests/browser-tower-wall-controlled.mjs --record` for the controlled Edge wall, range, and fog performance checks. Run `node tests/endgame-replay.mjs` for the paid strategy matrix. Pass `--random-seed=<seed>` to repeat its fifth seed.

For development diagnostics, start the dev server and use `?diagnostics=1&mode=play`. This opens the historical difficulty, building, and midgame selectors. Add `&debug=1` to access tools such as **玩家受击记录**. In this diagnostic environment, `&evolution=1` enables shape-based towers with the original combat values. Add `&merge=manual` to test the current interaction in the diagnostic build. Add `&evacuation=1&targeting=1&wallSynergy=1` to exercise the evacuation, body-aware targeting, and friendly-wall behavior in a diagnostic run. Historical immediate merges, arrival wins, and tower targeting remain available to regression tests. The player distribution accepts a world seed and uses its fixed playtest rules for every round.

## Project records

- [Weekly progress reports](docs/progress/README.md)
- [Credits, licenses, and AI disclosure](docs/CREDITS.md)
