# 迁移测试：在一台"假的新电脑"上把整套流程跑一遍，验证可用性和数据落点
# 用法：pwsh -File 本地适配\迁移测试.ps1
#       pwsh -File 本地适配\迁移测试.ps1 -WithExe    # 额外真启动一次 exe，验证数据目录自定位
# 说明：
#   - 全程在系统临时目录里做，跑完不污染项目，也不动你真实的 appdata
#   - 只测文件和路径行为，不开窗口交互

param(
  [switch]$WithExe,
  [switch]$KeepSandbox
)

$ErrorActionPreference = 'Continue'
# 本机可能没装 PowerShell 7（没有 pwsh）：起子进程时复用当前宿主，避免 CommandNotFoundException
$PSHostExe = (Get-Process -Id $PID -ErrorAction SilentlyContinue).Path
if (-not $PSHostExe) {
  $PSHostExe = if ($PSVersionTable.PSEdition -eq 'Core') { Join-Path $PSHOME 'pwsh.exe' } else { Join-Path $PSHOME 'powershell.exe' }
}
$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$proj = Split-Path -Parent $here
$root = Split-Path -Parent $proj

$sandbox = Join-Path ([IO.Path]::GetTempPath()) ('echo-migrate-' + (Get-Date -Format 'HHmmss'))
$newPc = Join-Path $sandbox 'NewPC'
$newProj = Join-Path $newPc 'Echo-Loop'
$importSrc = Join-Path $sandbox '旧电脑数据'

$pass = 0
$fail = 0
$skip = 0

function Check($name, $ok, $detail = '') {
  if ($ok) {
    $script:pass++
    Write-Host "  [PASS] $name"
  } else {
    $script:fail++
    Write-Host "  [FAIL] $name"
    if ($detail) { Write-Host "         $detail" }
  }
}

function Skip($name, $why) {
  $script:skip++
  Write-Host "  [SKIP] $name —— $why"
}

Write-Host ''
Write-Host '========== 迁移测试 =========='
Write-Host "沙箱：$sandbox"
Write-Host ''

# ---------- 准备：搭出"新电脑"的目录结构 ----------
Write-Host '[1] 搭新电脑目录'
New-Item -ItemType Directory -Force -Path $newProj | Out-Null
foreach ($f in '启动Echo-Loop.bat', '一键更新.bat', '导入数据.bat') {
  if (Test-Path (Join-Path $proj $f)) { Copy-Item (Join-Path $proj $f) $newProj -Force }
}
Copy-Item (Join-Path $proj '本地适配') (Join-Path $newProj '本地适配') -Recurse -Force
# 项目根标记（自定位靠它）
Copy-Item (Join-Path $proj 'pubspec.yaml') $newProj -Force
New-Item -ItemType Directory -Force -Path (Join-Path $newProj '.git') | Out-Null
Check '目录结构就位（启动/更新/导入 三个 bat + 本地适配/）' (Test-Path (Join-Path $newProj '本地适配\导入数据.ps1'))

# ---------- 准备：造一份"旧电脑数据" ----------
Write-Host '[2] 造旧电脑数据'
New-Item -ItemType Directory -Force -Path (Join-Path $importSrc 'audios\imported') | Out-Null
[IO.File]::WriteAllBytes((Join-Path $importSrc 'echo_loop.db'), (New-Object byte[] 8192))
[IO.File]::WriteAllText((Join-Path $importSrc 'audios\imported\Unit1.mp3'), 'audio-1')
[IO.File]::WriteAllText((Join-Path $importSrc 'audios\imported\Unit2.mp3'), 'audio-2')
[IO.File]::WriteAllText((Join-Path $importSrc 'shared_preferences.json'), '{"theme":"dark"}')
Check '造出 2 个音频 + 数据库' ((Get-ChildItem (Join-Path $importSrc 'audios') -Recurse -File).Count -eq 2)

# ---------- 测试 1：一键导入 ----------
Write-Host '[3] 一键导入旧数据'
& $PSHostExe -NoProfile -File (Join-Path $newProj '本地适配\导入数据.ps1') -Source $importSrc -RescueDir (Join-Path $sandbox 'rescue') *> $null
$t1db = Test-Path (Join-Path $newProj 'appdata\echo_loop.db')
$t1audio = (Get-ChildItem (Join-Path $newProj 'appdata\audios') -Recurse -File -ErrorAction SilentlyContinue | Measure-Object).Count
Check '数据库导入到 <项目>\appdata' $t1db
Check "音频文件数量正确（期望 2，实际 $t1audio）" ($t1audio -eq 2)

# ---------- 测试 2：整个文件夹搬到别处，相对路径仍然有效 ----------
# 备份/恢复脚本已按需求移除，这里改用「导入数据」再跑一次，验证脚本仍能自己找到项目根。
Write-Host '[4] 整个文件夹搬到另一个路径'
$moved = Join-Path $sandbox ('Moved-' + (Get-Random -Maximum 999))
Move-Item -LiteralPath $newPc -Destination $moved -Force
$movedProj = Join-Path $moved 'Echo-Loop'
& $PSHostExe -NoProfile -File (Join-Path $movedProj '本地适配\导入数据.ps1') -Source $importSrc -RescueDir (Join-Path $sandbox 'rescue2') *> $null
$movedDb = Test-Path (Join-Path $movedProj 'appdata\echo_loop.db')
$movedAudio = (Get-ChildItem (Join-Path $movedProj 'appdata\audios') -Recurse -File -ErrorAction SilentlyContinue | Measure-Object).Count
Check '搬走之后脚本仍然工作（相对路径推导正确）' $movedDb
Check "搬走后音频仍落在文件夹内（期望 2，实际 $movedAudio）" ($movedAudio -eq 2)
# ---------- 测试 5：exe 自定位（可选） ----------
Write-Host '[7] exe 数据目录自定位'
$exeSrc = Join-Path $proj 'build\windows\x64\runner\Release'
$libFile = Join-Path $proj 'lib\services\portable_path_provider.dart'
if (-not $WithExe) {
  Skip 'exe 真启动' '未加 -WithExe'
} elseif (-not (Test-Path (Join-Path $exeSrc 'echo_loop.exe'))) {
  Skip 'exe 真启动' '没有编译产物'
} elseif ((Get-Item (Join-Path $exeSrc 'echo_loop.exe')).LastWriteTime -lt (Get-Item $libFile).LastWriteTime) {
  Skip 'exe 真启动' '当前 exe 早于自定位代码，需要先重新编译（一键更新.bat）'
} else {
  $relDst = Join-Path $movedProj 'build\windows\x64\runner\Release'
  New-Item -ItemType Directory -Force -Path $relDst | Out-Null
  robocopy $exeSrc $relDst /E /NFL /NDL /NJH /NJS /NP | Out-Null
  $env:ECHO_LOOP_DATA_DIR = $null   # 关键：不给环境变量，纯靠自定位
  $p = Start-Process (Join-Path $relDst 'echo_loop.exe') -PassThru
  Start-Sleep -Seconds 10
  $created = Test-Path (Join-Path $movedProj 'appdata\logs')
  $p2 = Get-CimInstance Win32_Process -Filter "Name='echo_loop.exe'" -ErrorAction SilentlyContinue
  if ($p2) { $p2 | ForEach-Object { Invoke-CimMethod -InputObject $_ -MethodName Terminate -ErrorAction SilentlyContinue | Out-Null } }
  Check '直接双击 exe 时数据落到 <项目>\appdata' $created
}

# ---------- 汇总 ----------
Write-Host ''
Write-Host '========== 结果 =========='
Write-Host "  通过 $pass   失败 $fail   跳过 $skip"
if ($KeepSandbox) { Write-Host "  沙箱保留：$sandbox" }
Write-Host ''
if ($fail -eq 0) { Write-Host '结论：迁移流程可用。' } else { Write-Host '结论：有失败项，见上面 [FAIL]。' }
exit $(if ($fail -eq 0) { 0 } else { 1 })