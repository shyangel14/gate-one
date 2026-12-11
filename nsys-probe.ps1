<#
Tries Nsight Systems options against a harmless command (ping), to find which
one crashes under admin. Each test is stopped after 30 seconds if it hangs.
Run from an Administrator PowerShell:
    G:\Games\Vodka-lard\nsys-probe.ps1
Results go to G:\Games\Vodka-lard\profiles\probe-results.txt
#>
$ErrorActionPreference = 'Continue'
$n = 'C:\Program Files\NVIDIA Corporation\Nsight Systems 2026.6.1\target-windows-x64\nsys.exe'
$o = 'G:\Games\Vodka-lard\profiles\probe2'
New-Item -ItemType Directory -Force $o | Out-Null
$off = @('--sample', 'none', '--cpuctxsw', 'none')
$cpu = @('--sample', 'process-tree', '--cpuctxsw', 'process-tree')
$variants = [ordered]@{
    'dx12'          = @('--trace', 'dx12') + $off
    'nvtx'          = @('--trace', 'nvtx') + $off
    'hotkey'        = @('--trace', 'none', '--capture-range', 'hotkey') + $off
    'cpu-both'      = @('--trace', 'none') + $cpu
    'cpu+dx12'      = @('--trace', 'dx12,nvtx') + $cpu
    'full-script'   = @('--trace', 'dx12,nvtx', '--capture-range', 'hotkey') + $cpu
    'cpu+hotkey'    = @('--trace', 'none', '--capture-range', 'hotkey') + $cpu
}
$results = foreach ($k in $variants.Keys) {
    Write-Host "Testing $k ..."
    $a = @('profile') + $variants[$k] + @('--output', "$o\$k", '--force-overwrite', 'true', 'ping', '-n', '3', '127.0.0.1')
    $p = Start-Process $n -ArgumentList $a -NoNewWindow -PassThru -RedirectStandardOutput "$o\$k.out" -RedirectStandardError "$o\$k.err"
    $null = $p.Handle   # PS 5.1: without this, ExitCode can come back empty
    if (-not $p.WaitForExit(30000)) {
        Get-CimInstance Win32_Process -Filter "ParentProcessId=$($p.Id)" | ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }
        Stop-Process -Id $p.Id -Force -ErrorAction SilentlyContinue
        $code = 'HUNG'
    } else {
        $code = $p.ExitCode
    }
    $err = ((Get-Content "$o\$k.err" -ErrorAction SilentlyContinue) -join ' | ')
    '{0,-12} exit {1,4}  report: {2,-5}  {3}' -f $k, $code, (Test-Path "$o\$k.nsys-rep"), $err
}
$results | Set-Content 'G:\Games\Vodka-lard\profiles\probe-results.txt'
$results
Write-Host 'Done. Tell Claude the probe finished.'
