@echo off
chcp 65001 >nul
title Echo Loop Updater
pushd "%~dp0"
set "APP_DIR=%CD%"
popd

echo ============================================
echo   Echo Loop  -  One-Click Update
echo   pull latest code ^> rebuild ^> launch
echo ============================================
echo.

where pwsh >nul 2>nul
if not errorlevel 1 (
  pwsh -NoProfile -ExecutionPolicy Bypass -File "%APP_DIR%\本地适配\自动更新.ps1" %*
  goto done
)
powershell -NoProfile -ExecutionPolicy Bypass -File "%APP_DIR%\本地适配\自动更新.ps1" %*
goto done

:done
set "RC=%ERRORLEVEL%"
echo.
echo Logs: "%APP_DIR%\update_logs"
pause
exit /b %RC%
