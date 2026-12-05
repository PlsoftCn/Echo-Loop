# ASCII 入口：让「文本转素材-对话版.bat」不必在批处理里写中文路径。
# 真正的实现在 本地适配\文本转素材-对话版.ps1；这里只做参数转发。
param(
  [Parameter(Mandatory = $true)][string]$Path,
  [string]$Rate = '-10%',
  [string]$VoiceW = 'en-US-AriaNeural',
  [string]$VoiceM = 'en-US-GuyNeural',
  [string]$VoiceQ = 'en-US-JennyNeural',
  [string]$VoiceN = 'en-US-AriaNeural',
  [string]$OutDir = '',
  [switch]$ToApp,
  [switch]$Force
)

$impl = Join-Path $PSScriptRoot '本地适配\文本转素材-对话版.ps1'
if (-not (Test-Path -LiteralPath $impl)) {
  Write-Host 'Missing: 本地适配\文本转素材-对话版.ps1'
  exit 1
}

$psParams = @{ Path = $Path; Rate = $Rate; VoiceW = $VoiceW; VoiceM = $VoiceM; VoiceQ = $VoiceQ; VoiceN = $VoiceN }
if ($OutDir) { $psParams.OutDir = $OutDir }
if ($ToApp) { $psParams.ToApp = $true }
if ($Force) { $psParams.Force = $true }

& $impl @psParams
exit $LASTEXITCODE
