@echo off
rem Settings window. Optionally drop a table (.vpx) on this file.
start "" powershell.exe -NoProfile -STA -ExecutionPolicy Bypass -WindowStyle Hidden -File "%~dp0Setup.ps1" -Table "%~1"
