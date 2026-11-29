# Excavation Survival Tower Defense

Excavation Survival Tower Defense is a top-down browser prototype. Shoot through soft ground, earn gold, build a defense in the southern battlefield, and counterattack the enemy camp.

I want excavating a route to change how both sides can move and fight. I chose to let players build the same tower on intact soil or open ground so they can defend both narrow passages and open areas.

## Play locally

Use Node.js 22.18 or later in the 22.x series, or Node.js 24 or later, with npm. From the project directory run:

```sh
npm ci
npm run dev
```

Open Vite's local address. The root page starts the R1 combat drill. Add `?seed=12` to repeat a map. In PowerShell use `npm.cmd` if needed.

| Input | Action |
| --- | --- |
| WASD | Move while shooting. |
| Mouse and left button | Aim and fire. Hold to keep firing as the pistol cycles. |
| F | Reload. |
| Building button and a map click | Spend gold on a valid site. Esc cancels the preview. |
| 拆卸塔 and a map click | Dismantle a nearby tower for a partial refund. |
| R or 重试当前种子 | Restart with the same seed. |
| 新开一局 | Start with a different seed. |

## R1 combat drill

You start with a pistol, 12 HP, and zero gold. Five shots break a soft soil tile and pay 2 gold. An enemy kill pays 1 gold. A basic tower and a wall each cost 5 gold. Build towers on intact excavatable soil or empty ground in current sight, including ground you have dug out. Walls require empty spaces in the eight neighboring cells. Both buildings require a free building slot and clearance from units.

Soil-mounted towers keep their intact foundations and fire from exposed side barrels. Ground towers fire from the cell center and leave the route walkable. Enemies can select and attack a ground tower in close range. They keep moving after destroying it. Both tower placements use the same 12 HP candidate and fire 2-damage shots every 550 ms at up to 144 world pixels. Tower fire passes through friendly walls, ground towers and open water. The pistol also passes through ground towers and still stops at friendly walls. Intact soil and rock block fire. Hover a tower to see its firing zone.

Dismantle a visible neighboring tower to recover 2 gold after 350 ms, with an 800 ms redeployment lock on the cell. Enemy destruction pays no refund. Both forms of removal preserve the terrain beneath the tower.

The camp sleeps for 60 seconds, then gathers a group of six soldiers. Attacking the camp or its defenders can start local self-defense early. The camp keeps producing while dispatched enemies are active. Enemies gather outside walls and continue attacking until the wall falls. Four ordinary soldiers can occupy one tile. Heavier soldiers occupy the full tile and enter the roster later.

Destroy the camp and defeat its remaining soldiers to complete the drill. Losing all health ends the run in defeat. These values are playtest candidates. Windows desktop Microsoft Edge has automated coverage. Long sessions, balance, and input feel remain open for human playtesting.

## Build and test

```sh
npm test
npm run typecheck
npm run build
npm run test:browser -- --playtest
npm run preview
```

The Edge playtest suite runs a zero-resource opening with paid soil and ground towers, wall defense, tower destruction, victory, and defeat scenarios against `dist/` with normal game timing. Run `node tests/browser-r1.mjs --record` to keep local evidence. Historical browser suites use their own builds through `--normal-round`, `--legacy-playtest`, or `--legacy-soil-playtest`.

## Rule replay and engine migration

I chose Godot as the target engine for a future migration. The current playable reference is the R1 web build. R1 content definitions have stable IDs and a JSON-compatible versioned structure. The browser translates input into run actions and draws the resulting state. The progression schema and settlement rules are exercised in tests. The R1 game does not write profile data.

Grid positions are zero-based `{ col, row }`. The origin is the top-left, with right and down positive. The web simulation uses 24 world pixels per tile. Cell centers take a half-tile offset and world-to-grid conversion rounds down. Pointer coordinates start in CSS pixels and pass through the camera offset and scale. Canvas backing pixels use a separate device-pixel ratio. Movement speed is world pixels per second. R1 advances in 10 ms simulation steps using elapsed browser time with a cap of 100 ms per frame.

The expedition generator and the R1 southern-opening recipe are both at version 1. The map uses `lcg32-numerical-recipes` v1. Advance unsigned state as `(1664525 * state + 1013904223) mod 2^32`, then select an index with `floor(state / 2^32 * limit)`. The map samples include requested and effective seeds, fallback state, selected tile contents and FNV-1a 32-bit fingerprints of the final row-major layout markers, with no row separators. Reproducing a layout in Godot requires matching the generator and recipe in addition to the PRNG.

The portable fixtures describe both tower supports and same-step destruction and refund outcomes in [R1 rule cases](tests/fixtures/r1-portable-rules-v1.json), [world samples and random vectors](tests/fixtures/r1-world-v1.json), and [profile settlement](tests/fixtures/progression-settlement-v1.json). Run `npm test` to replay them in TypeScript. Movement, collisions, enemy pathfinding, storage and export still need implementation and verification on the Godot target.

## Project records

- [Weekly progress reports](docs/progress/README.md)
- [Credits, licenses, and AI disclosure](docs/CREDITS.md)
