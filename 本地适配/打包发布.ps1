# 打包便携发布包：把编译好的 Release 打成一个「放到任意 Windows 电脑解压即用」的 zip。
# 用法：pwsh -File 本地适配\打包发布.ps1
#       pwsh -File 本地适配\打包发布.ps1 -Version v1.0.0
#       pwsh -File 本地适配\打包发布.ps1 -NoZip        # 只生成文件夹，不压缩
#
# 产物：
#   <项目>\_发布\EchoLoop-Portable\        可直接运行的文件夹
#   <项目>\_发布\EchoLoop-Portable-<版本>.zip   上传 GitHub Release 用（约 60-90 MB）
#
# 关键约定：包根目录放一个名为 echo-loop-portable 的空标记文件，
# exe 靠它认出「数据要落在同级的 appdata\」，不需要 .git、不需要 pubspec.yaml。

param(
  [string]$Version = '',
  [switch]$NoZip
)

$ErrorActionPreference = 'Stop'
$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$proj = Split-Path -Parent $here
$root = Split-Path -Parent $proj

$relDir = Join-Path $proj 'build\windows\x64\runner\Release'
$exe = Join-Path $relDir 'echo_loop.exe'
$outDir = Join-Path $proj '_发布'
$stage = Join-Path $outDir 'EchoLoop-Portable'

if (-not (Test-Path $exe)) { Write-Host "没有编译产物：$exe`n先双击 一键更新.bat 或跑 本地适配\提权构建.ps1"; exit 1 }

# 版本号：优先参数，其次 git 短 hash + 日期
if (-not $Version) {
  $hash = 'nogit'
  try { $hash = (git -C $proj rev-parse --short HEAD 2>$null).Trim() } catch { }
  $Version = 'v' + (Get-Date -Format 'yyyyMMdd') + '-' + $hash
}
Write-Host "打包版本：$Version"

# exe 是否比关键源码新（避免把旧 exe 打成新包）
$keySrc = Join-Path $proj 'lib\services\portable_path_provider.dart'
if ((Test-Path $keySrc) -and ((Get-Item $exe).LastWriteTime -lt (Get-Item $keySrc).LastWriteTime)) {
  Write-Warning '当前 exe 比 portable_path_provider.dart 旧，包里的数据目录逻辑可能是旧版。建议先重新编译。'
}

# ---------- 准备目录 ----------
if (Test-Path $stage) { Remove-Item $stage -Recurse -Force }
New-Item -ItemType Directory -Force -Path $stage | Out-Null
New-Item -ItemType Directory -Force -Path (Join-Path $stage '本地适配') | Out-Null

Write-Host '复制可执行文件（约 176 MB）...'
$dstApp = Join-Path $stage 'App'
$rc = robocopy $relDir $dstApp /E /NFL /NDL /NJH /NJS /NP
if ($rc -ge 8) { Write-Host "复制失败（robocopy $rc）"; exit 1 }

# ---------- 标记 + 版本 ----------
Set-Content -LiteralPath (Join-Path $stage 'echo-loop-portable') -Value 'Echo Loop portable package. Do not delete: the app uses this file to keep its data inside this folder.' -Encoding ascii
Set-Content -LiteralPath (Join-Path $stage 'VERSION.txt') -Value "$Version`n$(Get-Date -Format 'yyyy-MM-dd HH:mm')`nportable" -Encoding utf8

# ---------- 脚本 ----------
# 便携版不带 git，所以只拷不依赖仓库的脚本，更新走 便携更新.ps1
foreach ($f in '备份恢复.ps1', '导入数据.ps1', '便携更新.ps1', '数据同步.ps1', '启动App.ps1') {
  Copy-Item (Join-Path $here $f) (Join-Path $stage '本地适配') -Force
}

$bats = @{
  '启动Echo-Loop.bat' = @'
@echo off
chcp 65001 >nul
title Echo Loop
pushd "%~dp0"
if not exist "App\echo_loop.exe" (
  echo 没找到 App\echo_loop.exe，这个包不完整。
  pause & exit /b 1
)
where pwsh >nul 2>nul
if not errorlevel 1 ( set "PS=pwsh" ) else ( set "PS=powershell" )
%PS% -NoProfile -ExecutionPolicy Bypass -File "本地适配\启动App.ps1"
popd
'@
  '一键更新.bat' = @'
@echo off
chcp 65001 >nul
title Echo Loop - Portable Update
pushd "%~dp0"
where pwsh >nul 2>nul
if not errorlevel 1 ( set "PS=pwsh" ) else ( set "PS=powershell" )
%PS% -NoProfile -ExecutionPolicy Bypass -File "本地适配\便携更新.ps1" %*
echo.
pause
popd
'@
  '备份恢复.bat' = @'
@echo off
chcp 65001 >nul
title Echo Loop - Data Backup / Restore
pushd "%~dp0"
where pwsh >nul 2>nul
if not errorlevel 1 ( set "PS=pwsh" ) else ( set "PS=powershell" )

:menu
cls
echo ============================================
echo    Echo Loop  -  Data Backup / Restore
echo ============================================
echo.
echo   1. Backup now
echo   2. List backups
echo   3. Restore latest
echo   4. Restore by number
echo   5. Open backup folder
echo   0. Exit
echo.
set "CH="
set /p CH=Choose [1-5,0]:
if "%CH%"=="1" %PS% -NoProfile -ExecutionPolicy Bypass -File "本地适配\备份恢复.ps1" -Mode Backup & pause & goto menu
if "%CH%"=="2" %PS% -NoProfile -ExecutionPolicy Bypass -File "本地适配\备份恢复.ps1" -Mode List & pause & goto menu
if "%CH%"=="3" %PS% -NoProfile -ExecutionPolicy Bypass -File "本地适配\备份恢复.ps1" -Mode Restore & pause & goto menu
if "%CH%"=="4" (
  set "IDX="
  set /p IDX=Which number:
  %PS% -NoProfile -ExecutionPolicy Bypass -File "本地适配\备份恢复.ps1" -Mode Restore -Index %IDX%
  pause & goto menu
)
if "%CH%"=="5" ( if not exist "数据备份" mkdir "数据备份" & start "" "数据备份" & goto menu )
if "%CH%"=="0" exit /b 0
goto menu
'@
  '导入数据.bat' = @'
@echo off
chcp 65001 >nul
title Echo Loop - Import Data
pushd "%~dp0"
where pwsh >nul 2>nul
if not errorlevel 1 ( set "PS=pwsh" ) else ( set "PS=powershell" )
echo Import app data (database + audios) into this folder.
echo.
set "SRC="
set /p SRC=Zip or folder path (blank = auto-detect):
if "%SRC%"=="" (
  %PS% -NoProfile -ExecutionPolicy Bypass -File "本地适配\导入数据.ps1"
) else (
  %PS% -NoProfile -ExecutionPolicy Bypass -File "本地适配\导入数据.ps1" -Source "%SRC%"
)
echo.
pause
popd
'@
}

foreach ($k in $bats.Keys) {
  $path = Join-Path $stage $k
  # bat 必须是 CRLF，否则 cmd 解析会错位
  $body = ($bats[$k] -replace "`r`n", "`n") -replace "`n", "`r`n"
  [IO.File]::WriteAllText($path, $body, (New-Object Text.UTF8Encoding($false)))
}

# 使用说明
$readme = @"
Echo Loop 便携版 $Version
==========================

【第一次使用】
1. 把整个文件夹放到任意位置，例如 E:\Apps\EchoLoop-Portable\
   不要放在 C:\Program Files 下。

⚠️ 注意：拷这个"文件夹"而不是 zip，就不会有任何安全提示。
   U 盘直接拖文件夹过去即可，双击就开。
2. 如果是浏览器下载的 zip 解压来的，双击 启动Echo-Loop.bat 可能弹
   "Windows 已保护你的电脑"，点一次「仍要运行」就行，以后不再提示。
   （程序首次启动会自己尝试解除锁定，部分装了安全软件的机器会被系统拒绝，
     那就右键原来的 zip → 属性 → 勾「解除锁定」→ 重新解压。）
3. 有旧数据的话：双击 导入数据.bat，指向旧数据 zip 或文件夹。

【数据在哪】
本文件夹下的 appdata\ ，跟着文件夹走，整个目录拷走就完成迁移。
（包根目录的 echo-loop-portable 是标记文件，删了数据会跑去 %APPDATA%，别删。）

【更新】
双击 一键更新.bat，自动从 GitHub Release 下载新版替换，约 10 秒。
不需要 Git、Flutter、Visual Studio。断网时它会提示用 -ZipPath 手动指定包。

【数据出问题】
双击 备份恢复.bat → 选 3 恢复最新备份。
当前 appdata 会先改名成 appdata.bak-<时间>，选错了改回来就行。
手工恢复：把 数据备份\ 里的 zip 解压成 appdata\ 即可。

【撤销更新】
更新前的旧程序留在 App.bak-<时间>\ ，改名回 App\ 即可回退。
"@
Set-Content -LiteralPath (Join-Path $stage '使用说明.txt') -Value $readme -Encoding utf8

# ---------- 压缩 ----------
$sizeMB = [math]::Round(((Get-ChildItem $stage -Recurse -File | Measure-Object Length -Sum).Sum) / 1MB, 1)
Write-Host "文件夹已生成：$stage（$sizeMB MB）"

if (-not $NoZip) {
  $zip = Join-Path $outDir "EchoLoop-Portable-$Version.zip"
  if (Test-Path $zip) { Remove-Item $zip -Force }
  Write-Host '正在压缩（约 1-2 分钟）...'
  Compress-Archive -Path $stage -DestinationPath $zip -CompressionLevel Optimal
  $zMB = [math]::Round((Get-Item $zip).Length / 1MB, 1)
  Write-Host ''
  Write-Host "发布包：$zip（$zMB MB）"
  Write-Host ''
  Write-Host '上传到 GitHub Release（需要有写权限的账号）：'
  Write-Host "  1. https://github.com/PlsoftCn/Echo-Loop/releases/new"
  Write-Host "  2. Tag 填 $Version，标题随便写"
  Write-Host "  3. 附件上传这个 zip（名字保持 .zip 结尾，便携更新脚本按它找）"
  Write-Host '  4. 发布。之后别人下载解压即可用，匿名也能下载。'
  Write-Host ''
  Write-Host '没写权限也能用：把 zip 拷给别人，对方双击 一键更新.bat 时用 -ZipPath 指定。'
} else {
  Write-Host "（-NoZip，未压缩）"
}
