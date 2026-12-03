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
  [ValidateSet('Backup', 'Restore', 'List')]
  [string]$Mode = 'Backup',
  [string]$Source = '',
  [string]$From = '',
  [int]$Index = 0,
  [string]$BackupDir = ''
)

$ErrorActionPreference = 'Stop'
$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$proj = Split-Path -Parent $here
if (-not $Source) { $Source = Join-Path $proj 'appdata' }
if (-not $BackupDir) { $BackupDir = Join-Path $proj '数据备份' }
New-Item -ItemType Directory -Force -Path $BackupDir | Out-Null

function Close-App {
  $procs = Get-CimInstance Win32_Process -Filter "Name='echo_loop.exe'" -ErrorAction SilentlyContinue
  if ($procs) {
    Write-Host "关闭运行中的 Echo Loop（$($procs.Count) 个进程）..."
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
    if (-not $items) { Write-Host "还没有备份。备份目录：$BackupDir"; exit 0 }
    Write-Host "备份目录：$BackupDir"
    $i = 1
    foreach ($it in $items) {
      "{0,2}.  {1}   {2,8:N1} MB" -f $i, $it.Name, ($it.Length / 1MB)
      $i++
    }
  }

  'Backup' {
    if (-not (Test-Path $Source)) { Write-Host "没有可备份的数据：$Source"; exit 1 }
    Close-App
    $stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
    $dest = Join-Path $BackupDir "appdata-$stamp.zip"
    $files = (Get-ChildItem $Source -Recurse -File | Measure-Object).Count
    Write-Host "正在打包 $files 个文件 ..."
    Compress-Archive -Path (Join-Path $Source '*') -DestinationPath $dest -CompressionLevel Optimal -Force
    $size = (Get-Item $dest).Length / 1MB
    Write-Host ''
    Write-Host ('备份完成：{0}（{1:N1} MB）' -f $dest, $size)
    Write-Host "共 $((Get-Backups).Count) 个备份。"
  }

  'Restore' {
    $items = @(Get-Backups)
    if ($items.Count -eq 0) { Write-Host "没有备份可恢复。备份目录：$BackupDir"; exit 1 }

    if ($From) {
      if (-not (Test-Path $From)) { Write-Host "找不到备份文件：$From"; exit 1 }
      $zip = Get-Item $From
    } elseif ($Index -gt 0 -and $Index -le $items.Count) {
      $zip = $items[$Index - 1]
    } else {
      $zip = $items[0]
    }

    $zipMB = [math]::Round($zip.Length / 1MB, 1)
    Write-Host "准备从备份恢复：$($zip.Name)（$zipMB MB，$($zip.LastWriteTime)）"

    Close-App

    # 当前数据先整体挪走，恢复错了手工改回名字即可
    $bak = $null
    if (Test-Path $Source) {
      $stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
      $bak = "$Source.bak-$stamp"
      Write-Host "当前数据已移到：$bak"
      Move-Item -LiteralPath $Source -Destination $bak -Force
    }
    New-Item -ItemType Directory -Force -Path $Source | Out-Null

    Add-Type -AssemblyName System.IO.Compression.FileSystem
    [System.IO.Compression.ZipFile]::ExtractToDirectory($zip.FullName, $Source)

    $db = Join-Path $Source 'echo_loop.db'
    $audioDir = Join-Path $Source 'audios'
    $audioCount = if (Test-Path $audioDir) { (Get-ChildItem $audioDir -Recurse -File | Measure-Object).Count } else { 0 }

    Write-Host ''
    Write-Host '恢复完成：'
    Write-Host ('  数据库   : ' + $(if (Test-Path $db) { '已恢复' } else { '缺失' }))
    Write-Host "  音频文件 : $audioCount 个"
    Write-Host "  位置     : $Source"
    if ($bak) {
      Write-Host ''
      Write-Host '如果恢复的内容不对，把上面那行目录改名回来即可：'
      Write-Host "  Remove-Item '$Source' -Recurse -Force"
      Write-Host "  Rename-Item '$bak' 'appdata'"
    }
  }
}
