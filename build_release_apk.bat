@echo off
setlocal
title Dakhila Camera - Release APK Builder

echo.
echo ===============================================
echo   Dakhila Camera - নতুন Release APK তৈরি
echo ===============================================
echo.

set BUILD_NUMBER=
echo [1/4] pubspec.yaml থেকে build number স্বয়ংক্রিয়ভাবে বাড়ানো হচ্ছে...
for /f "usebackq delims=" %%N in (`powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0increment_build_number.ps1"`) do set BUILD_NUMBER=%%N
if "%BUILD_NUMBER%"=="" (
  echo ERROR: build number পাওয়া যায়নি। pubspec.yaml-এ 'version: x.y.z+N' আছে কিনা দেখুন।
  goto :failed
)
echo ব্যবহৃত build number: %BUILD_NUMBER%
if not exist "android\key.properties" (
  echo ERROR: Release keystore পাওয়া যায়নি। আগে create_release_keystore.bat চালান।
  goto :failed
)

where flutter >nul 2>nul
if errorlevel 1 (
  echo ERROR: Flutter পাওয়া যায়নি। Flutter SDK-এর bin ফোল্ডার PATH-এ যোগ করুন।
  goto :failed
)

echo [2/4] পুরনো build files পরিষ্কার করা হচ্ছে...
call flutter clean
if errorlevel 1 goto :failed

echo.
echo [3/4] Dependencies আপডেট করা হচ্ছে...
call flutter pub get
if errorlevel 1 goto :failed

echo.
echo [4/4] Release APK তৈরি করা হচ্ছে...
call flutter build apk --release --split-per-abi --build-number=%BUILD_NUMBER%
if errorlevel 1 goto :failed

echo.
echo [5/5] সার্ভার আপডেটের জন্য APK কপি করা হচ্ছে...
if not exist "updates" mkdir "updates"
if not exist "server\updates" mkdir "server\updates"

copy /Y "build\app\outputs\flutter-apk\app-arm64-v8a-release.apk" "updates\dakhila-camera-latest.apk" >nul
copy /Y "build\app\outputs\flutter-apk\app-arm64-v8a-release.apk" "server\updates\dakhila-camera-latest.apk" >nul
if exist "updates\.apk_hash.json" del "updates\.apk_hash.json" >nul 2>nul
if exist "server\updates\.apk_hash.json" del "server\updates\.apk_hash.json" >nul 2>nul
echo সার্ভারের updates\ ফোল্ডারে dakhila-camera-latest.apk আপডেট সম্পন্ন!

echo.
echo সফলভাবে নতুন APK তৈরি ও সার্ভারে আপডেট হয়েছে:
echo build\app\outputs\flutter-apk\app-armeabi-v7a-release.apk  ^(বেশিরভাগ 32-bit ফোন^)
echo build\app\outputs\flutter-apk\app-arm64-v8a-release.apk    ^(বেশিরভাগ নতুন ফোন^)
echo build\app\outputs\flutter-apk\app-x86_64-release.apk       ^(emulator^)
echo.
echo সার্ভার আপডেট পাথ:
echo updates\dakhila-camera-latest.apk
echo server\updates\dakhila-camera-latest.apk
echo.
echo এখন মোবাইল থেকে সেটিংস ^> সার্ভার সিঙ্ক ^> অ্যাপস আপডেট দিলে সরাসরি আপডেট হবে!
goto :end

:failed
echo.
echo APK তৈরি হয়নি। উপরের error message দেখে সমস্যাটি সমাধান করে আবার চালান।

:end
echo.
pause
endlocal
