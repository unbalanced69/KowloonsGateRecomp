# One-command setup: build the recompiler, extract and verify the game's
# executable from YOUR disc images, recompile it, and build the game.
#
#   powershell -ExecutionPolicy Bypass -File scripts\setup.ps1 "C:\path\...(Disc 1) (Byakko)....cue" ["...(Disc 2)...cue" "...(Disc 3)...cue" "...(Disc 4)...cue"]
#
# Disc 1 is required. Discs 2-4 are optional here; when given they are verified
# too and recorded so the game can switch to them. The order does not matter:
# each disc is recognised by its data track's SHA-1 (with KG_SKIP_VERIFY=1 the
# order given is used, Disc 1 first).
#
# Environment:
#   PSXRECOMP_TOOLCHAIN_DIR  RetroPorting cmake-clang toolchain (default %USERPROFILE%\retcomm-toolchain)
#   PSXRECOMP_FRAMEWORK      use another psxrecomp tree instead of the psxrecomp/ submodule
#   JOBS                     build parallelism (default: one job per 4 GB of RAM, capped at cores)
#   KG_SKIP_VERIFY=1       skip SHA-1 checks (other disc revisions; untested)
#   BUILD_DIR                build directory (default build-release; gitignored)
[CmdletBinding()]
param([Parameter(Mandatory = $true, ValueFromRemainingArguments = $true)][string[]]$Cue)

$ErrorActionPreference = "Stop"
$Root = Split-Path -Parent $PSScriptRoot
Set-Location $Root
# CMake writes long build commands to UTF-8 .bat files, and cmd reads those in the
# console's code page: without this the build fails in folders with accented letters.
try { [Console]::OutputEncoding = New-Object Text.UTF8Encoding $false } catch { }

# Known release: Kowloon's Gate - Kowloon Fuusuiden (Japan, Asia) Shokai Genteiban,
# SLPS-00669..00672. Four discs, one data track each. Every disc carries the
# same executable under its own name (SLPS_006.69 .. SLPS_006.72).
$KnownTrackSha1 = @(
    "46cff0a395c33b4193edd707ab28f3caeae454a5",   # Disc 1 (Byakko)
    "d7ffee5587786983ad8bbff623c9244c42d1f65f",   # Disc 2 (Genbu)
    "9888043e5523e575ce117dff0de7343210b4023c",   # Disc 3 (Suzaku)
    "418bc91bd4efb1ed0d7f45caeaa15f7f7854a431"    # Disc 4 (Seiryuu)
)
$ExeSha1 = "74cbc1f3fea5ba9fdce7e46bb46bf4706b48b657"
$KnownExeSha1 = @{
    "SLPS_006.69" = $ExeSha1; "SLPS_006.70" = $ExeSha1
    "SLPS_006.71" = $ExeSha1; "SLPS_006.72" = $ExeSha1
}

function Step([string]$m) { Write-Host "== $m ==" -ForegroundColor Cyan }
function Fail([string]$m) { Write-Host "setup: $m" -ForegroundColor Red; exit 1 }
# Exit 11-14: the 1st-4th cue given is missing, damaged or not a disc of the
# known release (scripts\install.ps1 asks for that one again).
function FailDisc([int]$i, [string]$m) { Write-Host "setup: $m" -ForegroundColor Red; exit (11 + $i) }
function Run([string]$exe, [string[]]$argv) {
    & $exe @argv
    if ($LASTEXITCODE -ne 0) { Fail "$exe $($argv -join ' ') exited $LASTEXITCODE" }
}

# --- toolchain ------------------------------------------------------------
$tc = if ($env:PSXRECOMP_TOOLCHAIN_DIR) { $env:PSXRECOMP_TOOLCHAIN_DIR } else { "$env:USERPROFILE\retcomm-toolchain" }
if (-not (Test-Path "$tc\bin\cmake.exe")) {
    Fail "toolchain not found at $tc. Download cmake-clang-v1-windows-x64.zip from https://github.com/RetroPortingToolKit/RetroPorting-Toolchains/releases and unzip it there (or set PSXRECOMP_TOOLCHAIN_DIR)."
}
$env:PSXRECOMP_TOOLCHAIN_DIR = $tc; $env:RETCOMM_TOOLCHAIN_DIR = $tc
$gitBin = @("C:\Program Files\Git\cmd", "C:\Program Files\Git\bin") -join ";"
# Toolchain bin first: a foreign libstdc++ earlier on PATH breaks the tools
# (psxrecomp/docs/WINDOWS_TOOLCHAIN_TRAPS.md).
$env:Path = "$tc\bin;$tc\python;$gitBin;$env:Path"
$env:CC = "$tc\bin\clang.exe"; $env:CXX = "$tc\bin\clang++.exe"
$env:AR = "$tc\bin\llvm-ar.exe"; $env:RANLIB = "$tc\bin\llvm-ranlib.exe"
$env:RETCOMM_PYTHON = "$tc\python\python.exe"
$env:PYTHONHOME = $null; $env:PYTHONPATH = $null; $env:PYTHONNOUSERSITE = "1"
$env:ZLIB_ROOT = "$tc\deps"; $env:SDL3_DIR = "$tc\deps\lib\cmake\SDL3"
$Python = "$tc\python\python.exe"

$jobs = $env:JOBS
if (-not $jobs) {
    $gb = [math]::Floor((Get-CimInstance Win32_ComputerSystem).TotalPhysicalMemory / 1GB)
    $jobs = [math]::Max(1, [math]::Min([math]::Floor($gb / 4), [Environment]::ProcessorCount))
}
$env:CMAKE_BUILD_PARALLEL_LEVEL = "$jobs"
$BuildDir = if ($env:BUILD_DIR) { $env:BUILD_DIR } else { "build-release" }
$skip = $env:KG_SKIP_VERIFY -eq "1"

# --- framework ------------------------------------------------------------
Step "Framework"
if ($env:PSXRECOMP_FRAMEWORK) {
    $Fw = (Resolve-Path $env:PSXRECOMP_FRAMEWORK).Path
    Write-Host "  using PSXRECOMP_FRAMEWORK=$Fw"
} else {
    $Fw = Join-Path $Root "psxrecomp"
    if (-not (Test-Path "$Fw\runtime\runtime.cmake") -or -not (Test-Path "$Root\recomp-ui\src")) {
        if (-not (Get-Command git -ErrorAction SilentlyContinue)) { Fail "git not found (install Git for Windows) and psxrecomp/ or recomp-ui/ is missing" }
        Write-Host "  fetching submodules"
        Run git @("-C", $Root, "submodule", "update", "--init", "--recursive")
    }
}
# The recompiler itself, as the framework's tools/ci/build_emitters.sh builds
# it, but without bash: players may not have Git, the toolchain's busybox bash
# cannot run that script, and Git's bash hands CMake /e/... paths when a folder
# name starts with "~".
$tcFwd = $tc.Replace("\", "/")
Run "$tc\bin\cmake.exe" @("-S", "$Fw\recompiler".Replace("\", "/"), "-B", "build-recompiler", "-G", "Ninja",
    "-DCMAKE_BUILD_TYPE=Release", "-DPSXRECOMP_STATIC_CLI=ON",
    "-DCMAKE_C_COMPILER=$tcFwd/bin/clang.exe", "-DCMAKE_CXX_COMPILER=$tcFwd/bin/clang++.exe")
Run "$tc\bin\cmake.exe" @("--build", "build-recompiler", "--target", "psxrecomp-game", "psxrecomp-bios", "-j$jobs")

# --- discs ----------------------------------------------------------------
# Recognise each image by its data track, so the cues may come in any order.
if ($Cue.Count -gt 4) { Fail "at most four discs (got $($Cue.Count))" }
$Slots = @($null, $null, $null, $null)
for ($i = 0; $i -lt $Cue.Count; $i++) {
    if (-not (Test-Path -LiteralPath $Cue[$i])) { FailDisc $i "cue not found: $($Cue[$i])" }
    $abs = (Resolve-Path -LiteralPath $Cue[$i]).Path
    $trackLine = Select-String -LiteralPath $abs -Pattern 'FILE\s+"(.+)"' | Select-Object -First 1
    if (-not $trackLine) { FailDisc $i "no FILE line in $abs" }
    $bin = Join-Path (Split-Path -Parent $abs) $trackLine.Matches[0].Groups[1].Value
    if (-not (Test-Path -LiteralPath $bin)) { FailDisc $i "data track missing: $bin" }
    if ($skip) { $Slots[$i] = $abs; continue }
    Step "Identify $(Split-Path -Leaf $abs)"
    Write-Host "  hashing data track (SHA-1)..."
    $h = (Get-FileHash -LiteralPath $bin -Algorithm SHA1).Hash.ToLower()
    $slot = [array]::IndexOf($KnownTrackSha1, $h)
    if ($slot -lt 0) { FailDisc $i "$abs is not a disc of the known Shokai Genteiban release (data track SHA-1 $h). Set KG_SKIP_VERIFY=1 to try anyway." }
    if ($Slots[$slot]) { FailDisc $i "Disc $($slot + 1) was given twice: $($Slots[$slot]) and $abs" }
    $Slots[$slot] = $abs
    Write-Host "  Disc $($slot + 1) OK"
}
if (-not $Slots[0]) { Fail "Disc 1 (Byakko) is required" }
# Discs after a missing one cannot be recorded in order: keep the run from Disc 1.
$Ordered = @()
foreach ($s in $Slots) { if (-not $s) { break }; $Ordered += $s }
if ($Ordered.Count -lt @($Slots | Where-Object { $_ }).Count) {
    Fail "discs must form a run from Disc 1 (got discs $((0..3 | Where-Object { $Slots[$_] } | ForEach-Object { $_ + 1 }) -join ', '))"
}
if ($Ordered.Count -lt 4) {
    Write-Warning "only $($Ordered.Count) of 4 discs given: the game stops at the first disc change it cannot make, and the English translation mod needs all four."
}

$DiscDir = Join-Path $Root "disc"
$Cues = @()
for ($i = 0; $i -lt $Ordered.Count; $i++) {
    $n = $i + 1
    $abs = $Ordered[$i]
    Step "Disc $n"
    # Disc 1's executable is the one recompiled (disc/); later discs only verify.
    $out = if ($n -eq 1) { $DiscDir } else { Join-Path $DiscDir "disc$n" }
    $lines = & $Python -I (Join-Path $PSScriptRoot "extract_disc.py") $abs --out $out
    if ($LASTEXITCODE -ne 0) { Fail "extract_disc.py failed on disc $n" }
    foreach ($l in $lines) {
        Write-Host "  $l"
        $parts = $l -split ' '
        if ($parts[0] -eq "boot" -or $skip) { continue }
        $want = $KnownExeSha1[$parts[0]]
        if (-not $want) { Fail "unexpected executable $($parts[0]) on disc $n; set KG_SKIP_VERIFY=1 to continue" }
        if ($parts[1] -ne $want) { Fail "$($parts[0]) SHA-1 $($parts[1]) != $want" }
    }
    $Cues += $abs
}
$CueAbs = $Cues[0]

# --- recompile ------------------------------------------------------------
# game.toml carries a portable placeholder for the disc; the real path is
# passed on the command line and recorded in disc.cfg.
Step "Recompile (generate)"
Run $Python @("$Fw\psxrecomp_cli.py", "generate", "--config", "game.toml", "--project-root", ".", "--disc", $CueAbs)

# --- build ----------------------------------------------------------------
Step "Build ($jobs jobs) -> $BuildDir"
$rebuild = @("$Fw\psxrecomp_cli.py", "rebuild", "--config", "game.toml", "--project-root", ".", "--build-dir", $BuildDir, "--no-pgo")
if ($env:PSXRECOMP_FRAMEWORK) { $rebuild += @("--cmake-extra", "-DPSXRECOMP_ROOT=$Fw") }
Run $Python $rebuild

# --- remember the discs so the game streams data / CD audio / movies from them --
$exe = Get-ChildItem -Path $BuildDir -Filter "KowloonsGate*.exe" -File | Select-Object -First 1
if (-not $exe) { Fail "built executable not found in $BuildDir" }
$cfgText = $CueAbs + "`n"
[IO.File]::WriteAllText((Join-Path $exe.DirectoryName "disc.cfg"), $cfgText)
[IO.File]::WriteAllText((Join-Path $Root "disc.cfg"), $cfgText)

# game.toml's disc roster names disc/<Redump name>.cue relative to itself (portable,
# committed). Write those as small local cue sheets whose FILE lines point at
# your images, beside the source game.toml and the staged copy in the build.
foreach ($dir in @($Root, $exe.DirectoryName)) {
    $d = Join-Path $dir "disc"
    New-Item -ItemType Directory -Force $d | Out-Null
    for ($i = 0; $i -lt $Cues.Count; $i++) {
        $src = $Cues[$i]; $srcDir = Split-Path -Parent $src
        $text = (Get-Content -LiteralPath $src) | ForEach-Object {
            if ($_ -match '^\s*FILE\s+"(.+)"\s+(\S+)\s*$') {
                $p = $Matches[1]
                if (-not [IO.Path]::IsPathRooted($p)) { $p = Join-Path $srcDir $p }
                "FILE `"$p`" $($Matches[2])"
            } else { $_ }
        }
        $name = "Kowloon's Gate - Kowloon Fuusuiden (Japan, Asia) (Disc $($i + 1)).cue"
        [IO.File]::WriteAllText((Join-Path $d $name), (($text -join "`n") + "`n"))
    }
}

$left = Get-Process -Name cc1, cc1plus, clang, "clang++", ninja, cmake -ErrorAction SilentlyContinue
if ($left) { Write-Warning "compiler processes still running: $(($left | ForEach-Object { "$($_.Name)#$($_.Id)" }) -join ', ')" }

Step "Done"
Write-Host "  game: $($exe.FullName)"
Write-Host "  play: .\KowloonsGate.ps1"
