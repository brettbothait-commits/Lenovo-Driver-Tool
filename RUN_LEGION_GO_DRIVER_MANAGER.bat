@echo off
setlocal
title Legion Go Driver Manager

:: Check for Administrator privileges
set "PS_EXE=%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe"
"%PS_EXE%" -NoProfile -Command "if (-not ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) { exit 1 }"

if %errorlevel% neq 0 (
    if /i "%~1"=="elevated" exit /b 1
    echo Requesting Administrator privileges...
    set "SELF_BAT=%~f0"
    "%PS_EXE%" -NoProfile -Command "Start-Process -FilePath $env:SELF_BAT -ArgumentList elevated -Verb RunAs"
    exit /b
)

cd /d "%~dp0"

:: Do not remove Mark-of-the-Web recursively.

echo Launching Legion Go Driver Manager (Windows 11 GUI)...
"%PS_EXE%" -NoProfile -STA -File "%~dp0LegionGoDriverManager.ps1"
set "EXIT_CODE=%errorlevel%"
if %EXIT_CODE% neq 0 (
    echo.
    echo ========================================================
    echo  [ERROR] Application exited with error code %EXIT_CODE%.
    echo  Crash logs: %ProgramFiles%\LegionGoDriverManager-V13-Data\Logs
    echo ========================================================
    pause
)
endlocal
