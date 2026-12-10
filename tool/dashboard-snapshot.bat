@echo off
REM Dashboard daily snapshot — Task Scheduler-এ দিনে একবার চালান
php "%~dp0dashboard-snapshot.php" >> "%~dp0.dashboard-snapshot.log" 2>&1
