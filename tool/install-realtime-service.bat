@echo off
REM tool\install-realtime-service.bat
REM Double-click this to make the chat/call realtime server survive a PC reboot.
REM
REM What it does (all of it is owned by this tool, nothing else is touched):
REM   1. asks for Administrator ONCE (UAC - click "Yes")
REM   2. opens inbound TCP 8090 for the office LAN subnets only (never 0.0.0.0/0)
REM   3. writes tool\realtime-service.cmd (a tiny launcher) and registers the
REM      Scheduled Task "Jamiatussunnah-Realtime" to run it at logon
REM   4. starts it now and proves http://127.0.0.1:8090/health answers
REM
REM Why: after a reboot the WebSocket server is gone, phones quietly drop to
REM 4-second polling and incoming call rings stop arriving (field complaint).
REM
REM Undo later:  double-click again after editing? No - run
REM   powershell -NoProfile -ExecutionPolicy Bypass -File tool\install-realtime-service.ps1 -Uninstall
REM Status check:  ... the same file with -Verify
REM
REM ASCII-only on purpose: Bengali inside .bat/.ps1 broke a build script here
REM once (commit 7a3a92f). The Bengali explanation lives in SETUP-XAMPP.md.

setlocal enabledelayedexpansion
set "PS1=%~dp0install-realtime-service.ps1"
set "RESULT=%~dp0.rts-result.txt"

net session >nul 2>&1
if "%errorlevel%"=="0" goto :run

echo Not running as Administrator - requesting elevation now.
echo Please click "Yes" on the Windows prompt that appears.
powershell -NoProfile -Command "Start-Process -FilePath '%~f0' -Verb RunAs"
exit /b

:run
if not exist "%PS1%" (
  echo FAILED: %PS1% not found.
  echo FAILED > "%RESULT%"
  goto :end
)

echo First run a dry pass (shows the plan, changes nothing)...
powershell -NoProfile -ExecutionPolicy Bypass -File "%PS1%" -DryRun
echo.
choice /C YN /M "Now apply it (firewall rule + scheduled task + start server)"
if errorlevel 2 (
  echo Cancelled - nothing was changed.
  echo CANCELLED > "%RESULT%"
  goto :end
)

powershell -NoProfile -ExecutionPolicy Bypass -File "%PS1%" 2>&1
set "RC=%errorlevel%"
if "%RC%"=="0" (
  echo DONE > "%RESULT%"
  echo.
  echo OK - realtime server registered and running.
) else (
  echo FAILED rc=%RC% > "%RESULT%"
  echo.
  echo It did not answer /health. Look at:
  echo   tool\.realtime.log   tool\.realtime.err.log
  echo   schtasks /Query /TN Jamiatussunnah-Realtime /V /FL
)

:end
echo.
echo (Result also written to %RESULT%)
pause
endlocal
