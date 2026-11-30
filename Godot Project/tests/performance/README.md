# Native performance fixtures

The generator writes a standard FIELD save through the native Store and reopens it through Main's Continue path. It accepts only new `perf_` tags and writes to `user://qa/<tag>`. The fixtures use fixed seed 12. The manifest records the active map recipe and fingerprint, starting population by role and source, structures, wave queues, and screen-relative mining targets.

| Workload | Start of the measured scenario |
| --- | --- |
| `baseline` | The ordinary opening with early-map fog, zero gold, distant patrols, and the dormant warden. |
| `raid50` | Fifty real garrison members ready to depart at the next combat step. Native reserve production and mixed patrols continue after launch. A wall and three towers support a close-range assault. |
| `hold150` | All 120 seconds remain on the live defense clock. The garrison has released 50 and the field starts with 150 active enemies plus the dormant warden. The first main-wave unit has spawned and the finite queue continues. One pioneer is at the western soil gate, with a real tower on the gate's support. The landing area has ranged enemies, walls, and towers with gold splash, wood healing, and water slow. |
| `hold120` | The same enemy roster and full defense clock with a reinforced line of 11 towers. The fortress uses existing research levels and purchased walls. One normal sapper hit remains on the western gate after staged damage. Use this load for the continuous hold measurement. |
| `cap200` | The same defense later in the wave with 200 living entities, including the reserved demon and dormant warden. The fixture stages one extra patrol beyond the normal 138-unit ordinary quota to exercise the engine-wide cap. Both horde queues contain their full finite production allotments. |

The fixture prepares enemy positions, an isolated run budget, knowledge, legal research levels, and elapsed setup time. It builds the actual structures and crafts and deploys their items through normal rules. These are controlled load samples. Progression from zero resources, the live five-minute demon wait, and long-campaign verification use separate runs. A 300-living profile exceeds the released snapshot and spawn limits.

## Generate and play

Run from the repository root. Use the same source revision as the measured release. Pick a new tag for every repeat.

```powershell
$engine = 'C:/path/to/Godot_v4.7.2-stable_win64_console.exe'
$source = (Resolve-Path -LiteralPath 'Godot Project').Path
$evidence = (New-Item -ItemType Directory -Force -Path (Join-Path ([IO.Path]::GetTempPath()) 'ESTD-performance')).FullName
$tag = 'perf_hold_r1'
$manifest = Join-Path $evidence 'perf-fixture-hold-r1.json'
& $engine --headless --path $source --script res://tests/performance/make_fixture.gd -- "--test-profile=$tag" '--workload=hold120' "--manifest=$manifest"
```

Expect exit code 0 and `PERFORMANCE_FIXTURE_READY`. Run the matching Windows Release with the profile tag and a fresh capture destination, then choose Continue.

```powershell
$release = 'E:/path/to/ESTD.exe'
$frames = Join-Path $evidence 'perf-fixture-hold-r1-frames.csv'
& $release --resolution 1920x1080 -- "--test-profile=$tag" "--frame-capture=$frames"
```

Keep the window focused so field time advances. Each `viewport_fraction` gives an initial target as a fraction of the viewport width and height measured from its top-left, with the player at the saved position. Camera motion and new terrain can move or hide the target.

The Windows input driver clones a prepared fixture into a fresh profile, plays at 1920×1080 and writes a frame CSV. Run it with a Python installation that includes Pillow. The second command reports percentiles, every one-second window sampled at 100 ms intervals, and individual slow frames. The companion `.events.json` file identifies the work done during slow frames.

```powershell
python -B "Godot Project/tools/measure_fixture.py" $release $evidence --source $tag --profile perf_hold_render1 --seconds 120
python -B "Godot Project/tools/frame_summary.py" (Join-Path $evidence 'perf_hold_render1.csv') (Join-Path $evidence 'perf_hold_render1-summary.json')
```

Use a new profile and add `--presentation-60` for the separate frame-limited display run. The continuous campaign driver at `tests/performance/long_campaign.py` accepts a saved first-tier expedition with an earlier helicopter receipt and a destroyed camp. It verifies the supplied checkpoint digest, records Windows process memory and follows actual inputs through evacuation and map entry.

For a separate disposable profile, add `--probe-ticks=900` and optionally `--probe-fire`. This steps the same simulation after Store round-trip and records actual wall, tower, projectile, healing, soil, and visibility work. The optional fire probe uses scripted aim in the headless scene. A defeat still commits through the normal Store, so render samples need fresh profiles. The probe counts establish scenario behavior. Rendered frame timing and real input require the Windows Release run.
