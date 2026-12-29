@echo off
rem Double-click to install or update the xingqu skills (runs install.ps1).
chcp 65001 >nul
cd /d "%~dp0"
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0install.ps1"
echo.
if errorlevel 1 (
  echo Install did not finish. See the messages above.
) else (
  echo Install finished.
)
pause
