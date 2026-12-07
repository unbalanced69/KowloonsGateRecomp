# Unattended scripted run for debugging: hidden window (never on the desktop),
# no launcher, frame captures,
# optional audio WAV, optional scripted pad input, exits at a fixed frame.
#
#   powershell -ExecutionPolicy Bypass -File scripts\playthrough.ps1 -Out work\run1 -Frames 6000
#   ... -InputScript work\menu.txt -CaptureEvery 300 -Wav
#
# Input script format (one event per line; "-" releases all buttons):
#   # frame buttons
#   2700 START
#   2706 -
# -DebugServer turns on the TCP debug server on -DebugPort (default 4395, not the
# runtime's 4370, so it never collides with another game's session); query it
# with psxrecomp/tools/debug_client.py --port 4395 <cmd>.
# Outputs in -Out: frame_NNNNNN.png, stdout.txt, stderr.txt,
# psx_last_run_report.json (dispatch misses, interp blocks, CD reads), audio.wav.
# Everything written there is derived from the game: keep it under work/ (gitignored).
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)][string]$Out,
    [int]$Frames = 6000,
    [int]$CaptureEvery = 300,
    [string]$InputScript,
    [switch]$Wav,
    [string]$CaptureSize,
    [int]$CaptureFrom = -1,   # with -CaptureTo: capture only this frame window
    [int]$CaptureTo = -1,     # e.g. 1120x480 for 21:9, 1706x480 for 32:9 (widescreen mod)

    [string]$Disc,
    [switch]$DebugServer,
    [int]$DebugPort = 4395
)
$ErrorActionPreference = "Stop"
$Root = Split-Path -Parent $PSScriptRoot
$BuildDir = if ($env:BUILD_DIR) { $env:BUILD_DIR } else { Join-Path $Root "build-release" }
$exe = Get-ChildItem -Path $BuildDir -Filter "KowloonsGate*.exe" -File | Select-Object -First 1
if (-not $exe) { Write-Error "No build in $BuildDir (run scripts\setup.ps1 first)"; exit 1 }
if (-not $Disc) {
    $cfg = Join-Path $Root "disc.cfg"
    if (-not (Test-Path $cfg)) { $cfg = Join-Path $exe.DirectoryName "disc.cfg" }
    if (Test-Path $cfg) { $Disc = (Get-Content $cfg -TotalCount 1).Trim() }
}
if (-not $Disc) { Write-Error "No disc image: pass -Disc or run scripts\setup.ps1"; exit 1 }

New-Item -ItemType Directory -Force $Out | Out-Null
$OutAbs = (Resolve-Path $Out).Path
$argList = @('--game', "`"$(Join-Path $exe.DirectoryName 'game.toml')`"", '--disc', "`"$Disc`"",
             '--no-launcher', '--capture-out', "`"$OutAbs`"", '--capture-every', "$CaptureEvery",
             '--exit-at-frame', "$Frames")

$argList += @('--debug-port', "$DebugPort")
if ($DebugServer) { $env:PSX_DEBUG_SERVER = "1" } else { $env:PSX_DEBUG_SERVER = "0" }

if ($InputScript) {
    Copy-Item $InputScript (Join-Path $OutAbs 'input.txt') -Force
    $argList += @('--input-script', "`"$(Join-Path $OutAbs 'input.txt')`"")
}
if ($CaptureSize) { $argList += @('--capture-size', $CaptureSize) }
if ($CaptureFrom -ge 0) { $argList += @('--capture-from', "$CaptureFrom") }
if ($CaptureTo -ge 0) { $argList += @('--capture-to', "$CaptureTo") }
if ($Wav) { $argList += @('--capture-wav', "`"$(Join-Path $OutAbs 'audio.wav')`"") }

$sw = [Diagnostics.Stopwatch]::StartNew()
# Start-Process -Wait: the runtime is a GUI-subsystem exe, '&' would not wait.
$p = Start-Process -FilePath $exe.FullName -ArgumentList $argList -WorkingDirectory $OutAbs -PassThru -Wait `
     -RedirectStandardOutput (Join-Path $OutAbs 'stdout.txt') -RedirectStandardError (Join-Path $OutAbs 'stderr.txt')
"exit $($p.ExitCode) after $([int]$sw.Elapsed.TotalSeconds) s"
exit $p.ExitCode
