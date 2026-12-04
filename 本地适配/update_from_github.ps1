# 从远端更新代码 + 重新编译（一次搞定）
# 用法：pwsh -File 本地适配\update_from_github.ps1                 # 默认从 origin 取
#       pwsh -File 本地适配\update_from_github.ps1 -Remote upstream # 直接取上游原仓库
#       pwsh -File 本地适配\update_from_github.ps1 -NoBuild        # 只更新不编译
# 路径策略：根目录 = 本仓库上一级，Flutter / tools 相对推导。

param(
  # 默认 origin：即你自己的仓库 https://github.com/PlsoftCn/Echo-Loop.git
  [string]$Remote = 'origin',
  [string]$Branch = 'main',
  [string]$UpstreamUrl = 'https://github.com/echo-loop/Echo-Loop.git',
  [string]$FlutterRoot = '',
  [switch]$NoBuild
)

$ErrorActionPreference = 'Stop'
# 本机可能没装 PowerShell 7（没有 pwsh）：起子进程时复用当前宿主，避免 CommandNotFoundException
$PSHostExe = (Get-Process -Id $PID -ErrorAction SilentlyContinue).Path
if (-not $PSHostExe) {
  $PSHostExe = if ($PSVersionTable.PSEdition -eq 'Core') { Join-Path $PSHOME 'pwsh.exe' } else { Join-Path $PSHOME 'powershell.exe' }
}
$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$proj = Split-Path -Parent $here
$root = Split-Path -Parent $proj
$tools = Join-Path $root 'tools'
if (-not $FlutterRoot) { $FlutterRoot = Join-Path $tools 'flutter' }
Set-Location $proj

$env:PATH = "$tools;$FlutterRoot\bin;$env:PATH"
$env:PUB_HOSTED_URL = 'https://pub.flutter-io.cn'
$env:FLUTTER_STORAGE_BASE_URL = 'https://storage.flutter-io.cn'

# 0. 远端存在性检查
$remotes = git remote
if (-not ($remotes -contains $Remote)) {
  if ($Remote -eq 'origin') { Write-Warning '当前仓库没有 origin 远程，请先 git remote add origin <url>'; exit 1 }
  if ($Remote -eq 'upstream') { git remote add upstream $UpstreamUrl; Write-Host "已添加 upstream: $UpstreamUrl" }
  else { Write-Warning "远端 $Remote 不存在"; exit 1 }
}

# 1. 拉取
Write-Host "正在从 $Remote 拉取 $Branch ..."
git fetch $Remote
if ($LASTEXITCODE -ne 0) { Write-Warning '拉取失败，检查网络后重试（github.com 直连不稳是常态）'; exit 1 }

# 2. 合并。优先快进；本地有未推送的适配提交时改为 rebase 保持历史线性
Write-Host "正在合并 $Remote/$Branch ..."
git merge --ff-only "$Remote/$Branch"
if ($LASTEXITCODE -ne 0) {
  Write-Host '无法快进（本地有适配提交），改用 rebase ...'
  git rebase "$Remote/$Branch"
  if ($LASTEXITCODE -ne 0) {
    Write-Warning 'rebase 出现冲突。冲突通常只在 pubspec.yaml（image 行）或 windows/CMakeLists.txt。'
    Write-Warning '解决后执行：git rebase --continue，然后重新运行本脚本。'
    exit 1
  }
}

# 3. 依赖与本地适配
Write-Host '正在 flutter pub get ...'
& flutter pub get
if ($LASTEXITCODE -ne 0) { Write-Warning 'pub get 失败，请检查网络（镜像已设为 pub.flutter-io.cn）'; exit 1 }

Write-Host '正在应用本地适配补丁 ...'
& $PSHostExe -NoProfile -File (Join-Path $here 'apply_local_fixes.ps1') -ToolsDir $tools
if ($LASTEXITCODE -ne 0) { exit 1 }

if ($NoBuild) { Write-Host '已更新到最新代码（未编译）。'; exit 0 }

# 4. 编译前先确保没有残留进程占用产物
Get-CimInstance Win32_Process -Filter "Name='echo_loop.exe'" -ErrorAction SilentlyContinue |
  Invoke-CimMethod -MethodName Terminate -ErrorAction SilentlyContinue | Out-Null

Write-Host '正在编译 Windows Release ...'
& flutter build windows --release --dart-define-from-file=.dev.env
if ($LASTEXITCODE -ne 0) { Write-Warning '编译失败，见上面报错'; exit 1 }

Write-Host ''
Write-Host ('完成：' + (Resolve-Path 'build\windows\x64\runner\Release\echo_loop.exe'))