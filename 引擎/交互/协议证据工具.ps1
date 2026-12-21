# 从正文建立精确索引，兼容早期二级标题及行内说明，ID 前缀不参与文件匹配。
function Read-EvidenceId {
    param([string]$Text, [string]$Label)
    $pattern = '(?m)^(?:-[ \t]*{0}(?:（[^）\r\n]*）)?[：:][ \t]*|##[ \t]+{0}[ \t]*\r?\n[ \t]*)([A-Za-z0-9:_-]+)(?=[ \t]*(?:[（｜／；]|\r?$))' -f $Label
    $found = [regex]::Matches($Text,$pattern)
    if ($found.Count -ne 1) { throw "$Label 缺失或不唯一。" }
    $found[0].Groups[1].Value
}

function Read-EvidenceIndex {
    param([string]$Directory, [string]$Kind, [string[]]$Ids)
    $index = @{}
    foreach ($file in Get-ChildItem -LiteralPath $Directory -Filter '*.md' -File -ErrorAction Stop) {
        $text = Get-Content -LiteralPath $file.FullName -Raw -Encoding UTF8
        $row = @{ text = $text; base = $file.BaseName }
        if ($Kind -eq '反馈') {
            $headers = [regex]::Matches($text,'(?m)^- 反馈ID：([^／\r\n]+)／对应任务单ID：([^（\r\n]+)（回执ID\s+([^）\r\n]+)）[ \t]*\r?$')
            if ($headers.Count -ne 1) { throw "反馈引用格式无效：$($file.Name)" }
            $id = $headers[0].Groups[1].Value.Trim()
            $row.task = $headers[0].Groups[2].Value.Trim()
            $row.receipt = $headers[0].Groups[3].Value.Trim()
        } else {
            $row.task = Read-EvidenceId $text '任务单ID'
            $id = $row.task
            if ($Kind -eq '回执') { $id = Read-EvidenceId $text '回执ID' }
        }
        if (!$id -or $Ids -notcontains $id -or $index.ContainsKey($id)) { throw "$Kind ID 未登记或重复：$id" }
        $index[$id] = $row
    }
    if ($index.Count -ne $Ids.Count) { throw "$Kind 文件与登记数量不一致。" }
    return $index
}

function Assert-RoundEvidence {
    param($Entry, $Registry, [string]$InteractionDir, [int]$ReceiptFrom)
    $round = [int]$Entry.round
    $tag = '第{0:D3}回合' -f $round
    $tasks = Read-EvidenceIndex (Join-Path $InteractionDir "待派发\$tag") '任务单' $Entry.taskIds
    $feedback = Read-EvidenceIndex (Join-Path $InteractionDir "反馈\$tag") '反馈' $Entry.feedbackIds
    if ($round -ge $ReceiptFrom) {
        $receipts = Read-EvidenceIndex (Join-Path $InteractionDir "回执\$tag") '回执' $Entry.receiptIds
    } elseif ($Entry.receiptArchiveStatus -ne 'legacy_missing' -or
        !(Test-Path -LiteralPath (Join-Path $InteractionDir '回执\历史缺口登记.md') -PathType Leaf)) {
        throw '缺少原始回执历史缺口登记。'
    }
    # 先找重复引用，避免枚举顺序影响错误定位。
    foreach ($field in 'task','receipt') {
        if (@($feedback.Values | Group-Object -Property { $_[$field] } | Where-Object Count -gt 1).Count) {
            throw "反馈重复引用：$field"
        }
    }
    $usedTask = @{}
    $usedReceipt = @{}
    $usedSession = @{}
    foreach ($fid in $feedback.Keys) {
        $fb = $feedback[$fid]
        $tid = $fb.task
        $rid = $fb.receipt
        if (!$tasks.ContainsKey($tid) -or $Entry.receiptIds -notcontains $rid) {
            throw "反馈引用未登记：$fid / $tid / $rid"
        }
        $usedTask[$tid] = $true
        $usedReceipt[$rid] = $true
        $task = $tasks[$tid]
        $sid = Read-EvidenceId $task.text '专属会话ID'
        $sessions = @($Registry.sessions | Where-Object instanceId -eq $sid)
        if ($Entry.sessionIds -notcontains $sid -or $sessions.Count -ne 1 -or $usedSession.ContainsKey($sid)) {
            throw "任务会话未登记或重复：$tid / $sid"
        }
        $usedSession[$sid] = $true
        $session = $sessions[0]
        $agent = $session.agent
        if ($task.base -ne "$($tid)_$agent" -or $fb.base -notin @($fid,"$($fid)_$agent") -or
            ($task.text -split '\r?\n')[0] -ne "# 第$($round)回合｜$agent 定向任务单" -or
            (Read-EvidenceId $task.text '上下文版本') -ne [string]$session.epoch) {
            throw "任务或反馈与会话主体、版本不符：$tid / $fid"
        }
        $prompt = Read-EvidenceId $task.text '现役提示词 SHA256'
        if ($prompt -notmatch '^[a-f0-9]{64}$') { throw "提示词哈希无效：$tid" }
        if ($session.PSObject.Properties.Name -contains 'assignmentHistory') {
            $assignments = @($session.assignmentHistory | Where-Object { [int]$_.round -eq $round -and $_.taskId -eq $tid })
            $scope = Read-EvidenceId $task.text '授权范围 SHA256'
            $mode = [regex]::Match($task.text,'(?m)^- 会话使用方式：(首次使用|条件复用)\r?$').Groups[1].Value
            if ($assignments.Count -ne 1 -or $prompt -ne $assignments[0].promptSha256 -or
                $scope -ne $assignments[0].scopeSha256 -or $scope -ne $session.scopeSha256 -or
                !$mode -or $mode -ne $assignments[0].useMode) { throw "任务与会话派发历史不符：$tid" }
        } elseif ($prompt -ne $session.promptSha256) { throw "历史提示词哈希不符：$tid" }
        if ($round -ge $ReceiptFrom) {
            $receipt = $receipts[$rid]
            if ($receipt.task -ne $tid -or $receipt.base -notin @($rid,"$($rid)_$agent")) {
                throw "回执与任务或主体不符：$rid / $tid"
            }
            foreach ($sessionRef in [regex]::Matches($receipt.text,'专属会话ID[：: \t]+([A-Za-z0-9:_-]+)')) {
                if ($sessionRef.Groups[1].Value -ne $sid) { throw "原始回执会话不符：$rid" }
            }
        }
    }
    if ($usedTask.Count -ne $tasks.Count -or $usedReceipt.Count -ne $Entry.receiptIds.Count -or
        $usedSession.Count -ne $Entry.sessionIds.Count) { throw '协议证据未逐项对应。' }
}

