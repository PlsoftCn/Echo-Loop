# 便携包更新：下载 GitHub Release 里的新包 → 替换 App\ → 启动。不编译、不需要任何工具链。
# 用法：
#   pwsh -File 本地适配\便携更新.ps1                 # 联网取最新
#   pwsh -File 本地适配\便携更新.ps1 -ZipPath D:\新包.zip   # 手动指定本地包
#   pwsh -File 本地适配\便携更新.ps1 -Force           # 版本号相同也覆盖
param(
  [string]$Repo = 'PlsoftCn/Echo-Loop',
  [string]$ZipPath = '',
  [switch]$Force
)

$ErrorActionPreference = 'Stop'
# 本机可能没装 PowerShell 7（没有 pwsh）：起子进程时复用当前宿主，避免 CommandNotFoundException
$PSHostExe = (Get-Process -Id $PID -ErrorAction SilentlyContinue).Path
if (-not $PSHostExe) {
  $PSHostExe = if ($PSVersionTable.PSEdition -eq 'Core') { Join-Path $PSHOME 'pwsh.exe' } else { Join-Path $PSHOME 'powershell.exe' }
}
$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$root = Split-Path -Parent $here
$app = Join-Path $root 'App'
$verFile = Join-Path $root 'VERSION.txt'
$localVer = if (Test-Path $verFile) { (Get-Content $verFile -TotalCount 1).Trim() } else { 'unknown' }

function Stop-App {
  $p = Get-CimInstance Win32_Process -Filter "Name='echo_loop.exe'" -ErrorAction SilentlyContinue
  if ($p) {
    Write-Host '正在关闭 Echo Loop ...'
    $p | ForEach-Object { Invoke-CimMethod -InputObject $_ -MethodName Terminate -ErrorAction SilentlyContinue | Out-Null }
    Start-Sleep -Seconds 2
  }
}

function Start-App {
  $exe = Join-Path $app 'echo_loop.exe'
  if (Test-Path $exe) {
    & $PSHostExe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $here '启动App.ps1') -ExePath $exe | Out-Null
    Write-Host '已启动。'
  }
  else { Write-Host "没找到 $exe" }
}

Write-Host "当前版本：$localVer"

# ---------- 1. 拿到包 ----------
$tmp = Join-Path ([IO.Path]::GetTempPath()) ('echoloop-portable-' + [guid]::NewGuid().ToString('N').Substring(0, 6))
New-Item -ItemType Directory -Force -Path $tmp | Out-Null

if ($ZipPath) {
  if (-not (Test-Path $ZipPath)) { Write-Host "包不存在：$ZipPath"; exit 1 }
  Copy-Item $ZipPath (Join-Path $tmp 'pkg.zip') -Force
  Write-Host "使用本地包：$ZipPath"
} else {
  Write-Host "查询 GitHub Release：$Repo"
  $api = "https://api.github.com/repos/$Repo/releases/latest"
  try {
    $rel = Invoke-RestMethod -Uri $api -Headers @{ 'User-Agent' = 'echo-loop-portable' } -TimeoutSec 25
  } catch {
    Write-Host '取不到 Release 信息（网络不通或仓库没有发布包）。'
    Write-Host '可以手动下载 zip 后执行：pwsh -File 本地适配\便携更新.ps1 -ZipPath <下载的.zip>'
    exit 1
  }
  $tag = $rel.tag_name
  Write-Host "线上最新：$tag"
  if ($tag -eq $localVer -and -not $Force) {
    Write-Host '已是最新版本，无需更新。'
    Start-App
    exit 0
  }
  $asset = $rel.assets | Where-Object { $_.name -like '*.zip' } | Select-Object -First 1
  if (-not $asset) { Write-Host '这个 Release 没有 zip 附件。'; exit 1 }
  Write-Host "正在下载 $($asset.name) （$([math]::Round($asset.size/1MB,1)) MB）..."
  Invoke-WebRequest -Uri $asset.browser_download_url -OutFile (Join-Path $tmp 'pkg.zip') -UseBasicParsing -TimeoutSec 600
  Set-Content -LiteralPath (Join-Path $tmp 'newver.txt') -Value $tag -Encoding ascii
}

# ---------- 2. 关 App、解压、替换 ----------
Stop-App
Write-Host '正在解压 ...'
$expand = Join-Path $tmp 'x'
Expand-Archive -LiteralPath (Join-Path $tmp 'pkg.zip') -DestinationPath $expand -Force

# 包里可能多一层目录
$srcApp = Get-ChildItem $expand -Directory | Where-Object { Test-Path (Join-Path $_.FullName 'App\echo_loop.exe') }
if ($srcApp) { $srcApp = Join-Path $srcApp.FullName 'App' }
elseif (Test-Path (Join-Path $expand 'App\echo_loop.exe')) { $srcApp = Join-Path $expand 'App' }
else { Write-Host '包结构不对：里面没有 App\echo_loop.exe'; exit 1 }

if (Test-Path $app) {
  $bak = Join-Path $root ('App.bak-' + (Get-Date -Format 'yyyyMMdd-HHmmss'))
  Write-Host "旧版本改名保留 -> $(Split-Path -Leaf $bak)"
  Move-Item -LiteralPath $app -Destination $bak -Force
}
New-Item -ItemType Directory -Force -Path $app | Out-Null
$rc = robocopy $srcApp $app /E /NFL /NDL /NJH /NJS /NP
if ($rc -ge 8) { Write-Host "复制失败（robocopy $rc）"; exit 1 }

# 解除 MOTW 锁定，否则新 exe 会被 SmartScreen 拦
Write-Host '正在解除文件锁定 ...'
Get-ChildItem $app -Recurse -File | Unblock-File -ErrorAction SilentlyContinue

# ---------- 3. 版本号 + 收尾 ----------
$newverFile = Join-Path $tmp 'newver.txt'
if (Test-Path $newverFile) {
  $v = (Get-Content $newverFile -TotalCount 1).Trim()
  Set-Content -LiteralPath $verFile -Value "$v`n$(Get-Date -Format 'yyyy-MM-dd HH:mm')`nportable" -Encoding utf8
}
Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue

Write-Host ''
Write-Host '更新完成。'
Start-App