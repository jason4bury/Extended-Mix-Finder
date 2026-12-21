@echo off
rem Extended & 12-inch Mix Finder - double-click to start it.
rem Each time, this makes (or refreshes) the Extended & 12-inch Mix Finder shortcut in this folder and in the Start menu,
rem then starts Extended & 12-inch Mix Finder from it. After the first run you can use the shortcut, the Start menu or
rem a pinned taskbar button instead: they start Extended & 12-inch Mix Finder without a console window.
rem The execution-policy bypass applies to Extended & 12-inch Mix Finder's own run only; no Windows settings are changed.
rem If Extended & 12-inch Mix Finder doesn't open, run   "Extended & 12-inch Mix Finder.cmd" debug   to start it in this window and see any errors.
setlocal
set "PS=%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe"
if /i "%~1"=="debug" (
    "%PS%" -NoProfile -ExecutionPolicy Bypass -STA -File "%~dp0Extended-Mix-Finder.ps1"
    pause
    exit /b
)
"%PS%" -NoProfile -ExecutionPolicy Bypass -File "%~dp0New-ExtendedMixFinderShortcut.ps1" -Launch
if errorlevel 1 pause
