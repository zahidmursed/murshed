@echo off
REM tool\enable-proxy-timeout.bat
REM Makes Apache release a DEAD wss:// tunnel quickly (roadmap risk R-9).
REM
REM Measured on this PC: a phone whose link dies was still counted as an open
REM socket by the realtime server for more than 150 seconds, because there is no
REM ProxyTimeout directive and Apache falls back to its default Timeout 300s.
REM While that happens the online-dot lies and an incoming call ring can be
REM written into that dead pipe without the caller learning anything.
REM
REM This adds  ProxyTimeout 20  next to the /Jamiatussunnah_apps/ws/ ProxyPass in
REM D:\xampp\apache\conf\extra\httpd-ssl.conf, then:
REM   - backs the file up (tool\.proxy-timeout-backups\...)
REM   - runs "httpd.exe -t"; if syntax fails the backup is restored and Apache is
REM     NOT restarted, so the other madrasa sites can never be left broken
REM   - restarts Apache only when the syntax check passed
REM Healthy tunnels are safe: the Node server pings every 5 seconds and phones/
REM Chrome answer automatically, so 20s of silence means the link really is dead.
REM
REM   double-click -> UAC -> click "Yes"
REM   undo         : powershell -NoProfile -ExecutionPolicy Bypass -File tool\enable-proxy-timeout.ps1 -Undo
REM   plan only    : the same file with -DryRun
REM
REM ASCII-only on purpose (Bengali in .bat/.ps1 broke a build, commit 7a3a92f).

setlocal enabledelayedexpansion
set "PS1=%~dp0enable-proxy-timeout.ps1"

net session >nul 2>&1
if "%errorlevel%"=="0" goto :run

echo Not running as Administrator - requesting elevation now.
echo Please click "Yes" on the Windows prompt that appears.
powershell -NoProfile -Command "Start-Process -FilePath '%~f0' -Verb RunAs"
exit /b

:run
if not exist "%PS1%" (
  echo FAILED: %PS1% not found.
  goto :end
)

echo Showing the plan first (nothing is written)...
powershell -NoProfile -ExecutionPolicy Bypass -File "%PS1%" -DryRun
echo.
choice /C YN /M "Apply it now (backup, edit, httpd -t, Apache restart)"
if errorlevel 2 (
  echo Cancelled - config untouched.
  goto :end
)

powershell -NoProfile -ExecutionPolicy Bypass -File "%PS1%" 2>&1
set "RC=%errorlevel%"
if not "%RC%"=="0" (
  echo.
  echo It did not complete. If httpd -t rejected the change, the backup was
  echo restored automatically; restart Apache from the XAMPP panel if needed.
)

:end
echo.
echo Then verify with:  node tool\realtime-check.js
pause
endlocal
