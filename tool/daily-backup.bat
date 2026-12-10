@echo off
rem daily-backup.bat - Task Scheduler-এর জন্য মোড়ক (tool\daily-backup.php চালায়)
rem সময়সূচি উদাহরণ:
rem   schtasks /Create /TN "Jamiatussunnah-DailyBackup" /SC DAILY /ST 02:30 ^
rem     /TR "\"D:\xampp\htdocs\Jamiatussunnah_apps\tool\daily-backup.bat\""
setlocal
set "ROOT=%~dp0.."
set "PHP=php"
if exist "%ROOT%\..\..\php\php.exe" set "PHP=%ROOT%\..\..\php\php.exe"
if exist "C:\xampp\php\php.exe" set "PHP=C:\xampp\php\php.exe"
"%PHP%" "%ROOT%\tool\daily-backup.php" %*
exit /b %errorlevel%
