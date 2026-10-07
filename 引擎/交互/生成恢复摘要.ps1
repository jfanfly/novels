param(
    [string]$ProjectRoot = (Split-Path -Parent $PSScriptRoot),
    [switch]$ResetAwaitingPlan
)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot '状态工具.ps1')
$statePath = Join-Path $ProjectRoot '当前状态.json'
$state = Read-CurrentState -ProjectRoot $ProjectRoot
$stateHash = Get-Utf8Sha256 -Path $statePath
$utf8 = [System.Text.UTF8Encoding]::new($false)

[System.IO.File]::WriteAllText((Join-Path $ProjectRoot '会话交接.md'), (Get-GeneratedHandoffText -State $state -StateSha256 $stateHash), $utf8)
[System.IO.File]::WriteAllText((Join-Path $ProjectRoot '世界状态.md'), (Get-GeneratedPublicStateText -State $state -StateSha256 $stateHash), $utf8)

$planPath = Join-Path $ProjectRoot '交互\当前任务计划.json'
$existingPlan = if (Test-Path -LiteralPath $planPath) { Get-Content -LiteralPath $planPath -Raw -Encoding UTF8 | ConvertFrom-Json } else { $null }
if ($ResetAwaitingPlan -or $null -eq $existingPlan -or [string]$existingPlan.status -eq 'awaiting_player') {
    [System.IO.File]::WriteAllText($planPath, (Get-GeneratedAwaitingPlanJson -State $state), $utf8)
} else {
    Write-Output "当前任务计划状态为 $($existingPlan.status)，未覆盖进行中的计划。"
}
Write-Output "恢复摘要已生成；状态源 SHA256 $stateHash"
