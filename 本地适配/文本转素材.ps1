# 文本 → 听力素材（在线语音 edge-tts）
# 一段英文文本 → 一个整篇 mp3 + 一份逐句 srt，直接能被 Echo Loop 识别配对。
#
# 用法：
#   pwsh -File 本地适配\文本转素材.ps1 -Input .\文本\Unit1.txt
#   pwsh -File 本地适配\文本转素材.ps1 -Input .\文本            # 整个目录批量
#   pwsh -File 本地适配\文本转素材.ps1 -Input .\文本\Unit1.txt -Voice en-US-GuyNeural -Rate "-10%"
#   pwsh -File 本地适配\文本转素材.ps1 -Input .\文本 -ToApp      # 生成后直接放进 App 的素材目录
#
# 产物（默认落在 <项目>\我的补充\素材\生成\）：
#   Unit1.mp3   整篇音频
#   Unit1.srt   逐句字幕（每个句子一条 cue，App 里可整篇听也可分句听）
#
# 需要：Python 3 + edge-tts（pip install edge-tts），首次联网合成后缓存不再需要网。

param(
  # 不能叫 $Input —— 那是 PowerShell 自动变量
  [Parameter(Mandatory = $true)][string]$Path,
  [string]$Voice = 'en-US-AriaNeural',
  # 语速，负数更慢，精听一般用 -10% ~ -20%
  [string]$Rate = '-10%',
  [string]$OutDir = '',
  # 生成后复制进 <项目>\appdata\audios\imported（App 的素材目录）
  [switch]$ToApp,
  # 已有同名文件是否覆盖
  [switch]$Force
)

$ErrorActionPreference = 'Stop'
$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$proj = Split-Path -Parent $here

# 「我的补充」优先用项目上一级的那个（和检查素材.ps1 在一起），没有就在项目内
$supp = Join-Path (Split-Path -Parent $proj) '我的补充'
if (-not (Test-Path -LiteralPath $supp)) { $supp = Join-Path $proj '我的补充' }
if (-not $OutDir) { $OutDir = Join-Path $supp '素材\生成' }

$pyScript = Join-Path $here 'tts_make.py'
if (-not (Test-Path $pyScript)) { Write-Host "缺少 $pyScript"; exit 1 }

# ---------- 环境检查 ----------
$python = (Get-Command python -ErrorAction SilentlyContinue).Source
if (-not $python) { Write-Host '没找到 python，请先安装 Python 3 并加入 PATH。'; exit 1 }
& $python -c "import edge_tts" 2>&1 | Out-Null
if ($LASTEXITCODE -ne 0) {
  Write-Host '缺少 edge-tts，正在安装...'
  & $python -m pip install --upgrade edge-tts -q
  if ($LASTEXITCODE -ne 0) { Write-Host 'edge-tts 安装失败，检查网络或 pip 镜像。'; exit 1 }
}

# ---------- 收集输入 ----------
$src = $Path
$files = @()
if (Test-Path -LiteralPath $src -PathType Container) {
  $files = Get-ChildItem -LiteralPath $src -Filter '*.txt' -File | Sort-Object Name
} elseif (Test-Path -LiteralPath $src -PathType Leaf) {
  $files = @(Get-Item -LiteralPath $src)
} else {
  Write-Host "输入不存在：$src"; exit 1
}
if ($files.Count -eq 0) { Write-Host '没找到 .txt 文件。'; exit 1 }

New-Item -ItemType Directory -Force -Path $OutDir | Out-Null
$appAudioDir = Join-Path $proj 'appdata\audios\imported'

Write-Host "音色：$Voice    语速：$Rate"
Write-Host "输出：$OutDir"
Write-Host ''

$ok = 0
$fail = 0
foreach ($f in $files) {
  $name = [IO.Path]::GetFileNameWithoutExtension($f.Name)
  # 去掉 Windows 文件名非法字符
  $name = ($name -replace '[\\/:*?"<>|]', '_').Trim()
  $mp3 = Join-Path $OutDir "$name.mp3"
  $srt = Join-Path $OutDir "$name.srt"

  if ((Test-Path $mp3) -and -not $Force) {
    Write-Host "[跳过] $name —— 已存在（加 -Force 覆盖）"
    continue
  }

  Write-Host "[生成] $name ..."
  # 注意 --rate=-10% 必须用等号，否则 argparse 会把 -10% 当成选项
  $out = & $python $pyScript "--text-file=$($f.FullName)" "--voice=$Voice" "--rate=$Rate" `
    "--out-media=$mp3" "--out-srt=$srt" 2>&1
  if ($LASTEXITCODE -ne 0) {
    Write-Host "  失败：$($out | Select-Object -Last 2)"
    $fail++
    continue
  }
  $info = ($out | Select-Object -Last 1)
  $kb = [math]::Round((Get-Item $mp3).Length / 1KB, 0)
  Write-Host "  完成：$kb KB  $info"
  $ok++
}

# ---------- 自检 ----------
$check = Join-Path $supp '检查素材.ps1'
if (-not (Test-Path -LiteralPath $check)) { $check = Join-Path $proj '我的补充\检查素材.ps1' }
if (Test-Path -LiteralPath $check) {
  Write-Host ''
  & $check -Path $OutDir
}

# ---------- 放进 App 素材目录 ----------
if ($ToApp) {
  New-Item -ItemType Directory -Force -Path $appAudioDir | Out-Null
  $copied = 0
  foreach ($f in Get-ChildItem $OutDir -File) {
    if ($f.Extension -in '.mp3', '.srt') {
      Copy-Item $f.FullName (Join-Path $appAudioDir $f.Name) -Force
      $copied++
    }
  }
  Write-Host ''
  Write-Host "已复制 $copied 个文件到 $appAudioDir"
  Write-Host '打开 App → 素材库 → ＋ → 从本地文件，选中 mp3 即可（字幕会自动配对上）。'
}

Write-Host ''
Write-Host "完成：成功 $ok 个，失败 $fail 个。"
if ($fail -gt 0) { exit 1 }
