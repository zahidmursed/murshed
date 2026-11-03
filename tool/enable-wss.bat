@echo off
REM tool\enable-wss.bat
REM
REM F1: turn on HTTPS + the WebSocket tunnel in XAMPP Apache, so phones can use
REM     wss://<LAN-IP>/Jamiatussunnah_apps/ws/  (instead of ws://<LAN-IP>:8090/).
REM
REM   wss :443 (Apache, TLS)  ->  ws 127.0.0.1:8090 (Node realtime server)
REM
REM How to use: double-click this file, click "Yes" once on the UAC prompt.
REM What it touches: apache\conf\httpd.conf (2 LoadModule lines),
REM apache\conf\extra\httpd-ssl.conf (cert + ServerName + ProxyPass), plus 3 new
REM certificate files inside apache\conf\ssl.crt and ssl.key. Both config files
REM are timestamp-backed up first, and if "httpd.exe -t" reports any error the
REM backups are restored and Apache is NOT restarted - your other madrasa sites
REM cannot be left broken by this script.
REM
REM Undo later (from an Administrator prompt):
REM   copy /Y D:\xampp\apache\conf\httpd.conf.bak-wss-<stamp>           D:\xampp\apache\conf\httpd.conf
REM   copy /Y D:\xampp\apache\conf\extra\httpd-ssl.conf.bak-wss-<stamp> D:\xampp\apache\conf\extra\httpd-ssl.conf
REM   net stop Apache2.4 && net start Apache2.4
REM
REM ASCII-only on purpose (Bengali text in .bat/.ps1 broke a build on this PC,
REM see commit 7a3a92f). CRLF line endings required for the goto labels.

setlocal
REM Reliable admin check: ask Windows about the elevation token
REM (net session can look successful for a non-elevated shell).
powershell -NoProfile -Command "exit ([int](-not ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)))"
if "%errorlevel%"=="0" goto :run

echo Not running as Administrator - requesting elevation now.
echo Please click "Yes" on the Windows prompt that appears.
echo (If no window appears, approve the UAC prompt - or run this file from an
echo  elevated command prompt: right-click Start > Terminal (Administrator))
powershell -NoProfile -Command "try { Start-Process -FilePath '%~f0' -Verb RunAs } catch { Write-Host ('ELEVATION FAILED: ' + $_.Exception.Message) }"
pause
exit /b

:run
echo ============================================================
echo   Enable HTTPS + wss tunnel for Jamiatussunnah_apps (F1)
echo ============================================================
echo.
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0enable-wss.ps1"
set "PS_RC=%errorlevel%"
echo.
if "%PS_RC%"=="0" (
  echo [OK] Script finished. Result log: tool\.wss-result.txt
  echo      Next, from a normal prompt, check the tunnel:
  echo        node tool\realtime-check.js
  echo      with  WS_URL=wss://127.0.0.1/Jamiatussunnah_apps/ws/
) else (
  echo [X] Exit code %PS_RC% - see tool\.wss-result.txt
  echo     4 = no write access to apache\conf = not elevated
  echo     If it says "SYNTAX CHECK FAILED": Apache was NOT restarted and your
  echo     sites are exactly as before; send tool\.wss-result.txt for review.
)
echo.
pause
endlocal
