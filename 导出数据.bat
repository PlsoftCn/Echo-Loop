@echo off
chcp 65001 >nul
title Echo Loop - Export for migration
pushd "%~dp0"
set "APP_DIR=%CD%"
popd

where pwsh >nul 2>nul
if not errorlevel 1 ( set "PS=pwsh" ) else ( set "PS=powershell" )

echo ============================================
echo    Export Echo Loop  -^>  D:\EchoLoopDataBackup
echo ============================================
echo.
echo   Includes : source + .git, 我的补充, tools, appdata zip, backups
echo   Excludes : build\, .dart_tool\, appdata\
echo   .git is kept ON PURPOSE so the new PC can still 一键更新.
echo.
set "ASK="
set /p ASK=Also copy Flutter SDK (~3 GB)? (Y/N, default N):
set "EXTRA=-KeepGit"
if /i "%ASK%"=="Y" set "EXTRA=-KeepGit -WithFlutter"

echo.
%PS% -NoProfile -ExecutionPolicy Bypass -File "%APP_DIR%\本地适配\导出到U盘.ps1" %EXTRA%
echo.
echo Done. Target: D:\EchoLoopDataBackup
echo Copy that whole folder to the new PC, or run it straight from the USB drive.
echo.
pause
