# 离线导出到 U 盘 / 移动硬盘 / 本机固定目录（迁移用）
# 用法：
#   pwsh -File 本地适配\导出到U盘.ps1                  # 默认导到 D:\EchoLoopDataBackup
#   pwsh -File 本地适配\导出到U盘.ps1 -Target E:\Echo-Loop-Migrate
#   pwsh -File 本地适配\导出到U盘.ps1 -WithFlutter     # 连 Flutter SDK 一起（约 3 GB）
#
# 导出内容：
#   <Target>\Echo-Loop          源码（排除 build / .dart_tool，不含手册）
#   <Target>\我的补充           素材、代码补丁、笔记
#   <Target>\tools\nuget.exe    nuget 命令行
#   <Target>\tools\flutter      Flutter SDK（-WithFlutter 时才拷，约 3 GB）
#   <Target>\数据\appdata-*.zip 应用数据（数据库 + 音频 + 设置），新机器用它一键导入
#   <Target>\数据备份\*.zip     历史备份，一并带走
# 不导出：build\（8 GB 本机产物）、.dart_tool\（可重建）

param(
  # 留空则导到 D:\EchoLoopExport（D:\EchoLoopDataBackup 只放素材数据，不再放源码）
  [string]$Target = 'D:\EchoLoopExport',
  # 留空则取 <根目录>\tools\flutter
  [string]$FlutterRoot = '',
  # 留空则取 <根目录>\tools
  [string]$ToolsDir = '',
  [switch]$WithFlutter,
  # 保留 .git 历史（约多 100-200 MB，之后可在新机器直接 git pull）
  [switch]$KeepGit
)

$ErrorActionPreference = 'Stop'
$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$proj = Split-Path -Parent $here
$root = Split-Path -Parent $proj
if (-not $ToolsDir) { $ToolsDir = Join-Path $root 'tools' }
if (-not $FlutterRoot) { $FlutterRoot = Join-Path $ToolsDir 'flutter' }
$dst = Join-Path $Target 'Echo-Loop'

if (-not (Test-Path $Target)) { New-Item -ItemType Directory -Force -Path $Target | Out-Null }

Write-Host "导出源码 -> $dst"
# 这些是本机运行产物/数据，不随源码走（数据单独打包到 数据\ 下）
$excl = @('build', '.dart_tool', 'appdata', 'update_logs', '待重新导入', '数据备份')
$excl += (Get-ChildItem $proj -Directory -Filter 'appdata.bak-*' -ErrorAction SilentlyContinue | ForEach-Object { $_.Name })
if (-not $KeepGit) { $excl += '.git' }
$rc = robocopy $proj $dst /MIR /XD @excl /XF 部署与备份手册.md /NFL /NDL /NJH /NJS /NP
if ($rc -ge 8) { Write-Warning "robocopy 返回 $rc，可能有问题" }

# .dev.env 单独复制（robocopy 已包含，这里只做存在性提示）
$envFile = Join-Path $dst '.dev.env'
if (Test-Path $envFile) { Write-Host '  .dev.env 已包含' } else { Write-Warning '  源目录没有 .dev.env，新机器需自行生成或填写密钥' }

# 仓库外的「我的补充」：素材、代码补丁、笔记，一并带走
$myExtra = Join-Path $root '我的补充'
if (Test-Path $myExtra) {
  $dstExtra = Join-Path $Target '我的补充'
  Write-Host "导出我的补充 -> $dstExtra"
  robocopy $myExtra $dstExtra /MIR /NFL /NDL /NJH /NJS /NP | Out-Null
}

Write-Host '导出 tools'
$dstTools = Join-Path $Target 'tools'
New-Item -ItemType Directory -Force -Path $dstTools | Out-Null
foreach ($f in 'nuget.exe') {
  $src = Join-Path $ToolsDir $f
  if (Test-Path $src) { Copy-Item $src $dstTools -Force; Write-Host "  $f 已复制" }
}

if ($WithFlutter) {
  $dstFlutter = Join-Path $dstTools 'flutter'
  Write-Host "正在复制 Flutter SDK（约 3 GB，请耐心等待）..."
  $rc2 = robocopy $FlutterRoot $dstFlutter /MIR /NFL /NDL /NJH /NJS /NP
  if ($rc2 -ge 8) { Write-Warning "robocopy 返回 $rc2" }
  Write-Host '  Flutter SDK 复制完成'
} else {
  Write-Host '  跳过 Flutter SDK（需要时加 -WithFlutter，或在新机器单独下载）'
}

# ---------- 应用数据 ----------
# 数据的唯一母本在 D:\EchoLoopDataBackup\数据\（程序退出后自动同步）。
# 这里不重复打包 appdata，直接拷母本快照，避免出现"两份不一样的数据"。
$motherData = 'D:\EchoLoopDataBackup\数据'
$motherBak = 'D:\EchoLoopDataBackup\数据备份'
$dstData = Join-Path $Target '数据'

if (Test-Path $motherData) {
  Write-Host "复制数据母本 -> $dstData"
  New-Item -ItemType Directory -Force -Path $dstData | Out-Null
  robocopy $motherData $dstData /MIR /NFL /NDL /NJH /NJS /NP | Out-Null
  if (Test-Path $motherBak) {
    robocopy $motherBak (Join-Path $Target '数据备份') /MIR /NFL /NDL /NJH /NJS /NP | Out-Null
  }
  if (-not (Test-Path (Join-Path $dstData 'appdata.zip'))) {
    Write-Warning '母本里还没有 appdata.zip，先运行一次程序或执行 本地适配\数据同步.ps1'
  }
} else {
  Write-Warning "没找到数据母本：$motherData（跳过数据导出）"
}

$size = [math]::Round(((Get-ChildItem $Target -Recurse -File -ErrorAction SilentlyContinue | Measure-Object Length -Sum).Sum) / 1GB, 2)
Write-Host ''
Write-Host "导出完成：$Target，共 $size GB"
Write-Host '新电脑上的操作见 移植操作说明.md。'
