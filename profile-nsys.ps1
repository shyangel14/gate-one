<#
.SYNOPSIS
Starts the game under NVIDIA Nsight Systems, the same way the LARD/VODKA
launcher starts it, and records a profile you start and stop with F12.

Run from an Administrator PowerShell (Nsight needs it for CPU sampling and
GPU activity):
    G:\Games\Vodka-lard\profile-nsys.ps1

In the game: drive to the busy part of Vice City, press F12 to start
recording, keep driving about 10 seconds, press F12 again to stop. Then quit
the game normally. The report lands in G:\Games\Vodka-lard\profiles.
#>
[CmdletBinding()]
param(
    # Off by default: nsys's DX12 trace crashes vodka.exe about 8 s in
    # (access violation 0xC0000005; probe 3, 2026-12-09). Only for retesting.
    [switch]$Dx12Trace
)
$ErrorActionPreference = 'Stop'

$nsys = Get-ChildItem 'C:\Program Files\NVIDIA Corporation' -Recurse -Filter nsys.exe -ErrorAction SilentlyContinue |
    Where-Object FullName -match 'target-windows-x64' | Sort-Object FullName -Descending | Select-Object -First 1
if (-not $nsys) { throw 'nsys.exe not found. Install NVIDIA Nsight Systems first.' }

$admin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole(
    [Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $admin) { throw 'Run this from an Administrator PowerShell (right-click PowerShell, Run as administrator).' }

$config = Get-Content (@("$env:APPDATA\app.angelport.launcher\launcher-config.json", "$env:APPDATA\app.skuza.vodka\launcher-config.json") | Where-Object { Test-Path $_ } | Select-Object -First 1) -Raw | ConvertFrom-Json
$exe = $config.paths.larpExe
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

$gameArgs = @('run', (Join-Path $game 'game_scarlett_master.exe'), '--execute', '--console', $config.launch.console, '--')
if ($config.launch.skipIntro) { $gameArgs += '-skipToIIS' }

$out = 'G:\Games\Vodka-lard\profiles'
New-Item -ItemType Directory -Force $out | Out-Null
$name = Join-Path $out ("vice-city-" + (Get-Date -Format 'yyyyMMdd-HHmmss'))
$log = "$name.log"

# No wddm: Nsight 2026.6.1 hangs or crashes with the WDDM trace on this PC
# (probe: plain, sample and cpuctxsw pass; wddm never finishes).
$trace = if ($Dx12Trace) { 'dx12,nvtx' } else { 'nvtx' }
$nsysArgs = @(
    'profile',
    '--trace', $trace,
    '--sample', 'process-tree',
    '--cpuctxsw', 'process-tree',
    # No --gpu-metrics-devices: Nsight 2026.6.1 crashes with it on this RTX 50 card
    # (bad_function_call). With no WDDM or DX12 trace there is no GPU timeline:
    # this profile is about the CPU threads (sampling + context switches).
    # GPU % comes from the game's own F9 HUD and launcher.log instead.
    '--capture-range', 'hotkey',
    '--output', $name,
    '--force-overwrite', 'true',
    $exe
) + $gameArgs

Write-Host "Nsight: $($nsys.FullName)"
Write-Host "Recording to: $name.nsys-rep"
Write-Host 'In the game: press F12 to start recording, about 10 s of driving, F12 again to stop.'
Write-Host "Game output goes to: $log"
$argLine = ($nsysArgs | ForEach-Object { if ($_ -match '[\s"]') { '"' + ($_ -replace '"', '\"') + '"' } else { $_ } }) -join ' '
$p = Start-Process -FilePath $nsys.FullName -ArgumentList $argLine -WorkingDirectory $root -NoNewWindow -Wait -PassThru `
    -RedirectStandardOutput $log -RedirectStandardError "$name.err.log"
Write-Host "Nsight exited with code $($p.ExitCode)."
Get-ChildItem "$name*" | Select-Object Name, Length
