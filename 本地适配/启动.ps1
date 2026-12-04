# 启动器（被 启动Echo-Loop.bat 调用）：先快速探一下有没有新版本，再启动
# - 没网/连不上 GitHub：立刻启动，不等待
# - 有新提交：提示是否现在更新，选 Y 就走一键更新
# 用法：pwsh -File 本地适配\启动.ps1
#       pwsh -File 本地适配\启动.ps1 -NoCheck   # 不检查更新，直接启动

param(
  [switch]$NoCheck,
  [int]$TimeoutSeconds = 10,
  [string]$FlutterRoot = '',
  [string]$Branch = 'main'
)

$ErrorActionPreference = 'Continue'
# 本机可能没装 PowerShell 7（没有 pwsh）：起子进程时复用当前宿主，避免 CommandNotFoundException
$PSHostExe = (Get-Process -Id $PID -ErrorAction SilentlyContinue).Path
if (-not $PSHostExe) {
  $PSHostExe = if ($PSVersionTable.PSEdition -eq 'Core') { Join-Path $PSHOME 'pwsh.exe' } else { Join-Path $PSHOME 'powershell.exe' }
}
$here = $PSScriptRoot
$proj = Split-Path -Parent $here
$root = Split-Path -Parent $proj
$tools = Join-Path $root 'tools'
if (-not $FlutterRoot) { $FlutterRoot = Join-Path $tools 'flutter' }

$exe = Join-Path $proj 'build\windows\x64\runner\Release\echo_loop.exe'

# 应用数据跟着项目文件夹走（数据库/音频/日志），而不是散在 %APPDATA%
$env:ECHO_LOOP_DATA_DIR = Join-Path $proj 'appdata'

# 启动并挂一个握手进程：等 App 退出后比对数据有没有变，变了就把母本刷新到 D:\EchoLoopDataBackup\数据
function Start-AppWithSync {
  & $PSHostExe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $here '启动App.ps1') -ExePath $exe | Out-Null
}

function Start-App {
  if (Test-Path $exe) {
    Start-AppWithSync
    exit 0
  }
  Write-Host '尚未编译，正在构建（首次约需 2-5 分钟）...'
  if (-not (Test-Path (Join-Path $FlutterRoot 'bin\flutter.bat'))) {
    Write-Host "未找到 Flutter SDK：$FlutterRoot"
    Write-Host '请把 SDK 放到该位置，或手动执行 flutter build windows --release'
    Read-Host '按回车退出'
    exit 1
  }
  $env:PATH = "$tools;$FlutterRoot\bin;$env:PATH"
  $env:PUB_HOSTED_URL = 'https://pub.flutter-io.cn'
  $env:FLUTTER_STORAGE_BASE_URL = 'https://storage.flutter-io.cn'
  Push-Location $proj
  & flutter build windows --release --dart-define-from-file=.dev.env
  $code = $LASTEXITCODE
  Pop-Location
  if ($code -ne 0) { Write-Host '构建失败，见上面报错。'; Read-Host '按回车退出'; exit 1 }
  Start-AppWithSync
  exit 0
}

if ($NoCheck) { Start-App }

# ---------- 1. 两秒内探不到 GitHub 就直接启动，不让人干等 ----------
$online = $false
try {
  $client = New-Object System.Net.Sockets.TcpClient
  $task = $client.ConnectAsync('github.com', 443)
  if ($task.Wait(2000) -and $client.Connected) { $online = $true }
  $client.Close()
} catch { $online = $false }

if (-not $online) { Start-App }

# ---------- 2. 后台拉取，超时就放弃 ----------
Write-Host '正在检查更新...'
Set-Location $proj
if (-not ((git remote) -contains 'upstream')) {
  git remote add upstream 'https://github.com/echo-loop/Echo-Loop.git' 2>&1 | Out-Null
}

$job = Start-Job -ScriptBlock {
  param($p)
  Set-Location $p
  git fetch upstream --quiet 2>&1
} -ArgumentList $proj

$finished = Wait-Job $job -Timeout $TimeoutSeconds
if (-not $finished) {
  Stop-Job $job -ErrorAction SilentlyContinue
  Remove-Job $job -Force -ErrorAction SilentlyContinue
  Write-Host '检查超时，直接启动。'
  Start-App
}
$fetchOk = ($job.State -eq 'Completed')
Remove-Job $job -Force -ErrorAction SilentlyContinue
if (-not $fetchOk) { Start-App }

# ---------- 3. 比对本地与上游 ----------
$behind = 0
try { $behind = [int](git rev-list --count "HEAD..upstream/$Branch" 2>$null) } catch { $behind = 0 }

if ($behind -le 0) {
  Write-Host '已是最新版本。'
  Start-App
}

# ---------- 4. 有新版本，问一句 ----------
Write-Host ''
Write-Host "发现上游有 $behind 个新提交："
git --no-pager log --oneline "HEAD..upstream/$Branch" 2>$null | Select-Object -First 8 | ForEach-Object { Write-Host "  $_" }
Write-Host ''
$answer = Read-Host '现在更新吗？（更新会自动关掉当前程序并重新编译，Y/N，默认 N）'
if ($answer -match '^[Yy]') {
  & $PSHostExe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $here '自动更新.ps1')
  exit $LASTEXITCODE
}

Write-Host '跳过更新，启动现有版本。'
Start-App