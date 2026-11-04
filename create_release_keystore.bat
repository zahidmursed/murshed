@echo off
REM create_release_keystore.bat - first-run release keystore (ASCII only, CRLF)
REM
REM Why ASCII: Bengali inside a .bat that runs "chcp 65001" is fragile - cmd can
REM lose its read offset and silently skip label routines (measured 2026-11-03:
REM build_release_apk.bat built fine but ":copy_apk" never ran, so updates/
REM kept old ABI files and phones were served a stale build - gate B15 caught it).
REM This file also used to be LF-only, which breaks "goto :end" on Windows.
setlocal
cd /d "%~dp0"
title Jamiatussunnah Apps - Release Keystore Setup

if exist "android\key.properties" (
  echo ERROR: android\key.properties already exists - the current keystore stays.
  echo Building with a NEW keystore would make old APKs uninstallable as updates.
  echo To deliberately rotate the key, use rotate_release_keystore.bat instead.
  goto :end
)

where keytool >/dev/null 2>/dev/null
if errorlevel 1 (
  echo ERROR: Java keytool not found. Put the Flutter/Android Studio JDK bin on PATH.
  goto :end
)

echo.
echo This keystore is the identity of every future APK update.
echo Back up the keystore AND the password somewhere safe - if lost, existing
echo installs cannot be updated in place.
echo.
set /p KEY_ALIAS="Key alias (default upload): "
if "%KEY_ALIAS%"=="" set KEY_ALIAS=upload
set /p STORE_PASSWORD="Keystore password: "
if "%STORE_PASSWORD%"=="" (
  echo ERROR: password must not be empty.
  goto :end
)
set /p KEY_PASSWORD="Key password (default: same as store password): "
if "%KEY_PASSWORD%"=="" set KEY_PASSWORD=%STORE_PASSWORD%

echo.
echo Creating keystore...
if not exist "android\key" mkdir "android\key"
keytool -genkeypair -v -keystore "android\key\upload-keystore.jks" -alias "%KEY_ALIAS%" -keyalg RSA -keysize 2048 -validity 10000 -storepass "%STORE_PASSWORD%" -keypass "%KEY_PASSWORD%" -dname "CN=Jamiatussunnah Apps, OU=DakhilaCamera, O=Madrasa, L=Dhaka, ST=Dhaka, C=BD"
if errorlevel 1 (
  echo ERROR: keystore was not created.
  goto :end
)

(
  echo storePassword=%STORE_PASSWORD%
  echo keyPassword=%KEY_PASSWORD%
  echo keyAlias=%KEY_ALIAS%
  echo storeFile=../key/upload-keystore.jks
) > "android\key.properties"

REM Verify both files really exist and are non-empty - otherwise "OK" would lie
if not exist "android\key\upload-keystore.jks" (
  echo ERROR: android\key\upload-keystore.jks missing after keytool.
  goto :end
)
if not exist "android\key.properties" (
  echo ERROR: android\key.properties missing - password file was not written.
  goto :end
)
for %%F in ("android\key.properties") do if %%~zF LSS 20 (
  echo ERROR: android\key.properties looks empty - got %%~zF bytes.
  goto :end
)

echo.
echo OK. Files created:
echo   android\key\upload-keystore.jks
echo   android\key.properties      (gitignored - never commit, never share)
echo Certificate fingerprint (keep it to recognise this key later):
keytool -list -v -keystore "android\key\upload-keystore.jks" -storepass "%STORE_PASSWORD%" | findstr /i "SHA256 SHA1"

:end
echo.
pause
endlocal
