# 【只在这台「同步机」上跑】把 upstream 的新代码吸收进自己的 Fork，并推送到 origin。
# 用法：pwsh -File 本地适配\同步上游到origin.ps1
#       pwsh -File 本地适配\同步上游到origin.ps1 -NoPush   # 只合并不推送，先看 diff
# 作用：其他电脑只需 git pull origin main，不必各自去访问 upstream、各自处理 rebase 冲突。
# 路径策略：根目录 = 本仓库上一级，全部相对推导。

param(
  [string]$UpstreamUrl = 'https://github.com/echo-loop/Echo-Loop.git',
  [string]$OriginName = 'origin',
  [string]$Branch = 'main',
  [switch]$NoPush
)

$ErrorActionPreference = 'Stop'
$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$proj = Split-Path -Parent $here
Set-Location $proj

# 0. 有未提交改动就先停下来，避免把半成品混进合并
$dirty = git status --porcelain
if ($dirty) {
  Write-Warning '工作区有未提交改动，请先处理：'
  $dirty | ForEach-Object { Write-Host "  $_" }
  exit 1
}

# 1. 确保 upstream 远程存在
if (-not ((git remote) -contains 'upstream')) {
  git remote add upstream $UpstreamUrl
  Write-Host "已添加 upstream: $UpstreamUrl"
}

# 2. 拉取上游
Write-Host '正在拉取 upstream ...'
git fetch upstream --prune
if ($LASTEXITCODE -ne 0) { Write-Warning '拉取 upstream 失败（网络/仓库地址）'; exit 1 }

$before = (git rev-parse --short HEAD)
# 3. 把本地适配提交叠加到上游最新之上
git rebase "upstream/$Branch"
if ($LASTEXITCODE -ne 0) {
  Write-Warning 'rebase 冲突。常见位置：pubspec.yaml（image 行）、windows/CMakeLists.txt。'
  Write-Warning '解决后：git add <文件> → git rebase --continue → 重新运行本脚本。'
  Write-Warning '想放弃这次合并：git rebase --abort'
  exit 1
}
$after = (git rev-parse --short HEAD)
Write-Host "本地分支：$before -> $after"

if ($NoPush) {
  Write-Host '已合并到本地（未推送）。确认无误后执行：git push origin main'
  exit 0
}

# 4. 推送，让其他电脑能直接 pull
Write-Host "正在推送到 $OriginName/$Branch ..."
git push $OriginName $Branch
if ($LASTEXITCODE -ne 0) {
  Write-Warning '推送失败。若是认证问题：确认当前登录的 GitHub 账号对该仓库有写权限（或改用自己被邀请为协作者的账号）。'
  exit 1
}

Write-Host ''
Write-Host '同步完成。其他电脑执行 本地适配\update_from_github.ps1 即可拿到这批更新。'
