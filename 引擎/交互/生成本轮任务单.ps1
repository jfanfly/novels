param()

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot '账本工具.ps1')
. (Join-Path $PSScriptRoot '会话工具.ps1')
. (Join-Path $PSScriptRoot '配置工具.ps1')
$projectRoot = Split-Path -Parent $PSScriptRoot
$PlanPath = Join-Path $PSScriptRoot '当前任务计划.json'
$RegistryPath = Join-Path $PSScriptRoot '会话登记.json'
$plan = Get-Content -LiteralPath $PlanPath -Raw -Encoding UTF8 | ConvertFrom-Json
if ([int]$plan.schemaVersion -ne 1) { throw '任务计划 schemaVersion 必须为 1。' }
if ($plan.status -eq 'awaiting_player' -or $plan.status -eq 'draft') {
    Write-Output ("任务计划状态为 {0}；未生成或派发任何任务单。" -f $plan.status)
    return
}
if ($plan.status -ne 'sealed') { throw "未知任务计划状态：$($plan.status)" }

# 玩家主角授权只供导演门禁使用，不写入任何势力任务单，避免其他 Agent 后手得知玩家意图。
if (-not ($plan.PSObject.Properties.Name -contains 'protagonistAuthorization')) { throw '封存计划缺少 protagonistAuthorization。' }
$protagonistAuthorization = $plan.protagonistAuthorization
if ([string]$protagonistAuthorization.status -notin @('not_involved','player_authorized')) { throw '封存计划的 protagonistAuthorization.status 只能是 not_involved 或 player_authorized。' }
if ([string]$protagonistAuthorization.status -eq 'player_authorized') {
    if ([string]::IsNullOrWhiteSpace([string]$protagonistAuthorization.verbatimInput)) { throw '涉及玩家主角的封存计划必须逐字保存玩家输入。' }
    if (@($protagonistAuthorization.authorizedActions).Count -eq 0) { throw '涉及玩家主角的封存计划必须列出已明确授权动作。' }
    if (@($protagonistAuthorization.prohibitedInferences).Count -eq 0) { throw '涉及玩家主角的封存计划必须列出禁止推断项。' }
}

$currentStatePath = Join-Path $projectRoot '当前状态.json'
$currentState = Get-Content -LiteralPath $currentStatePath -Raw -Encoding UTF8 | ConvertFrom-Json
if ($currentState.PSObject.Properties.Name -contains 'currentScene') {
    if ([string]$plan.sceneContinuationRef -ne [string]$currentState.currentScene.continuationPath -or
        [string]$plan.sceneContinuationSha256 -ne [string]$currentState.currentScene.continuationSha256) {
        throw '封存计划没有引用现役当前场景续接摘要及其哈希。'
    }
    $continuationPath = Join-Path $projectRoot ([string]$plan.sceneContinuationRef)
    if (-not (Test-Path -LiteralPath $continuationPath)) { throw '当前场景续接摘要不存在。' }
    if ((Get-FileHash -LiteralPath $continuationPath -Algorithm SHA256).Hash -ne [string]$plan.sceneContinuationSha256) { throw '当前场景续接摘要哈希已变化，须重新封存计划。' }
}

$handoff = Get-Content -LiteralPath (Join-Path $projectRoot '会话交接.md') -Raw -Encoding UTF8
$roundMatch = [regex]::Match($handoff, '当前时间：第\s*(\d+)\s*回合已完成')
$clockMatch = [regex]::Match($handoff, '(?m)^-\s*世界时钟：([^\r\n]+)')
if (-not $roundMatch.Success -or -not $clockMatch.Success) { throw '会话交接缺少可核对的已完成回合或世界时钟。' }
if ([int]$plan.round -ne ([int]$roundMatch.Groups[1].Value + 1)) { throw '任务计划回合号与会话交接的下一回合不符。' }
if ([string]$plan.worldClock -ne $clockMatch.Groups[1].Value.Trim().TrimEnd('。')) { throw '任务计划世界时钟与会话交接不符。' }
foreach ($field in @('windowStart','windowEndLimit')) {
    if ([string]::IsNullOrWhiteSpace([string]$plan.$field)) { throw "封存计划缺少 $field。" }
}
$startMinute = ConvertTo-WorldMinute ([string]$plan.windowStart)
$endMinute = ConvertTo-WorldMinute ([string]$plan.windowEndLimit)
if ($endMinute -lt $startMinute) { throw '行动窗口结束早于开始。' }

$config = @((Get-AgentConfiguration -ProjectRoot $projectRoot).All)
$allowed = @{}
foreach ($agent in $config) { $allowed[[string]$agent.name] = $true }
$agentConfig = @{}
foreach ($agent in $config) { $agentConfig[[string]$agent.name] = $agent }
$messageLedger = Read-InteractionJson (Join-Path $PSScriptRoot '消息账本.json') 'messages'
$backgroundLedger = Read-InteractionJson (Join-Path $PSScriptRoot '后台计划.json') 'plans'
$messageIds = @{}
foreach ($message in @($messageLedger.messages)) {
    if ([string]::IsNullOrWhiteSpace([string]$message.messageId) -or $messageIds.ContainsKey([string]$message.messageId)) { throw '消息账本存在空白或重复ID。' }
    $messageIds[[string]$message.messageId] = $message
}
$backgroundIds = @{}
foreach ($background in @($backgroundLedger.plans)) {
    if ([string]::IsNullOrWhiteSpace([string]$background.planId) -or $backgroundIds.ContainsKey([string]$background.planId)) { throw '后台计划账本存在空白或重复ID。' }
    $backgroundIds[[string]$background.planId] = $background
}
$version = Get-Content -LiteralPath (Join-Path $PSScriptRoot '上下文版本.json') -Raw -Encoding UTF8 | ConvertFrom-Json
$registry = Get-Content -LiteralPath $RegistryPath -Raw -Encoding UTF8 | ConvertFrom-Json
if ([int]$registry.epoch -ne [int]$version.epoch) { throw '会话登记与上下文版本不一致。' }
if ([int]$registry.schemaVersion -ne 2) { throw '会话登记 schemaVersion 必须为 2。' }
$participants = @($plan.participants)
if ($participants.Count -eq 0) { throw '封存计划没有涉事势力。' }
$seenAgents = @{}
$seenTasks = @{}
$includedBackgroundIds = @{}
$packets = [System.Collections.Generic.List[object]]::new()

foreach ($participant in $participants) {
    $agentName = [string]$participant.agent
    $taskId = [string]$participant.taskId
    if (-not $allowed.ContainsKey($agentName)) { throw "未配置的势力：$agentName" }
    if ($seenAgents.ContainsKey($agentName)) { throw "一个提交窗口内重复出现势力：$agentName" }
    if ($taskId -notmatch '^[A-Za-z0-9_-]{3,80}$' -or $seenTasks.ContainsKey($taskId)) { throw "任务单ID无效或重复：$taskId" }
    $seenAgents[$agentName] = $true
    $seenTasks[$taskId] = $true
    foreach ($field in @('actor','knowledgeNode','question','resourceLimit')) {
        if ([string]::IsNullOrWhiteSpace([string]$participant.$field)) { throw "$agentName 缺少 $field。" }
    }
    $level = [regex]::Match([string]$participant.knowledgeNode, '^L[0-4]').Value
    if (-not $level) { throw "$agentName 的知情节点必须以 L0—L4 开头。" }
    $configuredLevels = if ($agentConfig[$agentName].PSObject.Properties.Name -contains 'promptKnowledgeLevels') { @($agentConfig[$agentName].promptKnowledgeLevels) } else { @() }
    if ($configuredLevels.Count -gt 0 -and $level -notin $configuredLevels) { throw "$agentName 当前提示词未授权 $level；须先制作授权视图、重建提示词并使用新隔离会话。" }
    $observations = @($participant.observations)
    if ($observations.Count -eq 0) { throw "$agentName 没有附来源的可观察事实。" }
    foreach ($observation in $observations) {
        if ([string]::IsNullOrWhiteSpace([string]$observation.fact) -or [string]::IsNullOrWhiteSpace([string]$observation.source)) {
            throw "$agentName 的可观察事实缺少内容或来源。"
        }
    }
    if ($participant.PSObject.Properties.Name -contains 'deliveredMessages' -and @($participant.deliveredMessages | Where-Object { $null -ne $_ }).Count -gt 0) { throw "$agentName 仍使用手填已送达消息；请改用 deliveredMessageIds 引用消息账本。" }
    $delivered = [System.Collections.Generic.List[object]]::new()
    $seenMessageIds = @{}
    foreach ($id in @($participant.deliveredMessageIds | Where-Object { $null -ne $_ })) {
        if ($seenMessageIds.ContainsKey([string]$id)) { throw "$agentName 重复引用消息ID：$id" }
        $seenMessageIds[[string]$id] = $true
        if (-not $messageIds.ContainsKey([string]$id)) { throw "$agentName 引用了不存在的消息：$id" }
        $message = $messageIds[[string]$id]
        if ($message.status -ne 'delivered' -or [string]::IsNullOrWhiteSpace([string]$message.deliveredWorldClock)) { throw "$agentName 引用了未送达消息：$id" }
        if ($message.recipientAgent -ne $agentName -or $message.recipientNode -ne [string]$participant.knowledgeNode) { throw "$agentName 的消息接收节点不匹配：$id" }
        if ((ConvertTo-WorldMinute ([string]$message.deliveredWorldClock)) -gt $startMinute) { throw "$agentName 的消息在任务窗口开始时尚未送达：$id" }
        $delivered.Add($message)
    }
    $dueBackground = [System.Collections.Generic.List[object]]::new()
    foreach ($id in @($participant.backgroundPlanIds | Where-Object { $null -ne $_ })) {
        if ($includedBackgroundIds.ContainsKey([string]$id)) { throw "后台计划重复引用：$id" }
        $includedBackgroundIds[[string]$id] = $true
        if (-not $backgroundIds.ContainsKey([string]$id)) { throw "后台计划不存在：$id" }
        $background = $backgroundIds[[string]$id]
        if ($background.status -ne 'active' -or $background.agent -ne $agentName -or $background.knowledgeNode -ne [string]$participant.knowledgeNode) { throw "后台计划状态或知情节点不匹配：$id" }
        if ((ConvertTo-WorldMinute ([string]$background.nextReviewClock)) -gt $endMinute) { throw "后台计划尚未到检查时刻：$id" }
        $dueBackground.Add($background)
    }

    $promptPath = Join-Path $projectRoot ("重建提示词\{0}.md" -f $agentName)
    if (-not (Test-Path -LiteralPath $promptPath)) { throw "$agentName 的现役提示词缺失。" }
    $promptHash = (Get-FileHash -LiteralPath $promptPath -Algorithm SHA256).Hash
    $scopeHash = Get-AgentScopeSha256 -AgentConfig $agentConfig[$agentName]
    $requestedSessionId = if ($participant.PSObject.Properties.Name -contains 'sessionId') { [string]$participant.sessionId } else { '' }
    $activeForAgent = @($registry.sessions | Where-Object { $_.agent -eq $agentName -and $_.state -eq 'active' })
    $eligible = @($activeForAgent | Where-Object { Test-ReusableAgentSession -Session $_ -AgentName $agentName -Epoch ([int]$version.epoch) -ScopeSha256 $scopeHash })
    if (-not [string]::IsNullOrWhiteSpace($requestedSessionId)) {
        $eligible = @($eligible | Where-Object { $_.instanceId -eq $requestedSessionId })
    }
    if ($eligible.Count -ne 1) {
        if ($activeForAgent.Count -gt 0) {
            throw "$agentName 存在 active 会话，但版本或授权范围不匹配；须先退役旧会话并新建隔离会话。"
        }
        throw "$agentName 没有可用的 active 隔离会话；请先登记新会话。"
    }
    $active = $eligible[0]
    $priorUseCount = if ($null -eq $active.useCount) { 0 } else { [int]$active.useCount }
    $priorAssignment = @(@($active.assignmentHistory) | Where-Object { [int]$_.round -eq [int]$plan.round -and [string]$_.taskId -eq $taskId })
    $sessionUseMode = if ($priorAssignment.Count -eq 1) {
        [string]$priorAssignment[0].useMode
    } elseif ($priorUseCount -eq 0) {
        '首次使用'
    } else {
        '条件复用'
    }
    if ($null -ne $active.lastPreparedRound -and [int]$active.lastPreparedRound -ge [int]$plan.round -and [string]$active.lastPreparedTaskId -ne $taskId) {
        throw "$agentName 的会话已准备过同回合或更晚任务；拒绝交叉派发：$($active.instanceId)"
    }

    $lines = [System.Collections.Generic.List[string]]::new()
    $lines.Add("# 第$($plan.round)回合｜$agentName 定向任务单")
    $lines.Add('')
    $lines.Add("- 任务单ID：$taskId")
    $lines.Add("- 上下文版本：$($version.epoch)")
    $lines.Add("- 专属会话ID：$($active.instanceId)")
    $lines.Add("- 会话使用方式：$sessionUseMode")
    $lines.Add("- 授权范围 SHA256：$scopeHash")
    $lines.Add("- 现役提示词 SHA256：$promptHash")
    $lines.Add("- 世界时钟：$($plan.worldClock)")
    $lines.Add("- 行动窗口：$($plan.windowStart) 至 $($plan.windowEndLimit)")
    $lines.Add("- 执行者／知情节点：$($participant.actor)／$($participant.knowledgeNode)")
    $lines.Add("- 可用资源与限制：$($participant.resourceLimit)")
    $lines.Add('')
    $lines.Add('## 会话时效规则')
    $lines.Add("- 本任务单的回合、世界时钟、已送达消息及有来源事实是本次行动的最新依据；若与会话中的旧状态冲突，以本任务单为准。")
    $lines.Add("- 允许保留本势力已经真实经历且未被后续裁决推翻的连续记忆；不得把旧条件预案当作已发生事实。")
    $lines.Add('- 若发现授权范围变化、无法判断新旧事实、曾接触越权信息或会话已不可用，停止决策并返回“需要重建会话”及原因。')
    $lines.Add('')
    $lines.Add('## 本节点可观察事实')
    foreach ($observation in $observations) { $lines.Add("- $($observation.fact)｜来源：$($observation.source)") }
    $lines.Add('')
    $lines.Add('## 已送达消息')
    if ($delivered.Count -eq 0) { $lines.Add('- 无') }
    foreach ($message in $delivered) {
        $lines.Add("- [$($message.messageId)] $($message.content)｜来自：$($message.senderAgent)/$($message.senderNode)｜渠道：$($message.channel)｜送达：$($message.deliveredWorldClock)｜回执：$($message.sourceReceiptId)")
    }
    $lines.Add('')
    $lines.Add('## 到期后台计划')
    if ($dueBackground.Count -eq 0) { $lines.Add('- 无') }
    foreach ($background in $dueBackground) {
        $lines.Add("- [$($background.planId)] $($background.objective)｜执行者：$($background.actor)｜来源回执：$($background.sourceReceiptId)｜资源限制：$($background.resourceLimit)｜检查时刻：$($background.nextReviewClock)")
    }
    $lines.Add('')
    $lines.Add("## 本轮需回答的问题`n`n$($participant.question)")
    $lines.Add('')
    $lines.Add('只按现役专属提示词和本任务单提交本方回执；内部意图、可观察行动、实际对白与外发消息分别填写。不得推断未送达消息或替玩家主角决定。')
    $packetText = ($lines -join "`n") + "`n"
    $packets.Add([pscustomobject]@{
        Name = ("{0}_{1}.md" -f $taskId, $agentName)
        Text = $packetText
        Agent = $agentName
        TaskId = $taskId
        SessionId = [string]$active.instanceId
        PromptSha256 = $promptHash
        ScopeSha256 = $scopeHash
        SessionUseMode = $sessionUseMode
    })
}
foreach ($background in @($backgroundLedger.plans | Where-Object { $_.status -eq 'active' })) {
    if ((ConvertTo-WorldMinute ([string]$background.nextReviewClock)) -le $endMinute -and -not $includedBackgroundIds.ContainsKey([string]$background.planId)) {
        throw "到期后台计划未纳入任何涉事方任务单：$($background.planId)"
    }
}

$OutputDir = Join-Path $PSScriptRoot ('待派发\第{0:D3}回合' -f [int]$plan.round)
if (-not (Test-Path -LiteralPath $OutputDir)) { New-Item -ItemType Directory -Path $OutputDir -Force | Out-Null }
foreach ($packet in $packets) {
    $target = Join-Path $OutputDir $packet.Name
    if (Test-Path -LiteralPath $target) {
        $existing = Get-Content -LiteralPath $target -Raw -Encoding UTF8
        if ($existing -ne $packet.Text) { throw "已有不同内容的任务单，拒绝覆盖：$target" }
    }
}
foreach ($packet in $packets) {
    $target = Join-Path $OutputDir $packet.Name
    if (-not (Test-Path -LiteralPath $target)) {
        [System.IO.File]::WriteAllText($target, $packet.Text, [System.Text.UTF8Encoding]::new($false))
    }
    Write-Output "任务单已生成：$target"
}

$preparedAtUtc = (Get-Date).ToUniversalTime().ToString('o')
foreach ($packet in $packets) {
    $session = @($registry.sessions | Where-Object { $_.instanceId -eq $packet.SessionId })
    if ($session.Count -ne 1) { throw "任务单对应会话未唯一登记：$($packet.SessionId)" }
    $history = @($session[0].assignmentHistory)
    $existing = @($history | Where-Object { [int]$_.round -eq [int]$plan.round -and [string]$_.taskId -eq $packet.TaskId })
    if ($existing.Count -eq 0) {
        $assignment = [pscustomobject]@{
            round = [int]$plan.round
            taskId = $packet.TaskId
            worldClock = [string]$plan.worldClock
            promptSha256 = $packet.PromptSha256
            scopeSha256 = $packet.ScopeSha256
            useMode = $packet.SessionUseMode
            preparedAtUtc = $preparedAtUtc
        }
        $session[0] | Add-Member -NotePropertyName assignmentHistory -NotePropertyValue (@($history) + @($assignment)) -Force
        $session[0] | Add-Member -NotePropertyName useCount -NotePropertyValue ([int]$session[0].useCount + 1) -Force
    }
    $session[0] | Add-Member -NotePropertyName lastPreparedRound -NotePropertyValue ([int]$plan.round) -Force
    $session[0] | Add-Member -NotePropertyName lastPreparedTaskId -NotePropertyValue $packet.TaskId -Force
    $session[0] | Add-Member -NotePropertyName lastPreparedWorldClock -NotePropertyValue ([string]$plan.worldClock) -Force
    $session[0] | Add-Member -NotePropertyName lastPreparedPromptSha256 -NotePropertyValue $packet.PromptSha256 -Force
}
[System.IO.File]::WriteAllText($RegistryPath, ($registry | ConvertTo-Json -Depth 16), [System.Text.UTF8Encoding]::new($false))
