# push_github.ps1 —— 没装 git 也能把工程推到 GitHub（走 REST API，逐个文件 PUT）
# 用法:
#   $env:GH_TOKEN = "ghp_xxx"      # 需要 repo + workflow 权限的 PAT
#   pwsh -File push_github.ps1 -Repo FudaiEye
param(
    [string]$Token = $env:GH_TOKEN,
    [string]$Repo  = "FudaiEye",
    [string]$Owner = "",
    [string]$Root  = $PSScriptRoot
)
$ErrorActionPreference = "Stop"
if (-not $Token) { throw "缺 Token：先 `$env:GH_TOKEN = 'ghp_xxx'（github.com/settings/tokens，勾 repo + workflow）" }
$api = "https://api.github.com"
$h = @{ Authorization = "Bearer $Token"; "User-Agent" = "ps"; Accept = "application/vnd.github+json" }

if (-not $Owner) { $Owner = (Invoke-RestMethod "$api/user" -Headers $h).login }
Write-Host "owner = $Owner  repo = $Repo"

try {
    Invoke-RestMethod "$api/user/repos" -Method Post -Headers $h -Body (@{ name = $Repo; private = $false; auto_init = $false } | ConvertTo-Json) | Out-Null
    Write-Host "仓库已创建"
} catch { Write-Host "建仓返回: $($_.ErrorDetails.Message)" }

$files = Get-ChildItem $Root -Recurse -File | Where-Object { $_.FullName -notmatch '\\\.git\\' }
$ok = 0; $fail = 0
foreach ($f in $files) {
    $rel = $f.FullName.Substring($Root.Length + 1).Replace('\', '/')
    $b64 = [Convert]::ToBase64String([IO.File]::ReadAllBytes($f.FullName))
    $sha = $null
    try { $sha = (Invoke-RestMethod "$api/repos/$Owner/$Repo/contents/$rel" -Headers $h).sha } catch {}
    $payload = @{ message = "add $rel"; content = $b64 }
    if ($sha) { $payload.message = "update $rel"; $payload.sha = $sha }
    try {
        Invoke-RestMethod "$api/repos/$Owner/$Repo/contents/$rel" -Method Put -Headers $h -Body ($payload | ConvertTo-Json) | Out-Null
        $ok++; Write-Host "ok   $rel"
    } catch { $fail++; Write-Host "FAIL $rel : $($_.ErrorDetails.Message)" }
}
Write-Host "`n上传完成: 成功 $ok / 失败 $fail"
Write-Host "Actions 页: https://github.com/$Owner/$Repo/actions"
Write-Host "取 IPA:  Invoke-RestMethod `"$api/repos/$Owner/$Repo/actions/artifacts`" -Headers @{Authorization=`"Bearer $Token`"}"
