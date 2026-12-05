# 带角色标签的文本 → 听力素材（双音色对话版）
# 输入文本每行可带 "7. M: ..." / "W: ..." / "Q: ..." 前缀：
#   W = 女声, M = 男声, Q = 旁白念问题, 无标签 = 旁白（短文）
# 产物与单音色版一致：同名 mp3 + srt，一个整段音频 + 逐句字幕。
#
# 用法：
#   powershell -File 本地适配\文本转素材-对话版.ps1 -Path .\文本\对话1.txt
#   powershell -File 本地适配\文本转素材-对话版.ps1 -Path .\文本        # 整个目录批量
#   powershell -File 本地适配\文本转素材-对话版.ps1 -Path .\文本 -ToApp  # 顺带复制进 App 素材目录

param(
  [Parameter(Mandatory = $true)][string]$Path,
  # 语速，负数更慢；精听一般 -10% ~ -20%
  [string]$Rate = '-10%',
  [string]$VoiceW = 'en-US-AriaNeural',
  [string]$VoiceM = 'en-US-GuyNeural',
  [string]$VoiceQ = 'en-US-JennyNeural',
  [string]$VoiceN = 'en-US-AriaNeural',
  [string]$OutDir = '',
  [switch]$ToApp,
  [switch]$Force
)

$ErrorActionPreference = 'Stop'
$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$proj = Split-Path -Parent $here

$supp = Join-Path $proj '我的补充'
if (-not $OutDir) { $OutDir = Join-Path $supp '素材\生成' }

$pyScript = Join-Path $here 'tts_dialog.py'
if (-not (Test-Path -LiteralPath $pyScript)) { Write-Host "缺少 $pyScript"; exit 1 }

# ---------- 环境检查 ----------
# 优先 py -3（Windows 上最稳），再退回 python；Get-Command python 在某些环境会返回空
$pyExe = $null
$pyPre = @()
$launcher = (Get-Command py -ErrorAction SilentlyContinue).Source
if ($launcher) {
  $pyExe = $launcher; $pyPre = @('-3')
} else {
  $found = @(where.exe python 2>$null) | Where-Object { $_ -and $_ -notmatch 'WindowsApps' } | Select-Object -First 1
  if ($found) { $pyExe = $found }
}
if (-not $pyExe) { Write-Host '没找到 python，请先安装 Python 3 并加入 PATH。'; exit 1 }
Write-Host "Python：$pyExe $($pyPre -join ' ')"

& $pyExe @pyPre -c "import edge_tts" 2>&1 | Out-Null
if ($LASTEXITCODE -ne 0) {
  Write-Host '缺少 edge-tts，正在安装...'
  & $pyExe @pyPre -m pip install --upgrade edge-tts -q
  if ($LASTEXITCODE -ne 0) { Write-Host 'edge-tts 安装失败，检查网络或 pip 镜像。'; exit 1 }
}

# ---------- 收集输入 ----------
$src = $Path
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

Write-Host "女声(W)：$VoiceW"
Write-Host "男声(M)：$VoiceM"
Write-Host "提问(Q)：$VoiceQ"
Write-Host "旁白：$VoiceN    语速：$Rate"
Write-Host "输出：$OutDir"
Write-Host ''

$ok = 0
$fail = 0
foreach ($f in $files) {
  $name = [IO.Path]::GetFileNameWithoutExtension($f.Name)
  $name = ($name -replace '[\\/:*?"<>|]', '_').Trim()
  $mp3 = Join-Path $OutDir "$name.mp3"
  $srt = Join-Path $OutDir "$name.srt"

  if ((Test-Path $mp3) -and -not $Force) {
    Write-Host "[跳过] $name —— 已存在（加 -Force 覆盖）"
    continue
  }

  $raw = [IO.File]::ReadAllText($f.FullName, [Text.Encoding]::UTF8)
  if ($raw -notmatch '(?m)^\s*(?:\d+\.\s*)?(W|M|Q)\s*[:：]') {
    Write-Host "[提醒] $name —— 没有 W:/M:/Q: 标签，将只用旁白音色合成。"
  }

  Write-Host "[生成] $name ..."
  # edge-tts 走微软公开接口，偶发超时/限流；失败重试 3 次，间隔递增
  $out = $null
  $attempt = 0
  $maxAttempt = 3
  while ($attempt -lt $maxAttempt) {
    $attempt++
    $out = & $pyExe @pyPre $pyScript "--text-file=$($f.FullName)" "--out-media=$mp3" "--out-srt=$srt" `
      "--rate=$Rate" "--voice-w=$VoiceW" "--voice-m=$VoiceM" "--voice-q=$VoiceQ" "--voice-n=$VoiceN" 2>&1
    if ($LASTEXITCODE -eq 0) { break }
    if ($attempt -lt $maxAttempt) {
      Write-Host "  第 $attempt 次失败，$($attempt * 4) 秒后重试..."
      Start-Sleep -Seconds ($attempt * 4)
    }
  }
  if ($LASTEXITCODE -ne 0) {
    Write-Host "  失败：$($out | Select-Object -Last 3)"
    $fail++
    continue
  }
  $kb = [math]::Round((Get-Item $mp3).Length / 1KB, 0)
  Write-Host "  完成：$kb KB  $($out | Select-Object -Last 1)"
  $ok++
}

# ---------- 自检 ----------
$check = Join-Path $supp '检查素材.ps1'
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
}

Write-Host ''
Write-Host "完成：成功 $ok 个，失败 $fail 个。"
if ($fail -gt 0) { exit 1 }
