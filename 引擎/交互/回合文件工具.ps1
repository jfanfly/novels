# 只注销由重建实际移走、且有同内容归档的临时提示词。提交包不指定删除路径。
function Get-RoundPromptRemovals {
    param([string]$Live, [string]$Candidate)
    $config = Get-Content -LiteralPath (Join-Path $Candidate '临时角色配置.json') -Raw -Encoding UTF8 | ConvertFrom-Json
    foreach ($role in @($config.characters | Where-Object { $_.status -in @('paused','closed') })) {
        $name = [string]$role.name
        if (!$name -or $name.IndexOfAny([IO.Path]::GetInvalidFileNameChars()) -ge 0) { throw '临时角色文件名无效。' }
        $path = "重建提示词\$name.md"
        $source = Join-Path $Live $path
        if (!(Test-Path -LiteralPath $source -PathType Leaf)) { continue }
        $archive = Join-Path $Candidate "重建提示词\_临时角色归档\$name.md"
        if ((Test-Path -LiteralPath (Join-Path $Candidate $path)) -or
            !(Test-Path -LiteralPath $archive -PathType Leaf) -or
            (Get-FileHash -LiteralPath $archive).Hash -ne (Get-FileHash -LiteralPath $source).Hash) {
            throw "提示词归档未完成或内容变化：$name"
        }
        $path
    }
}

# 旧提交没有 removedFiles，按空集合回放。重开时同路径写入会取消移除标记。
function Merge-RoundFileHistory {
    param($Entry, [hashtable]$Hashes, [hashtable]$Removed)
    $files = @{}
    foreach ($file in $Entry.stagedFiles) {
        $path = [string]$file.path
        if (!$path -or $files.ContainsKey($path)) { throw "提交中的文件路径无效或重复：$path" }
        $files[$path] = $true
        $Hashes[$path] = [string]$file.sha256
        [void]$Removed.Remove($path)
    }
    foreach ($path in $Entry.removedFiles) {
        if ($path -notmatch '^重建提示词\\([^\\/:*?"<>|]+\.md)$' -or
            !$files.ContainsKey("重建提示词\_临时角色归档\$($Matches[1])") -or $files.ContainsKey($path) -or $Removed.ContainsKey($path)) {
            throw "普通回合只允许注销已归档的临时提示词：$path"
        }
        [void]$Hashes.Remove($path)
        $Removed[$path] = $Entry.round
    }
}

function Publish-RoundFiles {
    param($Live, $Candidate, $Rollback, $Paths, $Removed, $Written)
    # 先写归档和普通文件，再移走旧提示词，当前状态始终最后切换。
    $ordered = @($Paths | Where-Object { $_ -ne '当前状态.json' } | Sort-Object) + @($Removed) + @('当前状态.json')
    foreach ($relative in $ordered) {
        $destination = Join-Path $Live $relative
        $backup = Join-Path $Rollback $relative
        if (Test-Path -LiteralPath $destination -PathType Leaf) {
            New-Item -ItemType Directory -Path (Split-Path -Parent $backup) -Force | Out-Null
            Copy-Item -LiteralPath $destination -Destination $backup -Force
        }
        $Written.Add($relative)
        if ($Removed -contains $relative) {
            Remove-Item -LiteralPath $destination -Force
        } else {
            New-Item -ItemType Directory -Path (Split-Path -Parent $destination) -Force | Out-Null
            Copy-Item -LiteralPath (Join-Path $Candidate $relative) -Destination $destination -Force
        }
    }
}

function Restore-RoundFiles {
    param($Live, $Rollback, $Written)
    $failures = @()
    foreach ($relative in $Written) {
        $destination = Join-Path $Live $relative
        $backup = Join-Path $Rollback $relative
        try {
            if (Test-Path -LiteralPath $backup -PathType Leaf) {
                Copy-Item -LiteralPath $backup -Destination $destination -Force -ErrorAction Stop
            } elseif (Test-Path -LiteralPath $destination -PathType Leaf) {
                Remove-Item -LiteralPath $destination -Force -ErrorAction Stop
            }
        } catch { $failures += $relative }
    }
    if ($failures.Count) { throw "回滚未完成，保留备份 $Rollback，待恢复：$($failures -join '、')" }
}

