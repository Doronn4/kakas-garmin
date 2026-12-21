@echo off
rem Double-click to install Kakas on a Garmin watch connected by USB cable. See install.ps1.
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0install.ps1" %*
echo.
pause
