<#
Builds angel-port from the checked-out branch (meant for `pipelining`) and puts it
in the EXPERIMENT install, G:\Games\Vodka-lard\vodka-exp. The install the
launcher plays from (vodka\dist\vodka-win64) is never touched.

    G:\Games\Vodka-lard\build-exp.ps1

Then test with:  G:\Games\Vodka-lard\run-cardtimes.ps1 -Exp
#>
$ErrorActionPreference = 'Stop'
$repo = 'G:\Games\Vodka-lard\vodka'
$exp = 'G:\Games\Vodka-lard\vodka-exp'
$branch = git -C $repo branch --show-current
if ($branch -eq 'lard-0.4.12') { throw 'You are on the stable branch. Switch to the experiment branch first: git -C G:\Games\Vodka-lard\vodka switch pipelining' }

# Same compiler settings as scripts\build-release.ps1.
$kits = Join-Path ${env:ProgramFiles(x86)} 'Windows Kits\10\bin'
$dxc = Get-ChildItem $kits -Directory | Where-Object Name -Match '^\d+\.\d+' | Sort-Object { [version]$_.Name } -Descending |
    ForEach-Object { Join-Path $_.FullName 'x64\dxc.exe' } | Where-Object { Test-Path $_ } | Select-Object -First 1
if (-not $dxc) { throw 'dxc.exe not found (Windows SDK).' }
$env:DXC = $dxc
$env:RUSTFLAGS = '-C target-cpu=x86-64-v3'
Remove-Item env:CARGO_ENCODED_RUSTFLAGS, env:CARGO_TARGET_DIR -ErrorAction SilentlyContinue

Write-Host "Building branch '$branch'..."
Push-Location $repo
try {
    # cargo writes progress to stderr; run it through cmd so PowerShell 5.1 does not treat that as an error.
    cmd /c "cargo build --release --locked -p larp --target x86_64-pc-windows-msvc 2>&1"
    if ($LASTEXITCODE -ne 0) { throw "Build failed (exit $LASTEXITCODE)." }
} finally { Pop-Location }

if (Get-Process angel-port, vodka -ErrorAction SilentlyContinue | Where-Object Path -like "$exp\*") { throw 'Close the experiment game first.' }
Copy-Item "$repo\target\x86_64-pc-windows-msvc\release\angel-port.exe" "$exp\angel-port.exe" -Force
Get-ChildItem "$repo\target\shader-replace" -File |
    Where-Object Name -Match '^[0-9a-f]{16}\.(compute|pixel|vertex|mesh)\.(dxil|views|interface)$' |
    Copy-Item -Destination "$exp\shader-replace" -Force
$commit = git -C $repo log -1 --format='%h %s'
Write-Host "Experiment install updated from $branch ($commit)."
Write-Host 'Done. Tell Claude the build finished.'
