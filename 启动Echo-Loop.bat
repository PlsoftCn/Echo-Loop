@echo off
chcp 65001 >nul
title Echo Loop 启动器

rem 全部路径相对脚本所在目录推导：%~dp0 = <根>\Echo-Loop\，%~dp0.. = <根>\
pushd "%~dp0"
set "APP_DIR=%CD%"
popd
pushd "%~dp0.."
set "ROOT=%CD%"
popd

set "FLUTTER_ROOT=%ROOT%\tools\flutter"
set "EXE=%APP_DIR%\build\windows\x64\runner\Release\echo_loop.exe"

set "PATH=%ROOT%\tools;%FLUTTER_ROOT%\bin;%PATH%"
set "PUB_HOSTED_URL=https://pub.flutter-io.cn"
set "FLUTTER_STORAGE_BASE_URL=https://storage.flutter-io.cn"

if exist "%EXE%" goto run

if not exist "%FLUTTER_ROOT%\bin\flutter.bat" (
  echo 未找到 Flutter SDK：%FLUTTER_ROOT%
  echo 请把 SDK 放到该位置，或手动执行： flutter build windows --release
  pause
  exit /b 1
)

echo 未找到已编译的程序，正在构建（首次约需 2-5 分钟）...
pushd "%APP_DIR%"
call flutter build windows --release --dart-define-from-file=.dev.env
if errorlevel 1 (
  echo 构建失败，请查看上面的报错信息。
  popd
  pause
  exit /b 1
)
popd

if not exist "%EXE%" (
  echo 构建结束但未找到 echo_loop.exe，请检查构建日志。
  pause
  exit /b 1
)

:run
start "" "%EXE%"
exit /b 0
