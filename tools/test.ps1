#Requires -Version 7.2
param([switch]$SmokeOnly)

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$create = Join-Path $PSScriptRoot 'new-workspace.ps1'
$example = Join-Path $root 'examples/harbor/harbor-project.json'
$pipeline = Join-Path $root 'skills/novel-chapter-pipeline'
$bible = Join-Path $root 'skills/novel-bible/scripts'
$map = Join-Path $bible 'build-dependency-map.ps1'
$validate = Join-Path $bible 'validate-project.ps1'

function Test-Command {
    param([string]$Script, [string[]]$Arguments, [int]$Expected = 0)
    $output = & pwsh -NoProfile -NonInteractive -File $Script @Arguments 2>&1
    if ($LASTEXITCODE -ne $Expected) {
        throw "$Script 预期退出 $Expected，实际 $LASTEXITCODE：$($output -join [Environment]::NewLine)"
    }
    return $output
}

$null = Test-Command $map @('-ManifestPath', $example, '-Check')
$null = Test-Command $validate @('-ManifestPath', $example)
Write-Host 'PASS 示例配置、契约和依赖图'

$tempRoot = [IO.Path]::TrimEndingDirectorySeparator((Get-Item -LiteralPath ([IO.Path]::GetTempPath())).FullName)
$folderName = 'novel-workspace-' + [guid]::NewGuid().ToString('N')
$work = (New-Item -ItemType Directory -Path (Join-Path $tempRoot $folderName)).FullName
try {
    $blank = Join-Path $work '新书'
    $null = Test-Command $create @('-Destination', $blank, '-ProjectCode', 'first', '-Mode', 'Fast', '-Profile', 'progression')
    $manifest = Join-Path $blank 'first-project.json'
    $blankConfig = Get-Content -LiteralPath $manifest -Raw | ConvertFrom-Json
    if ($blankConfig.craft.mode -ne 'Fast' -or $blankConfig.craft.profile -ne 'progression') { throw '新书未保存指定模式和题材。' }
    $blankResult = Test-Command $validate @('-ManifestPath', $manifest, '-Json') 1 | ConvertFrom-Json
    if (-not $blankResult.SchemaPassed -or $blankResult.ReadyForWriting -or $blankResult.Issues.Code -notcontains 'EMPTY_HORIZON') {
        throw '空白项目不应冒充可写章节。'
    }
    if (Get-ChildItem -LiteralPath (Join-Path $blank 'drafts'), (Join-Path $blank 'control/contracts') -File) {
        throw '新项目混入示例章节或契约。'
    }
    $before = (Get-FileHash -LiteralPath $manifest).Hash
    $null = Test-Command $create @('-Destination', $blank, '-Example') 1
    if ((Get-FileHash -LiteralPath $manifest).Hash -ne $before) { throw '既有目录被改动。' }
    Write-Host 'PASS 空白初始化、未规划提示和防覆盖'

    $demo = Join-Path $work '雾港 demo'
    $null = Test-Command $create @('-Destination', $demo, '-Example')
    $installed = Join-Path $demo '.agents/skills'
    if (@(Get-ChildItem -LiteralPath $installed -Directory -Filter 'novel-*').Count -ne 6) { throw '技能部署不完整。' }
    $scripts = Join-Path $installed 'novel-chapter-pipeline/scripts'
    $config = Join-Path $demo 'harbor-project.json'
    $chapter = Join-Path $demo 'drafts/第1章_第二声钟.md'
    $context = Join-Path $demo 'workflow/第1章_context.md'
    $binding = @('-ChapterPath', $chapter, '-ConfigPath', $config, '-ContextPath', $context, '-Json')
    $null = Test-Command (Join-Path $scripts 'sync-context-binding.ps1') ($binding + '-CreateIfMissing')
    $gates = Test-Command (Join-Path $scripts 'run-chapter-gates.ps1') @('-ChapterPath', $chapter, '-Json') | ConvertFrom-Json
    if (-not $gates.Passed -or $gates.Results.Count -ne 3 -or $gates.MinChars -ne 100) { throw '自动发现配置或示例门禁失败。' }
    $publish = Join-Path $demo 'published'
    $refusal = Test-Command (Join-Path $scripts 'publish-chapter.ps1') ($binding + @('-PublishDir', $publish)) 1 | ConvertFrom-Json
    if ($refusal.Published -or $refusal.Error -notmatch 'Stage Status' -or (Get-ChildItem -LiteralPath $publish -File)) {
        throw "未审核的示例应因阶段未通过而拒发：$($refusal.Error)"
    }
    Write-Host 'PASS 六技能独立部署、自动发现、三道门禁与未审核拒发'

    & (Join-Path $PSScriptRoot 'test-v2.ps1') -Work $work -Demo $demo -ContextPath $context
    $data = Get-Content -LiteralPath $config -Raw | ConvertFrom-Json
    $data.planning.draftedThrough = 1
    $data | ConvertTo-Json -Depth 50 | Set-Content -LiteralPath $config
    $null = Test-Command $validate @('-ManifestPath', $config)
    Add-Content -LiteralPath $chapter -Value '内容发生变化。'
    $drift = Test-Command $validate @('-ManifestPath', $config, '-Json') 1 | ConvertFrom-Json
    if ($drift.Issues.Code -notcontains 'CONTEXT_HASH_MISMATCH') { throw "未识别正文漂移：$($drift.Issues.Code)" }
    Write-Host 'PASS 详细窗口结束边界与正文哈希漂移'
}
finally {
    $created = Get-Item -LiteralPath $work
    if ($created.Parent.FullName -eq $tempRoot -and $created.Name -eq $folderName -and -not $created.LinkType) {
        Remove-Item -LiteralPath $created.FullName -Recurse -Force
    }
}
if (-not $SmokeOnly) {
    & pwsh -NoProfile -NonInteractive -File (Join-Path $pipeline 'tests/run-script-tests.ps1')
    if ($LASTEXITCODE -ne 0) { throw '章节回归测试失败。' }
}
