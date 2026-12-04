@echo off
setlocal
cd /d "%~dp0"

rem Usage 1: drag an English .txt file onto this .bat
rem Usage 2: double-click, then paste a .txt file or folder path and press Enter
set "TARGET=%~1"
if "%TARGET%"=="" (
  echo Drag an English .txt file here, or paste a path and press Enter:
  set /p TARGET=
)
if "%TARGET%"=="" (
  echo Nothing entered, exit.
  pause
  exit /b 1
)

where pwsh >nul 2>nul
if not errorlevel 1 (
  set "PS=pwsh"
) else (
  set "PS=powershell"
)
%PS% -NoProfile -ExecutionPolicy Bypass -File "%~dp0text2media.ps1" -Path "%TARGET%" -Force
set "RC=%ERRORLEVEL%"

echo.
if "%RC%"=="0" (
  echo Done. Files are in the materials generated folder of this project.
) else (
  echo Failed, exit code %RC%. See messages above.
)
pause
exit /b %RC%
