# 数据备份 / 恢复（手工可回退）
# 用法：
#   pwsh -File 本地适配\备份恢复.ps1 -Mode Backup            # 备份当前 appdata
#   pwsh -File 本地适配\备份恢复.ps1 -Mode List               # 列出所有备份
#   pwsh -File 本地适配\备份恢复.ps1 -Mode Restore            # 从最新备份恢复
#   pwsh -File 本地适配\备份恢复.ps1 -Mode Restore -From "数据备份\appdata-20261203-130000.zip"
#   pwsh -File 本地适配\备份恢复.ps1 -Mode Restore -Index 2    # 恢复列表中的第 2 个
# 说明：
#   - 备份是 zip，放在 <项目>\数据备份\，可以直接拷到 U 盘或另一台电脑
#   - 恢复前会先把当前 appdata 改名成 appdata.bak-时间戳，恢复错了能退回来
#   - 全程会先关掉运行中的 Echo Loop，避免数据库被占用

param(
  [ValidateSet('Backup', 'Restore', 'List', 'Status', 'CleanBak', 'ImportMaterials', 'OpenDir', 'RestoreMother')]
  [string]$Mode = 'Backup',
  [string]$Source = '',
  [string]$From = '',
  [int]$Index = 0,
  [string]$BackupDir = '',
  # 母本目录（和数据同步.ps1 保持一致）
  [string]$MotherRoot = 'D:\EchoLoopDataBackup',
  [int]$KeepBackups = 20
)

$ErrorActionPreference = 'Stop'
$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$proj = Split-Path -Parent $here
if (-not $Source) { $Source = Join-Path $proj 'appdata' }
if (-not $BackupDir) { $BackupDir = Join-Path $proj '数据备份' }
New-Item -ItemType Directory -Force -Path $BackupDir | Out-Null

# 输出约定：控制台只打英文 ASCII（中文在 cmd 里会重影），中文原文进 备份恢复日志.txt
$logPath = Join-Path $proj '备份恢复日志.txt'
function Ascii($text) { if ($null -eq $text) { return '' } ; return ($text -replace '[^\x20-\x7E]', '?') }
function Say($en, $zh) {
  [Console]::Out.WriteLine((Ascii $en))
  [Console]::Out.Flush()
  if ($zh) { try { Add-Content -LiteralPath $logPath -Value ("[{0}] {1}" -f (Get-Date -Format 'HH:mm:ss'), $zh) -Encoding utf8 } catch { } }
}
function SayBlank() { Say '' '' }

function Close-App {
  $procs = Get-CimInstance Win32_Process -Filter "Name='echo_loop.exe'" -ErrorAction SilentlyContinue
  if ($procs) {
    Say "Closing running Echo Loop ($(@($procs).Count) process)..." "关闭运行中的 Echo Loop（$(@($procs).Count) 个进程）..."
    $procs | ForEach-Object { Invoke-CimMethod -InputObject $_ -MethodName Terminate -ErrorAction SilentlyContinue | Out-Null }
    Start-Sleep -Seconds 2
  }
}

function Get-Backups {
  Get-ChildItem $BackupDir -Filter 'appdata-*.zip' -File -ErrorAction SilentlyContinue |
    Sort-Object LastWriteTime -Descending
}

switch ($Mode) {
  'List' {
    $items = Get-Backups
    if (-not $items) { Say "No backups yet. Folder: $BackupDir" "还没有备份。备份目录：$BackupDir"; exit 0 }
    Say "Backup folder: $BackupDir" "备份目录：$BackupDir"
    $i = 1
    foreach ($it in $items) {
      "{0,2}.  {1}   {2,8:N1} MB" -f $i, $it.Name, ($it.Length / 1MB)
      $i++
    }
  }

  'Backup' {
    if (-not (Test-Path $Source)) { Say "Nothing to back up: $Source" "没有可备份的数据：$Source"; exit 1 }
    Close-App
    $stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
    $dest = Join-Path $BackupDir "appdata-$stamp.zip"
    $files = (Get-ChildItem $Source -Recurse -File | Measure-Object).Count
    Say "Packing $files file(s) ..." "正在打包 $files 个文件 ..."
    Compress-Archive -Path (Join-Path $Source '*') -DestinationPath $dest -CompressionLevel Optimal -Force
    $size = (Get-Item $dest).Length / 1MB
    SayBlank
    Say ("Backup done: {0} ({1:N1} MB)" -f $dest, $size) ("备份完成：{0}（{1:N1} MB）" -f $dest, $size)
    Say "Total $((Get-Backups).Count) backup(s)." "共 $((Get-Backups).Count) 个备份。"

    # 只留最近 $KeepBackups 份，老的自动作废，免得越攒越多
    $all = @(Get-Backups)
    if ($all.Count -gt $KeepBackups) {
      $drop = @($all | Select-Object -Skip $KeepBackups)
      foreach ($old in $drop) { Remove-Item -LiteralPath $old.FullName -Force -ErrorAction SilentlyContinue }
      Say "Pruned $($drop.Count) old backup(s), keep newest $KeepBackups." "已清理 $($drop.Count) 份旧备份，只保留最近 $KeepBackups 份。"
    }
  }

  'Restore' {
    $items = @(Get-Backups)
    if ($items.Count -eq 0) { Say "No backup to restore. Folder: $BackupDir" "没有备份可恢复。备份目录：$BackupDir"; exit 1 }

    if ($From) {
      if (-not (Test-Path $From)) { Say "Backup file not found: $From" "找不到备份文件：$From"; exit 1 }
      $zip = Get-Item $From
    } elseif ($Index -gt 0 -and $Index -le $items.Count) {
      $zip = $items[$Index - 1]
    } else {
      $zip = $items[0]
    }

    $zipMB = [math]::Round($zip.Length / 1MB, 1)
    Say "Restoring from $($zip.Name) ($zipMB MB, $($zip.LastWriteTime))" "准备从备份恢复：$($zip.Name)（$zipMB MB，$($zip.LastWriteTime)）"

    Close-App

    # 当前数据先整体挪走，恢复错了手工改回名字即可
    $bak = $null
    if (Test-Path $Source) {
      $stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
      $bak = "$Source.bak-$stamp"
      Say "Current data moved to: $bak" "当前数据已移到：$bak"
      Move-Item -LiteralPath $Source -Destination $bak -Force
    }
    New-Item -ItemType Directory -Force -Path $Source | Out-Null

    Add-Type -AssemblyName System.IO.Compression.FileSystem
    [System.IO.Compression.ZipFile]::ExtractToDirectory($zip.FullName, $Source)

    $db = Join-Path $Source 'echo_loop.db'
    $audioDir = Join-Path $Source 'audios'
    $audioCount = if (Test-Path $audioDir) { (Get-ChildItem $audioDir -Recurse -File | Measure-Object).Count } else { 0 }

    SayBlank
    Say "Restore finished:" "恢复完成："
    Say ("  database : " + $(if (Test-Path $db) { 'imported' } else { 'MISSING' })) ("  数据库   : " + $(if (Test-Path $db) { '已恢复' } else { '缺失' }))
    Say "  audio    : $audioCount file(s)" "  音频文件 : $audioCount 个"
    Say "  location : $Source" "  位置     : $Source"
    if ($bak) {
      SayBlank
      Say "If the restored data is wrong, rename the folder back:" "如果恢复的内容不对，把上面那行目录改名回来即可："
      Say "  Remove-Item '$Source' -Recurse -Force" "  Remove-Item '$Source' -Recurse -Force"
      Say "  Rename-Item '$bak' 'appdata'" "  Rename-Item '$bak' 'appdata'"
    }
  }

  # 一览：数据在哪、多大、有几份备份、母本是否最新、素材目录有几个文件
  'Status' {
    $db = Join-Path $Source 'echo_loop.db'
    $audioDir = Join-Path $Source 'audios'
    $files = @(Get-ChildItem $Source -Recurse -File -ErrorAction SilentlyContinue)
    $sizeMB = [math]::Round((($files | Measure-Object Length -Sum).Sum) / 1MB, 1)
    $audioCount = @(Get-ChildItem $audioDir -Recurse -File -ErrorAction SilentlyContinue).Count

    $bakRoot = Split-Path -Parent $Source
    $bakName = [IO.Path]::GetFileName($Source)
    $oldBaks = @(Get-ChildItem -LiteralPath $bakRoot -Directory -Filter "$bakName.bak-*" -ErrorAction SilentlyContinue |
                 Sort-Object LastWriteTime -Descending)
    $oldBakMB = [math]::Round(((($oldBaks | ForEach-Object { Get-ChildItem $_.FullName -Recurse -File -ErrorAction SilentlyContinue } |
                              Measure-Object Length -Sum).Sum)) / 1MB, 1)

    $items = @(Get-Backups)
    $snap = Join-Path (Join-Path $MotherRoot '数据') 'appdata.zip'

    Say 'Data status' '数据状态'
    Say "  data dir   : $(Ascii $Source)" "  数据目录   : $Source"
    Say ("  size       : {0} MB / {1} file(s), audio {2}" -f $sizeMB, $files.Count, $audioCount) ("  大小       : {0} MB / {1} 个文件，音频 {2} 个" -f $sizeMB, $files.Count, $audioCount)
    Say ("  database   : " + $(if (Test-Path $db) { '{0:N2} MB' -f ((Get-Item $db).Length / 1MB) } else { 'MISSING' })) ("  数据库     : " + $(if (Test-Path $db) { '{0:N2} MB' -f ((Get-Item $db).Length / 1MB) } else { '缺失' }))
    Say ("  backups    : {0} in project folder (keep {1})" -f $items.Count, $KeepBackups) ("  项目内备份 : {0} 份（保留 {1} 份）" -f $items.Count, $KeepBackups)
    if ($items.Count -gt 0) { Say "  latest     : $(Ascii $items[0].Name)  $([math]::Round($items[0].Length/1MB,1)) MB" "  最新一份   : $($items[0].Name)  $([math]::Round($items[0].Length/1MB,1)) MB" }
    if (Test-Path $snap) {
      Say "  mother copy: $(Ascii $snap)  $([math]::Round((Get-Item $snap).Length/1MB,1)) MB  $((Get-Item $snap).LastWriteTime)" "  母本快照   : $snap  $([math]::Round((Get-Item $snap).Length/1MB,1)) MB  $((Get-Item $snap).LastWriteTime)"
    } else {
      Say "  mother copy: not created yet ($(Ascii $MotherRoot))" "  母本快照   : 还没有（$MotherRoot）"
    }
    Say ("  old copies : {0} appdata.bak-* ({1} MB), kept 1" -f $oldBaks.Count, $oldBakMB) ("  旧数据副本 : {0} 份 appdata.bak-*（{1} MB），只留 1 份" -f $oldBaks.Count, $oldBakMB)

    $matDir = Join-Path $proj '我的补充\素材\生成'
    $matCount = if (Test-Path -LiteralPath $matDir) { @(Get-ChildItem -LiteralPath $matDir -File -ErrorAction SilentlyContinue).Count } else { 0 }
    Say "  materials  : $matCount file(s) in $(Ascii $matDir)" "  素材目录   : $matCount 个文件（$matDir）"
    Say '  Tip: menu 8 imports the materials folder into the app library.' '  提示：菜单 8 可把素材目录一次性导入 App 素材库（归入「我的素材」合集）。'
  }

  # 只保留最近一份 appdata.bak-*（导入数据会不断产生）
  'CleanBak' {
    $bakRoot = Split-Path -Parent $Source
    $bakName = [IO.Path]::GetFileName($Source)
    $baks = @(Get-ChildItem -LiteralPath $bakRoot -Directory -Filter "$bakName.bak-*" -ErrorAction SilentlyContinue |
              Sort-Object LastWriteTime -Descending)
    if ($baks.Count -le 1) {
      Say "Nothing to clean. appdata.bak copies: $($baks.Count)" "没有需要清理的，appdata.bak 只剩 $($baks.Count) 份。"
      exit 0
    }
    $freed = 0.0
    foreach ($d in @($baks | Select-Object -Skip 1)) {
      $freed += [math]::Round((((Get-ChildItem $d.FullName -Recurse -File -ErrorAction SilentlyContinue) |
                                Measure-Object Length -Sum).Sum) / 1MB, 1)
      Remove-Item -LiteralPath $d.FullName -Recurse -Force -ErrorAction SilentlyContinue
    }
    Say ("Removed {0} old copy(ies), ~{1} MB. Kept: {2}" -f ($baks.Count - 1), $freed, (Ascii $baks[0].Name)) ("已清理 {0} 份旧副本，约 {1} MB；保留 {2}" -f ($baks.Count - 1), $freed, $baks[0].Name)
  }

  # 从母本快照恢复（母本路径含中文，在这里拼，bat 只传模式）
  'RestoreMother' {
    $snap = Join-Path (Join-Path $MotherRoot '数据') 'appdata.zip'
    if (-not (Test-Path -LiteralPath $snap)) {
      Say "Mother snapshot not found: $(Ascii $snap)" "没有母本快照：$snap"
      exit 1
    }
    $From = $snap
    $zip = Get-Item -LiteralPath $snap
    $zipMB = [math]::Round($zip.Length / 1MB, 1)
    Say "Restoring from mother copy: $($zip.Name) ($zipMB MB, $($zip.LastWriteTime))" "准备从母本恢复：$($zip.Name)（$zipMB MB，$($zip.LastWriteTime)）"
    Close-App
    $bak = $null
    if (Test-Path $Source) {
      $stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
      $bak = "$Source.bak-$stamp"
      Say "Current data moved to: $bak" "当前数据已移到：$bak"
      Move-Item -LiteralPath $Source -Destination $bak -Force
    }
    New-Item -ItemType Directory -Force -Path $Source | Out-Null
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    [System.IO.Compression.ZipFile]::ExtractToDirectory($zip.FullName, $Source)
    $db = Join-Path $Source 'echo_loop.db'
    $audioDir = Join-Path $Source 'audios'
    $audioCount = @(Get-ChildItem $audioDir -Recurse -File -ErrorAction SilentlyContinue).Count
    SayBlank
    Say 'Restore finished:' '恢复完成：'
    Say ("  database : " + $(if (Test-Path $db) { 'imported' } else { 'MISSING' })) ("  数据库   : " + $(if (Test-Path $db) { '已恢复' } else { '缺失' }))
    Say "  audio    : $audioCount file(s)" "  音频文件 : $audioCount 个"
    Say "  location : $Source" "  位置     : $Source"
    if ($bak) {
      SayBlank
      Say 'If the restored data is wrong, rename the folder back:' '如果恢复的内容不对，把上面那行目录改名回来即可：'
      Say "  Remove-Item '$Source' -Recurse -Force" "  Remove-Item '$Source' -Recurse -Force"
      Say "  Rename-Item '$bak' 'appdata'" "  Rename-Item '$bak' 'appdata'"
    }
  }

  # 在资源管理器里打开备份目录（路径含中文，放在 ps1 里省得 bat 拼）
  'OpenDir' {
    if (-not (Test-Path -LiteralPath $BackupDir)) {
      New-Item -ItemType Directory -Force -Path $BackupDir | Out-Null
    }
    Start-Process explorer.exe -ArgumentList $BackupDir | Out-Null
    Say "Opened: $(Ascii $BackupDir)" "已打开：$BackupDir"
  }

  # 带自动入库参数启动 App：把 <项目>\我的补充\素材\生成 里的音频扫进素材库
  'ImportMaterials' {
    $matDir = Join-Path $proj '我的补充\素材\生成'
    $matCount = if (Test-Path -LiteralPath $matDir) { @(Get-ChildItem -LiteralPath $matDir -File -ErrorAction SilentlyContinue).Count } else { 0 }
    if ($matCount -eq 0) {
      Say "Materials folder is empty: $(Ascii $matDir)" "素材目录是空的：$matDir"
      exit 1
    }
    $exe = @(
      (Join-Path $proj 'build\windows\x64\runner\Release\echo_loop.exe'),
      (Join-Path $proj 'App\echo_loop.exe')
    ) | Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1
    if (-not $exe) {
      Say 'App exe not found. Start the app, then Library -> + -> "Read materials folder".' '没找到 App 可执行文件，请手动启动后到 素材库 → ＋ →「读取素材目录」导入。'
      exit 1
    }
    Say "Starting the app to import $matCount file(s) from $(Ascii $matDir) ..." "正在启动 App，导入 $matCount 个文件（$matDir）..."
    $env:ECHO_LOOP_DATA_DIR = $Source
    $env:ECHO_LOOP_IMPORT_MATERIALS = '1'
    Start-Process -FilePath $exe -WorkingDirectory (Split-Path -Parent $exe) | Out-Null
    Say "Result: $(Ascii (Join-Path $proj '素材导入日志.txt'))" "导入结果见：$(Join-Path $proj '素材导入日志.txt')"
  }
}
