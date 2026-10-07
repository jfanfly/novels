param(
    [Parameter(Mandatory=$true)][string]$AgentName,
    [Parameter(Mandatory=$true)][string]$InstanceId,
    [Parameter(Mandatory=$true)][string]$Reason
)

$ErrorActionPreference = 'Stop'
$RegistryPath = Join-Path $PSScriptRoot '会话登记.json'
$registry = Get-Content -LiteralPath $RegistryPath -Raw -Encoding UTF8 | ConvertFrom-Json
$matches = @($registry.sessions | Where-Object { $_.agent -eq $AgentName -and $_.instanceId -eq $InstanceId })
if ($matches.Count -ne 1) { throw '找不到唯一的已登记会话。' }
if ($matches[0].state -ne 'active') { throw '此会话已经退役。' }
$matches[0].state = 'retired'
$matches[0] | Add-Member -NotePropertyName retiredAtUtc -NotePropertyValue ((Get-Date).ToUniversalTime().ToString('o')) -Force
$matches[0] | Add-Member -NotePropertyName retiredReason -NotePropertyValue $Reason -Force
[System.IO.File]::WriteAllText($RegistryPath, ($registry | ConvertTo-Json -Depth 12), [System.Text.UTF8Encoding]::new($false))
Write-Output "登记已退役：$AgentName / $InstanceId。该ID不得再次用于任务派发；仍须停止或关闭实际 Agent 运行。"
