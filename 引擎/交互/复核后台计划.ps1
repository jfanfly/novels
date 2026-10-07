param(
    [Parameter(Mandatory=$true)][string]$PlanId,
    [Parameter(Mandatory=$true)][ValidateSet('active','completed','cancelled')][string]$Status,
    [Parameter(Mandatory=$true)][string]$ReviewClock,
    [Parameter(Mandatory=$true)][string]$Outcome,
    [string]$NextReviewClock
)
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot '账本工具.ps1')
if ([string]::IsNullOrWhiteSpace($Outcome)) { throw '复核结果不得为空。' }
$path = Join-Path $PSScriptRoot '后台计划.json'
$ledger = Read-InteractionJson $path 'plans'
$match = @($ledger.plans | Where-Object { $_.planId -eq $PlanId })
if ($match.Count -ne 1) { throw "后台计划ID不存在或重复：$PlanId" }
$plan = $match[0]
if ($plan.status -ne 'active') { throw '只能复核活动中的计划。' }
$reviewMinute = ConvertTo-WorldMinute $ReviewClock
if ($reviewMinute -lt (ConvertTo-WorldMinute ([string]$plan.nextReviewClock))) { throw '未到计划检查时刻。' }
if ($Status -eq 'active') {
    if ([string]::IsNullOrWhiteSpace($NextReviewClock) -or (ConvertTo-WorldMinute $NextReviewClock) -le $reviewMinute) { throw '继续活动的计划必须设置晚于本次复核的下次检查时刻。' }
    $plan.nextReviewClock = $NextReviewClock
} elseif (-not [string]::IsNullOrWhiteSpace($NextReviewClock)) { throw '已完成或取消的计划不得设置下次检查时刻。' }
$plan.status = $Status
$plan.lastReviewClock = $ReviewClock
$plan.lastOutcome = $Outcome
Save-InteractionJson $path $ledger
Write-Output "后台计划已复核：$PlanId，状态 $Status。"
