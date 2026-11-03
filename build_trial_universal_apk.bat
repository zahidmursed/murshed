@echo off
chcp 65001 >nul 2>nul
setlocal
title Jamiatussunnah Apps - Universal Trial APK Builder
cd /d "%~dp0"
set RC=0

echo.
echo ===================================================
echo   Jamiatussunnah Apps - Universal Trial APK তৈরি
echo   এক ফাইলেই সব ABI, সময়সীমাসহ
echo ===================================================
echo.
set TRIAL_DAYS=
set /p TRIAL_DAYS="ট্রায়ালের দিন লিখুন (30 বা 60, default 30): "
if "%TRIAL_DAYS%"=="" set TRIAL_DAYS=30
if not "%TRIAL_DAYS%"=="30" if not "%TRIAL_DAYS%"=="60" (
  echo ERROR: শুধু 30 অথবা 60 দিন দেওয়া যাবে।
  goto :failed
)

set BUILD_NUMBER=
echo [1/6] pubspec.yaml থেকে build number স্বয়ংক্রিয়ভাবে বাড়ানো হচ্ছে...
for /f "usebackq delims=" %%N in (`powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0increment_build_number.ps1"`) do set BUILD_NUMBER=%%N
if "%BUILD_NUMBER%"=="" (
  echo ERROR: build number পাওয়া যায়নি। pubspec.yaml-এ 'version: x.y.z+N' আছে কি না দেখুন।
  goto :failed
)
echo        ব্যবহৃত build number: %BUILD_NUMBER%
REM version-name বিল্ডের আগেই পড়া (versionCode মিল রাখতে)
for /f "tokens=2 delims=+ " %%V in ('findstr /b version: pubspec.yaml') do set APP_VERSION=%%V
if "%APP_VERSION%"=="" (
  echo ERROR: pubspec.yaml থেকে version-name পাওয়া যায়নি।
  goto :failed
)
echo        version-name: %APP_VERSION%

if not exist "android\key.properties" (
  echo ERROR: Release keystore পাওয়া যায়নি। আগে create_release_keystore.bat চালান।
  goto :failed
)

where flutter >nul 2>nul
if errorlevel 1 (
  echo ERROR: Flutter পাওয়া যায়নি। Flutter SDK-এর bin ফোল্ডার PATH-এ যোগ করুন।
  goto :failed
)

echo [2/6] পুরনো build files পরিষ্কার করা হচ্ছে...
call flutter clean
if errorlevel 1 goto :failed

echo [3/6] Dependencies নেওয়া হচ্ছে...
call flutter pub get
if errorlevel 1 goto :failed

echo [4/6] %TRIAL_DAYS% দিনের Universal Trial APK তৈরি হচ্ছে...
call flutter build apk --release --build-number=%BUILD_NUMBER% --build-name=%APP_VERSION% --dart-define=TRIAL_DAYS=%TRIAL_DAYS%
if errorlevel 1 goto :failed

set APK=build\app\outputs\flutter-apk\app-release.apk
if not exist "%APK%" (
  echo ERROR: app-release.apk পাওয়া যায়নি। উপরের build log দেখুন।
  goto :failed
)
for /f "tokens=2 delims=+ " %%V in ('findstr /b version: pubspec.yaml') do set APP_VERSION=%%V
if "%APP_VERSION%"=="" set APP_VERSION=unknown

echo [5/6] নাম দিয়ে কপি ও সার্ভার-আপডেট...
set OUTPUT_FILE=build\app\outputs\flutter-apk\jamiatussunnah-apps-trial-%TRIAL_DAYS%-days-v%APP_VERSION%-universal.apk
call :copy_apk "%APK%" "%OUTPUT_FILE%" || goto :failed
if not exist "updates" mkdir "updates"
if not exist "server\updates" mkdir "server\updates"
call :copy_apk "%APK%" "updates\jamiatussunnah-apps-latest.apk" || goto :failed
call :copy_apk "%APK%" "server\updates\jamiatussunnah-apps-latest.apk" || goto :failed
if exist "updates\.apk_hash.json" del "updates\.apk_hash.json" >nul 2>nul
if exist "server\updates\.apk_hash.json" del "server\updates\.apk_hash.json" >nul 2>nul

echo [6/6] সম্পন্ন - %TRIAL_DAYS% দিনের Universal Trial APK সার্ভারে latest হিসেবে বসানো।
echo.
for %%F in ("%OUTPUT_FILE%") do echo   APK: %%F  -  %%~zF bytes
echo   সার্ভার: updates\jamiatussunnah-apps-latest.apk
echo   সার্ভার: server\updates\jamiatussunnah-apps-latest.apk
echo.
echo   এই এক ফাইলই ৩২-বিট ও ৬৪-বিট সব Android ফোনে ইনস্টল হবে।
echo   ট্রায়াল প্রথমবার অ্যাপ চালু হওয়ার দিন থেকে গণনা শুরু হয়।
goto :end

:failed
echo.
echo Trial APK তৈরি হয়নি। উপরের error message দেখে আবার চালান।
set RC=1
goto :end

:copy_apk
if not exist %1 (
  echo ERROR: source পাওয়া যায়নি: %~1
  exit /b 1
)
copy /Y %1 %2 >nul
if errorlevel 1 (
  echo ERROR: কপি ব্যর্থ: %~1 -^> %~2
  exit /b 1
)
exit /b 0

:end
echo.
pause
endlocal & exit /b %RC%
