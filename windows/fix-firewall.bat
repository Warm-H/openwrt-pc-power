@echo off
cd /d "%~dp0"
echo ================================================
echo  Fix: network profile + firewall for SSH
echo  Right-click "Run as administrator"
echo ================================================
echo.
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0fix-network.ps1"
echo.
echo ================================================
echo  Finished. Log: fix-network.log
echo  Press any key to close.
echo ================================================
pause >nul
