#!/usr/bin/env pwsh

$ErrorActionPreference = 'Stop'

function Assert-True {
    param([bool]$Condition, [string]$Message)
    if (-not $Condition) { throw "断言失败: $Message" }
}

function Set-TestFile {
    param([string]$Path, [string]$Content)
    $parent = Split-Path -Parent $Path
    if (-not (Test-Path -LiteralPath $parent -PathType Container)) { New-Item -ItemType Directory -Path $parent | Out-Null }
    [System.IO.File]::WriteAllText($Path, $Content, (New-Object System.Text.UTF8Encoding($false)))
}

function Invoke-TestScript {
    param([string]$ScriptPath, [string[]]$Arguments)
    $allArguments = @('-NoProfile', '-NonInteractive', '-File', $ScriptPath) + $Arguments
    $previousErrorAction = $ErrorActionPreference
    try {
        $ErrorActionPreference = 'Continue'
        $output = & $script:powerShellExecutable @allArguments 2>&1
        $exitCode = $LASTEXITCODE
    }
    finally { $ErrorActionPreference = $previousErrorAction }
    return [pscustomobject]@{ ExitCode = $exitCode; Output = @(foreach ($item in $output) { [string]$item }) }
}

function Convert-TestJson {
    param([object]$Invocation)
    $text = $Invocation.Output -join "`n"
    $preview = if ([string]::IsNullOrWhiteSpace($text)) { '<empty>' } elseif ($text.Length -le 240) { $text } else { $text.Substring(0, 240) }
    Assert-True (-not [string]::IsNullOrWhiteSpace($text) -and $text.TrimStart().StartsWith('{')) "JSON模式必须只输出JSON对象；实际开头: $preview"
    return ($text | ConvertFrom-Json)
}

function Assert-JsonExit {
    param([object]$Invocation, [int]$Expected, [string]$Message)
    $json = Convert-TestJson $Invocation
    Assert-True ($Invocation.ExitCode -eq $Expected) "$Message（expected=$Expected, actual=$($Invocation.ExitCode)）"
    return $json
}

$repoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSScriptRoot))
$pipelineScripts = Join-Path $repoRoot 'skills\novel-chapter-pipeline\scripts'
$optimizerScripts = Join-Path $repoRoot 'skills\novel-review-optimizer\scripts'
$finalScripts = Join-Path $repoRoot 'skills\novel-final-review\scripts'
$helperPath = Join-Path $pipelineScripts 'project-config.ps1'
. $helperPath

try { $powerShellExecutable = (Get-Process -Id $PID -ErrorAction Stop).Path }
catch { $powerShellExecutable = if ($PSVersionTable.PSEdition -eq 'Core') { 'pwsh' } else { 'powershell.exe' } }

$systemTemp = [System.IO.Path]::GetTempPath()
$testRoot = Join-Path $systemTemp ('novel-pipeline-tests-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $testRoot | Out-Null
$passed = @()

try {
    $bodyDir = Join-Path $testRoot 'demo-body'
    $workflowDir = Join-Path $testRoot 'demo-workflow'
    $publishDir = Join-Path $testRoot 'demo-publish'
    $contractsDir = Join-Path $testRoot 'contracts'
    $styleDir = Join-Path $testRoot 'style-body'
    foreach ($directory in @($bodyDir, $workflowDir, $publishDir, $contractsDir, $styleDir)) {
        New-Item -ItemType Directory -Path $directory | Out-Null
    }

    $rulesPath = Join-Path $testRoot 'quality-rules.json'
    $rules = @{
        schemaVersion = '1.0.0'
        ancientHard = @(@{ id = 'A-001'; pattern = '禁词'; replacement = '古语'; reason = '测试古风硬禁' })
        globalHard = @(@{ id = 'G-001'; pattern = '全局禁'; replacement = '删除'; reason = '测试全局硬禁' })
        warnings = @(@{ id = 'W-001'; pattern = '预警词'; replacement = '人工检查'; reason = '测试预警' })
    }
    Set-TestFile -Path $rulesPath -Content ($rules | ConvertTo-Json -Depth 8)

    $canonPath = Join-Path $testRoot 'canon.json'
    $canon = @{ schemaVersion = '1.0.0'; canonVersion = 'test-v1'; projectCode = 'demo'; entities = @(); claims = @() }
    Set-TestFile -Path $canonPath -Content ($canon | ConvertTo-Json -Depth 8)

    $modernChapter = Join-Path $bodyDir '第1章_现代段.md'
    $modernContent = "# 第一章 现代段`n`n〔现实〕这里允许禁词。`n`n现实第二段仍允许禁词。`n`n〔古境〕清风入门。`n"
    Set-TestFile -Path $modernChapter -Content $modernContent
    $ancientChapter = Join-Path $bodyDir '第2章_古风段.md'
    Set-TestFile -Path $ancientChapter -Content "# 第二章 古风段`n`n〔古境〕这里出现禁词。`n"

    $contractPath = Join-Path $contractsDir 'CH-0001.json'
    $contract = @{
        schemaVersion = '1.0.0'; projectCode = 'demo'; chapterId = 'CH-0001'; number = 1; revision = 1
        planStatus = 'scene_ready'; title = '现代段'; arcId = 'ARC-TEST'; previousChapterId = $null; nextChapterId = 'CH-0002'
        canonVersion = 'test-v1'; sources = @{ outline = 'test'; reads = @() }; forbiddenReveals = @()
        povDefault = '测试者'; time = '测试时'; locations = @('LOC-TEST')
        chapterGoal = '完成测试'; chapterObstacle = '门禁'; chapterChoice = '运行脚本'; chapterCost = '耗时'
        scenes = @(@{
            id = 'CH-0001-S01'; order = 1; pov = '测试者'; locationId = 'LOC-TEST'; time = '测试时'
            goal = '完成测试'; obstacle = '门禁'; choice = '运行脚本'; cost = '耗时'; turn = '结果出现'
            evidence = @('fixture'); reads = @(); writes = @(); foreshadowOps = @(); outcome = '测试完成'; hook = '继续验证'
        })
        handoff = @{ fromPrevious = '无'; toNext = '继续验证' }
    }
    Set-TestFile -Path $contractPath -Content ($contract | ConvertTo-Json -Depth 8)

    $configPath = Join-Path $testRoot 'demo-project.json'
    $config = @{
        schemaVersion = '1.0.0'
        projectCode = 'demo'
        paths = @{
            body = 'demo-body'; workflow = 'demo-workflow'; publish = 'demo-publish'
            canonRegistry = 'canon.json'; contracts = 'contracts'
        }
        quality = @{
            minChars = 1; maxChars = 500; dualRegister = $true
            registerMarkers = @{ modern = @('现实'); ancient = @('古境') }
            forbiddenTermsFile = 'quality-rules.json'
        }
        workflow = @{
            contextChapterField = '- 章节号：'
            contextHashField = '- 正文 SHA-256：'
            canonVersionField = '- Canon 版本：'
            chapterIdField = '- Chapter ID：'
            canonHashField = '- Canon SHA-256：'
            contractHashField = '- Contract SHA-256：'
            requiredPassedStages = @('review-optimizer', 'final-review', 'final-gate', 'learnings-sync')
        }
    }
    Set-TestFile -Path $configPath -Content ($config | ConvertTo-Json -Depth 10)

    $contextPath = Join-Path $workflowDir '第1章_context.md'
    function Set-TestContext {
        param(
            [int]$ChapterNumber = 1,
            [string]$ChapterId = 'CH-0001',
            [string]$BodyHash = (Get-NovelFileSha256 -Path $modernChapter),
            [string]$CanonHash = (Get-NovelFileSha256 -Path $canonPath),
            [string]$ContractHash = (Get-NovelFileSha256 -Path $contractPath),
            [string]$CanonVersion = 'test-v1',
            [string]$LearningsStatus = 'passed',
            [string]$Path = $contextPath
        )
        $text = @"
# 第1章 Workflow Context

## Chapter Scope
- 章节号：$ChapterNumber
- Chapter ID：$ChapterId
- 正文 SHA-256：$BodyHash
- Canon SHA-256：$CanonHash
- Contract SHA-256：$ContractHash
- Canon 版本：$CanonVersion

## Stage Status
| 阶段 | 状态 | 阻塞问题 | 返工路由 |
|---|---|---|---|
| review-optimizer | passed |  |  |
| final-review | passed |  |  |
| final-gate | passed |  |  |
| learnings-sync | $LearningsStatus |  |  |

## Publication
- 发布文件：
- 发布状态：pending
- 阻塞原因：
"@
        Set-TestFile -Path $Path -Content $text
    }

    # Register markers are section switches: blank lines do not end modern; ancient inline text survives.
    $registerProbe = Get-NovelAncientRegisterText -Lines @('〔现实〕现代一', '', '现代二', '〔古境〕古风余文') -DualRegister $true -ModernMarkers @('现实') -AncientMarkers @('古境')
    Assert-True ($registerProbe -notmatch '现代一|现代二' -and $registerProbe -match '古风余文') '双语体分节与同一行标记余文必须正确处理'
    $unknownMarkerProbe = Get-NovelAncientRegisterText -Lines @('〔现实〕现代一', '〔林晚线〕仍是现实', '现代二', '〔古境〕古风') -DualRegister $true -ModernMarkers @('现实') -AncientMarkers @('古境')
    Assert-True ($unknownMarkerProbe -notmatch '仍是现实|现代二' -and $unknownMarkerProbe -match '古风') '未知分节标记不得擅自切回古风语体'
    $passed += '双语体分节边界'

    $lineModern = Invoke-TestScript -ScriptPath (Join-Path $finalScripts 'line-audit.ps1') -Arguments @('-ChapterPath', $modernChapter, '-ConfigPath', $configPath, '-Json')
    $lineModernJson = Assert-JsonExit -Invocation $lineModern -Expected 0 -Message '现代语体应豁免 ancientHard'
    Assert-True $lineModernJson.isClean '现代语体门禁应 clean'
    $passed += 'line-audit 配置语体'

    $lineAncient = Invoke-TestScript -ScriptPath (Join-Path $finalScripts 'line-audit.ps1') -Arguments @('-ChapterPath', $ancientChapter, '-ConfigPath', $configPath, '-Json')
    $lineAncientJson = Assert-JsonExit -Invocation $lineAncient -Expected 1 -Message '古风硬禁词应是业务失败'
    Assert-True ($lineAncientJson.issues.total -gt 0) 'line-audit 应报告硬问题'
    $passed += 'line-audit exit1'

    $auditDir = Join-Path $testRoot 'audit-body'
    New-Item -ItemType Directory -Path $auditDir | Out-Null
    Copy-Item -LiteralPath $ancientChapter -Destination (Join-Path $auditDir '第2章_古风段.md')
    $audit = Invoke-TestScript -ScriptPath (Join-Path $optimizerScripts 'audit-chapters.ps1') -Arguments @('-OutputDir', $auditDir, '-ConfigPath', $configPath, '-Json')
    $auditJson = Assert-JsonExit -Invocation $audit -Expected 1 -Message 'audit内容问题应exit1'
    Assert-True ($auditJson.summary.issuesFound -gt 0) 'audit应报告硬问题'
    $passed += 'audit-chapters exit1'

    $literalAuditDir = Join-Path $testRoot 'audit[literal]'
    New-Item -ItemType Directory -Path $literalAuditDir | Out-Null
    Copy-Item -LiteralPath $modernChapter -Destination (Join-Path $literalAuditDir '第1章_现代段.md')
    $literalAudit = Invoke-TestScript -ScriptPath (Join-Path $optimizerScripts 'audit-chapters.ps1') -Arguments @('-OutputDir', $literalAuditDir, '-ConfigPath', $configPath, '-Json')
    $null = Assert-JsonExit -Invocation $literalAudit -Expected 0 -Message '含方括号目录必须按LiteralPath扫描'
    $passed += 'audit LiteralPath目录'

    $count = Invoke-TestScript -ScriptPath (Join-Path $optimizerScripts 'count-chars.ps1') -Arguments @('-Path', $modernChapter, '-Thresholds', '100-200', '-Json')
    $countJson = Assert-JsonExit -Invocation $count -Expected 1 -Message '字数门禁失败应exit1'
    Assert-True ($countJson.summary.under -eq 1) 'count应报告UNDER'
    $passed += 'count-chars exit1'

    $baseline = Join-Path $styleDir '第1章_基线.md'
    $drift = Join-Path $styleDir '第2章_漂移.md'
    Set-TestFile -Path $baseline -Content ("# 第一章 基线`n`n" + ('短句。' * 30) + "`n")
    Set-TestFile -Path $drift -Content ("# 第二章 漂移`n`n" + ('长' * 100) + "。`n")
    $style = Invoke-TestScript -ScriptPath (Join-Path $optimizerScripts 'style-metrics.ps1') -Arguments @('-OutputDir', $styleDir, '-BaselineCount', '1', '-Json')
    $styleJson = Assert-JsonExit -Invocation $style -Expected 0 -Message '文风漂移默认仅预警'
    Assert-True ($styleJson.driftedCount -gt 0) 'style应报告漂移'
    $styleStrict = Invoke-TestScript -ScriptPath (Join-Path $optimizerScripts 'style-metrics.ps1') -Arguments @('-OutputDir', $styleDir, '-BaselineCount', '1', '-FailOnDrift', '-Json')
    $null = Assert-JsonExit -Invocation $styleStrict -Expected 1 -Message '显式FailOnDrift才应exit1'
    $passed += 'style-metrics 非阻塞/严格双路径'

    # Every direct missing-input JSON path remains one object and is classified as business failure.
    $missingCases = @(
        @{ Name = 'audit missing'; Script = (Join-Path $optimizerScripts 'audit-chapters.ps1'); Args = @('-Json') },
        @{ Name = 'count missing'; Script = (Join-Path $optimizerScripts 'count-chars.ps1'); Args = @('-Path', (Join-Path $testRoot 'missing'), '-ConfigPath', $configPath, '-Json') },
        @{ Name = 'style missing'; Script = (Join-Path $optimizerScripts 'style-metrics.ps1'); Args = @('-Json') },
        @{ Name = 'line missing'; Script = (Join-Path $finalScripts 'line-audit.ps1'); Args = @('-Json') },
        @{ Name = 'run-gates missing'; Script = (Join-Path $pipelineScripts 'run-chapter-gates.ps1'); Args = @('-Json') },
        @{ Name = 'publish context missing'; Script = (Join-Path $pipelineScripts 'publish-chapter.ps1'); Args = @('-ChapterPath', $modernChapter, '-PublishDir', $publishDir, '-ConfigPath', $configPath, '-Json') }
    )
    foreach ($case in $missingCases) {
        $invocation = Invoke-TestScript -ScriptPath $case.Script -Arguments $case.Args
        $null = Assert-JsonExit -Invocation $invocation -Expected 1 -Message $case.Name
    }
    $passed += 'direct JSON missing-input exit1'

    $badConfigInvocation = Invoke-TestScript -ScriptPath (Join-Path $finalScripts 'line-audit.ps1') -Arguments @('-ChapterPath', $modernChapter, '-ConfigPath', (Join-Path $testRoot 'missing-project.json'), '-Json')
    $badConfigJson = Assert-JsonExit -Invocation $badConfigInvocation -Expected 2 -Message '配置缺失应exit2'
    Assert-True ($badConfigJson.errorType -eq 'Configuration') '配置错误类型应明确'
    $passed += '配置错误 exit2'

    $gates = Invoke-TestScript -ScriptPath (Join-Path $pipelineScripts 'run-chapter-gates.ps1') -Arguments @('-ChapterPath', $modernChapter, '-ConfigPath', $configPath, '-Json')
    $gatesJson = Assert-JsonExit -Invocation $gates -Expected 0 -Message '单章门禁正确配置应通过'
    Assert-True ($gatesJson.Passed -and $gatesJson.MinChars -eq 1 -and $gatesJson.MaxChars -eq 500) 'run-gates应透传配置'
    $passed += 'run-chapter-gates exit0'

    $badRulesPath = Join-Path $testRoot 'bad-rules.json'
    Set-TestFile -Path $badRulesPath -Content '{"schemaVersion":"1.0.0","ancientHard":[{"id":"BAD","pattern":"["}]}'
    $badGateConfig = $config | ConvertTo-Json -Depth 10 | ConvertFrom-Json
    $badGateConfig.quality.forbiddenTermsFile = 'bad-rules.json'
    $badGateConfigPath = Join-Path $testRoot 'bad-gate-project.json'
    Set-TestFile -Path $badGateConfigPath -Content ($badGateConfig | ConvertTo-Json -Depth 10)
    $failedGates = Invoke-TestScript -ScriptPath (Join-Path $pipelineScripts 'run-chapter-gates.ps1') -Arguments @('-ChapterPath', $modernChapter, '-ConfigPath', $badGateConfigPath, '-Json')
    $failedGatesJson = Assert-JsonExit -Invocation $failedGates -Expected 2 -Message '子门禁exit2不得降格'
    Assert-True (@($failedGatesJson.Results | Where-Object { $_.ExitCode -eq 2 }).Count -gt 0) 'Results必须保留子门禁exit2'
    $passed += 'run-chapter-gates 传播exit2'

    $publishScript = Join-Path $pipelineScripts 'publish-chapter.ps1'
    function Invoke-TestPublish {
        param([string]$Manifest = $configPath, [string]$Source = $modernChapter, [string]$Context = $contextPath, [string]$Destination = $publishDir)
        return Invoke-TestScript -ScriptPath $publishScript -Arguments @('-ChapterPath', $Source, '-PublishDir', $Destination, '-ContextPath', $Context, '-ConfigPath', $Manifest, '-Json')
    }

    Set-TestContext -LearningsStatus 'pending'
    $unapproved = Get-Content -LiteralPath $contextPath -Raw -Encoding UTF8
    $strayApproval = '| learnings-sync | passed |  |  |'
    foreach ($section in @('## Read Index', '## Stage Status', '')) {
        $extra = "$section`n$strayApproval`n`n## Publication"
        Set-TestFile -Path $contextPath -Content $unapproved.Replace('## Publication', $extra)
        $null = Assert-JsonExit (Invoke-TestPublish) 1 '区外通过记录、重复状态区或冲突行均不能授权发布'
        Assert-True (-not (Test-Path -LiteralPath (Join-Path $publishDir '第1章_现代段.md'))) '无效审批禁止写稿'
    }
    $passed += '发布只接受状态区内唯一的审批行'

    Set-TestContext
    $outside = Join-Path $testRoot 'wrong-publish'
    $null = Assert-JsonExit (Invoke-TestPublish -Destination $outside) 1 '禁止发布到未绑定的目录'
    Assert-True (-not (Test-Path -LiteralPath $outside)) '拒绝发布后不得创建目录'
    $passed += '拒绝发布到其他项目'

    Set-TestContext -BodyHash ('0' * 64)
    $null = Assert-JsonExit -Invocation (Invoke-TestPublish) -Expected 1 -Message '正文hash漂移'
    Set-TestContext -CanonHash ('0' * 64)
    $null = Assert-JsonExit -Invocation (Invoke-TestPublish) -Expected 1 -Message 'Canon hash漂移'
    Set-TestContext -ContractHash ('0' * 64)
    $null = Assert-JsonExit -Invocation (Invoke-TestPublish) -Expected 1 -Message 'Contract hash漂移'
    $passed += '发布拒绝三种hash漂移'

    Set-TestContext -CanonVersion 'stale-v0'
    $null = Assert-JsonExit -Invocation (Invoke-TestPublish) -Expected 1 -Message 'Canon版本漂移'
    Set-TestContext -ChapterId 'CH-9999'
    $null = Assert-JsonExit -Invocation (Invoke-TestPublish) -Expected 1 -Message 'Chapter ID错绑'
    Set-TestContext -LearningsStatus 'pending'
    $null = Assert-JsonExit -Invocation (Invoke-TestPublish) -Expected 1 -Message '阶段未通过'
    $passed += '发布拒绝版本/ID/阶段漂移'

    $staleContract = $contract.Clone()
    $staleContract.canonVersion = 'stale-v0'
    Set-TestFile -Path $contractPath -Content ($staleContract | ConvertTo-Json -Depth 8)
    Set-TestContext
    $null = Assert-JsonExit -Invocation (Invoke-TestPublish) -Expected 1 -Message '契约Canon版本过期'
    Set-TestFile -Path $contractPath -Content ($contract | ConvertTo-Json -Depth 8)

    $wrongTitleContract = $contract.Clone()
    $wrongTitleContract.title = '旧标题'
    Set-TestFile -Path $contractPath -Content ($wrongTitleContract | ConvertTo-Json -Depth 8)
    Set-TestContext
    $null = Assert-JsonExit -Invocation (Invoke-TestPublish) -Expected 1 -Message '契约标题错绑'
    Set-TestFile -Path $contractPath -Content ($contract | ConvertTo-Json -Depth 8)

    Set-TestFile -Path $modernChapter -Content ($modernContent -replace '# 第一章', '# 第二章')
    Set-TestContext
    $null = Assert-JsonExit -Invocation (Invoke-TestPublish) -Expected 1 -Message '中文H1章序错绑'
    Set-TestFile -Path $modernChapter -Content $modernContent

    Set-TestFile -Path $modernChapter -Content ($modernContent + "`n## Fact Lock`n- 不应进入正文`n")
    Set-TestContext
    $null = Assert-JsonExit -Invocation (Invoke-TestPublish) -Expected 1 -Message '正文中段生产元数据标题必须被拦截'
    Set-TestFile -Path $modernChapter -Content $modernContent
    $passed += '发布拒绝契约版本/标题/H1/元数据错绑'

    Set-TestFile -Path $modernChapter -Content ($modernContent + "`n## Reading Experience`n- 读者记录不可混入正文")
    Set-TestContext
    $readingRejected = Assert-JsonExit (Invoke-TestPublish) 1 '评读记录不得发布'
    Assert-True ($readingRejected.Error -match '元数据') '评读记录应被识别为元数据'
    Set-TestFile -Path $modernChapter -Content $modernContent
    Set-TestContext
    $passed += '隔离阅读体验记录'

    $outsideDir = Join-Path $testRoot 'outside'
    New-Item -ItemType Directory -Path $outsideDir | Out-Null
    $outsideChapter = Join-Path $outsideDir '第1章_现代段.md'
    Copy-Item -LiteralPath $modernChapter -Destination $outsideChapter
    Set-TestContext
    $null = Assert-JsonExit -Invocation (Invoke-TestPublish -Source $outsideChapter) -Expected 1 -Message '正文越出manifest body路径'
    $outsideContext = Join-Path $outsideDir '第1章_context.md'
    Set-TestContext -Path $outsideContext
    $null = Assert-JsonExit -Invocation (Invoke-TestPublish -Context $outsideContext) -Expected 1 -Message 'context越出manifest workflow路径'
    $passed += '发布拒绝manifest路径错绑'

    $emptyContracts = Join-Path $testRoot 'empty-contracts'
    New-Item -ItemType Directory -Path $emptyContracts | Out-Null
    $missingContractConfig = $config | ConvertTo-Json -Depth 10 | ConvertFrom-Json
    $missingContractConfig.paths.contracts = 'empty-contracts'
    $missingContractConfigPath = Join-Path $testRoot 'missing-contract-project.json'
    Set-TestFile -Path $missingContractConfigPath -Content ($missingContractConfig | ConvertTo-Json -Depth 10)
    Set-TestContext
    $null = Assert-JsonExit -Invocation (Invoke-TestPublish -Manifest $missingContractConfigPath) -Expected 2 -Message '缺章节契约应exit2'

    $missingFieldConfig = $config | ConvertTo-Json -Depth 10 | ConvertFrom-Json
    $missingFieldConfig.workflow.PSObject.Properties.Remove('chapterIdField')
    $missingFieldConfigPath = Join-Path $testRoot 'missing-field-project.json'
    Set-TestFile -Path $missingFieldConfigPath -Content ($missingFieldConfig | ConvertTo-Json -Depth 10)
    $null = Assert-JsonExit -Invocation (Invoke-TestPublish -Manifest $missingFieldConfigPath) -Expected 2 -Message 'manifest schema缺字段应exit2'

    $incompleteContract = $contract | ConvertTo-Json -Depth 10 | ConvertFrom-Json
    $incompleteContract.PSObject.Properties.Remove('scenes')
    Set-TestFile -Path $contractPath -Content ($incompleteContract | ConvertTo-Json -Depth 10)
    Set-TestContext
    $null = Assert-JsonExit -Invocation (Invoke-TestPublish) -Expected 2 -Message '残缺章节契约不得发布'
    Set-TestFile -Path $contractPath -Content ($contract | ConvertTo-Json -Depth 10)
    $passed += '发布配置/schema错误 exit2'

    # Transaction rollback: new target disappears; overwritten target and original context return byte-for-byte.
    $rollbackContext = Join-Path $workflowDir 'rollback-context.md'
    Set-TestFile -Path $rollbackContext -Content 'original-context'
    $rollbackContextHash = Get-NovelFileSha256 -Path $rollbackContext
    $rollbackNewTarget = Join-Path $publishDir 'rollback-new.md'
    $threw = $false
    try {
        Invoke-NovelPublicationTransaction -SourcePath $modernChapter -TargetPath $rollbackNewTarget -ContextPath $rollbackContext -UpdatedContext 'new-context' -ExpectedContextSha256 $rollbackContextHash -ContextWriter { param($Path, $Content) [IO.File]::WriteAllText($Path, 'partial'); throw 'controlled writer failure' } | Out-Null
    }
    catch { $threw = $true }
    Assert-True ($threw -and -not (Test-Path -LiteralPath $rollbackNewTarget) -and (Get-NovelFileSha256 -Path $rollbackContext) -eq $rollbackContextHash) '新发布稿失败必须完全回滚'

    $rollbackOldTarget = Join-Path $publishDir 'rollback-old.md'
    Set-TestFile -Path $rollbackOldTarget -Content 'old-publication'
    $oldTargetHash = Get-NovelFileSha256 -Path $rollbackOldTarget
    $threw = $false
    try {
        Invoke-NovelPublicationTransaction -SourcePath $modernChapter -TargetPath $rollbackOldTarget -ReplaceExisting -ContextPath $rollbackContext -UpdatedContext 'new-context' -ExpectedContextSha256 $rollbackContextHash -ContextWriter { param($Path, $Content) [IO.File]::WriteAllText($Path, 'partial'); throw 'controlled writer failure' } | Out-Null
    }
    catch { $threw = $true }
    Assert-True ($threw -and (Get-NovelFileSha256 -Path $rollbackOldTarget) -eq $oldTargetHash -and (Get-NovelFileSha256 -Path $rollbackContext) -eq $rollbackContextHash) '覆盖旧发布稿失败必须恢复旧稿与context'
    $transactionDebris = @(Get-ChildItem -LiteralPath $publishDir -File | Where-Object { $_.Name -match '^\.publish-(new|old)-' }) + @(Get-ChildItem -LiteralPath $workflowDir -File | Where-Object { $_.Name -match '^\.context-old-' })
    Assert-True ($transactionDebris.Count -eq 0) '回滚后不得遗留事务临时文件'
    $passed += '发布事务双路径回滚'

    Set-TestContext
    $published = Invoke-TestPublish
    $publishedJson = Assert-JsonExit -Invocation $published -Expected 0 -Message '正确绑定应发布成功'
    $targetPath = Join-Path $publishDir '第1章_现代段.md'
    Assert-True ($publishedJson.Published -and (Test-Path -LiteralPath $targetPath)) '正确绑定应生成发布稿'
    Assert-True ((Get-NovelFileSha256 -Path $targetPath) -eq (Get-NovelFileSha256 -Path $modernChapter)) '发布稿必须逐字节等于正文'
    $updatedContext = Get-Content -LiteralPath $contextPath -Raw -Encoding UTF8
    Assert-True ($updatedContext -match '(?m)^- 发布状态：published$') '成功后应更新Publication'
    Assert-True ($publishedJson.CanonSha256 -eq (Get-NovelFileSha256 -Path $canonPath) -and $publishedJson.ContractSha256 -eq (Get-NovelFileSha256 -Path $contractPath)) '结果必须返回实际绑定hash'
    $passed += '发布正确绑定 exit0'

    Set-TestFile -Path $targetPath -Content '待保留的旧稿'
    $previousHash = Get-NovelFileSha256 -Path $targetPath
    $previousContext = Get-NovelFileSha256 -Path $contextPath
    $refused = Assert-JsonExit (Invoke-TestPublish) 1 '默认禁止覆盖已有发布稿'
    Assert-True ($refused.Error -match 'ReplaceExisting') '提示显式覆盖参数'
    Assert-True ((Get-NovelFileSha256 -Path $targetPath) -eq $previousHash -and (Get-NovelFileSha256 -Path $contextPath) -eq $previousContext) '拒绝覆盖时旧稿与状态必须保持原样'
    $replacement = Invoke-TestScript $publishScript @('-ChapterPath', $modernChapter, '-PublishDir', $publishDir, '-ContextPath', $contextPath, '-ConfigPath', $configPath, '-ReplaceExisting', '-Json')
    $replaced = Assert-JsonExit $replacement 0 '显式覆盖应成功'
    Assert-True ($replaced.ReplacedExistingTarget -and (Get-NovelFileSha256 -Path $targetPath) -eq (Get-NovelFileSha256 -Path $modernChapter)) '显式覆盖必须写出已绑定的章节'
    $passed += '发布防覆盖与显式替换'

    # Context binding synchronizer: create a full template, then prove a no-drift rerun is byte-idempotent.
    $syncScript = Join-Path $pipelineScripts 'sync-context-binding.ps1'
    if (Test-Path -LiteralPath $contextPath -PathType Leaf) { Remove-Item -LiteralPath $contextPath -Force }
    $syncCreate = Invoke-TestScript -ScriptPath $syncScript -Arguments @('-ChapterPath', $modernChapter, '-ContextPath', $contextPath, '-ConfigPath', $configPath, '-CreateIfMissing', '-Json')
    $syncCreateJson = Assert-JsonExit -Invocation $syncCreate -Expected 0 -Message '绑定同步应创建完整context'
    $createdContext = Get-Content -LiteralPath $contextPath -Raw -Encoding UTF8
    Assert-True ($syncCreateJson.Created -and $createdContext -match '(?m)^## Control Binding$') '创建结果必须含Control Binding'
    foreach ($field in @('章节号', 'Chapter ID', '正文 SHA-256', 'Canon 版本', 'Canon SHA-256', 'Contract SHA-256')) {
        Assert-True ([regex]::Matches($createdContext, '(?m)^-\s*' + [regex]::Escape($field) + '：').Count -eq 1) "Control Binding字段必须唯一: $field"
    }
    Assert-True ([regex]::Matches($createdContext, '(?m)^-\s*项目 manifest：').Count -eq 1) 'Chapter Scope必须记录唯一manifest路径'
    Assert-True ([regex]::Matches($createdContext, '(?m)^-\s*发布目标：').Count -eq 1) 'Chapter Scope必须使用发布目标字段'
    Assert-True ([regex]::Matches($createdContext, '(?m)^-\s*发布文件：').Count -eq 1) 'Publication发布文件字段必须全局唯一'
    Assert-True ($createdContext -match '(?m)^\| review-optimizer \| pending \|' -and $createdContext -match '(?m)^- 发布状态：blocked$') '新context不得自动通过阶段或发布'
    foreach ($handoff in @('Generator', 'Review', 'Style', 'Final Review')) {
        Assert-True ([regex]::Matches($createdContext, '(?m)^###\s+' + [regex]::Escape($handoff) + '$').Count -eq 1) "Stage Handoff必须唯一: $handoff"
    }
    $createdHash = Get-NovelFileSha256 -Path $contextPath

    $syncAgain = Invoke-TestScript -ScriptPath $syncScript -Arguments @('-ChapterPath', $modernChapter, '-ContextPath', $contextPath, '-ConfigPath', $configPath, '-Json')
    $syncAgainJson = Assert-JsonExit -Invocation $syncAgain -Expected 0 -Message '无漂移同步应成功'
    Assert-True (-not $syncAgainJson.BindingChanged -and -not $syncAgainJson.ContextUpdated -and (Get-NovelFileSha256 -Path $contextPath) -eq $createdHash) '无漂移重复同步必须字节幂等'
    $passed += 'context绑定创建/幂等'

    # Pretend review passed, then change body bytes: all manifest-required stages must be invalidated.
    $approvedContext = Get-Content -LiteralPath $contextPath -Raw -Encoding UTF8
    foreach ($stage in @('review-optimizer', 'final-review', 'final-gate', 'learnings-sync')) {
        $approvedContext = [regex]::Replace($approvedContext, '(?mi)^\|\s*' + [regex]::Escape($stage) + '\s*\|\s*pending\s*\|[^\r\n]*$', "| $stage | passed |  |  |")
    }
    $approvedContext = [regex]::Replace($approvedContext, '(?m)^- 发布状态：.*$', '- 发布状态：published')
    $approvedContext = [regex]::Replace($approvedContext, '(?m)^- 阻塞原因：.*$', '- 阻塞原因：')
    $readRecords = @('review-optimizer', 'final-review', 'final-gate', 'learnings-sync') | ForEach-Object {
        "| $_ | evidence-$_.md | 当前章实际读取 | 保留阅读记录 |"
    }
    $approvedContext = $approvedContext.Replace('## Read Index', "## Read Index`n`n$($readRecords -join "`n")")
    Set-TestFile -Path $contextPath -Content $approvedContext
    Set-TestFile -Path $modernChapter -Content ($modernContent + "`n正文绑定漂移。`n")
    $syncDrift = Invoke-TestScript -ScriptPath $syncScript -Arguments @('-ChapterPath', $modernChapter, '-ContextPath', $contextPath, '-ConfigPath', $configPath, '-Json')
    $syncDriftJson = Assert-JsonExit -Invocation $syncDrift -Expected 0 -Message '绑定漂移应刷新并失效审核'
    $driftedContext = Get-Content -LiteralPath $contextPath -Raw -Encoding UTF8
    Assert-True ($syncDriftJson.BindingChanged -and $syncDriftJson.InvalidatedStages.Count -eq 4) '漂移必须报告全部必需失效阶段'
    foreach ($stage in @('review-optimizer', 'final-review', 'final-gate', 'learnings-sync')) {
        Assert-True ($driftedContext -match ('(?mi)^\|\s*' + [regex]::Escape($stage) + '\s*\|\s*pending\s*\|')) "漂移后阶段必须pending: $stage"
    }
    Assert-True ($driftedContext -match '(?m)^- 发布状态：blocked$' -and $driftedContext -match '(?m)^- 阻塞原因：控制绑定已变化，需重新审核$') '漂移后必须阻断发布并写明原因'
    foreach ($record in $readRecords) {
        Assert-True ($driftedContext.Contains($record)) '状态失效不得误读或改写同名阅读记录'
    }
    $passed += '同名Read Index记录不影响状态失效'

    $duplicateStatusContext = $driftedContext.Replace('| review-optimizer | pending | 控制绑定已变化 | 重新审核 |', "| review-optimizer | pending | 控制绑定已变化 | 重新审核 |`n| review-optimizer | passed |  |  |")
    Set-TestFile -Path $contextPath -Content $duplicateStatusContext
    $duplicateStatusHash = Get-NovelFileSha256 -Path $contextPath
    Set-TestFile -Path $modernChapter -Content ($modernContent + "`n再次改变正文绑定。`n")
    $duplicateSync = Invoke-TestScript -ScriptPath $syncScript -Arguments @('-ChapterPath', $modernChapter, '-ContextPath', $contextPath, '-ConfigPath', $configPath, '-Json')
    $null = Assert-JsonExit -Invocation $duplicateSync -Expected 2 -Message '真正重复的Stage Status仍须被拒绝'
    Assert-True ((Get-NovelFileSha256 -Path $contextPath) -eq $duplicateStatusHash) '重复状态拒绝后不得部分修改context'
    Set-TestFile -Path $contextPath -Content $driftedContext
    $passed += '状态区重复行仍拒绝且不部分写入'
    Set-TestFile -Path $modernChapter -Content $modernContent
    $passed += 'context绑定漂移失效'

    $contractBackupPath = Join-Path $contractsDir 'CH-0001.json.test-backup'
    Move-Item -LiteralPath $contractPath -Destination $contractBackupPath
    try {
        $syncMissingContract = Invoke-TestScript -ScriptPath $syncScript -Arguments @('-ChapterPath', $modernChapter, '-ContextPath', $contextPath, '-ConfigPath', $configPath, '-Json')
        $null = Assert-JsonExit -Invocation $syncMissingContract -Expected 2 -Message '缺少scene contract应exit2'
    }
    finally { Move-Item -LiteralPath $contractBackupPath -Destination $contractPath -Force }

    $syncWrongTitleContract = $contract.Clone()
    $syncWrongTitleContract.title = '错绑标题'
    Set-TestFile -Path $contractPath -Content ($syncWrongTitleContract | ConvertTo-Json -Depth 10)
    try {
        $syncWrongTitle = Invoke-TestScript -ScriptPath $syncScript -Arguments @('-ChapterPath', $modernChapter, '-ContextPath', $contextPath, '-ConfigPath', $configPath, '-Json')
        $null = Assert-JsonExit -Invocation $syncWrongTitle -Expected 1 -Message '契约标题错绑应exit1'
    }
    finally { Set-TestFile -Path $contractPath -Content ($contract | ConvertTo-Json -Depth 10) }
    $passed += 'context缺契约/标题错绑'

    foreach ($name in $passed) { Write-Host "PASS $name" -ForegroundColor Green }
    Write-Host "全部通过: $($passed.Count) 项" -ForegroundColor Green
}
finally {
    if (Test-Path -LiteralPath $testRoot -PathType Container) {
        $resolvedTestRoot = (Resolve-Path -LiteralPath $testRoot).Path
        $resolvedTemp = (Resolve-Path -LiteralPath $systemTemp).Path
        $leaf = Split-Path -Leaf $resolvedTestRoot
        if ($resolvedTestRoot.StartsWith($resolvedTemp, [System.StringComparison]::OrdinalIgnoreCase) -and $leaf.StartsWith('novel-pipeline-tests-', [System.StringComparison]::OrdinalIgnoreCase)) {
            Remove-Item -LiteralPath $resolvedTestRoot -Recurse -Force
        }
    }
}
