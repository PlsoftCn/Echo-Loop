# 一键生成素材：跑完「JSON → txt → mp3+srt → 自检」。
# 入口是项目根的「一键生成素材.bat」；也可以直接：
#   pwsh -File scripts\gen_media.ps1 -Path 'D:\某目录\原文.json'
#
# 放在 scripts\ 是为了让 .bat 里只出现 ASCII 路径（批处理对中文路径很脆）。
#
# 设计原则：能机械做的全自动，需要判断的（从试卷里挑出听力原文、重写对话）不假装能自动，
# 而是先把试卷转成纯文本、把规则讲清楚，然后把球交回给人/模型。
#
# 返回码：0 = 素材已生成；2 = 需要先整理 原文.json；1 = 出错

param(
  [Parameter(Mandatory = $true)][string]$Path,
  [switch]$Force,
  [switch]$ToApp,
  [switch]$SkipSynth,
  [switch]$PreviewTitles,
  [switch]$Yes,
  [string]$OutDir = ''
)

$ErrorActionPreference = 'Stop'
$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$proj = Split-Path -Parent $here
$impl = Join-Path $proj '本地适配'
$genDir = Join-Path $proj '我的补充\素材\生成'
$txtDir = Join-Path $proj '我的补充\素材\文本'

# 临时改输出位置（试听、对比、隔离测试）。文本目录跟着走，避免覆盖正式中间产物
if ($OutDir) {
  $genDir = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($OutDir)
  $txtDir = Join-Path $genDir '文本'
}

Write-Host '=========================================='
Write-Host '  Echo Loop 一键生成素材'
Write-Host '=========================================='

$src = (Resolve-Path -LiteralPath $Path).Path
if (Test-Path -LiteralPath $src -PathType Leaf) { $dir = Split-Path -Parent $src } else { $dir = $src }
Write-Host "输入：$dir"
Write-Host ''

# ---------- 1) 找整理好的 JSON ----------
$jsons = @(Get-ChildItem -LiteralPath $dir -File -Filter '*.json' | Sort-Object Name)
$json = $null
if ($jsons.Count -gt 0) {
  $json = ($jsons | Where-Object { $_.Name -match '原文|听力|listening' } | Select-Object -First 1)
  if (-not $json) { $json = $jsons[0] }
}

if (-not $json) {
  Write-Host '[1/3] 没找到原文 JSON'
  $docs = @(Get-ChildItem -LiteralPath $dir -File | Where-Object { $_.Extension -in '.doc', '.docx' })
  if ($docs.Count -gt 0) {
    Write-Host "      发现 $($docs.Count) 份 Word 试卷，先转成纯文本供整理..."
    & pwsh -NoProfile -ExecutionPolicy Bypass -File (Join-Path $impl 'doc2txt.ps1') -Path $dir
    Write-Host ''
    Write-Host '      已转到：' (Join-Path $dir '提取文本')
  }
  Write-Host ''
  Write-Host '需要一步人工判断：听力原文只可能出现在卷末「听力材料 / Tape script」里。'
  Write-Host '请按《自动生成素材操作说明》第 3.1 节判定：有就照抄成 原文.json 放回，没有就整节空缺（不要重建、不要仿写）：'
  Write-Host "      $dir\原文.json"
  Write-Host '然后重新运行本脚本，后面的全部自动完成。'
  exit 2
}

Write-Host "[1/3] 使用 JSON：$($json.Name)"

# ---------- 1.5) 命名确认（先取名字，人点头再干活） ----------
Write-Host ''
Write-Host '素材名清单（= JSON 标题 = txt 文件名 = App 里的素材名）'

$raw = [IO.File]::ReadAllText($json.FullName, [Text.Encoding]::UTF8)
$items = @($raw | ConvertFrom-Json)

function Get-F ($obj, [string[]]$names) {
  foreach ($n in $names) {
    $p = $obj.PSObject.Properties[$n]
    if ($p -and "$($p.Value)".Trim().Length -gt 0) { return "$($p.Value)" }
  }
  return $null
}

$existing = @{}
if (Test-Path -LiteralPath $genDir) {
  Get-ChildItem -LiteralPath $genDir -File -Filter '*.mp3' | ForEach-Object { $existing[$_.BaseName] = $true }
}

$rows = @()
$seen = @{}
$namingBad = @()
$dupes = @()
$willOverwrite = @()
$willAdd = @()
foreach ($it in $items) {
  $title = Get-F $it @('标题', 'title', 'name')
  $text = Get-F $it @('原文', 'text', 'content', 'script')
  if (-not $title) { $namingBad += '（缺 标题 字段）'; continue }
  $safe = ($title -replace '[\\/:*?"<>|]', '_').Trim()
  $flag = @()
  # 标题结构：{年}年{标签}听力{X}。X 是试卷里该分节的真实标号，A-D / 一、二、三 / Ⅰ Ⅱ Ⅲ 都算合法
  $label = ''
  $lm = [regex]::Match($safe, '^\d{4}年(.+?)听力(.+)$')
  if ($lm.Success) {
    $label = $lm.Groups[1].Value
    $mark = $lm.Groups[2].Value
    if ($label -notmatch '(中考|高考)$') { $flag += '标签非中考/高考'; $namingBad += $safe }
    elseif ($label -match '(市|省|自治区|特别行政区)') { $flag += '标签含行政区后缀' }
    if ($mark -notmatch '^([A-Za-z]|[一二三四五六七八九十]+|[ⅠⅡⅢⅣⅤⅥⅦ]+)$') {
      $flag += '标号不合法'; $namingBad += $safe
    }
  } else {
    $flag += '格式不符'; $namingBad += $safe
  }
  if ($seen.ContainsKey($safe)) { $flag += '组内重名'; $dupes += $safe }
  $seen[$safe] = $true
  if ($existing.ContainsKey($safe)) { $flag += '已存在(跳过)' } else { $willAdd += $safe }
  $rows += [pscustomobject]@{
    素材名 = $safe
    标签   = if ($label) { $label } else { '—' }
    词数   = if ($text) { ((($text -replace '[^\w''-]', ' ') -split '\s+') | Where-Object { $_ }).Count } else { 0 }
    标记   = ($flag -join '、')
  }
}

$rows | Format-Table -AutoSize | Out-String -Width 140 | Write-Host
Write-Host ("共 {0} 条：新增 {1} 条，已存在会跳过 {2} 条" -f $rows.Count, $willAdd.Count, ($rows.Count - $willAdd.Count))
$labels = @($rows | Where-Object { $_.标签 -ne '—' } | Select-Object -ExpandProperty 标签 -Unique)
if ($labels.Count -gt 0) { Write-Host ("标签：{0}" -f ($labels -join '、')) }
if ($namingBad.Count -gt 0) { Write-Host ("⚠ 命名格式不符（应为 YYYY年+地区+中考/高考+听力X）：" + ($namingBad -join '、')) -ForegroundColor Yellow }
if ($dupes.Count -gt 0) { Write-Host ("⚠ 组内重名：" + ($dupes -join '、')) -ForegroundColor Yellow }

if ($PreviewTitles) {
  Write-Host ''
  Write-Host '只预览，未生成任何文件（-PreviewTitles）。'
  exit 0
}

if (-not $Yes) {
  if ([Console]::IsInputRedirected) {
    Write-Host ''
    Write-Host '确认以上素材名后再跑：加 -Yes，或在窗口里双击 bat 手输 y。'
    exit 4
  }
  Write-Host ''
  if ($namingBad.Count -gt 0 -or $dupes.Count -gt 0) {
    $ans = Read-Host '以上命名有问题，仍要继续吗？(y/N)'
  } else {
    $ans = Read-Host "以上 $($rows.Count) 个素材名是否正确？(Y/n)"
  }
  if ($ans -notmatch '^[Yy]') {
    Write-Host '已取消，未生成任何文件。改好 JSON 的「标题」再跑。'
    exit 4
  }
}

# ---------- 2) JSON → txt ----------
Write-Host ''
Write-Host '[2/3] 拆分成 txt（文件名 = 素材名）'
$jArgs = @{ Path = $json.FullName; OutDir = $txtDir }
if ($Force) { $jArgs.Force = $true }
& pwsh -NoProfile -ExecutionPolicy Bypass -File (Join-Path $impl 'json2txt.ps1') @jArgs
if ($LASTEXITCODE -ne 0) { Write-Host '拆分失败，终止。'; exit 1 }

if ($SkipSynth) {
  Write-Host ''
  Write-Host '已按要求跳过合成（-SkipSynth）。'
  exit 0
}

# ---------- 3) txt → mp3 + srt ----------
Write-Host ''
Write-Host '[3/3] 合成音频与字幕（edge-tts，需要联网）'
$tArgs = @{ Path = $txtDir; OutDir = $genDir }
if ($Force) { $tArgs.Force = $true }
if ($ToApp) { $tArgs.ToApp = $true }
& pwsh -NoProfile -ExecutionPolicy Bypass -File (Join-Path $impl '文本转素材-对话版.ps1') @tArgs
$rc = $LASTEXITCODE

Write-Host ''
if ($rc -eq 0) {
  Write-Host "完成。素材在：$genDir"
  Write-Host '导入方式：App → 资源库 → 导入，选这个目录（mp3 与同名 srt 会自动配对）。'
} else {
  Write-Host "合成有失败项，见上面的红色提示。已完成的文件仍可用。"
}
exit $rc

