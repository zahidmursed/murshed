@echo off
REM build_release_apk.bat - thin ASCII launcher for tool\build-apk.ps1
REM
REM Why thin and ASCII-only (measured 2026-11-03): a .bat containing Bengali text
REM plus "chcp 65001" makes cmd lose its read offset on some consoles. There the
REM build itself succeeded, but the ":copy_apk" label routine never ran -
REM updates\-latest.apk got the new APK while the per-ABI files stayed OLD, so
REM phones kept being served the previous build (gate B15 caught exactly that).
REM
REM All real work now lives in ONE place - tool\build-apk.ps1 (UTF-8 BOM safe):
REM   pubspec build-number bump, flutter clean/pub get, split-per-abi release
REM   build, promotion into updates\ + server\updates\ (latest + arm64-v8a +
REM   armeabi-v7a + x86_64), SHA256 check of every copy, .apk_hash.json cleanup,
REM   and .apk_provenance.json (read by gate B16).
REM
REM Double-click = release build (build number +1). Arguments pass through:
REM   build_release_apk.bat -NoBump                 keep the current build number
REM   build_release_apk.bat -NoBump -CopyOnly       promote existing APK (recovery)
REM   build_release_apk.bat -VersionBump patch      also bump version-name
REM Set NO_PAUSE=1 (or pass any argument) to skip the final pause (agent runs).
setlocal
cd /d "%~dp0"

powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0tool\build-apk.ps1" %*
set RC=%ERRORLEVEL%
echo.
if not "%RC%"=="0" (
  echo BUILD OR PROMOTION FAILED - exit code %RC%. Read the lines above.
) else (
  echo Verify the OTA state:  php tool\apk-abi-check.php   ^(B1-B16 must be green^)
)
if not defined NO_PAUSE if "%~1"=="" pause
endlocal & exit /b %RC%
