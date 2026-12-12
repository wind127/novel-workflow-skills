#Requires -Version 7.2
param(
    [Parameter(Mandatory)][string]$Directory,
    [switch]$Json
)

$ErrorActionPreference = 'Stop'
$cases = Get-Content -LiteralPath (Join-Path $PSScriptRoot '../benchmarks/cases.json') -Raw -Encoding utf8 | ConvertFrom-Json
$root = (Get-Item -LiteralPath $Directory).FullName
$counts = [ordered]@{wins=0; losses=0; ties=0; neither=0}
$seen = @{}
$pending = @()
foreach ($case in $cases) {
    $folder = Join-Path $root $case.id
    if (-not (Test-Path -LiteralPath $folder)) { $pending += $case.id; continue }
    $key = Get-Content -LiteralPath (Join-Path $folder 'key.json') -Raw -Encoding utf8 | ConvertFrom-Json
    $reader = Join-Path $folder 'reader'
    $vote = Get-Content -LiteralPath (Join-Path $reader 'vote.json') -Raw -Encoding utf8 | ConvertFrom-Json
    if ($case.id -cne $key.caseId -or -not $key.bundle -or $vote.bundle -cne $key.bundle -or $seen.ContainsKey($key.bundle)) {
        throw "编号错绑或重复票：$($case.id)"
    }
    $seen[$key.bundle] = $true
    if (($key.entries.label -join ',') -cne 'A,B' -or (($key.entries.sourceIndex | Sort-Object) -join ',') -ne '1,2') {
        throw "需要一对旧稿与新稿：$($case.id)"
    }
    foreach ($entry in $key.entries) {
        $path = Join-Path $reader ($entry.label + '.md')
        if ((Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash -ne $entry.sha256) { throw "盲读正文漂移：$($case.id)" }
    }
    if ($vote.reader -notin @('','self','model','human')) { throw "未知评读身份：$($case.id)" }
    if ($vote.reader -ne 'human' -or -not $vote.choice) { $pending += $case.id; continue }
    if (-not ([string]$vote.evidence).Trim()) { throw "缺少正文证据：$($case.id)" }
    if ($vote.choice -eq 'tie') { $counts.ties++ }
    elseif ($vote.choice -eq 'neither') { $counts.neither++ }
    elseif ($vote.choice -in @('A','B')) {
        $pick = $key.entries | Where-Object label -eq $vote.choice
        if ($pick.sourceIndex -eq 2) { $counts.wins++ } else { $counts.losses++ }
    }
    else { throw "无效选项：$($case.id)" }
}

$human = $cases.Count - $pending.Count
$rate = if ($human -gt 0) { $counts.wins / $human } else { $null }
$summary = [pscustomobject]@{
    total=$cases.Count; human=$human; wins=$counts.wins; losses=$counts.losses
    ties=$counts.ties; neither=$counts.neither; winRate=$rate
    complete=($human -eq $cases.Count); targetMet=($human -eq $cases.Count -and $rate -ge 0.75)
    pending=$pending
}
if ($Json) { $summary | ConvertTo-Json } else { $summary }
