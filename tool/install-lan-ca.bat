@echo off
REM tool\install-lan-ca.bat
REM Makes this PC trust the madrasa LAN certificate, so the admin browser call
REM panel (admin\call.php) can open over https://<LAN-IP>/... without a security
REM warning. Only the PUBLIC CA certificate is installed - never a key, and
REM nothing on the phones or other websites changes.
REM
REM   double-click -> UAC prompt -> click "Yes" -> done
REM   undo later  : powershell -NoProfile -ExecutionPolicy Bypass -File tool\install-lan-ca.ps1 -Uninstall
REM   check status : the same file with -Verify
REM
REM ASCII-only on purpose (Bengali inside .bat/.ps1 broke a build script here,
REM commit 7a3a92f). The Bengali notes live in SETUP-XAMPP.md.

setlocal enabledelayedexpansion
set "PS1=%~dp0install-lan-ca.ps1"
set "RESULT=%~dp0.ca-result.txt"

net session >nul 2>&1
if "%errorlevel%"=="0" goto :run

echo Not running as Administrator - requesting elevation now.
echo Please click "Yes" on the Windows prompt that appears.
powershell -NoProfile -Command "Start-Process -FilePath '%~f0' -Verb RunAs"
exit /b

:run
if not exist "%PS1%" (
  echo FAILED: %PS1% not found.
  echo MISSING_PS1 > "%RESULT%"
  goto :end
)

powershell -NoProfile -ExecutionPolicy Bypass -File "%PS1%" 2>&1
set "RC=%errorlevel%"
if "%RC%"=="0" (
  echo TRUSTED > "%RESULT%"
  echo.
  echo OK - this PC now trusts the LAN CA.
) else (
  echo FAILED rc=%RC% > "%RESULT%"
  echo.
  echo Not installed. If the CA file itself is missing, run tool\enable-wss.bat first.
)

:end
echo (Result also written to %RESULT%)
pause
endlocal
