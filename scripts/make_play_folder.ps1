# Copy just what the built game needs to run into a tidy folder, away from the
# build clutter in build-release\ (CMake files, logs, crash dumps).
#
#   powershell -ExecutionPolicy Bypass -File scripts\make_play_folder.ps1 [-Dest KowloonsGate] [-BuildDir build-release]
#
# Program files are replaced on every run. Player files (settings, controls,
# memory cards, chosen mods) already in -Dest are never overwritten, so it is
# safe to run again after a rebuild. On the first run they are seeded from the
# build folder, so nothing set up there is lost.
#
# The result contains code compiled from YOUR disc: it is for your own use.
# Do not share it.
[CmdletBinding()]
param([string]$Dest = "KowloonsGate", [string]$BuildDir = "build-release")

$ErrorActionPreference = "Stop"
$Root = Split-Path -Parent $PSScriptRoot
if (-not [IO.Path]::IsPathRooted($Dest)) { $Dest = Join-Path $Root $Dest }
if (-not [IO.Path]::IsPathRooted($BuildDir)) { $BuildDir = Join-Path $Root $BuildDir }
function Fail([string]$m) { Write-Host "make_play_folder: $m" -ForegroundColor Red; exit 1 }

$exe = Get-ChildItem -Path $BuildDir -Filter "*_Recompiled.exe" -File -ErrorAction SilentlyContinue | Select-Object -First 1
if (-not $exe) { Fail "no KowloonsGate_Recompiled.exe in $BuildDir (build first)" }
$src = $exe.DirectoryName
foreach ($need in "assets\fonts", "assets\img", "bios\openbios.bin", "game.toml", "mods\bundled", "disc.cfg", "disc") {
    if (-not (Test-Path (Join-Path $src $need))) { Fail "$need missing in $src (rebuild)" }
}
New-Item -ItemType Directory -Force $Dest | Out-Null

function Copy-Dir([string]$rel, [string[]]$exclude = @()) {
    $from = Join-Path $src $rel
    if (-not (Test-Path $from)) { return }
    $to = Join-Path $Dest $rel
    if (Test-Path $to) { Remove-Item -Recurse -Force $to }
    New-Item -ItemType Directory -Force $to | Out-Null
    Get-ChildItem -LiteralPath $from -Force | Where-Object { $exclude -notcontains $_.Name } |
        Copy-Item -Destination $to -Recurse -Force
}

# --- program files (replaced every run) -------------------------------------
Copy-Item $exe.FullName $Dest -Force
Get-ChildItem -Path $src -Filter "*.dll" -File | Copy-Item -Destination $Dest -Force
foreach ($f in "psx_game_version.txt", "game.toml", "game_options.toml") {
    if (Test-Path (Join-Path $src $f)) { Copy-Item (Join-Path $src $f) $Dest -Force }
}
Copy-Dir "assets"
New-Item -ItemType Directory -Force (Join-Path $Dest "bios") | Out-Null
Copy-Item (Join-Path $src "bios\openbios.bin"), (Join-Path $src "bios\OpenBIOS.LICENSE") (Join-Path $Dest "bios") -Force
Copy-Dir "cache"              # code the runtime compiled from your disc on earlier runs
Copy-Dir "overlay_toolchain"  # compiles any code the cache lacks, on demand
# mods: the bundled packages are program files; state.toml (your choices) is not.
$modsTo = Join-Path $Dest "mods"
New-Item -ItemType Directory -Force $modsTo | Out-Null
foreach ($d in "bundled", "texture-packs") {
    $from = Join-Path $src "mods\$d"
    if (-not (Test-Path $from)) { continue }
    if ($d -eq "texture-packs" -and (Test-Path (Join-Path $modsTo $d))) { continue }  # player content
    if (Test-Path (Join-Path $modsTo $d)) { Remove-Item -Recurse -Force (Join-Path $modsTo $d) }
    Copy-Item $from $modsTo -Recurse -Force
}
if (Test-Path (Join-Path $src "mods\README.md")) { Copy-Item (Join-Path $src "mods\README.md") $modsTo -Force }
# Licenses of the framework, launcher and their third-party parts.
$lic = Join-Path $Dest "licenses"
New-Item -ItemType Directory -Force $lic | Out-Null
$fw = Join-Path $Root "psxrecomp"
if (Test-Path "$fw\runtime\licenses") { Copy-Item "$fw\runtime\licenses\*" $lic -Recurse -Force }
foreach ($p in @(@("$fw\LICENSE", "psxrecomp-LICENSE"), @("$fw\PERMISSIONS.md", "psxrecomp-PERMISSIONS.md"),
                 @("$fw\THIRD_PARTY_ATTRIBUTION.md", "THIRD_PARTY_ATTRIBUTION.md"), @("$Root\recomp-ui\LICENSE", "recomp-ui-LICENSE"))) {
    if (Test-Path $p[0]) { Copy-Item $p[0] (Join-Path $lic $p[1]) -Force }
}

# --- player files (seeded once, never overwritten) ---------------------------
# disc.cfg is refreshed: it is where your disc is, and a rebuild may move it.
Copy-Item (Join-Path $src "disc.cfg") $Dest -Force
# disc\ holds the small cue sheets game.toml's four-disc roster names; their
# FILE lines point at your own .bin tracks. Only the .cue files are copied.
$discTo = Join-Path $Dest "disc"
if (Test-Path $discTo) { Remove-Item -Recurse -Force $discTo }
New-Item -ItemType Directory -Force $discTo | Out-Null
Get-ChildItem -LiteralPath (Join-Path $src "disc") -Filter "*.cue" -File | Copy-Item -Destination $discTo -Force
foreach ($f in "settings.toml", "input.ini", "keybinds.ini", "launcher-window.ini", "mods\state.toml") {
    $from = Join-Path $src $f; $to = Join-Path $Dest $f
    if ((Test-Path $from) -and -not (Test-Path $to)) { Copy-Item $from $to }
}
# Memory cards are not kept here: the shortcut (scripts\install.ps1) and
# KowloonsGate.ps1 store them in %APPDATA%\kowloons-gate-recomp.

$mb = [math]::Round(((Get-ChildItem -LiteralPath $Dest -Recurse -File | Measure-Object Length -Sum).Sum) / 1MB)
Write-Host "  play folder: $Dest ($mb MB)"
