@echo off
chcp 65001 >nul
title Echo Loop 一键更新
pushd "%~dp0"
set "APP_DIR=%CD%"
popd

echo ============================================
echo   Echo Loop 一键更新
echo   拉取最新源码 -^> 重新编译 -^> 启动
echo ============================================
echo.

rem 优先用 PowerShell 7（pwsh）；没有就用系统自带的 Windows PowerShell
where pwsh >nul 2>nul
if not errorlevel 1 (
  pwsh -NoProfile -ExecutionPolicy Bypass -File "%APP_DIR%\本地适配\自动更新.ps1" %*
) else (
  powershell -NoProfile -ExecutionPolicy Bypass -File "%APP_DIR%\本地适配\自动更新.ps1" %*
)

set "RC=%ERRORLEVEL%"
echo.
if "%RC%"=="0" (
  echo 更新完成，程序已启动。
) else if "%RC%"=="3" (
  echo 检测到与上游代码冲突，已保留本地版本并直接启动。
  echo 需要手动合并一次，详见 update_logs 目录下的日志。
) else if "%RC%"=="2" (
  echo 本地有未提交的改动，已中止更新。
) else (
  echo 更新未完成，退出码 %RC%。日志在 "%APP_DIR%\update_logs" 。
)
echo.
pause
exit /b %RC%
