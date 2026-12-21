$ErrorActionPreference = 'Stop'

function Get-Utf8Sha256 {
    param([Parameter(Mandatory=$true)][string]$Path)
    return (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash
}

function Read-CurrentState {
    param([Parameter(Mandatory=$true)][string]$ProjectRoot)
    $path = Join-Path $ProjectRoot '当前状态.json'
    if (-not (Test-Path -LiteralPath $path)) { throw "缺少当前状态：$path" }
    $state = Get-Content -LiteralPath $path -Raw -Encoding UTF8 | ConvertFrom-Json
    if ([string]$state.initializationStatus -ne 'ready') { throw '新局尚未配置完成；请按 README 填写 TODO 并将 initializationStatus 设为 ready。' }
    if ([int]$state.schemaVersion -ne 1) { throw '当前状态 schemaVersion 必须为 1。' }
    if ([int]$state.nextRound -ne ([int]$state.currentRound + 1)) { throw '当前状态 nextRound 必须等于 currentRound + 1。' }
    if ([string]::IsNullOrWhiteSpace([string]$state.worldClock.display)) { throw '当前状态缺少世界时钟。' }
    if ([string]::IsNullOrWhiteSpace([string]$state.location)) { throw '当前状态缺少地点。' }
    $clock = $state.worldClock
    $parts = [regex]::Match([string]$clock.time,'^([01]?\d|2[0-3]):[0-5]\d$')
    if (!$parts.Success -or [string]$clock.worldDay -notmatch '^\d+$' -or
        $clock.period -notin @('上午','下午') -or
        ($clock.period -eq '上午') -ne ([int]$parts.Groups[1].Value -lt 12) -or
        ($clock.display -replace ' ','') -cne "世界日序$($clock.worldDay)，$($clock.period)$($clock.time)") {
        throw '当前状态世界时钟与数值字段不一致。'
    }
    return $state
}

function Get-GeneratedHandoffText {
    param(
        [Parameter(Mandatory=$true)]$State,
        [Parameter(Mandatory=$true)][string]$StateSha256
    )
    $participants = (@($State.participants) -join '、')
    $silent = (@($State.silentFactions) -join '、')
    $completed = (@($State.completedSummary) -join '；')
    $lines = [System.Collections.Generic.List[string]]::new()
    $lines.Add('# 玩家主角版会话交接')
    $lines.Add('')
    $lines.Add('> 本文件由 `当前状态.json` 自动生成；不得手工修改动态字段。')
    $lines.Add("> 状态源 SHA256：$StateSha256")
    $lines.Add("> 更新时间：第 $($State.currentRound) 回合结算完成，第 $($State.nextRound) 回合入口。")
    $lines.Add('')
    $lines.Add('## 当前断点')
    $lines.Add('')
    $lines.Add("- 当前时间：第 $($State.currentRound) 回合已完成，第 $($State.nextRound) 回合等待玩家行动。")
    $lines.Add("- 世界时钟：$($State.worldClock.display)。")
    $lines.Add("- 当前地点：$($State.location)。")
    if ($State.PSObject.Properties.Name -contains 'currentScene') {
        $lines.Add("- 当前场景续接：``$($State.currentScene.continuationPath)``（场景 $($State.currentScene.sceneId)，状态 $($State.currentScene.status)，SHA256 $($State.currentScene.continuationSha256)）。")
    }
    $lines.Add("- 当前阶段：$($State.stage)")
    $lines.Add(('- 玩家主角：{0}，{1}，{2}；公开登记武魂“{3}”，{4}，{5}；精神力约 {6}，伴生界灵正式名“{7}”。' -f $State.protagonist.name, $State.protagonist.gender, $State.protagonist.ageLabel, $State.protagonist.publicMartialSoul, $State.protagonist.publicRankText, $State.protagonist.firstSoulRing, $State.protagonist.spiritualPowerApprox, $State.protagonist.companionFormalName))
    $lines.Add("- 涉事方：本回合涉事为$participants；$silent 静默。")
    $lines.Add("- 本回合已完成：$completed。")
    $lines.Add("- 停止原因：$($State.pauseReason)")
    $lines.Add("- 下一入口：**$($State.nextEntry.label)**（$($State.nextEntry.targetClock)）——$($State.nextEntry.description)")
    if ($State.PSObject.Properties.Name -contains 'nextMilestone') {
        $lines.Add("- 后续检查点：**$($State.nextMilestone.label)**（$($State.nextMilestone.targetClock)）——$($State.nextMilestone.description)")
    }
    $lines.Add("- 长期授权：$($State.longTermAuthorization)")
    $lines.Add("- 输出偏好：$($State.outputPreference)")
    $lines.Add("- 协议状态：$($State.protocolStatus)")
    $lines.Add('')
    $lines.Add('## 权威读取顺序')
    $lines.Add('')
    $lines.Add('1. `当前状态.json`——当前回合、世界时钟、角色数值、停止原因与下一入口的唯一机器权威。')
    $lines.Add('2. `设定索引.md`')
    $lines.Add('3. `运行配置.md`')
    $lines.Add('4. `世界运行启动包\运行规则.md`')
    $lines.Add('5. `Agent配置.json`')
    $lines.Add('6. `世界状态.md`')
    $lines.Add('7. `角色设定\玩家角色卡.md`')
    $lines.Add('8. `导演记忆.md`')
    $lines.Add('9. `导演层\世界隐藏设定.md`')
    $lines.Add('10. `剧情记录.md`')
    $lines.Add('11. `私有记忆\` 下由 Agent 配置指定的导演侧权威全档')
    $lines.Add('12. `序章\开局规划.md`')
    $lines.Add('13. `小说写作规范.md`')
    $lines.Add('14. `Agent交互协议.md` 与 `交互\` 下的版本、会话、消息、后台计划、提交记录和当前任务计划')
    $lines.Add('15. `Agent交互细则总表.md`——跨文件索引，效力以出处文件为准')
    $lines.Add('')
    $lines.Add('## 恢复铁律')
    $lines.Add('')
    $lines.Add('- 玩家主角只由玩家扮演。')
    $lines.Add('- 恢复后先核对 `当前状态.json` 的哈希，重建提示词并通过一致性检查。')
    $lines.Add("- 后续涉事势力优先沿用同一势力、同一上下文版本与同一授权范围的 ``active`` 隔离会话；无合格会话或触发强制重建条件时才新建并登记。第$($State.nextRound)回合任务计划为 ``awaiting_player``，未收到玩家明确行动前不生成任务单。")
    $lines.Add('- 消息只有账本记为已送达并匹配接收节点才可进入任务单；静默势力的后台计划只在检查时刻到达窗口后唤醒。')
    $lines.Add('- 只展示玩家主角可感知场景，不泄露导演层或势力私有知识。')
    $lines.Add('- 已完成事实不得重演；未收到新的玩家行动前不得替玩家主角命名、回答、动用能力、披露秘密或作出承诺。')
    return (($lines -join "`n") + "`n")
}

function Get-GeneratedPublicStateText {
    param(
        [Parameter(Mandatory=$true)]$State,
        [Parameter(Mandatory=$true)][string]$StateSha256
    )
    $lines = [System.Collections.Generic.List[string]]::new()
    $lines.Add('# 玩家主角版世界状态（全势力公共广播）')
    $lines.Add('')
    $lines.Add('> 本文件由 `当前状态.json` 自动生成，只收录全域公共事实与运行元数据。')
    $lines.Add("> 状态源 SHA256：$StateSha256")
    $lines.Add('> 回合号与世界时钟不赋予任何角色对某人的行踪或私事的认知。受限业务、本人经历、未公开能力和导演真相分别存入有权限的私有记忆、玩家主角个人记忆和导演记忆。')
    $lines.Add('')
    $lines.Add('## 公共运行快照')
    $lines.Add('')
    $lines.Add(("- 时间线：$($State.timeline)。"))
    $lines.Add("- 时间刻度：第 $($State.currentRound) 回合已完成；第 $($State.nextRound) 回合等待玩家行动。")
    $lines.Add("- 世界时钟：$($State.worldClock.display)。")
    $lines.Add('- 时间模式：场景模式；上述时钟不等于任何势力已知晓特定场景。')
    $lines.Add('- 运行模式：玩家主角、软原著、开放关系、信息来源制、自适应时间。')
    $lines.Add('')
    $lines.Add('## 全域可传播事实')
    $lines.Add('')
    foreach ($fact in @($State.publicFacts)) { $lines.Add("- $fact") }
    return (($lines -join "`n") + "`n")
}

function Get-GeneratedAwaitingPlanJson {
    param([Parameter(Mandatory=$true)]$State)
    $milestoneSuffix = if ($State.PSObject.Properties.Name -contains 'nextMilestone') {
        "；后续检查点为$($State.nextMilestone.label)（日序$($State.nextMilestone.targetWorldDay)），当前场景收尾前不得跳转"
    } else { '' }
    $plan = [ordered]@{
        schemaVersion = 1
        round = [int]$State.nextRound
        status = 'awaiting_player'
        worldClock = [string]$State.worldClock.display
        windowStart = $null
        windowEndLimit = $null
        pauseReason = "第$($State.currentRound)回合已完成。$($State.nextEntry.label)（$($State.nextEntry.targetClock)）等待玩家决定；$($State.pauseReason)$milestoneSuffix"
        sceneContinuationRef = if ($State.PSObject.Properties.Name -contains 'currentScene') { [string]$State.currentScene.continuationPath } else { $null }
        sceneContinuationSha256 = if ($State.PSObject.Properties.Name -contains 'currentScene') { [string]$State.currentScene.continuationSha256 } else { $null }
        protagonistAuthorization = [ordered]@{
            status = 'not_applicable'
            verbatimInput = ''
            authorizedActions = @()
            unresolvedChoices = @()
            prohibitedInferences = @()
        }
        participants = @()
    }
    return (($plan | ConvertTo-Json -Depth 8) + "`n")
}

function Assert-StateProjections {
    param($State, [string]$ProjectRoot, [string]$Handoff, [string]$WorldState)
    $digest = Get-Utf8Sha256 (Join-Path $ProjectRoot '当前状态.json')
    $expected = @(
        (Get-GeneratedHandoffText $State $digest)
        (Get-GeneratedPublicStateText $State $digest)
    )
    $paths = @($Handoff,$WorldState)
    for ($i=0; $i -lt 2; $i++) {
        $text = Get-Content -LiteralPath $paths[$i] -Raw -Encoding UTF8
        if (($text -replace "`r`n","`n").TrimEnd("`r","`n") -cne ($expected[$i] -replace "`r`n","`n").TrimEnd("`r","`n")) {
            throw "自动摘要与当前状态不一致，请重新生成：$($paths[$i])"
        }
    }
}

# 生成器和检查器都从同一断点核对计划，绝不从 Markdown 反推时钟。
function Get-VerifiedPlanScene {
    param($State, $Plan, [string]$ProjectRoot)
    if ([int]$Plan.schemaVersion -ne 1 -or [int]$Plan.round -ne [int]$State.nextRound -or
        [string]$Plan.worldClock -cne [string]$State.worldClock.display) { throw '任务计划回合或时钟与当前状态不一致。' }
    $ref = $State.currentScene
    if ([string]$Plan.sceneContinuationRef -ne [string]$ref.continuationPath -or
        [string]$Plan.sceneContinuationSha256 -ne [string]$ref.continuationSha256) { throw '任务计划场景引用或哈希与当前状态不一致。' }
    if ($null -eq $ref) {
        if ($State.PSObject.Properties.Name -contains 'currentScene') { throw '无续接时应省略 currentScene。' }
        return
    }
    if ($ref.continuationPath -ne '交互\当前场景续接.json' -or [string]::IsNullOrWhiteSpace($ref.sceneId)) { throw '当前场景续接引用无效。' }
    $path = Join-Path $ProjectRoot $ref.continuationPath
    if ((Get-Utf8Sha256 $path) -ne $ref.continuationSha256) { throw '当前场景续接哈希不一致。' }
    $scene = Get-Content -LiteralPath $path -Raw -Encoding UTF8 | ConvertFrom-Json
    if ([int]$scene.schemaVersion -ne 1 -or $scene.sceneId -ne $ref.sceneId -or $scene.status -ne $ref.status -or
        $scene.worldClock -ne $State.worldClock.display -or $scene.location -ne $State.location) { throw '当前场景续接与断点不一致。' }
    if (($scene.PSObject.Properties.Name -contains 'roundCompleted' -and $scene.roundCompleted -ne $State.currentRound) -or
        ($scene.PSObject.Properties.Name -contains 'nextRound' -and $scene.nextRound -ne $State.nextRound)) {
        throw '场景续接回合与断点不一致。'
    }
    return $scene
}
