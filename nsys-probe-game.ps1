<#
Probe 3: starts the real game under Nsight Systems with one option set at a
time, waits 45 seconds, then closes nsys and the game. Finds which option makes
nsys crash (std::bad_function_call) with vodka.exe.
Run from an Administrator PowerShell, with the game NOT running:
    G:\Games\Vodka-lard\nsys-probe-game.ps1
The game window opens and closes 6 times (about 5 minutes). Don't touch it.
Results go to G:\Games\Vodka-lard\profiles\probe-game-results.txt
#>
$ErrorActionPreference = 'Continue'
$n = 'C:\Program Files\NVIDIA Corporation\Nsight Systems 2026.6.1\target-windows-x64\nsys.exe'
$o = 'G:\Games\Vodka-lard\profiles\probe3'
New-Item -ItemType Directory -Force $o | Out-Null

if (Get-Process angel-port, vodka -ErrorAction SilentlyContinue) { Write-Host 'Close the game first.'; return }

# Same environment and arguments as profile-nsys.ps1 (the launcher's).
$config = Get-Content (@("$env:APPDATA\app.angelport.launcher\launcher-config.json", "$env:APPDATA\app.skuza.vodka\launcher-config.json") | Where-Object { Test-Path $_ } | Select-Object -First 1) -Raw | ConvertFrom-Json
$exe = $config.paths.larpExe
$root = Split-Path $exe
$game = $config.paths.gameDir
Get-ChildItem env: | Where-Object Name -like 'LARP_*' | ForEach-Object { Remove-Item "env:$($_.Name)" }
$env:LARP_LOG = 'info'
$env:NO_COLOR = '1'
$env:LARP_GAME_DIR = $game
$env:LARP_CACHE_DIR = $config.paths.cacheDir
$env:LARP_SHADER_REPLACE = Join-Path $root 'shader-replace'
$env:LARP_DATA_DIR = $config.paths.dataDir
$env:LARP_DLSS_PATH = Join-Path $root 'dlss'
$env:LARP_FSR_PATH = Join-Path $root 'fsr'
$env:LARP_STREAMLINE_DIR = Join-Path $root 'streamline'
if ($config.paths.bindings) { $env:LARP_MNK_BINDINGS = $config.paths.bindings }
$env:LARP_OVERLAY_THEME = $config.theme.preset
if ($config.launch.resolution -ne 'default') { $env:LARP_RESOLUTION = $config.launch.resolution }
if ($config.launch.dlssPreset -ne 'default') { $env:LARP_DLSS_PRESET = $config.launch.dlssPreset }
$env:LARP_RT = $config.launch.rt
$env:LARP_SUBRENDER_WORKERS = "$($config.launch.subrenderWorkers)"
$env:LARP_LAZY_PIPELINES = if ($config.launch.lazyPipelines) { '1' } else { '0' }
$env:LARP_PERF_OVERLAY = if ($config.launch.perfOverlay) { '1' } else { '0' }
$gameArgs = @('run', (Join-Path $game 'game_scarlett_master.exe'), '--execute', '--console', $config.launch.console, '--')
if ($config.launch.skipIntro) { $gameArgs += '-skipToIIS' }

$off = @('--sample', 'none', '--cpuctxsw', 'none')
$cpu = @('--sample', 'process-tree', '--cpuctxsw', 'process-tree')
$variants = [ordered]@{
    'plain'       = @('--trace', 'none') + $off
    'dx12'        = @('--trace', 'dx12') + $off
    'nvtx'        = @('--trace', 'nvtx') + $off
    'cpu'         = @('--trace', 'none') + $cpu
    'hotkey'      = @('--trace', 'none', '--capture-range', 'hotkey') + $off
    'full-script' = @('--trace', 'dx12,nvtx', '--capture-range', 'hotkey') + $cpu
}

function Stop-Tree {
    Get-Process angel-port, vodka -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
    Get-Process nsys, 'nsys-launcher' -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
    Start-Sleep -Seconds 3
}

$results = foreach ($k in $variants.Keys) {
    Write-Host "Testing $k (45 s) ..."
    $a = @('profile') + $variants[$k] + @('--output', "$o\$k", '--force-overwrite', 'true', $exe) + $gameArgs
    $line = ($a | ForEach-Object { if ($_ -match '[\s"]') { '"' + ($_ -replace '"', '\"') + '"' } else { $_ } }) -join ' '
    $p = Start-Process $n -ArgumentList $line -WorkingDirectory $root -NoNewWindow -PassThru `
        -RedirectStandardOutput "$o\$k.out" -RedirectStandardError "$o\$k.err"
    $null = $p.Handle
    $started = Get-Date
    $sawGame = $false
    while (-not $p.HasExited -and ((Get-Date) - $started).TotalSeconds -lt 45) {
        if (Get-Process angel-port, vodka -ErrorAction SilentlyContinue) { $sawGame = $true }
        Start-Sleep -Milliseconds 500
    }
    $secs = [int]((Get-Date) - $started).TotalSeconds
    if ($p.HasExited) { $code = $p.ExitCode; $state = "exited after ${secs}s" } else { $code = '-'; $state = 'still running at 45s (good)' }
    Stop-Tree
    $err = ((Get-Content "$o\$k.err" -ErrorAction SilentlyContinue) -join ' | ')
    '{0,-12} {1,-28} exit {2,3}  game started: {3,-5}  {4}' -f $k, $state, $code, $sawGame, $err
}
$results | Set-Content 'G:\Games\Vodka-lard\profiles\probe-game-results.txt'
$results
Write-Host 'Done. Tell Claude the game probe finished.'
