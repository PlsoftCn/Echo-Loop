# 离线导出到 U 盘 / 移动硬盘（无网络时用）
# 用法：
#   pwsh -File 本地适配\导出到U盘.ps1 -Target E:\Echo-Loop-Migrate
#   pwsh -File 本地适配\导出到U盘.ps1 -Target E:\Echo-Loop-Migrate -WithFlutter
#
# 导出内容：
#   <Target>\Echo-Loop          源码（排除 build / .dart_tool，不含手册）
#   <Target>\tools\flutter      Flutter SDK（-WithFlutter 时才拷，约 3 GB）
#   <Target>\tools\nuget.exe    nuget 命令行
#   <Target>\Echo-Loop\.dev.env 密钥文件（从当前机器复制）
# 不导出：build\（8 GB 本机产物）、.dart_tool\（可重建）

param(
  [Parameter(Mandatory = $true)][string]$Target,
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
$excl = @('build', '.dart_tool')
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

$size = [math]::Round(((Get-ChildItem $Target -Recurse -File -ErrorAction SilentlyContinue | Measure-Object Length -Sum).Sum) / 1GB, 2)
Write-Host ''
Write-Host "导出完成：$Target，共 $size GB"
Write-Host '新电脑上的操作见 本地适配\迁移说明.md 第二部分。'
