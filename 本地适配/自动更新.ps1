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
# 本机可能没装 PowerShell 7（没有 pwsh）：起子进程时复用当前宿主，避免 CommandNotFoundException
$PSHostExe = (Get-Process -Id $PID -ErrorAction SilentlyContinue).Path
if (-not $PSHostExe) {
  $PSHostExe = if ($PSVersionTable.PSEdition -eq 'Core') { Join-Path $PSHOME 'pwsh.exe' } else { Join-Path $PSHOME 'powershell.exe' }
}
$here = $PSScriptRoot
$proj = Split-Path -Parent $here
$root = Split-Path -Parent $proj
$tools = Join-Path $root 'tools'
if (-not $FlutterRoot) { $FlutterRoot = Join-Path $tools 'flutter' }

$logDir = Join-Path $proj 'update_logs'
New-Item -ItemType Directory -Force -Path $logDir | Out-Null
$stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
$log = Join-Path $logDir "update-$stamp.log"

# 输出约定：控制台只打英文 ASCII（避免 cmd 中文重影），中文原文进 update_logs 日志。
function Ascii($text) { if ($null -eq $text) { return '' } ; return ($text -replace '[^\x20-\x7E]', '?') }
function Say($en, $zh) {
  $stamp = Get-Date -Format 'HH:mm:ss'
  [Console]::Out.WriteLine(("[{0}] {1}" -f $stamp, (Ascii $en)))
  [Console]::Out.Flush()
  if ($zh) { Add-Content -LiteralPath $log -Value ("[{0}] {1}" -f $stamp, $zh) -Encoding utf8 }
}

# 纯 ASCII 的原文（工具输出等）走这里，两个通道都写
function Write-Log($msg) {
  $line = "[{0}] {1}" -f (Get-Date -Format 'HH:mm:ss'), $msg
  [Console]::Out.WriteLine($line)
  [Console]::Out.Flush()
  Add-Content -LiteralPath $log -Value $line -Encoding utf8
}

function Fail($en, $zh) {
  Say "FAILED: $en" "失败：$zh"
  Say "Full log: $log" "完整日志：$log"
  exit 1
}

Say "Root: $root" "根目录：$root"
Set-Location $proj

# ---------- 0. 环境自检 ----------
if (-not (Get-Command git -ErrorAction SilentlyContinue)) { Fail "git not found - install Git for Windows" "未找到 git，请先安装 Git for Windows" }
if (-not (Test-Path (Join-Path $FlutterRoot 'bin\flutter.bat'))) { Fail "Flutter SDK not found: $FlutterRoot" "未找到 Flutter SDK：$FlutterRoot" }

$env:PATH = "$tools;$FlutterRoot\bin;$env:PATH"
$env:PUB_HOSTED_URL = 'https://pub.flutter-io.cn'
$env:FLUTTER_STORAGE_BASE_URL = 'https://storage.flutter-io.cn'
# 与启动器保持一致：应用数据放在项目目录下
$env:ECHO_LOOP_DATA_DIR = Join-Path $proj 'appdata'

# ---------- 1. 关掉正在运行的 App（否则 exe/dll 被占用，编译必失败） ----------
$procs = Get-CimInstance Win32_Process -Filter "Name='echo_loop.exe'" -ErrorAction SilentlyContinue
if ($procs) {
  Say "Closing running Echo Loop ($(@($procs).Count) process)..." "正在关闭运行中的 Echo Loop（$(@($procs).Count) 个进程）..."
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
  Say "Restoring $($genDirty.Count) generated file(s)..." "还原 $($genDirty.Count) 个自动生成文件（pub get 产物，可随时重建）..."
  $genDirty | ForEach-Object { git checkout -- $_ 2>&1 | Out-Null }
}
if ($realDirty.Count -gt 0) {
  Say "Working tree has uncommitted changes - update aborted to protect them." "工作区有未提交的改动，为避免覆盖你的修改，本次更新中止。"
  $realDirty | ForEach-Object { Write-Log "  $_" }
  Say "Fix: git add -A && git commit -m ""local changes"" then run again." "处理办法：git add -A && git commit -m ""本地改动"" 然后重新运行。"
  Say "Or stash them first: git stash" "或先备份改动：git stash"
  exit 2
}

# ---------- 3. 拉取 ----------
if ($From -eq 'upstream' -and -not ((git remote) -contains 'upstream')) {
  git remote add upstream $UpstreamUrl 2>&1 | Out-Null
  Say "Added upstream: $UpstreamUrl" "已添加 upstream：$UpstreamUrl"
}

$before = (git rev-parse --short HEAD).Trim()
Say "Current $before, fetching from $From ..." "当前版本：$before，正在从 $From 拉取..."

git fetch $From --prune 2>&1 | ForEach-Object { Add-Content -LiteralPath $log -Value $_ -Encoding utf8 }
$offline = $false
if ($LASTEXITCODE -ne 0) {
  if ($From -eq 'upstream') {
    Say "Upstream fetch failed, retrying with origin ..." "上游拉取失败（github.com 直连不稳是常态），改用 origin 重试..."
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
  Say "Upstream and origin unreachable - skipping update, local code untouched." "上游和 origin 都连不上（网络问题），本次跳过更新，本地代码未改动。"
  if (-not $Force -and (Test-Path $appExe)) {
    Say "Launching the existing build." "直接启动现有版本。"
    & $PSHostExe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $here '启动App.ps1') -ExePath $appExe | Out-Null
    exit 0
  }
  Say "Building from local code (-Force)." "继续用本地代码编译（-Force 指定）。"
}

# ---------- 4. 合并（本地有适配提交，所以用 rebase 叠加；冲突则整体放弃） ----------
if ($offline) {
  Say "Offline: skip merge, use local code." "离线：跳过合并，直接用当前本地代码。"
} else {
  git merge --ff-only "$From/$Branch" 2>&1 | Out-Null
  if ($LASTEXITCODE -ne 0) {
    Say "Fast-forward not possible, rebasing ..." "无法快进（本地有适配提交），改用 rebase ..."
    git rebase "$From/$Branch" 2>&1 | ForEach-Object { Add-Content -LiteralPath $log -Value $_ -Encoding utf8 }
    if ($LASTEXITCODE -ne 0) {
      git rebase --abort 2>&1 | Out-Null
      Say "Conflicts with upstream - update abandoned, local code untouched." "与上游代码冲突，已自动放弃本次更新（本地代码保持原样）。"
      Say "Conflicts are usually in pubspec.yaml or windows/CMakeLists.txt." "冲突文件通常在 pubspec.yaml 或 windows/CMakeLists.txt，需要手动处理一次。"
      Say "Manual: git fetch $From ; git rebase $From/$Branch ; fix ; git rebase --continue" "手动流程：git fetch $From && git rebase $From/$Branch，解决冲突后 git rebase --continue"
      Say "Launching the existing build only." "本次仅启动现有版本。"
      $appExe = Join-Path $proj 'build\windows\x64\runner\Release\echo_loop.exe'
      if (Test-Path $appExe) { Start-Process $appExe }
      exit 3
    }
  }
}

$after = (git rev-parse --short HEAD).Trim()
Say "Version: $before -> $after" "版本：$before -> $after"

# ---------- 5. 没有变化？直接启动，跳过编译 ----------
if ($before -eq $after -and -not $NoBuild -and -not $Force) {
  $appExe = Join-Path $proj 'build\windows\x64\runner\Release\echo_loop.exe'
  if (Test-Path $appExe) {
    Say "Already up to date - launching without rebuild." "已是最新版本，无需编译，直接启动。"
    & $PSHostExe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $here '启动App.ps1') -ExePath $appExe | Out-Null
    exit 0
  }
  Say "Already up to date but no build output - building ..." "已是最新版本，但没有编译产物，继续编译..."
}

if ($NoBuild) { Say "Code updated (not built)." "已更新代码（未编译）。"; exit 0 }

# ---------- 6. 依赖 + 本地补丁（pubspec 变了才 pub get，补丁每次幂等执行） ----------
$changedFiles = git diff --name-only $before $after
if ($changedFiles -match 'pubspec\.(yaml|lock)') {
  Say "pubspec changed, running flutter pub get ..." "依赖声明有变化，正在 flutter pub get ..."
  & flutter pub get 2>&1 | ForEach-Object { Add-Content -LiteralPath $log -Value $_ -Encoding utf8 }
  if ($LASTEXITCODE -ne 0) { Fail "flutter pub get failed (check mirrors)" "flutter pub get 失败（检查网络镜像）" }
} else {
  Say "pubspec unchanged, skipping pub get" "依赖声明未变，跳过 pub get"
}

Say "Applying local patches ..." "正在应用本地适配补丁 ..."
& $PSHostExe -NoProfile -File (Join-Path $here 'apply_local_fixes.ps1') -ToolsDir $tools 2>&1 |
  ForEach-Object { Add-Content -LiteralPath $log -Value $_ -Encoding utf8 }
if ($LASTEXITCODE -ne 0) { Fail "local patch script failed" "本地适配补丁执行失败" }

# ---------- 7. 备份现有产物，编译失败可回滚 ----------
$relDir = Join-Path $proj 'build\windows\x64\runner\Release'
$bakDir = Join-Path $proj 'build\windows\x64\runner\Release.prev'
if (Test-Path $relDir) {
  if (Test-Path $bakDir) { Remove-Item $bakDir -Recurse -Force -ErrorAction SilentlyContinue }
  Say "Backing up current build ..." "正在备份当前可执行文件 ..."
  robocopy $relDir $bakDir /E /NFL /NDL /NJH /NJS /NP | Out-Null
}

# ---------- 8. 编译 ----------
Say "Building Windows Release (usually 1-5 min) ..." "正在编译 Windows Release（约 1-5 分钟）..."
& flutter build windows --release --dart-define-from-file=.dev.env 2>&1 |
  ForEach-Object { Add-Content -LiteralPath $log -Value $_ -Encoding utf8 }

if ($LASTEXITCODE -ne 0) {
  Say "Build failed." "编译失败。"
  # 符号链接失败是最常见的一种：flutter 需要在 windows\flutter\ephemeral\.plugin_symlinks
  # 里建链接，受限账户/受限环境没有这个特权，报 errno 2 "系统找不到指定的文件"。
  $logText = Get-Content -LiteralPath $log -Raw -ErrorAction SilentlyContinue
  if ($logText -match 'failed to create a link') {
    Say "Cause: this account cannot create symlinks (flutter plugin links)." "原因：当前账户无法创建符号链接（flutter 重建插件链接时失败）。"
    Say "Fix: run the updater bat as administrator once (or the elevated build script)." "处理：以管理员身份运行一次 一键更新.bat（或 本地适配\提权构建.ps1），"
    Say "Once links exist, normal account can reuse them until deps change." "链接建好后普通权限也能复用，直到依赖再次变化。"
  }
  if (Test-Path $bakDir) {
    Say "Rolling back to previous build ..." "正在回滚到上一版可执行文件 ..."
    robocopy $bakDir $relDir /E /NFL /NDL /NJH /NJS /NP | Out-Null
  }
  Say "Build log: $log" "编译日志：$log"
  Fail "build failed, rolled back to previous version" "编译失败，已回滚到旧版本（旧版仍可运行）"
}

$appExe = Join-Path $relDir 'echo_loop.exe'
if (-not (Test-Path $appExe)) { Fail "build finished but echo_loop.exe is missing" "编译结束但没找到 echo_loop.exe" }

# ---------- 9. 收尾 ----------
$size = [math]::Round((Get-ChildItem $relDir -Recurse -File | Measure-Object Length -Sum).Sum / 1MB, 1)
Say "Build OK: $appExe ($size MB)" "编译成功：$appExe（$size MB）"
if (Test-Path $bakDir) { Say "Previous build kept at build\windows\x64\runner\Release.prev" "上一版已保留在 build\windows\x64\runner\Release.prev（可手动回滚）" }

Say "Launching Echo Loop ..." "正在启动 Echo Loop ..."
& $PSHostExe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $here '启动App.ps1') -ExePath $appExe | Out-Null
Say "Update finished." "更新完成。"
exit 0