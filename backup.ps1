# ASCII 入口：让「备份恢复.bat」不必在批处理里写中文路径。
# 用法：backup.ps1 <动作> [序号]
#   1 备份  2 列表  3 恢复最新  4 按序号恢复  5 打开备份目录
#   6 同步母本  7 状态  8 素材入库  9 清理旧 appdata.bak  R 从母本恢复
param(
  [string]$Action = '7',
  [string]$Index = ''
)

$impl = Join-Path $PSScriptRoot '本地适配\备份恢复.ps1'
$sync = Join-Path $PSScriptRoot '本地适配\数据同步.ps1'
if (-not (Test-Path -LiteralPath $impl)) {
  Write-Host 'Missing: 本地适配\备份恢复.ps1'
  exit 1
}

switch ($Action.ToUpper()) {
  '1' { & $impl -Mode Backup }
  '2' { & $impl -Mode List }
  '3' { & $impl -Mode Restore }
  '4' {
    if (-not $Index) { & $impl -Mode List; exit 1 }
    & $impl -Mode Restore -Index ([int]$Index)
  }
  '5' { & $impl -Mode OpenDir }
  '6' { & $sync -Mode Sync }
  '7' { & $impl -Mode Status }
  '8' { & $impl -Mode ImportMaterials }
  '9' { & $impl -Mode CleanBak }
  'R' { & $impl -Mode RestoreMother }
  default {
    Write-Host "Unknown action: $Action"
    exit 1
  }
}
exit $LASTEXITCODE
