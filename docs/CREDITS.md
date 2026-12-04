# Credits

## Human contributions

| Recorded alias | Verified role or contribution |
| --- | --- |
| `Zaysennn` | Project owner and maintainer. Sets the design scope, records gameplay observations, and maintains prototype checkpoints. |
| `GAO-FM` | Initial README commit `8711147`. |
| `ChiSang` | Submitted the v0.2 design document in `a327a9f`. |
| `xiaomingtongxuegao` | Expanded the README in `a55e107`. |

Historical contributions are listed by the aliases and activities recorded in Git.

## Third-party code and libraries

Versions are from the project lockfile. EventEmitter3 is a Phaser dependency.

| Component | Role | License and upstream notice |
| --- | --- | --- |
| Godot Engine 4.7.2 Standard | Native 3D game and Windows runtime | MIT. The native build includes the engine's copyright, license and third-party notices in `THIRD-PARTY-NOTICES.txt`. |
| Phaser 3.90.0 | Game framework and canvas rendering | [MIT](https://github.com/phaserjs/phaser/blob/v3.90.0/LICENSE.md) |
| EventEmitter3 5.0.4 | Runtime event emitter | [MIT](https://github.com/primus/eventemitter3/blob/5.0.4/LICENSE) |
| Vite 8.3.8 | Development server and build tools | [MIT and bundled notices](https://github.com/vitejs/vite/blob/main/packages/vite/LICENSE.md) |
| TypeScript 5.9.3 | Type checking | [Apache-2.0](https://github.com/microsoft/TypeScript/blob/v5.9.3/LICENSE.txt) |
| Playwright Core 1.65.1 | Desktop browser test automation | [Apache-2.0](https://github.com/microsoft/playwright/blob/main/LICENSE) |

Retain the applicable copyright and license notices when redistributing third-party code or bundles, including any relevant Apache NOTICE material. The browser launcher includes the notices for the Vite and Rolldown browser helpers, including the es-module-shims polyfill attribution. Run `".\Prototype\Play ESTD.exe" --licenses` from Command Prompt to read the embedded text. [Launcher notices](../Prototype/tools/windows/THIRD-PARTY-NOTICES.txt) The project has no declared repository-wide license.

## Game assets and data

The prototypes generate terrain, units, buildings and fog in code. R1 and R2 use Canvas 2D, and earlier browser builds use Phaser. The project supplies test layouts, procedural map rules, seeds and gameplay data. The browser uses system fonts. The native interface uses Noto Sans SC 2.004 under the SIL Open Font License 1.1 and original project SVG icons. [Font license](../Godot%20Project/assets/ui/fonts/OFL.txt) · [Icon provenance](../Godot%20Project/assets/ui/icons/NOTICE.txt)

The browser synthesizes firing and extraction sounds with Web Audio. Godot generates native sound cues as PCM audio streams.

The Water Cooler Shotgun adapts the Water Jet shader includes from PixelFX Godot (MIT, copyright 2026 Patch and Hugo Duprez) for the native 3D field. [Included license](../Godot%20Project/assets/third_party/pixelfx_water_jet/LICENSE.txt)

## Office assets in the local playtest

The adapted desks, chairs, sofa and printer are provisionally associated with Companion_Cube’s *Isometric office*. Its source page lists CC BY 4.0. The filing cabinet is provisionally associated with SeanNicolas’s *60’s Office Props*, whose source metadata lists CC BY-NC 4.0. The prototype resized and restyled these models. Individual source files and inherited asset licenses still require verification before public distribution. See the packaged third-party notices for the source links.

For this office presentation pass, I used Codex to group existing scenery into readable work areas, adapt enemy and equipment silhouettes, prepare bilingual interface copy and contextual guidance, and test camera picking, saves and rendered Windows play. The ventilation loop is synthesized in engine code. The new equipment shapes and role details use the project's procedural geometry. The existing third-party furniture attribution and local distribution boundary still apply.

I used Codex to adapt the camera and office occlusion, compare the pointer against the rendered mesh, and verify paid placement, keyboard interaction, save compatibility and Windows frame timing. The office assets retain their provisional source and license notices.

I used Codex for the English localization pass, UI language switching and automated checks of saved reports, Windows controls and UI scaling.

I used Codex to adapt the existing office materials, implement fog-aware lighting and shadows, and compare Windows renders and frame timing. The original office meshes and textures retain their existing attributions.

I used Codex to implement and review room placement with the existing office assets, reduce repeated visibility and foreground work, and check saved layouts and Windows frame timing. The original assets retain the same attributions.

## Development tools

Node.js and npm run browser development and tests. On Windows the .NET SDK compiles the browser launcher for the Windows .NET Framework. The native executable uses the matching Godot Windows export template. Git records changes. Microsoft Edge runs the automated browser regression suite.

## AI Usage and Disclosure

I used ChatGPT to discuss design options, plan development, and draft documentation. I used Codex to help implement gameplay and interface changes, investigate bugs, and write and run automated tests. That work included the original P0-K candidate checks, reconstruction of the documented wall charge, the P0-L terrain-mounted tower and side-barrel rules, and R1 shooting, construction, camp behavior, and browser coverage. Codex also helped define migration data contracts and replayable tests for future comparison with Godot, and implement and verify R1's two tower placements. I used Codex to implement and test the R2 exploration route, weapon and research rules, extraction interface, browser archive and recovery. For the terrain-efficiency update, I used Codex to implement aiming feedback, replay weapon timings, and independently check excavation and archive compatibility. For the full browser prototype, Codex assisted with the safehouse, tower and module rules, world events, archive compatibility, production browser scenarios and documentation. Codex also helped build and test the Windows launcher for the browser edition and implement, review, and verify the v1.1 enemy tactics and v1.2 encounter, camp and pursuit changes. I also used Codex to compare course commits, design records, and validation evidence when revising the weekly history. For the v1.2.1 patch, I used Codex to implement and test the closer view, structure detection, and garrison contact behavior. I used Codex to tune the v1.2.2 opening view and to implement and test local garrison wake-up. I used Codex to implement and test the v1.2.4 opening fog radius and continuous pistol fire. I set the project scope and chose the design changes to carry forward. Recorded automated results and human playtesting have separate evidence in the progress reports.

For the balance study, I used Codex to extract rule values, prepare and check the spreadsheet, run matched scenarios, and organize the independent test evidence.

I used Codex to implement the native Godot world, combat, progression, save system, interface, Windows export and automated tests. Codex also implemented the browser archive export and exercised migration with a collection earned in an isolated browser playthrough. Separate Codex agents implemented terrain and navigation, combat, inventory and progression. Other agents reviewed the rules, replayed Windows mouse and keyboard input, and profiled frame times. Integration covered save recovery, release packaging and verification. Human playtesting remains a separate activity.

For the native art and interface revision, I used Codex to build procedural scenery, unit and structure models, feedback and audio cues. Codex also implemented the interface, accessibility settings and event-driven field guide, captured Windows replays and compared the behavior of the original and revised builds.

For the native scene and control revision, I used Codex to reproduce foreground occlusion, tune the camera and terrain presentation, implement continuous aiming and weapon feedback, and run separate Windows input and frame-time checks. The public reference was used to study framing and visible feedback. The game still uses its own models, interface and combat rules.

For the scouting and excavation revision, I used Codex to update the visibility and terrain rules, review save compatibility, compare generated maps and enemy routes, and replay Windows input. Separate agents implemented and reviewed the map, scouting, and test work. No external asset or code was added for this revision.

For the performance follow-up, I used Codex to measure individual simulation steps, prototype and compare local movement changes, check the density statistics, and run the Windows extraction and 100 FPS input replays.

For the camp-defense update, Codex helped test how newly spawned guards respond to gunfire, compare a single shot against the same guard in two Windows builds, and verify that the packaged game restored a tower purchased during play.

For the hit-feedback pass, I used a Godot demonstration by 还没醒er as a reference for comparing the same attack one layer at a time. Codex helped adapt the approach to sustained fire, synthesize the impact sounds, build the local hit effects and test the Windows edition. After my playtest, Codex compared surviving enemies frame by frame and isolated the gunshot and impact sounds to check their timing. [Original demonstration on Bilibili](https://www.bilibili.com/video/BV1kvWg6aEdP/)
