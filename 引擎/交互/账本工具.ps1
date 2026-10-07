function ConvertTo-WorldMinute([string]$Clock) {
    $match = [regex]::Match($Clock, '^世界日序\s*(\d+)，(?:上午|下午)(\d{1,2}):(\d{2})$')
    if (-not $match.Success) { throw "世界时钟格式无效：$Clock" }
    $day = [int]$match.Groups[1].Value
    $hour = [int]$match.Groups[2].Value
    $minute = [int]$match.Groups[3].Value
    if ($day -lt 0 -or $hour -gt 23 -or $minute -gt 59) { throw "世界时钟数值无效：$Clock" }
    return ($day * 1440 + $hour * 60 + $minute)
}

function Read-InteractionJson([string]$Path, [string]$Collection) {
    $data = Get-Content -LiteralPath $Path -Raw -Encoding UTF8 | ConvertFrom-Json
    if ([int]$data.schemaVersion -ne 1 -or -not ($data.PSObject.Properties.Name -contains $Collection)) {
        throw "账本格式无效：$Path"
    }
    return $data
}

function Save-InteractionJson([string]$Path, [object]$Data) {
    $json = $Data | ConvertTo-Json -Depth 20
    [System.IO.File]::WriteAllText($Path, $json + "`n", [System.Text.UTF8Encoding]::new($false))
}
