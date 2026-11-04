@echo off
REM build_trial_apk.bat - thin ASCII launcher (trial build, split per ABI)
REM TRIAL_DAYS comes from the environment, the prompt, or a passed argument;
REM the engine (tool\build-apk.ps1) writes .apk_provenance.json with
REM trial_days>0, and gate B16 refuses such a build as plain "latest.apk".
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

powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0tool\build-apk.ps1" -Trial -TrialDays %DAYS% %2 %3 %4 %5
set RC=%ERRORLEVEL%
echo.
if not "%RC%"=="0" (
  echo TRIAL BUILD FAILED - exit code %RC%.
) else (
  echo Trial %DAYS%-day APK promoted. Verify: php tool\apk-abi-check.php  ^(B16 shows trial_days=%DAYS%^)
)
if not defined NO_PAUSE pause
endlocal & exit /b %RC%
