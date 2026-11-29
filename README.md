# Excavation Survival Tower Defense

Excavation Survival Tower Defense is a top-down browser prototype. Shoot through rockbound terrain, fund a defense and a research base, and carry the blueprints you discover out through the northern extraction site.

I want excavating a route to change how both sides can move and fight. I chose to let players build the same tower on intact soil or open ground so they can defend both narrow passages and open areas.

## Play locally

Use Node.js 22.18 or later in the 22.x series, or Node.js 24 or later, with npm. From the project directory run:

```sh
npm ci
npm run build
npm run preview -- --port 5175 --strictPort
```

Open [the local playtest](http://127.0.0.1:5175/). The root page opens R2 sortie preparation. Select **开始探索** to begin the run and start the camp timer. Add `?seed=12` to repeat a map. In PowerShell use `npm.cmd` if needed.

| Input | Action |
| --- | --- |
| WASD | Move while shooting. |
| Mouse and left button | Aim and fire. Hold to keep firing as the pistol cycles. |
| 1 / 2 | Switch between the pistol and an available submachine gun. |
| F | Reload the current weapon. |
| E | Collect a nearby blueprint or begin extraction. |
| Building button and a map click | Spend gold on a valid site. After a rejected click, choose another tile or press Esc to cancel. |
| 拆卸 and a map click | Dismantle a nearby tower or base for a partial refund. |
| R or 重试当前种子 | Restart with the same seed. |
| 新开一局 | Start with a different seed. |

## R2 exploration and extraction

You start with a pistol, 12 HP, and zero gold. Five shots break a soft soil tile and pay 2 gold. An enemy kill pays 1 gold. A basic tower and a wall each cost 5 gold. Build towers on intact excavatable soil or empty ground in current sight, including ground you have dug out. Walls require empty spaces in the eight neighboring cells. All construction requires a free building slot and clearance from units.

Soil-mounted towers keep their intact foundations and fire from exposed side barrels. Ground towers fire from the cell center and leave the route walkable. Enemies can select and attack a ground tower in close range. They keep moving after destroying it. Both tower placements use the same 12 HP candidate and fire 2-damage shots every 550 ms at up to 144 world pixels. Tower fire passes through friendly walls, ground towers and open water. The pistol also passes through ground towers and still stops at friendly walls. Intact soil and rock block fire. Hover a tower to see its firing zone.

A **base** costs 20 gold. It occupies a construction slot on visible open ground and leaves the route walkable. Bases share production of one gold every three seconds and give access to tower, player, and economy research. A purchase offers up to three upgrades, and you choose one. Category prices start at 50, then 100, then 150 gold, and attributes cap at level 3 for this playtest.

The starting pistol can excavate all three soil tiers. Their current playtest values are 5, 30 and 80 HP. Breaking a tile earns 2, 3 or 4 gold respectively. Aim at exposed soil to see its remaining HP, damage per hit and estimated hits left. Each level of mining research adds one soil damage per hit to both weapons. The SMG fires faster, but its initial 72 rounds leave an intact tier III tile at 8 HP without research. You can switch back to the pistol to finish the opening.

Dismantle a visible neighboring tower or base to recover 2 or 8 gold after 350 ms. The cell has an 800 ms redeployment lock. Enemy destruction pays no refund. The terrain beneath the building is preserved.

The camp sleeps for 60 seconds, then gathers a group of six soldiers. Attacking the camp or its defenders can start local self-defense early. The camp keeps producing while dispatched enemies are active. Enemies gather outside walls and continue attacking until the wall falls. Four ordinary soldiers can occupy one tile. Heavier soldiers occupy the full tile and enter the roster later.

Collect a blueprint to try the submachine gun with a 24-round magazine and 48 reserve rounds. Three different blueprints grant unlimited reserve. Archived blueprints count toward the three. You can extract with any number of discoveries and choose to carry the gun on a later sortie once all three have been archived.

Approach the northern device and press **E** to extract for three seconds. Moving out of range, taking damage, shooting, reloading, or placing construction interrupts extraction. Destroying the camp stops enemy production. The run continues until extraction or defeat.

A successful extraction saves blueprints to the browser profile for this origin. Stay on the same host and port to keep using that profile. A failed save remains on the result screen for retry or export. The preparation screen can import an exported result. A restart or defeat discards unarchived discoveries. The browser prototype has no mid-run resume. Ramp-up, combat pressure and balance remain playtest candidates.

## Build and test

```sh
npm test
npm run typecheck
npm run build
node tests/browser-r2.mjs
node tests/browser-r2-archive.mjs
node tests/browser-r2-legacy-save.mjs
node tests/browser-r2-failure.mjs
npm run preview -- --port 5175 --strictPort
```

The R2 Edge replay uses the production build in `dist/` and an isolated browser profile. The archive suite verifies native storage and fault recovery separately. R1's scenarios remain available in an isolated build via `node tests/browser-r1.mjs`.

## Rule replay and engine migration

I chose Godot as the target engine for a future migration. The current playable reference is the R2 web build. Content definitions use stable IDs and versioned JSON-compatible data. The browser translates input into run actions and draws the resulting state. The R2 profile wraps the v1 archive and stores settlement receipts with the collection. The primary archive and settlement receipts share a single IndexedDB record. A read-write transaction merges and commits each settlement, including when two tabs save at the same time. The small pending recovery packets use local storage.

Grid positions are zero-based `{ col, row }`. The origin is the top-left, with right and down positive. The web simulation uses 24 world pixels per tile. Cell centers take a half-tile offset and world-to-grid conversion rounds down. Pointer coordinates start in CSS pixels and pass through the camera offset and scale. Canvas backing pixels use a separate device-pixel ratio. Movement speed is world pixels per second. R2 advances in 10 ms simulation steps using elapsed browser time with a cap of 100 ms per frame.

R2-FIX01 uses expedition generator v3 and strata recipe v2. Each of the two dense seams has a one-tile pocket along its central crossing. Tests can still replay the previous v2 generator and recipe v1. R1's generator v1 fingerprints remain covered separately. Exploration placement and research derive separate random streams from the world seed. The map uses `lcg32-numerical-recipes` v1. Advance unsigned state as `(1664525 * state + 1013904223) mod 2^32`, then select an index with `floor(state / 2^32 * limit)`. The map samples include requested and effective seeds, fallback state, selected tile contents and FNV-1a 32-bit fingerprints of the final row-major layout markers, with no row separators. Reproducing a layout in Godot requires matching the generator and recipe in addition to the PRNG.

Portable fixtures cover [R1 tower rules](tests/fixtures/r1-portable-rules-v1.json), [current R2 maps and blueprint locations](tests/fixtures/r2-world-v3.json), [terrain damage and mining research](tests/fixtures/r2-terrain-efficiency-v1.json), [R2 progression](tests/fixtures/r2-progression-v1.json), and [R2 archive settlement](tests/fixtures/r2-archive-v1.json). Run `npm test` to replay them in TypeScript. Movement, collisions, enemy pathfinding, storage and export still need implementation and verification on the Godot target.

## Project records

- [Weekly progress reports](docs/progress/README.md)
- [Credits, licenses, and AI disclosure](docs/CREDITS.md)
