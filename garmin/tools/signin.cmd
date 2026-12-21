@echo off
rem Double-click to sign a watch that already has Kakas in to your account. See install.ps1.
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0install.ps1" -SignInOnly %*
echo.
pause
