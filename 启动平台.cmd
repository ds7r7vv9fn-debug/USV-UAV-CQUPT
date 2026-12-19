@echo off
setlocal
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0start-platform.ps1" %*
if errorlevel 1 (
  echo.
  echo Startup failed. Please keep this window open for diagnosis.
  pause
  exit /b 1
)
exit /b 0
