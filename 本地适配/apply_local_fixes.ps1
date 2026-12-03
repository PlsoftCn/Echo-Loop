# 本地适配补丁（幂等）：把 Echo-Loop 打到当前机器可编译的状态。
# 用法：pwsh -File 本地适配\apply_local_fixes.ps1
# 说明：每次 flutter pub get / 清缓存后重新执行一次即可。
# 路径策略：全部相对本仓库推导，根目录 = 本仓库的上一级（GtHbProj\），不写死盘符。

param(
  # 留空则自动取 <根目录>\tools
  [string]$ToolsDir = ''
)

$ErrorActionPreference = 'Stop'
$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$proj = Split-Path -Parent $here
$root = Split-Path -Parent $proj
if (-not $ToolsDir) { $ToolsDir = Join-Path $root 'tools' }
$pubCache = Join-Path $env:LOCALAPPDATA 'Pub\Cache\hosted\pub.flutter-io.cn'

function Get-VsYear {
  $vsw = 'C:\Program Files (x86)\Microsoft Visual Studio\Installer\vswhere.exe'
  if (-not (Test-Path $vsw)) { return 'none' }
  $path = & $vsw -products * -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath | Select-Object -First 1
  if (-not $path) { return 'none' }
  $msvc = Join-Path $path 'VC\Tools\MSVC'
  $ver = (Get-ChildItem $msvc -Directory -ErrorAction SilentlyContinue | Sort-Object Name -Descending | Select-Object -First 1).Name
  if (-not $ver) { return 'none' }
  # 14.29.x / 14.2x = VS2019；14.3x 及以上 = VS2022
  if ([version]($ver.Split('-')[0]) -lt [version]'14.30') { return '2019' }
  return '2022'
}

$vsYear = Get-VsYear
Write-Host "根目录: $root"
Write-Host "检测到的 VS 工具链: $vsYear"

# ---- 1. pubspec.yaml：image 固定 4.5.4 ----
$pubspec = Join-Path $proj 'pubspec.yaml'
$text = Get-Content $pubspec -Raw
$new = [regex]::Replace($text, '(?m)^  image: \^?4\.[0-9][0-9.]*$', '  image: 4.5.4')
if ($new -ne $text) { Set-Content -LiteralPath $pubspec -Value $new -NoNewline; Write-Host '  [pubspec] image 已固定为 4.5.4' }
else { Write-Host '  [pubspec] image 约束已符合要求' }

# ---- 2. windows/CMakeLists.txt：/utf-8 与条件 /await ----
$cmake = Join-Path $proj 'windows\CMakeLists.txt'
$c = Get-Content $cmake -Raw
$changed = $false
if ($c -notmatch '/utf-8') {
  $c = $c -replace '(?m)^add_definitions\(-DUNICODE -D_UNICODE\)$', "add_definitions(-DUNICODE -D_UNICODE)`r`n`r`nadd_compile_options(/utf-8)  # 源码含非 GBK 字符，规避 C4819 + /WX"
  $changed = $true
}
if ($vsYear -eq '2019' -and $c -notmatch '/await') {
  $c = $c -replace '(?m)^add_definitions\(-DUNICODE -D_UNICODE\)$', "add_definitions(-DUNICODE -D_UNICODE)`r`n`r`nif(MSVC_VERSION LESS 1930)`r`n  add_compile_options(/await)`r`nendif()"
  $changed = $true
}
if ($changed) { Set-Content -LiteralPath $cmake -Value $c -NoNewline; Write-Host '  [CMake] 已补齐 /utf-8、/await' }
else { Write-Host '  [CMake] 编译参数已符合要求' }

# ---- 3. pub 缓存：gal 的 C++20 设置（仅 VS2019 需要去掉）----
$gal = Get-ChildItem $pubCache -Directory -Filter 'gal-*' -ErrorAction SilentlyContinue | Select-Object -First 1
if ($gal) {
  $galCmake = Join-Path $gal.FullName 'windows\CMakeLists.txt'
  if ($vsYear -eq '2019') {
    $line = 'set(CMAKE_CXX_STANDARD 20)'
    $g = Get-Content $galCmake -Raw
    if ($g -match [regex]::Escape($line)) {
      $orig = "$galCmake.orig"
      if (-not (Test-Path $orig)) { Copy-Item $galCmake $orig -Force }
      Set-Content -LiteralPath $galCmake -Value ($g -replace '(?m)^# Added by natsuk4ze for c\+\+ 20\r?\nset\(CMAKE_CXX_STANDARD 20\)\r?\n', '') -NoNewline
      Write-Host '  [gal] 已去掉 C++20 强制（与 /await 冲突）'
    } else { Write-Host '  [gal] 已是 C++17 状态' }
  } else {
    if (Test-Path "$galCmake.orig") { Copy-Item "$galCmake.orig" $galCmake -Force; Write-Host '  [gal] VS2022：已恢复官方 C++20 设置' }
    else { Write-Host '  [gal] VS2022：保持原样' }
  }
}

# ---- 4. pub 缓存：firebase_core 空实现（仅 VS2019 需要）----
$fb = Get-ChildItem $pubCache -Directory -Filter 'firebase_core-*' -ErrorAction SilentlyContinue | Select-Object -First 1
if ($fb) {
  $fbCmake = Join-Path $fb.FullName 'windows\CMakeLists.txt'
  $fbOrig = "$fbCmake.orig"
  $isStub = (Get-Content $fbCmake -Raw) -match 'firebase_core_plugin_stub'
  if ($vsYear -eq '2019') {
    if (-not $isStub) {
      if (Test-Path $fbOrig) { Copy-Item $fbOrig $fbCmake -Force } else { Copy-Item $fbCmake $fbOrig -Force }
      Copy-Item (Join-Path $here 'firebase_core_stub.CMakeLists.txt') $fbCmake -Force
      Write-Host '  [firebase_core] 已替换为空实现（规避 VS2022 版 Firebase 静态库）'
    } else { Write-Host '  [firebase_core] 已是空实现' }
  } else {
    if ($isStub -and (Test-Path $fbOrig)) { Copy-Item $fbOrig $fbCmake -Force; Write-Host '  [firebase_core] VS2022：已恢复官方实现' }
    else { Write-Host '  [firebase_core] VS2022：保持原样' }
  }
}

# ---- 5. nuget.exe（缺则下载到 <根目录>\tools）----
$nuget = Join-Path $ToolsDir 'nuget.exe'
if (-not (Test-Path $nuget)) {
  Write-Host '  [nuget] 未找到，正在下载...'
  New-Item -ItemType Directory -Force -Path $ToolsDir | Out-Null
  $pkg = Join-Path $ToolsDir 'nugetcmd.nupkg'
  Invoke-WebRequest -Uri 'https://www.nuget.org/api/v2/package/NuGet.CommandLine/6.11.0' -OutFile $pkg -UseBasicParsing
  Add-Type -AssemblyName System.IO.Compression.FileSystem
  $zip = [System.IO.Compression.ZipFile]::OpenRead($pkg)
  $entry = $zip.Entries | Where-Object { $_.FullName -eq 'tools/NuGet.exe' } | Select-Object -First 1
  [System.IO.Compression.ZipFileExtensions]::ExtractToFile($entry, $nuget, $true)
  $zip.Dispose()
  Remove-Item $pkg -Force
  Write-Host '  [nuget] 已就位'
} else { Write-Host '  [nuget] 已存在' }

# ---- 5. 预建插件目录链接（关键：普通权限也能编译）----
# flutter 重建 windows\flutter\ephemeral\.plugin_symlinks 时用的是符号链接，
# 非提权进程没有 SeCreateSymbolicLinkPrivilege，会报 errno 2 / "failed to create a link"。
# 但目录 junction（mklink /J）不需要任何特权，且 flutter 只检查路径是否存在，认 junction。
# 所以这里提前把缺的链接都建成 junction，普通权限就能完成构建。
$depFile = Join-Path $proj '.flutter-plugins-dependencies'
$linkDir = Join-Path $proj 'windows\flutter\ephemeral\.plugin_symlinks'
if (Test-Path $depFile) {
  try {
    $dep = Get-Content $depFile -Raw | ConvertFrom-Json
    $winPlugins = @($dep.plugins.windows)
    if ($winPlugins.Count -gt 0) {
      New-Item -ItemType Directory -Force -Path $linkDir | Out-Null
      $made = 0
      $bad = @()
      foreach ($p in $winPlugins) {
        $link = Join-Path $linkDir $p.name
        if (Test-Path $link) { continue }
        if (-not (Test-Path $p.path)) { $bad += $p.name; continue }
        $r = cmd /c mklink /J "$link" "$($p.path)" 2>&1
        if (Test-Path $link) { $made++ } else { $bad += "$($p.name)($r)" }
      }
      if ($made -gt 0) { Write-Host "  [链接] 已用 junction 补齐 $made 个插件目录（无需管理员）" }
      else { Write-Host '  [链接] 插件链接已齐全' }
      if ($bad.Count -gt 0) { Write-Host "  [链接] 以下插件未建好：$($bad -join ', ')" }
    }
  } catch { Write-Host "  [链接] 跳过（$($_.Exception.Message)）" }
} else { Write-Host '  [链接] 没有 .flutter-plugins-dependencies，先跑一次 flutter pub get' }

Write-Host ''
Write-Host '本地适配完成。'
