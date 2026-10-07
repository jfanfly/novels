param(
    [Parameter(Mandatory=$true)][string]$MessageId,
    [Parameter(Mandatory=$true)][string]$ActualDeliveryClock
)
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot '账本工具.ps1')
$path = Join-Path $PSScriptRoot '消息账本.json'
$ledger = Read-InteractionJson $path 'messages'
$match = @($ledger.messages | Where-Object { $_.messageId -eq $MessageId })
if ($match.Count -ne 1) { throw "消息ID不存在或重复：$MessageId" }
$message = $match[0]
if ($message.status -ne 'in_transit') { throw "消息不是在途状态：$MessageId" }
if ((ConvertTo-WorldMinute $ActualDeliveryClock) -lt (ConvertTo-WorldMinute ([string]$message.earliestDeliveryClock))) { throw '尚未到最早送达时刻。' }
$message.status = 'delivered'
$message.deliveredWorldClock = $ActualDeliveryClock
Save-InteractionJson $path $ledger
Write-Output "消息已确认送达：$MessageId；仅接收节点可据此知情。"
