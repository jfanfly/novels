$ErrorActionPreference = 'Stop'

# 读取一份 Agent 清单文件，兼容两种形态：
#   1) 裸数组：Agent配置.json
#   2) 带 characters 字段的对象：临时角色配置.json
function Read-AgentConfigFile {
    param([Parameter(Mandatory=$true)][string]$Path)
    if (-not (Test-Path -LiteralPath $Path)) { return @() }
    $raw = Get-Content -LiteralPath $Path -Raw -Encoding UTF8
    if ([string]::IsNullOrWhiteSpace($raw)) { return @() }
    $data = $raw | ConvertFrom-Json
    if ($null -eq $data) { return @() }
    $names = @($data.PSObject.Properties.Name)
    $list = if ($names -contains 'characters') { @($data.characters) }
            elseif ($names -contains 'agents') { @($data.agents) }
            else { @($data | ForEach-Object { $_ }) }
    return @($list | Where-Object { $_ -and -not [string]::IsNullOrWhiteSpace([string]$_.name) })
}

# 返回本局全部可派发主体：Faction = 常驻势力；Temporary = 临时角色；All = 并集。
function Get-AgentConfiguration {
    param([Parameter(Mandatory=$true)][string]$ProjectRoot)
    $faction = @(Read-AgentConfigFile -Path (Join-Path $ProjectRoot 'Agent配置.json'))
    $temporary = @(Read-AgentConfigFile -Path (Join-Path $ProjectRoot '临时角色配置.json') |
        Where-Object { [string]$_.status -eq 'open' })
    return [pscustomobject]@{
        Faction   = $faction
        Temporary = $temporary
        All       = @($faction + $temporary)
    }
}

# 只要名字清单时用这个，避免各处重复解包。
function Get-DispatchableAgentNames {
    param([Parameter(Mandatory=$true)][string]$ProjectRoot)
    return @((Get-AgentConfiguration -ProjectRoot $ProjectRoot).All | ForEach-Object { [string]$_.name })
}
