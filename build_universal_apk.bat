@echo off
chcp 65001 >nul 2>nul
setlocal
title Jamiatussunnah Apps - Universal APK Builder
cd /d "%~dp0"
set RC=0

echo.
echo ===============================================
echo   Jamiatussunnah Apps - Universal Release APK তৈরি
echo   এক ফাইলই সব ABI-র ফোনে চলে
echo ===============================================
echo.

set BUILD_NUMBER=
echo [1/6] pubspec.yaml থেকে build number স্বয়ংক্রিয়ভাবে বাড়ানো হচ্ছে...
for /f "usebackq delims=" %%N in (`powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0increment_build_number.ps1"`) do set BUILD_NUMBER=%%N
if "%BUILD_NUMBER%"=="" (
  echo ERROR: build number পাওয়া যায়নি। pubspec.yaml-এ 'version: x.y.z+N' আছে কি না দেখুন।
  goto :failed
)
echo        ব্যবহৃত build number: %BUILD_NUMBER%
REM version-name বিল্ডের আগেই পড়া (increment-এর পরে) - না দিলে Flutter নিজের
REM নিয়মে versionCode বানায় (যেমন 2052), যা ps1-এর 52-এর সঙ্গে মেলে না।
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

echo [4/6] Universal Release APK তৈরি হচ্ছে, সব ABI এক ফাইলে...
call flutter build apk --release --build-number=%BUILD_NUMBER% --build-name=%APP_VERSION%
if errorlevel 1 goto :failed

set APK=build\app\outputs\flutter-apk\app-release.apk
if not exist "%APK%" (
  echo ERROR: app-release.apk পাওয়া যায়নি। উপরের build log দেখুন।
  goto :failed
)
for /f "tokens=2 delims=+ " %%V in ('findstr /b version: pubspec.yaml') do set APP_VERSION=%%V
if "%APP_VERSION%"=="" set APP_VERSION=unknown
echo [5/6] নাম দিয়ে কপি ও সার্ভার-আপডেট...
set OUTPUT_FILE=build\app\outputs\flutter-apk\jamiatussunnah-apps-v%APP_VERSION%-universal.apk
call :copy_apk "%APK%" "%OUTPUT_FILE%" || goto :failed
if not exist "updates" mkdir "updates"
if not exist "server\updates" mkdir "server\updates"
call :copy_apk "%APK%" "updates\jamiatussunnah-apps-latest.apk" || goto :failed
call :copy_apk "%APK%" "server\updates\jamiatussunnah-apps-latest.apk" || goto :failed
REM পুরনো split ভ্যারিয়েন্ট মুছে দেওয়া হয় — নাহলে ABI হেডার পাঠানো ফোন *পুরোনো* split
REM ফাইল পেত (universal বিল্ডের পর সেগুলো অবৈধ, আর সাইজও বড়)।
del /Q "updates\jamiatussunnah-apps-latest-arm64-v8a.apk" >nul 2>nul
del /Q "updates\jamiatussunnah-apps-latest-armeabi-v7a.apk" >nul 2>nul
del /Q "server\updates\jamiatussunnah-apps-latest-arm64-v8a.apk" >nul 2>nul
del /Q "server\updates\jamiatussunnah-apps-latest-armeabi-v7a.apk" >nul 2>nul
if exist "updates\.apk_hash.json" del "updates\.apk_hash.json" >nul 2>nul
if exist "server\updates\.apk_hash.json" del "server\updates\.apk_hash.json" >nul 2>nul

echo [6/6] সম্পন্ন।
echo.
for %%F in ("%OUTPUT_FILE%") do echo   APK: %%F  -  %%~zF bytes
echo   সার্ভার: updates\jamiatussunnah-apps-latest.apk
echo   সার্ভার: server\updates\jamiatussunnah-apps-latest.apk
echo.
echo   এই এক ফাইলই ৩২-বিট ও ৬৪-বিট সব Android ফোনে ইনস্টল হবে।
echo   ফাইলটি বড় হয় - flutter_webrtc যোগ হওয়ার পর universal ~৯৯ MB,
echo   শুধু arm64 দরকার হলে build_release_apk.bat ব্যবহার করুন ~৩৫-৪০ MB।
echo   আগের APK-এর চেয়ে বড় build number না হলে আপডেট ইনস্টল হবে না।
goto :end

:failed
echo.
echo APK তৈরি হয়নি। উপরের error message দেখে সমস্যাটি সমাধান করে আবার চালান।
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
