param(
    [string]$Godot = 'E:\Godot_v4.7.2-stable_mono_win64\Godot_v4.7.2-stable_mono_win64\Godot_v4.7.2-stable_mono_win64_console.exe',
    [string]$Root = 'E:\sd5913-DanDanTang\Godot Project'
)

$ErrorActionPreference = 'Continue'

$tests = @(
    'res://tests/evacuation_test.gd',
    'res://tests/world/world_suite.gd',
    'res://tests/navigation/nav_suite.gd',
    'res://tests/combat/combat_scenarios.gd',
    'res://tests/combat/camp_recon.gd',
    'res://tests/combat/encirclement.gd',
    'res://tests/progression/progression_test.gd',
    'res://tests/progression/panel_test.gd',
    'res://tests/progression/growth_integration_test.gd',
    'res://tests/balance/form_comparison.gd',
    'res://tests/balance/support_effects.gd',
    'res://tests/balance/element_effects.gd',
    'res://tests/balance/custody_edges.gd',
    'res://tests/acceptance/form_gate_regression.gd',
    'res://tests/combat/player_impacts.gd',
    'res://tests/combat/impact_visual_test.gd',
    'res://tests/combat/impact_audio_test.gd',
    'res://tests/combat/ranged_contact.gd',
    'res://tests/combat/night_ai.gd',
    'res://tests/world/frontier_suite.gd',
    'res://tests/combat/spawn_rejection_equivalence.gd',
    'res://tests/combat/wall_blocker_cache.gd',
    'res://tests/combat/site_retirement.gd',
    'res://tests/combat/pending_wall_route.gd',
    'res://tests/combat/wave_lifecycle.gd',
    'res://tests/combat/expedition_strategy.gd',
    'res://tests/combat/impact_feel_test.gd',
    'res://tests/combat/recoil_feel_test.gd',
    'res://tests/combat/muzzle_structure_fx_test.gd',
    'res://tests/combat/muzzle_fx_geometry.gd',
    'res://tests/combat/muzzle_pipeline_test.gd',
    'res://tests/combat/field_one_shots_test.gd',
    'res://tests/combat/fire_input_continuity.gd',
    'res://tests/combat/player_first_contact.gd',
    'res://tests/combat/player_targeting.gd',
    'res://tests/combat/aim_range_reticle.gd',
    'res://tests/combat/phone_ai.gd',
    'res://tests/combat/phone_strategy_recovery.gd',
    'res://tests/combat/raid_corner_breach.gd',
    'res://tests/combat/wall_error_repro.gd',
    'res://tests/acceptance/locale_default_test.gd',
    'res://tests/acceptance/device_catalog.gd',
    'res://tests/acceptance/device_research.gd',
    'res://tests/acceptance/field_menu_movement.gd'
)

$failed = @()
foreach ($test in $tests) {
    $output = & $Godot --headless --path $Root --script $test 2>&1 | Out-String
    $bad = $output | Select-String -Pattern 'SCRIPT ERROR|Parse Error|failures"?\s*[:=]\s*[1-9]|failures=[1-9]'
    if ($bad) {
        $failed += $test
        Write-Output ("FAIL  {0}" -f $test)
        ($bad | Select-Object -First 4) | ForEach-Object { Write-Output ("      {0}" -f $_.ToString().Trim()) }
    } else {
        $summary = ($output | Select-String -Pattern '\{.*checks.*\}|checks=\d+ failures=\d+' | Select-Object -Last 1)
        Write-Output ("ok    {0}  {1}" -f $test, $summary)
    }
}

Write-Output ''
Write-Output ("=== {0} suites run, {1} failed ===" -f $tests.Count, $failed.Count)
foreach ($f in $failed) { Write-Output ("  FAILED: {0}" -f $f) }
