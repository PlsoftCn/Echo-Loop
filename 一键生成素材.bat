@echo off
setlocal
cd /d "%~dp0"

rem One-click listening material builder.
rem Usage 1: drag a folder (or a json / doc file) onto this .bat
rem Usage 2: double-click, then paste a path and press Enter
rem Needs: Microsoft Word (for .doc/.docx), Python 3 + edge-tts (auto-installed),
rem        Internet access for TTS only. See the project doc for details.
rem
rem Exit codes: 0 done / 2 need source JSON / 4 names not confirmed / 1 failed

set "TARGET=%~1"
if "%TARGET%"=="" (
  echo Drag a folder here, or paste its path and press Enter:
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

"%PS%" -NoProfile -ExecutionPolicy Bypass -File "%~dp0scripts\gen_media.ps1" -Path "%TARGET%"
set "RC=%ERRORLEVEL%"

echo.
if "%RC%"=="0" goto :done
if "%RC%"=="2" goto :needjson
if "%RC%"=="4" goto :cancelled
echo Failed, exit code %RC%. See messages above.
goto :end

:needjson
echo Waiting for the source JSON in that folder. See the project doc, section 3.
goto :end

:cancelled
echo Stopped before generating anything. Fix the titles in the JSON, then run again.
goto :end

:done
echo Done. Materials are in the generated folder under the project; import it in the app.

:end
echo.
pause
exit /b %RC%
