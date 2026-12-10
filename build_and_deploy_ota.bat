@echo off
REM build_and_deploy_ota.bat - One-click release builder & OTA zip packager
setlocal
cd /d "%~dp0"
call "%~dp0release_ota.bat" %*
endlocal & exit /b %ERRORLEVEL%
