@echo off
REM release_ota.bat - One-click release builder & OTA zip packager
REM
REM Runs:
REM   1. tool\build-apk.ps1 -VersionBump patch (or passed args)
REM   2. php tool\apk-abi-check.php (B1-B16 gates)
REM   3. php tool\deploy\build-updates-zip.php (updates/ + api/version.php)
REM
REM Usage:
REM   Double click               -> Bump patch (e.g. 2.1.4 -> 2.1.5), build APKs, verify, package OTA
REM   release_ota.bat -NoBump    -> Keep version, rebuild APKs, verify, package OTA
REM   release_ota.bat -SkipClean -> Quick rebuild without flutter clean
REM
setlocal
cd /d "%~dp0"

powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0tool\release-ota.ps1" %*
set RC=%ERRORLEVEL%

if not defined NO_PAUSE pause
endlocal & exit /b %RC%
