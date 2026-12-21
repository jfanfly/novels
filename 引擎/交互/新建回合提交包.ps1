param(
    [int]$Round = 0
)

$ErrorActionPreference = 'Stop'
$projectRoot = Split-Path -Parent $PSScriptRoot
. (Join-Path $PSScriptRoot '状态工具.ps1')
$state = Read-CurrentState -ProjectRoot $projectRoot
if ($Round -eq 0) { $Round = [int]$state.nextRound }
if ($Round -ne [int]$state.nextRound) { throw "只能为当前下一回合建立提交包：期望第$($state.nextRound)回合，收到第${Round}回合。" }

$roundTag = '{0:D3}' -f $Round
$stageRoot = Join-Path $PSScriptRoot "待提交\第${roundTag}回合"
if (Test-Path -LiteralPath $stageRoot) { throw "提交包已存在：$stageRoot" }
New-Item -ItemType Directory -Path $stageRoot -Force | Out-Null

function Copy-ToStage {
    param([Parameter(Mandatory=$true)][string]$RelativePath)
    $source = Join-Path $projectRoot $RelativePath
    if (-not (Test-Path -LiteralPath $source)) { return }
    $destination = Join-Path $stageRoot $RelativePath
    $parent = Split-Path -Parent $destination
    if ($parent) { New-Item -ItemType Directory -Path $parent -Force | Out-Null }
    Copy-Item -LiteralPath $source -Destination $destination -Recurse -Force
}

foreach ($relativePath in @(
    '当前状态.json',
    '临时角色配置.json',
    '导演记忆.md',
    '剧情记录.md',
    '角色设定\玩家角色卡.md',
    '交互\当前任务计划.json',
    '交互\当前场景续接.json',
    '交互\回合记录.json',
    '交互\消息账本.json',
    '交互\后台计划.json',
    '交互\会话登记.json',
    '交互\上下文版本.json'
)) { Copy-ToStage -RelativePath $relativePath }

# 提交包自带最小运行环境，回合内工具从包内读写，不触碰现役账本。
$supportFiles = [System.Collections.Generic.List[string]]::new()
foreach ($relativePath in @('Agent配置.json','会话交接.md','世界状态.md','交互\任务计划模板.json','交互\势力回执模板.md','交互\定向反馈模板.md','交互\小说复核模板.md')) {
    Copy-ToStage -RelativePath $relativePath
    $supportFiles.Add($relativePath)
}
foreach ($toolName in @(
    '账本工具.ps1','会话工具.ps1','配置工具.ps1','状态工具.ps1','生成本轮任务单.ps1',
    '登记新Agent会话.ps1','登记外发消息.ps1','确认消息送达.ps1','取消在途消息.ps1',
    '登记后台计划.ps1','复核后台计划.ps1','退役Agent会话.ps1','提升上下文版本.ps1'
)) {
    $relativePath = "交互\$toolName"
    Copy-ToStage -RelativePath $relativePath
    $supportFiles.Add($relativePath)
}
$promptSource = Join-Path $projectRoot '重建提示词'
if (Test-Path -LiteralPath $promptSource) {
    foreach ($file in Get-ChildItem -LiteralPath $promptSource -File -Filter '*.md') {
        $relativePath = "重建提示词\$($file.Name)"
        Copy-ToStage -RelativePath $relativePath
        $supportFiles.Add($relativePath)
    }
}

$privateDir = Join-Path $projectRoot '私有记忆'
if (Test-Path -LiteralPath $privateDir) {
    foreach ($file in Get-ChildItem -LiteralPath $privateDir -File -Filter '*.md') {
        Copy-ToStage -RelativePath ("私有记忆\{0}" -f $file.Name)
    }
}

foreach ($relativeDir in @(
    "世界快报",
    "小说正文",
    "交互\待派发\第${roundTag}回合",
    "交互\回执\第${roundTag}回合",
    "交互\反馈\第${roundTag}回合"
)) {
    New-Item -ItemType Directory -Path (Join-Path $stageRoot $relativeDir) -Force | Out-Null
}

$manifest = [ordered]@{
    schemaVersion = 1
    baseCurrentRound = [int]$state.currentRound
    targetRound = $Round
    baseStateSha256 = Get-Utf8Sha256 -Path (Join-Path $projectRoot '当前状态.json')
    createdAtUtc = [DateTime]::UtcNow.ToString('o')
    status = 'draft'
    supportFiles = @($supportFiles)
}
$manifestPath = Join-Path $stageRoot '提交清单.json'
[System.IO.File]::WriteAllText($manifestPath, (($manifest | ConvertTo-Json -Depth 6) + "`n"), [System.Text.UTF8Encoding]::new($false))

Write-Output "第${Round}回合提交包已建立：$stageRoot"
Write-Output '本回合所有状态、记录、记忆、快报与正文改动只写入该目录；回合内工具使用包内 交互\*.ps1，完成后运行现役目录的 提交回合.ps1。'
