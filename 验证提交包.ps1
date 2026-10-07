param()

$ErrorActionPreference = 'Stop'
$root = $PSScriptRoot
$errors = [System.Collections.Generic.List[string]]::new()
$allowedRoots = @('README.md','AGENTS.md','.gitignore','.gitattributes','初始化新周目.ps1','验证提交包.ps1','引擎','新局模板','世界设定包','文档')
foreach ($entry in Get-ChildItem -LiteralPath $root -Force) {
    if ($entry.Name -in @('.git','本地周目')) { continue }
    if ($entry.Name -notin $allowedRoots) { $errors.Add("提交包出现范围外条目：$($entry.Name)") }
}
$files = @(
    foreach ($name in $allowedRoots) {
        $path = Join-Path $root $name
        if (-not (Test-Path -LiteralPath $path)) { $errors.Add("缺少提交内容：$name"); continue }
        if (Test-Path -LiteralPath $path -PathType Container) { Get-ChildItem -LiteralPath $path -Recurse -File -Force }
        else { Get-Item -LiteralPath $path -Force }
    }
)
# Unicode escapes avoid embedding excluded private names in this validator.
$privateMarkers = '\u767d\u68e0|\u6708\u589f|\u5f26\u6708|\u6c88\u8fe2|\u53f6\u6f84\u5fc3|\u0045CR-Y-418|\u005215-C1|\u828a\u6865\u57ce|\u9752\u82a6\u652f\u7ebf'
$scriptCount = 0
$jsonCount = 0
foreach ($file in $files) {
    $relative = $file.FullName.Substring($root.Length).TrimStart('\','/')
    if ($relative -match '(^|[\\/])(当前周目|历史归档|版本记录|维护备份|重建提示词|待提交|已提交|待派发|回执|反馈|小说正文|世界快报|世界公告|备份)([\\/]|$)') { $errors.Add("混入游玩产物路径：$relative") }
    if ($file.Extension -notin @('.md','.json','.ps1','.svg') -and $file.Name -notin @('.gitignore','.gitattributes')) { $errors.Add("未登记文件类型：$relative"); continue }
    $text = Get-Content -LiteralPath $file.FullName -Raw -Encoding UTF8
    if ($text -match $privateMarkers) { $errors.Add("检测到个人游玩标记：$relative") }
    if ($text -match '(?i)[A-Z]:\\(?:Novels|Project|Users|DSHNovels)\\') { $errors.Add("检测到本机绝对路径：$relative") }
    if ($file.Extension -eq '.json') {
        try { $null = $text | ConvertFrom-Json; $jsonCount++ } catch { $errors.Add("JSON 解析失败：$relative") }
    }
    if ($file.Extension -eq '.ps1') {
        $tokens = $null; $parseErrors = $null
        $null = [Management.Automation.Language.Parser]::ParseFile($file.FullName,[ref]$tokens,[ref]$parseErrors)
        foreach ($parseError in @($parseErrors)) { $errors.Add("PowerShell 语法错误：$relative / $($parseError.Message)") }
        $scriptCount++
    }
}
$state = Get-Content -LiteralPath (Join-Path $root '新局模板\当前状态.json') -Raw -Encoding UTF8 | ConvertFrom-Json
if ($state.initializationStatus -ne 'pending' -or [int]$state.currentRound -ne 0 -or [int]$state.nextRound -ne 1) { $errors.Add('新局模板必须是 pending、第0/1回合的初始化结构。') }
if (@($state.completedSummary).Count -ne 0 -or @($state.publicFacts).Count -ne 0) { $errors.Add('模板当前状态包含已发生事实。') }
foreach ($spec in @(
    @{Path='Agent配置.json';Field=''},
    @{Path='临时角色配置.json';Field='characters'},
    @{Path='交互\回合记录.json';Field='rounds'},
    @{Path='交互\提交记录.json';Field='commits'},
    @{Path='交互\提交记录.json';Field='repairs'},
    @{Path='交互\会话登记.json';Field='sessions'},
    @{Path='交互\消息账本.json';Field='messages'},
    @{Path='交互\后台计划.json';Field='plans'},
    @{Path='交互\时间轴锚点.json';Field='anchors'}
)) {
    $data = Get-Content -LiteralPath (Join-Path $root ("新局模板\"+$spec.Path)) -Raw -Encoding UTF8 | ConvertFrom-Json
    $items = if ($spec.Field) { @($data.($spec.Field)) } else { @($data | ForEach-Object { $_ }) }
    if ($items.Count -ne 0) { $errors.Add("空白模板混入登记或历史数据：$($spec.Path) / $($spec.Field)") }
}
$plan = Get-Content -LiteralPath (Join-Path $root '新局模板\交互\当前任务计划.json') -Raw -Encoding UTF8 | ConvertFrom-Json
if ($plan.status -ne 'awaiting_player' -or @($plan.participants).Count -ne 0 -or $plan.protagonistAuthorization.verbatimInput) { $errors.Add('模板不能包含封存行动、玩家原话或涉事方。') }
$scene = Get-Content -LiteralPath (Join-Path $root '新局模板\交互\当前场景续接.json') -Raw -Encoding UTF8 | ConvertFrom-Json
if ($scene.sceneId -or $scene.worldClock -or $scene.location -or @($scene.participantContinuations).Count -ne 0) { $errors.Add('模板混入实际场景续接。') }
$world = Get-Content -LiteralPath (Join-Path $root '世界设定包\斗罗第三部\世界书\斗罗大陆_RP世界书_1-3部高层设定_恋爱系统版.json') -Raw -Encoding UTF8 | ConvertFrom-Json
$uids = @($world.entries.PSObject.Properties | ForEach-Object { $_.Value.uid })
if ($uids.Count -eq 0 -or @($uids | Sort-Object -Unique).Count -ne $uids.Count) { $errors.Add('世界书没有有效条目或UID重复。') }
$ignore = Get-Content -LiteralPath (Join-Path $root '.gitignore') -Raw -Encoding UTF8
if ($ignore -notmatch '(?m)^/本地周目/$') { $errors.Add('缺少私人周目目录忽略规则。') }
if ($errors.Count -gt 0) { throw ("提交包检查失败：" + [Environment]::NewLine + ($errors -join [Environment]::NewLine)) }
Write-Output "提交包检查通过：$($files.Count) 份文件、$scriptCount 份脚本、$jsonCount 份JSON、$($uids.Count) 条世界书；模板为空，未检出已知个人游玩标记或本机恢复路径。"

