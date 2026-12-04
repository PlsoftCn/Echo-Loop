@echo off
setlocal
title Echo Loop - Data Backup / Restore
cd /d "%~dp0"
set "APP_DIR=%CD%"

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
echo   1. Backup now                 (zip, keep newest 20)
echo   2. List backups
echo   3. Restore latest
echo   4. Restore by number
echo   5. Open backup folder
echo   6. Sync mother copy now       (snapshot + history)
echo   7. Status overview            (size / counts / mother copy)
echo   8. Import materials into app  (materials folder to library)
echo   9. Clean old appdata.bak      (keep the newest 1)
echo   R. Restore from mother copy
echo   0. Exit
echo.
set "CH="
set /p CH=Choose [0-9,R]:
if "%CH%"=="0" exit /b 0
if "%CH%"=="" goto menu

if /i "%CH%"=="4" goto b4
%PS% -NoProfile -ExecutionPolicy Bypass -File "%APP_DIR%\backup.ps1" %CH%
echo.
pause
goto menu

:b4
%PS% -NoProfile -ExecutionPolicy Bypass -File "%APP_DIR%\backup.ps1" 2
echo.
set "IDX="
set /p IDX=Which number to restore (Enter = cancel):
if "%IDX%"=="" goto menu
%PS% -NoProfile -ExecutionPolicy Bypass -File "%APP_DIR%\backup.ps1" 4 %IDX%
echo.
echo Tip: menu 8 can re-import the materials folder after restoring.
pause
goto menu
