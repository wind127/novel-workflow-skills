#Requires -Version 7.2
<#
.SYNOPSIS
    Check a model-only study with two opposite display orders. Source 1 is the baseline.
    Anonymous packs must come from new-blind-read.ps1. Do not send the whole study to judges.
#>
param(
    [Parameter(Mandatory)][string]$Directory,
    [switch]$PrepareReverse,
    [switch]$Json
)
$ErrorActionPreference = 'Stop'
$root = (Get-Item -LiteralPath $Directory).FullName
$cases = @(Get-Content -Raw -LiteralPath "$root/cases.json" -Encoding utf8 | ConvertFrom-Json)
$ids = @{}
foreach ($case in $cases) {
    if ($case.id -cnotmatch '^[A-Za-z0-9_-]+$' -or $ids.ContainsKey($case.id)) {
        throw "题号非法或重复：$($case.id)"
    }
    $ids[$case.id] = $true
}
if (-not $ids.Count) { throw '缺少题目' }
$votes = @{pairs=@{};reverse=@{}}
if (-not $PrepareReverse -and (Test-Path -LiteralPath "$root/reviews")) {
    foreach ($file in Get-ChildItem -LiteralPath "$root/reviews" -File -Filter '*.json') {
        if ($file.BaseName -cnotmatch '^.+-(pairs|reverse)$') { throw "未知票组：$($file.Name)" }
        $group = $Matches[1]
        foreach ($vote in (Get-Content -Raw -LiteralPath $file.FullName -Encoding utf8 | ConvertFrom-Json)) {
            if (-not $ids.ContainsKey([string]$vote.id) -or $votes[$group].ContainsKey($vote.id)) {
                throw "未知题号或重复投票：$($vote.id)"
            }
            if ($vote.choice -cnotin @('A','B','tie','neither') -or
                $vote.evidence -isnot [string] -or -not $vote.evidence.Trim()) {
                throw "选择或证据无效：$($vote.id)"
            }
            $votes[$group][$vote.id] = $vote.choice
        }
    }
}
$score = [ordered]@{baseline=0;candidate=0;tie=0;neither=0;split=0;pending=0}
$bundles = @{}
$rows = foreach ($case in $cases) {
    $id = $case.id
    $folder = "$root/pairs/$id"
    $mirror = "$root/reverse/$id/reader"
    $key = Get-Content -Raw -LiteralPath "$folder/key.json" -Encoding utf8 | ConvertFrom-Json
    if ($key.caseId -cne $id -or -not $key.bundle -or $bundles.ContainsKey($key.bundle) -or
        ($key.entries.label -join ',') -cne 'A,B' -or
        (($key.entries.sourceIndex | Sort-Object) -join ',') -ne '1,2' -or
        $key.entries[0].sha256 -eq $key.entries[1].sha256) { throw "匿名包错绑：$id" }
    $bundles[$key.bundle] = $true
    $map = @{}
    foreach ($entry in $key.entries) {
        $label = $entry.label
        $swap = if ($label -eq 'A') { 'B' } else { 'A' }
        $src = "$folder/reader/$label.md"
        $dst = "$mirror/$swap.md"
        if ((Get-FileHash -LiteralPath $src -Algorithm SHA256).Hash -ne $entry.sha256) { throw "原稿漂移：$id $label" }
        if ($PrepareReverse) {
            if (-not (Test-Path -LiteralPath $mirror)) { $null = New-Item -ItemType Directory -Path $mirror }
            [IO.File]::Copy($src, $dst, $false)
        }
        if ((Get-FileHash -LiteralPath $dst -Algorithm SHA256).Hash -ne $entry.sha256) { throw "反序稿漂移：$id $swap" }
        $value = if ($entry.sourceIndex -eq 1) { 'baseline' } else { 'candidate' }
        $map["pairs-$label"] = $value
        $map["reverse-$swap"] = $value
    }
    $decoded = foreach ($group in 'pairs','reverse') {
        $pick = $votes[$group][$id]
        if (-not $pick) { 'pending' }
        elseif ($pick -in @('tie','neither')) { $pick }
        else { $map["$group-$pick"] }
    }
    $outcome = if ($decoded -contains 'pending') { 'pending' }
               elseif ($decoded[0] -eq $decoded[1]) { $decoded[0] }
               else { 'split' }
    $score[$outcome]++
    [pscustomobject]@{id=$id; first=$decoded[0]; reversed=$decoded[1]; result=$outcome}
}
$summary = [pscustomobject]@{
    reader='model'; total=$ids.Count; complete=($score.pending -eq 0)
    counts=$score; cases=@($rows)
}
if ($Json) { $summary | ConvertTo-Json -Depth 6 } else { $summary }
