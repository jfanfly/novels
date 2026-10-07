param(
    [string]$Name = '新周目',
    [string]$Destination
)

$ErrorActionPreference = 'Stop'
if ($Name -notmatch '^[\p{L}\p{N}_-]{1,40}$') { throw '周目名只允许文字、数字、下划线和连字符，最长40字。' }
if ([string]::IsNullOrWhiteSpace($Destination)) { $Destination = Join-Path $PSScriptRoot ("本地周目\$Name") }
$destinationFull = [IO.Path]::GetFullPath($Destination)
if (Test-Path -LiteralPath $destinationFull) { throw "目标已存在，拒绝覆盖：$destinationFull" }
foreach ($sourceName in @('新局模板','引擎','世界设定包\斗罗第三部')) {
    if (-not (Test-Path -LiteralPath (Join-Path $PSScriptRoot $sourceName))) { throw "提交包缺少 $sourceName" }
}
New-Item -ItemType Directory -Path $destinationFull -Force | Out-Null
foreach ($sourceName in @('新局模板','引擎','世界设定包\斗罗第三部')) {
    Get-ChildItem -LiteralPath (Join-Path $PSScriptRoot $sourceName) -Force |
        Copy-Item -Destination $destinationFull -Recurse -Force
}
foreach ($relative in @('私有记忆','导演层','角色设定','临时NPC','世界快报','世界公告','小说正文','重建提示词','交互\待提交','交互\已提交','交互\待派发','交互\回执','交互\反馈')) {
    New-Item -ItemType Directory -Path (Join-Path $destinationFull $relative) -Force | Out-Null
}
Write-Output "空白私人周目已建立：$destinationFull"
Write-Output '状态为 pending；先按 README 配置并取得玩家确认，再设置 ready、生成摘要、重建和检查。未创建 Agent，也未推进剧情。'
