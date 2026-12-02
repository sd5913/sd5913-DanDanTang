[CmdletBinding()]
param(
    [ValidateSet('check','import','test','export','play','window','campaign')][string]$Action = 'check',
    [string]$Engine = $env:GODOT_PATH,
    [string]$Output,
    [string]$Python = 'python',
    [string]$Evidence,
    [string]$Stage = 'campaign',
    [string]$Profile = ('native_' + [guid]::NewGuid().ToString('N')),
    [string]$Resolution = '1920x1080'
)
$ErrorActionPreference = 'Stop'
$projectRoot = (Resolve-Path -LiteralPath (Split-Path $PSScriptRoot -Parent)).Path
if (-not $Engine) {
    $godotCommand = Get-Command godot -ErrorAction SilentlyContinue
    if ($godotCommand) { $Engine = $godotCommand.Source }
}
if (-not $Engine -or -not (Test-Path -LiteralPath $Engine -PathType Leaf)) {
    throw 'Supply -Engine with a Godot 4.7.2 executable path.'
}
function Run-Godot([string[]]$Arguments) {
    $messages = @(& $Engine @Arguments 2>&1)
    $code = $LASTEXITCODE
    $messages | ForEach-Object { Write-Host $_ }
    if ($code -ne 0 -or $messages -match '(?i)SCRIPT ERROR:|Parse Error:|ERROR:') {
        throw "Godot operation failed (exit $code)."
    }
}
Run-Godot @('--version')
switch ($Action) {
    'check' {
        $version = (& $Engine --version).Trim()
        if ($version -notmatch '^4\.7\.2\.stable') { throw "Expected Godot 4.7.2 stable; found $version." }
        $template = Join-Path $env:APPDATA 'Godot/export_templates/4.7.2.stable/windows_release_x86_64.exe'
        if (-not (Test-Path -LiteralPath $template -PathType Leaf)) { throw "Windows release template missing: $template" }
        Write-Host "Windows x86_64 template is installed."
    }
    'import' { Run-Godot @('--headless','--path',$projectRoot,'--import') }
    'test' {
        $ruleTests=@('evacuation_test.gd','world/world_suite.gd','navigation/nav_suite.gd','combat/combat_scenarios.gd','combat/camp_recon.gd','combat/encirclement.gd','progression/progression_test.gd','progression/panel_test.gd','progression/growth_integration_test.gd','balance/form_comparison.gd','balance/support_effects.gd','balance/element_effects.gd','balance/custody_edges.gd','acceptance/form_gate_regression.gd')
        $ruleTests += @('combat/player_impacts.gd', 'combat/impact_visual_test.gd', 'combat/impact_audio_test.gd', 'combat/ranged_contact.gd', 'combat/night_ai.gd', 'world/frontier_suite.gd')
        $ruleTests += 'combat/spawn_rejection_equivalence.gd'
        $ruleTests += @('combat/wall_blocker_cache.gd', 'combat/site_retirement.gd')
        $ruleTests += 'combat/pending_wall_route.gd'
        $ruleTests += @('combat/wave_lifecycle.gd', 'combat/expedition_strategy.gd')
        foreach ($file in $ruleTests) {
            Run-Godot @('--headless','--path',$projectRoot,'--script',("res://tests/"+$file))
        }
        Run-Godot @('--headless','--path',$projectRoot,'--script','res://tests/combat/player_targeting.gd','--',("--test-profile="+$Profile+'_aim'))
        $suite = 'res://tests/acceptance/native_acceptance.gd'
        Run-Godot @('--headless','--path',$projectRoot,'--script',$suite,'--',("--test-profile="+$Profile+'_run'))
        Run-Godot @('--headless','--path',$projectRoot,'--script',$suite,'--',("--test-profile="+$Profile+'_faults'),'--fault-tests')
        Run-Godot @('--headless','--path',$projectRoot,'--script',$suite,'--',("--test-profile="+$Profile+'_saves'),'--field-save-tests')
        Run-Godot @('--headless','--path',$projectRoot,'--script',$suite,'--',("--test-profile="+$Profile+'_terminal'),'--terminal-commit-tests')
        Run-Godot @('--headless','--path',$projectRoot,'--script',$suite,'--',("--test-profile="+$Profile+'_events'),'--event-tests')
        Run-Godot @('--headless','--path',$projectRoot,'--script',$suite,'--',("--test-profile="+$Profile+'_ui'),'--ui-tests')
    }
    'export' {
        if (-not $Output) { throw 'Supply -Output with the destination .exe path.' }
        $dest = [IO.Path]::GetFullPath($Output)
        [IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($dest)) | Out-Null
        Run-Godot @('--headless','--path',$projectRoot,'--export-release','Windows Desktop',$dest)
        if (-not (Test-Path -LiteralPath $dest -PathType Leaf)) { throw 'Executable missing after export.' }
        $notices=Join-Path ([IO.Path]::GetDirectoryName($dest)) 'THIRD-PARTY-NOTICES.txt'
        Run-Godot @('--headless','--path',$projectRoot,'--script','res://tools/export_notices.gd','--',$notices,$dest)
        Get-FileHash -Algorithm SHA256 -LiteralPath $dest
    }
    'play' { & $Engine --path $projectRoot }
    { $_ -in @('window','campaign') } {
        if (-not $Output -or -not $Evidence) { throw 'Supply -Output release.exe and -Evidence directory.' }
        $executable=(Resolve-Path -LiteralPath $Output).Path
        $destination=[IO.Path]::GetFullPath($Evidence)
        [IO.Directory]::CreateDirectory($destination) | Out-Null
        if ($Action -eq 'window') {
            & $Python -B (Join-Path $PSScriptRoot 'window_play.py') $executable $destination --profile $Profile
        } else {
            & $Python -B (Join-Path $projectRoot 'tests/acceptance/campaign_driver.py') $executable $destination --profile $Profile --stage $Stage --resolution $Resolution --frame-capture (Join-Path $destination ($Profile+'.csv'))
        }
        if ($LASTEXITCODE -ne 0) { throw 'The native window scenario failed. Inspect its evidence directory.' }
    }
}
