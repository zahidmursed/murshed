@echo off
rem clean_apache_logs.bat - thin launcher (ASCII only, no logic here).
rem What it does: runs tool\clean-apache-logs.ps1 elevated (one UAC click).
rem The PowerShell script deletes the oversized Apache access logs, installs
rem daily rotatelogs, schedules the 7-day pruner, and writes a step-by-step
rem result file into tool\clean-apache-logs-<timestamp>.log
rem
rem Dry run (changes nothing):  clean_apache_logs.bat --dry
setlocal
set PS1=%~dp0tool\clean-apache-logs.ps1
set EXTRA=
if /I "%~1"=="--dry" set EXTRA=,'-DryRun'
powershell.exe -NoProfile -Command "Start-Process powershell.exe -Verb RunAs -ArgumentList '-NoProfile','-ExecutionPolicy','Bypass','-File','%PS1%'%EXTRA%"
if errorlevel 1 echo Elevation failed or was cancelled. Run again and click Yes.
echo Check the newest file: %~dp0tool\clean-apache-logs-*.log
endlocal
pause
