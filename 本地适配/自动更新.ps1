# 一键更新（被 一键更新.bat 调用，也可单独运行）
# 逻辑：关掉正在运行的 App → 拉取最新源码 → 重打本地补丁 → 重新编译 → 启动
# 特点：代码没变就跳过编译（2 秒完成）；编译失败自动回滚上一版可执行文件。
# 用法：pwsh -File 本地适配\自动更新.ps1
#       pwsh -File 本地适配\自动更新.ps1 -From origin    # 只从自己的 Fork 取
#       pwsh -File 本地适配\自动更新.ps1 -NoBuild        # 只拉代码不编译

param(
  # upstream = 项目原仓库（真·源头，默认）；origin = 自己的 Fork
  [ValidateSet('upstream', 'origin')]
  [string]$From = 'upstream',
  [string]$Branch = 'main',
  [string]$UpstreamUrl = 'https://github.com/echo-loop/Echo-Loop.git',
  [string]$FlutterRoot = '',
  [switch]$NoBuild,
  # 即使代码没变也强制重新编译（改过本地环境/想清一次产物时用）
  [switch]$Force
)

$ErrorActionPreference = 'Continue'
$here = $PSScriptRoot
$proj = Split-Path -Parent $here
$root = Split-Path -Parent $proj
$tools = Join-Path $root 'tools'
if (-not $FlutterRoot) { $FlutterRoot = Join-Path $tools 'flutter' }

$logDir = Join-Path $proj 'update_logs'
New-Item -ItemType Directory -Force -Path $logDir | Out-Null
$stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
$log = Join-Path $logDir "update-$stamp.log"

function Write-Log($msg) {
  $line = "[{0}] {1}" -f (Get-Date -Format 'HH:mm:ss'), $msg
  Write-Host $line
  Add-Content -LiteralPath $log -Value $line -Encoding utf8
}

function Fail($msg) {
  Write-Log "失败：$msg"
  Write-Log "完整日志：$log"
  exit 1
}

Write-Log "根目录：$root"
Set-Location $proj

# ---------- 0. 环境自检 ----------
if (-not (Get-Command git -ErrorAction SilentlyContinue)) { Fail '未找到 git，请先安装 Git for Windows' }
if (-not (Test-Path (Join-Path $FlutterRoot 'bin\flutter.bat'))) { Fail "未找到 Flutter SDK：$FlutterRoot" }

$env:PATH = "$tools;$FlutterRoot\bin;$env:PATH"
$env:PUB_HOSTED_URL = 'https://pub.flutter-io.cn'
$env:FLUTTER_STORAGE_BASE_URL = 'https://storage.flutter-io.cn'
# 与启动器保持一致：应用数据放在项目目录下
$env:ECHO_LOOP_DATA_DIR = Join-Path $proj 'appdata'

# ---------- 1. 关掉正在运行的 App（否则 exe/dll 被占用，编译必失败） ----------
$procs = Get-CimInstance Win32_Process -Filter "Name='echo_loop.exe'" -ErrorAction SilentlyContinue
if ($procs) {
  Write-Log "正在关闭运行中的 Echo Loop（$($procs.Count) 个进程）..."
  $procs | ForEach-Object { Invoke-CimMethod -InputObject $_ -MethodName Terminate -ErrorAction SilentlyContinue | Out-Null }
  Start-Sleep -Seconds 2
}

# ---------- 2. 工作区检查：只放过「可自动再生」的生成文件 ----------
# flutter pub get 会重写各平台的插件注册文件（上游把它们纳入了版本管理），
# 这些文件由工具链生成，丢弃后会自动重建，不算用户改动。
$genPattern = 'generated_plugin_registrant|generated_plugins\.cmake|GeneratedPluginRegistrant'
$dirty = @(git -c core.quotepath=false status --porcelain)
$realDirty = @()
$genDirty = @()
foreach ($line in $dirty) {
  if (-not $line) { continue }
  $path = $line.Substring(3).Trim().Trim('"')
  if ($path -match $genPattern) { $genDirty += $path } else { $realDirty += $line }
}
if ($genDirty.Count -gt 0) {
  Write-Log "还原 $($genDirty.Count) 个自动生成文件（pub get 产物，可随时重建）..."
  $genDirty | ForEach-Object { git checkout -- $_ 2>&1 | Out-Null }
}
if ($realDirty.Count -gt 0) {
  Write-Log '工作区有未提交的改动，为避免覆盖你的修改，本次更新中止。'
  $realDirty | ForEach-Object { Write-Log "  $_" }
  Write-Log '处理办法：git add -A && git commit -m "本地改动"  然后重新运行。'
  Write-Log '或先备份改动：git stash'
  exit 2
}

# ---------- 3. 拉取 ----------
if ($From -eq 'upstream' -and -not ((git remote) -contains 'upstream')) {
  git remote add upstream $UpstreamUrl 2>&1 | Out-Null
  Write-Log "已添加 upstream：$UpstreamUrl"
}

$before = (git rev-parse --short HEAD).Trim()
Write-Log "当前版本：$before，正在从 $From 拉取..."

git fetch $From --prune 2>&1 | ForEach-Object { Add-Content -LiteralPath $log -Value $_ -Encoding utf8 }
$offline = $false
if ($LASTEXITCODE -ne 0) {
  if ($From -eq 'upstream') {
    Write-Log '上游拉取失败（github.com 直连不稳是常态），改用 origin 重试...'
    git fetch origin --prune 2>&1 | ForEach-Object { Add-Content -LiteralPath $log -Value $_ -Encoding utf8 }
    if ($LASTEXITCODE -ne 0) { $offline = $true }
    $From = 'origin'
  } else {
    $offline = $true
  }
}
if ($offline) {
  # 断网不该拦住使用：代码没动，直接开现有版本；没有产物才继续走编译
  $appExe = Join-Path $proj 'build\windows\x64\runner\Release\echo_loop.exe'
  Write-Log '上游和 origin 都连不上（网络问题），本次跳过更新，本地代码未改动。'
  if (-not $Force -and (Test-Path $appExe)) {
    Write-Log '直接启动现有版本。'
    & pwsh -NoProfile -ExecutionPolicy Bypass -File (Join-Path $here '启动App.ps1') -ExePath $appExe | Out-Null
    exit 0
  }
  Write-Log '继续用本地代码编译（-Force 指定）。'
}

# ---------- 4. 合并（本地有适配提交，所以用 rebase 叠加；冲突则整体放弃） ----------
if ($offline) {
  Write-Log '离线：跳过合并，直接用当前本地代码。'
} else {
  git merge --ff-only "$From/$Branch" 2>&1 | Out-Null
  if ($LASTEXITCODE -ne 0) {
    Write-Log '无法快进（本地有适配提交），改用 rebase ...'
    git rebase "$From/$Branch" 2>&1 | ForEach-Object { Add-Content -LiteralPath $log -Value $_ -Encoding utf8 }
    if ($LASTEXITCODE -ne 0) {
      git rebase --abort 2>&1 | Out-Null
      Write-Log '与上游代码冲突，已自动放弃本次更新（本地代码保持原样）。'
      Write-Log '冲突文件通常在 pubspec.yaml 或 windows/CMakeLists.txt，需要手动处理一次。'
      Write-Log "手动流程：git fetch $From && git rebase $From/$Branch，解决冲突后 git rebase --continue"
      Write-Log '本次仅启动现有版本。'
      $appExe = Join-Path $proj 'build\windows\x64\runner\Release\echo_loop.exe'
      if (Test-Path $appExe) { Start-Process $appExe }
      exit 3
    }
  }
}

$after = (git rev-parse --short HEAD).Trim()
Write-Log "版本：$before -> $after"

# ---------- 5. 没有变化？直接启动，跳过编译 ----------
if ($before -eq $after -and -not $NoBuild -and -not $Force) {
  $appExe = Join-Path $proj 'build\windows\x64\runner\Release\echo_loop.exe'
  if (Test-Path $appExe) {
    Write-Log '已是最新版本，无需编译，直接启动。'
    & pwsh -NoProfile -ExecutionPolicy Bypass -File (Join-Path $here '启动App.ps1') -ExePath $appExe | Out-Null
    exit 0
  }
  Write-Log '已是最新版本，但没有编译产物，继续编译...'
}

if ($NoBuild) { Write-Log '已更新代码（未编译）。'; exit 0 }

# ---------- 6. 依赖 + 本地补丁（pubspec 变了才 pub get，补丁每次幂等执行） ----------
$changedFiles = git diff --name-only $before $after
if ($changedFiles -match 'pubspec\.(yaml|lock)') {
  Write-Log '依赖声明有变化，正在 flutter pub get ...'
  & flutter pub get 2>&1 | ForEach-Object { Add-Content -LiteralPath $log -Value $_ -Encoding utf8 }
  if ($LASTEXITCODE -ne 0) { Fail 'flutter pub get 失败（检查网络镜像）' }
} else {
  Write-Log '依赖声明未变，跳过 pub get'
}

Write-Log '正在应用本地适配补丁 ...'
& pwsh -NoProfile -File (Join-Path $here 'apply_local_fixes.ps1') -ToolsDir $tools 2>&1 |
  ForEach-Object { Add-Content -LiteralPath $log -Value $_ -Encoding utf8 }
if ($LASTEXITCODE -ne 0) { Fail '本地适配补丁执行失败' }

# ---------- 7. 备份现有产物，编译失败可回滚 ----------
$relDir = Join-Path $proj 'build\windows\x64\runner\Release'
$bakDir = Join-Path $proj 'build\windows\x64\runner\Release.prev'
if (Test-Path $relDir) {
  if (Test-Path $bakDir) { Remove-Item $bakDir -Recurse -Force -ErrorAction SilentlyContinue }
  Write-Log '正在备份当前可执行文件 ...'
  robocopy $relDir $bakDir /E /NFL /NDL /NJH /NJS /NP | Out-Null
}

# ---------- 8. 编译 ----------
Write-Log '正在编译 Windows Release（约 1-5 分钟）...'
& flutter build windows --release --dart-define-from-file=.dev.env 2>&1 |
  ForEach-Object { Add-Content -LiteralPath $log -Value $_ -Encoding utf8 }

if ($LASTEXITCODE -ne 0) {
  Write-Log '编译失败。'
  # 符号链接失败是最常见的一种：flutter 需要在 windows\flutter\ephemeral\.plugin_symlinks
  # 里建链接，受限账户/受限环境没有这个特权，报 errno 2 "系统找不到指定的文件"。
  $logText = Get-Content -LiteralPath $log -Raw -ErrorAction SilentlyContinue
  if ($logText -match 'failed to create a link') {
    Write-Log '原因：当前账户无法创建符号链接（flutter 重建插件链接时失败）。'
    Write-Log '处理：以管理员身份运行一次 一键更新.bat（或 本地适配\提权构建.ps1），'
    Write-Log '      链接建好后普通权限也能复用，直到依赖再次变化。'
  }
  if (Test-Path $bakDir) {
    Write-Log '正在回滚到上一版可执行文件 ...'
    robocopy $bakDir $relDir /E /NFL /NDL /NJH /NJS /NP | Out-Null
  }
  Write-Log "编译日志：$log"
  Fail '编译失败，已回滚到旧版本（旧版仍可运行）'
}

$appExe = Join-Path $relDir 'echo_loop.exe'
if (-not (Test-Path $appExe)) { Fail '编译结束但没找到 echo_loop.exe' }

# ---------- 9. 收尾 ----------
$size = [math]::Round((Get-ChildItem $relDir -Recurse -File | Measure-Object Length -Sum).Sum / 1MB, 1)
Write-Log "编译成功：$appExe（$size MB）"
if (Test-Path $bakDir) { Write-Log '上一版已保留在 build\windows\x64\runner\Release.prev（可手动回滚）' }

Write-Log '正在启动 Echo Loop ...'
& pwsh -NoProfile -ExecutionPolicy Bypass -File (Join-Path $here '启动App.ps1') -ExePath $appExe | Out-Null
Write-Log '更新完成。'
exit 0
