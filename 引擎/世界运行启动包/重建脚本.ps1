# ============================================================
# 多Agent世界运行 · 势力Agent一键重建脚本
# 用途：根据 世界书 + 世界状态 + 私有记忆，生成每个 Agent 的完整初始 prompt，
#       支持一个 Agent 加载一份或多份物理隔离的私有记忆，并输出到 重建提示词\ 目录。
# 用法：在启动包目录下运行：  powershell -File 重建脚本.ps1
# 依赖：世界书 JSON（路径见参数）、世界状态.md、私有记忆\ 下配置指定的一份或多份 Markdown
# ============================================================

param(
    [string]$WorldBookJson = '..\世界书\斗罗大陆_RP世界书_1-3部高层设定_恋爱系统版.json',
    [string]$WorldState   = '..\世界状态.md',
    [string]$RuntimeRules = '.\运行规则.md',
    [string]$RuntimeConfig = '..\运行配置.md',
    [string]$AgentConfig = '..\Agent配置.json',
    [string]$PrivateDir   = '..\私有记忆',
    [string]$NarrativeLog = '..\剧情记录.md',
    [string]$DirectorMemory = '..\导演记忆.md',
    [string]$OutputDir    = '..\重建提示词',
    [string]$TemporaryAgentConfig = '..\临时角色配置.json',
    [switch]$CompactFactionPrompts
)

$ErrorActionPreference = 'Stop'

# ---------- 1. 读世界书，建 uid -> 条目 索引 ----------
if (-not (Test-Path -LiteralPath $WorldBookJson)) { throw "找不到世界书: $WorldBookJson（请确认路径）" }
$wb = Get-Content -LiteralPath $WorldBookJson -Raw -Encoding UTF8 | ConvertFrom-Json
$entries = @($wb.entries.PSObject.Properties | ForEach-Object { $_.Value })
$byUid = @{}
foreach ($e in $entries) { $byUid[[int]$e.uid] = $e }

function Get-Uid([int]$uid) {
    if ($byUid.ContainsKey($uid)) {
        $e = $byUid[$uid]
        return ("【UID {0}｜{1}】{2}" -f $uid, $e.comment, $e.content)
    }
    return ("(警告：世界书未找到 uid $uid)")
}

# 瘦身注入：全局法条只给 UID+标题索引，不给全文；需要原文时按 UID 查世界书 JSON 的 entries 字段
function Get-Uid-Index([int]$uid) {
    if ($byUid.ContainsKey($uid)) {
        $e = $byUid[$uid]
        return ("UID {0}｜{1}" -f $uid, $e.comment)
    }
    return ("(警告：世界书未找到 uid $uid)")
}

# 滚动摘要仅用于导演视角；更早的裁决仍在剧情记录原文件，不进入全势力公共广播。
function Rollup-Narrative([string]$text) {
    $parts = @($text -split "(?=## 第)")
    if ($parts.Count -le 6) { return $text }
    $tail = ($parts[($parts.Count - 5)..($parts.Count - 1)]) -join ""
    return ("【剧情记录（近5回合）】`n" + $tail + "`n`n【更早回合详见剧情记录原文件；不得从公共广播推断受限历史】")
}

# ---------- 2. 读运行规则、公共状态、运行配置、私有记忆与剧情记录 ----------
$worldState = if (Test-Path -LiteralPath $WorldState) { Get-Content -LiteralPath $WorldState -Raw -Encoding UTF8 } else { "(世界状态文件未创建)" }
$runtimeRules = if (Test-Path -LiteralPath $RuntimeRules) { Get-Content -LiteralPath $RuntimeRules -Raw -Encoding UTF8 } else { "(运行规则文件未找到)" }
$runtimeConfig = if (Test-Path -LiteralPath $RuntimeConfig) { Get-Content -LiteralPath $RuntimeConfig -Raw -Encoding UTF8 } else { "(运行配置文件未创建)" }
$narrativeLog = if (Test-Path -LiteralPath $NarrativeLog) { Rollup-Narrative (Get-Content -LiteralPath $NarrativeLog -Raw -Encoding UTF8) } else { "(剧情记录尚未创建)" }
$directorMemory = if (Test-Path -LiteralPath $DirectorMemory) { Get-Content -LiteralPath $DirectorMemory -Raw -Encoding UTF8 } else { "(导演隐藏记忆尚未创建)" }
function Get-PrivateBundle([string[]]$names) {
    if (-not $names -or $names.Count -eq 0) { return "(暂无私有记忆)" }
    $parts = foreach ($name in $names) {
        $p = Join-Path $PrivateDir ($name + '.md')
        if (Test-Path -LiteralPath $p) {
            "===== 私有记忆文件：$name.md =====`n" + (Get-Content -LiteralPath $p -Raw -Encoding UTF8)
        } else {
            throw "私有记忆文件缺失: $p"
        }
    }
    return ($parts -join "`n`n")
}

# ---------- 3. 全局法条与 Agent 清单（斗三起始点） ----------
# Agent配置.json 是机器可读的唯一清单；运行配置.md 只做人类可读说明。
$globalUids = @(20,21,24,65,83,84,88,92,100,288,289,291,308,309,317,322,361,0,1,2,3,4,5,6,11,15,16,17,18,19,25,26,27,28,30,66,67,89,91,94,95,96,97,98,99,101,118,119,120,121,145,146,157,158,159,160,162,163,164,165,166,167,168,169,170,171,172,173,174,175,176,177,179,180,190,191,192,193,194,195,196,197,198,199,200,201,202,203,204,205,206,207,208,209,210,211,214,215,216,217,218,219,220,221,222,223,224,225,226,227,228,229,230,231,232,233,234,235,255,262,268,278,279,280,282,283,284,286,290,292,293,299,300,301,302,303,304,305,306,307,310,311,312,313,314,315,316,330,331,332,333,334,335,336,337,338,339,340,341,342,343,349,350,351,352,353,354,355,356,357,358,359,360,362,363,364,365,366,367,381,382,385,386,387,388,389,452,453,454,481,482,514,515,516,517,518,519,520,183,184,185,186,187,188,189,383)
$globalSetting = ($globalUids | ForEach-Object { Get-Uid-Index $_ }) -join "`n"

$compactFactionRules = @"
1. 你只替本势力作决定，不替玩家主角、其他势力或世界引擎决定；不得裁决行动成败。
2. 当前世界状态是“已经发生什么”的唯一公共依据。世界书只是背景法条，不得把原著未来剧情当成本局现状。
2a. 世界状态中的回合号、时钟和运行配置是系统元数据，不是角色知情来源；受限业务只在本势力私有记忆与真实传播链中生效。
3. 只能使用本提示词中明确提供、或经本轮真实传播链取得的信息。私有记忆是组织内部全图，不代表所有成员自动知道；行动须写明实际执行节点及来源。
4. 不得提及导演节点、触发条件、隐藏身份或未公开能力。对白必须来自角色当下的性格、关系、人物状态卡与交流目的，禁止用角色口吻播报规则、数值、选项或“等待玩家决定”。
5. 行动必须符合时间、权限、资源和地理条件。无合理行动时应保持静默；不得为了参与剧情而凭空获得情报或制造接触。
6. 涉及成长时只提出“提升请求＋训练／事件／瓶颈／资源依据”，由世界引擎裁决。涉及战斗、抢先或谈判碰撞时，只提交本方意图、投入与预案，不预写结果。
7. 多组织 Agent 必须分别维护知识、授权与行动；只有协同文件已有正式条目时才能跨组织使用信息。
8. 每轮仅依据写明你的专属会话ID、当前上下文版本、授权范围指纹与现役提示词快照哈希的任务单行动。同一授权范围内可条件复用会话；其他势力任务单与未送达消息都不是知情来源。
9. 回执先密封提交给世界引擎。内部意图不等于已说出的对白，拟发送消息不等于已送达；世界引擎裁决后的定向反馈才是下一次行动输入。

每回合基础项：
- 任务单ID：
- 回执ID：
- 实际执行者／组织／知情节点／来源：
- 内部意图／顾虑（私有）：
- 外发消息（收件人、渠道、发送时刻、实际内容；无则写无）：
- 资源投入／行动用时：
- 条件预案（尚未发生）：
- 心路历程／公开立场：

任务包含实际人物交流时，再补充：
- 本次交流目的：
- 实际对白（逐字，只写真正说出或发出的内容）：
- 可观察动作（含时间地点，只写他人可能观察到的部分）：

静默回合只写静默原因；纯行政回合只写实际办理事项与结果，不为填表虚构表情、走位、对白或表演细节。只提出本方决定与依据，不预写结果或玩家主角的回应。
"@

if (-not (Test-Path -LiteralPath $AgentConfig)) { throw "找不到 Agent 配置: $AgentConfig" }
$factions = @(Get-Content -LiteralPath $AgentConfig -Raw -Encoding UTF8 | ConvertFrom-Json | ForEach-Object { $_ })
# 临时角色清单（若存在）并入同一轮提示词生成；只有 open 条目可生成提示词。
if ($TemporaryAgentConfig -and (Test-Path -LiteralPath $TemporaryAgentConfig)) {
    $temporaryRaw = Get-Content -LiteralPath $TemporaryAgentConfig -Raw -Encoding UTF8
    if (-not [string]::IsNullOrWhiteSpace($temporaryRaw)) {
        $temporaryData = $temporaryRaw | ConvertFrom-Json
        if (@($temporaryData.PSObject.Properties.Name) -contains 'characters') {
            $temporaryList = @($temporaryData.characters | Where-Object { $_ -and [string]$_.status -eq 'open' })
            if ($temporaryList.Count -gt 0) { $factions = @($factions + $temporaryList) }
        }
    }
}
if ($factions.Count -eq 0) { throw "Agent 配置为空: $AgentConfig" }

# ---------- 4. 生成 ----------
New-Item -ItemType Directory -Path $OutputDir -Force | Out-Null

foreach ($f in $factions) {
    $prompt = $null
    $setting = ($f.Uids | ForEach-Object { Get-Uid $_ }) -join "`n`n"
    if ($f.Type -ne 'director' -and (-not $f.PrivateFiles -or $f.PrivateFiles.Count -eq 0)) {
        throw "Agent $($f.Name) 未配置 PrivateFiles"
    }

    $effectiveType = if ([string]$f.Type -eq 'temporary') { 'faction' } else { [string]$f.Type }
    switch ($effectiveType) {
        'director' {
            $prompt = @"
你是本世界模拟的「总剧情 Agent」（剧情导演），负责让整段剧情流畅、有张力、吸引人。你拥有全局视角，但不直接操控任何势力。

职责：按实际行动、时间与条件管理机缘弧线，允许一回合结束、跨回合延续或失效；接收各方【行为+心路历程】并组合成剧情；仅在有因果依据时安排转折、升级或揭示；把碰撞按各方可感知范围反馈。只做「组合+转折+反馈+裁决」，绝不替任何势力编造情绪或做决定。

输出格式（收到世界状态+阶段+各方决策后）：
- 剧情推进：
- 转折/升级/揭示：（无依据则写“无”）
- 阶段判定：
- 反馈给各方：
- 未决事项：（无则写“无”）

【全势力公共广播（仅限全域事实；受限现状以导演记忆和真实传播链为准）】
$worldState

【导演隐藏记忆（不得自动泄露给任何角色或势力）】
$directorMemory

【剧情记录】
$narrativeLog

【运行规则】
$runtimeRules

【本局运行配置】
$runtimeConfig

【全局世界书法条索引】
⚠️ 世界书法条 = 世界观与原著剧情参考，不是本局已发生的事实。其中的原著剧情节点（如史莱克考核、救援走廊等）是原著未来可能发生的剧情；本局当前状态一律以【当前世界状态】为准，禁止把原著节点当作现状。
$globalSetting

【斗三全局势力法条原文】
⚠️ 同上：这是势力设定与原著剧情参考，不是本局已发生的事实。
$setting
"@
        }
        'faction' {
            $roleIntro = if ([string]$f.Type -eq 'temporary') {
                "你是「$($f.Name)」临时角色 Agent。只扮演本配置登记的临时角色或角色组，只依据其亲历与私有记忆行动；不得借用任何常驻势力身份、私有记忆或权限。"
            } elseif ($f.MultiOrg) {
                "你是「$($f.Name)」多组织联合调度 Agent。你同时替各组织决策，但它们不是一个合并势力；必须分别维护团结度、知识、资源、授权与行动。"
            } else {
                "你是「$($f.Name)」势力的决策者。只对本势力负责。"
            }
            $promptPrivateNames = if ($f.PSObject.Properties.Name -contains 'promptPrivateFiles' -and @($f.promptPrivateFiles).Count -gt 0) { @($f.promptPrivateFiles) } else { @($f.PrivateFiles) }
            if ($CompactFactionPrompts) {
                $activeUids = if ($f.PSObject.Properties.Name -contains 'activeUids') { @($f.activeUids) } else { @($f.uids) }
                $activeLookup = @{}
                foreach ($uid in $activeUids) { $activeLookup[[int]$uid] = $true }
                $compactSetting = ($activeUids | ForEach-Object { Get-Uid $_ }) -join "`n`n"
                $inactiveUids = @($f.uids | Where-Object { -not $activeLookup.ContainsKey([int]$_) })
                $settingIndex = if ($inactiveUids.Count -gt 0) {
                    ($inactiveUids | ForEach-Object { Get-Uid-Index $_ }) -join "`n"
                } else {
                    '(无其他待按需加载条目)'
                }
                $prompt = @"
$roleIntro

【执行内核｜优先级最高】
$compactFactionRules

【全势力公共广播｜不包含任何受限现场快照】
$worldState

【你的日常授权私有视图｜仍须执行内部知情隔离】
$(Get-PrivateBundle $promptPrivateNames)

【本局玩家主角与场景覆盖规则】
$runtimeConfig

【本阶段相关设定原文】
⚠️ 以下是世界观与行为边界，不代表对应原著事件已经发生。
$compactSetting

【其余已授权设定索引｜需要时按 UID 从世界书加载，不得凭标题补写】
$settingIndex
"@
            } else {
                $prompt = @"
$roleIntro

【全势力公共广播（只载全域事实；本势力受限现状以自身私有记忆为准）】
$worldState

【你的私有记忆（秘密/计划/关系/心路历程，只有你自己知道）】
$(Get-PrivateBundle $promptPrivateNames)

【运行规则】
$runtimeRules

【本局运行配置】
$runtimeConfig

【全局世界书法条索引】
⚠️ 世界书法条 = 世界观与原著剧情参考，不是本局已发生的事实。其中的原著剧情节点（如史莱克考核、救援走廊等）是原著未来可能发生的剧情；本局当前状态一律以【当前世界状态】为准，禁止把原著节点当作现状。
$globalSetting

【你的设定（来自世界书）】
⚠️ 同上：这是你的世界观设定/背景，不是本局已发生的事实。
$setting

【每回合规则】收到「世界通告」后，只返回：
- 主要行动 / 情报行动 / 资源投入 / 公开立场（各一句话）
- 心路历程：（一句话，你自己的情绪/顾虑/执念，由你自己决定）
团结度低或遇危机时，心路历程要体现内部角色是协同还是分裂。只替本势力决策，不替其他势力做决定。
你的私有记忆是组织内部全图，不是全员共享知识。每项行动必须说明由哪个 L0-L4 知情节点执行及其情报来源；地方成员不得使用总部、最高层或其他部门未下发的秘密。
若加载了多份私有记忆文件，文件边界就是强制认知边界；只有跨组织协同文件明确登记的内容才可跨组织使用。
多组织 Agent 每回合必须按组织分别判断是否行动；只有双方都获得授权时才能输出联合行动。
"@
            }
        }
        'protagonist' {
            throw '玩家角色由玩家独占；同伴须配置为 faction，不得创建代演主角的 Agent。'
        }

    }

    if ([string]::IsNullOrWhiteSpace([string]$prompt)) { throw "Agent 类型没有对应提示词生成分支：$($f.Name) / $($f.Type)" }

    $out = Join-Path $OutputDir ($f.Name + '.md')
    [System.IO.File]::WriteAllText($out, $prompt, (New-Object System.Text.UTF8Encoding($true)))
    Write-Output ("已生成: {0}" -f $out)
}

Write-Output "完成。新建隔离会话时把 重建提示词\ 下对应文件作为初始 prompt；复用会话时由任务单校验上下文版本、授权范围与当前快照。"
