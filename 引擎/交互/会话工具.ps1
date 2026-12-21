$ErrorActionPreference = 'Stop'

# 与提示词生成共享默认值。保留配置顺序，计算指纹时再排序。
function Get-EffectiveAgentScope {
    param([Parameter(Mandatory)]$AgentConfig)
    $names = $AgentConfig.PSObject.Properties.Name
    $files = @($AgentConfig.privateFiles)
    if ($names -contains 'promptPrivateFiles' -and @($AgentConfig.promptPrivateFiles).Count -gt 0) {
        $files = @($AgentConfig.promptPrivateFiles)
    }
    $levels = @()
    if ($names -contains 'promptKnowledgeLevels') { $levels = @($AgentConfig.promptKnowledgeLevels) }
    $uids = @($AgentConfig.uids | ForEach-Object { [int]$_ })
    $active = $uids
    if ($names -contains 'activeUids') {
        if ($null -eq $AgentConfig.activeUids) { throw 'activeUids 不能为 null。' }
        $active = @($AgentConfig.activeUids | ForEach-Object { [int]$_ })
    }
    foreach ($uid in $active) {
        if ($uids -notcontains $uid) { throw "activeUids 超出授权 UID：$($AgentConfig.name) / $uid" }
    }
    $ids = @()
    if ($AgentConfig.type -eq 'temporary' -or $names -contains 'characterIds') {
        $ids = @($AgentConfig.characterIds)
        if (!$ids.Count -or @($ids | Where-Object { [string]::IsNullOrWhiteSpace($_) }).Count -or
            @($ids | Sort-Object -Unique).Count -ne $ids.Count) { throw "角色身份缺失或重复：$($AgentConfig.name)" }
    }
    [pscustomobject]@{
        privateFiles = $files
        activeUids = $active
        characterIds = $ids
        knowledgeLevels = $levels
    }
}

function Get-AgentScopeSha256 {
    param([Parameter(Mandatory)]$AgentConfig)
    $effective = Get-EffectiveAgentScope $AgentConfig
    # 维持已有常驻势力的字段顺序与单文件表示。空 UID 集合显式序列化为 []。
    $promptPrivateFiles = $effective.privateFiles | Sort-Object
    $levels = $effective.knowledgeLevels | Sort-Object
    $activeUids = @($effective.activeUids | Sort-Object)
    if ($activeUids.Count -eq 1) { $activeUids = $activeUids[0] }
    $allUids = @($AgentConfig.uids | ForEach-Object { [int]$_ } | Sort-Object)
    $scope = [ordered]@{
        agent = [string]$AgentConfig.name
        type = [string]$AgentConfig.type
        multiOrg = [bool]$AgentConfig.multiOrg
        promptPrivateFiles = $promptPrivateFiles
        promptKnowledgeLevels = $levels
        activeUids = $activeUids
        uids = $allUids
    }
    if ($effective.characterIds.Count) {
        $scope.characterIds = @($effective.characterIds | Sort-Object)
    }
    $json = $scope | ConvertTo-Json -Depth 8 -Compress
    $bytes = [System.Text.Encoding]::UTF8.GetBytes($json)
    $sha = [System.Security.Cryptography.SHA256]::Create()
    try {
        return ([System.BitConverter]::ToString($sha.ComputeHash($bytes))).Replace('-', '')
    } finally {
        $sha.Dispose()
    }
}

function Test-ReusableAgentSession {
    param(
        [Parameter(Mandatory=$true)]$Session,
        [Parameter(Mandatory=$true)][string]$AgentName,
        [Parameter(Mandatory=$true)][int]$Epoch,
        [Parameter(Mandatory=$true)][string]$ScopeSha256
    )

    return (
        [string]$Session.agent -eq $AgentName -and
        [string]$Session.state -eq 'active' -and
        [int]$Session.epoch -eq $Epoch -and
        [string]$Session.contextMode -eq 'isolated' -and
        [string]$Session.scopeSha256 -eq $ScopeSha256
    )
}
