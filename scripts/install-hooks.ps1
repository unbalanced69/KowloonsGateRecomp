# Point git at the versioned hooks in scripts/hooks (blocks committing game data).
$ErrorActionPreference = "Stop"
$root = Split-Path -Parent $PSScriptRoot
git -C $root config core.hooksPath scripts/hooks
Write-Host "core.hooksPath -> scripts/hooks"
