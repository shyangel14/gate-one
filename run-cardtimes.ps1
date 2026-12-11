<#
Starts the game the same way the LARD/VODKA launcher does, with VODKA's own
GPU timing on (LARP_CARD_TIMES=1). Every 5 seconds the log gets the fps line
plus where the graphics card's time went: per queue, the heaviest kinds of
work, and the gaps where the card had nothing to run or stood waiting.

No admin needed. Run from a normal PowerShell, with the game closed:
    G:\Games\Vodka-lard\run-cardtimes.ps1
    G:\Games\Vodka-lard\run-cardtimes.ps1 -Set LARP_CORES=free -Tag cores-free   (any test switches; the tag names the log)
    G:\Games\Vodka-lard\run-cardtimes.ps1 -Exp   (the experiment build in G:\Games\Vodka-lard\vodka-exp)
    G:\Games\Vodka-lard\run-cardtimes.ps1 -Dir G:\Games\Vodka-lard\vodka-sweep   (any other test install)
    G:\Games\Vodka-lard\run-cardtimes.ps1 -CoalesceSends   (test: LARP_COALESCE_SENDS=1, helper lists ride in the submission's own ExecuteCommandLists)

In the game: drive through the busy part of Vice City for about a minute,
then close the game with Alt+F4 (it has no quit option). The log lands in G:\Games\Vodka-lard\profiles.
Note: the timing itself costs a little speed (a timestamp at every change of
shader), so fps can read a bit lower than in normal play.
#>
param([switch]$CoalesceSends, [switch]$Exp, [string]$Dir = '', [string[]]$Set = @(), [string]$Tag = '')
$ErrorActionPreference = 'Stop'

if (Get-Process angel-port, vodka -ErrorAction SilentlyContinue) { throw 'Close the game first.' }

$config = Get-Content (@("$env:APPDATA\app.angelport.launcher\launcher-config.json", "$env:APPDATA\app.skuza.vodka\launcher-config.json") | Where-Object { Test-Path $_ } | Select-Object -First 1) -Raw | ConvertFrom-Json
# -Dir <folder>: any test install (e.g. G:\Games\Vodka-lard\vodka-sweep); -Exp is short for vodka-exp.
if ($Exp -and -not $Dir) { $Dir = 'G:\Games\Vodka-lard\vodka-exp' }
$exe = if ($Dir) {
    # The exe has gone by both names; take the newest one (build-exp.ps1 writes angel-port.exe).
    @((Join-Path $Dir 'vodka.exe'), (Join-Path $Dir 'angel-port.exe')) | Where-Object { Test-Path $_ } |
        Sort-Object { (Get-Item $_).LastWriteTime } -Descending | Select-Object -First 1
} else { $config.paths.larpExe }
if (-not $exe -or -not (Test-Path $exe)) { throw "No game exe found (looked for: $exe). Check the -Exp folder or the launcher's larpExe path." }
$root = Split-Path $exe
$game = $config.paths.gameDir

# The launcher's environment (launcher\src-tauri\src\process.rs, prepare_command).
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
$env:LARP_ULTRAWIDE = if ($config.launch.ultrawide) { '1' } else { '0' }

# The measurement.
$env:LARP_CARD_TIMES = '1'
# Uncapped for measuring (your settings.ini stays at the 30 cap you play with).
$env:LARP_FRAME_RATE = '60'
if ($CoalesceSends) { $env:LARP_COALESCE_SENDS = '1' }
# Extra switches for a test, e.g. -Set LARP_CORES=free,LARP_SUBRENDER_WORKERS=12 (applied last, so they win).
foreach ($kv in $Set) { $k, $v = $kv -split '=', 2; Set-Item -Path "env:$k" -Value $v; Write-Host "test switch: $k=$v" }

$gameArgs = @('run', (Join-Path $game 'game_scarlett_master.exe'), '--execute', '--console', $config.launch.console, '--')
if ($config.launch.skipIntro) { $gameArgs += '-skipToIIS' }

$out = 'G:\Games\Vodka-lard\profiles'
New-Item -ItemType Directory -Force $out | Out-Null
$name = Join-Path $out ("cardtimes-" + (Get-Date -Format 'yyyyMMdd-HHmmss') + $(if ($CoalesceSends) { '-coalesce' } else { '' }) + $(if ($Exp) { '-exp' } else { '' }) + $(if ($Tag) { "-$Tag" } else { '' }))

Write-Host "Starting the game with GPU timing on."
Write-Host "Log: $name.log"
Write-Host 'Drive through busy Vice City for about a minute, then close it with Alt+F4.'
$argLine = ($gameArgs | ForEach-Object { if ($_ -match '[\s"]') { '"' + ($_ -replace '"', '\"') + '"' } else { $_ } }) -join ' '
$p = Start-Process -FilePath $exe -ArgumentList $argLine -WorkingDirectory $root -NoNewWindow -Wait -PassThru `
    -RedirectStandardOutput "$name.out.log" -RedirectStandardError "$name.log"
Write-Host "Game exited with code $($p.ExitCode)."
$lines = (Select-String -Path "$name.log" -Pattern 'LARP_CARD_TIMES').Count
Write-Host "GPU timing reports in the log: $lines"
Write-Host 'Done. Tell Claude the GPU timing run finished.'
