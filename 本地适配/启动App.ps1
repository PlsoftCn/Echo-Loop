# 统一的"启动 App 并挂数据同步"入口，供 启动.ps1 / 自动更新.ps1 / 便携更新.ps1 调用。
# 逻辑：起 exe → 同时起一个隐藏进程等它退出 → 退出后比对 appdata 指纹，变了才刷新母本快照。
param(
  [string]$ExePath = '',
  [string]$SyncScript = '',
  [string]$Dest = 'D:\EchoLoopDataBackup'
)

$ErrorActionPreference = 'Continue'
$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$proj = Split-Path -Parent $here
if (-not $ExePath) {
  $ExePath = if (Test-Path (Join-Path $proj 'App\echo_loop.exe')) {
    Join-Path $proj 'App\echo_loop.exe'          # 便携包布局
  } else {
    Join-Path $proj 'build\windows\x64\runner\Release\echo_loop.exe'
  }
}
if (-not $SyncScript) { $SyncScript = Join-Path $here '数据同步.ps1' }

if (-not (Test-Path $ExePath)) { Write-Host "找不到程序：$ExePath"; exit 1 }

$p = Start-Process $ExePath -PassThru
if ($p -and (Test-Path $SyncScript)) {
  Start-Process pwsh -WindowStyle Hidden -ArgumentList @(
    '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $SyncScript,
    '-Mode', 'Watch', '-WatchPid', $p.Id, '-Quiet', '-Dest', $Dest
  ) | Out-Null
}
exit 0
