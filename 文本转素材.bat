@echo off
chcp 65001 >nul
setlocal
cd /d "%~dp0"

rem 用法一：把 .txt 文件拖到这个 bat 上
rem 用法二：直接双击，按提示粘贴 txt 文件或文件夹路径
set "TARGET=%~1"
if "%TARGET%"=="" (
  echo 把英文 txt 文件拖到这里，或直接粘贴路径后回车：
  set /p TARGET=
)
if "%TARGET%"=="" (
  echo 没有输入，退出。
  pause
  exit /b 1
)

pwsh -NoProfile -ExecutionPolicy Bypass -File "%~dp0本地适配\文本转素材.ps1" -Path "%TARGET%" -Force
echo.
echo 生成目录：%~dp0我的补充\素材\生成
pause
