# 新电脑首次部署（幂等，可重复执行）
# 用法：pwsh -File 本地适配\新电脑部署.ps1
#       pwsh -File 本地适配\新电脑部署.ps1 -FlutterRoot 'E:\flutter'
# 前提：已装 Visual Studio（2019 或 2022）的「使用 C++ 的桌面开发」工作负载 + Windows SDK。

param(
  [string]$FlutterRoot = 'D:\GtHbProj\tools\flutter',
  [string]$ToolsDir = 'D:\GtHbProj\tools'
)

$ErrorActionPreference = 'Stop'
$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$proj = Split-Path -Parent $here
Set-Location $proj

Write-Host "项目目录: $proj"

# 1. Flutter SDK
if (-not (Test-Path (Join-Path $FlutterRoot 'bin\flutter.bat'))) {
  Write-Warning "未找到 Flutter SDK：$FlutterRoot"
  Write-Host '两种做法（任选其一）：'
  Write-Host '  A. 从旧电脑整个复制 tools\flutter 目录（约 3 GB），保持路径一致最省事'
  Write-Host '  B. 自行下载 3.50.1 稳定版后解压，然后用 -FlutterRoot 指定新路径'
  Write-Host '     镜像地址: https://storage.flutter-io.cn/flutter_infra_release/releases/stable/windows/flutter_windows_3.50.1-stable.zip'
  exit 1
}

$env:PATH = "$ToolsDir;$FlutterRoot\bin;$env:PATH"
$env:PUB_HOSTED_URL = 'https://pub.flutter-io.cn'
$env:FLUTTER_STORAGE_BASE_URL = 'https://storage.flutter-io.cn'

# 2. 环境自检
Write-Host '--- flutter doctor ---'
& flutter doctor
if ($LASTEXITCODE -ne 0) { Write-Warning 'flutter doctor 有未通过项，见上面输出（Android/Chrome 未通过不影响 Windows 桌面版）' }

# 3. 依赖 + 本地适配 + nuget
Write-Host '--- flutter pub get ---'
& flutter pub get
& pwsh -File (Join-Path $here 'apply_local_fixes.ps1')

# 4. .dev.env 检查（不进 git，需要手工从旧电脑复制）
$envFile = Join-Path $proj '.dev.env'
if (-not (Test-Path $envFile)) {
  Copy-Item (Join-Path $proj '.dev.env.template') $envFile -Force
  Write-Warning '已从模板生成 .dev.env。若需要登录/云同步/订阅，请从旧电脑复制真实 .dev.env 覆盖它。'
}

# 5. 编译
Write-Host '--- flutter build windows --release ---'
& flutter build windows --release --dart-define-from-file=.dev.env
if ($LASTEXITCODE -ne 0) { Write-Warning '编译失败，见上面报错'; exit 1 }

Write-Host ''
Write-Host '部署完成，双击「启动Echo-Loop.bat」即可运行。'
