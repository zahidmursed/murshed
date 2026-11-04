@echo off
REM build_trial_universal_apk.bat - trial + universal (one file, all phones)
REM Engine: tool\build-apk.ps1 -Trial -TrialDays N -Universal
REM NOTE: the old copy list of this script refreshed updates\-latest.apk only,
REM which is what produced the 2026-11-03 split-brain (trial under the plain
REM name, ABI files still on the previous build). The engine now promotes every
REM variant and stamps provenance, and gate B15/B16 verify it.
setlocal EnableDelayedExpansion
cd /d "%~dp0"

set "DAYS=%TRIAL_DAYS%"
if "%~1"=="" (
  set /p DAYS=Trial days - 30 or 60, default 30: 
) else (
  set "DAYS=%~1"
)
if "%DAYS%"=="" set "DAYS=30"
if not "%DAYS%"=="30" if not "%DAYS%"=="60" (
  echo ERROR: trial days must be 30 or 60 - got "%DAYS%"
  exit /b 1
)

powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0tool\build-apk.ps1" -Trial -TrialDays %DAYS% -Universal %2 %3 %4 %5
set RC=%ERRORLEVEL%
echo.
if not "%RC%"=="0" (
  echo TRIAL UNIVERSAL BUILD FAILED - exit code %RC%.
) else (
  echo Verify: php tool\apk-abi-check.php
)
if not defined NO_PAUSE pause
endlocal & exit /b %RC%
