@echo off
chcp 65001 >nul
title Echo Loop - Data Backup / Restore
pushd "%~dp0"
set "APP_DIR=%CD%"
popd

where pwsh >nul 2>nul
if not errorlevel 1 (
  set "PS=pwsh"
) else (
  set "PS=powershell"
)

:menu
cls
echo ============================================
echo    Echo Loop  -  Data Backup / Restore
echo ============================================
echo.
echo   1. Backup now      (zip into .\数据备份)
echo   2. List backups
echo   3. Restore latest
echo   4. Restore by number
echo   5. Open backup folder
echo   6. Sync now to D:\EchoLoopDataBackup  ^(data mother copy^)
echo   0. Exit
echo.
set "CH="
set /p CH=Choose [1-5,0]:
if "%CH%"=="1" goto b1
if "%CH%"=="2" goto b2
if "%CH%"=="3" goto b3
if "%CH%"=="4" goto b4
if "%CH%"=="5" goto b5
if "%CH%"=="6" goto b6
if "%CH%"=="0" exit /b 0
goto menu

:b1
%PS% -NoProfile -ExecutionPolicy Bypass -File "%APP_DIR%\本地适配\备份恢复.ps1" -Mode Backup
pause
goto menu

:b2
%PS% -NoProfile -ExecutionPolicy Bypass -File "%APP_DIR%\本地适配\备份恢复.ps1" -Mode List
pause
goto menu

:b3
%PS% -NoProfile -ExecutionPolicy Bypass -File "%APP_DIR%\本地适配\备份恢复.ps1" -Mode Restore
pause
goto menu

:b4
%PS% -NoProfile -ExecutionPolicy Bypass -File "%APP_DIR%\本地适配\备份恢复.ps1" -Mode List
echo.
set "IDX="
set /p IDX=Which number to restore:
if "%IDX%"=="" goto menu
%PS% -NoProfile -ExecutionPolicy Bypass -File "%APP_DIR%\本地适配\备份恢复.ps1" -Mode Restore -Index %IDX%
pause
goto menu

:b6
%PS% -NoProfile -ExecutionPolicy Bypass -File "%APP_DIR%\本地适配\数据同步.ps1"
pause
goto menu

:b5
if not exist "%APP_DIR%\数据备份" mkdir "%APP_DIR%\数据备份"
start "" "%APP_DIR%\数据备份"
goto menu
