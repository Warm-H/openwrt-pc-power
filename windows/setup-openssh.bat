@echo off
cd /d "%~dp0"
echo ================================================
echo  Xiaomi PC Remote Power - Windows side setup
echo  This window must be run as Administrator
echo ================================================
echo.
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0setup-openwake.ps1"
echo.
echo ================================================
echo  Finished. Log: setup-openwake.log
echo  Press any key to close.
echo ================================================
pause >nul
