<#
.SYNOPSIS
    Publish a finalized chapter only when its workflow, Canon, and chapter-contract bindings hold.
.DESCRIPTION
    Exit codes are stable: 0=passed, 1=content/business gate failed, 2=configuration/schema/tool error.
    ContextPath is required at runtime so -Json failures remain one parseable JSON object.
#>

param(
    [string]$ChapterPath,
    [string]$PublishDir,
    [string]$ContextPath,
    [string]$ConfigPath,
    [switch]$ReplaceExisting,
    [switch]$Json
)

$ErrorActionPreference = 'Stop'

function Stop-NovelPublication {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Message,
        [Parameter(Mandatory = $true)]
        [ValidateSet('Business', 'Configuration')]
        [string]$Kind
    )

    $exitCode = if ($Kind -eq 'Business') { 1 } else { 2 }
    if ($Json) {
        [pscustomobject]@{
            Published = $false
            ErrorType = $Kind
            Error = $Message
            ExitCode = $exitCode
        } | ConvertTo-Json -Depth 3
    }
    else { Write-Error $Message -ErrorAction Continue }
    exit $exitCode
}

function ConvertTo-ContextFieldName {
    param([string]$Value, [string]$ManifestPath)
    if ([string]::IsNullOrWhiteSpace($Value)) { throw "manifest 缺少 $ManifestPath" }
    $name = ($Value.Trim() -replace '^\s*-\s*', '' -replace '\s*[：:]\s*$', '')
    if ([string]::IsNullOrWhiteSpace($name)) { throw "manifest 字段名无效: $ManifestPath" }
    return $name
}

function Import-RequiredJsonFile {
    param([string]$Path, [string]$Label)
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { throw "$Label 不存在: $Path" }
    try {
        $raw = Get-Content -LiteralPath $Path -Raw -Encoding UTF8
        $data = $raw | ConvertFrom-Json
    }
    catch { throw "$Label 不是有效 JSON: $Path ($($_.Exception.Message))" }
    return [pscustomobject]@{ Path = (Resolve-Path -LiteralPath $Path).Path; Data = $data }
}

function Assert-PublicationSceneContract {
    param([object]$Contract, [string]$Path)

    $requiredTop = @(
        'schemaVersion', 'projectCode', 'chapterId', 'number', 'revision', 'planStatus',
        'title', 'arcId', 'previousChapterId', 'nextChapterId', 'canonVersion', 'sources',
        'forbiddenReveals', 'povDefault', 'time', 'locations', 'chapterGoal',
        'chapterObstacle', 'chapterChoice', 'chapterCost', 'scenes', 'handoff'
    )
    foreach ($field in $requiredTop) {
        if ($Contract.PSObject.Properties.Name -notcontains $field) { throw "章节契约不满足发布Schema，缺少字段: $field ($Path)" }
    }
    if ([string]$Contract.planStatus -ne 'scene_ready') { throw "只有 planStatus=scene_ready 的章节契约可以发布: $($Contract.planStatus)" }
    try { $revision = [int]$Contract.revision }
    catch { throw "章节契约 revision 不是整数: $($Contract.revision)" }
    if ($revision -lt 1) { throw '章节契约 revision 必须大于等于1' }

    if ($null -eq $Contract.sources -or $Contract.sources.PSObject.Properties.Name -notcontains 'outline' -or
        $Contract.sources.PSObject.Properties.Name -notcontains 'reads') {
        throw '章节契约 sources 必须包含 outline 与 reads'
    }
    if ($null -eq $Contract.handoff -or $Contract.handoff.PSObject.Properties.Name -notcontains 'fromPrevious' -or
        $Contract.handoff.PSObject.Properties.Name -notcontains 'toNext') {
        throw 'scene_ready 章节契约 handoff 必须包含 fromPrevious 与 toNext'
    }

    $scenes = @($Contract.scenes)
    if ($scenes.Count -eq 0) { throw 'scene_ready 章节契约至少需要一个场景' }
    $sceneIds = @{}
    $sceneOrders = @{}
    $requiredScene = @('id', 'order', 'pov', 'locationId', 'time', 'goal', 'obstacle', 'choice', 'cost', 'turn', 'evidence', 'reads', 'writes', 'foreshadowOps', 'outcome', 'hook')
    foreach ($scene in $scenes) {
        foreach ($field in $requiredScene) {
            if ($scene.PSObject.Properties.Name -notcontains $field) { throw "章节契约场景缺少字段: $field" }
        }
        $sceneId = [string]$scene.id
        if ([string]::IsNullOrWhiteSpace($sceneId) -or $sceneIds.ContainsKey($sceneId)) { throw "章节契约场景ID为空或重复: $sceneId" }
        $sceneIds[$sceneId] = $true
        try { $sceneOrder = [int]$scene.order }
        catch { throw "章节契约场景order不是整数: $($scene.order)" }
        if ($sceneOrder -lt 1 -or $sceneOrders.ContainsKey($sceneOrder)) { throw "章节契约场景order无效或重复: $sceneOrder" }
        $sceneOrders[$sceneOrder] = $true
        foreach ($operation in @($scene.writes) + @($scene.foreshadowOps)) {
            if ($null -eq $operation -or $operation.PSObject.Properties.Name -notcontains 'op' -or
                $operation.PSObject.Properties.Name -notcontains 'claimId' -or
                [string]::IsNullOrWhiteSpace([string]$operation.claimId)) {
                throw "章节契约场景 $sceneId 含无效状态操作"
            }
        }
    }
}

if ([string]::IsNullOrWhiteSpace($ChapterPath)) {
    Stop-NovelPublication -Message '发布必须显式提供 -ChapterPath' -Kind Business
}
if ([string]::IsNullOrWhiteSpace($PublishDir)) {
    Stop-NovelPublication -Message '发布必须显式提供 -PublishDir' -Kind Business
}
if ([string]::IsNullOrWhiteSpace($ContextPath)) {
    Stop-NovelPublication -Message '发布必须显式提供 -ContextPath' -Kind Business
}
if (-not (Test-Path -LiteralPath $ChapterPath -PathType Leaf)) {
    Stop-NovelPublication -Message "章节文件不存在: $ChapterPath" -Kind Business
}
if (-not (Test-Path -LiteralPath $ContextPath -PathType Leaf)) {
    Stop-NovelPublication -Message "context 文件不存在: $ContextPath" -Kind Business
}

$sourceItem = Get-Item -LiteralPath $ChapterPath
$contextItem = Get-Item -LiteralPath $ContextPath
if ($sourceItem.Name -notmatch '^第(\d+)章_(.+)\.md$') {
    Stop-NovelPublication -Message "章节文件名不符合发布契约（第N章_章名.md）: $($sourceItem.Name)" -Kind Business
}
$fileChapterNumber = [int]$Matches[1]
$fileChapterTitle = $Matches[2].Trim()
$expectedChapterId = 'CH-{0:D4}' -f $fileChapterNumber

$helperPath = Join-Path $PSScriptRoot 'project-config.ps1'
try {
    if (-not (Test-Path -LiteralPath $helperPath -PathType Leaf)) { throw "项目配置解析器不存在: $helperPath" }
    . $helperPath
    $projectConfig = Import-NovelProjectConfig -ConfigPath $ConfigPath -AnchorPath $sourceItem.FullName
    if ($null -eq $projectConfig) { throw '未找到 *-project.json；发布必须绑定项目 manifest' }

    $canonRegistrySetting = [string](Get-NovelNestedValue -InputObject $projectConfig.Data -Path @('paths', 'canonRegistry'))
    $contractsSetting = [string](Get-NovelNestedValue -InputObject $projectConfig.Data -Path @('paths', 'contracts'))
    $bodySetting = [string](Get-NovelNestedValue -InputObject $projectConfig.Data -Path @('paths', 'body'))
    $workflowSetting = [string](Get-NovelNestedValue -InputObject $projectConfig.Data -Path @('paths', 'workflow'))
    $publishSetting = [string](Get-NovelNestedValue -InputObject $projectConfig.Data -Path @('paths', 'publish'))
    if ([string]::IsNullOrWhiteSpace($publishSetting)) { throw 'manifest 缺少 paths.publish' }
    $publishDirectory = Resolve-NovelProjectPath -ProjectConfig $projectConfig -Path $publishSetting
    $requestedDirectory = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($PublishDir)
    if ([string]::IsNullOrWhiteSpace($canonRegistrySetting)) { throw 'manifest 缺少 paths.canonRegistry' }
    if ([string]::IsNullOrWhiteSpace($contractsSetting)) { throw 'manifest 缺少 paths.contracts；无契约章节不得静默发布' }
    if ([string]::IsNullOrWhiteSpace($bodySetting) -or [string]::IsNullOrWhiteSpace($workflowSetting)) { throw 'manifest 缺少 paths.body 或 paths.workflow' }
    $canonPath = Resolve-NovelProjectPath -ProjectConfig $projectConfig -Path $canonRegistrySetting
    $contractsDirectory = Resolve-NovelProjectPath -ProjectConfig $projectConfig -Path $contractsSetting
    $bodyDirectory = Resolve-NovelProjectPath -ProjectConfig $projectConfig -Path $bodySetting
    $workflowDirectory = Resolve-NovelProjectPath -ProjectConfig $projectConfig -Path $workflowSetting
    if (-not (Test-Path -LiteralPath $bodyDirectory -PathType Container)) { throw "manifest paths.body 目录不存在: $bodyDirectory" }
    if (-not (Test-Path -LiteralPath $workflowDirectory -PathType Container)) { throw "manifest paths.workflow 目录不存在: $workflowDirectory" }
    $sourceWithinBody = Test-NovelPathWithinRoot -Path $sourceItem.FullName -Root $bodyDirectory
    $contextWithinWorkflow = Test-NovelPathWithinRoot -Path $contextItem.FullName -Root $workflowDirectory
    if (-not (Test-Path -LiteralPath $contractsDirectory -PathType Container)) {
        throw "章节契约目录不存在: $contractsDirectory"
    }
    $contractPath = Join-Path $contractsDirectory ($expectedChapterId + '.json')
    if (-not (Test-Path -LiteralPath $contractPath -PathType Leaf)) {
        throw "第${fileChapterNumber}章缺少明确章节契约 $expectedChapterId；必须新增契约或显式修订项目状态，不能静默发布"
    }

    $canonDocument = Import-RequiredJsonFile -Path $canonPath -Label 'Canon 注册表'
    $contractDocument = Import-RequiredJsonFile -Path $contractPath -Label '章节契约'
    Assert-PublicationSceneContract -Contract $contractDocument.Data -Path $contractDocument.Path
    $canonVersionCurrent = [string](Get-NovelObjectProperty -InputObject $canonDocument.Data -Name 'canonVersion')
    $canonProjectCode = [string](Get-NovelObjectProperty -InputObject $canonDocument.Data -Name 'projectCode')
    if ([string]::IsNullOrWhiteSpace($canonVersionCurrent) -or [string]::IsNullOrWhiteSpace($canonProjectCode)) { throw 'Canon 注册表缺少 canonVersion 或 projectCode' }
    $contractChapterId = [string](Get-NovelObjectProperty -InputObject $contractDocument.Data -Name 'chapterId')
    $contractNumberValue = Get-NovelObjectProperty -InputObject $contractDocument.Data -Name 'number'
    $contractCanonVersion = [string](Get-NovelObjectProperty -InputObject $contractDocument.Data -Name 'canonVersion')
    $contractProjectCode = [string](Get-NovelObjectProperty -InputObject $contractDocument.Data -Name 'projectCode')
    $contractTitle = [string](Get-NovelObjectProperty -InputObject $contractDocument.Data -Name 'title')
    if ([string]::IsNullOrWhiteSpace($contractChapterId) -or $null -eq $contractNumberValue -or
        [string]::IsNullOrWhiteSpace($contractCanonVersion) -or [string]::IsNullOrWhiteSpace($contractProjectCode) -or
        [string]::IsNullOrWhiteSpace($contractTitle)) {
        throw '章节契约缺少 projectCode、chapterId、number、title 或 canonVersion'
    }
    try { $contractNumber = [int]$contractNumberValue }
    catch { throw "章节契约 number 不是整数: $contractNumberValue" }
    if ($contractChapterId -ne $expectedChapterId -or $contractNumber -ne $fileChapterNumber) {
        throw "章节契约文件与内部身份不一致: expected=$expectedChapterId/$fileChapterNumber, actual=$contractChapterId/$contractNumber"
    }
    if ($canonProjectCode -ne $projectConfig.ProjectCode -or $contractProjectCode -ne $projectConfig.ProjectCode) {
        throw "projectCode 不一致: manifest=$($projectConfig.ProjectCode), canon=$canonProjectCode, contract=$contractProjectCode"
    }

    $workflow = Get-NovelObjectProperty -InputObject $projectConfig.Data -Name 'workflow'
    if ($null -eq $workflow) { throw 'manifest 缺少 workflow' }
    $chapterField = ConvertTo-ContextFieldName -Value ([string](Get-NovelObjectProperty -InputObject $workflow -Name 'contextChapterField')) -ManifestPath 'workflow.contextChapterField'
    $bodyHashField = ConvertTo-ContextFieldName -Value ([string](Get-NovelObjectProperty -InputObject $workflow -Name 'contextHashField')) -ManifestPath 'workflow.contextHashField'
    $canonVersionField = ConvertTo-ContextFieldName -Value ([string](Get-NovelObjectProperty -InputObject $workflow -Name 'canonVersionField')) -ManifestPath 'workflow.canonVersionField'
    $chapterIdField = ConvertTo-ContextFieldName -Value ([string](Get-NovelObjectProperty -InputObject $workflow -Name 'chapterIdField')) -ManifestPath 'workflow.chapterIdField'
    $canonHashField = ConvertTo-ContextFieldName -Value ([string](Get-NovelObjectProperty -InputObject $workflow -Name 'canonHashField')) -ManifestPath 'workflow.canonHashField'
    $contractHashField = ConvertTo-ContextFieldName -Value ([string](Get-NovelObjectProperty -InputObject $workflow -Name 'contractHashField')) -ManifestPath 'workflow.contractHashField'
    $requiredStages = @(ConvertTo-NovelArray (Get-NovelObjectProperty -InputObject $workflow -Name 'requiredPassedStages') | ForEach-Object { [string]$_ })
    if ($requiredStages.Count -eq 0 -or @($requiredStages | Where-Object { [string]::IsNullOrWhiteSpace($_) }).Count -gt 0) {
        throw 'workflow.requiredPassedStages 必须是非空阶段列表'
    }
    $requiredStages = @($requiredStages | Select-Object -Unique)
}
catch {
    Stop-NovelPublication -Message $_.Exception.Message -Kind Configuration
}

$comparison = if ($IsLinux) { [StringComparison]::Ordinal } else { [StringComparison]::OrdinalIgnoreCase }
if (-not [string]::Equals([IO.Path]::TrimEndingDirectorySeparator($requestedDirectory), [IO.Path]::TrimEndingDirectorySeparator($publishDirectory), $comparison)) {
    Stop-NovelPublication -Message "发布目录与 manifest paths.publish 不一致: $PublishDir" -Kind Business
}
if (-not $sourceWithinBody) {
    Stop-NovelPublication -Message "章节源文件不在 manifest paths.body 内: $($sourceItem.FullName)" -Kind Business
}
if (-not $contextWithinWorkflow) {
    Stop-NovelPublication -Message "context 不在 manifest paths.workflow 内: $($contextItem.FullName)" -Kind Business
}

$content = Get-Content -LiteralPath $sourceItem.FullName -Raw -Encoding UTF8
if ([string]::IsNullOrWhiteSpace($content)) {
    Stop-NovelPublication -Message "章节文件为空: $ChapterPath" -Kind Business
}
$lines = $content -split '\r?\n'
$firstNonEmpty = ($lines | Where-Object { -not [string]::IsNullOrWhiteSpace($_) } | Select-Object -First 1)
if ($firstNonEmpty -notmatch '^#\s+第(\d+|[一二三四五六七八九十百千万〇零两]+)章\s+(.+?)\s*$') {
    Stop-NovelPublication -Message "正文首行必须是 H1 章名，格式为 '# 第N章 章名' 或 '# 第中文章序章 章名'" -Kind Business
}
$h1ChapterRaw = $Matches[1]
$h1ChapterTitle = $Matches[2].Trim()
try { $h1ChapterNumber = ConvertFrom-NovelChineseNumber -Text $h1ChapterRaw }
catch { Stop-NovelPublication -Message $_.Exception.Message -Kind Business }
if ($h1ChapterNumber -ne $fileChapterNumber) {
    Stop-NovelPublication -Message "正文 H1 章号与文件名不一致: H1=$h1ChapterNumber, 文件名=$fileChapterNumber" -Kind Business
}
if ($h1ChapterTitle -ne $fileChapterTitle -or $contractTitle -ne $fileChapterTitle) {
    Stop-NovelPublication -Message "章节标题错绑: 文件名='$fileChapterTitle', H1='$h1ChapterTitle', contract='$contractTitle'" -Kind Business
}

$metadataPatterns = @(
    '> \*\*(本章概要|本章爽点|情绪曲线|涉及角色|涉及地点|章末钩子|下章预告)\*\*',
    '(?m)^#\s*审核结论',
    '(?m)^##\s*(Reading Experience|Read Index|Fact Lock|Stage Status|Stage Handoffs|Script Gate Results|Learnings Diff|Publication)',
    'Workflow Context', '事实锁：', '脚本结果', 'learnings diff'
)
$metadataHits = @($metadataPatterns | Where-Object { $content -match $_ })
if ($metadataHits.Count -gt 0) {
    Stop-NovelPublication -Message "发布稿不得包含生产元数据或审核记录: $($metadataHits -join '; ')" -Kind Business
}

$contextOriginalHash = Get-NovelFileSha256 -Path $contextItem.FullName
$context = Get-Content -LiteralPath $contextItem.FullName -Raw -Encoding UTF8
function Get-RequiredContextValue {
    param([string]$FieldName)
    $pattern = '(?m)^\s*-\s*' + [regex]::Escape($FieldName) + '\s*[：:]\s*(.*?)\s*$'
    $fieldMatches = [regex]::Matches($context, $pattern)
    if ($fieldMatches.Count -ne 1) {
        throw "context 字段必须且只能出现一次: $FieldName（实际 $($fieldMatches.Count) 次）"
    }
    $value = $fieldMatches[0].Groups[1].Value.Trim()
    if ([string]::IsNullOrWhiteSpace($value)) { throw "context 字段不能为空: $FieldName" }
    return $value
}

try {
    $contextChapterRaw = Get-RequiredContextValue -FieldName $chapterField
    $contextBodyHash = (Get-RequiredContextValue -FieldName $bodyHashField).ToLowerInvariant()
    $contextCanonVersion = Get-RequiredContextValue -FieldName $canonVersionField
    $contextChapterId = Get-RequiredContextValue -FieldName $chapterIdField
    $contextCanonHash = (Get-RequiredContextValue -FieldName $canonHashField).ToLowerInvariant()
    $contextContractHash = (Get-RequiredContextValue -FieldName $contractHashField).ToLowerInvariant()
}
catch {
    $transactionMessage = $_.Exception.Message
    $transactionKind = if ($transactionMessage -match '\[BUSINESS\]') { 'Business' } else { 'Configuration' }
    Stop-NovelPublication -Message ($transactionMessage -replace '\[BUSINESS\]', '') -Kind $transactionKind
}

if ($contextChapterRaw -notmatch '^\d+$') {
    Stop-NovelPublication -Message "context 章节号不是正整数: $contextChapterRaw" -Kind Configuration
}
foreach ($hashBinding in @(
    [pscustomobject]@{ Name = $bodyHashField; Value = $contextBodyHash },
    [pscustomobject]@{ Name = $canonHashField; Value = $contextCanonHash },
    [pscustomobject]@{ Name = $contractHashField; Value = $contextContractHash }
)) {
    if ($hashBinding.Value -notmatch '^[0-9a-f]{64}$') {
        Stop-NovelPublication -Message "context $($hashBinding.Name) 不是有效 SHA-256: $($hashBinding.Value)" -Kind Configuration
    }
}

$contextChapterNumber = [int]$contextChapterRaw
if ($contextChapterNumber -ne $fileChapterNumber) {
    Stop-NovelPublication -Message "context 章号与章节文件名不一致: context=$contextChapterNumber, 文件名=$fileChapterNumber" -Kind Business
}
if ($contextItem.Name -notmatch '^第(\d+)章_context\.md$' -or [int]$Matches[1] -ne $contextChapterNumber) {
    Stop-NovelPublication -Message "context 文件名必须与绑定章号一致（第N章_context.md）: $($contextItem.Name)" -Kind Business
}
if ($contextChapterId -ne $expectedChapterId -or $contextChapterId -ne $contractChapterId) {
    Stop-NovelPublication -Message "Chapter ID 错绑: context=$contextChapterId, expected=$expectedChapterId, contract=$contractChapterId" -Kind Business
}
if ($contextCanonVersion -ne $canonVersionCurrent) {
    Stop-NovelPublication -Message "Canon 版本漂移: context=$contextCanonVersion, current=$canonVersionCurrent" -Kind Business
}
if ($contractCanonVersion -ne $canonVersionCurrent) {
    Stop-NovelPublication -Message "章节契约绑定的 Canon 版本已过期: contract=$contractCanonVersion, current=$canonVersionCurrent" -Kind Business
}

$sourceHash = Get-NovelFileSha256 -Path $sourceItem.FullName
$canonHash = Get-NovelFileSha256 -Path $canonDocument.Path
$contractHash = Get-NovelFileSha256 -Path $contractDocument.Path
foreach ($comparison in @(
    [pscustomobject]@{ Label = '正文'; Context = $contextBodyHash; Current = $sourceHash },
    [pscustomobject]@{ Label = 'Canon'; Context = $contextCanonHash; Current = $canonHash },
    [pscustomobject]@{ Label = '章节契约'; Context = $contextContractHash; Current = $contractHash }
)) {
    if ($comparison.Context -ne $comparison.Current) {
        Stop-NovelPublication -Message "$($comparison.Label) SHA-256 漂移: context=$($comparison.Context), current=$($comparison.Current)" -Kind Business
    }
}

try { Assert-NovelStagesPassed -Content $context -RequiredStages $requiredStages }
catch { Stop-NovelPublication -Message $_.Exception.Message -Kind Business }

foreach ($field in @('发布文件', '发布状态', '阻塞原因')) {
    $pattern = '(?m)^\s*-\s*' + [regex]::Escape($field) + '\s*[：:].*$'
    $count = [regex]::Matches($context, $pattern).Count
    if ($count -ne 1) {
        Stop-NovelPublication -Message "context Publication 字段必须且只能出现一次: $field（实际 $count 次）" -Kind Configuration
    }
}

try {
    if (-not (Test-Path -LiteralPath $PublishDir -PathType Container)) {
        New-Item -ItemType Directory -Path $PublishDir | Out-Null
    }
    $publishDirItem = Get-Item -LiteralPath $PublishDir
}
catch {
    Stop-NovelPublication -Message "无法准备发布目录: $($_.Exception.Message)" -Kind Configuration
}
$targetPath = Join-Path $publishDirItem.FullName $sourceItem.Name
if ([string]::Equals($sourceItem.FullName, [System.IO.Path]::GetFullPath($targetPath), [System.StringComparison]::OrdinalIgnoreCase)) {
    Stop-NovelPublication -Message '发布目录不能与正文源目录相同' -Kind Business
}

$replacementTarget = ([System.IO.Path]::GetFullPath($targetPath)).Replace('$', '$$')
$updatedContext = [regex]::Replace($context, '(?m)^\s*-\s*发布文件\s*[：:].*$', "- 发布文件：$replacementTarget")
$updatedContext = [regex]::Replace($updatedContext, '(?m)^\s*-\s*发布状态\s*[：:].*$', '- 发布状态：published')
$updatedContext = [regex]::Replace($updatedContext, '(?m)^\s*-\s*阻塞原因\s*[：:].*$', '- 阻塞原因：')

# Close the validation-to-publication race before entering the file transaction.
if ((Get-NovelFileSha256 -Path $sourceItem.FullName) -ne $contextBodyHash -or
    (Get-NovelFileSha256 -Path $canonDocument.Path) -ne $contextCanonHash -or
    (Get-NovelFileSha256 -Path $contractDocument.Path) -ne $contextContractHash) {
    Stop-NovelPublication -Message '正文、Canon 或章节契约在校验后再次变化，拒绝发布' -Kind Business
}

try {
    $bindingFiles = @(
        [pscustomobject]@{ Label = '正文'; Path = $sourceItem.FullName; Sha256 = $sourceHash },
        [pscustomobject]@{ Label = 'Canon'; Path = $canonDocument.Path; Sha256 = $canonHash },
        [pscustomobject]@{ Label = '章节契约'; Path = $contractDocument.Path; Sha256 = $contractHash }
    )
    $transaction = Invoke-NovelPublicationTransaction `
        -SourcePath $sourceItem.FullName `
        -TargetPath $targetPath `
        -ContextPath $contextItem.FullName `
        -UpdatedContext $updatedContext `
        -ExpectedSourceSha256 $sourceHash `
        -ExpectedContextSha256 $contextOriginalHash `
        -ReplaceExisting:$ReplaceExisting `
        -BindingFiles $bindingFiles
}
catch {
    if ($_.Exception.Message -match '\[BUSINESS\]') {
        Stop-NovelPublication -Message ($_.Exception.Message -replace '\[BUSINESS\]', '') -Kind Business
    }
    Stop-NovelPublication -Message $_.Exception.Message -Kind Configuration
}

$result = [pscustomobject]@{
    Published = $true
    ChapterNumber = $fileChapterNumber
    ChapterId = $expectedChapterId
    Source = $sourceItem.FullName
    SourceSha256 = $sourceHash
    Canon = $canonDocument.Path
    CanonVersion = $canonVersionCurrent
    CanonSha256 = $canonHash
    Contract = $contractDocument.Path
    ContractSha256 = $contractHash
    InputContextSha256 = $contextOriginalHash
    Target = $transaction.TargetPath
    Context = $contextItem.FullName
    ReplacedExistingTarget = $transaction.ReplacedExistingTarget
    CleanupWarnings = @($transaction.CleanupWarnings)
    RequiredPassedStages = @($requiredStages)
    ConfigPath = $projectConfig.Path
}

if ($Json) { $result | ConvertTo-Json -Depth 5 }
else {
    Write-Host '发布成功' -ForegroundColor Green
    Write-Host "章节: $expectedChapterId / 第${fileChapterNumber}章"
    Write-Host "正文 SHA-256: $sourceHash"
    Write-Host "Canon: $canonVersionCurrent / $canonHash"
    Write-Host "契约 SHA-256: $contractHash"
    Write-Host "发布稿: $($result.Target)"
    if ($result.CleanupWarnings.Count -gt 0) {
        Write-Warning ($result.CleanupWarnings -join '; ')
    }
}

exit 0
