# 以管理员身份执行一次构建：当前非提权进程没有「创建符号链接」特权，
# flutter 重建 .plugin_symlinks 时会失败（errno 2）。
# 提权后会把这些符号链接一次性建好，之后非提权的普通构建可以复用。
$ErrorActionPreference = 'Continue'
$proj = 'D:\GtHbProj\Echo-Loop'
Set-Location $proj

$env:PATH = "D:\GtHbProj\tools;D:\GtHbProj\tools\flutter\bin;$env:PATH"
$env:PUB_HOSTED_URL = 'https://pub.flutter-io.cn'
$env:FLUTTER_STORAGE_BASE_URL = 'https://storage.flutter-io.cn'
$env:ECHO_LOOP_DATA_DIR = Join-Path $proj 'appdata'

$log = Join-Path $proj 'update_logs\build_elevated.log'
"=== 提权构建开始 $(Get-Date -Format 'HH:mm:ss') ===" | Out-File $log -Encoding utf8

# 先让 flutter 自己生成符号链接（pub get 会重建）
& flutter pub get *>&1 | Tee-Object -FilePath $log -Append | Out-Null
& flutter build windows --release --dart-define-from-file=.dev.env *>&1 | Tee-Object -FilePath $log -Append | Out-Null
$code = $LASTEXITCODE
"=== 退出码 $code $(Get-Date -Format 'HH:mm:ss') ===" | Tee-Object -FilePath $log -Append
exit $code
