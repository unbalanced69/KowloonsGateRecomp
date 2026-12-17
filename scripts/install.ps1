# Player-facing build for the release kit ("Build Kowloon's Gate.bat").
#
# The kit holds no game code. This script gets the RetroPorting toolchain
# (once), asks for YOUR four Kowloon's Gate disc images, then runs
# scripts\setup.ps1, which recompiles the game from Disc 1 and builds it on
# this PC. Discs 2-4 are recorded so the game can change discs.
#
#   powershell -ExecutionPolicy Bypass -File scripts\install.ps1 [-Cue "C:\...\Disc 1.cue","...Disc 2.cue",...]
#     -NoPause   do not wait for Enter at the end (unattended runs)
#     -Prepare   RecompLauncher's setup step (recomplauncher.json): no window,
#                no questions, "progress <0-1> <text>" lines, no shortcuts.
#                Takes the discs as -Disc1 <cue> ... -Disc4 <cue>. Exits at once
#                with "progress 1 Already built" when this kit was already
#                built from the same disc images.
#
# Exit codes: 0 built, 1 failed, 3 a disc image is not one this needs.
#
# Environment:
#   PSXRECOMP_TOOLCHAIN_DIR  use this toolchain instead of finding or downloading one
#   JOBS                     build parallelism (setup.ps1 picks one per 4 GB of RAM)
[CmdletBinding()]
param([string[]]$Cue, [switch]$NoPause, [switch]$Prepare,
      [string]$Disc1, [string]$Disc2, [string]$Disc3, [string]$Disc4)

$ErrorActionPreference = "Stop"
$ProgressPreference = "SilentlyContinue"   # Invoke-WebRequest is very slow with the progress bar
$Root = Split-Path -Parent $PSScriptRoot
Set-Location $Root
if ($Prepare) {
    $NoPause = $true
    [Console]::OutputEncoding = New-Object Text.UTF8Encoding $false
}
if (-not $Cue) { $Cue = @($Disc1, $Disc2, $Disc3, $Disc4 | Where-Object { $_ }) }
$Play = Join-Path $Root "KowloonsGate"
# Written last by a finished build and removed before one starts, so a build
# that was cut short never looks finished.
$Stamp = Join-Path $Play "build-stamp.txt"

# Pinned toolchain: RetroPorting cmake-clang-v1, the version this release was
# built and tested with.
$TcVersion = "1.0.14"
$TcUrl = "https://github.com/RetroPortingToolKit/RetroPorting-Toolchains/releases/download/v$TcVersion/cmake-clang-v1-windows-x64.zip"
$TcSha256 = "28da9742385e7ff875b3d9311e8ed89dbdc84f27b6ecba2bc0d0acc11f6d2b4d"
$TcSize = 209497009

function Step([string]$m, [double]$at = -1) {
    if ($Prepare -and $at -ge 0) { [Console]::Out.WriteLine(("progress {0} {1}" -f $at.ToString([Globalization.CultureInfo]::InvariantCulture), $m)) }
    Write-Host "== $m ==" -ForegroundColor Cyan
}
# A disc the launcher should ask for again ($n = 1-4).
function Fail-Disc([int]$n, [string]$m) {
    if ($Prepare) { [Console]::Out.WriteLine("wrong-input disc$n $m") }
    Fail "Disc ${n}: $m" 3
}
function Fail([string]$m, [int]$code = 1) {
    Write-Host "install: $m" -ForegroundColor Red
    if (-not $NoPause) { Read-Host "Press Enter to close" | Out-Null }
    exit $code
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
Step "Checking the kit" 0.01
$now = Get-Date
$future = @(Get-ChildItem -LiteralPath $Root -Recurse -File -Force -ErrorAction SilentlyContinue |
    Where-Object { $_.LastWriteTime -gt $now -and $_.FullName.Substring($Root.Length) -notmatch '^\\(toolchain|build-release|build-recompiler|KowloonsGate)\\' })
foreach ($f in $future) { try { $f.LastWriteTime = $now } catch { } }
Write-Host "  $($future.Count) file(s) had future dates"

# --- discs ----------------------------------------------------------------
# One picker for all four .cue files; their order does not matter (setup.ps1
# recognises each disc by its data track).
Step "Discs" 0.02
if ($Prepare -and @($Cue).Count -ne 4) { Fail "all four discs are needed (-Disc1 to -Disc4)" }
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
for ($i = 0; $i -lt $Cue.Count; $i++) {
    if (-not (Test-Path -LiteralPath $Cue[$i] -PathType Leaf)) { Fail-Disc ($i + 1) "That file is not there any more. Choose the .cue again." }
    $Cue[$i] = (Resolve-Path -LiteralPath $Cue[$i]).Path
}

# --- already built? -------------------------------------------------------
# A build is the kit's own revisions (kit-version.txt) and the discs it was
# made from. Same stamp and the game is there = nothing to do.
$kitVersion = Join-Path $Root "kit-version.txt"
$kit = $null; $want = $null
if (Test-Path $kitVersion) {
    $kit = (Get-Content -LiteralPath $kitVersion) -join "`n"
    $want = $kit + "`n" + (($Cue | Sort-Object | ForEach-Object { "disc $_" }) -join "`n")
}
if ($want -and (Test-Path $Stamp) -and (Test-Path (Join-Path $Play "KowloonsGate_Recompiled.exe")) -and
    (((Get-Content -LiteralPath $Stamp -Encoding UTF8) -join "`n") -eq $want)) {
    if ($Prepare) { [Console]::Out.WriteLine("progress 1 Already built") }
    Write-Host "Kowloon's Gate is already built from these discs with this kit." -ForegroundColor Green
    if (-not $NoPause) { Read-Host "Press Enter to close" | Out-Null }
    exit 0
}
if (Test-Path $Stamp) { Remove-Item -LiteralPath $Stamp -Force }

# Work files of another kit version, or made before this folder was moved, must
# not be reused: a kit's files all carry one old date, so Ninja would take
# changed sources for old ones, and CMake's cache holds absolute paths. An
# interrupted build of this same kit does carry on where it stopped.
if ($kit) {
    $workFor = Join-Path $Root "build-kit.txt"
    $workWant = $kit + "`nfolder " + $Root
    if (-not (Test-Path $workFor) -or (((Get-Content -LiteralPath $workFor -Encoding UTF8) -join "`n") -ne $workWant)) {
        foreach ($d in "build-release", "build-recompiler", "generated") {
            $old = Join-Path $Root $d
            if (Test-Path $old) { Write-Host "  removing old work files: $d"; Remove-Item -LiteralPath $old -Recurse -Force }
        }
        [IO.File]::WriteAllText($workFor, $workWant)
    }
}

# --- toolchain ------------------------------------------------------------
Step "Build tools" 0.05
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

# --- recompile and build ------------------------------------------------
Step "Recompiling and building the game from your discs" 0.15
& powershell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $PSScriptRoot "setup.ps1") @Cue
if ($LASTEXITCODE -ge 11 -and $LASTEXITCODE -le 14) {
    $n = $LASTEXITCODE - 10
    Fail-Disc $n "That image isn't a disc of Kowloon's Gate (Japan, Asia, Shokai Genteiban), was chosen twice, or its .bin is missing."
}
if ($LASTEXITCODE -ne 0) { Fail "the build stopped (see the messages above)" }

# --- tidy play folder -----------------------------------------------------
# Only what the game needs, away from build-release's clutter. Rerunning keeps
# the player's settings there.
Step "Copying the game into its folder" 0.95
& powershell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $PSScriptRoot "make_play_folder.ps1") -Dest $Play
if ($LASTEXITCODE -ne 0) { Fail "could not make the KowloonsGate play folder" }

if ($want) { [IO.File]::WriteAllText($Stamp, $want) }
if ($Prepare) {
    # RecompLauncher starts the game itself (recomplauncher.json "start").
    [Console]::Out.WriteLine("progress 1 Built")
    exit 0
}

# --- shortcuts to the game ------------------------------------------------
# The exe finds its discs (disc.cfg, disc\) and game.toml beside itself. The
# shortcut adds where memory cards live: %APPDATA%\kowloons-gate-recomp
# (standard 128 KB .mcd images that emulators can read), the same as
# KowloonsGate.ps1.
Step "Shortcuts"
$exe = Get-ChildItem -Path $Play -Filter "*_Recompiled.exe" -File | Select-Object -First 1
if (-not $exe) { Fail "KowloonsGate_Recompiled.exe not found in the KowloonsGate play folder" }
$cards = Join-Path $env:APPDATA "kowloons-gate-recomp"
New-Item -ItemType Directory -Force $cards | Out-Null
function New-GameShortcut([string]$lnkPath) {
    # Shell.Application, not WScript.Shell: that one fails on letters outside the
    # PC's own code page. It fills in an existing (here empty) .lnk file.
    [IO.File]::WriteAllBytes($lnkPath, [byte[]]@())
    $dir = (New-Object -ComObject Shell.Application).NameSpace([string](Split-Path -Parent $lnkPath))
    $l = $dir.ParseName([string](Split-Path -Leaf $lnkPath)).GetLink
    $l.Path = $exe.FullName
    $l.Arguments = "--memcard-dir `"$cards`""
    $l.WorkingDirectory = $exe.DirectoryName
    $l.SetIconLocation($exe.FullName, 0)
    $l.Description = "Kowloon's Gate Recompiled"
    $l.Save($lnkPath)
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
