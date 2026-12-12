#Requires -Version 7.2
[CmdletBinding(DefaultParameterSetName = 'Blank')]
param(
    [Parameter(Mandatory)]
    [string]$Destination,
    [Parameter(Mandatory, ParameterSetName = 'Blank')]
    [ValidatePattern('^[a-zA-Z][a-zA-Z0-9_-]{0,39}$')]
    [string]$ProjectCode,
    [Parameter(Mandatory, ParameterSetName = 'Example')]
    [switch]$Example,
    [ValidateSet('Fast','Pro','Master')]
    [string]$Mode = 'Pro',
    [ValidateSet('general','progression','mystery','relationship')]
    [string]$Profile
)

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$template = Join-Path $root 'examples/harbor'
$workspace = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Destination)
if (Test-Path -LiteralPath $workspace) { throw "目录已存在，不覆盖：$workspace" }
$sourceSkills = Join-Path $root 'skills'
if ($workspace.StartsWith($sourceSkills + [IO.Path]::DirectorySeparatorChar, [StringComparison]::OrdinalIgnoreCase)) {
    throw '请在 skills 目录之外创建工作区。'
}

function Read-Template {
    param([string]$RelativePath)
    Get-Content -LiteralPath (Join-Path $template $RelativePath) -Raw -Encoding utf8 | ConvertFrom-Json -Depth 100
}

function Write-ProjectJson {
    param([string]$RelativePath, [object]$Data)
    $Data | ConvertTo-Json -Depth 100 | Set-Content -LiteralPath (Join-Path $workspace $RelativePath) -Encoding utf8NoBOM
}

$manifest = Read-Template 'harbor-project.json'
$manifest.craft.mode = $Mode
if ($Profile) { $manifest.craft.profile = $Profile }
elseif (-not $Example) { $manifest.craft.profile = 'general' }
$paths = $manifest.paths
$skills = @('novel-bible', 'novel-chapter-pipeline', 'novel-generator', 'novel-review-optimizer', 'novel-style-transfer', 'novel-final-review')
$null = New-Item -ItemType Directory -Path $workspace
$installed = Join-Path $workspace '.agents/skills'
$null = New-Item -ItemType Directory -Path $installed
foreach ($name in $skills) {
    Copy-Item -LiteralPath (Join-Path $sourceSkills $name) -Destination $installed -Recurse
}
foreach ($directory in @($paths.body, $paths.workflow, $paths.publish, $paths.learnings, $paths.contracts)) {
    $null = New-Item -ItemType Directory -Path (Join-Path $workspace $directory)
}

foreach ($relative in @($paths.qualityRules, $paths.contractSchema)) {
    Copy-Item -LiteralPath (Join-Path $template $relative) -Destination (Join-Path $workspace $relative)
}
if ($Example) {
    foreach ($relative in @($paths.titleTable, $paths.chapterOutline, $paths.styleReference, $paths.canonRegistry, $paths.migrations, $paths.readerLoop, 'control/contracts/CH-0001.json', 'drafts/第1章_第二声钟.md')) {
        Copy-Item -LiteralPath (Join-Path $template $relative) -Destination (Join-Path $workspace $relative)
    }
}
else {
    $manifest.projectCode = $ProjectCode
    $manifest.planning.detailedHorizon = 0
    $manifest.planning.plannedChapterCeiling = 1
    $manifest.planning.arcTimeBudgets = @(@{ arcId = 'ARC-01'; fromChapter = 1; toChapter = 1; jDays = 1; rjRatio = '1:1' })
    $manifest.quality.minChars = 2800
    $manifest.quality.maxChars = 3200
    $reader = Read-Template $paths.readerLoop
    $reader.projectCode = $ProjectCode
    $reader.cycles = @()
    Write-ProjectJson $paths.readerLoop $reader
    Write-ProjectJson $paths.migrations @{ schemaVersion = '1.0.0'; projectCode = $ProjectCode; migrations = @() }
    Write-ProjectJson $paths.canonRegistry ([ordered]@{
        schemaVersion = '1.0.0'; projectCode = $ProjectCode; canonVersion = 'v1'
        strengths = @('hard', 'soft', 'unresolved'); states = @('active', 'disputed')
        entities = @(); claims = @()
    })
    foreach ($module in $manifest.modules) {
        Set-Content -LiteralPath (Join-Path $workspace $module.path) -Value "# $($module.name)" -Encoding utf8NoBOM
    }
}
Write-ProjectJson $manifest.craft.ledger ([ordered]@{
    projectCode = $manifest.projectCode
    events = @()
    beats = @()
    preferences = @()
})
$configName = $manifest.projectCode + '-project.json'
Write-ProjectJson $configName $manifest
$config = Join-Path $workspace $configName
$bible = Join-Path $installed 'novel-bible/scripts'
& pwsh -NoProfile -File (Join-Path $bible 'build-dependency-map.ps1') -ManifestPath $config
if ($LASTEXITCODE -ne 0) { throw '依赖图生成失败，请检查新工作区。' }
$validationOptions = @()
if (-not $Example) { $validationOptions += '-SchemaOnly' }
& pwsh -NoProfile -File (Join-Path $bible 'validate-project.ps1') -ManifestPath $config @validationOptions
if ($LASTEXITCODE -ne 0) { throw '工作区未通过校验，请检查新目录。' }
Write-Host "工作区已创建：$workspace"
Write-Host "项目入口：$config"
if (-not $Example) { Write-Host '新书尚无场景契约。请先用 $novel-bible 规划首章，再生成候选稿。' }
