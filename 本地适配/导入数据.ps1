# 一键导入应用数据（数据库 / 音频 / 日志 / 设置）
# 用法：
#   pwsh -File 本地适配\导入数据.ps1                # 自动找 %APPDATA% 或 D:\EchoLoopDataBackup 里的数据
#   pwsh -File 本地适配\导入数据.ps1 -Source D:\旧数据
#   pwsh -File 本地适配\导入数据.ps1 -Source D:\旧数据.zip
#   pwsh -File 本地适配\导入数据.ps1 -Source D:\旧数据 -NoBackup   # 不备份现有数据
# 说明：
#   - 导入前会把现有 appdata 整个改名成 appdata.bak-时间戳，成功后只保留最近一份
#   - 采用整体替换而不是合并：旧目录里可能残留已删除音频的孤儿文件，混进来反而更难排查
#   - 请先关闭 Echo Loop（脚本会自动尝试关闭），否则数据库被占用会复制失败
#
# 输出约定（重要）：
#   控制台只打 ASCII（含数字、路径里的中文用 ? 代替），完整中文写进 <项目>\导入日志.txt。
#   这样无论控制台是 65001 还是 936、用什么字体，都不会出现中文重影/乱码。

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

$logPath = Join-Path $proj '导入日志.txt'
try { Set-Content -LiteralPath $logPath -Value ("=== Echo Loop 导入 $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss') ===") -Encoding utf8 } catch { }

function Ascii($text) {
  # 非 ASCII 一律换成 ?，保证控制台怎么解码都不会出现乱码
  if ($null -eq $text) { return '' }
  return ($text -replace '[^\x20-\x7E]', '?')
}

# 控制台打英文（ASCII），日志记中文原文
function Say($en, $zh) {
  $console = Ascii $en
  [Console]::Out.WriteLine($console)
  [Console]::Out.Flush()
  if ($zh) { try { Add-Content -LiteralPath $logPath -Value $zh -Encoding utf8 } catch { } }
}
function SayBlank() { [Console]::Out.WriteLine(''); [Console]::Out.Flush(); try { Add-Content -LiteralPath $logPath -Value '' -Encoding utf8 } catch { } }

# ---------- 1. 关闭运行中的 App ----------
$procs = @(Get-CimInstance Win32_Process -Filter "Name='echo_loop.exe'" -ErrorAction SilentlyContinue)
if ($procs.Count -gt 0) {
  Say "Echo Loop is running ($($procs.Count) process) - closing..." "检测到 Echo Loop 正在运行（$($procs.Count) 个进程），先关闭..."
  $procs | ForEach-Object { Invoke-CimMethod -InputObject $_ -MethodName Terminate -ErrorAction SilentlyContinue | Out-Null }
  Start-Sleep -Seconds 2
}

# ---------- 2. 确定数据来源 ----------
$tempExtract = $null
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
    Say "Auto-detected exported data: $(Ascii $Source)" "自动识别到导出数据：$Source"
  } elseif (Test-Path (Join-Path $appData 'echo_loop.db')) {
    $Source = $appData
    Say "Auto-detected old data: $(Ascii $Source)" "自动识别到旧数据：$Source"
  } else {
    SayBlank
    Say 'No data to import. Specify a source explicitly:' '没找到可导入的数据。请显式指定来源：'
    Say '  pwsh -File 本地适配\导入数据.ps1 -Source "D:\your\folder"' '  pwsh -File 本地适配\导入数据.ps1 -Source "D:\你要导入的文件夹"'
    Say "  (looked in: $(Ascii ($exportRoots -join ' ; ')) and $(Ascii $appData))" "  （已查过 $($exportRoots -join '、') 和 $appData）"
    exit 1
  }
}

if (-not (Test-Path $Source)) { Say "Source not found: $(Ascii $Source)" "来源不存在：$Source"; exit 1 }

# zip 先解到临时目录
if ($Source -like '*.zip') {
  $tempExtract = Join-Path ([IO.Path]::GetTempPath()) ('echoimport_' + [guid]::NewGuid().ToString('N').Substring(0, 8))
  New-Item -ItemType Directory -Force -Path $tempExtract | Out-Null
  Say "Extracting $(Ascii $Source) ..." "正在解压 $Source ..."
  Expand-Archive -LiteralPath $Source -DestinationPath $tempExtract -Force
  # zip 里可能多包了一层目录
  $inner = @(Get-ChildItem $tempExtract -Directory)
  if ($inner.Count -eq 1 -and (Test-Path (Join-Path $inner[0].FullName 'echo_loop.db'))) {
    $Source = $inner[0].FullName
  } else {
    $Source = $tempExtract
  }
}

if (-not (Test-Path (Join-Path $Source 'echo_loop.db'))) {
  Say "Warning: no echo_loop.db under $(Ascii $Source) - probably not a data folder." "警告：$Source 里没有 echo_loop.db，可能不是数据目录。"
  Say 'Continuing would only bring in media files.' '继续导入的话只会带入音频等文件。'
  $answer = Read-Host 'Continue? (Y/N, default N)'
  if ($answer -notmatch '^[Yy]') {
    Say 'Cancelled.' '已取消导入。'
    exit 1
  }
}

# ---------- 3. 备份现有数据 ----------
$bak = $null
if ((Test-Path $Target) -and -not $NoBackup) {
  $stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
  $bak = "$Target.bak-$stamp"
  Say "Backing up current data -> $(Ascii $bak)" "备份现有数据 -> $bak"
  Move-Item -LiteralPath $Target -Destination $bak -Force
}

New-Item -ItemType Directory -Force -Path $Target | Out-Null

# ---------- 4. 复制 ----------
Say "Importing: $(Ascii $Source)  ->  $(Ascii $Target)" "正在导入：$Source  ->  $Target"
$rc = robocopy $Source $Target /E /NFL /NDL /NJH /NJS /NP
if ($rc -ge 8) {
  Say "Copy failed (robocopy exit code $rc)." "复制失败（robocopy 退出码 $rc）"
  Say 'Common causes: target locked (app not fully exited) or no permission.' '常见原因：目标被占用（App 未完全退出）或权限不足。'
  exit 1
}

if ($tempExtract -and (Test-Path $tempExtract)) { Remove-Item $tempExtract -Recurse -Force -ErrorAction SilentlyContinue }

# ---------- 5. 核对 ----------
$db = Join-Path $Target 'echo_loop.db'
$audioDir = Join-Path $Target 'audios'
$audioCount = if (Test-Path $audioDir) { @(Get-ChildItem $audioDir -Recurse -File).Count } else { 0 }
$totalMB = [math]::Round(((Get-ChildItem $Target -Recurse -File -ErrorAction SilentlyContinue | Measure-Object Length -Sum).Sum) / 1MB, 1)
$dbMB = if (Test-Path $db) { '{0:N1}' -f ((Get-Item $db).Length / 1MB) } else { $null }

SayBlank
Say 'Import finished:' '导入完成：'
if ($dbMB) {
  Say "  database : imported ($dbMB MB)" "  数据库   : 已导入（$dbMB MB）"
} else {
  Say '  database : MISSING' '  数据库   : 缺失'
}
Say "  audio    : $audioCount file(s)" "  音频文件 : $audioCount 个"
Say "  total    : $totalMB MB" "  总计     : $totalMB MB"
Say "  location : $(Ascii $Target)" "  位置     : $Target"

# ---------- 6. 抢救导入前那批素材 ----------
# 场景：先在新环境用 App 加了自己的素材，再来导入旧数据。整体替换会让那批素材的
# 数据库记录消失（文件还在备份里）。这里把它们挑出来单独放一处，用户拖回 App 重导即可。
if ($bak -and (Test-Path (Join-Path $bak 'audios'))) {
  $bakAudio = Join-Path $bak 'audios'
  $newAudio = Join-Path $Target 'audios'
  $rescued = @()
  foreach ($f in Get-ChildItem $bakAudio -Recurse -File) {
    $rel = $f.FullName.Substring($bakAudio.Length).TrimStart('\')
    if (-not (Test-Path (Join-Path $newAudio $rel))) { $rescued += $f }
  }
  if ($rescued.Count -gt 0) {
    New-Item -ItemType Directory -Force -Path $RescueDir | Out-Null
    foreach ($f in $rescued) {
      $dstFile = Join-Path $RescueDir $f.Name
      if (-not (Test-Path $dstFile)) { Copy-Item $f.FullName $dstFile -Force }
    }
    SayBlank
    Say "$($rescued.Count) media file(s) existed only in the old library. Copied to:" "注意：有 $($rescued.Count) 个素材只存在于导入前的库里，已复制到："
    Say "  $(Ascii $RescueDir)" "  $RescueDir"
    Say 'Re-import them in the app (Add -> From local file) to get them back.' '这些文件需要你在 App 里「添加 → 从本地文件」重新导入一次，才会回到素材列表。'
    Say '(Originals stay in the backup folder, nothing is lost.)' '（原文件同时保留在备份目录里，不会丢）'
  }
}

# ---------- 7. 只保留最近一份 appdata.bak ----------
# 每导入一次就多一个 appdata.bak-时间戳，几次下来占几百 MB。留最新一份足够回退。
$bakRoot = Split-Path -Parent $Target
$bakName = [IO.Path]::GetFileName($Target)
$baks = @(Get-ChildItem -LiteralPath $bakRoot -Directory -Filter "$bakName.bak-*" -ErrorAction SilentlyContinue |
          Sort-Object LastWriteTime -Descending)
if ($baks.Count -gt 1) {
  $drop = @($baks | Select-Object -Skip 1)
  $freed = 0
  foreach ($d in $drop) {
    $freed += [math]::Round((((Get-ChildItem $d.FullName -Recurse -File -ErrorAction SilentlyContinue) |
                              Measure-Object Length -Sum).Sum) / 1MB, 1)
    Remove-Item -LiteralPath $d.FullName -Recurse -Force -ErrorAction SilentlyContinue
  }
  SayBlank
  Say "Removed $($drop.Count) old backup(s), ~$freed MB. Kept: $(Ascii $baks[0].Name)" "已清理 $($drop.Count) 份旧备份（约 $freed MB），只保留 $($baks[0].Name)"
}

# ---------- 8. 素材目录：顺带自动入库 ----------
# 素材不是 appdata 的一部分，硬拷进 audios 只会在库里留下没有记录的文件（App 看不到），
# 所以这里不复制文件，而是带 ECHO_LOOP_IMPORT_MATERIALS=1 启动 App，让它启动后
# 自己扫目录、走完整的入库流程（和弹窗里「读取素材目录」是同一条链路，重复项自动跳过）。
$matDir = Join-Path $proj '我的补充\素材\生成'
$matCount = 0
if (Test-Path -LiteralPath $matDir) {
  $matCount = @(Get-ChildItem -LiteralPath $matDir -File -ErrorAction SilentlyContinue).Count
}

$exe = @(
  (Join-Path $proj 'build\windows\x64\runner\Release\echo_loop.exe'),
  (Join-Path $proj 'App\echo_loop.exe')
) | Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1

$appStarted = $false
if ($matCount -gt 0) {
  SayBlank
  Say "Materials folder: $matCount file(s) at $(Ascii $matDir)" "素材目录里有 $matCount 个文件（$matDir）"
  Say 'Importing them now, by the app itself (not part of appdata).' "这些素材不在 appdata 里，改由 App 启动时自动入库。"
  if ($exe) {
    $env:ECHO_LOOP_DATA_DIR = $Target
    $env:ECHO_LOOP_IMPORT_MATERIALS = '1'
    Start-Process -FilePath $exe -WorkingDirectory (Split-Path -Parent $exe) | Out-Null
    $appStarted = $true
    Say 'App started; materials are being imported in the background.' "已启动 App，素材正在后台导入。"
    Say "Result log: $(Ascii (Join-Path $proj '素材导入日志.txt'))" "导入结果见项目根目录的「素材导入日志.txt」。"
  } else {
    Say 'App exe not found. Start it, then Library -> + -> "Read materials folder".' "没找到 App 可执行文件，请手动启动后到 素材库 → ＋ →「读取素材目录」导入。"
  }
}

SayBlank
if ($appStarted) {
  Say 'Done. The app is running.' "全部完成，App 已启动。"
} else {
  Say 'Next: double-click "启动Echo-Loop.bat" to start.' "接下来双击「启动Echo-Loop.bat」即可。"
}
Say "Full Chinese log: $(Ascii $logPath)" "完整中文日志：$logPath"