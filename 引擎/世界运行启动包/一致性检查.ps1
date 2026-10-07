# 多 Agent 世界运行 · 持久层一致性检查

param(
    [string]$WorldBookJson = '..\世界书\斗罗大陆_RP世界书_1-3部高层设定_恋爱系统版.json',
    [string]$AgentConfig = '..\Agent配置.json',
    [string]$PrivateDir = '..\私有记忆',
    [string]$WorldState = '..\世界状态.md',
    [string]$Handoff = '..\会话交接.md',
    [string]$PromptDir = '..\重建提示词',
    [string]$TemporaryAgentConfig = '..\临时角色配置.json'
)

$ErrorActionPreference = 'Stop'
$errors = [System.Collections.Generic.List[string]]::new()

foreach ($required in @($WorldBookJson, $AgentConfig, $WorldState, $Handoff, $PrivateDir, $PromptDir)) {
    if (-not (Test-Path -LiteralPath $required)) { $errors.Add("缺失路径: $required") }
}
if ($errors.Count -gt 0) { throw ($errors -join "`n") }

$wb = Get-Content -LiteralPath $WorldBookJson -Raw -Encoding UTF8 | ConvertFrom-Json
$validUids = @{}
$wb.entries.PSObject.Properties | ForEach-Object { $validUids[[int]$_.Value.uid] = $true }
$agents = @(Get-Content -LiteralPath $AgentConfig -Raw -Encoding UTF8 | ConvertFrom-Json | ForEach-Object { $_ })
# 临时角色清单（若存在）并入同一次派发校验；只有 open 条目参与。
if ($TemporaryAgentConfig -and (Test-Path -LiteralPath $TemporaryAgentConfig)) {
    $temporaryRaw = Get-Content -LiteralPath $TemporaryAgentConfig -Raw -Encoding UTF8
    if (-not [string]::IsNullOrWhiteSpace($temporaryRaw)) {
        $temporaryData = $temporaryRaw | ConvertFrom-Json
        if (@($temporaryData.PSObject.Properties.Name) -contains 'characters') {
            $temporaryList = @($temporaryData.characters | Where-Object { $_ -and [string]$_.status -eq 'open' })
            if ($temporaryList.Count -gt 0) { $agents = @($agents + $temporaryList) }
        }
    }
}

$assignedPrivateFiles = @{}
$expectedPromptFiles = @{}
$agentNames = @{}
foreach ($agent in $agents) {
    if (-not $agent.name -or -not $agent.type) { $errors.Add('Agent配置存在缺少name/type的条目'); continue }
    if ($agentNames.ContainsKey($agent.name)) { $errors.Add("Agent名称重复: $($agent.name)") } else { $agentNames[$agent.name] = $true }
    if ($agent.type -notin @('director','faction','protagonist','temporary')) { $errors.Add("$($agent.name) 使用未知type: $($agent.type)") }
    if (-not $agent.displayName) { $errors.Add("$($agent.name) 缺少displayName") }
    foreach ($uid in @($agent.uids)) {
        if (-not $validUids.ContainsKey([int]$uid)) { $errors.Add("$($agent.name) 引用了不存在的UID $uid") }
    }
    if ($agent.type -ne 'director' -and @($agent.privateFiles).Count -eq 0) {
        $errors.Add("$($agent.name) 未配置私有记忆文件")
    }
    if ($agent.multiOrg -and @($agent.privateFiles).Count -lt 2) {
        $errors.Add("多组织Agent $($agent.name) 未拆分私有记忆")
    }
    if ($agent.multiOrg -and -not (@($agent.privateFiles) | Where-Object { $_ -match '协同' })) {
        $errors.Add("多组织Agent $($agent.name) 未配置跨组织协同账本")
    }
    foreach ($privateName in @($agent.privateFiles)) {
        $privatePath = Join-Path $PrivateDir ($privateName + '.md')
        if (-not (Test-Path -LiteralPath $privatePath)) { $errors.Add("$($agent.name) 缺失私有文件: $privatePath") }
        if ($assignedPrivateFiles.ContainsKey($privateName) -and $assignedPrivateFiles[$privateName] -ne $agent.name) {
            $errors.Add("私有文件 $privateName.md 被多个Agent加载: $($assignedPrivateFiles[$privateName]) / $($agent.name)")
        } else {
            $assignedPrivateFiles[$privateName] = $agent.name
        }
    }
    $promptPrivateNames = if ($agent.PSObject.Properties.Name -contains 'promptPrivateFiles' -and @($agent.promptPrivateFiles).Count -gt 0) { @($agent.promptPrivateFiles) } else { @($agent.privateFiles) }
    foreach ($viewName in $promptPrivateNames) {
        $viewPath = Join-Path $PrivateDir ($viewName + '.md')
        if (-not (Test-Path -LiteralPath $viewPath)) { $errors.Add("$($agent.name) 缺失提示词私有视图: $viewPath") }
    }

    $promptPath = Join-Path $PromptDir ($agent.name + '.md')
    $expectedPromptFiles[$agent.name + '.md'] = $true
    if (-not (Test-Path -LiteralPath $promptPath)) {
        $errors.Add("缺失重建提示词: $promptPath")
        continue
    }
    $prompt = Get-Content -LiteralPath $promptPath -Raw -Encoding UTF8
    foreach ($privateName in $promptPrivateNames) {
        if (-not $prompt.Contains("===== 私有记忆文件：$privateName.md =====")) {
            $errors.Add("$($agent.name) 提示词未加载 $privateName.md")
        }
    }
    if ($agent.PSObject.Properties.Name -contains 'promptPrivateFiles') {
        foreach ($privateName in @($agent.privateFiles)) {
            if (@($promptPrivateNames) -notcontains $privateName -and $prompt.Contains("===== 私有记忆文件：$privateName.md =====")) {
                $errors.Add("$($agent.name) 提示词越权加载完整私有档案 $privateName.md")
            }
        }
    }

}

Get-ChildItem -LiteralPath $PromptDir -File -Filter '*.md' | ForEach-Object {
    if (-not $expectedPromptFiles.ContainsKey($_.Name)) { $errors.Add("发现配置外的陈旧提示词: $($_.FullName)") }
}

$publicState = Get-Content -LiteralPath $WorldState -Raw -Encoding UTF8

$handoffText = Get-Content -LiteralPath $Handoff -Raw -Encoding UTF8
$stateRoundMatch = [regex]::Match($publicState, '时间刻度：第\s*(\d+)\s*回合')
$handoffRoundMatch = [regex]::Match($handoffText, '当前时间：第\s*(\d+)\s*回合')
if (-not $stateRoundMatch.Success -or -not $handoffRoundMatch.Success) {
    $errors.Add('无法读取世界状态或会话交接中的当前回合号')
} elseif ($stateRoundMatch.Groups[1].Value -ne $handoffRoundMatch.Groups[1].Value) {
    $errors.Add("会话交接回合号与世界状态不一致: $($handoffRoundMatch.Groups[1].Value) / $($stateRoundMatch.Groups[1].Value)")
} elseif ([int]$stateRoundMatch.Groups[1].Value -gt 0) {
    $roundFileId = '{0:D3}' -f [int]$stateRoundMatch.Groups[1].Value
    $latestBrief = Get-ChildItem -LiteralPath (Join-Path (Split-Path $WorldState -Parent) '世界快报') -File -Filter ("第${roundFileId}回合_*.md")
    $latestNovel = Get-ChildItem -LiteralPath (Join-Path (Split-Path $WorldState -Parent) '小说正文') -File -Filter ("第${roundFileId}章_*.md")
    # 场景回合必须双轨；只有显式标注生活周的压缩回合允许两者同时不存在。
    $isQuietWeek = $publicState -match '(?m)^-\s*时间模式：生活周'
    if (-not $latestBrief -and -not $isQuietWeek) { $errors.Add("缺失第${roundFileId}回合世界快报") }
    if (-not $latestNovel -and -not $isQuietWeek) { $errors.Add("缺失第${roundFileId}章小说正文") }
    if ($isQuietWeek -and ($latestBrief -xor $latestNovel)) { $errors.Add("第${roundFileId}回合双轨输出只有一份") }
}

# 公共广播与恢复摘要采用同一世界时钟。
$clockMatch = [regex]::Match($publicState, '(?m)^-\s*世界时钟：(?<clock>[^\r\n]+)')
$handoffClockMatch = [regex]::Match($handoffText, '(?m)^-\s*世界时钟：(?<clock>[^\r\n]+)')
if (-not $clockMatch.Success -or -not $handoffClockMatch.Success) {
    $errors.Add('世界状态或会话交接缺少世界时钟')
} else {
    $stateClock = $clockMatch.Groups['clock'].Value.Trim().TrimEnd('。')
    $handoffClock = $handoffClockMatch.Groups['clock'].Value.Trim().TrimEnd('。')
    if ($stateClock -ne $handoffClock) { $errors.Add("世界时钟不一致: 状态=$stateClock / 交接=$handoffClock") }
}

if ($errors.Count -gt 0) {
    throw ("一致性检查失败：`n- " + ($errors -join "`n- "))
}

Write-Output ("一致性检查通过：{0} 个Agent，{1} 份私有记忆文件。" -f $agents.Count, $assignedPrivateFiles.Count)
