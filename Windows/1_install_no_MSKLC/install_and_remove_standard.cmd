@echo off
rem Relaunch as administrator and run install.ps1 -RemoveStandard
net session >nul 2>&1 || (powershell -NoProfile -Command "Start-Process -Verb RunAs -FilePath \"%~f0\"" & exit /b)
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0install.ps1" -RemoveStandard
pause
