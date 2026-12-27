@echo off
setlocal DisableDelayedExpansion
title NNU EasyConnect + Clash Verge Rev - Setup
set "entry=%~dp0src\Run.ps1"
set "PSModulePath=%SystemRoot%\System32\WindowsPowerShell\v1.0\Modules"
set "shell=%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe"
if exist "%SystemRoot%\Sysnative\WindowsPowerShell\v1.0\powershell.exe" set "shell=%SystemRoot%\Sysnative\WindowsPowerShell\v1.0\powershell.exe"
pushd "%SystemRoot%\System32"
"%shell%" -NoLogo -NoProfile -ExecutionPolicy RemoteSigned -File "%entry%" -Mode OneClick
set "result=%errorlevel%"
popd
if not "%result%"=="0" echo See README.md for troubleshooting.
pause
exit /b %result%
