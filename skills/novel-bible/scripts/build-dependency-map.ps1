#!/usr/bin/env pwsh

param(
    [Parameter(Mandatory = $true)]
    [string]$ManifestPath,
    [switch]$Check
)

$ErrorActionPreference = 'Stop'
$manifestItem = Get-Item -LiteralPath $ManifestPath
$root = $manifestItem.Directory.FullName
$manifest = Get-Content -Raw -Encoding UTF8 -LiteralPath $manifestItem.FullName | ConvertFrom-Json -Depth 100

function Resolve-Relative([string]$Path) {
    if ([System.IO.Path]::IsPathRooted($Path)) { return $Path }
    return Join-Path $root ($Path -replace '/', [System.IO.Path]::DirectorySeparatorChar)
}

$canonPath = Resolve-Relative $manifest.paths.canonRegistry
$outputPath = Resolve-Relative $manifest.paths.dependencyMap
$contractsPath = Resolve-Relative $manifest.paths.contracts
$canon = Get-Content -Raw -Encoding UTF8 -LiteralPath $canonPath | ConvertFrom-Json -Depth 100
$edges = @()

function Get-SemanticSha256([object]$Value) {
    $json = $Value | ConvertTo-Json -Depth 100 -Compress
    $bytes = [System.Text.Encoding]::UTF8.GetBytes($json)
    $algorithm = [System.Security.Cryptography.SHA256]::Create()
    try { return (($algorithm.ComputeHash($bytes) | ForEach-Object { $_.ToString('x2') }) -join '') }
    finally { $algorithm.Dispose() }
}

foreach ($claim in @($canon.claims | Sort-Object id)) {
    $targets = @($claim.impacts)
    if ($targets.Count -gt 0) {
        $edges += [pscustomobject]@{ claimId = $claim.id; targets = $targets }
    }
}

$contractHashes = [ordered]@{}
if (Test-Path -LiteralPath $contractsPath -PathType Container) {
    foreach ($contractFile in Get-ChildItem -LiteralPath $contractsPath -File -Filter 'CH-*.json' | Sort-Object Name) {
        $contract = Get-Content -Raw -Encoding UTF8 -LiteralPath $contractFile.FullName | ConvertFrom-Json -Depth 100
        $contractHashes[$contractFile.Name] = Get-SemanticSha256 $contract
        $claimIds = @($contract.sources.reads)
        foreach ($scene in @($contract.scenes)) {
            $claimIds += @($scene.reads)
            $claimIds += @($scene.writes | ForEach-Object claimId)
            $claimIds += @($scene.foreshadowOps | ForEach-Object claimId)
        }
        foreach ($claimId in @($claimIds | Where-Object { $_ -match '^[A-Z]+-' } | Sort-Object -Unique)) {
            $existing = $edges | Where-Object claimId -eq $claimId | Select-Object -First 1
            $target = [pscustomobject]@{ path = ($contractFile.FullName.Substring($root.Length + 1) -replace '\\', '/'); scope = '章节场景契约'; relationship = 'reads' }
            if ($null -eq $existing) { $edges += [pscustomobject]@{ claimId = $claimId; targets = @($target) } }
            else { $existing.targets = @($existing.targets) + $target }
        }
    }
}

$result = [ordered]@{
    schemaVersion = '1.0.0'
    projectCode = $manifest.projectCode
    generated = $true
    sourceCanonVersion = $canon.canonVersion
    sourceCanonSemanticSha256 = Get-SemanticSha256 $canon
    sourceContractSemanticSha256 = $contractHashes
    edges = $edges
}
$json = $result | ConvertTo-Json -Depth 20

if ($Check) {
    if (-not (Test-Path -LiteralPath $outputPath -PathType Leaf)) { Write-Error "依赖图不存在: $outputPath"; exit 1 }
    $current = Get-Content -Raw -Encoding UTF8 -LiteralPath $outputPath | ConvertFrom-Json -Depth 100 | ConvertTo-Json -Depth 20
    $expected = $json | ConvertFrom-Json -Depth 100 | ConvertTo-Json -Depth 20
    if ($current -ne $expected) { Write-Error '依赖图已过期，请重新生成'; exit 1 }
    Write-Host '依赖图与canon/contracts一致'
    exit 0
}

$utf8 = New-Object System.Text.UTF8Encoding($false)
[System.IO.File]::WriteAllText($outputPath, $json.Replace("`r`n", "`n") + "`n", $utf8)
Write-Host "已生成依赖图: $outputPath"
