param(
    [string]$Label = '手动'
)

$ErrorActionPreference = 'Stop'
if ($Label -notmatch '^[\p{L}\p{N}_-]{1,40}$') { throw '标签只允许文字、数字、下划线和连字符，最长40字。' }

$source = Split-Path -Parent $MyInvocation.MyCommand.Path
$archiveRoot = Split-Path -Parent $source
$versions = Join-Path $archiveRoot '版本记录'
$sourceResolved = (Resolve-Path -LiteralPath $source).ProviderPath
$archiveResolved = (Resolve-Path -LiteralPath $archiveRoot).ProviderPath
if (-not [string]::Equals($source, $sourceResolved, [StringComparison]::OrdinalIgnoreCase)) { throw '当前周目路径解析不符。' }
if (-not $sourceResolved.StartsWith($archiveResolved + '\', [StringComparison]::OrdinalIgnoreCase)) { throw '当前周目不在存档汇总目录内。' }
if (@(Get-ChildItem -LiteralPath $source -Recurse -Force -Attributes ReparsePoint).Count -gt 0) { throw '当前周目存在重解析点，停止复制。' }

New-Item -ItemType Directory -Path $versions -Force | Out-Null
$destination = Join-Path $versions ("{0}_{1}" -f (Get-Date -Format 'yyyyMMdd_HHmmss'), $Label)
if (Test-Path -LiteralPath $destination) { throw "快照已存在：$destination" }
if (-not $destination.StartsWith($archiveResolved + '\', [StringComparison]::OrdinalIgnoreCase)) { throw '快照目标越界。' }
New-Item -ItemType Directory -Path $destination | Out-Null
Get-ChildItem -LiteralPath $source -Force | Copy-Item -Destination $destination -Recurse -Force -ErrorAction Stop

$before = @(Get-ChildItem -LiteralPath $source -Recurse -File -Force)
$after = @(Get-ChildItem -LiteralPath $destination -Recurse -File -Force)
$beforeBytes = [long](($before | Measure-Object -Property Length -Sum).Sum)
$afterBytes = [long](($after | Measure-Object -Property Length -Sum).Sum)
$handoffBefore = (Get-FileHash -LiteralPath (Join-Path $source '会话交接.md') -Algorithm SHA256).Hash
$handoffAfter = (Get-FileHash -LiteralPath (Join-Path $destination '会话交接.md') -Algorithm SHA256).Hash
if ($before.Count -ne $after.Count -or $beforeBytes -ne $afterBytes -or $handoffBefore -ne $handoffAfter) {
    throw "快照验证失败，目标保留供人工检查：$destination"
}
Write-Output ("快照已创建：{0}；文件 {1} 个；字节 {2}；交接 SHA256 {3}" -f $destination, $after.Count, $afterBytes, $handoffAfter)
