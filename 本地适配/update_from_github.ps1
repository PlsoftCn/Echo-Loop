# 从 GitHub 上游更新 + 重新编译（一次搞定）
# 用法：pwsh -File 本地适配\update_from_github.ps1
#       pwsh -File 本地适配\update_from_github.ps1 -NoBuild   # 只更新不编译

param(
  [string]$FlutterRoot = 'D:\GtHbProj\tools\flutter',
  [string]$UpstreamUrl = 'https://github.com/echo-loop/Echo-Loop.git',
  [switch]$NoBuild
)

$ErrorActionPreference = 'Stop'
$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$proj = Split-Path -Parent $here
Set-Location $proj

$env:PATH = "D:\GtHbProj\tools;$FlutterRoot\bin;$env:PATH"
$env:PUB_HOSTED_URL = 'https://pub.flutter-io.cn'
$env:FLUTTER_STORAGE_BASE_URL = 'https://storage.flutter-io.cn'

# 1. 确保 upstream 远程存在
$remotes = git remote
if (-not ($remotes -contains 'upstream')) {
  git remote add upstream $UpstreamUrl
  Write-Host "已添加 upstream: $UpstreamUrl"
}

# 2. 拉取上游并合并。本地有适配提交，因此优先快进；分叉时改用 rebase 保持历史线性
Write-Host '正在拉取上游...'
git fetch upstream
Write-Host '正在合并 upstream/main...'
git merge --ff-only upstream/main
if ($LASTEXITCODE -ne 0) {
  Write-Host '无法快进（本地有适配提交），改用 rebase 叠加到上游最新提交之上...'
  git rebase upstream/main
  if ($LASTEXITCODE -ne 0) {
    Write-Warning 'rebase 出现冲突。冲突通常只在 pubspec.yaml（image 行）或 windows/CMakeLists.txt。'
    Write-Warning '解决后执行：git rebase --continue，然后重新运行本脚本。'
    exit 1
  }
}

# 3. 依赖与本地适配
Write-Host '正在 flutter pub get...'
& flutter pub get
if ($LASTEXITCODE -ne 0) { Write-Warning 'pub get 失败，请检查网络（镜像已设置 pub.flutter-io.cn）'; exit 1 }

Write-Host '正在应用本地适配补丁...'
& pwsh -File (Join-Path $here 'apply_local_fixes.ps1')
if ($LASTEXITCODE -ne 0) { exit 1 }

if ($NoBuild) { Write-Host '已更新到最新代码（未编译）。'; exit 0 }

# 4. 编译
Write-Host '正在编译 Windows Release...'
& flutter build windows --release --dart-define-from-file=.dev.env
if ($LASTEXITCODE -ne 0) { Write-Warning '编译失败，见上面报错'; exit 1 }

Write-Host ''
Write-Host ('完成：' + (Resolve-Path 'build\windows\x64\runner\Release\echo_loop.exe'))
