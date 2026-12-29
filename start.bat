@echo off
setlocal
cd /d "%~dp0"
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0saison_launcher.ps1"
if errorlevel 1 (
  echo Launcher failed. Check Flutter/Dart and the console output.
  pause
)
endlocal
