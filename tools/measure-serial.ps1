#Requires -Version 7.2
<#
.SYNOPSIS
    Scan drafts, freeze windows, or validate reader evidence. Local files only.
#>
[CmdletBinding(DefaultParameterSetName='Scan')]
param(
    [Parameter(Mandatory,ParameterSetName='Scan')]
    [Parameter(Mandatory,ParameterSetName='Prepare')][string]$Drafts,
    [Parameter(Mandatory,ParameterSetName='Prepare')][string]$Windows,
    [Parameter(Mandatory,ParameterSetName='Prepare')]
    [Parameter(Mandatory,ParameterSetName='Read')][string]$Directory,
    [Parameter(Mandatory,ParameterSetName='Read')][ValidateSet('model','self','human')][string]$Reader,
    [Parameter(ParameterSetName='Scan')][ValidateRange(0,10000000)][int]$MinChars=0,
    [Parameter(ParameterSetName='Scan')][ValidateRange(0,10000000)][int]$MaxChars=0,
    [switch]$Json
)
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot '../skills/novel-chapter-pipeline/scripts/project-config.ps1')
Set-StrictMode -Version Latest
$dimensions = @('pull','agency','voice','payoff','continuity')

function Write-StudyResult($Object) {
    if ($Json) { ConvertTo-Json -Depth 12 -InputObject $Object }
    else { $Object }
}
function Read-StudyJson([string]$Path) {
    $raw = [IO.File]::ReadAllText($Path, [Text.UTF8Encoding]::new($false,$true))
    if (-not $raw.TrimStart().StartsWith('[')) { throw "需要 JSON 数组 $Path" }
    $raw | ConvertFrom-Json
}
function Test-TextValue($Value) {
    return ($Value -is [string] -and -not [string]::IsNullOrWhiteSpace($Value))
}
function Assert-Integer($Value) {
    if ($Value -isnot [int] -and $Value -isnot [long]) { throw "需要整数，收到 $Value" }
}
function Read-ChapterSet([string]$Root) {
    $result = @{}
    foreach ($file in Get-ChildItem -LiteralPath $Root -File -Filter '*.md') {
        if ($file.Name -cnotmatch '^第([1-9][0-9]*)章_(.+)\.md$') { throw "稿名错误 $($file.Name)" }
        $n = [int]$Matches[1]
        $title = $Matches[2]
        if ($result.ContainsKey($n)) { throw "重复章号 $n" }
        $bytes = [IO.File]::ReadAllBytes($file.FullName)
        $sha = [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($bytes))
        $raw = [Text.UTF8Encoding]::new($false,$true).GetString($bytes).TrimStart([char]0xfeff)
        $parts = $raw -split '\r?\n',2
        if ($parts.Count -lt 2 -or -not $parts[1].Trim() -or
            $parts[0].TrimEnd() -cnotmatch '^#\s+第(\d+|[一二三四五六七八九十百千万〇零两]+)章\s+(.+)$' -or
            $Matches[2] -cne $title -or (ConvertFrom-NovelChineseNumber -Text $Matches[1]) -ne $n) {
            throw "章名或正文无效 $($file.Name)"
        }
        $body = $parts[1].Trim()
        $result[$n] = [pscustomobject]@{
            chapter=$n; name=$file.Name; sha256=$sha; file=$file.FullName
            body=$body; chars=($body -replace '\s','').Length
        }
    }
    if (-not $result.Count) { throw "没有章节 $Root" }
    return $result
}
function Get-WindowNumbers([string]$Spec, $Chapters) {
    $previous = 0
    foreach ($range in $Spec.Split(',')) {
        if ($range.Trim() -notmatch '^([1-9][0-9]*)-([1-9][0-9]*)$') { throw "无效选段 $range" }
        $a = [int]$Matches[1]
        $b = [int]$Matches[2]
        if ($a -le $previous -or $a -gt $b -or ($b-$a) -ge $Chapters.Count) {
            throw "选段倒序、重叠或缺章 $range"
        }
        $previous = $b
        $files = @(foreach ($n in $a..$b) {
            if (-not $Chapters.ContainsKey($n)) { throw "选段缺章 $n" }
            $Chapters[$n] | Select-Object chapter,name,sha256
        })
        $hashes = [Text.Encoding]::ASCII.GetBytes(($files.sha256 -join ','))
        $digest = [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($hashes))
        [pscustomobject]@{from=$a;to=$b;windowHash=$digest;files=$files}
    }
}
function Get-SerialScan($Chapters) {
    $numbers = @($Chapters.Keys | Sort-Object)
    if ($numbers[-1]-$numbers[0]+1 -ne $numbers.Count) { throw '章序断开' }
    if ($MaxChars -and $MinChars -gt $MaxChars) { throw '字数区间无效' }
    $seen = [Collections.Generic.Dictionary[string,string]]::new([StringComparer]::Ordinal)
    $echo = [Collections.Generic.List[object]]::new()
    $freq = @{}
    $rows = @(foreach ($n in $numbers) {
        $item = $Chapters[$n]
        $p = 0; $brief = 0
        foreach ($line in $item.body -split '\r?\n') {
            $s = $line -replace '\s',''
            if (-not $s) { continue }
            $p++
            if ($s.Length -le 12) { $brief++ }
            if ($s.Length -ge 35) {
                if ($seen.ContainsKey($s)) {
                    $echo.Add([pscustomobject]@{first=$seen[$s];again="$n/$p";length=$s.Length})
                } else { $seen.Add($s,"$n/$p") }
            }
            # Report recurring clauses without marking a refrain as an automatic error.
            foreach ($phrase in $s -split '[^\p{L}\p{N}]+') {
                if ($phrase.Length -lt 6 -or $phrase.Length -gt 18) { continue }
                if (-not $freq.ContainsKey($phrase)) { $freq[$phrase]=[Collections.Generic.HashSet[int]]::new() }
                $null = $freq[$phrase].Add($n)
            }
        }
        [pscustomobject]@{chapter=$n;chars=$item.chars;paragraphs=$p;shortLines=$brief
            outside=($item.chars -lt $MinChars -or ($MaxChars -gt 0 -and $item.chars -gt $MaxChars))
            sha256=$item.sha256}
    })
    $repeated = @(foreach ($phrase in $freq.Keys) {
        if ($freq[$phrase].Count -ge 3) {
            [pscustomobject]@{phrase=$phrase;count=$freq[$phrase].Count;chapters=@($freq[$phrase] | Sort-Object)}
        }
    })
    $stats = $rows | Measure-Object chars -Minimum -Maximum -Sum -Average
    [pscustomobject]@{
        mode='scan'; chapters=$rows.Count; chars=[long]$stats.Sum; average=[math]::Round($stats.Average,1)
        shortest=$stats.Minimum;longest=$stats.Maximum;outside=@($rows|Where-Object outside|ForEach-Object chapter)
        duplicateParagraphs=$echo.ToArray(); recurring=@($repeated|Sort-Object @{Expression='count';Descending=$true},phrase|Select-Object -First 20)
        rows=$rows
    }
}

if ($PSCmdlet.ParameterSetName -ne 'Read') {
    $chapters = Read-ChapterSet $Drafts
    if ($PSCmdlet.ParameterSetName -eq 'Scan') {
        Write-StudyResult (Get-SerialScan $chapters)
        return
    }
    $groups = @(Get-WindowNumbers $Windows $chapters)
    if (Test-Path -LiteralPath $Directory) { throw '评测目录已存在' }
    $root = (New-Item -ItemType Directory -Path $Directory).FullName
    $null = New-Item -ItemType Directory -Path "$root/reader","$root/reviews"
    foreach ($group in $groups) {
        foreach ($file in $group.files) {
            $dest = Join-Path "$root/reader" $file.name
            [IO.File]::Copy($chapters[$file.chapter].file,$dest,$false)
            if ((Get-FileHash -LiteralPath $dest).Hash -cne $file.sha256) { throw '冻结期间原稿变动，请另建新轮次' }
        }
    }
    ConvertTo-Json -Depth 6 -InputObject $groups | Set-Content -LiteralPath "$root/windows.json" -Encoding utf8
    $template = @(foreach ($group in $groups) {
        $scores = [ordered]@{}
        $basis = [ordered]@{}
        foreach ($d in $dimensions) { $scores[$d]=$null; $basis[$d]='' }
        [ordered]@{from=$group.from;to=$group.to;windowHash=$group.windowHash;reader='';reviewer=''
            scores=$scores;basis=$basis;keep=[ordered]@{chapter=$null;quote='';note=''}
            pause=$null;next='';fix=''}
    })
    ConvertTo-Json -Depth 6 -InputObject $template | Set-Content -LiteralPath "$root/review-template.json" -Encoding utf8
    Write-StudyResult ([pscustomobject]@{mode='prepare';windows=$groups.Count;chapters=@($groups.files).Count})
    return
}

function Assert-TextAnchor($Anchor, $Group, $Chapters) {
    Assert-Integer $Anchor.chapter
    $n = [int]$Anchor.chapter
    if ($n -lt $Group.from -or $n -gt $Group.to -or
        -not (Test-TextValue $Anchor.note) -or -not (Test-TextValue $Anchor.quote) -or
        $Anchor.quote.Trim().Length -lt 8 -or $Anchor.quote.Length -gt 60 -or
        -not $Chapters[$n].body.Contains($Anchor.quote,[StringComparison]::Ordinal)) {
        throw "评语引用不在指定章节或缺少理由 $n"
    }
}

$root = (Get-Item -LiteralPath $Directory).FullName
$chapters = Read-ChapterSet "$root/reader"
$groups = @(Read-StudyJson "$root/windows.json")
if (-not $groups.Count) { throw '缺少选段清单' }
$ranges = @(foreach ($group in $groups) {
    Assert-Integer $group.from
    Assert-Integer $group.to
    "$($group.from)-$($group.to)"
})
$expected = @(Get-WindowNumbers ($ranges -join ',') $chapters)
if (@($expected.files).Count -ne $chapters.Count) { throw '匿名包混入未登记章节' }
$index = @{}
for ($i=0;$i -lt $groups.Count;$i++) {
    $group = $groups[$i]
    if ($group.windowHash -isnot [string] -or $group.windowHash -cne $expected[$i].windowHash) { throw '选段哈希不符' }
    if ($group.files -isnot [array] -or $group.files.Count -ne $expected[$i].files.Count) { throw '选段章数不符' }
    for ($j=0;$j -lt $group.files.Count;$j++) {
        $a = $group.files[$j]
        $b = $expected[$i].files[$j]
        Assert-Integer $a.chapter
        if ($a.name -isnot [string] -or $a.sha256 -isnot [string] -or
            $a.chapter -ne $b.chapter -or $a.name -cne $b.name -or $a.sha256 -cne $b.sha256) {
            throw "选段版本或顺序变化 $($b.chapter)"
        }
    }
    $index[$ranges[$i]]=$group
}
$seenVotes = @{}
$reviews = @()
foreach ($file in Get-ChildItem -LiteralPath "$root/reviews" -File -Filter '*.json' | Sort-Object Name) {
    foreach ($review in @(Read-StudyJson $file.FullName)) {
        Assert-Integer $review.from
        Assert-Integer $review.to
        $id = "$($review.from)-$($review.to)"
        if (-not $index.ContainsKey($id) -or $review.reader -isnot [string] -or $review.reader -cnotin @('human','self','model') -or
            -not (Test-TextValue $review.reviewer) -or $review.reviewer -cnotmatch '^[A-Za-z0-9_-]{1,64}$') {
            throw "未知分组或无效读者 $id"
        }
        if ($review.windowHash -isnot [string] -or $review.windowHash -cne $index[$id].windowHash) {
            throw "评语对应的选段已变化 $id"
        }
        $key = "$($review.reader)/$($review.reviewer)/$id"
        if ($seenVotes.ContainsKey($key)) { throw "同一读者重复评读 $key" }
        $seenVotes[$key]=$true
        foreach ($d in $dimensions) {
            $value = $review.scores.$d
            Assert-Integer $value
            if ($value -lt 0 -or $value -gt 3 -or -not (Test-TextValue $review.basis.$d)) {
                throw "分数超界或缺少该维度依据 $key $d"
            }
        }
        if (-not (Test-TextValue $review.fix) -or -not (Test-TextValue $review.next)) { throw "缺少修订或追读描述 $key" }
        Assert-TextAnchor $review.keep $index[$id] $chapters
        if ($null -ne $review.pause) { Assert-TextAnchor $review.pause $index[$id] $chapters }
        if ($review.reader -eq $Reader) { $reviews += $review }
    }
}
# One row per window. Repeated ratings of the same passage never create more writing samples.
$rows = @(foreach ($group in $groups) {
    $v = @($reviews | Where-Object { $_.from -eq $group.from -and $_.to -eq $group.to })
    $dist = [ordered]@{}
    foreach ($d in $dimensions) {
        $buckets = @(0,0,0,0)
        foreach ($r in $v) { $buckets[$r.scores.$d]++ }
        $dist[$d] = if ($v.Count) { ,$buckets } else { $null }
    }
    $pauses = @($v | Where-Object { $null -ne $_.pause } | ForEach-Object { $_.pause.chapter })
    [pscustomobject]@{from=$group.from;to=$group.to;reviews=$v.Count;distribution=$dist
        firstPauseChapters=$pauses;noPause=$v.Count-$pauses.Count}
})
$pending = @($rows | Where-Object { -not $_.reviews } | ForEach-Object { "$($_.from)-$($_.to)" })
Write-StudyResult ([pscustomobject]@{
    mode='read';reader=$Reader.ToLowerInvariant();windows=$groups.Count;reviews=$reviews.Count
    readers=@($reviews | ForEach-Object reviewer | Sort-Object -Unique).Count
    complete=($pending.Count -eq 0);pending=$pending;rows=$rows
})
