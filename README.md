# Excavation Survival Tower Defense

Excavation Survival Tower Defense is an expedition game about mining a route, building a defense and deciding what to carry home. The native Godot project and its browser predecessor share this repository.

I want excavating a route to change how both sides can move and fight. I chose to let players build the same tower on intact soil or open ground so they can defend both narrow passages and open areas.

## Play on Windows

The current playtest is the native Godot edition for 64-bit Windows, build `ESTD-wave03-D6637FEF5979`. In a Git LFS-enabled checkout, double-click [ESTD.exe](ESTD.exe) at the top of the repository. If the checkout contains only the small LFS pointer, run `git lfs install` and `git lfs pull` from the repository folder to fetch the executable. The game embeds its resources and runs without the Godot editor. The playtest ZIP includes the build ID and the executable's SHA-256 in `build-info.json`. [Third-party notices](THIRD-PARTY-NOTICES.txt)

To run from source, open [the native project](Godot%20Project/project.godot) in Godot 4.7.2 Standard and run the main scene, or export `Godot Project/build/ESTD.exe` using the command below. The working source includes a later district-search optimization. The Windows playtest above remains the player build while the departure-frame timing target is open.

Choose **出击** in the safehouse. Move with WASD and hold the left mouse button to fire at terrain or enemies. Press T, Y or U to choose a tower, wall or base, then left-click a valid tile. Use B for the backpack, E to interact, R to reload the SMG and F to light a signal at the landing site. Drag an item from the backpack to a visible target. With an explosive in the backpack, press G and click its target. The northern station advances the expedition after the camp falls. Use the radio and signal flare, defend the landing site, then hold E for three uninterrupted seconds to board. After destroying the third-tier camp, take the helicopter to complete the expedition. Esc cancels the current operation or pauses the field. Press F5 to save while playing. The game confirms when the checkpoint has been written.

The camera reveals nearby visible paths behind high foreground banks and leaves their solid bases visible. The aim marker shows a visible obstruction where the shot would stop. The camera recenters while you work in the interface. After focus returns, use the pause menu to resume, then press the movement or fire controls again.

Watch the point of impact when firing. A chip of soil gives a short, dry sound, and the last shot opens the passage with a deeper crack. Rock and solid structures give off pale sparks. You can shoot over your own walls. When a bullet wounds an enemy, a bright burst follows the bullet direction at the point of contact. The struck enemy flinches. A short thud marks the hit, with some sounds spaced out during an SMG burst. You can aim at a visible soldier on guard at the camp entrance. Wounding it alerts the defenders. A kill has its own sound. Reduced Flash keeps the flinch and a small matte mark on the enemy.

A new expedition starts at 2 HP. Continuing an older save preserves its recorded health, equipment and map. When a camp comes under fire, its defenders and newly produced soldiers can fight before the normal fifty-soldier expedition is ready. A closed allied wall gives you cover from enemy shots. Friendly fire can pass through it. Soil grades I to IV have different markings. The fourth-grade bands on either side lead to guarded rewards before the rocky map boundary.

Each soldier judges a closed wall from its own position. If scouts see that a known outpost has been cleared, they search there briefly and return to a reachable patrol route. They must discover any replacement outpost separately.

The starting scouting circle has a radius of 3.5 metres. Nearby terrain, enemies and pickups can be observed across cover. Bullets still strike the first physical obstruction. Outside the circle, explored terrain shows the last observed state. Newly generated maps contain denser seams that can be cut into new routes. Continuing an existing expedition preserves its current map layout and progress.

The field guide follows what you actually do. Use the controls help to look up actions again, and Settings to choose interface scale, sound levels and reduced effects. The field keeps running while the backpack or research is open. Heading north carries your current expedition onward. A successful helicopter extraction archives eligible discoveries and stores the equipment you carry back.

To test or export the native project from PowerShell, install the matching Windows x86-64 Godot export template and set `GODOT_PATH` to the engine's console executable.

```powershell
& ".\Godot Project\tools\windows.ps1" -Action check
& ".\Godot Project\tools\windows.ps1" -Action test
& ".\Godot Project\tools\windows.ps1" -Action export -Output ".\Godot Project\build\ESTD.exe"
```

## Browser prototype

The historical v1.2.4 browser edition is in `Prototype`. Its `Play ESTD.exe` opens the archived browser playtest. For controls, source builds and collection export for Godot, see the [browser prototype README](Prototype/README.md).

## Project records

- [Weekly progress reports](docs/progress/README.md)
- [Credits, licenses, and AI disclosure](docs/CREDITS.md)
