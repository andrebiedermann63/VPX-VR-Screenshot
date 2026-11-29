@echo off
rem Tune mode: drop a table (.vpx) on this file, or: Tune.bat "C:\...\Table.vpx"
if "%~1"=="" (echo Please drop a .vpx file on Tune.bat. & pause & exit /b 1)
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0Capture-Tables.ps1" -Table "%~1" -Tune
pause
