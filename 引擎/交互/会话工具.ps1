$ErrorActionPreference = 'Stop'

function Get-AgentScopeSha256 {
    param(
        [Parameter(Mandatory=$true)]$AgentConfig
    )

    $promptPrivateFiles = if ($AgentConfig.PSObject.Properties.Name -contains 'promptPrivateFiles' -and @($AgentConfig.promptPrivateFiles).Count -gt 0) {
        @($AgentConfig.promptPrivateFiles | Sort-Object)
    } else {
        @($AgentConfig.privateFiles | Sort-Object)
    }
    $levels = if ($AgentConfig.PSObject.Properties.Name -contains 'promptKnowledgeLevels') {
        @($AgentConfig.promptKnowledgeLevels | Sort-Object)
    } else {
        @()
    }
    $activeUids = if ($AgentConfig.PSObject.Properties.Name -contains 'activeUids') {
        @($AgentConfig.activeUids | ForEach-Object { [int]$_ } | Sort-Object)
    } else {
        @()
    }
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
