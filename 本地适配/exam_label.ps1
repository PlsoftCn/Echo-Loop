# 从试卷里读「标签」和「听力分节标号」，拼出建议素材名。
#
#   - 标签 = 地区 + 中考/高考（地区去掉 市/省/自治区 等后缀）
#   - 标号 X = 试卷里听力各分节的真实标号，可能是 A/B/C/D，也可能是 Ⅰ/Ⅱ/Ⅲ 或 一/二/三
#     一律以读取为准：读出来什么就用什么，读不出来会明说，让你用 -Letters 指定
#
# 用法：
#   pwsh -File 本地适配\exam_label.ps1 -Path 'D:\某目录\英语中考卷'          # 扫目录，读 提取文本\*.txt
#   pwsh -File 本地适配\exam_label.ps1 -FileName '2024年浙江省中考英语真题.doc'
#   pwsh -File 本地适配\exam_label.ps1 -FileName 'xxx.doc' -Letters A,B,C,D  # 手动指定标号
#   pwsh -File 本地适配\exam_label.ps1 -FileName 'xxx.doc' -FromText '提取文本\xxx.txt'
#
# 只读，不写任何文件。

param(
  [string]$Path = '',
  [string]$FileName = '',
  [string]$FromText = '',
  [string[]]$Letters = @(),
  [int]$Sections = 0,
  [int]$DefaultSections = 4,
  [switch]$NoConvert
)

# -Letters 允许写成 一,二,三 / A,B,C / Ⅰ Ⅱ Ⅲ（-File 调用时逗号不会自动拆成数组）
if ($Letters.Count -gt 0) {
  $Letters = @($Letters | ForEach-Object { $_ -split '[,，、\s]+' } | Where-Object { $_ })
}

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
  }
}

# 从听说部分的纯文本里读分节标号。
# 支持三种写法：A. Listen / Ⅰ. Listen / 一、听力。
# 「I. Listening comprehension」这类总标题会被排除，它不是分节。
function Get-SectionMarks {
  param([string]$Text)

  if (-not $Text) { return @() }

  # 先框出听力区：起点找「Listening comprehension / 听力理解 / 一、听力」，终点找「Part 2 / 二、/ Grammar」
  $start = -1
  foreach ($k in @('Listening comprehension', '听力理解', '听力 Listening', '一、听力', 'Ⅰ. Listening')) {
    $p = $Text.IndexOf($k, [StringComparison]::OrdinalIgnoreCase)
    if ($p -ge 0 -and ($start -lt 0 -or $p -lt $start)) { $start = $p }
  }
  if ($start -lt 0) { $start = 0 }

  $end = $Text.Length
  foreach ($k in @('Part 2', 'Grammar and Vocabulary', '二、')) {
    $p = $Text.IndexOf($k, $start, [StringComparison]::OrdinalIgnoreCase)
    if ($p -gt $start -and $p -lt $end) { $end = $p }
  }
  # 听力区不至于占满整份卷子，兜底截 8000 字符，避免把笔试部分的「A.」「B.」也算进来
  if ($end - $start -gt 8000) { $end = $start + 8000 }
  $seg = $Text.Substring($start, $end - $start)

  $marks = New-Object System.Collections.Generic.List[string]
  $seen = @{}

  # 一行一个分节标题。真实卷子里标号写法很杂，这几种都得认：
  #   A. Listen...            A．Listen...（全角点）
  #   10．C．Listen...         行首带题号
  #   III. Listen...          罗马数字（有的年份上海卷 C 分节就是这么印的）
  #   一、听力理解
  $markRe = '^\s*(?:\d+\s*[．.、]\s*)?([A-Za-z]|I{1,3}V?|Ⅳ|Ⅴ|Ⅵ|Ⅰ|Ⅱ|Ⅲ|[一二三四五六七八九十]+)\s*[．.、]\s*(Listen|听)'

  foreach ($line in ($seg -split "`n")) {
    $l = $line.Trim()
    if ($l.Length -eq 0) { continue }
    if ($l -notmatch $markRe) { continue }

    $mk = $Matches[1]
    # 排除总标题：I. Listening comprehension / 听力理解
    if ($l -match 'Listening\s*[Cc]omprehension|听力理解') { continue }

    if (-not $seen.ContainsKey($mk)) { $seen[$mk] = $true; $marks.Add($mk) }
  }

  return $marks.ToArray()
}

# 把卷面标号统一对应成 A B C D E。
# 卷子印法五花八门：A / Ⅲ / III / 三 / 10．C．；这些都要落到字母上，顺序不能乱。
# 已经是字母的直接用；罗马数字、中文数字按数值换成对应字母。
function ConvertTo-LetterMarks {
  param([string[]]$Marks)

  $romanMap = @{
    'Ⅰ' = 1; 'Ⅱ' = 2; 'Ⅲ' = 3; 'Ⅳ' = 4; 'Ⅴ' = 5
    'I' = 1; 'II' = 2; 'III' = 3; 'IV' = 4; 'V' = 5
  }
  $cjkMap = @{ '一' = 1; '二' = 2; '三' = 3; '四' = 4; '五' = 5 }

  $letters = New-Object System.Collections.Generic.List[string]
  $notes = @()
  $seen = @{}

  foreach ($m in $Marks) {
    $letter = $null
    if ($m -match '^[A-Za-z]$') {
      $letter = $m.ToUpper()
    } elseif ($romanMap.ContainsKey($m)) {
      $letter = [string][char](64 + $romanMap[$m])
    } elseif ($m.Length -eq 1 -and $cjkMap.ContainsKey($m)) {
      $letter = [string][char](64 + $cjkMap[$m])
    } elseif ($m -match '^[一二三四五]$') {
      $letter = [string][char](64 + (@('一', '二', '三', '四', '五').IndexOf($m) + 1))
    }

    if (-not $letter) { continue }
    if ($seen.ContainsKey($letter)) { continue }
    $seen[$letter] = $true
    $letters.Add($letter)
    if ($letter -ne $m) { $notes += "$m→$letter" }
  }

  return [pscustomobject]@{
    Letters = $letters.ToArray()
    Note    = ($notes -join ' ')
  }
}

function Resolve-TextFile([string]$docFile) {  if ($FromText) { return $FromText }

  $dir = Split-Path -Parent $docFile
  $base = [IO.Path]::GetFileNameWithoutExtension($docFile)
  foreach ($cand in @(
      (Join-Path $dir "提取文本\$base.txt"),
      (Join-Path $dir "$base.txt")
    )) {
    if (Test-Path -LiteralPath $cand) { return $cand }
  }
  return $null
}

function Build-Row([System.IO.FileInfo]$file) {
  $label = Get-ExamLabel -FileName $file.Name
  if (-not $label) {
    return [pscustomobject]@{ 文件 = $file.Name; 标签 = '（推断不出）'; 标号 = '—'; 对应 = '—'; 建议素材名 = '请用 -Label 思路手动指定' }
  }

  $marks = @()
  $source = ''
  if ($Letters.Count -gt 0) {
    $marks = $Letters
    $source = '手动指定'
  } elseif ($Sections -gt 0) {
    $marks = @(0..($Sections - 1) | ForEach-Object { [string][char](65 + $_) })
    $source = "手动指定 $Sections 节"
  } else {
    $txt = Resolve-TextFile $file.FullName
    if ($txt) {
      $text = [IO.File]::ReadAllText($txt, [Text.Encoding]::UTF8)
      $marks = Get-SectionMarks $text
      $source = Split-Path -Leaf $txt
    }
  }

  if ($marks.Count -eq 0) {
    # 读不出标号（解析卷）不卡住：按「对照试卷确认分节」直接给默认节数的名字，并在清单里标明依据
    if ($DefaultSections -le 0) {
      return [pscustomobject]@{
        文件 = $file.Name; 标签 = $label.Label; 标号 = '（读不出）'; 对应 = '—'
        建议素材名 = '用 -Sections 4 或 -Letters A,B,C,D 指定'
      }
    }
    $letters = @(0..($DefaultSections - 1) | ForEach-Object { [string][char](65 + $_) })
    $names = ($letters | ForEach-Object { "$($label.Year)年$($label.Label)听力$_" }) -join ' / '
    return [pscustomobject]@{
      文件 = $file.Name; 标签 = $label.Label
      标号 = ("（读不出）按 {0} 节对应  ←{1}" -f $DefaultSections, $(if ($source) { $source } else { '未转文本' }))
      对应 = ($letters -join ' ')
      建议素材名 = $names
    }
  }

  # 不管卷面印的是 A / Ⅲ / 三，一律按顺序对应成 A B C D E
  $norm = ConvertTo-LetterMarks $marks
  $letters = $norm.Letters
  $mapNote = $norm.Note

  # 对应结果不是 A 开头的连续序列（卷面漏印某节，如 A C D）→ 按确认的节数补齐，不让缺口进素材名
  $expect = @(0..($letters.Count - 1) | ForEach-Object { [string][char](65 + $_) })
  if (($letters -join '') -ne ($expect -join '')) {
    $sections = if ($Sections -gt 0) { $Sections } elseif ($DefaultSections -gt 0) { $DefaultSections } else { $letters.Count }
    $letters = @(0..($sections - 1) | ForEach-Object { [string][char](65 + $_) })
    $mapNote = (@($mapNote, ("卷面缺节，按 {0} 节对应" -f $sections)) | Where-Object { $_ }) -join '；'
  }

  $names = ($letters | ForEach-Object { "$($label.Year)年$($label.Label)听力$_" }) -join ' / '
  $markCol = if ($mapNote) { "$($marks -join ' ') （{0}）" -f $mapNote } else { ($marks -join ' ') }
  return [pscustomobject]@{
    文件 = $file.Name
    标签 = $label.Label
    标号 = ($markCol + "  ←$source")
    对应 = ($letters -join ' ')
    建议素材名 = $names
  }
}

# ---------- 单文件 ----------
if ($FileName) {
  $fi = [IO.FileInfo]::new($FileName)
  $row = Build-Row $fi
  Write-Host ("文件：{0}" -f $row.文件)
  Write-Host ("标签：{0}" -f $row.标签)
  Write-Host ("标号：{0}" -f $row.标号)
  Write-Host ("素材名：{0}" -f $row.建议素材名)
  if ($row.标号 -like '*读不出*') { exit 2 }
  exit 0
}

# ---------- 目录 ----------
if (-not $Path) { Write-Host '要给 -Path（文件夹）或 -FileName（单个文件名）。'; exit 1 }
if (-not (Test-Path -LiteralPath $Path)) { Write-Host "路径不存在：$Path"; exit 1 }

$src = (Resolve-Path -LiteralPath $Path).Path
if (Test-Path -LiteralPath $src -PathType Container) {
  $files = Get-ChildItem -LiteralPath $src -File | Where-Object { $_.Extension -match '^\.docx?$' } | Sort-Object Name
} else {
  $files = @(Get-Item -LiteralPath $src)
}
if ($files.Count -eq 0) { Write-Host '没找到 .doc / .docx。'; exit 1 }

# 没转文本就先转，否则只能读到「读不出」。Word COM 一次搞定整目录
if (-not $NoConvert -and -not $FromText -and $Letters.Count -eq 0) {
  $missing = @($files | Where-Object { -not (Resolve-TextFile $_.FullName) })
  if ($missing.Count -gt 0) {
    Write-Host ("有 {0} 份还没转纯文本，先调 doc2txt（只读试卷，不改原件）..." -f $missing.Count)
    $convTarget = if (Test-Path -LiteralPath $src -PathType Container) { $src } else { Split-Path -Parent $src }
    & pwsh -NoProfile -ExecutionPolicy Bypass -File (Join-Path $PSScriptRoot 'doc2txt.ps1') -Path $convTarget | Out-Null
    Write-Host ''
  }
}

$rows = $files | ForEach-Object { Build-Row $_ }
$rows | Format-Table -AutoSize | Out-String -Width 200 | Write-Host

$labels = @($rows | Where-Object { $_.标签 -ne '（推断不出）' } | Select-Object -ExpandProperty 标签 -Unique)
if ($labels.Count -gt 0) { Write-Host ("识别到 {0} 个标签：{1}" -f $labels.Count, ($labels -join '、')) }

$noLabel = @($rows | Where-Object { $_.标签 -eq '（推断不出）' })
if ($noLabel.Count -gt 0) {
  Write-Host ''
  Write-Host ("有 {0} 份的标签推断不出（文件名里没有 中考/高考）：" -f $noLabel.Count)
  $noLabel | ForEach-Object { Write-Host "  - $($_.文件)" }
}

$noMark = @($rows | Where-Object { $_.标号 -like '*读不出*' })
if ($noMark.Count -gt 0) {
  Write-Host ''
  Write-Host ("有 {0} 份读不出分节标号（多是解析卷，听力区没有 A/B/C/D）：" -f $noMark.Count)
  $noMark | ForEach-Object { Write-Host "  - $($_.文件)" }
  Write-Host '这些请先跑 doc2txt 再读，或用 -Letters 手动指定实际标号（如 -Letters 一,二,三）。'
}

Write-Host ''
Write-Host '「素材名」直接用作 JSON 的「标题」，命名就和试卷标号一致了。'
