# 把 .doc / .docx 试卷批量转成纯文本（UTF-8），给「整理听力原文」这一步读。
# 只做格式转换，不做内容判断：转出来是整份卷子的全部文字，听力原文要人来挑。
#
# 用法：
#   pwsh -File 本地适配\doc2txt.ps1 -Path D:\某目录\英语中考卷
#   pwsh -File 本地适配\doc2txt.ps1 -Path .\2013年上海市中考英语真题及答案.doc
#
# 依赖：本机安装 Microsoft Word（走 COM，不装 pandoc / LibreOffice 也能用）。

param(
  [Parameter(Mandatory = $true)][string]$Path,
  [string]$OutDir = '',
  [switch]$Force
)

$ErrorActionPreference = 'Stop'

if (-not (Test-Path -LiteralPath $Path)) { Write-Host "输入不存在：$Path"; exit 1 }

$src = (Resolve-Path -LiteralPath $Path).Path
if (Test-Path -LiteralPath $src -PathType Container) {
  $files = Get-ChildItem -LiteralPath $src -File | Where-Object { $_.Extension -in '.doc', '.docx' } | Sort-Object Name
  if (-not $OutDir) { $OutDir = Join-Path $src '提取文本' }
} else {
  $files = @(Get-Item -LiteralPath $src)
  if (-not $OutDir) { $OutDir = Join-Path (Split-Path -Parent $src) '提取文本' }
}
if ($files.Count -eq 0) { Write-Host '没找到 .doc / .docx 文件。'; exit 1 }

New-Item -ItemType Directory -Force -Path $OutDir | Out-Null
Write-Host "共 $($files.Count) 个文件，输出到 $OutDir"
Write-Host ''

$word = $null
$ok = 0; $skip = 0; $fail = 0
$fails = @()

try {
  $word = New-Object -ComObject Word.Application
  $word.Visible = $false
  $word.DisplayAlerts = 0

  foreach ($f in $files) {
    $name = [IO.Path]::GetFileNameWithoutExtension($f.Name)
    $name = ($name -replace '[\\/:*?"<>|]', '_').Trim()
    $out = Join-Path $OutDir "$name.txt"

    if ((Test-Path -LiteralPath $out) -and -not $Force) {
      Write-Host "[跳过] $name —— 已存在（加 -Force 覆盖）"
      $skip++
      continue
    }

    Write-Host "[转换] $($f.Name) ..."
    $doc = $null
    try {
      # OpenNoRepairDialog + ReadOnly，避免 Word 弹「是否修复」「是否只读」
      $doc = $word.Documents.Open($f.FullName, [ref]$false, [ref]$true, [ref]$false)
      # FileFormat=2(wdFormatText)  Encoding=65001(UTF-8)
      $doc.SaveAs2($out, 2, [ref]$false, [ref]"", [ref]$false, [ref]"", [ref]$false, [ref]$false, [ref]$false, [ref]$false, [ref]$false, [ref]65001)
      $doc.Close([ref]$false)
      $doc = $null
      $kb = [math]::Round((Get-Item -LiteralPath $out).Length / 1KB, 0)
      Write-Host "  完成：$kb KB"
      $ok++
    } catch {
      $msgs = $_.Exception.Message
      Write-Host "  失败：$msgs"
      $fails += $name
      $fail++
      if ($doc) { try { $doc.Close([ref]$false) } catch {} ; $doc = $null }
    }
  }
} finally {
  if ($word) {
    try { $word.Quit() } catch {}
    try { [void][Runtime.InteropServices.Marshal]::ReleaseComObject($word) } catch {}
    [GC]::Collect(); [GC]::WaitForPendingFinalizers()
  }
}

Write-Host ''
Write-Host "完成：成功 $ok 个，跳过 $skip 个，失败 $fail 个。"
if ($fail -gt 0) {
  Write-Host ("失败清单：" + ($fails -join '、'))
  Write-Host '若某个文件打不开，先用 Word 手动打开另存一次，或确认它不是扫描件/加密文档。'
  exit 1
}
Write-Host "下一步：打开 $OutDir 里的 txt，按《自动生成素材操作说明》第 3.1 节判有没有卷末听力材料：有就照抄成 原文.json，没有就整节空缺。"
