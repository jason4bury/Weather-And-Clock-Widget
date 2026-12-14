@echo off
rem Weather and Clock Widget - double-click to start it.
rem Each time, this makes (or refreshes) the Weather and Clock Widget shortcut in this folder and in the Start menu,
rem then starts Weather and Clock Widget from it. After the first run you can use the shortcut, the Start menu or
rem a pinned taskbar button instead: they start Weather and Clock Widget without a console window.
rem The execution-policy bypass applies to Weather and Clock Widget's own run only; no Windows settings are changed.
rem If Weather and Clock Widget doesn't open, run   "Weather and Clock Widget.cmd" debug   to start it in this window and see any errors.
setlocal
set "PS=%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe"
if /i "%~1"=="debug" (
    "%PS%" -NoProfile -ExecutionPolicy Bypass -STA -File "%~dp0Weather-And-Clock-Widget.ps1"
    pause
    exit /b
)
"%PS%" -NoProfile -ExecutionPolicy Bypass -File "%~dp0New-WeatherAndClockWidgetShortcut.ps1" -Launch
if errorlevel 1 pause
