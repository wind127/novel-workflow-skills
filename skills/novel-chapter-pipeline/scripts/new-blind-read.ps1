#Requires -Version 7.2
param(
    [Parameter(Mandatory)][ValidateCount(2,3)][string[]]$Drafts,
    [Parameter(Mandatory)][string]$Destination,
    [ValidatePattern('^[a-zA-Z0-9_-]+$')][string]$CaseId = 'chapter'
)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'project-config.ps1')
$folder = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Destination)
if (Test-Path -LiteralPath $folder) { throw "盲读目录已存在，拒绝覆盖：$folder" }
$texts = @()
$seen = @()
foreach ($draft in $Drafts) {
    $raw = [string](Get-Content -LiteralPath $draft -Raw -Encoding utf8)
    $body = ($raw.Trim() -replace '^#[ \t]+[^\r\n]*(?:\r?\n|$)', '').Trim().Replace("`r`n", "`n")
    if (-not $body -or $body -match '(?im)^(?:---\s*$|##[ \t]+(?:Stage Status|Fact Lock|Reading Experience|Publication))|<!--') {
        throw "只接受不含说明和元数据的正文：$draft"
    }
    $flat = $body -replace '\s+', ''
    if ($seen -ccontains $flat) { throw '候选正文重复，不能构成有效对照。' }
    $seen += $flat
    $texts += $body
}

$null = New-Item -ItemType Directory -Path $folder
$reader = (New-Item -ItemType Directory -Path (Join-Path $folder 'reader')).FullName
$bundle = [guid]::NewGuid().ToString('N')
$permutation = @(0..($texts.Count - 1) | Get-Random -Count $texts.Count)
$entries = for ($index = 0; $index -lt $texts.Count; $index++) {
    $label = [string][char](65 + $index)
    $source = $permutation[$index]
    $path = Join-Path $reader "$label.md"
    Set-NovelUtf8NoBomContent $path ($texts[$source] + "`n")
    [ordered]@{label=$label; sourceIndex=($source + 1); sha256=(Get-NovelFileSha256 $path)}
}
$key = [ordered]@{caseId=$CaseId; bundle=$bundle; entries=$entries}
$form = [ordered]@{
    bundle=$bundle
    reader=''
    choice=''
    evidence=''
    firstPause=''
    keep=''
    nextQuestion=''
}
Set-NovelUtf8NoBomContent (Join-Path $folder 'key.json') ($key | ConvertTo-Json -Depth 5)
Set-NovelUtf8NoBomContent (Join-Path $reader 'vote.json') ($form | ConvertTo-Json)
Write-Host "只向评读者展示 $reader 中的正文和空白票。先留意见，再揭名。"
