# 把本机配成「只读跟随」模式：能拉更新、不会误触发推送、连不上时快速失败
# 用在没有写权限的电脑 / 用的是没有仓库权限的账号上。
# 用法：pwsh -File 本地适配\配置只读模式.ps1
# 效果：
#   1) origin 指向公开地址，匿名可读（本项目仓库是 public，拉代码不需要登录）
#   2) 关闭凭据弹窗（credential.helper 置空），避免卡在登录窗口
#   3) origin 的推送地址设为 no_push：真去 push 会立刻报错，而不是干等认证超时
#   4) 网络卡死时 20 秒内失败，而不是默认的无限等

param(
  [string]$ProjectDir = '',
  [string]$OriginUrl = 'https://github.com/PlsoftCn/Echo-Loop.git',
  [string]$UpstreamUrl = 'https://github.com/echo-loop/Echo-Loop.git',
  [string]$Branch = 'main'
)

$ErrorActionPreference = 'Stop'
if (-not $ProjectDir) { $ProjectDir = Split-Path -Parent $PSScriptRoot }
Set-Location $ProjectDir
Write-Host "项目目录：$ProjectDir"

if (-not (Test-Path (Join-Path $ProjectDir '.git'))) {
  Write-Host '这里不是 git 仓库，先 clone 再来配置。'
  exit 1
}

function Invoke-Git { param([string[]]$Args) & git @Args 2>&1 | Out-Null }

# 1. 远程地址统一用 HTTPS 公开地址
$remotes = git remote
if ($remotes -contains 'origin') { Invoke-Git @('remote','set-url','origin',$OriginUrl) }
else { Invoke-Git @('remote','add','origin',$OriginUrl) }
if (-not ($remotes -contains 'upstream')) { Invoke-Git @('remote','add','upstream',$UpstreamUrl) }
Write-Host "  origin   -> $OriginUrl"
Write-Host "  upstream -> $UpstreamUrl"

# 2. 不在本机保存任何 GitHub 凭据，也不要弹登录窗
Invoke-Git @('config','--local','credential.helper','')
Write-Host '  credential.helper 已置空（不弹登录窗、不读取系统凭据）'

# 3. 推送地址设为 no_push，误触 push 时立刻失败
Invoke-Git @('config','--local','remote.origin.pushurl','no_push')
Write-Host '  origin 的 pushurl 已设为 no_push（只读保护）'

# 4. 网络劣化时快速失败
Invoke-Git @('config','--local','http.lowSpeedLimit','1000')
Invoke-Git @('config','--local','http.lowSpeedTime','20')
Write-Host '  http.lowSpeedLimit/lowSpeedTime 已设置（20 秒内无进展即失败）'

# 5. 让首次拉取有上游跟踪分支
Invoke-Git @('fetch','upstream','--prune')
Invoke-Git @('branch','--set-upstream-to',"origin/$Branch",$Branch)

Write-Host ''
Write-Host '只读模式配置完成。日常更新：'
Write-Host '  pwsh -File 本地适配\自动更新.ps1        # 默认从 upstream 取，不需要任何权限'
Write-Host ''
Write-Host '若本机改了代码想带回有写权限的电脑：'
Write-Host '  git format-patch origin/main --stdout > my-changes.patch'
Write-Host '  把 patch 拷到那台机器上 git am my-changes.patch'
