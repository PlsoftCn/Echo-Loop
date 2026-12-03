# 一键导入应用数据（数据库 / 音频 / 日志 / 设置）
# 用法：
#   pwsh -File 本地适配\导入数据.ps1                # 自动找 %APPDATA% 里的旧数据导入
#   pwsh -File 本地适配\导入数据.ps1 -Source D:\旧数据
#   pwsh -File 本地适配\导入数据.ps1 -Source D:\旧数据.zip
#   pwsh -File 本地适配\导入数据.ps1 -Source D:\旧数据 -NoBackup   # 不备份现有数据
# 说明：
#   - 导入前会把现有 appdata 整个改名成 appdata.bak-时间戳，出问题能原样退回
#   - 采用整体替换而不是合并：旧目录里可能残留已删除音频的孤儿文件，混进来反而更难排查
#   - 请先关闭 Echo Loop（脚本会自动尝试关闭），否则数据库被占用会复制失败

param(
  [string]$Source = '',
  [string]$Target = '',
  # 导入前那批素材的抢救目录，默认 <项目>\待重新导入
  [string]$RescueDir = '',
  [switch]$NoBackup
)

$ErrorActionPreference = 'Stop'
$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$proj = Split-Path -Parent $here
if (-not $Target) { $Target = Join-Path $proj 'appdata' }
if (-not $RescueDir) { $RescueDir = Join-Path $proj '待重新导入' }

# 用 .NET 控制台直写：Write-Host 在 chcp 65001 的 cmd 窗口里会把全角字符画出重影
function Write-Step($msg) {
  try { [Console]::WriteLine($msg) } catch { Write-Host $msg }
}

# ---------- 1. 关闭运行中的 App ----------
$procs = @(Get-CimInstance Win32_Process -Filter "Name='echo_loop.exe'" -ErrorAction SilentlyContinue)
if ($procs) {
  Write-Step "检测到 Echo Loop 正在运行（$($procs.Count) 个进程），先关闭..."
  $procs | ForEach-Object { Invoke-CimMethod -InputObject $_ -MethodName Terminate -ErrorAction SilentlyContinue | Out-Null }
  Start-Sleep -Seconds 2
}

# ---------- 2. 确定数据来源 ----------
$tempExtract = $null
# 导出目录（导出到U盘.ps1 的默认落点 / U 盘同名目录）
$exportRoots = @('D:\EchoLoopDataBackup')
foreach ($d in (Get-PSDrive -PSProvider FileSystem | Where-Object { $_.Name -ne 'C' })) {
  $exportRoots += (Join-Path "$($d.Name):\" 'EchoLoopDataBackup')
}

function Find-ExportedData {
  foreach ($r in $exportRoots) {
    if (-not (Test-Path $r)) { continue }
    # 1) <导出>\数据\appdata.zip（母本最新快照，优先）
    $cur = Join-Path $r '数据\appdata.zip'
    if (Test-Path $cur) { return $cur }
    # 2) <导出>\数据\appdata-*.zip（按时间取最新）
    $z = Get-ChildItem (Join-Path $r '数据') -Filter 'appdata-*.zip' -File -ErrorAction SilentlyContinue |
         Sort-Object LastWriteTime -Descending | Select-Object -First 1
    if ($z) { return $z.FullName }
    # 3) <导出>\Echo-Loop\appdata
    $p = Join-Path $r 'Echo-Loop\appdata'
    if (Test-Path (Join-Path $p 'echo_loop.db')) { return $p }
  }
  return $null
}

if (-not $Source) {
  $found = Find-ExportedData
  $appData = Join-Path $env:APPDATA 'top.valuespot\Echo Loop'
  if ($found) {
    $Source = $found
    Write-Step "自动识别到导出数据：$Source"
  } elseif (Test-Path (Join-Path $appData 'echo_loop.db')) {
    $Source = $appData
    Write-Step "自动识别到旧数据：$Source"
  } else {
    Write-Host ''
    Write-Host '没找到可导入的数据。请显式指定来源：'
    Write-Host '  pwsh -File 本地适配\导入数据.ps1 -Source "D:\你要导入的文件夹"'
    Write-Host "  （已查过 $($exportRoots -join '、') 和 $appData）"
    exit 1
  }
}

if (-not (Test-Path $Source)) { Write-Host "来源不存在：$Source"; exit 1 }

# zip 先解到临时目录
if ($Source -like '*.zip') {
  $tempExtract = Join-Path ([IO.Path]::GetTempPath()) ('echoimport_' + [guid]::NewGuid().ToString('N').Substring(0, 8))
  New-Item -ItemType Directory -Force -Path $tempExtract | Out-Null
  Write-Step "正在解压 $Source ..."
  Expand-Archive -LiteralPath $Source -DestinationPath $tempExtract -Force
  # zip 里可能多包了一层目录
  $inner = Get-ChildItem $tempExtract -Directory
  if ($inner.Count -eq 1 -and (Test-Path (Join-Path $inner[0].FullName 'echo_loop.db'))) {
    $Source = $inner[0].FullName
  } else {
    $Source = $tempExtract
  }
}

if (-not (Test-Path (Join-Path $Source 'echo_loop.db'))) {
  Write-Host "警告：$Source 里没有 echo_loop.db，可能不是数据目录。"
  Write-Host '继续导入的话只会带入音频等文件。'
  $answer = Read-Host '继续吗？(Y/N，默认 N)'
  if ($answer -notmatch '^[Yy]') { exit 1 }
}

# ---------- 3. 备份现有数据 ----------
if ((Test-Path $Target) -and -not $NoBackup) {
  $stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
  $bak = "$Target.bak-$stamp"
  Write-Step "备份现有数据 -> $bak"
  Move-Item -LiteralPath $Target -Destination $bak -Force
}

New-Item -ItemType Directory -Force -Path $Target | Out-Null

# ---------- 4. 复制 ----------
Write-Step "正在导入：$Source  ->  $Target"
$rc = robocopy $Source $Target /E /NFL /NDL /NJH /NJS /NP
if ($rc -ge 8) {
  Write-Host "复制失败（robocopy 退出码 $rc）"
  Write-Host '常见原因：目标被占用（App 未完全退出）或权限不足。'
  exit 1
}

if ($tempExtract -and (Test-Path $tempExtract)) { Remove-Item $tempExtract -Recurse -Force -ErrorAction SilentlyContinue }

# ---------- 5. 核对 ----------
$db = Join-Path $Target 'echo_loop.db'
$audioDir = Join-Path $Target 'audios'
$audioCount = if (Test-Path $audioDir) { (Get-ChildItem $audioDir -Recurse -File | Measure-Object).Count } else { 0 }
$totalMB = [math]::Round(((Get-ChildItem $Target -Recurse -File -ErrorAction SilentlyContinue | Measure-Object Length -Sum).Sum) / 1MB, 1)

Write-Host ''
Write-Host '导入完成：'
Write-Host ("  数据库   : " + $(if (Test-Path $db) { "已导入（$(('{0:N1}' -f ((Get-Item $db).Length / 1MB))) MB）" } else { '缺失' }))
Write-Host "  音频文件 : $audioCount 个"
Write-Host "  总计     : $totalMB MB"
Write-Host "  位置     : $Target"

# ---------- 6. 抢救导入前那批素材 ----------
# 场景：先在新环境用 App 加了自己的素材，再来导入旧数据。整体替换会让那批素材的
# 数据库记录消失（文件还在备份里）。这里把它们挑出来单独放一处，用户拖回 App 重导即可。
if ($bak -and (Test-Path (Join-Path $bak 'audios'))) {
  $bakAudio = Join-Path $bak 'audios'
  $newAudio = Join-Path $Target 'audios'
  $rescue = $RescueDir
  $rescued = @()
  foreach ($f in Get-ChildItem $bakAudio -Recurse -File) {
    $rel = $f.FullName.Substring($bakAudio.Length).TrimStart('\')
    if (-not (Test-Path (Join-Path $newAudio $rel))) { $rescued += [pscustomobject]@{ File = $f; Rel = $rel } }
  }
  if ($rescued.Count -gt 0) {
    New-Item -ItemType Directory -Force -Path $rescue | Out-Null
    foreach ($r in $rescued) {
      $dstFile = Join-Path $rescue $r.File.Name
      if (-not (Test-Path $dstFile)) { Copy-Item $r.File.FullName $dstFile -Force }
    }
    Write-Host ''
    Write-Host "注意：有 $($rescued.Count) 个素材只存在于导入前的库里，已复制到："
    Write-Host "  $rescue"
    Write-Host '这些文件需要你在 App 里「添加 → 从本地文件」重新导入一次，才会回到素材列表。'
    Write-Host '（原文件同时保留在备份目录里，不会丢）'
  }
}

Write-Host ''
Write-Host '接下来双击「启动Echo-Loop.bat」即可。'
