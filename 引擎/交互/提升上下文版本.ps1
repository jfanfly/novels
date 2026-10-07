param(
    [Parameter(Mandatory=$true)][string]$Reason
)

$ErrorActionPreference = 'Stop'
$RegistryPath = Join-Path $PSScriptRoot '会话登记.json'
$VersionPath = Join-Path $PSScriptRoot '上下文版本.json'
$version = Get-Content -LiteralPath $VersionPath -Raw -Encoding UTF8 | ConvertFrom-Json
$registry = Get-Content -LiteralPath $RegistryPath -Raw -Encoding UTF8 | ConvertFrom-Json
if ([int]$registry.epoch -ne [int]$version.epoch) { throw '版本与会话登记已不一致，需先人工修复。' }
if ([int]$registry.schemaVersion -ne 2) { throw '会话登记 schemaVersion 必须为 2。' }
$newEpoch = [int]$version.epoch + 1
foreach ($session in @($registry.sessions)) {
    if ($session.state -eq 'active') {
        $session.state = 'retired'
        $session | Add-Member -NotePropertyName retiredReason -NotePropertyValue ("上下文版本升级：$Reason") -Force
        $session | Add-Member -NotePropertyName retiredAtUtc -NotePropertyValue ((Get-Date).ToUniversalTime().ToString('o')) -Force
    }
}
$registry.epoch = $newEpoch
$version.epoch = $newEpoch
$version.reason = $Reason
[System.IO.File]::WriteAllText($RegistryPath, ($registry | ConvertTo-Json -Depth 12), [System.Text.UTF8Encoding]::new($false))
[System.IO.File]::WriteAllText($VersionPath, ($version | ConvertTo-Json -Depth 12), [System.Text.UTF8Encoding]::new($false))
Write-Output "上下文版本已升至 $newEpoch；所有旧会话登记已退役。仍须停止实际 Agent 运行。"
