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

## Browser prototype

The v1.2.4 browser prototype is in `Prototype`. See the [browser controls, build steps and tests](Prototype/README.md), or launch [Play ESTD.exe](Prototype/Play%20ESTD.exe) on Windows.

## Project records

- [Weekly progress reports](docs/progress/README.md)
- [Credits, licenses, and AI disclosure](docs/CREDITS.md)
