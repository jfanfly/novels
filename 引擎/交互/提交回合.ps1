param(
    [Parameter(Mandatory=$true)][int]$Round,
    [switch]$SkipVersionSnapshot
)

$ErrorActionPreference = 'Stop'
$projectRoot = Split-Path -Parent $PSScriptRoot
. (Join-Path $PSScriptRoot '状态工具.ps1')
$roundTag = '{0:D3}' -f $Round
$stageRoot = Join-Path $PSScriptRoot "待提交\第${roundTag}回合"
$manifestPath = Join-Path $stageRoot '提交清单.json'
if (-not (Test-Path -LiteralPath $manifestPath)) { throw "缺少第${Round}回合提交包：$manifestPath" }

$projectResolved = (Resolve-Path -LiteralPath $projectRoot).ProviderPath
$stageResolved = (Resolve-Path -LiteralPath $stageRoot).ProviderPath
$expectedStageParent = (Join-Path $projectResolved '交互\待提交') + '\'
if (-not $stageResolved.StartsWith($expectedStageParent, [StringComparison]::OrdinalIgnoreCase)) { throw '提交包路径越界。' }

$manifest = Get-Content -LiteralPath $manifestPath -Raw -Encoding UTF8 | ConvertFrom-Json
$supportSet = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
foreach ($relative in @($manifest.supportFiles)) { [void]$supportSet.Add([string]$relative) }
$liveState = Read-CurrentState -ProjectRoot $projectRoot
$liveStatePath = Join-Path $projectRoot '当前状态.json'
$liveStateHash = Get-Utf8Sha256 -Path $liveStatePath
if ([int]$manifest.schemaVersion -ne 1) { throw '提交清单 schemaVersion 必须为 1。' }
if ([int]$manifest.targetRound -ne $Round -or [int]$manifest.baseCurrentRound -ne [int]$liveState.currentRound) { throw '提交包回合基线与现役状态不一致。' }
if ([int]$liveState.nextRound -ne $Round) { throw "现役下一回合不是第${Round}回合。" }
if ([string]$manifest.baseStateSha256 -ne $liveStateHash) { throw '现役当前状态自建包后已变化；请保留旧包审计并重新建包。' }

$tempBase = [IO.Path]::GetFullPath([IO.Path]::GetTempPath())
$tempWork = Join-Path $tempBase ("worldrun_commit_{0}_{1}" -f $Round, [Guid]::NewGuid().ToString('N'))
$candidate = Join-Path $tempWork 'candidate'
$rollback = Join-Path $tempWork 'rollback'
New-Item -ItemType Directory -Path $candidate,$rollback -Force | Out-Null

function Remove-VerifiedTemp {
    param([Parameter(Mandatory=$true)][string]$Path)
    $resolved = [IO.Path]::GetFullPath($Path)
    if (-not $resolved.StartsWith($tempBase, [StringComparison]::OrdinalIgnoreCase) -or $resolved -eq $tempBase) { throw "拒绝清理非临时路径：$resolved" }
    if (Test-Path -LiteralPath $resolved) { Remove-Item -LiteralPath $resolved -Recurse -Force }
}

function Copy-TreeWithRobocopy {
    param([string]$Source,[string]$Destination,[string[]]$ExcludedDirectories=@())
    $args = @($Source,$Destination,'/E','/COPY:DAT','/DCOPY:DAT','/R:1','/W:1','/NFL','/NDL','/NJH','/NJS','/NP')
    if ($ExcludedDirectories.Count -gt 0) { $args += '/XD'; $args += $ExcludedDirectories }
    & robocopy @args | Out-Null
    if ($LASTEXITCODE -gt 7) { throw "复制目录失败，Robocopy 退出码：$LASTEXITCODE" }
}

$committed = $false
$writtenRelativePaths = [System.Collections.Generic.List[string]]::new()
try {
    $excludeDirs = @(
        (Join-Path $projectRoot '维护备份'),
        (Join-Path $projectRoot '交互\待提交'),
        (Join-Path $projectRoot '交互\已提交')
    )
    Copy-TreeWithRobocopy -Source $projectRoot -Destination $candidate -ExcludedDirectories $excludeDirs

    foreach ($file in Get-ChildItem -LiteralPath $stageRoot -Recurse -File | Where-Object { $_.FullName -ne $manifestPath }) {
        $relative = $file.FullName.Substring($stageRoot.Length).TrimStart('\')
        if ($supportSet.Contains($relative)) { continue }
        $destination = Join-Path $candidate $relative
        New-Item -ItemType Directory -Path (Split-Path -Parent $destination) -Force | Out-Null
        Copy-Item -LiteralPath $file.FullName -Destination $destination -Force
    }

    $candidateState = Read-CurrentState -ProjectRoot $candidate
    if ([int]$candidateState.currentRound -ne $Round -or [int]$candidateState.nextRound -ne ($Round + 1)) {
        throw "提交包中的 当前状态.json 必须把 currentRound/nextRound 更新为 $Round/$($Round + 1)。"
    }

    & (Join-Path $candidate '交互\生成恢复摘要.ps1') -ProjectRoot $candidate -ResetAwaitingPlan
    & (Join-Path $candidate '重建脚本.ps1')

    $quickReports = @(Get-ChildItem -LiteralPath (Join-Path $candidate '世界快报') -File -Filter "第${roundTag}回合_*.md")
    $chapters = @(Get-ChildItem -LiteralPath (Join-Path $candidate '小说正文') -File -Filter "第${roundTag}章_*.md")
    if ($quickReports.Count -ne 1) { throw "第${Round}回合必须恰有一份世界快报，当前为 $($quickReports.Count) 份。" }
    if ($chapters.Count -ne 1) { throw "第${Round}回合必须恰有一份小说正文，当前为 $($chapters.Count) 份。" }
    $plotText = Get-Content -LiteralPath (Join-Path $candidate '剧情记录.md') -Raw -Encoding UTF8
    $directorText = Get-Content -LiteralPath (Join-Path $candidate '导演记忆.md') -Raw -Encoding UTF8
    if ($plotText -notmatch "(?m)^##\s*第\s*${Round}\s*回合") { throw "剧情记录缺少第${Round}回合段落。" }
    if ($directorText -notmatch "(?m)^##\s*第\s*${Round}\s*回合裁决摘要") { throw "导演记忆缺少第${Round}回合裁决摘要。" }
    $roundLedger = Get-Content -LiteralPath (Join-Path $candidate '交互\回合记录.json') -Raw -Encoding UTF8 | ConvertFrom-Json
    if (@($roundLedger.rounds | Where-Object { [int]$_.round -eq $Round }).Count -ne 1) { throw "回合记录必须恰有一个第${Round}回合条目。" }

    $candidateStatePath = Join-Path $candidate '当前状态.json'
    $targetStateHash = Get-Utf8Sha256 -Path $candidateStatePath
    # 本次提交实际会写入现役的全部文件（提交包内非支持文件 ＋ 本脚本重新生成的恢复摘要与提示词），
    # 全部登记哈希，供一致性检查作为“该回合已登记的最新哈希”使用。
    # 交互\提交记录.json 无法自登记（它包含本清单），故只写入、不登记。
    $relativeSet = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    foreach ($file in Get-ChildItem -LiteralPath $stageRoot -Recurse -File) {
        if ($file.FullName -eq $manifestPath) { continue }
        $relativePath = $file.FullName.Substring($stageRoot.Length).TrimStart('\')
        if (-not $supportSet.Contains($relativePath) -and (Test-Path -LiteralPath (Join-Path $candidate $relativePath))) {
            [void]$relativeSet.Add($relativePath)
        }
    }
    foreach ($relative in @('会话交接.md','世界状态.md','交互\当前任务计划.json','当前状态.json')) {
        if (Test-Path -LiteralPath (Join-Path $candidate $relative)) { [void]$relativeSet.Add($relative) }
    }
    foreach ($file in Get-ChildItem -LiteralPath (Join-Path $candidate '重建提示词') -Recurse -File) {
        [void]$relativeSet.Add($file.FullName.Substring($candidate.Length).TrimStart('\'))
    }
    $stagedFiles = @(
        $relativeSet | Sort-Object | ForEach-Object {
            $fullPath = Join-Path $candidate $_
            if (Test-Path -LiteralPath $fullPath) {
                [ordered]@{
                    path = $_
                    sha256 = (Get-FileHash -LiteralPath $fullPath -Algorithm SHA256).Hash
                }
            }
        }
    )
    $commitLogPath = Join-Path $candidate '交互\提交记录.json'
    $commitLog = Get-Content -LiteralPath $commitLogPath -Raw -Encoding UTF8 | ConvertFrom-Json
    if (@($commitLog.commits | Where-Object { [int]$_.round -eq $Round }).Count -gt 0) { throw "提交记录已存在第${Round}回合。" }
    $commitEntry = [ordered]@{
        round = $Round
        baseStateSha256 = $liveStateHash
        targetStateSha256 = $targetStateHash
        committedAtUtc = [DateTime]::UtcNow.ToString('o')
        stagedFiles = $stagedFiles
    }
    $newCommits = @($commitLog.commits) + @($commitEntry)
    $existingRepairs = if ($commitLog.PSObject.Properties.Name -contains 'repairs') { @($commitLog.repairs) } else { @() }
    $newCommitLog = [ordered]@{ schemaVersion = 1; requiredFromRound = [int]$commitLog.requiredFromRound; commits = $newCommits; repairs = $existingRepairs }
    [System.IO.File]::WriteAllText($commitLogPath, (($newCommitLog | ConvertTo-Json -Depth 12) + "`n"), [System.Text.UTF8Encoding]::new($false))

    & (Join-Path $candidate '一致性检查.ps1')

    # 写入集已在上面建立；这里只补上无法自登记的提交记录本身。
    [void]$relativeSet.Add('交互\提交记录.json')

    foreach ($relative in @($relativeSet | Where-Object { $_ -ne '当前状态.json' } | Sort-Object)) {
        $source = Join-Path $candidate $relative
        $destination = Join-Path $projectRoot $relative
        $backup = Join-Path $rollback $relative
        if (Test-Path -LiteralPath $destination) {
            New-Item -ItemType Directory -Path (Split-Path -Parent $backup) -Force | Out-Null
            Copy-Item -LiteralPath $destination -Destination $backup -Force
        }
        New-Item -ItemType Directory -Path (Split-Path -Parent $destination) -Force | Out-Null
        Copy-Item -LiteralPath $source -Destination $destination -Force
        $writtenRelativePaths.Add($relative)
    }

    $stateBackup = Join-Path $rollback '当前状态.json'
    Copy-Item -LiteralPath $liveStatePath -Destination $stateBackup -Force
    Copy-Item -LiteralPath $candidateStatePath -Destination $liveStatePath -Force
    $writtenRelativePaths.Add('当前状态.json')

    & (Join-Path $projectRoot '一致性检查.ps1')
    $committed = $true

    $archiveParent = Join-Path $PSScriptRoot '已提交'
    New-Item -ItemType Directory -Path $archiveParent -Force | Out-Null
    $archivePath = Join-Path $archiveParent ("第{0}回合_{1}" -f $roundTag, (Get-Date -Format 'yyyyMMdd_HHmmss'))
    Move-Item -LiteralPath $stageRoot -Destination $archivePath
    if (-not $SkipVersionSnapshot) { & (Join-Path $projectRoot '创建版本快照.ps1') -Label ("第{0}回合整体提交" -f $roundTag) }
    Write-Output "第${Round}回合整体提交完成；当前状态已最后切换。提交包归档：$archivePath"
}
catch {
    if (-not $committed -and $writtenRelativePaths.Count -gt 0) {
        foreach ($relative in @($writtenRelativePaths | Sort-Object -Descending)) {
            $destination = Join-Path $projectRoot $relative
            $backup = Join-Path $rollback $relative
            if (Test-Path -LiteralPath $backup) {
                Copy-Item -LiteralPath $backup -Destination $destination -Force
            } elseif (Test-Path -LiteralPath $destination) {
                Remove-Item -LiteralPath $destination -Force
            }
        }
    }
    throw
}
finally {
    Remove-VerifiedTemp -Path $tempWork
}
