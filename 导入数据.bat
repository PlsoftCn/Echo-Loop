@echo off
chcp 65001 >nul
title Echo Loop - Import Data
pushd "%~dp0"
set "APP_DIR=%CD%"
popd

echo ============================================
echo   Echo Loop  -  Import Data
echo   copy old data into .\appdata
echo ============================================
echo.

set "ARGS="
if not "%~1"=="" set "ARGS=-Source "%~1""

where pwsh >nul 2>nul
if not errorlevel 1 (
  pwsh -NoProfile -ExecutionPolicy Bypass -File "%APP_DIR%\本地适配\导入数据.ps1" %ARGS%
  goto done
)
powershell -NoProfile -ExecutionPolicy Bypass -File "%APP_DIR%\本地适配\导入数据.ps1" %ARGS%

:done
set "RC=%ERRORLEVEL%"
echo.
if not "%RC%"=="0" echo Exit code %RC%
echo Tip: drag a data folder onto this .bat to import that folder.
pause
exit /b %RC%
