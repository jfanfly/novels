param()

$ErrorActionPreference = 'Stop'
$runtimeRoot = $PSScriptRoot
$interactionDir = Join-Path $runtimeRoot '交互'
. (Join-Path $interactionDir '状态工具.ps1')
. (Join-Path $interactionDir '会话工具.ps1')
. (Join-Path $interactionDir '账本工具.ps1')
. (Join-Path $interactionDir '配置工具.ps1')
$errors = [System.Collections.Generic.List[string]]::new()

function Read-Json([string]$Relative) {
    $path = Join-Path $runtimeRoot $Relative
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { throw "缺少文件：$Relative" }
    return (Get-Content -LiteralPath $path -Raw -Encoding UTF8 | ConvertFrom-Json)
}
function Resolve-LocalFile([string]$Relative) {
    if ([string]::IsNullOrWhiteSpace($Relative) -or [IO.Path]::IsPathRooted($Relative)) { throw '引用必须是非空本局相对路径。' }
    $prefix = [IO.Path]::GetFullPath($runtimeRoot).TrimEnd([IO.Path]::DirectorySeparatorChar) + [IO.Path]::DirectorySeparatorChar
    $full = [IO.Path]::GetFullPath((Join-Path $runtimeRoot $Relative))
    if (-not $full.StartsWith($prefix, [StringComparison]::OrdinalIgnoreCase)) { throw "引用路径越界：$Relative" }
    return $full
}
$statePath = Join-Path $runtimeRoot '当前状态.json'
$currentState = Read-CurrentState -ProjectRoot $runtimeRoot
$currentStateHash = Get-Utf8Sha256 -Path $statePath
if (($currentState | ConvertTo-Json -Depth 20) -match 'TODO') { $errors.Add('ready 当前状态仍含 TODO。') }
if ([int]$currentState.currentRound -lt 0) { $errors.Add('currentRound 不得为负数。') }
$handoffText = Get-Content -LiteralPath (Join-Path $runtimeRoot '会话交接.md') -Raw -Encoding UTF8
$publicState = Get-Content -LiteralPath (Join-Path $runtimeRoot '世界状态.md') -Raw -Encoding UTF8
foreach ($text in @($handoffText,$publicState)) { if ($text -match '[\x00-\x08\x0B\x0C\x0E-\x1F]') { $errors.Add('生成文本含非法控制字符。') } }
$plan = Read-Json '交互\当前任务计划.json'
$scene = Get-VerifiedPlanScene $currentState $plan $runtimeRoot
if ($plan.status -notin @('awaiting_player','draft','sealed')) { $errors.Add('任务计划状态无效。') }
if ($plan.status -eq 'awaiting_player') {
    $expected = (Get-GeneratedAwaitingPlanJson -State $currentState | ConvertFrom-Json) | ConvertTo-Json -Depth 20 -Compress
    if (($plan | ConvertTo-Json -Depth 20 -Compress) -ne $expected) { $errors.Add('等待计划不是由当前状态生成。') }
}
$config = Get-AgentConfiguration -ProjectRoot $runtimeRoot
$agents = @($config.All)
if (@($config.Faction).Count -eq 0) { $errors.Add('至少配置一个实际常驻势力。') }
foreach ($agent in $agents) {
    if ($agent.type -eq 'protagonist') { $errors.Add('禁止配置代演玩家主角的 Agent。') }
    $effective = Get-EffectiveAgentScope $agent
    foreach ($privateName in @($agent.privateFiles) + @($effective.privateFiles)) {
        if ($privateName -eq '玩家个人') { $errors.Add("不得分配玩家个人记忆：$($agent.name)") }
        if ([string]$privateName -match '[\\/:*?"<>|]' -or [string]::IsNullOrWhiteSpace([string]$privateName)) { $errors.Add("私有文件名无效：$($agent.name)") }
    }

}
$contextVersion = Read-Json '交互\上下文版本.json'
$sessionRegistry = Read-Json '交互\会话登记.json'
if ([int]$sessionRegistry.schemaVersion -ne 2 -or [int]$sessionRegistry.epoch -ne [int]$contextVersion.epoch) { $errors.Add('会话登记格式或版本不一致。') }
$seenInstances = @{}
foreach ($session in @($sessionRegistry.sessions)) {
    if ([string]::IsNullOrWhiteSpace([string]$session.instanceId) -or $seenInstances.ContainsKey([string]$session.instanceId)) { $errors.Add('会话ID空白或重复。') }
    else { $seenInstances[[string]$session.instanceId] = $true }
    if ($session.state -notin @('active','retired') -or $session.contextMode -ne 'isolated') { $errors.Add("会话不是合法隔离状态：$($session.instanceId)") }
    if ($session.state -eq 'active') {
        $match = @($agents | Where-Object name -eq $session.agent)
        if ($match.Count -ne 1) { $errors.Add("active 会话主体不可派发：$($session.agent)") }
        elseif (-not (Test-ReusableAgentSession -Session $session -AgentName $session.agent -Epoch ([int]$contextVersion.epoch) -ScopeSha256 (Get-AgentScopeSha256 -AgentConfig $match[0]))) { $errors.Add("active 会话授权范围或版本过期：$($session.agent)") }
    }
}
foreach ($group in @($sessionRegistry.sessions | Where-Object state -eq 'active' | Group-Object agent)) { if ($group.Count -gt 1) { $errors.Add("同主体存在多个 active 会话：$($group.Name)") } }
$temporary = Read-Json '临时角色配置.json'
if ([int]$temporary.schemaVersion -ne 1 -or (($temporary.statusValues | Sort-Object) -join '|') -ne 'closed|open|paused') { $errors.Add('临时角色配置格式或生命周期声明无效。') }
$identities = @{}
foreach ($role in @($temporary.characters)) {
    if ($role.status -notin @('open','paused','closed') -or @($role.characterIds).Count -eq 0) { $errors.Add("临时角色缺少合法状态或身份：$($role.name)") }
    foreach ($id in @($role.characterIds)) {
        if ([string]::IsNullOrWhiteSpace([string]$id) -or $identities.ContainsKey([string]$id)) { $errors.Add("临时角色身份空白或重复：$id") }
        else { $identities[[string]$id] = [string]$role.name }
    }
    if ($role.status -in @('open','paused')) {
        foreach ($privateName in @($role.privateFiles)) { if (-not (Test-Path -LiteralPath (Resolve-LocalFile "私有记忆\$privateName.md"))) { $errors.Add("临时角色缺少私有记忆：$($role.name)") } }
    }
    if ($role.status -eq 'paused') {
        if ($null -eq $scene -or $role.continuationRef -ne $currentState.currentScene.continuationPath) { $errors.Add("暂停角色缺少现役续接引用：$($role.name)") }
        if (@($sessionRegistry.sessions | Where-Object { $_.agent -eq $role.name -and $_.state -eq 'active' }).Count -gt 0) { $errors.Add("暂停角色仍有 active 会话：$($role.name)") }
    }
}
foreach ($role in @($temporary.characters)) {
    foreach ($id in @($identities.Keys | Where-Object { $identities[$_] -ne $role.name })) { if ([string]$role.displayName -like "*$id*") { $errors.Add("显示名串入其他身份：$($role.name) / $id") } }
}
if ($null -ne $scene) {
    foreach ($entry in @($scene.participantContinuations)) {
        $roles = @($temporary.characters | Where-Object name -eq $entry.agent)
        if ($roles.Count -ne 1 -or $roles[0].status -ne $entry.lifecycleStatus) { $errors.Add("场景参与者生命周期不符：$($entry.agent)") }
    }
}
foreach ($entrySpec in @(@{Path='交互\消息账本.json';Collection='messages';Id='messageId';States=@('in_transit','delivered','cancelled')}, @{Path='交互\后台计划.json';Collection='plans';Id='planId';States=@('active','completed','cancelled')})) {
    $ledger = Read-InteractionJson (Join-Path $runtimeRoot $entrySpec.Path) $entrySpec.Collection
    $seenIds = @{}
    foreach ($item in @($ledger.($entrySpec.Collection))) {
        $id = [string]$item.($entrySpec.Id)
        if ([string]::IsNullOrWhiteSpace($id) -or $seenIds.ContainsKey($id) -or $item.status -notin $entrySpec.States) { $errors.Add("账本ID或状态无效：$($entrySpec.Path) / $id") }
        else { $seenIds[$id] = $true }
        if ($item.status -eq 'delivered' -and [string]::IsNullOrWhiteSpace([string]$item.deliveredWorldClock)) { $errors.Add("已送达消息缺少时刻：$id") }
        if ($entrySpec.Collection -eq 'plans' -and $item.status -eq 'active' -and [string]::IsNullOrWhiteSpace([string]$item.nextReviewClock)) { $errors.Add("活动后台计划缺少检查时刻：$id") }
    }
}
foreach ($card in @(Get-ChildItem -LiteralPath (Join-Path $runtimeRoot '私有记忆') -File -Filter '人物状态_*.md')) {
    $text = Get-Content -LiteralPath $card.FullName -Raw -Encoding UTF8
    $headings = @([regex]::Matches($text,'(?m)^##\s+([^\r\n]+)') | ForEach-Object { $_.Groups[1].Value.Trim() })
    if (($headings -join '|') -ne '近期目标|关系记忆|未解决的顾虑|表达习惯' -or $text.Length -gt 2200) { $errors.Add("人物状态卡字段或长度无效：$($card.Name)") }
}
$roundLedgerPath = Join-Path $interactionDir '回合记录.json'
$commitLogPath = Join-Path $interactionDir '提交记录.json'
$roundConfig = Read-Json '交互\回合记录.json'
$commitConfig = Read-Json '交互\提交记录.json'
if ([int]$roundConfig.protocolFromRound -ne 1 -or [int]$roundConfig.receiptArchiveRequiredFromRound -ne 1 -or [int]$commitConfig.requiredFromRound -ne 1) { $errors.Add('新局协议、原始回执和整体提交必须从第1回合生效。') }

. (Join-Path $interactionDir '协议证据工具.ps1')
. (Join-Path $interactionDir '回合文件工具.ps1')

# 回合协议痕迹：从协议生效回合到最新完成回合逐轮核验，不能只检查最后一轮。
if (Test-Path -LiteralPath $roundLedgerPath) {
    $roundLedger = Get-Content -LiteralPath $roundLedgerPath -Raw -Encoding UTF8 | ConvertFrom-Json
    if ([int]$roundLedger.schemaVersion -ne 1) { $errors.Add('回合记录 schemaVersion 必须为 1') }
    $completedRound = [int]$currentState.currentRound
    $protocolFromRound = [int]$roundLedger.protocolFromRound
    $receiptArchiveRequiredFromRound = [int]$roundLedger.receiptArchiveRequiredFromRound
    if ($receiptArchiveRequiredFromRound -lt $protocolFromRound) {
        $errors.Add('receiptArchiveRequiredFromRound 不得早于 protocolFromRound')
    }

    $seenTaskIds = @{}
    $seenReceiptIds = @{}
    $seenFeedbackIds = @{}
    for ($roundNumber = $protocolFromRound; $roundNumber -le $completedRound; $roundNumber++) {
        $roundEntries = @($roundLedger.rounds | Where-Object { [int]$_.round -eq $roundNumber })
        if ($roundEntries.Count -eq 0) {
            $errors.Add("第 $roundNumber 回合已完成，但回合记录没有协议登记")
            continue
        }
        if ($roundEntries.Count -gt 1) {
            $errors.Add("回合记录存在重复条目：第 $roundNumber 回合")
            continue
        }

        $roundEntry = $roundEntries[0]
        $roundMode = [string]$roundEntry.mode
        if ($roundMode -notin @('protocol', 'engine_direct_authorized')) {
            $errors.Add("第 $roundNumber 回合的 mode 无效：$roundMode")
            continue
        }
        if ($roundMode -eq 'engine_direct_authorized') {
            if ([string]::IsNullOrWhiteSpace([string]$roundEntry.note)) {
                $errors.Add("第 $roundNumber 回合以 engine_direct_authorized 记账，但未写明管理者授权说明")
            }
            continue
        }

        $taskIds = @($roundEntry.taskIds)
        $sessionIds = @($roundEntry.sessionIds)
        $receiptIds = @($roundEntry.receiptIds)
        $feedbackIds = @($roundEntry.feedbackIds)
        if ($taskIds.Count -eq 0) { $errors.Add("第 $roundNumber 回合未记录任务单ID") }
        if ($sessionIds.Count -eq 0) { $errors.Add("第 $roundNumber 回合未记录隔离会话ID") }
        if ($receiptIds.Count -eq 0) { $errors.Add("第 $roundNumber 回合未记录密封回执ID") }
        if ($feedbackIds.Count -eq 0) { $errors.Add("第 $roundNumber 回合未记录反馈ID") }
        if ($taskIds.Count -ne $sessionIds.Count -or $taskIds.Count -ne $receiptIds.Count -or $taskIds.Count -ne $feedbackIds.Count) {
            $errors.Add("第 $roundNumber 回合的任务单、会话、回执与反馈数量不一致")
        }
        if (@($sessionIds | Sort-Object -Unique).Count -ne $sessionIds.Count) { $errors.Add("第 $roundNumber 回合内重复使用同一会话ID") }

        foreach ($idSpec in @(
            @{ Name = '任务单'; Values = $taskIds; Seen = $seenTaskIds },
            @{ Name = '回执'; Values = $receiptIds; Seen = $seenReceiptIds },
            @{ Name = '反馈'; Values = $feedbackIds; Seen = $seenFeedbackIds }
        )) {
            foreach ($id in @($idSpec.Values)) {
                $idText = [string]$id
                if ([string]::IsNullOrWhiteSpace($idText)) { $errors.Add("第 $roundNumber 回合存在空白$($idSpec.Name)ID"); continue }
                if ($idSpec.Seen.ContainsKey($idText)) { $errors.Add("跨回合重复$($idSpec.Name)ID：$idText") }
                else { $idSpec.Seen[$idText] = $true }
            }
        }

        try { Assert-RoundEvidence $roundEntry $sessionRegistry $interactionDir $receiptArchiveRequiredFromRound }
        catch { $errors.Add("第 $roundNumber 回合协议痕迹不完整：$($_.Exception.Message)") }
    }
}

# 整体提交审计：从启用回合起，每个完成回合必须唯一登记且哈希连续。
$commitLog = Get-Content -LiteralPath $commitLogPath -Raw -Encoding UTF8 | ConvertFrom-Json
if ([int]$commitLog.schemaVersion -ne 1) { $errors.Add('提交记录 schemaVersion 必须为 1') }
$requiredCommitRound = [int]$commitLog.requiredFromRound
$maintenanceRepairs = if ($commitLog.PSObject.Properties.Name -contains 'repairs') { @($commitLog.repairs) } else { @() }
$previousTargetHash = $null
$latestRepairFileHashes = @{}
$latestRemovedFiles = @{}
for ($roundNumber = $requiredCommitRound; $roundNumber -le [int]$currentState.currentRound; $roundNumber++) {
    $roundCommits = @($commitLog.commits | Where-Object { [int]$_.round -eq $roundNumber })
    if ($roundCommits.Count -ne 1) { $errors.Add("第 $roundNumber 回合必须恰有一条整体提交记录"); continue }
    $entry = $roundCommits[0]
    if ([string]$entry.baseStateSha256 -notmatch '^[0-9A-Fa-f]{64}$' -or [string]$entry.targetStateSha256 -notmatch '^[0-9A-Fa-f]{64}$') { $errors.Add("第 $roundNumber 回合提交记录的状态哈希无效") }
    if ($previousTargetHash -and [string]$entry.baseStateSha256 -ne $previousTargetHash) { $errors.Add("第 $roundNumber 回合提交记录与上一回合哈希链断裂") }
    if (@($entry.stagedFiles).Count -eq 0) { $errors.Add("第 $roundNumber 回合提交记录没有暂存文件清单") }
    Merge-RoundFileHistory $entry $latestRepairFileHashes $latestRemovedFiles
    $effectiveTargetHash = [string]$entry.targetStateSha256
    foreach ($repair in @($maintenanceRepairs | Where-Object { [int]$_.round -eq $roundNumber } | Sort-Object repairedAtUtc)) {
        if ([string]$repair.baseStateSha256 -ne $effectiveTargetHash) { $errors.Add("第 $roundNumber 回合维护修复哈希链断裂：$($repair.repairId)") }
        if ([string]$repair.targetStateSha256 -notmatch '^[0-9A-Fa-f]{64}$') { $errors.Add("维护修复目标状态哈希无效：$($repair.repairId)") }
        if (@($repair.changedFiles).Count -eq 0) { $errors.Add("维护修复没有变更文件清单：$($repair.repairId)") }
        foreach ($changedFile in @($repair.changedFiles)) {
            $repairPathKey = [string]$changedFile.path
            $latestRepairFileHashes[$repairPathKey] = [string]$changedFile.sha256
            [void]$latestRemovedFiles.Remove($repairPathKey)
        }
        foreach ($removedFile in @($repair.removedFiles)) {
            $removedPathKey = [string]$removedFile
            [void]$latestRepairFileHashes.Remove($removedPathKey)
            $latestRemovedFiles[$removedPathKey] = [string]$repair.repairId
        }
        $effectiveTargetHash = [string]$repair.targetStateSha256
    }
    $previousTargetHash = $effectiveTargetHash
}
foreach ($repairPathKey in @($latestRepairFileHashes.Keys)) {
    $changedPath = Join-Path $runtimeRoot $repairPathKey
    if (-not (Test-Path -LiteralPath $changedPath)) {
        $errors.Add("最新登记文件缺失：$repairPathKey")
    } elseif ((Get-FileHash -LiteralPath $changedPath -Algorithm SHA256).Hash -ne [string]$latestRepairFileHashes[$repairPathKey]) {
        $errors.Add("最新登记文件哈希不符：$repairPathKey")
    }
}
foreach ($removedPathKey in @($latestRemovedFiles.Keys)) {
    if (Test-Path -LiteralPath (Join-Path $runtimeRoot $removedPathKey)) { $errors.Add("登记为已移除的文件仍存在：$removedPathKey") }
}
if ([int]$currentState.currentRound -ge $requiredCommitRound) {
    $latestCommit = @($commitLog.commits | Where-Object { [int]$_.round -eq [int]$currentState.currentRound })
    if ($latestCommit.Count -eq 1 -and $previousTargetHash -ne $currentStateHash) { $errors.Add('现役 当前状态.json 哈希与最后一条整体提交或维护修复记录不一致') }
}


$promptDir = Join-Path $runtimeRoot '重建提示词'
foreach ($prompt in @(Get-ChildItem -LiteralPath $promptDir -File -Filter '*.md')) {
    $text = Get-Content -LiteralPath $prompt.FullName -Raw -Encoding UTF8
    if ($text.Length -gt 18000) { $errors.Add("提示词超过18000字符：$($prompt.Name)") }
    $actor = @($agents | Where-Object name -eq $prompt.BaseName)
    if ($actor.Count -ne 1) { $errors.Add("发现配置外提示词：$($prompt.Name)"); continue }
    if ($actor[0].type -ne 'director' -and -not $text.StartsWith("你是「$($actor[0].name)」")) { $errors.Add("提示词首行身份不符：$($prompt.Name)") }
}
$baseParameters = @{
    WorldBookJson = Join-Path $runtimeRoot '世界书\斗罗大陆_RP世界书_1-3部高层设定_恋爱系统版.json'
    AgentConfig = Join-Path $runtimeRoot 'Agent配置.json'
    TemporaryAgentConfig = Join-Path $runtimeRoot '临时角色配置.json'
    PrivateDir = Join-Path $runtimeRoot '私有记忆'
    WorldState = Join-Path $runtimeRoot '世界状态.md'
    Handoff = Join-Path $runtimeRoot '会话交接.md'
    PromptDir = $promptDir
}
& (Join-Path $runtimeRoot '世界运行启动包\一致性检查.ps1') @baseParameters
if ($errors.Count -gt 0) { throw ("新局一致性检查失败：" + [Environment]::NewLine + ($errors -join [Environment]::NewLine)) }
Write-Output "新局一致性检查通过：$($agents.Count) 个可派发主体；状态、续接、身份、会话与提交审计一致。"

