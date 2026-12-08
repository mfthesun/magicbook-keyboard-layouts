@echo off
rem Relaunch as administrator and run uninstall.ps1 
net session >nul 2>&1 || (powershell -NoProfile -Command "Start-Process -Verb RunAs -FilePath \"%~f0\"" & exit /b)
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0uninstall.ps1" 
pause
