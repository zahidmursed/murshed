@echo off
REM tool\open-realtime-port.bat
REM Allow inbound TCP 8090 (office LAN subnets only) for the realtime WebSocket
REM server, so phones stop falling back to 4-second polling ("slow" badge).
REM
REM How to use: double-click this file. It asks for Administrator once (UAC ->
REM click Yes), adds ONE firewall rule, then prints the result. Nothing else is
REM touched: no Apache restart, no other website, no scheduled task.
REM
REM Undo later (admin prompt):
REM   netsh advfirewall firewall delete rule name="Jamiatussunnah Realtime WS"
REM
REM This file is intentionally ASCII-only: Bengali text inside .bat/.ps1 broke a
REM build script on this PC before (see commit 7a3a92f).

setlocal enabledelayedexpansion
set "RULE=Jamiatussunnah Realtime WS"
set "PORT=8090"
set "SUBNETS=192.168.100.0/24,192.168.137.0/24"
set "RESULT=%~dp0.fw-result.txt"

net session >nul 2>&1
if "%errorlevel%"=="0" goto :add

echo Not running as Administrator - requesting elevation now.
echo Please click "Yes" on the Windows prompt that appears.
powershell -NoProfile -Command "Start-Process -FilePath '%~f0' -Verb RunAs"
exit /b

:add
echo Adding firewall rule: %RULE% (TCP %PORT% in, from %SUBNETS%)
netsh advfirewall firewall delete rule name="%RULE%" >nul 2>&1
netsh advfirewall firewall add rule name="%RULE%" dir=in action=allow protocol=TCP localport=%PORT% remoteip=%SUBNETS% profile=any
set "ADD_RC=%errorlevel%"

netsh advfirewall firewall show rule name="%RULE%" | findstr /C:"Rule Name" >nul 2>&1
set "VERIFY_RC=%errorlevel%"

set "STATUS=FAILED add_rc=%ADD_RC% verify_rc=%VERIFY_RC%"
if "%ADD_RC%"=="0" (
  if "%VERIFY_RC%"=="0" set "STATUS=ADDED_OK port=%PORT% subnets=%SUBNETS%"
)
echo %STATUS%> "%RESULT%"

echo.
echo Result written to: %RESULT%
echo.
echo Realtime server health (from this PC):
powershell -NoProfile -Command "try { (Invoke-RestMethod http://127.0.0.1:%PORT%/health -TimeoutSec 4) | ConvertTo-Json -Compress } catch { 'server-not-running (start: node tool\realtime-server\server.js --api-base http://127.0.0.1/Jamiatussunnah_apps)' }"
echo.
if not "%STATUS:~0,3%"=="ADD" (
  echo [X] Rule was NOT added. Re-run and accept the UAC prompt.
  goto :end
)
echo [OK] Rule added. On both phones open Messages and pull down to refresh -
echo      the badge should change from "slow" to realtime, then try a call.

:end
echo.
pause
