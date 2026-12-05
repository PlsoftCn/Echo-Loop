@echo off
setlocal
cd /d "%~dp0"

rem Dialog version: each line may carry W: / M: / Q: speaker tags.
rem   W = female voice, M = male voice, Q = narrator question, no tag = narrator.
rem Usage 1: drag a .txt file onto this .bat
rem Usage 2: double-click, then paste a .txt file or folder path and press Enter
set "TARGET=%~1"
if "%TARGET%"=="" (
  echo Drag a text file here ^(lines like "7. M: ..." / "W: ..." / "Q: ..."^),
  echo or paste a file / folder path and press Enter:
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
%PS% -NoProfile -ExecutionPolicy Bypass -File "%~dp0text2media-dialog.ps1" -Path "%TARGET%" -Force
set "RC=%ERRORLEVEL%"

echo.
if "%RC%"=="0" (
  echo Done. Files are in the materials generated folder of this project.
) else (
  echo Failed, exit code %RC%. See messages above.
)
pause
exit /b %RC%
