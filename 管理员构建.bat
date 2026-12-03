@echo off
chcp 65001 >nul
title Echo Loop - Build as Administrator
pushd "%~dp0"
set "APP_DIR=%CD%"
popd

echo ============================================
echo    Rebuild as Administrator
echo    (fixes "failed to create a link" / errno 2)
echo ============================================
echo.
echo A UAC prompt will appear. Click "Yes".
echo.

powershell -NoProfile -ExecutionPolicy Bypass -Command ^
  "Start-Process -FilePath 'powershell.exe' -Verb RunAs -Wait -ArgumentList '-NoProfile','-ExecutionPolicy','Bypass','-NoExit','-File','%APP_DIR%\本地适配\提权构建.ps1'"

echo.
echo Done. Check the window that just opened for the result.
echo Build log: "%APP_DIR%\update_logs\build_elevated.log"
echo.
pause
