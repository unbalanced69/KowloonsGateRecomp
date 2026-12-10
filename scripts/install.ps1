# Player-facing build for the release kit ("Build Kowloon's Gate.bat").
#
# The kit holds no game code. This script gets the RetroPorting toolchain
# (once), asks for YOUR four Kowloon's Gate disc images, then runs
# scripts\setup.ps1, which recompiles the game from Disc 1 and builds it on
# this PC. Discs 2-4 are recorded so the game can change discs.
#
#   powershell -ExecutionPolicy Bypass -File scripts\install.ps1 [-Cue "C:\...\Disc 1.cue","...Disc 2.cue",...]
#     -NoPause   do not wait for Enter at the end (unattended runs)
#
# Environment:
#   PSXRECOMP_TOOLCHAIN_DIR  use this toolchain instead of finding or downloading one
#   JOBS                     build parallelism (setup.ps1 picks one per 4 GB of RAM)
[CmdletBinding()]
param([string[]]$Cue, [switch]$NoPause)

$ErrorActionPreference = "Stop"
$ProgressPreference = "SilentlyContinue"   # Invoke-WebRequest is very slow with the progress bar
$Root = Split-Path -Parent $PSScriptRoot
Set-Location $Root

# Pinned toolchain: RetroPorting cmake-clang-v1, the version this release was
# built and tested with.
$TcVersion = "1.0.14"
$TcUrl = "https://github.com/RetroPortingToolKit/RetroPorting-Toolchains/releases/download/v$TcVersion/cmake-clang-v1-windows-x64.zip"
$TcSha256 = "28da9742385e7ff875b3d9311e8ed89dbdc84f27b6ecba2bc0d0acc11f6d2b4d"
$TcSize = 209497009

function Step([string]$m) { Write-Host "== $m ==" -ForegroundColor Cyan }
function Fail([string]$m) {
    Write-Host "install: $m" -ForegroundColor Red
    if (-not $NoPause) { Read-Host "Press Enter to close" | Out-Null }
    exit 1
}

Write-Host ""
Write-Host "Kowloon's Gate Recompiled - build from your own discs" -ForegroundColor Yellow
Write-Host "This kit contains no game code or data. It needs your own Kowloon's Gate"
Write-Host "(Japan, Asia, Shokai Genteiban) disc images, all four as .cue + .bin, and"
Write-Host "builds the game on this PC (a few minutes)."
Write-Host ""

# --- file dates -----------------------------------------------------------
# A zip made in another time zone can unpack with dates in the future; CMake
# and Ninja then re-run configure forever ("Re-running CMake..."). Bring any
# such file back to now. Skips the downloaded toolchain and the build output.
Step "File dates"
$now = Get-Date
$future = @(Get-ChildItem -LiteralPath $Root -Recurse -File -Force -ErrorAction SilentlyContinue |
    Where-Object { $_.LastWriteTime -gt $now -and $_.FullName.Substring($Root.Length) -notmatch '^\\(toolchain|build-release|build-recompiler|KowloonsGate)\\' })
foreach ($f in $future) { try { $f.LastWriteTime = $now } catch { } }
Write-Host "  $($future.Count) file(s) had future dates"

# --- toolchain ------------------------------------------------------------
Step "Toolchain"
function Test-Toolchain([string]$d) { $d -and (Test-Path "$d\bin\cmake.exe") -and (Test-Path "$d\python\python.exe") }
$tc = $null
foreach ($cand in @($env:PSXRECOMP_TOOLCHAIN_DIR, (Join-Path $Root "toolchain"), "$env:USERPROFILE\retcomm-toolchain")) {
    if (Test-Toolchain $cand) { $tc = $cand; break }
}
if ($tc) {
    Write-Host "  using $tc"
} else {
    $tc = Join-Path $Root "toolchain"
    $zip = Join-Path $Root "toolchain-download.zip"
    Write-Host "  downloading cmake-clang-v1 $TcVersion ($([math]::Round($TcSize / 1MB)) MB)..."
    Write-Host "  from $TcUrl"
    try {
        # curl.exe ships with Windows 10 1803+ and shows progress; fall back to Invoke-WebRequest.
        if (Get-Command curl.exe -ErrorAction SilentlyContinue) {
            & curl.exe -L --fail --retry 3 -o $zip $TcUrl
            if ($LASTEXITCODE -ne 0) { throw "curl exited $LASTEXITCODE" }
        } else {
            Invoke-WebRequest -Uri $TcUrl -OutFile $zip -UseBasicParsing
        }
    } catch { Fail "toolchain download failed: $_" }
    Write-Host "  checking SHA-256..."
    $h = (Get-FileHash -LiteralPath $zip -Algorithm SHA256).Hash.ToLower()
    if ($h -ne $TcSha256) { Remove-Item $zip -Force; Fail "toolchain download is corrupt (SHA-256 $h). Run again." }
    Write-Host "  unpacking..."
    $tmp = Join-Path $Root "toolchain-unpack"
    if (Test-Path $tmp) { Remove-Item -Recurse -Force $tmp }
    Expand-Archive -LiteralPath $zip -DestinationPath $tmp
    # The zip holds either the toolchain itself or one top-level folder.
    $inner = $tmp
    $kids = @(Get-ChildItem $tmp)
    if ($kids.Count -eq 1 -and $kids[0].PSIsContainer) { $inner = $kids[0].FullName }
    if (Test-Path $tc) { Remove-Item -Recurse -Force $tc }
    Move-Item $inner $tc
    if (Test-Path $tmp) { Remove-Item -Recurse -Force $tmp }
    Remove-Item $zip -Force
    if (-not (Test-Toolchain $tc)) { Fail "toolchain unpacked to $tc but cmake.exe / python.exe are missing" }
    Write-Host "  installed to $tc"
}
$env:PSXRECOMP_TOOLCHAIN_DIR = $tc

# --- discs ----------------------------------------------------------------
# One picker for all four .cue files; their order does not matter (setup.ps1
# recognises each disc by its data track).
Step "Discs"
if (-not $Cue -or $Cue.Count -eq 0) {
    $remembered = Join-Path $Root "disc.cfg"
    Add-Type -AssemblyName System.Windows.Forms
    $dlg = New-Object System.Windows.Forms.OpenFileDialog
    $dlg.Title = "Choose all four Kowloon's Gate disc images (.cue): hold Ctrl and click each"
    $dlg.Filter = "CUE sheet (*.cue)|*.cue"
    $dlg.Multiselect = $true
    if (Test-Path $remembered) {
        $prev = (Get-Content $remembered -TotalCount 1).Trim()
        if ($prev -and (Test-Path -LiteralPath $prev)) { $dlg.InitialDirectory = Split-Path -Parent $prev }
    }
    if ($dlg.ShowDialog() -ne [System.Windows.Forms.DialogResult]::OK) { Fail "no disc image chosen" }
    $Cue = @($dlg.FileNames)
}
foreach ($c in $Cue) { Write-Host "  $c" }
if ($Cue.Count -gt 4) { Fail "choose at most four .cue files (one per disc)" }
if ($Cue.Count -lt 4) {
    Write-Host "  Only $($Cue.Count) of 4 discs chosen. The game will stop at the first disc change" -ForegroundColor Yellow
    Write-Host "  it cannot make, and the English translation mod needs all four." -ForegroundColor Yellow
    if (-not $NoPause) {
        $ans = Read-Host "  Continue anyway? [y/N]"
        if ($ans -notmatch '^\s*[yY]') { Fail "run the build again and choose all four .cue files" }
    }
}

# --- recompile and build ------------------------------------------------
& powershell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $PSScriptRoot "setup.ps1") @Cue
if ($LASTEXITCODE -ne 0) { Fail "the build stopped (see the messages above)" }

# --- tidy play folder -----------------------------------------------------
# Only what the game needs, away from build-release's clutter. Rerunning keeps
# the player's settings there.
Step "Play folder"
& powershell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $PSScriptRoot "make_play_folder.ps1") -Dest (Join-Path $Root "KowloonsGate")
if ($LASTEXITCODE -ne 0) { Fail "could not make the KowloonsGate play folder" }

# --- shortcuts to the game ------------------------------------------------
# The exe finds its discs (disc.cfg, disc\) and game.toml beside itself. The
# shortcut adds where memory cards live: %APPDATA%\kowloons-gate-recomp
# (standard 128 KB .mcd images that emulators can read), the same as
# KowloonsGate.ps1.
Step "Shortcuts"
$exe = Get-ChildItem -Path (Join-Path $Root "KowloonsGate") -Filter "*_Recompiled.exe" -File | Select-Object -First 1
if (-not $exe) { Fail "KowloonsGate_Recompiled.exe not found in the KowloonsGate play folder" }
$cards = Join-Path $env:APPDATA "kowloons-gate-recomp"
New-Item -ItemType Directory -Force $cards | Out-Null
function New-GameShortcut([string]$lnkPath) {
    $sh = New-Object -ComObject WScript.Shell
    $l = $sh.CreateShortcut($lnkPath)
    $l.TargetPath = $exe.FullName
    $l.Arguments = "--memcard-dir `"$cards`""
    $l.WorkingDirectory = $exe.DirectoryName
    $l.IconLocation = "$($exe.FullName),0"
    $l.Description = "Kowloon's Gate Recompiled"
    $l.Save()
    Write-Host "  $lnkPath"
}
New-GameShortcut (Join-Path $Root "Kowloon's Gate.lnk")
if (-not $NoPause) {
    $ans = Read-Host "  Add a Kowloon's Gate shortcut to your desktop too? [Y/n]"
    if ($ans -notmatch '^\s*[nN]') {
        New-GameShortcut (Join-Path ([Environment]::GetFolderPath("Desktop")) "Kowloon's Gate.lnk")
    }
}

Write-Host ""
Write-Host "Kowloon's Gate is built. Start it with the 'Kowloon's Gate' shortcut." -ForegroundColor Green
Write-Host "Your memory cards are in $cards." -ForegroundColor Green
Write-Host "English translation: see START_HERE.txt (you supply the translators' patch files)." -ForegroundColor Green
if (-not $NoPause) { Read-Host "Press Enter to close" | Out-Null }
