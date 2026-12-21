# PowerShell 7。仅使用本包空白模板和合成数据，不加载已有周目，不调用 Agent。
$ErrorActionPreference = 'Stop'
$package = Split-Path -Parent $PSScriptRoot
$parent = [IO.Path]::GetTempPath()
$name = 'novels-test-' + [guid]::NewGuid().ToString('N')
$testRoot = Join-Path $parent $name
function Assert-Result($Condition, $Label) { if (!$Condition) { throw "断言失败：$Label" } }
function Assert-Rejected([scriptblock]$Run, $Expected) {
    try { & $Run | Out-Null }
    catch { if ($_.Exception.Message -notmatch $Expected) { throw }; return }
    throw "应拒绝：$Expected"
}
function Save-TestJson($Path,$Value) {
    ConvertTo-Json -InputObject $Value -Depth 22 | Set-Content -LiteralPath $Path -Encoding utf8NoBOM
}
function Read-TestJson($Path) { Get-Content -LiteralPath $Path -Raw | ConvertFrom-Json }
function New-TestFaction($Name) {
    [pscustomobject]@{
        name=$Name; displayName=$Name; type='faction'; multiOrg=$false; uids=@(0); activeUids=@()
        privateFiles=@($Name); promptPrivateFiles=@($Name); promptKnowledgeLevels=@('L0','L1')
    }
}
function Initialize-TestState {
    $npc = New-TestFaction NPC
    $npc.type='temporary'
    $npc | Add-Member characterIds @('charA')
    $npc | Add-Member status 'open'
    $config = Read-TestJson 临时角色配置.json
    $config.characters = @($npc)
    Save-TestJson 临时角色配置.json $config
    Save-TestJson Agent配置.json @((New-TestFaction TESTA),(New-TestFaction TESTB))
    foreach ($actor in 'TESTA','TESTB','NPC') { 'test' | Set-Content -LiteralPath "私有记忆\$actor.md" }
    (Get-Content 当前状态.json -Raw).Replace('TODO','TEST').Replace('pending','ready') | Set-Content 当前状态.json
    & .\交互\生成恢复摘要.ps1 -ResetAwaitingPlan | Out-Null
    & .\重建脚本.ps1 | Out-Null
    & .\一致性检查.ps1 | Out-Null
}
function Test-Scope {
    . .\交互\会话工具.ps1
    $config = Read-TestJson 临时角色配置.json
    $npc = $config.characters[0]
    $scope = Get-AgentScopeSha256 $npc
    $session = @{agent='NPC'; state='active'; epoch=1; contextMode='isolated'; scopeSha256=$scope}
    $original = Get-Content -Raw 重建提示词\NPC.md
    $npc.PSObject.Properties.Remove('activeUids')
    Save-TestJson 临时角色配置.json $config
    & .\重建脚本.ps1 | Out-Null
    & .\一致性检查.ps1 | Out-Null
    Assert-Result ($original -cne (Get-Content -Raw 重建提示词\NPC.md)) '缺省 UID 与空集应有不同视图'
    Assert-Result (!(Test-ReusableAgentSession $session NPC 1 (Get-AgentScopeSha256 $npc))) 'UID 变化'
    $npc | Add-Member activeUids @()
    $npc.characterIds=@('charB')
    Assert-Result (!(Test-ReusableAgentSession $session NPC 1 (Get-AgentScopeSha256 $npc))) '同名换人'
    $npc.characterIds=@('charA')
    $npc.promptKnowledgeLevels=@('L0')
    Assert-Result (!(Test-ReusableAgentSession $session NPC 1 (Get-AgentScopeSha256 $npc))) '知识层级收缩'
    $npc.promptKnowledgeLevels=@('L0','L1')
    Save-TestJson 临时角色配置.json $config
    'updated' | Add-Content 私有记忆\NPC.md
    & .\重建脚本.ps1 | Out-Null
    Assert-Result (Test-ReusableAgentSession $session NPC 1 (Get-AgentScopeSha256 $npc)) '普通更新仍可复用'
    Assert-Result (!(Test-ReusableAgentSession $session NPC 2 $scope)) '版本变化'
    Write-Output 'PASS 角色身份、有效授权、普通更新与版本'
}
function Set-TestArtifacts($Round) {
    $state = Read-TestJson 当前状态.json
    $state.currentRound=$Round
    $state.nextRound=$Round+1
    Save-TestJson 当前状态.json $state
    "## 第$($Round)回合" | Add-Content 剧情记录.md
    "## 第$($Round)回合裁决摘要" | Add-Content 导演记忆.md
    'test' | Set-Content ('世界快报\第{0:D3}回合_test.md' -f $Round)
    'test' | Set-Content ('小说正文\第{0:D3}章_test.md' -f $Round)
}
function Test-SealedPlan {
    $plan = Read-TestJson 交互\当前任务计划.json
    $plan.status='sealed'
    $plan.windowStart=$plan.worldClock
    $plan.windowEndLimit=$plan.worldClock
    $plan.protagonistAuthorization.status='not_involved'
    $plan.participants = @(foreach ($id in 'A','B') {
        [pscustomobject]@{
            agent="TEST$id"; taskId=(@{A='ABC';B='ABC1'})[$id]; actor='test'; knowledgeNode='L0-test'
            question='test'; resourceLimit='test'; observations=@(@{fact='test';source='test'})
            deliveredMessageIds=@(); backgroundPlanIds=@()
        }
    })
    Save-TestJson 交互\当前任务计划.json $plan
    . .\交互\会话工具.ps1
    $registry=Read-TestJson 交互\会话登记.json
    $registry.sessions=@(foreach ($a in (Read-TestJson Agent配置.json)) {
        [pscustomobject]@{
            agent=$a.name; instanceId="fixture-$($a.name)"; state='active'; epoch=1; contextMode='isolated'
            scopeSha256=Get-AgentScopeSha256 $a; useCount=0; assignmentHistory=@()
        }
    })
    Save-TestJson 交互\会话登记.json $registry
    $oldHash=(Get-FileHash 交互\会话登记.json).Hash
    $original = Get-Content 当前状态.json -Raw
    $original.Replace('09:00','09:01') | Set-Content 当前状态.json -NoNewline
    Assert-Rejected { & .\交互\生成本轮任务单.ps1 } '时钟与当前状态'
    $original | Set-Content 当前状态.json -NoNewline
    $plan.windowStart='世界日序 0，上午08:59'
    Save-TestJson 交互\当前任务计划.json $plan
    Assert-Rejected { & .\交互\生成本轮任务单.ps1 } '早于当前断点'
    $plan.windowStart=$plan.worldClock
    $plan.round=2
    Save-TestJson 交互\当前任务计划.json $plan
    Assert-Rejected { & .\交互\生成本轮任务单.ps1 } '回合或时钟'
    $plan.round=1
    $plan.sceneContinuationRef='交互\当前场景续接.json'
    Save-TestJson 交互\当前任务计划.json $plan
    Assert-Rejected { & .\交互\生成本轮任务单.ps1 } '场景引用'
    $plan.sceneContinuationRef=$null
    Save-TestJson 交互\当前任务计划.json $plan
    $agents = Get-Content Agent配置.json -Raw
    $changed = Read-TestJson Agent配置.json
    $changed[0].activeUids = @(0)
    Save-TestJson Agent配置.json $changed
    Assert-Rejected { & .\交互\生成本轮任务单.ps1 } '授权范围不匹配'
    $agents | Set-Content Agent配置.json -NoNewline
    $handoff=Get-Content 会话交接.md -Raw
    'stale' | Add-Content 会话交接.md
    Assert-Rejected { & .\交互\生成本轮任务单.ps1 } '自动摘要'
    $handoff | Set-Content 会话交接.md -NoNewline
    Assert-Result ((Get-FileHash 交互\会话登记.json).Hash -eq $oldHash) '失败不得计次'
    Assert-Result (@(Get-ChildItem 交互\待派发 -Recurse -File).Count -eq 0) '失败不得落任务单'
    & .\交互\生成本轮任务单.ps1 | Out-Null
    & .\交互\生成本轮任务单.ps1 | Out-Null
    Assert-Result (@((Read-TestJson 交互\会话登记.json).sessions | Where-Object useCount -eq 1).Count -eq 2) '重复生成仅计一次'
    Write-Output 'PASS 断点、摘要、回合、场景引用与计次'
}
function Test-Evidence {
    & .\交互\新建回合提交包.ps1 -Round 1 | Out-Null
    $stage='交互\待提交\第001回合'
    Push-Location $stage
    try {
        Test-SealedPlan
        Set-TestArtifacts 1
        '- 任务单ID：ABC','- 回执ID：RID' | Set-Content 交互\回执\第001回合\RID_TESTA.md
        '## 任务单ID','ABC1','## 回执ID','RID1' | Set-Content 交互\回执\第001回合\RID1_TESTB.md
        '- 反馈ID：FID／对应任务单ID：ABC（回执ID RID）' | Set-Content 交互\反馈\第001回合\FID_TESTA.md
        '- 反馈ID：FID1／对应任务单ID：ABC（回执ID RID）' | Set-Content 交互\反馈\第001回合\FID1_TESTB.md
        $rounds=Read-TestJson 交互\回合记录.json
        $rounds.rounds=@(@{
            round=1; mode='protocol'; sessionIds=@('fixture-TESTA','fixture-TESTB')
            taskIds=@('ABC','ABC1'); receiptIds=@('RID','RID1'); feedbackIds=@('FID','FID1')
        })
        Save-TestJson 交互\回合记录.json $rounds
    } finally { Pop-Location }
    Assert-Rejected { & .\交互\提交回合.ps1 -Round 1 -SkipVersionSnapshot } '反馈重复引用'
    '- 反馈ID：FID1／对应任务单ID：ABC1（回执ID RID1）' | Set-Content "$stage\交互\反馈\第001回合\FID1_TESTB.md"
    $receipt="$stage\交互\回执\第001回合\RID1_TESTB.md"
    '## 任务单ID','ABC','## 回执ID','RID1' | Set-Content $receipt
    Assert-Rejected { & .\交互\提交回合.ps1 -Round 1 -SkipVersionSnapshot } '回执与任务或主体不符'
    Assert-Result ((Read-TestJson 当前状态.json).currentRound -eq 0) '拒绝错配不得切换'
    '## 任务单ID','ABC1','## 回执ID','RID1' | Set-Content $receipt
    & .\交互\提交回合.ps1 -Round 1 -SkipVersionSnapshot | Out-Null
    Write-Output 'PASS 同前缀 ID、重复反馈、回执错配、两种原件格式'
}
function Test-Transition([int]$Round, [string]$Status) {
    & .\交互\新建回合提交包.ps1 -Round $Round | Out-Null
    Push-Location ('交互\待提交\第{0:D3}回合' -f $Round)
    try {
        Set-TestArtifacts $Round
        $config=Read-TestJson 临时角色配置.json
        $config.characters[0].status=$Status
        $state=Read-TestJson 当前状态.json
        $ref='交互\当前场景续接.json'
        if ($Status -eq 'paused') {
            $config.characters[0] | Add-Member continuationRef $ref
            Save-TestJson $ref @{
                schemaVersion=1; sceneId='S2'; status='paused'; worldClock=$state.worldClock.display
                location=$state.location; participantContinuations=@(@{agent='NPC';lifecycleStatus='paused'})
            }
            $state | Add-Member currentScene @{sceneId='S2';status='paused';continuationPath=$ref;continuationSha256=(Get-FileHash $ref).Hash}
        } else {
            $config.characters[0].PSObject.Properties.Remove('continuationRef')
            $state.PSObject.Properties.Remove('currentScene')
        }
        Save-TestJson 临时角色配置.json $config
        Save-TestJson 当前状态.json $state
        $rounds=Read-TestJson 交互\回合记录.json
        $rounds.rounds+=@(@{round=$Round;mode='engine_direct_authorized';note='synthetic test only'})
        Save-TestJson 交互\回合记录.json $rounds
    } finally { Pop-Location }
    $prompt='重建提示词\NPC.md'
    $archive='重建提示词\_临时角色归档\NPC.md'
    if ($Status -ne 'open') {
        $hash=(Get-FileHash $prompt).Hash
        $stateHash=(Get-FileHash 当前状态.json).Hash
        $logHash=(Get-FileHash 交互\提交记录.json).Hash
        $oldArchive=if (Test-Path $archive) { (Get-FileHash $archive).Hash }
        # 仅在临时夹具给写回后的检查注入一次失败。候选副本路径不同。
        $check=Get-Content 一致性检查.ps1 -Raw
        try {
            ('if ($PSScriptRoot -eq $env:NOVELS_TEST_ROOT) { throw "test-rollback" }') | Add-Content 一致性检查.ps1
            Assert-Rejected { & .\交互\提交回合.ps1 -Round $Round -SkipVersionSnapshot } 'test-rollback'
        } finally { $check | Set-Content 一致性检查.ps1 -NoNewline }
        Assert-Result ((Get-FileHash $prompt).Hash -eq $hash) '恢复原提示词'
        Assert-Result ((Get-FileHash 当前状态.json).Hash -eq $stateHash) '恢复原状态'
        Assert-Result ((Get-FileHash 交互\提交记录.json).Hash -eq $logHash) '恢复提交记录'
        if ($oldArchive) { Assert-Result ((Get-FileHash $archive).Hash -eq $oldArchive) '恢复旧归档' }
        else { Assert-Result (!(Test-Path $archive)) '撤销新归档' }
    }
    & .\交互\提交回合.ps1 -Round $Round -SkipVersionSnapshot | Out-Null
    $entry=(Read-TestJson 交互\提交记录.json).commits[-1]
    if ($Status -eq 'open') {
        Assert-Result ((Test-Path $prompt) -and !$entry.removedFiles.Count) '重开并恢复登记'
    } else {
        Assert-Result (!(Test-Path $prompt) -and (Get-FileHash $archive).Hash -eq $hash -and $entry.removedFiles -contains $prompt) '移除和归档'
    }
    & .\一致性检查.ps1 | Out-Null
    Write-Output "PASS $Status 提交及历史回放"
}

& (Join-Path $package '初始化新周目.ps1') -Destination $testRoot | Out-Null
Push-Location -LiteralPath $testRoot
$oldRoot=$env:NOVELS_TEST_ROOT
try {
    $env:NOVELS_TEST_ROOT=$testRoot
    Initialize-TestState
    Test-Scope
    Test-Evidence
    Test-Transition 2 paused
    Test-Transition 3 open
    Test-Transition 4 closed
    Write-Output 'PASS 归档后故障回滚与重试'
} finally {
    $env:NOVELS_TEST_ROOT=$oldRoot
    Pop-Location
    $actual=(Resolve-Path -LiteralPath $testRoot).ProviderPath
    if ((Split-Path -Parent $actual) -eq $parent.TrimEnd('\') -and (Split-Path -Leaf $actual) -eq $name -and
        !(Get-ChildItem -LiteralPath $actual -Recurse -Force -Attributes ReparsePoint)) {
        Remove-Item -LiteralPath $actual -Recurse -Force
    }
}

