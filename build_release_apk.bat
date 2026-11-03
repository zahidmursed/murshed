@echo off
chcp 65001 >nul 2>nul
setlocal
title Jamiatussunnah Apps - Release APK Builder
cd /d "%~dp0"
set RC=0

echo.
echo ===============================================
echo   Jamiatussunnah Apps - নতুন Release APK তৈরি
echo   Split-per-ABI, keystore-sign, server-এ কপি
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
REM version-name বিল্ডের আগেই পড়া - না দিলে Flutter নিজের নিয়মে versionCode
REM বানায় (যেমন 2052), যা tool/build-apk.ps1-এর 52-এর সঙ্গে মেলে না।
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

echo [4/6] Release APK তৈরি হচ্ছে, split-per-abi...
call flutter build apk --release --split-per-abi --build-number=%BUILD_NUMBER% --build-name=%APP_VERSION%
if errorlevel 1 goto :failed

echo [5/6] আর্কাইভ যাচাই ও সার্ভার-আপডেট কপি...
set APK64=build\app\outputs\flutter-apk\app-arm64-v8a-release.apk
if not exist "%APK64%" (
  echo ERROR: arm64-v8a APK পাওয়া যায়নি। উপরের build log দেখুন।
  goto :failed
)
if not exist "updates" mkdir "updates"
if not exist "server\updates" mkdir "server\updates"
REM ABI-ভ্যারিয়েন্ট: সার্ভার ফোনের X-Device-Abi / ?abi= দেখে এই নামগুলোর মধ্য থেকেই বাছছে
REM  (`server/api/_apk_abi.php`)। latest.apk = arm64 — পুরনো অ্যাপও সেটিই পাবে।
set APK32=build\app\outputs\flutter-apk\app-armeabi-v7a-release.apk
call :copy_apk "%APK64%" "updates\jamiatussunnah-apps-latest.apk" || goto :failed
call :copy_apk "%APK64%" "server\updates\jamiatussunnah-apps-latest.apk" || goto :failed
call :copy_apk "%APK64%" "updates\jamiatussunnah-apps-latest-arm64-v8a.apk" || goto :failed
call :copy_apk "%APK64%" "server\updates\jamiatussunnah-apps-latest-arm64-v8a.apk" || goto :failed
if exist "%APK32%" (
  call :copy_apk "%APK32%" "updates\jamiatussunnah-apps-latest-armeabi-v7a.apk" || goto :failed
  call :copy_apk "%APK32%" "server\updates\jamiatussunnah-apps-latest-armeabi-v7a.apk" || goto :failed
)
if exist "updates\.apk_hash.json" del "updates\.apk_hash.json" >nul 2>nul
if exist "server\updates\.apk_hash.json" del "server\updates\.apk_hash.json" >nul 2>nul

echo [6/6] তৈরি ও আপডেট সম্পন্ন।
echo.
echo   তৈরি APK:
for %%F in ("build\app\outputs\flutter-apk\app-arm64-v8a-release.apk") do echo     arm64-v8a    %%~zF bytes   %%F
for %%F in ("build\app\outputs\flutter-apk\app-armeabi-v7a-release.apk") do echo     armeabi-v7a  %%~zF bytes   %%F
for %%F in ("build\app\outputs\flutter-apk\app-x86_64-release.apk") do echo     x86_64       %%~zF bytes   %%F
echo.
echo   সার্ভার আপডেট পাথ:
echo     updates\jamiatussunnah-apps-latest.apk
echo     server\updates\jamiatussunnah-apps-latest.apk
echo.
echo   সতর্কতা: latest-এ arm64 ভায়াটিটাই ওঠে। ৩২-বিট পুরোনো ফোন থাকলে
echo   build_universal_apk.bat চালান - সেটি এক ফাইলেই সব ফোনে বসে।
echo.
echo   মোবাইলে: সেটিংস ^> সার্ভার সিঙ্ক ^> অ্যাপস আপডেট
goto :end

:failed
echo.
echo APK তৈরি হয়নি। উপরের error message দেখে সমস্যাটি সমাধান করে আবার চালান।
set RC=1
goto :end

:copy_apk
REM %1 = source apk, %2 = destination. কপি ব্যর্থ হলে ভুল কোড ফেরত দেয়,
REM তাই পুরোনো APK নিয়ে "সফল" বার্তা দেখাবে না।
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
