param(
    [Parameter(Mandatory=$true)][ValidatePattern('^[A-Za-z0-9_-]{3,80}$')][string]$PlanId,
    [Parameter(Mandatory=$true)][string]$Agent,
    [Parameter(Mandatory=$true)][string]$Actor,
    [Parameter(Mandatory=$true)][string]$KnowledgeNode,
    [Parameter(Mandatory=$true)][string]$Objective,
    [Parameter(Mandatory=$true)][string]$SourceReceiptId,
    [Parameter(Mandatory=$true)][string]$ResourceLimit,
    [Parameter(Mandatory=$true)][string]$NextReviewClock
)
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot '账本工具.ps1')
. (Join-Path $PSScriptRoot '配置工具.ps1')
foreach ($value in @($Actor,$KnowledgeNode,$Objective,$SourceReceiptId,$ResourceLimit)) {
    if ([string]::IsNullOrWhiteSpace($value)) { throw '后台计划字段不得为空。' }
}
[void](ConvertTo-WorldMinute $NextReviewClock)
$agents = @(Get-DispatchableAgentNames -ProjectRoot (Split-Path -Parent $PSScriptRoot))
if ($Agent -notin $agents) { throw "未配置的势力：$Agent" }
$path = Join-Path $PSScriptRoot '后台计划.json'
$ledger = Read-InteractionJson $path 'plans'
if (@($ledger.plans | Where-Object { $_.planId -eq $PlanId }).Count -gt 0) { throw "后台计划ID重复：$PlanId" }
$ledger.plans = @($ledger.plans) + @([pscustomobject]@{
    planId=$PlanId; agent=$Agent; actor=$Actor; knowledgeNode=$KnowledgeNode; objective=$Objective
    sourceReceiptId=$SourceReceiptId; resourceLimit=$ResourceLimit; nextReviewClock=$NextReviewClock
    status='active'; lastReviewClock=$null; lastOutcome=$null
})
Save-InteractionJson $path $ledger
Write-Output "后台计划已登记：$PlanId；下次检查 $NextReviewClock。登记本身不执行行动。"
