param(
    [Parameter(Mandatory=$true)][ValidatePattern('^[A-Za-z0-9_-]{3,80}$')][string]$MessageId,
    [Parameter(Mandatory=$true)][string]$SourceReceiptId,
    [Parameter(Mandatory=$true)][string]$SenderAgent,
    [Parameter(Mandatory=$true)][string]$SenderNode,
    [Parameter(Mandatory=$true)][string]$RecipientAgent,
    [Parameter(Mandatory=$true)][string]$RecipientNode,
    [Parameter(Mandatory=$true)][string]$Channel,
    [Parameter(Mandatory=$true)][string]$Content,
    [Parameter(Mandatory=$true)][string]$SentWorldClock,
    [Parameter(Mandatory=$true)][string]$EarliestDeliveryClock
)
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot '账本工具.ps1')
. (Join-Path $PSScriptRoot '配置工具.ps1')
if ([string]::IsNullOrWhiteSpace($SourceReceiptId) -or [string]::IsNullOrWhiteSpace($SenderNode) -or [string]::IsNullOrWhiteSpace($RecipientNode) -or [string]::IsNullOrWhiteSpace($Channel) -or [string]::IsNullOrWhiteSpace($Content)) { throw '消息字段不得为空。' }
$agents = @(Get-DispatchableAgentNames -ProjectRoot (Split-Path -Parent $PSScriptRoot))
if ($SenderAgent -notin $agents -or $RecipientAgent -notin $agents) { throw '发送或接收势力不在配置中。' }
if ((ConvertTo-WorldMinute $EarliestDeliveryClock) -lt (ConvertTo-WorldMinute $SentWorldClock)) { throw '最早送达时刻早于发送时刻。' }
$path = Join-Path $PSScriptRoot '消息账本.json'
$ledger = Read-InteractionJson $path 'messages'
if (@($ledger.messages | Where-Object { $_.messageId -eq $MessageId }).Count -gt 0) { throw "消息ID重复：$MessageId" }
$ledger.messages = @($ledger.messages) + @([pscustomobject]@{
    messageId=$MessageId; sourceReceiptId=$SourceReceiptId; senderAgent=$SenderAgent; senderNode=$SenderNode
    recipientAgent=$RecipientAgent; recipientNode=$RecipientNode; channel=$Channel; content=$Content
    sentWorldClock=$SentWorldClock; earliestDeliveryClock=$EarliestDeliveryClock
    status='in_transit'; deliveredWorldClock=$null
})
Save-InteractionJson $path $ledger
Write-Output "外发消息已登记为在途：$MessageId；尚未进入接收方知识。"
