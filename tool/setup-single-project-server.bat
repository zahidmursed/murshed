@echo off
chcp 65001 >nul
title Jamiatussunnah Apps - Exclusive Server Setup

:: Admin Check and Elevation
net session >nul 2>&1
if %errorLevel% neq 0 (
    echo [!] এডমিনিস্ট্রেটর পারমিশন প্রয়োজন। UAC প্রম্পটে 'Yes' চাপুন...
    powershell -NoProfile -Command "Start-Process powershell -Verb RunAs -ArgumentList '-NoProfile -ExecutionPolicy Bypass -File \"\"%~dp0setup-single-project-server.ps1\"\"'"
    exit /b
)

powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0setup-single-project-server.ps1"
pause
