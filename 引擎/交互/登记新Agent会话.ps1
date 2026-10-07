param(
    [Parameter(Mandatory=$true)][string]$AgentName,
    [Parameter(Mandatory=$true)][string]$InstanceId,
    [switch]$FreshIsolatedContext
)

$ErrorActionPreference = 'Stop'
if (-not $FreshIsolatedContext) { throw '只能登记已用现役提示词新建、且未继承历史对话的隔离会话。' }
if ($InstanceId -notmatch '^[A-Za-z0-9:_-]{8,160}$') { throw '会话ID格式无效。' }
. (Join-Path $PSScriptRoot '会话工具.ps1')
. (Join-Path $PSScriptRoot '配置工具.ps1')

$projectRoot = Split-Path -Parent (Split-Path -Parent $MyInvocation.MyCommand.Path)
$agents = @((Get-AgentConfiguration -ProjectRoot $projectRoot).All)
if (@($agents | Where-Object { $_.name -eq $AgentName }).Count -ne 1) { throw "Agent配置中找不到唯一势力：$AgentName" }
$promptPath = Join-Path $projectRoot ("重建提示词\{0}.md" -f $AgentName)
if (-not (Test-Path -LiteralPath $promptPath)) { throw "现役提示词缺失：$promptPath" }

$interactionDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$version = Get-Content -LiteralPath (Join-Path $interactionDir '上下文版本.json') -Raw -Encoding UTF8 | ConvertFrom-Json
$RegistryPath = Join-Path $interactionDir '会话登记.json'
$registry = Get-Content -LiteralPath $RegistryPath -Raw -Encoding UTF8 | ConvertFrom-Json
if ([int]$registry.epoch -ne [int]$version.epoch) { throw '会话登记与上下文版本不一致，请先退役旧会话并更新登记。' }
if (@($registry.sessions | Where-Object { $_.instanceId -eq $InstanceId }).Count -gt 0) { throw '此会话ID曾经登记过，不得复用。' }
if ([int]$registry.schemaVersion -ne 2) { throw '会话登记 schemaVersion 必须为 2。' }
if (@($registry.sessions | Where-Object { $_.agent -eq $AgentName -and $_.state -eq 'active' }).Count -gt 0) {
    throw "$AgentName 已有可沿用的 active 会话；应继续使用它。只有授权范围变化、泄密、会话不可用或状态冲突时才先退役再新建。"
}

$agentConfig = @($agents | Where-Object { $_.name -eq $AgentName })[0]
$promptHash = (Get-FileHash -LiteralPath $promptPath -Algorithm SHA256).Hash
$scopeHash = Get-AgentScopeSha256 -AgentConfig $agentConfig

$entry = [pscustomobject]@{
    agent = $AgentName
    instanceId = $InstanceId
    epoch = [int]$version.epoch
    scopeSha256 = $scopeHash
    initialPromptSha256 = $promptHash
    lastPreparedPromptSha256 = $promptHash
    contextMode = 'isolated'
    state = 'active'
    useCount = 0
    lastPreparedRound = $null
    lastPreparedTaskId = $null
    lastPreparedWorldClock = $null
    assignmentHistory = @()
    registeredAtUtc = (Get-Date).ToUniversalTime().ToString('o')
}
$registry.sessions = @($registry.sessions) + @($entry)
[System.IO.File]::WriteAllText($RegistryPath, ($registry | ConvertTo-Json -Depth 12), [System.Text.UTF8Encoding]::new($false))
Write-Output ("已登记可复用隔离会话：{0}；版本 {1}；授权范围 SHA256 {2}；初始提示词 SHA256 {3}" -f $AgentName, $version.epoch, $entry.scopeSha256, $entry.initialPromptSha256)
