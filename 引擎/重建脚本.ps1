param()

$ErrorActionPreference = 'Stop'
$runtimeRoot = Split-Path -Parent $MyInvocation.MyCommand.Path
. (Join-Path $runtimeRoot '交互\状态工具.ps1')
$null = Read-CurrentState -ProjectRoot $runtimeRoot
$coreRoot = Join-Path $runtimeRoot '世界运行启动包'
$baseScript = Join-Path $coreRoot '重建脚本.ps1'
$promptRoot = Join-Path $runtimeRoot '重建提示词'
$temporaryConfigPath = Join-Path $runtimeRoot '临时角色配置.json'

# paused/closed 临时角色不保留在现役提示词根目录，避免恢复时被误认为可派发。
if (Test-Path -LiteralPath $temporaryConfigPath) {
    $temporaryData = Get-Content -LiteralPath $temporaryConfigPath -Raw -Encoding UTF8 | ConvertFrom-Json
    $promptArchive = Join-Path $promptRoot '_临时角色归档'
    New-Item -ItemType Directory -Path $promptArchive -Force | Out-Null
    foreach ($temporary in @($temporaryData.characters | Where-Object { [string]$_.status -in @('paused','closed') })) {
        $livePrompt = Join-Path $promptRoot ($temporary.name + '.md')
        if (Test-Path -LiteralPath $livePrompt) {
            $archivedPrompt = Join-Path $promptArchive ($temporary.name + '.md')
            Move-Item -LiteralPath $livePrompt -Destination $archivedPrompt -Force
        }
    }
}

& $baseScript `
    -WorldBookJson (Join-Path $runtimeRoot '世界书\斗罗大陆_RP世界书_1-3部高层设定_恋爱系统版.json') `
    -WorldState (Join-Path $runtimeRoot '世界状态.md') `
    -RuntimeRules (Join-Path $coreRoot '运行规则.md') `
    -RuntimeConfig (Join-Path $runtimeRoot '运行配置.md') `
    -AgentConfig (Join-Path $runtimeRoot 'Agent配置.json') `
    -TemporaryAgentConfig $temporaryConfigPath `
    -PrivateDir (Join-Path $runtimeRoot '私有记忆') `
    -NarrativeLog (Join-Path $runtimeRoot '剧情记录.md') `
    -DirectorMemory (Join-Path $runtimeRoot '导演记忆.md') `
    -OutputDir $promptRoot `
    -CompactFactionPrompts

$promptFiles = @(Get-ChildItem -LiteralPath $promptRoot -File -Filter '*.md')
foreach ($file in $promptFiles) {
    $text = Get-Content -LiteralPath $file.FullName -Raw -Encoding UTF8
    if ($text.Length -gt 18000) {
        throw "势力提示词超过硬上限 18000 字符：$($file.Name) = $($text.Length)。请收缩 activeUids 或整理私有记忆。"
    }
    if ($text.Length -gt 14000) {
        Write-Warning "势力提示词接近上限：$($file.Name) = $($text.Length) 字符。"
    }
}

Write-Output ("精简提示词体积检查通过：{0} 份，单份硬上限 18000 字符。" -f $promptFiles.Count)
