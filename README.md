# Slack Off: Office Siege

**Latest Windows build: `slack-off-office-siege-4C7174B6EB21`**

The current player version is the root [`ESTD.exe`](ESTD.exe), stored with Git LFS. Clone this repository with Git LFS enabled, then run `git lfs install` and `git lfs pull` in the repository folder before opening the executable. See [Play on Windows](#play-on-windows) for details. The build ID and SHA-256 are recorded in [build information](build-info.json).

**Office-Themed Survival Tower Defense Roguelite**

> Overtime is not an option. Clock out by any means necessary.

You're stuck on the late shift, the office has turned into a siege, and the employees are coming in waves. Smash through furniture, turn a shortcut into a firing lane, and defend the outposts that pay for your escape. When you've found something worth keeping, decide whether to call for a pickup or push deeper into the building.

Slack Off: Office Siege is a single-player, top-down Godot game developed for SD5913. Earlier prototypes and course records use the development names **ESTD** and **Excavation Survival TD**.

## How an expedition plays

1. **Break through and explore.** Break office furniture to open passages and recover Department Funds. Damage stays on partially broken tiles. Solid barriers, elevation, and fog of war make it worth scouting before carving a shortcut. Seeded layouts vary between expeditions, and enemies can use the routes you open.
2. **Build a defense.** Put up walls and towers to cover entrances and protect outposts. Compatible towers can stand on intact desktop supports or open ground, depending on their form. A wall can delay a push at a choke point. Leave a usable side route and a patrol may go around it.
3. **Spend what you earn.** Start with 50 Department Funds. Earn more through salvage, performance bonuses, and a single expedition-wide grant that runs whenever an operational Slacker HQ is deployed. Use the funds to build defenses, craft supplies, or research player, tower, and economy upgrades. Blueprints unlock Shotgun, Extractor, Lookout, Gatling, and Sniper refits.
4. **Respond to the waves.** Roaming enemies and the camp's mustered squads pressure the routes and outposts they can discover. Regular squads grow from 25 to 35, 45 and then 50 employees. The first regular squad cannot depart before 70 seconds on the map. Invest in a position, reinforce it under fire, or leave before it stops paying for itself.
5. **Clock out or press on.** Call a helicopter, defend the landing zone, and board to bring eligible discoveries and carried items back to the safehouse. You can also destroy the camp and advance through the north station. The safehouse preserves what you've earned for later expeditions.

I designed excavation to create an opening for both sides. I kept towers usable on intact obstacles and open ground so defending a newly opened route gives the player a meaningful placement choice.

## Development status

Towers have distinct outlet effects and sounds. Attacks on defenses produce material-specific fragments and impact audio. Player attacks still use floating communication devices and speech glyphs.

Management Dispatch separates the active wave roster, staff who physically left camp, and the reserves preparing the next wave. After a regular mission ends, Management HQ rests for 30 seconds before its next regular deployment. A real attack on Management HQ can shorten the break.

The native Windows playtest supports the expedition loop from a fresh start through construction, research, waves, and helicopter extraction. New floors use a single desk per destructible tile, with a matching chair and office-specific decor. Existing expeditions keep their recorded layouts. Nearby walls and high furniture fade when they would hide an already visible subject. Defenses include the Printer Tower, Water Cooler Shotgun, Coffee Maker Extractor, Monitor Lookout, Typewriter Gatling and Projector Sniper. Press T to enter construction mode outside combat, then right-click to open the build wheel. Y selects an office door directly, and Q or R rotates its marked blocking edge during preview. Point at a nearby door frame or leaf and press E to open or close it. If someone is in the doorway, wait until it is clear and try again. The interface and contextual field guide are available in English and Simplified Chinese.

The current main branch gives the office a hand-painted comic look. Plaster and tile stay neutral, with slate and lavender brushwork. Wood keeps muted ochre and brown strokes. Bold outlines and colored hard-edged shadows define the office. The HUD and combat markers retain their own colors.

The current main branch calls the game **摸鱼保卫战** in Simplified Chinese. Your Nokia Brick floats beside you, with one slot for a secondary device. Find smartphone trial components, pick up an Office Desk Phone or Orchard Pro in the field, or look for the Droid Flagship in a frontier armory. Each secondary device uses its own supply of charges. Speech glyphs show where your attacks travel, and the Device Catalog lists the five devices and their availability.

The orthographic camera uses a 53-degree downward angle, a 35-degree horizontal rotation, and a 16.2 m horizontal field of view. Movement follows the screen, while the north-up minimap shows the camera heading. The pointer follows the visible shape of office partitions and wall sections. Device shots hit the first solid surface along their path. Desk edges and legs take damage when struck, while shots can pass through the open gaps underneath. The project's teammates created the office models and artwork covered by the earlier asset review. Balance, cross-map performance and player feedback remain under review. See the [office terminology](Godot%20Project/localization/OFFICE_TERMINOLOGY.md) for the paired English and Chinese labels.

Office surfaces now respond to a directional light. Visible furniture and defenses cast shadows, and contact shading helps anchor objects to the floor. Executive offices and break rooms use warmer surfaces, while archives and equipment rooms use cooler tones. The lighting follows the player's explored and currently visible areas.

Each secondary device has three research components in the office. Extract the parts and archive all three for that device before unlocking its unlimited reserve at the staff terminal. Its magazine and reload time remain the same. The Device Catalog describes the equipment, and the Collection panel shows its archived and carried parts.

## Play on Windows

You can also play directly from a Git checkout.

1. Clone the [SD5913 repository](https://github.com/sd5913/sd5913-DanDanTang).
2. Open [ESTD.exe](ESTD.exe) from the repository root. If it downloaded as a Git LFS pointer, install Git LFS and run `git lfs install` and `git lfs pull` from the repository folder.
3. Start an expedition from the safehouse or continue a checkpoint. The Windows build includes its resources and runs without the editor.

The build keeps the existing `ESTD.exe` launch path. Read [build information](build-info.json) for the Windows build ID and SHA-256, and [third-party notices](THIRD-PARTY-NOTICES.txt) for its bundled licenses.

New profiles start in **English**. Choose **English** or **简体中文** in Settings; the game remembers your choice the next time you open it. During an expedition, press **Esc** to switch languages in the pause menu.

| Input | Action |
| --- | --- |
| WASD | Move relative to the screen |
| Hold left mouse button | Shoot at terrain or enemies |
| T, then right-click | Open the construction wheel outside combat |
| Y / U, then left-click | Preview and place an office door / base |
| Q or R in door preview | Rotate the marked blocking edge |
| X in construction mode | Recover a nearby structure |
| B or Tab | Open the backpack. Drag carried items onto a valid target. |
| E | Interact. Point at a nearby barricade to open or close it. Hold for three uninterrupted seconds to board during the boarding window. |
| R | Reload the active magazine-fed weapon |
| G, then left-click | Throw a carried explosive |
| F | Light a carried signal flare at the landing site |
| F5 | Save a checkpoint |
| Esc | Cancel the current action or pause |

Use the radio to call for extraction, then go to the landing site and signal. The backpack and research panels keep the expedition clock running. Safe construction freezes the expedition clock and allows movement. Combat danger exits safe construction automatically. Clicks that begin on the interface stay in the interface. A shot held from the field keeps its last world aim over ordinary HUD controls. A real impact in fog marks that contact while the surrounding office stays hidden. The pause menu freezes the expedition.

## Run and build from source

Open [the native project](Godot%20Project/project.godot) in **Godot 4.7.2 Standard** and run the main scene. It uses the Compatibility renderer, a one-metre terrain grid, and a fixed 100 Hz simulation. Existing profiles use the original Godot data directory so the display title can change without moving saves.

To test or export from PowerShell, install the matching Windows x86-64 Godot export template and set `GODOT_PATH` to the engine's console executable.

```powershell
& ".\Godot Project\tools\windows.ps1" -Action check
& ".\Godot Project\tools\windows.ps1" -Action test
& ".\Godot Project\tools\windows.ps1" -Action export -Output ".\Godot Project\build\ESTD.exe"
```

The export creates the executable, third-party notices, and a build information file in the output directory. The archived v1.2.4 web prototype is documented in the [browser prototype README](Prototype/README.md).

## Project records and credits

- [Weekly progress reports](docs/progress/README.md)
- [SD5913 project board (course access)](https://github.com/orgs/sd5913/projects/35)
- [Contributors, licenses, and AI disclosure](docs/CREDITS.md)
