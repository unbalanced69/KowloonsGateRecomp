@echo off
rem Builds Kowloon's Gate from your own disc images. See START_HERE.txt.
cd /d "%~dp0"
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0scripts\install.ps1" %*
