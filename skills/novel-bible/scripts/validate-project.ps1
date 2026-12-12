#!/usr/bin/env pwsh

param(
    [Parameter(Mandatory = $true)]
    [string]$ManifestPath,
    [switch]$SchemaOnly,
    [switch]$Json
)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot '../../novel-chapter-pipeline/scripts/project-config.ps1')
$issues = [System.Collections.Generic.List[object]]::new()

function Add-Issue {
    param([string]$Severity, [string]$Code, [string]$Message, [string]$Path = '')
    $script:issues.Add([pscustomobject]@{
        Severity = $Severity
        Code = $Code
        Message = $Message
        Path = $Path
    })
}

function Resolve-ProjectPath {
    param([string]$Root, [string]$RelativePath)
    if ([System.IO.Path]::IsPathRooted($RelativePath)) { return $RelativePath }
    return Join-Path $Root ($RelativePath -replace '/', [System.IO.Path]::DirectorySeparatorChar)
}

function Read-JsonFile {
    param([string]$Path, [string]$Code)
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) {
        Add-Issue 'error' $Code '文件不存在' $Path
        return $null
    }
    try {
        $jsonText = Get-Content -Raw -Encoding UTF8 -LiteralPath $Path
        if ((Get-Command ConvertFrom-Json).Parameters.ContainsKey('Depth')) { return $jsonText | ConvertFrom-Json -Depth 100 }
        return $jsonText | ConvertFrom-Json
    }
    catch {
        Add-Issue 'error' $Code ("JSON无法解析: " + $_.Exception.Message) $Path
        return $null
    }
}

function Get-TitleMap {
    param([string]$Path)
    $map = @{}
    foreach ($line in Get-Content -Encoding UTF8 -LiteralPath $Path) {
        $matches = [regex]::Matches($line, '\|\s*(\d{1,4})\s*\|\s*([^|]+?)\s*(?=\|)')
        foreach ($match in $matches) {
            $map[[int]$match.Groups[1].Value] = $match.Groups[2].Value.Trim()
        }
    }
    return $map
}

function Get-FileSha256 {
    param([string]$Path)
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { return $null }
    return (Get-FileHash -Algorithm SHA256 -LiteralPath $Path).Hash.ToLowerInvariant()
}

function Get-WorkflowFieldName {
    param([object]$Value, [string]$Fallback)
    $name = if ($null -eq $Value) { $Fallback } else { [string]$Value }
    $name = $name.Trim() -replace '^\s*-\s*', '' -replace '\s*[：:]\s*$', ''
    return $name.Trim()
}

function Get-ContextFieldMatches {
    param([string]$Text, [string]$FieldName)
    $pattern = '(?m)^\s*-\s*' + [regex]::Escape($FieldName) + '\s*[：:]\s*(.*?)\s*$'
    return [regex]::Matches($Text, $pattern)
}

$manifest = Read-JsonFile $ManifestPath 'MANIFEST_PARSE'
if ($null -eq $manifest -and $issues.Count -eq 0) {
    Add-Issue 'error' 'MANIFEST_PARSE' 'manifest 不能为空' $ManifestPath
}

if ($null -ne $manifest) {
    $manifestItem = Get-Item -LiteralPath $ManifestPath
    $projectRoot = $manifestItem.Directory.FullName
    $ManifestPath = $manifestItem.FullName
    foreach ($field in @('schemaVersion', 'projectCode', 'authority', 'paths', 'modules', 'planning', 'terminology', 'quality', 'workflow')) {
        if ($null -eq $manifest.$field) { Add-Issue 'error' 'MANIFEST_FIELD' "缺少manifest字段: $field" $manifestItem.FullName }
    }

    foreach ($field in @('contextChapterField', 'chapterIdField', 'contextHashField', 'canonVersionField', 'canonHashField', 'contractHashField', 'requiredPassedStages', 'hashAlgorithm')) {
        if ($null -eq $manifest.workflow.$field -or ([string]$manifest.workflow.$field).Length -eq 0) {
            Add-Issue 'error' 'WORKFLOW_FIELD' "workflow缺少字段: $field" $manifestItem.FullName
        }
    }
    if ([string]$manifest.workflow.hashAlgorithm -ne 'SHA-256') { Add-Issue 'error' 'WORKFLOW_HASH_ALGORITHM' 'workflow.hashAlgorithm目前只允许SHA-256' $manifestItem.FullName }
    $requiredStages = @($manifest.workflow.requiredPassedStages)
    if ($requiredStages.Count -eq 0 -or @($requiredStages | Where-Object { [string]::IsNullOrWhiteSpace([string]$_) }).Count -gt 0) {
        Add-Issue 'error' 'WORKFLOW_STAGES' 'workflow.requiredPassedStages不能为空或包含空值' $manifestItem.FullName
    }
    if (@($requiredStages | Select-Object -Unique).Count -ne $requiredStages.Count) { Add-Issue 'error' 'WORKFLOW_STAGES_DUPLICATE' 'workflow.requiredPassedStages存在重复项' $manifestItem.FullName }

    $moduleIds = @{}
    foreach ($module in @($manifest.modules)) {
        if ([string]::IsNullOrWhiteSpace($module.id) -or [string]::IsNullOrWhiteSpace($module.path)) {
            Add-Issue 'error' 'MODULE_FIELD' '模块缺少id或path' $manifestItem.FullName
            continue
        }
        if ($moduleIds.ContainsKey($module.id)) { Add-Issue 'error' 'MODULE_DUPLICATE' "模块ID重复: $($module.id)" $manifestItem.FullName }
        $moduleIds[$module.id] = $true
        $modulePath = Resolve-ProjectPath $projectRoot $module.path
        if ($module.required -and -not (Test-Path -LiteralPath $modulePath -PathType Leaf)) {
            Add-Issue 'error' 'MODULE_MISSING' "必需模块不存在: $($module.id) $($module.name)" $modulePath
        }
    }

    $drafted = [int]$manifest.planning.draftedThrough
    $horizon = [int]$manifest.planning.detailedHorizon
    if ($drafted -lt 0 -or $drafted -gt $horizon -or $horizon -gt [int]$manifest.planning.plannedChapterCeiling) {
        Add-Issue 'error' 'MANIFEST_HORIZON' '规划范围必须满足 0 ≤ 已写章数 ≤ 详细窗口末章 ≤ 总计划章数' $ManifestPath
    }
    elseif ($horizon -eq 0) {
        Add-Issue 'warning' 'EMPTY_HORIZON' '尚未规划可写章节，请先建立首章契约并展开详细窗口。' $ManifestPath
    }
    $arcTimeBudgets = @($manifest.planning.arcTimeBudgets)
    if ($arcTimeBudgets.Count -eq 0) {
        Add-Issue 'error' 'TIMELINE_FIELD' 'planning.arcTimeBudgets不能为空' $manifestItem.FullName
    }
    else {
        $arcIds = @{}
        $expectedFromChapter = 1
        foreach ($budget in @($arcTimeBudgets | Sort-Object fromChapter, toChapter)) {
            foreach ($field in @('arcId', 'fromChapter', 'toChapter', 'jDays', 'rjRatio')) {
                if ($budget.PSObject.Properties.Name -notcontains $field) { Add-Issue 'error' 'TIMELINE_FIELD' "篇时钟预算缺少字段: $field" $manifestItem.FullName }
            }
            $arcId = [string]$budget.arcId
            if ([string]::IsNullOrWhiteSpace($arcId)) { Add-Issue 'error' 'TIMELINE_FIELD' '篇时钟预算缺少arcId' $manifestItem.FullName }
            elseif ($arcIds.ContainsKey($arcId)) { Add-Issue 'error' 'TIMELINE_DUPLICATE' "篇时钟预算arcId重复: $arcId" $manifestItem.FullName }
            else { $arcIds[$arcId] = $true }
            $fromChapter = [int]$budget.fromChapter
            $toChapter = [int]$budget.toChapter
            if ($fromChapter -ne $expectedFromChapter -or $toChapter -lt $fromChapter) { Add-Issue 'error' 'TIMELINE_COVERAGE' "篇时钟预算章段不连续: $arcId，预期从第${expectedFromChapter}章开始" $manifestItem.FullName }
            $expectedFromChapter = $toChapter + 1
            if ([int]$budget.jDays -le 0) { Add-Issue 'error' 'TIMELINE_BUDGET' "J日预算必须为正数: $arcId" $manifestItem.FullName }
            if ([string]::IsNullOrWhiteSpace([string]$budget.rjRatio)) { Add-Issue 'error' 'TIMELINE_RATIO' "R:J倍率不能为空: $arcId" $manifestItem.FullName }
            if (-not [string]::IsNullOrWhiteSpace([string]$budget.contractDayPattern)) {
                try {
                    $dayRegex = [regex]::new([string]$budget.contractDayPattern)
                    $groupNames = @($dayRegex.GetGroupNames())
                    if ($groupNames -notcontains 'start' -or $groupNames -notcontains 'end') { Add-Issue 'error' 'TIMELINE_PATTERN_GROUP' "contractDayPattern必须包含start/end命名组: $arcId" $manifestItem.FullName }
                }
                catch { Add-Issue 'error' 'TIMELINE_PATTERN' "contractDayPattern无效: $arcId -> $($_.Exception.Message)" $manifestItem.FullName }
            }
        }
        if ($expectedFromChapter -ne ([int]$manifest.planning.plannedChapterCeiling + 1)) { Add-Issue 'error' 'TIMELINE_COVERAGE' '篇时钟预算未连续覆盖全部计划章号' $manifestItem.FullName }
    }

    foreach ($pathName in @('body', 'workflow', 'publish', 'learnings', 'styleReference', 'titleTable', 'chapterOutline', 'canonRegistry', 'dependencyMap', 'migrations', 'qualityRules', 'readerLoop', 'contracts', 'contractSchema')) {
        $relative = $manifest.paths.$pathName
        if ([string]::IsNullOrWhiteSpace($relative)) {
            Add-Issue 'error' 'PATH_FIELD' "paths缺少: $pathName" $manifestItem.FullName
            continue
        }
        $resolved = Resolve-ProjectPath $projectRoot $relative
        if (-not (Test-Path -LiteralPath $resolved)) { Add-Issue 'error' 'PATH_MISSING' "路径不存在: $pathName" $resolved }
    }

    $canonPath = Resolve-ProjectPath $projectRoot $manifest.paths.canonRegistry
    $canon = Read-JsonFile $canonPath 'CANON_PARSE'
    $claimIds = @{}
    if ($null -ne $canon) {
        foreach ($claim in @($canon.claims)) {
            if ([string]::IsNullOrWhiteSpace($claim.id)) {
                Add-Issue 'error' 'CLAIM_ID' 'Canon claim缺少ID' $canonPath
                continue
            }
            if ($claimIds.ContainsKey($claim.id)) { Add-Issue 'error' 'CLAIM_DUPLICATE' "Canon claim ID重复: $($claim.id)" $canonPath }
            $claimIds[$claim.id] = $true
            if (@($canon.strengths) -notcontains $claim.strength) { Add-Issue 'error' 'CLAIM_STRENGTH' "未知claim强度: $($claim.id) -> $($claim.strength)" $canonPath }
            if (@($canon.states) -notcontains $claim.state) { Add-Issue 'error' 'CLAIM_STATE' "未知claim状态: $($claim.id) -> $($claim.state)" $canonPath }
            foreach ($field in @('kind', 'subjectId', 'predicate', 'strength', 'state', 'sources')) {
                if ($null -eq $claim.$field) { Add-Issue 'error' 'CLAIM_FIELD' "claim $($claim.id) 缺少字段: $field" $canonPath }
            }
            if (-not (@($canon.entities.id) -contains $claim.subjectId)) { Add-Issue 'error' 'CLAIM_SUBJECT' "claim引用未知实体: $($claim.id) -> $($claim.subjectId)" $canonPath }
            if ($claim.strength -eq 'unresolved' -or $claim.state -eq 'disputed') { Add-Issue 'warning' 'CLAIM_UNRESOLVED' "Canon仍有未决/争议claim: $($claim.id)" $canonPath }
        }
    }

    $dependencyPath = Resolve-ProjectPath $projectRoot $manifest.paths.dependencyMap
    $dependency = Read-JsonFile $dependencyPath 'DEPENDENCY_PARSE'
    if ($null -ne $dependency) {
        if (-not $dependency.generated) { Add-Issue 'error' 'DEPENDENCY_GENERATED' 'dependency map必须是派生工件' $dependencyPath }
        if ($null -ne $canon -and $dependency.sourceCanonVersion -ne $canon.canonVersion) { Add-Issue 'error' 'DEPENDENCY_VERSION' 'dependency map的Canon版本已过期' $dependencyPath }
        foreach ($edge in @($dependency.edges)) {
            if (-not $claimIds.ContainsKey($edge.claimId)) { Add-Issue 'error' 'DEPENDENCY_CLAIM' "依赖边引用未知claim: $($edge.claimId)" $dependencyPath }
            foreach ($target in @($edge.targets)) {
                $targetPath = Resolve-ProjectPath $projectRoot $target.path
                if (-not (Test-Path -LiteralPath $targetPath)) { Add-Issue 'error' 'DEPENDENCY_TARGET' "依赖目标不存在: $($target.path)" $dependencyPath }
            }
        }
        if ($null -ne $canon) {
            foreach ($claim in @($canon.claims)) {
                if (@($claim.impacts).Count -gt 0 -and -not (@($dependency.edges.claimId) -contains $claim.id)) {
                    Add-Issue 'error' 'DEPENDENCY_MISSING' "claim有impacts但依赖图缺少: $($claim.id)" $dependencyPath
                }
            }
        }
    }

    $migrationPath = Resolve-ProjectPath $projectRoot $manifest.paths.migrations
    $migrationData = Read-JsonFile $migrationPath 'MIGRATION_PARSE'
    if ($null -ne $migrationData) {
        $migrationIds = @{}
        foreach ($migration in @($migrationData.migrations)) {
            if ($migrationIds.ContainsKey($migration.id)) { Add-Issue 'error' 'MIGRATION_DUPLICATE' "migration ID重复: $($migration.id)" $migrationPath }
            $migrationIds[$migration.id] = $true
            if (@('pending', 'in_progress', 'complete', 'blocked', 'superseded') -notcontains $migration.status) {
                Add-Issue 'error' 'MIGRATION_STATUS' "未知migration状态: $($migration.id) -> $($migration.status)" $migrationPath
            }
            foreach ($reference in @($migration.references)) {
                if ($reference -notmatch '^manifest:/' -and -not $claimIds.ContainsKey($reference)) { Add-Issue 'error' 'MIGRATION_REFERENCE' "migration引用未知控制项: $reference" $migrationPath }
            }
            if ($migration.status -in @('pending', 'in_progress')) { Add-Issue 'warning' 'MIGRATION_OPEN' "尚有未完成迁移: $($migration.id) $($migration.title)" $migrationPath }
            if ($migration.status -eq 'complete') {
                if ([string]$migration.gitCommit -notmatch '^[0-9a-fA-F]{7,40}$') { Add-Issue 'error' 'MIGRATION_COMMIT' "已完成migration缺少有效Git提交: $($migration.id)" $migrationPath }
                if ([string]$migration.validation.result -notin @('passed', 'schema_passed')) { Add-Issue 'error' 'MIGRATION_VALIDATION' "已完成migration缺少通过的验证结果: $($migration.id)" $migrationPath }
                $dispositionArtifacts = @($migration.dispositions | ForEach-Object { [string]$_.artifact })
                foreach ($artifact in @($migration.affectedArtifacts)) {
                    if ($dispositionArtifacts -notcontains [string]$artifact) { Add-Issue 'error' 'MIGRATION_DISPOSITION' "已完成migration缺少工件处置: $($migration.id) -> $artifact" $migrationPath }
                }
                foreach ($disposition in @($migration.dispositions)) {
                    if (@('updated', 'regenerated', 'reviewed-no-change', 'superseded') -notcontains [string]$disposition.result) {
                        Add-Issue 'error' 'MIGRATION_DISPOSITION_RESULT' "未知migration处置结果: $($migration.id) -> $($disposition.result)" $migrationPath
                    }
                }
            }
        }
    }

    $readerLoopPath = Resolve-ProjectPath $projectRoot $manifest.paths.readerLoop
    $readerLoop = Read-JsonFile $readerLoopPath 'READER_PARSE'
    if ($null -ne $readerLoop) {
        foreach ($field in @('schemaVersion', 'projectCode', 'dataPolicy', 'cadence', 'signalDefinitions', 'cycles')) {
            if ($readerLoop.PSObject.Properties.Name -notcontains $field) { Add-Issue 'error' 'READER_FIELD' "reader loop缺少字段: $field" $readerLoopPath }
        }
        if ([string]$readerLoop.projectCode -ne [string]$manifest.projectCode) { Add-Issue 'error' 'READER_PROJECT' "reader loop projectCode错绑: $($readerLoop.projectCode)" $readerLoopPath }
        if (-not [bool]$readerLoop.dataPolicy.noFabricatedMetrics -or -not [bool]$manifest.planning.readerLoop.noFabricatedMetrics) {
            Add-Issue 'error' 'READER_POLICY' 'reader loop必须同时在manifest与工件中禁止伪造指标' $readerLoopPath
        }

        $signalIds = @{}
        foreach ($definition in @($readerLoop.signalDefinitions)) {
            if ([string]::IsNullOrWhiteSpace([string]$definition.id)) { Add-Issue 'error' 'READER_SIGNAL_FIELD' '信号定义缺少id' $readerLoopPath; continue }
            if ($signalIds.ContainsKey([string]$definition.id)) { Add-Issue 'error' 'READER_SIGNAL_DUPLICATE' "信号ID重复: $($definition.id)" $readerLoopPath }
            else { $signalIds[[string]$definition.id] = [string]$definition.type }
        }
        if ($signalIds.Count -eq 0) { Add-Issue 'error' 'READER_SIGNAL_FIELD' '至少需要一个读者信号定义' $readerLoopPath }

        $batchSize = [int]$manifest.planning.readerLoop.batchSize
        if ($batchSize -le 0 -or [int]$readerLoop.cadence.batchSize -ne $batchSize) { Add-Issue 'error' 'READER_BATCH' 'reader loop批次大小必须与manifest一致且为正数' $readerLoopPath }
        $cycleIds = @{}
        $ranges = [System.Collections.Generic.List[object]]::new()
        foreach ($cycle in @($readerLoop.cycles)) {
            foreach ($field in @('id', 'fromChapter', 'toChapter', 'status', 'productPromise', 'entryQuestion', 'payoff', 'primaryRisk', 'signals', 'editorialReview', 'decision')) {
                if ($cycle.PSObject.Properties.Name -notcontains $field) { Add-Issue 'error' 'READER_CYCLE_FIELD' "复盘批次缺少字段: $field" $readerLoopPath }
            }
            if ($cycleIds.ContainsKey([string]$cycle.id)) { Add-Issue 'error' 'READER_CYCLE_DUPLICATE' "复盘批次ID重复: $($cycle.id)" $readerLoopPath }
            else { $cycleIds[[string]$cycle.id] = $true }
            if (@('planned', 'collecting', 'reviewed') -notcontains [string]$cycle.status) { Add-Issue 'error' 'READER_CYCLE_STATUS' "未知复盘批次状态: $($cycle.id) -> $($cycle.status)" $readerLoopPath }
            $from = [int]$cycle.fromChapter
            $to = [int]$cycle.toChapter
            if ($from -le 0 -or $to -lt $from -or ($to - $from + 1) -ne $batchSize) { Add-Issue 'error' 'READER_CYCLE_RANGE' "复盘批次范围无效或不等于${batchSize}章: $($cycle.id)" $readerLoopPath }
            $ranges.Add([pscustomobject]@{ From = $from; To = $to; Id = [string]$cycle.id })

            foreach ($signalId in @($signalIds.Keys)) {
                if ($null -eq $cycle.signals -or $cycle.signals.PSObject.Properties.Name -notcontains $signalId) {
                    Add-Issue 'error' 'READER_SIGNAL_MISSING' "复盘批次缺少信号: $($cycle.id) -> $signalId" $readerLoopPath
                    continue
                }
                $signal = $cycle.signals.PSObject.Properties[$signalId].Value
                $hasValue = $null -ne $signal.value
                $hasSource = -not [string]::IsNullOrWhiteSpace([string]$signal.source)
                if ($hasValue -and -not $hasSource) { Add-Issue 'error' 'READER_SIGNAL_SOURCE' "已采集信号缺少来源: $($cycle.id) -> $signalId" $readerLoopPath }
                if (-not $hasValue -and ($hasSource -or $null -ne $signal.sampleSize -or $null -ne $signal.collectedAt)) { Add-Issue 'error' 'READER_SIGNAL_PARTIAL' "未采集信号必须保持value/sampleSize/source/collectedAt全空: $($cycle.id) -> $signalId" $readerLoopPath }
                if ($hasValue -and $signalIds[$signalId] -eq 'ratio' -and ([double]$signal.value -lt 0 -or [double]$signal.value -gt 1)) { Add-Issue 'error' 'READER_SIGNAL_RANGE' "比例信号必须在0到1之间: $($cycle.id) -> $signalId" $readerLoopPath }
            }
        }

        $expectedChapter = [int]$manifest.planning.draftedThrough + 1
        $firstPendingRange = $true
        foreach ($range in @($ranges | Sort-Object From, To)) {
            if ($range.To -le [int]$manifest.planning.draftedThrough) { continue }
            # 单章采用后仍属于原来的五章复盘批次，不挪动其余章节的批次身份。
            if ($firstPendingRange) {
                if ($range.From -gt $expectedChapter -or $range.To -lt $expectedChapter) {
                    Add-Issue 'error' 'READER_COVERAGE' "首个未完成复盘批次必须包含第${expectedChapter}章，实际为$($range.Id)" $readerLoopPath
                }
                $firstPendingRange = $false
            }
            elseif ($range.From -ne $expectedChapter) { Add-Issue 'error' 'READER_COVERAGE' "复盘批次必须连续覆盖，预期从第${expectedChapter}章开始，实际为$($range.Id)" $readerLoopPath }
            $expectedChapter = $range.To + 1
        }
        if ($expectedChapter -ne ([int]$manifest.planning.detailedHorizon + 1)) { Add-Issue 'error' 'READER_COVERAGE' '复盘批次未完整覆盖draftedThrough之后的详细规划窗口' $readerLoopPath }
    }

    $titlePath = Resolve-ProjectPath $projectRoot $manifest.paths.titleTable
    $outlinePath = Resolve-ProjectPath $projectRoot $manifest.paths.chapterOutline
    $titles = @{}
    $outlines = @{}
    if ((Test-Path -LiteralPath $titlePath -PathType Leaf) -and (Test-Path -LiteralPath $outlinePath -PathType Leaf)) {
        $titles = Get-TitleMap $titlePath
        $outlines = Get-TitleMap $outlinePath
        # 正式章名与逐章细纲只要求覆盖滚动详细窗口；中远期保留篇级规划，
        # 避免为了“完整”制造数百章伪精确标题和场景。
        $ceiling = [int]$manifest.planning.detailedHorizon
        for ($chapter = 1; $chapter -le $ceiling; $chapter++) {
            if (-not $titles.ContainsKey($chapter)) { Add-Issue 'warning' 'TITLE_MISSING' "标题表缺少第${chapter}章" $titlePath; continue }
            if (-not $outlines.ContainsKey($chapter)) { Add-Issue 'warning' 'OUTLINE_MISSING' "细纲缺少第${chapter}章" $outlinePath; continue }
            if ($titles[$chapter] -ne $outlines[$chapter]) { Add-Issue 'error' 'TITLE_MISMATCH' "第${chapter}章标题不一致: '$($titles[$chapter])' / '$($outlines[$chapter])'" $outlinePath }
        }
    }

    $legacyPattern = [string]$manifest.terminology.legacyRealmProgressPattern
    if (-not [string]::IsNullOrWhiteSpace($legacyPattern)) {
        $scanFiles = @()
        foreach ($module in @($manifest.modules)) { $scanFiles += Resolve-ProjectPath $projectRoot $module.path }
        foreach ($dirName in @('body', 'learnings', 'workflow')) {
            $dirPath = Resolve-ProjectPath $projectRoot $manifest.paths.$dirName
            if (Test-Path -LiteralPath $dirPath -PathType Container) { $scanFiles += Get-ChildItem -LiteralPath $dirPath -File -Filter '*.md' | ForEach-Object FullName }
        }
        foreach ($file in @($scanFiles | Sort-Object -Unique)) {
            if (-not (Test-Path -LiteralPath $file -PathType Leaf)) { continue }
            $lineNumber = 0
            foreach ($line in Get-Content -Encoding UTF8 -LiteralPath $file) {
                $lineNumber++
                if ($line -match $legacyPattern) { Add-Issue 'warning' 'LEGACY_REALM_UNIT' "仍使用境界进度旧单位: L$lineNumber $($Matches[0])" $file }
            }
        }
    }

    $workflowDir = Resolve-ProjectPath $projectRoot $manifest.paths.workflow
    $bodyDir = Resolve-ProjectPath $projectRoot $manifest.paths.body
    $publishDir = Resolve-ProjectPath $projectRoot $manifest.paths.publish
    $contractsDir = Resolve-ProjectPath $projectRoot $manifest.paths.contracts
    $chapterFieldName = Get-WorkflowFieldName $manifest.workflow.contextChapterField '章节号'
    $chapterIdFieldName = Get-WorkflowFieldName $manifest.workflow.chapterIdField 'Chapter ID'
    $bodyHashFieldName = Get-WorkflowFieldName $manifest.workflow.contextHashField '正文 SHA-256'
    $canonVersionFieldName = Get-WorkflowFieldName $manifest.workflow.canonVersionField 'Canon 版本'
    $canonHashFieldName = Get-WorkflowFieldName $manifest.workflow.canonHashField 'Canon SHA-256'
    $contractHashFieldName = Get-WorkflowFieldName $manifest.workflow.contractHashField 'Contract SHA-256'
    $canonFileHash = Get-FileSha256 $canonPath
    $expectedCanonVersion = if ($null -ne $canon) { [string]$canon.canonVersion } else { '' }
    if ([int]$manifest.planning.draftedThrough -gt 0 -and (Test-Path -LiteralPath $workflowDir -PathType Container) -and (Test-Path -LiteralPath $bodyDir -PathType Container)) {
        foreach ($chapter in 1..([int]$manifest.planning.draftedThrough)) {
            $expectedContext = Join-Path $workflowDir "第${chapter}章_context.md"
            if (-not (Test-Path -LiteralPath $expectedContext -PathType Leaf)) { Add-Issue 'warning' 'CONTEXT_MISSING' "已写章节缺少workflow context: 第${chapter}章" $expectedContext }
        }
    }
    if ((Test-Path -LiteralPath $workflowDir -PathType Container) -and (Test-Path -LiteralPath $bodyDir -PathType Container)) {
        foreach ($contextFile in Get-ChildItem -LiteralPath $workflowDir -File -Filter '第*章_context.md') {
            if ($contextFile.Name -notmatch '^第(\d+)章_context\.md$') { continue }
            $chapter = [int]$Matches[1]
            $contextText = Get-Content -Raw -Encoding UTF8 -LiteralPath $contextFile.FullName

            $fieldSpecs = @(
                [pscustomobject]@{ Name = $chapterFieldName; Code = 'CONTEXT_CHAPTER'; Label = '章节号' },
                [pscustomobject]@{ Name = $chapterIdFieldName; Code = 'CONTEXT_CHAPTER_ID'; Label = 'Chapter ID' },
                [pscustomobject]@{ Name = $bodyHashFieldName; Code = 'CONTEXT_HASH'; Label = '正文SHA-256' },
                [pscustomobject]@{ Name = $canonVersionFieldName; Code = 'CONTEXT_CANON_VERSION'; Label = 'Canon版本' },
                [pscustomobject]@{ Name = $canonHashFieldName; Code = 'CONTEXT_CANON_HASH'; Label = 'Canon SHA-256' },
                [pscustomobject]@{ Name = $contractHashFieldName; Code = 'CONTEXT_CONTRACT_HASH'; Label = 'Contract SHA-256' }
            )
            $values = @{}
            foreach ($spec in $fieldSpecs) {
                $fieldMatches = @(Get-ContextFieldMatches $contextText $spec.Name)
                if ($fieldMatches.Count -eq 0) {
                    Add-Issue 'warning' $spec.Code "context缺少$($spec.Label): 第${chapter}章" $contextFile.FullName
                    continue
                }
                if ($fieldMatches.Count -gt 1) {
                    Add-Issue 'error' ($spec.Code + '_DUPLICATE') "context字段重复: $($spec.Name)" $contextFile.FullName
                    continue
                }
                $values[$spec.Name] = $fieldMatches[0].Groups[1].Value.Trim()
            }

            if ($values.ContainsKey($chapterFieldName)) {
                if ([string]$values[$chapterFieldName] -notmatch '^\d+$') { Add-Issue 'error' 'CONTEXT_CHAPTER_FORMAT' 'context章节号不是正整数' $contextFile.FullName }
                elseif ([int]$values[$chapterFieldName] -ne $chapter) { Add-Issue 'error' 'CONTEXT_CHAPTER_MISMATCH' 'context章节号与文件名不一致' $contextFile.FullName }
            }
            $expectedChapterId = 'CH-{0:D4}' -f $chapter
            if ($values.ContainsKey($chapterIdFieldName) -and [string]$values[$chapterIdFieldName] -ne $expectedChapterId) {
                Add-Issue 'error' 'CONTEXT_CHAPTER_ID_MISMATCH' "context Chapter ID应为$expectedChapterId" $contextFile.FullName
            }

            $bodyFiles = @(Get-ChildItem -LiteralPath $bodyDir -File -Filter "第${chapter}章_*.md")
            if ($bodyFiles.Count -ne 1) {
                Add-Issue 'error' 'CONTEXT_BODY' "context对应正文必须且只能有一个: 第${chapter}章（实际$($bodyFiles.Count)个）" $contextFile.FullName
                continue
            }
            $bodyFile = $bodyFiles[0]
            $actualBodyHash = Get-FileSha256 $bodyFile.FullName
            if ($values.ContainsKey($bodyHashFieldName)) {
                $boundBodyHash = ([string]$values[$bodyHashFieldName]).ToLowerInvariant()
                if ($boundBodyHash -notmatch '^[0-9a-f]{64}$') { Add-Issue 'error' 'CONTEXT_HASH_FORMAT' 'context正文SHA-256格式无效' $contextFile.FullName }
                elseif ($actualBodyHash -ne $boundBodyHash) { Add-Issue 'error' 'CONTEXT_HASH_MISMATCH' "context正文SHA-256已过期: 第${chapter}章" $contextFile.FullName }
            }

            if ($values.ContainsKey($canonVersionFieldName) -and [string]$values[$canonVersionFieldName] -ne $expectedCanonVersion) {
                Add-Issue 'error' 'CONTEXT_CANON_VERSION_MISMATCH' "context Canon版本已过期: 第${chapter}章" $contextFile.FullName
            }
            if ($values.ContainsKey($canonHashFieldName)) {
                $boundCanonHash = ([string]$values[$canonHashFieldName]).ToLowerInvariant()
                if ($boundCanonHash -notmatch '^[0-9a-f]{64}$') { Add-Issue 'error' 'CONTEXT_CANON_HASH_FORMAT' 'context Canon SHA-256格式无效' $contextFile.FullName }
                elseif ($boundCanonHash -ne $canonFileHash) { Add-Issue 'error' 'CONTEXT_CANON_HASH_MISMATCH' "context Canon SHA-256已过期: 第${chapter}章" $contextFile.FullName }
            }

            $contractPath = Join-Path $contractsDir ($expectedChapterId + '.json')
            if (-not (Test-Path -LiteralPath $contractPath -PathType Leaf)) {
                Add-Issue 'warning' 'CONTEXT_CONTRACT_MISSING' "context对应场景契约尚未迁移: 第${chapter}章" $contractPath
                if ($values.ContainsKey($contractHashFieldName)) { Add-Issue 'error' 'CONTEXT_CONTRACT_ORPHAN_HASH' 'context登记了Contract SHA-256但契约文件不存在' $contextFile.FullName }
            }
            elseif ($values.ContainsKey($contractHashFieldName)) {
                $boundContractHash = ([string]$values[$contractHashFieldName]).ToLowerInvariant()
                $actualContractHash = Get-FileSha256 $contractPath
                if ($boundContractHash -notmatch '^[0-9a-f]{64}$') { Add-Issue 'error' 'CONTEXT_CONTRACT_HASH_FORMAT' 'context Contract SHA-256格式无效' $contextFile.FullName }
                elseif ($boundContractHash -ne $actualContractHash) { Add-Issue 'error' 'CONTEXT_CONTRACT_HASH_MISMATCH' "context Contract SHA-256已过期: 第${chapter}章" $contextFile.FullName }
            }

            if ($contextText -match '(?m)^\s*-\s*发布状态\s*[：:]\s*published\s*$') {
                try { Assert-NovelStagesPassed -Content $contextText -RequiredStages $requiredStages }
                catch { Add-Issue 'error' 'CONTEXT_PUBLISHED_STAGE' $_.Exception.Message $contextFile.FullName }
                $publishedFiles = @(Get-ChildItem -LiteralPath $publishDir -File -Filter "第${chapter}章_*.md")
                if ($publishedFiles.Count -ne 1) { Add-Issue 'error' 'PUBLISH_FILE' "已发布章节必须且只能有一个发布稿: 第${chapter}章" $publishDir }
                elseif ((Get-FileSha256 $publishedFiles[0].FullName) -ne $actualBodyHash) { Add-Issue 'error' 'PUBLISH_HASH_MISMATCH' "发布稿与正文不一致: 第${chapter}章" $publishedFiles[0].FullName }
            }
        }
    }

    if (Test-Path -LiteralPath $contractsDir -PathType Container) {
        $contractNumbers = @{}
        $contractTimelineDays = [System.Collections.Generic.List[object]]::new()
        foreach ($contractFile in Get-ChildItem -LiteralPath $contractsDir -File -Filter 'CH-*.json') {
            $contract = Read-JsonFile $contractFile.FullName 'CONTRACT_PARSE'
            if ($null -eq $contract) { continue }
            foreach ($field in @('schemaVersion', 'projectCode', 'chapterId', 'number', 'revision', 'planStatus', 'title', 'arcId', 'previousChapterId', 'nextChapterId', 'canonVersion', 'sources', 'forbiddenReveals', 'scenes')) {
                if ($contract.PSObject.Properties.Name -notcontains $field) { Add-Issue 'error' 'CONTRACT_FIELD' "contract缺少字段: $field" $contractFile.FullName }
            }
            if ([string]$contract.projectCode -ne [string]$manifest.projectCode) { Add-Issue 'error' 'CONTRACT_PROJECT' "contract projectCode错绑: $($contract.projectCode)" $contractFile.FullName }
            if (-not [string]::IsNullOrWhiteSpace($expectedCanonVersion) -and [string]$contract.canonVersion -ne $expectedCanonVersion) {
                Add-Issue 'error' 'CONTRACT_CANON_VERSION' "contract Canon版本错绑: expected=$expectedCanonVersion, actual=$($contract.canonVersion)" $contractFile.FullName
            }
            if (@('distant', 'mid', 'scene_ready', 'superseded') -notcontains $contract.planStatus) { Add-Issue 'error' 'CONTRACT_STATUS' "未知planStatus: $($contract.planStatus)" $contractFile.FullName }
            if ($contract.chapterId -ne ('CH-{0:D4}' -f [int]$contract.number)) { Add-Issue 'error' 'CONTRACT_ID' 'chapterId与number不一致' $contractFile.FullName }
            if ($contractFile.BaseName -ne $contract.chapterId) { Add-Issue 'error' 'CONTRACT_FILENAME' 'contract文件名与chapterId不一致' $contractFile.FullName }
            if ($contractNumbers.ContainsKey([int]$contract.number)) { Add-Issue 'error' 'CONTRACT_DUPLICATE' "章节契约重复: $($contract.number)" $contractFile.FullName }
            $contractNumbers[[int]$contract.number] = $true
            $matchingBudgets = @($arcTimeBudgets | Where-Object { [int]$contract.number -ge [int]$_.fromChapter -and [int]$contract.number -le [int]$_.toChapter })
            if ($matchingBudgets.Count -ne 1) {
                Add-Issue 'error' 'TIMELINE_CONTRACT_RANGE' "contract必须且只能命中一个篇时钟预算: 第$($contract.number)章" $contractFile.FullName
            }
            else {
                $budget = $matchingBudgets[0]
                if ([string]$contract.arcId -ne [string]$budget.arcId) { Add-Issue 'error' 'TIMELINE_CONTRACT_ARC' "contract arcId与章段预算不一致: expected=$($budget.arcId), actual=$($contract.arcId)" $contractFile.FullName }
                $pattern = [string]$budget.contractDayPattern
                if (-not [string]::IsNullOrWhiteSpace($pattern)) {
                    $dayMatch = $null
                    try {
                        $contractDayRegex = [regex]::new($pattern)
                        $contractGroupNames = @($contractDayRegex.GetGroupNames())
                        if ($contractGroupNames -contains 'start' -and $contractGroupNames -contains 'end') { $dayMatch = $contractDayRegex.Match([string]$contract.time) }
                    }
                    catch { }
                    if ($null -eq $dayMatch -or -not $dayMatch.Success) {
                        Add-Issue 'error' 'TIMELINE_CONTRACT_LABEL' "contract时间未按篇内日标登记: 第$($contract.number)章" $contractFile.FullName
                    }
                    else {
                        $startDay = [int]$dayMatch.Groups['start'].Value
                        $endDay = if ($dayMatch.Groups['end'].Success -and -not [string]::IsNullOrWhiteSpace($dayMatch.Groups['end'].Value)) { [int]$dayMatch.Groups['end'].Value } else { $startDay }
                        if ($startDay -le 0 -or $endDay -lt $startDay -or $endDay -gt [int]$budget.jDays) { Add-Issue 'error' 'TIMELINE_CONTRACT_DAY' "contract篇内日超出预算或范围倒置: 第$($contract.number)章 -> $startDay-$endDay / $($budget.jDays)" $contractFile.FullName }
                        $contractTimelineDays.Add([pscustomobject]@{ ArcId = [string]$budget.arcId; Number = [int]$contract.number; Start = $startDay; End = $endDay; Path = $contractFile.FullName })
                    }
                }
            }
            foreach ($claimId in @($contract.sources.reads)) { if (-not $claimIds.ContainsKey($claimId)) { Add-Issue 'error' 'CONTRACT_READ' "contract读取未知claim: $claimId" $contractFile.FullName } }
            if ($contract.planStatus -eq 'scene_ready') {
                foreach ($field in @('povDefault', 'time', 'locations', 'chapterGoal', 'chapterObstacle', 'chapterChoice', 'chapterCost', 'handoff')) {
                    if ($null -eq $contract.$field) { Add-Issue 'error' 'CONTRACT_READY_FIELD' "scene_ready contract缺少字段: $field" $contractFile.FullName }
                }
                if (@($contract.scenes).Count -eq 0) { Add-Issue 'error' 'CONTRACT_SCENES' 'scene_ready contract至少需要一个场景' $contractFile.FullName }
            }
            $sceneIds = @{}
            $sceneOrders = @{}
            foreach ($scene in @($contract.scenes)) {
                foreach ($field in @('id', 'order', 'pov', 'locationId', 'time', 'goal', 'obstacle', 'choice', 'cost', 'turn', 'evidence', 'reads', 'writes', 'foreshadowOps', 'outcome', 'hook')) {
                    if ($null -eq $scene.$field) { Add-Issue 'error' 'SCENE_FIELD' "scene $($scene.id) 缺少字段: $field" $contractFile.FullName }
                }
                if ($sceneIds.ContainsKey([string]$scene.id)) { Add-Issue 'error' 'SCENE_DUPLICATE' "场景ID重复: $($scene.id)" $contractFile.FullName }
                else { $sceneIds[[string]$scene.id] = $true }
                if ($sceneOrders.ContainsKey([int]$scene.order)) { Add-Issue 'error' 'SCENE_ORDER' "场景顺序重复: $($scene.order)" $contractFile.FullName }
                else { $sceneOrders[[int]$scene.order] = $true }
                foreach ($claimId in @($scene.reads)) { if (-not $claimIds.ContainsKey($claimId)) { Add-Issue 'error' 'CONTRACT_READ' "scene读取未知claim: $claimId" $contractFile.FullName } }
                foreach ($op in @($scene.writes) + @($scene.foreshadowOps)) { if (-not $claimIds.ContainsKey($op.claimId)) { Add-Issue 'error' 'CONTRACT_WRITE' "scene引用未知claim: $($op.claimId)" $contractFile.FullName } }
            }
            if ($titles.ContainsKey([int]$contract.number) -and $titles[[int]$contract.number] -ne $contract.title) { Add-Issue 'error' 'CONTRACT_TITLE' "contract与标题表不一致: 第$($contract.number)章" $contractFile.FullName }
            if ($outlines.ContainsKey([int]$contract.number) -and $outlines[[int]$contract.number] -ne $contract.title) { Add-Issue 'error' 'CONTRACT_OUTLINE_TITLE' "contract与细纲标题不一致: 第$($contract.number)章" $contractFile.FullName }
        }
        for ($chapter = [int]$manifest.planning.draftedThrough + 1; $chapter -le [int]$manifest.planning.detailedHorizon; $chapter++) {
            if (-not $contractNumbers.ContainsKey($chapter)) { Add-Issue 'warning' 'CONTRACT_MISSING' "详细窗口缺少场景契约: 第${chapter}章" $contractsDir }
        }
        foreach ($arcGroup in @($contractTimelineDays | Group-Object ArcId)) {
            $previousStart = 0
            foreach ($item in @($arcGroup.Group | Sort-Object Number)) {
                if ($item.Start -lt $previousStart) { Add-Issue 'error' 'TIMELINE_CONTRACT_ORDER' "contract篇内日倒退: 第$($item.Number)章" $item.Path }
                $previousStart = $item.Start
            }
        }
    }
}

$errors = @($issues | Where-Object Severity -eq 'error')
$warnings = @($issues | Where-Object Severity -eq 'warning')
$schemaPassed = ($errors.Count -eq 0)
$readyForWriting = ($errors.Count -eq 0 -and $warnings.Count -eq 0)
$passed = if ($SchemaOnly) { $schemaPassed } else { $readyForWriting }
$configurationErrorPattern = '^(MANIFEST_|WORKFLOW_|MODULE_|PATH_|CANON_PARSE|CLAIM_(ID|DUPLICATE|STRENGTH|STATE|FIELD|SUBJECT)|MIGRATION_(PARSE|DUPLICATE|STATUS|REFERENCE|COMMIT|VALIDATION|DISPOSITION|DISPOSITION_RESULT)|READER_|TIMELINE_|CONTRACT_(PARSE|FIELD|PROJECT|CANON_VERSION|STATUS|ID|FILENAME|DUPLICATE|READY_FIELD|SCENES|READ|WRITE)|SCENE_(FIELD|DUPLICATE|ORDER))'
$hasConfigurationError = @($errors | Where-Object { $_.Code -match $configurationErrorPattern }).Count -gt 0
$exitCode = if ($passed) { 0 } elseif ($hasConfigurationError) { 2 } else { 1 }
$result = [pscustomobject]@{
    Passed = $passed
    SchemaOnly = [bool]$SchemaOnly
    SchemaPassed = $schemaPassed
    ReadyForWriting = $readyForWriting
    Manifest = $ManifestPath
    Errors = $errors.Count
    Warnings = $warnings.Count
    ExitCode = $exitCode
    Issues = $issues
}

if ($Json) {
    $result | ConvertTo-Json -Depth 8
}
else {
    Write-Host "项目控制面验证: $ManifestPath" -ForegroundColor Cyan
    foreach ($issue in $issues) {
        $mark = if ($issue.Severity -eq 'error') { 'ERROR' } else { 'WARN' }
        Write-Host "[$mark][$($issue.Code)] $($issue.Message) $($issue.Path)"
    }
    Write-Host "结果: schemaPassed=$schemaPassed, readyForWriting=$readyForWriting, errors=$($errors.Count), warnings=$($warnings.Count)"
}

exit $exitCode
