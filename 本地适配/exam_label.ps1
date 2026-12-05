# 从试卷文件名里推断「素材标签」：地区 + 考试类型。
# 地区只保留地名本身（去掉 市/省/自治区… 这些后缀），类型只认 中考 / 高考。
#
#   2013年上海市中考英语真题（解析卷）.doc      -> 标签 上海中考  前缀 2013年上海中考听力
#   2024年浙江省中考英语真题.doc               -> 标签 浙江中考  前缀 2024年浙江中考听力
#   2023年上海高考英语真题.docx                -> 标签 上海高考  前缀 2023年上海高考听力
#   2022年江苏省南京市中考英语真题.doc          -> 标签 江苏南京中考
#
# 用法：
#   pwsh -File 本地适配\exam_label.ps1 -Path 'D:\某目录\英语中考卷'   # 扫目录，列出每份卷子的建议前缀
#   pwsh -File 本地适配\exam_label.ps1 -FileName '2024年浙江省中考英语真题.doc'
#
# 推断不出来（没有「中考/高考」字样，比如「XX区一模」「全国卷」）时返回空，
# 这时在整理 JSON 时直接用 -Label 手动指定，别硬猜。

param(
  [string]$Path = '',
  [string]$FileName = '',
  [string[]]$Letters = @('A', 'B', 'C', 'D')
)

function Get-ExamLabel {
  param([Parameter(Mandatory = $true)][string]$FileName)

  $name = [IO.Path]::GetFileNameWithoutExtension($FileName)

  # 年份 + 地区 + 类型：允许「2024年」「2024 年」，地区里可以有空格
  $m = [regex]::Match($name, '^\s*(\d{4})\s*年\s*(.+?)(中考|高考)')
  if (-not $m.Success) { return $null }

  $year = $m.Groups[1].Value
  $region = $m.Groups[2].Value
  $type = $m.Groups[3].Value

  # 去掉行政区划后缀，只留地名；「江苏省南京市」->「江苏南京」
  $region = $region -replace '(特别行政区|自治区|维吾尔|壮族|回族|自治州|自治县|地区|省|市)', ''
  $region = $region -replace '\s+', ''
  $region = $region.Trim()

  if (-not $region) { return $null }
  if ($region.Length -gt 8) { return $null }   # 长到不像地名，多半是「某某区九年级」这种，交给人工

  return [pscustomobject]@{
    Year   = $year
    Region = $region
    Type   = $type
    Label  = "${region}${type}"
    Prefix = "${year}年${region}${type}听力"
    Names  = ($Letters | ForEach-Object { "${year}年${region}${type}听力${_}" }) -join ' / '
  }
}

function Show-Label($file) {
  $r = Get-ExamLabel -FileName $file.Name
  if ($r) {
    [pscustomobject]@{ 文件 = $file.Name; 标签 = $r.Label; 建议素材名 = $r.Names }
  } else {
    [pscustomobject]@{ 文件 = $file.Name; 标签 = '（推断不出）'; 建议素材名 = '请用 -Label 手动指定' }
  }
}

if ($FileName) {
  $r = Get-ExamLabel -FileName $FileName
  if (-not $r) { Write-Host "推断不出标签：$FileName"; exit 2 }
  Write-Host ("标签：{0}`n前缀：{1}`n素材名：{2}" -f $r.Label, $r.Prefix, $r.Names)
  exit 0
}

if (-not $Path) { Write-Host '要给 -Path（文件夹）或 -FileName（单个文件名）。'; exit 1 }
if (-not (Test-Path -LiteralPath $Path)) { Write-Host "路径不存在：$Path"; exit 1 }

$src = (Resolve-Path -LiteralPath $Path).Path
if (Test-Path -LiteralPath $src -PathType Container) {
  $files = Get-ChildItem -LiteralPath $src -File | Where-Object { $_.Extension -match '^\.docx?$' } | Sort-Object Name
} else {
  $files = @(Get-Item -LiteralPath $src)
}
if ($files.Count -eq 0) { Write-Host '没找到 .doc / .docx。'; exit 1 }

$rows = $files | ForEach-Object { Show-Label $_ }
$rows | Format-Table -AutoSize | Out-String -Width 160 | Write-Host

$labels = $rows | Where-Object { $_.标签 -ne '（推断不出）' } | Select-Object -ExpandProperty 标签 -Unique
Write-Host ("识别到 {0} 个标签：{1}" -f $labels.Count, ($labels -join '、'))
$bad = @($rows | Where-Object { $_.标签 -eq '（推断不出）' })
if ($bad.Count -gt 0) {
  Write-Host ("有 {0} 份推断不出，整理 JSON 时用 -Label 手动指定：" -f $bad.Count)
  $bad | ForEach-Object { Write-Host "  - $($_.文件)" }
}
Write-Host ''
Write-Host '把「建议素材名」直接用作 JSON 里的「标题」，命名就统一了。'
