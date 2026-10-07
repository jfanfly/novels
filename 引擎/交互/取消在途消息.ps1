param(
    [Parameter(Mandatory=$true)][string]$MessageId,
    [Parameter(Mandatory=$true)][string]$Reason
)
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot '账本工具.ps1')
if ([string]::IsNullOrWhiteSpace($Reason)) { throw '取消原因不得为空。' }
$path = Join-Path $PSScriptRoot '消息账本.json'
$ledger = Read-InteractionJson $path 'messages'
$match = @($ledger.messages | Where-Object { $_.messageId -eq $MessageId })
if ($match.Count -ne 1) { throw "消息ID不存在或重复：$MessageId" }
$message = $match[0]
if ($message.status -ne 'in_transit') { throw '只能取消在途消息。' }
$message.status = 'cancelled'
$message | Add-Member -NotePropertyName cancellationReason -NotePropertyValue $Reason -Force
Save-InteractionJson $path $ledger
Write-Output "在途消息已取消：$MessageId；不进入接收方知识。"
