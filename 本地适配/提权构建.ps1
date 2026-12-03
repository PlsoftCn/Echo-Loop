# 以管理员身份执行一次构建：当前非提权进程没有「创建符号链接」特权，
# flutter 重建 .plugin_symlinks 时会失败（errno 2）。
# 提权后会把这些符号链接一次性建好，之后非提权的普通构建可以复用。
# 路径全部相对推导，整个文件夹搬到别处仍可用。
$ErrorActionPreference = 'Continue'
$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$proj = Split-Path -Parent $here
$tools = Join-Path (Split-Path -Parent $proj) 'tools'
Set-Location $proj

$env:PATH = "$tools;$tools\flutter\bin;$env:PATH"
$env:PUB_HOSTED_URL = 'https://pub.flutter-io.cn'
$env:FLUTTER_STORAGE_BASE_URL = 'https://storage.flutter-io.cn'
$env:ECHO_LOOP_DATA_DIR = Join-Path $proj 'appdata'

$logDir = Join-Path $proj 'update_logs'
New-Item -ItemType Directory -Force -Path $logDir | Out-Null
$log = Join-Path $logDir 'build_elevated.log'
"=== 提权构建开始 $(Get-Date -Format 'HH:mm:ss')  项目=$proj ===" | Out-File $log -Encoding utf8

# 先让 flutter 自己生成符号链接（pub get 会重建）
& flutter pub get *>&1 | Tee-Object -FilePath $log -Append | Out-Null
& flutter build windows --release --dart-define-from-file=.dev.env *>&1 | Tee-Object -FilePath $log -Append | Out-Null
$code = $LASTEXITCODE
"=== 退出码 $code $(Get-Date -Format 'HH:mm:ss') ===" | Tee-Object -FilePath $log -Append
Write-Host ''
if ($code -eq 0) { Write-Host '构建成功，新 exe 已就位。' } else { Write-Host "构建失败（退出码 $code），日志：$log" }
exit $code
