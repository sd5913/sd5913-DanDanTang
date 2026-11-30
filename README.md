# Excavation Survival Tower Defense

Excavation Survival Tower Defense is an expedition game about mining a route, building a defense and deciding what to carry home. The native Godot project and its browser predecessor share this repository.

I want excavating a route to change how both sides can move and fight. I chose to let players build the same tower on intact soil or open ground so they can defend both narrow passages and open areas.

## Play on Windows

Open [the native project](Godot%20Project/project.godot) in Godot 4.7.2 Standard and run the main scene. The Windows release uses an embedded resource pack. The native expedition starts in a safehouse. The northern station advances the expedition after the camp falls. A radio call, signal flare and helicopter let the player bring items home.

In the Windows release, open `ESTD.exe` and choose **出击**. Move with WASD and hold the left mouse button to fire at terrain or enemies. Press T, Y or U to choose a tower, wall or base, then left-click a valid tile. Use B for the backpack, E to interact, R to reload the SMG and F to light a signal at the landing site. Drag an item from the backpack to a visible target. With an explosive in the backpack, press G and click its target. Hold E for three uninterrupted seconds to board. After destroying the third-tier camp, take the helicopter to complete the expedition. Esc cancels the current operation or pauses the field. Press F5 to save while playing. The game confirms when the checkpoint has been written. The browser edition below has its own controls.

To test or export the native project from PowerShell, install the matching Windows x86-64 Godot export template and set `GODOT_PATH` to the engine's console executable.

```powershell
& ".\Godot Project\tools\windows.ps1" -Action check
& ".\Godot Project\tools\windows.ps1" -Action test
& ".\Godot Project\tools\windows.ps1" -Action export -Output ".\Godot Project\build\ESTD.exe"
```

### Browser edition

Pull the latest `main`, then double-click **[Play ESTD.exe](./Play%20ESTD.exe)** in the repository folder. The launcher includes the game, starts a local server and opens your default browser at `http://127.0.0.1:5175/`. Click **开始探索** in the safehouse. Keep the launcher window open while playing and close it before pulling the next update. Use the same browser profile to keep your collection. If that port is occupied by another version, close its launcher or preview window and try again.

## Run the browser edition from source

Use Node.js 22.18 or later in the 22.x series, or Node.js 24 or later, with npm. From the project directory run:

```sh
npm ci
npm run build
npm run preview -- --port 5175 --strictPort
```

Open [the local playtest](http://127.0.0.1:5175/). The root page opens the v1.2.4 safehouse. Walk to a terminal with WASD and press **E**, or click it. The archive shows your collection and the trophy stand shows the Warden title. At the sortie terminal, select **开始探索** to start the expedition clock. Add `?seed=12` to repeat a map. In PowerShell use `npm.cmd` if needed.

| Input | Action |
| --- | --- |
| WASD | Move while shooting. |
| Mouse and left button | Aim and fire. Hold for continuous pistol fire without reloading. |
| 1 / 2 | Switch between the pistol and an available submachine gun. |
| F | Reload the submachine gun when equipped. |
| E | Interact with a nearby pickup, guarded cache, Warden seal or extraction site. |
| Building button and a map click | Spend gold on a valid site. After a rejected click, choose another tile or press Esc to cancel. |
| 拆卸 and a map click | Dismantle a nearby tower or base for a partial refund. |
| Drag a card | Grab the card on the map and release it on a visible tower, a module site, or the run inventory. Esc cancels the drag. |
| 卡片与模块 | Claim pending cards, select a tower for a module, rotate a four-cell group or dismantle it. |
| R or 重试当前种子 | Restart with the same seed. |
| 新开一局 | Start with a different seed. |

## Building an expedition

You start with a pistol, 12 HP, and zero gold. Five shots break a soft soil tile and pay 2 gold. An enemy kill pays 1 gold. A basic tower and a wall each cost 5 gold. Build towers on intact excavatable soil or empty ground in current sight, including ground you have dug out. Walls require empty spaces in the eight neighboring cells. All construction requires a free building slot and clearance from units.

The field camera normally frames nine tiles across. Your starting fog reveal radius is 3.5 tiles. Each level of vision research adds one tile, up to 6.5.

Soil-mounted towers keep their intact foundations and fire from exposed side barrels. Ground towers fire from the cell center and leave the route walkable. Enemies can select and attack a ground tower in close range. They keep moving after destroying it. Both placements start with 12 HP. An unresearched basic tower fires for 2 damage every 550 ms with 144 world pixels of range on ordinary terrain. On high ground it gains another tile of range. Tower fire passes through friendly walls, ground towers and open water. The pistol also passes through ground towers and still stops at friendly walls. Intact soil and rock block fire. Hover a tower to see its firing zone.

A **base** costs 20 gold. It occupies a construction slot on visible open ground and leaves the route walkable. Bases share production of one gold every three seconds and give access to tower, player, and economy research. A purchase offers up to three upgrades, and you choose one. Each category tracks its own purchases. The first three cost 12, 18 and 24 gold, then the price stays at 30. You can focus a research choice before paying. The other choices are drawn when you pay. You can still claim a paid choice if the base falls. Tower damage, speed and range reach level 10. Player and economy attributes reach level 3. A working plains base increases shared production by 20%. Additional plains bases keep that same bonus.

The starting pistol can excavate all four soil tiers. The two main routes cross soil with 5, 30 and 80 HP. Optional side chambers have 120 HP soil. The respective rewards are 2, 3, 4 and 6 gold. Aim at exposed soil to see its remaining HP, damage per hit and estimated hits left. Each level of mining research adds one soil damage per hit to both weapons. The SMG fires faster, but its initial 72 rounds leave an intact tier III tile at 8 HP without research. You can switch back to the pistol to finish the opening.

Dismantle a visible neighboring tower or base to recover 2 or 8 gold after 350 ms. The cell has an 800 ms redeployment lock. Enemy destruction pays no refund. The terrain beneath the building is preserved.

Wild groups patrol seeded clearings along both approaches. Once cleared, a site stays empty for the rest of the sortie. The camp starts production when you deploy from the safehouse. It produces one soldier at a time and needs 50 living garrison members in its staging area to organize a raid. Idle garrison members gather closely and let active enemies move past. Bumping a waiting guard wakes every waiting guard within two tiles of that contact. Guards behind cover investigate the contact and still need a clear line of sight to acquire the player. Attacking the camp or a waiting guard prompts the existing garrison to defend itself. Your automatic towers wait for a valid active target.

Wild enemies and raiders first acquire the player within a 120-world-pixel circular range and with a clear sightline. Before acquiring the player, active enemies can use the same sight range to spot and attack reachable walls, ground towers and bases. After acquiring the player they continue to pursue, including off screen and after breaking a wall. Solid cover still blocks attacks. Only enemies that physically reach a wall can damage it. Ordinary soldiers can share a tile. Heavies have a diamond marker and need a tile to themselves. Base-threat soldiers start with 12 HP, or four pistol hits, and stronger units enter as time elapses.

Collect a blueprint to try the submachine gun with a 24-round magazine and 48 reserve rounds. Three different blueprints grant unlimited reserve. Archived blueprints count toward the three. You can extract with any number of discoveries and choose to carry the gun on a later sortie once all three have been archived.

## Tower cards, elements and extraction

Reaching level 10 in damage, speed or range unlocks the shotgun, extractor or lookout tower respectively. Damage plus speed unlocks the Gatling tower, and damage plus range unlocks the sniper. A newly discovered form issues its first physical card. Drag it onto a visible basic tower. Extractors collect finite shares from nearby sources. Lookouts project a flare for ten seconds and recharge in thirty.

The field contains two loose fragments and an element cache with two more of the same element. Four fragments unlock a module and issue four trial cards on the first discovery. Drag the cards into the run inventory to place them as a group, or install them individually. Each tower can support two separate four-cell groups. Each group must touch the tower, and its tiles must share edges. Gold squares add area damage and gold lines pierce targets. Fire burns, water slows, wood can heal a player who finishes a marked enemy, and earth improves nearby excavation. Extractors and lookouts have their own roles and cannot carry modules.

The 64 × 128 map has two main approaches to the northern exit. Red side areas contain caches and the optional Warden encounter. You can prepare defenses before activating the Warden. It moves within its arena to find a clear attack. The sweep and pulse lock onto the marked tiles for one second. Move outside the marked area or put solid cover between it and you. Its title enters the archive after a successful return.

Approach the northern device and press **E** to extract for three seconds. Moving out of range, taking damage, shooting, using the submachine gun reload control, or placing construction interrupts extraction. Destroying the camp stops its production. Any survivors still on valid terrain remain in play until they are defeated or overtaken by collapse. A twelve-second warning precedes a south-to-north collapse. Prepare an escape route before attacking. Escaping the collapse unlocks high threat for future sorties. Ordinary extraction is available with the camp and Warden alive.

A successful extraction saves blueprint IDs, fragment progress, eligible cards, titles and threat unlocks to the browser profile for this origin. Gold, field buildings, cards and research levels belong to the sortie. Stay on the same host and port to keep using that profile. A failed save remains on the result screen for retry or export. The preparation screen can import an exported result. A restart or defeat discards unarchived discoveries. The browser prototype has no mid-run resume. Ramp-up, combat pressure and balance remain playtest candidates.

## Build and test the browser edition

Run `npm run package:windows` on Windows with npm dependencies and a .NET SDK to rebuild the browser launcher. Keep the launcher and its corresponding browser changes together when committing. Players can use the checked-in launcher directly.

```sh
npm test
npm run typecheck
npm run build
node tests/browser-full-shelter.mjs
node tests/browser-full-play.mjs full
node tests/browser-full-archive.mjs
node tests/browser-r2.mjs
node tests/browser-r2-archive.mjs
node tests/browser-r2-legacy-save.mjs
node tests/browser-r2-failure.mjs
npm run preview -- --port 5175 --strictPort
```

The safehouse and archive tests use isolated Edge profiles. The historical v1.2 expedition route in [browser-ai02.mjs](tests/browser-ai02.mjs) uses normal-time keyboard and pointer actions with that version's wider view. To replay `node tests/browser-ai02.mjs ordinary candidate 12`, set `ESTD_FULL_PLAYTEST_URL` to the matching v1.2 build. The earlier full-play and collapse routes build the historical v1.1 scenario by default. These routes cover an archived weapon, the Warden, a prepared collapse escape and a later defeat. The earlier `browser-enemy-tactics.mjs` replays compare v1.1 camp and arena behavior. To replay the five elemental acquisition routes through the rules, run `node tests/full-field-campaign.mjs`. The historical R2 Edge replay builds a separate R2 entry and uses an isolated browser profile. The browser archive suite covers IndexedDB and fault recovery. R1's scenarios remain available in an isolated build via `node tests/browser-r1.mjs`.

## Rule replay and engine migration

I chose Godot for the native edition and retained the v1.2.4 web build as a playable reference. Content definitions use stable IDs and versioned JSON-compatible data. The browser translates input into run actions and draws the resulting state. The R2 profile wraps the v1 archive and stores settlement receipts with the collection. The primary archive and settlement receipts share a single IndexedDB record. A read-write transaction merges and commits each settlement, including when two tabs save at the same time. The small pending recovery packets use local storage.

Grid positions are zero-based `{ col, row }`. The origin is the top-left, with right and down positive. The web simulation uses 24 world pixels per tile. Cell centers take a half-tile offset and world-to-grid conversion rounds down. Pointer coordinates start in CSS pixels and pass through the camera offset and scale. Canvas backing pixels use a separate device-pixel ratio. Movement speed is world pixels per second. The expedition advances in 10 ms simulation steps using elapsed browser time with a cap of 100 ms per frame.

The v1.2.4 browser edition uses generator v5 and strata recipe v2, with a versioned encounter stream separate from terrain and events. Its fingerprint covers the layout, biomes, pickups, event sites, encounter routes and rally area. The historical generator v4 with recipe v1 remains available for regression. Historical R2-FIX01 uses expedition generator v3 and strata recipe v2. Each of the two dense seams has a one-tile pocket along its central crossing. Tests can still replay the previous v2 generator and recipe v1. R1's generator v1 fingerprints remain covered separately. Exploration placement and research derive separate random streams from the world seed. The map uses `lcg32-numerical-recipes` v1. Advance unsigned state as `(1664525 * state + 1013904223) mod 2^32`, then select an index with `floor(state / 2^32 * limit)`. The map samples include requested and effective seeds, fallback state, selected tile contents and FNV-1a 32-bit fingerprints of the final row-major layout markers, with no row separators. The native edition uses its own 64 by 128 height field, `estd.godot.terraces` generator v1 and recipe v2. Reproducing a layout requires the same seed, generator and recipe.

The browser edition includes portable examples for [historical world generation](tests/fixtures/full-world-v1.json), [camp production and pursuit](tests/fixtures/ai02-portable-rules-v1.json), [cards, towers and modules](tests/fixtures/full-build-v1.json), and [combat and extraction precedence](tests/fixtures/full-integration-v1.json). Earlier fixtures cover [R1 tower rules](tests/fixtures/r1-portable-rules-v1.json), [R2 maps and blueprint locations](tests/fixtures/r2-world-v3.json), [terrain damage and mining research](tests/fixtures/r2-terrain-efficiency-v1.json), [R2 progression](tests/fixtures/r2-progression-v1.json), and [R2 archive settlement](tests/fixtures/r2-archive-v1.json). Run `npm test` to replay them in TypeScript. Native engine tests cover movement on slopes, sight lines, pathfinding, terrain changes and profile persistence. The Windows release has a separate input and performance test suite.

## Project records

- [Weekly progress reports](docs/progress/README.md)
- [Credits, licenses, and AI disclosure](docs/CREDITS.md)
