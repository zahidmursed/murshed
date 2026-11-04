@echo off
REM build_universal_apk.bat - thin ASCII launcher (universal = one APK, all ABIs)
REM Same reason as build_release_apk.bat: no Bengali inside a .bat that runs
REM "chcp 65001" - cmd can lose its read offset and skip the copy routines.
REM Engine: tool\build-apk.ps1 -Universal (bump, build, promote, sha256 verify,
REM provenance). A universal build also REMOVES stale per-ABI files, because the
REM server would otherwise hand phones an older variant (gate B15).
setlocal
cd /d "%~dp0"

powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0tool\build-apk.ps1" -Universal %*
set RC=%ERRORLEVEL%
echo.
if not "%RC%"=="0" (
  echo BUILD OR PROMOTION FAILED - exit code %RC%. Read the lines above.
) else (
  echo Verify the OTA state:  php tool\apk-abi-check.php
)
if not defined NO_PAUSE if "%~2"=="" pause
endlocal & exit /b %RC%
