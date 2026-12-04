# 统一的"启动 App 并挂数据同步"入口，供 启动.ps1 / 自动更新.ps1 / 便携更新.ps1 调用。
# 逻辑：起 exe → 同时起一个隐藏进程等它退出 → 退出后比对 appdata 指纹，变了才刷新母本快照。
param(
  [string]$ExePath = '',
  [string]$SyncScript = '',
  [string]$Dest = 'D:\EchoLoopDataBackup'
)

$ErrorActionPreference = 'Continue'
# 本机可能没装 PowerShell 7（没有 pwsh）：起子进程时复用当前宿主，避免 CommandNotFoundException
$PSHostExe = (Get-Process -Id $PID -ErrorAction SilentlyContinue).Path
if (-not $PSHostExe) {
  $PSHostExe = if ($PSVersionTable.PSEdition -eq 'Core') { Join-Path $PSHOME 'pwsh.exe' } else { Join-Path $PSHOME 'powershell.exe' }
}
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

# 首次运行自动解锁：从网上/网盘下下来的包带 MOTW 标记，没解锁会被 SmartScreen 拦住。
# 只扫真正会被执行的部分（根目录、本地适配、App），不碰 build\appdata 这些大目录，几秒完成。
# 逐文件校验：Unblock-File 在部分机器上"报成功但没删掉"，那就把流清空；都不行就记一笔，让用户手动处理。
function Clear-ZoneMark($path) {
  try {
    $streams = (Get-Item -LiteralPath $path -Stream * -ErrorAction SilentlyContinue).Stream
    if (-not ($streams -contains 'Zone.Identifier')) { return $true }
    Unblock-File -LiteralPath $path -ErrorAction SilentlyContinue
    $c = Get-Content -LiteralPath $path -Stream 'Zone.Identifier' -ErrorAction SilentlyContinue
    if (-not $c -or $c -notmatch 'ZoneId') { return $true }
    Set-Content -LiteralPath $path -Stream 'Zone.Identifier' -Value '' -ErrorAction SilentlyContinue
    $c2 = Get-Content -LiteralPath $path -Stream 'Zone.Identifier' -ErrorAction SilentlyContinue
    return (-not $c2 -or $c2 -notmatch 'ZoneId')
  } catch { return $false }
}

$flag = Join-Path $proj '.unblocked'
if (-not (Test-Path $flag)) {
  Write-Host '首次运行，正在检查文件锁定（只需这一次）...'
  $targets = @()
  $targets += Get-ChildItem $proj -File -Force -ErrorAction SilentlyContinue
  foreach ($sub in '本地适配', 'App') {
    $d = Join-Path $proj $sub
    if (Test-Path $d) { $targets += Get-ChildItem $d -Recurse -File -Force -ErrorAction SilentlyContinue }
  }
  $blocked = 0
  foreach ($f in $targets) {
    $streams = (Get-Item -LiteralPath $f.FullName -Stream * -ErrorAction SilentlyContinue).Stream
    if ($streams -contains 'Zone.Identifier') {
      $blocked++
      $null = Clear-ZoneMark $f.FullName
    }
  }
  # 说明：某些机器（安全软件/组策略限制）上"自动解锁"会被系统拒绝，读回来的流也可能是缓存值，
  # 所以这里不做"清干净了"的承诺，只报事实并给出手动办法。
  Set-Content -LiteralPath $flag -Value (Get-Date -Format 'yyyy-MM-dd HH:mm:ss') -Encoding ascii
  if ($blocked -eq 0) {
    Write-Host '  文件本来就是干净的（从 U 盘/本地拷过来的包通常如此），无需任何操作。'
  } else {
    Write-Host "  检测到 $blocked 个文件带「来自其他计算机」标记，已尝试自动解除。"
    Write-Host '  如果启动时系统仍拦一下：点「仍要运行」就行，只需一次。'
    Write-Host '  想彻底消掉：右键原来的 zip → 属性 → 勾「解除锁定」→ 重新解压。'
  }
}

$p = Start-Process $ExePath -PassThru
if ($p -and (Test-Path $SyncScript)) {
  Start-Process $PSHostExe -WindowStyle Hidden -ArgumentList @(
    '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $SyncScript,
    '-Mode', 'Watch', '-WatchPid', $p.Id, '-Quiet', '-Dest', $Dest
  ) | Out-Null
}
exit 0