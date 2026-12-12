#!/usr/bin/env pwsh
<#
.SYNOPSIS
    比较章节草稿与已读取参考样本的结构性文风指标。
.PARAMETER DraftPath
    单个 Markdown 或纯文本章节文件。
.PARAMETER ReferencePath
    文风参考文本。
.PARAMETER SampleRanges
    参考文本的一组 1-based 闭区间，例如 "1-105,723-839"。
.PARAMETER Json
    输出 JSON。
#>

param(
    [Parameter(Mandatory = $true)]
    [string]$DraftPath,
    [Parameter(Mandatory = $true)]
    [string]$ReferencePath,
    [Parameter(Mandatory = $true)]
    [string]$SampleRanges,
    [switch]$Json
)

$ErrorActionPreference = 'Stop'

if (-not (Test-Path -LiteralPath $DraftPath -PathType Leaf)) {
    throw "草稿文件不存在: $DraftPath"
}
if (-not (Test-Path -LiteralPath $ReferencePath -PathType Leaf)) {
    throw "参考文件不存在: $ReferencePath"
}

function Get-ProseMetrics {
    param([string]$Text)

    $normalized = $Text -replace "`r`n", "`n"
    $paragraphs = @($normalized -split "`n\s*`n" | Where-Object { $_.Trim().Length -gt 0 })
    $visibleChars = ($normalized -replace '\s', '').Length
    $shortParagraphs = @($paragraphs | Where-Object { (($_ -replace '\s', '').Length) -le 20 }).Count
    $sentences = @((($normalized -replace '[“”"「」『』]', '') -replace '\s', '') -split '[。！？!?]' | Where-Object { $_.Length -gt 0 })
    $dialogueStarts = ([regex]::Matches($normalized, '[“「]')).Count
    $questions = ([regex]::Matches($normalized, '[？?]')).Count
    $exclamations = ([regex]::Matches($normalized, '[！!]')).Count

    $averageParagraph = if ($paragraphs.Count) { [math]::Round($visibleChars / $paragraphs.Count, 1) } else { 0 }
    $shortParagraphPct = if ($paragraphs.Count) { [math]::Round(100 * $shortParagraphs / $paragraphs.Count, 1) } else { 0 }
    $averageSentence = if ($sentences.Count) { [math]::Round(($sentences | Measure-Object Length -Average).Average, 1) } else { 0 }
    $maximumSentence = if ($sentences.Count) { ($sentences | Measure-Object Length -Maximum).Maximum } else { 0 }
    $perThousandDivisor = if ($visibleChars) { $visibleChars / 1000 } else { 1 }

    [PSCustomObject]@{
        CharCount          = $visibleChars
        ParagraphCount     = $paragraphs.Count
        AvgParagraph       = $averageParagraph
        ShortParagraphPct  = $shortParagraphPct
        AvgSentence        = $averageSentence
        MaxSentence        = $maximumSentence
        DialogueStartsPer1k = [math]::Round($dialogueStarts / $perThousandDivisor, 1)
        QuestionsPer1k     = [math]::Round($questions / $perThousandDivisor, 1)
        ExclamationsPer1k  = [math]::Round($exclamations / $perThousandDivisor, 1)
    }
}

$draftText = Get-Content -Raw -Encoding UTF8 -LiteralPath $DraftPath
$draftLines = $draftText -split "\r?\n"
if ($draftLines.Count -gt 0 -and $draftLines[0].Trim() -match '^#\s+') {
    $draftText = ($draftLines | Select-Object -Skip 1) -join "`n"
}

$referenceLines = @(Get-Content -Encoding UTF8 -LiteralPath $ReferencePath)
$sampleParts = @()
$normalizedRanges = @()

foreach ($rangeText in ($SampleRanges -split ',')) {
    $trimmed = $rangeText.Trim()
    if ($trimmed -notmatch '^(\d+)-(\d+)$') {
        throw "无效样本范围 '$trimmed'，应为 起始行-结束行"
    }
    $start = [int]$Matches[1]
    $end = [int]$Matches[2]
    if ($start -lt 1 -or $end -lt $start -or $end -gt $referenceLines.Count) {
        throw "样本范围越界 '$trimmed'，参考文件共 $($referenceLines.Count) 行"
    }
    $sampleParts += (($referenceLines[($start - 1)..($end - 1)]) -join "`n")
    $normalizedRanges += $trimmed
}

$sampleText = $sampleParts -join "`n`n"
$draftMetrics = Get-ProseMetrics -Text $draftText
$sampleMetrics = Get-ProseMetrics -Text $sampleText
$avgParagraphRatio = if ($sampleMetrics.AvgParagraph) { [math]::Round($draftMetrics.AvgParagraph / $sampleMetrics.AvgParagraph, 2) } else { 0 }
$shortParagraphDelta = [math]::Round($draftMetrics.ShortParagraphPct - $sampleMetrics.ShortParagraphPct, 1)
$signals = @()

if ($avgParagraphRatio -lt 0.65) {
    $signals += "平均段落仅为样本的 $avgParagraphRatio 倍：检查叙事单元是否被拆碎"
}
elseif ($avgParagraphRatio -gt 1.60) {
    $signals += "平均段落为样本的 $avgParagraphRatio 倍：检查段落是否过度堆叠"
}
if ($shortParagraphDelta -gt 20) {
    $signals += "短段占比较样本高 $shortParagraphDelta 个百分点：检查是否滥用单句段"
}

$result = [PSCustomObject]@{
    DraftPath             = (Resolve-Path -LiteralPath $DraftPath).Path
    ReferencePath         = (Resolve-Path -LiteralPath $ReferencePath).Path
    SampleRanges          = $normalizedRanges -join ','
    Draft                 = $draftMetrics
    Sample                = $sampleMetrics
    AvgParagraphRatio     = $avgParagraphRatio
    ShortParagraphDelta   = $shortParagraphDelta
    StrongDriftSignalCount = $signals.Count
    StrongDriftSignals    = $signals
}

if ($Json) {
    $result | ConvertTo-Json -Depth 4
}
else {
    Write-Host "文风结构对比" -ForegroundColor Cyan
    Write-Host "样本范围: $($result.SampleRanges)"
    @(
        [PSCustomObject]@{ Text = '草稿'; AvgParagraph = $draftMetrics.AvgParagraph; ShortParagraphPct = $draftMetrics.ShortParagraphPct; AvgSentence = $draftMetrics.AvgSentence; DialoguePer1k = $draftMetrics.DialogueStartsPer1k; QuestionsPer1k = $draftMetrics.QuestionsPer1k; ExclamationsPer1k = $draftMetrics.ExclamationsPer1k },
        [PSCustomObject]@{ Text = '样本'; AvgParagraph = $sampleMetrics.AvgParagraph; ShortParagraphPct = $sampleMetrics.ShortParagraphPct; AvgSentence = $sampleMetrics.AvgSentence; DialoguePer1k = $sampleMetrics.DialogueStartsPer1k; QuestionsPer1k = $sampleMetrics.QuestionsPer1k; ExclamationsPer1k = $sampleMetrics.ExclamationsPer1k }
    ) | Format-Table -AutoSize
    Write-Host "平均段落倍率: $avgParagraphRatio | 短段占比差: $shortParagraphDelta 个百分点"
    if ($signals.Count) {
        Write-Host "强漂移信号:" -ForegroundColor Yellow
        $signals | ForEach-Object { Write-Host "  - $_" -ForegroundColor Yellow }
    }
    else {
        Write-Host "未发现段落结构强漂移；仍需人工对读。" -ForegroundColor Green
    }
}
