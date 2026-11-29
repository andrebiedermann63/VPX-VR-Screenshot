@echo off
rem Captures all tables as set in Capture-Settings.ini. Extra parameters are possible, e.g. -Force
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0Capture-Tables.ps1" %*
pause
