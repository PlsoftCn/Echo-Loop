# 把整理好的原文 JSON 拆成一堆 txt —— 每篇一个文件，文件名就是素材名。
# 这一步是「JSON」和「合成音频」之间的桥：TTS 脚本只认 txt，且用文件名当素材名。
#
# JSON 格式（数组，两字段就够）：
#   [
#     { "标题": "2013年听力B", "原文": "7. M: ...\nW: ...\nQ: ...\n\n8. ..." }
#   ]
# 字段名容错：标题/title/name；原文/text/content/script
#
# 用法：
#   pwsh -File 本地适配\json2txt.ps1 -Path .\原文.json
#   pwsh -File 本地适配\json2txt.ps1 -Path .\某目录          # 取目录里第一个 *.json
#   pwsh -File 本地适配\json2txt.ps1 -Path .\原文.json -OutDir .\文本

param(
  [Parameter(Mandatory = $true)][string]$Path,
  [string]$OutDir = '',
  [switch]$Force
)

$ErrorActionPreference = 'Stop'
$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$proj = Split-Path -Parent $here
if (-not $OutDir) { $OutDir = Join-Path $proj '我的补充\素材\文本' }

# ---------- 找 JSON ----------
$src = (Resolve-Path -LiteralPath $Path).Path
if (Test-Path -LiteralPath $src -PathType Container) {
  $jsons = Get-ChildItem -LiteralPath $src -File -Filter '*.json' | Sort-Object Name
  if ($jsons.Count -eq 0) { Write-Host "目录里没有 .json：$src"; exit 1 }
  # 优先挑名字里带「原文」的，否则用第一个
  $pick = $jsons | Where-Object { $_.Name -match '原文|听力|listening' } | Select-Object -First 1
  if (-not $pick) { $pick = $jsons[0] }
  $jsonFile = $pick.FullName
} else {
  $jsonFile = $src
}

Write-Host "读入：$jsonFile"
$raw = [IO.File]::ReadAllText($jsonFile, [Text.Encoding]::UTF8)
$data = $raw | ConvertFrom-Json
if ($null -eq $data) { Write-Host 'JSON 是空的。'; exit 1 }
$items = @($data)

function Get-Field($obj, [string[]]$names) {
  foreach ($n in $names) {
    $p = $obj.PSObject.Properties[$n]
    if ($p -and "$($p.Value)".Trim().Length -gt 0) { return "$($p.Value)" }
  }
  return $null
}

New-Item -ItemType Directory -Force -Path $OutDir | Out-Null
# 无 BOM 的 UTF-8：TTS 脚本按 utf-8 读，BOM 会把 \ufeff 送进第一句
$utf8 = New-Object System.Text.UTF8Encoding($false)

$ok = 0; $skip = 0; $fail = 0
$rows = @()

foreach ($it in $items) {
  $title = Get-Field $it @('标题', 'title', 'name')
  $text  = Get-Field $it @('原文', 'text', 'content', 'script')
  if (-not $title -or -not $text) { Write-Host '[跳过] 缺 标题 或 原文 字段'; $fail++; continue }

  $safe = ($title -replace '[\\/:*?"<>|]', '_').Trim()
  $out = Join-Path $OutDir "$safe.txt"
  if ((Test-Path -LiteralPath $out) -and -not $Force) {
    Write-Host "[跳过] $safe —— 已存在（加 -Force 覆盖）"
    $skip++
    continue
  }

  # 统一换行，去掉段首尾空白，保证每段是一句/一问
  $body = $text -replace "`r`n", "`n" -replace "`r", "`n"
  $body = (($body -split "`n") | ForEach-Object { $_.TrimEnd() }) -join "`n"
  $body = $body.Trim()

  [IO.File]::WriteAllText($out, $body, $utf8)

  $lines = ($body -split "`n" | Where-Object { $_.Trim().Length -gt 0 })
  $words = (($body -replace '[^\w''-]', ' ') -split '\s+' | Where-Object { $_ }).Count
  $rows += [pscustomobject]@{
    素材 = $safe; 段数 = $lines.Count; 词数 = $words;
    标签 = if ($body -match '(?m)^\s*(?:\d+\.\s*)?(W|M|Q)\s*[:：]') { '有 W/M/Q' } else { '无标签（全旁白）' }
  }
  $ok++
}

Write-Host ''
$rows | Format-Table -AutoSize | Out-String -Width 160 | Write-Host
Write-Host "输出目录：$OutDir"
Write-Host "完成：写出 $ok 个，跳过 $skip 个，失败 $fail 个。"
if ($fail -gt 0) { exit 1 }
