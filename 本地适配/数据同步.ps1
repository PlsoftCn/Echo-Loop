# 数据同步：把 <项目>\appdata 的素材与数据库同步到 D:\EchoLoopDataBackup\数据\
# 设计意图：那个目录只放素材数据，作为唯一一份"数据母本"；程序退出后自动比对，变了才更新。
#
# 用法：
#   pwsh -File 本地适配\数据同步.ps1                 # 立即比对并同步（变了才写）
#   pwsh -File 本地适配\数据同步.ps1 -Mode Check     # 只比对，不写
#   pwsh -File 本地适配\数据同步.ps1 -Mode Watch -WatchPid 1234   # 后台等进程退出后自动同步（启动器用）
#   pwsh -File 本地适配\数据同步.ps1 -Dest E:\MyData  # 换母本目录
#
# 产物：
#   <Dest>\数据\appdata.zip          最新快照（恢复时的首选来源，每次变化覆盖）
#   <Dest>\数据\.fingerprint         指纹，用来判断"有没有变"
#   <Dest>\数据备份\appdata-<时间>.zip  变化时的历史留档（默认保留最近 20 个）

param(
  [ValidateSet('Sync', 'Check', 'Watch')]
  [string]$Mode = 'Sync',
  [int]$WatchPid = 0,
  [string]$Dest = 'D:\EchoLoopDataBackup',
  [int]$Keep = 20,
  [switch]$Quiet
)

$ErrorActionPreference = 'Continue'
$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$proj = Split-Path -Parent $here
$src = Join-Path $proj 'appdata'
$dataDir = Join-Path $Dest '数据'
$bakDir = Join-Path $Dest '数据备份'
$snap = Join-Path $dataDir 'appdata.zip'
$fpFile = Join-Path $dataDir '.fingerprint'

function Say($msg) { if (-not $Quiet) { Write-Host $msg } }

# 指纹：文件名 + 大小 + 修改时间，日志不算（每次都变，没有意义）
function Get-Fingerprint($dir) {
  if (-not (Test-Path $dir)) { return 'none' }
  $sb = New-Object System.Text.StringBuilder
  Get-ChildItem $dir -Recurse -File -Force -ErrorAction SilentlyContinue |
    Where-Object { $_.FullName -notmatch '\\logs\\' } |
    Sort-Object FullName |
    ForEach-Object {
      [void]$sb.Append($_.FullName.Substring($dir.Length)).Append('|').Append($_.Length).Append('|').Append($_.LastWriteTimeUtc.Ticks).Append("`n")
    }
  $md5 = [Security.Cryptography.MD5]::Create()
  $bytes = $md5.ComputeHash([Text.Encoding]::UTF8.GetBytes($sb.ToString()))
  ($bytes | ForEach-Object { $_.ToString('x2') }) -join ''
}

function Wait-AppExit($processId) {
  if ($processId -le 0) { return }
  while ($true) {
    $p = Get-Process -Id $processId -ErrorAction SilentlyContinue
    if (-not $p) { break }
    Start-Sleep -Seconds 3
  }
  Start-Sleep -Seconds 2   # 给数据库一点收尾时间
}

function Sync-Data {
  if (-not (Test-Path (Join-Path $src 'echo_loop.db'))) {
    Say "没有可同步的数据：$src\echo_loop.db"
    return $false
  }
  New-Item -ItemType Directory -Force -Path $dataDir | Out-Null
  New-Item -ItemType Directory -Force -Path $bakDir | Out-Null

  $newFp = Get-Fingerprint $src
  $oldFp = if (Test-Path $fpFile) { (Get-Content $fpFile -TotalCount 1).Trim() } else { '' }

  if ($Mode -eq 'Check') {
    Say "当前指纹：$newFp"
    Say "母本指纹：$oldFp"
    Say $(if ($newFp -eq $oldFp) { '结论：数据没变。' } else { '结论：数据有变化，需要同步。' })
    return ($newFp -ne $oldFp)
  }

  if ($newFp -eq $oldFp -and (Test-Path $snap)) {
    Say '数据没有变化，母本已是最新。'
    return $false
  }

  # App 还在跑时 db 可能被独占，宁可等一下也不写坏快照
  $running = Get-CimInstance Win32_Process -Filter "Name='echo_loop.exe'" -ErrorAction SilentlyContinue
  if ($running) {
    Say 'Echo Loop 还在运行，暂时跳过同步（退出后会自动同步）。'
    return $false
  }

  $stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
  $tmpZip = Join-Path $dataDir "appdata.zip.tmp"
  Say "正在打包素材与数据库 -> $snap"
  if (Test-Path $tmpZip) { Remove-Item $tmpZip -Force }
  try {
    Compress-Archive -Path (Join-Path $src '*') -DestinationPath $tmpZip -CompressionLevel Optimal -Force
  } catch {
    Say "打包失败：$($_.Exception.Message)"
    Remove-Item $tmpZip -Force -ErrorAction SilentlyContinue
    return $false
  }
  Move-Item $tmpZip $snap -Force
  Set-Content -LiteralPath $fpFile -Value "$newFp`n$stamp" -Encoding ascii

  # 历史留档
  Copy-Item $snap (Join-Path $bakDir "appdata-$stamp.zip") -Force
  $olds = Get-ChildItem $bakDir -Filter 'appdata-*.zip' | Sort-Object LastWriteTime -Descending | Select-Object -Skip $Keep
  $olds | Remove-Item -Force -ErrorAction SilentlyContinue

  $mb = [math]::Round((Get-Item $snap).Length / 1MB, 2)
  Say "同步完成：$snap（$mb MB）"
  return $true
}

switch ($Mode) {
  'Watch' {
    Wait-AppExit $WatchPid
    $null = Sync-Data   # 静默跑，不弹窗
  }
  default { $null = Sync-Data }
}
exit 0
