<#
.SYNOPSIS
    Create or refresh a chapter workflow context Control Binding.
.DESCRIPTION
    Exit codes: 0=success, 1=business mismatch/not ready, 2=configuration/schema/tool error.
    Binding drift never grants approval: required passed stages become pending and publication
    becomes blocked. JSON mode emits exactly one object.
#>

param(
    [string]$ChapterPath,
    [string]$ContextPath,
    [string]$ConfigPath,
    [switch]$CreateIfMissing,
    [switch]$Json
)

$ErrorActionPreference = 'Stop'

function Stop-ContextBindingSync {
    param(
        [string]$Message,
        [ValidateSet('Business', 'Configuration')]
        [string]$Kind
    )
    $code = if ($Kind -eq 'Business') { 1 } else { 2 }
    if ($Json) {
        [pscustomobject]@{ Success = $false; ErrorType = $Kind; Error = $Message; ExitCode = $code } | ConvertTo-Json -Depth 4
    }
    else { Write-Error $Message -ErrorAction Continue }
    exit $code
}

function ConvertTo-BindingFieldName {
    param([string]$Value, [string]$ManifestPath)
    if ([string]::IsNullOrWhiteSpace($Value)) { throw "manifest 缺少 $ManifestPath" }
    $name = ($Value.Trim() -replace '^\s*-\s*', '' -replace '\s*[：:]\s*$', '')
    if ([string]::IsNullOrWhiteSpace($name)) { throw "manifest 字段名无效: $ManifestPath" }
    return $name
}

function Import-RequiredJson {
    param([string]$Path, [string]$Label)
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { throw "$Label 不存在: $Path" }
    try {
        $raw = Get-Content -LiteralPath $Path -Raw -Encoding UTF8
        $data = $raw | ConvertFrom-Json
    }
    catch { throw "$Label 不是有效 JSON: $Path ($($_.Exception.Message))" }
    return [pscustomobject]@{ Path = (Resolve-Path -LiteralPath $Path).Path; Data = $data }
}

function New-MinimalWorkflowContext {
    param(
        [int]$ChapterNumber,
        [string]$ChapterId,
        [string]$ChapterTitle,
        [string]$ProjectCode,
        [string]$ManifestPath,
        [string]$ChapterFullPath,
        [object[]]$BindingFields
    )

    $bindingLines = @($BindingFields | ForEach-Object { "- $($_.Name)：$($_.Value)" }) -join "`n"
    return @"
# 第${ChapterNumber}章 Workflow Context

## Control Binding
$bindingLines

## Chapter Scope
- 项目码：$ProjectCode
- 项目 manifest：$ManifestPath
- 正文文件：$ChapterFullPath
- 发布目标：
- 章节号与章名：第${ChapterNumber}章《$ChapterTitle》
- 所在篇：
- 上章承接 / 下章约束：

## Reading Experience
- 模式 / 题材 / 本章想让读者等什么：
- 人物各自的打算 / 改变局面的行动：
- 候选差异与取舍 / 评读身份：
- 初读停顿、误解或惊喜的位置：
- 兑现或推进的证据 / 尚未揭晓：
- 章末余味 / 下一步受谁影响：
- 保留的好句或反应 / 仍待作者决定：

## Read Index
| 阶段 | 文件 | 小节/行号 | 用途 |
|---|---|---|---|

## Fact Lock
- 已发生事实：
- 计划事实：
- 待确认事实：
- 结构通过后不可变事实：

## Stage Status
| 阶段 | 状态 | 阻塞问题 | 返工路由 |
|---|---|---|---|
| generator | pending |  |  |
| review-optimizer | pending |  |  |
| style-transfer | pending |  |  |
| final-review | pending |  |  |
| final-gate | pending |  |  |
| learnings-sync | pending |  |  |

## Stage Handoffs
### Generator
- 状态：
- 实际读取：
- 核心事件 / 选择 / 代价：
- 章末状态：
- 待审疑点：

### Review
- 结论 / 阻塞问题：
- 证据与最小修法：
- Fact Lock：
- 返工路由：

### Style
- 场景分类 / 样本：
- 采用 / 禁借机制：
- Fact Lock 核对：
- 严格路径：

### Final Review
- 修改摘要：
- 未解决项：
- Fact Lock 核对：
- 脚本硬问题：

## Script Gate Results
| 命令 | 结果 | 摘要 | 处理 |
|---|---|---|---|

## Learnings Diff
- Source：
- CHARACTERS.md：
- LOCATIONS.md：
- PLOT_POINTS.md：
- STORY_BIBLE.md：
- ERRORS.md：
- Sync Verification：

## Publication
- 发布文件：
- 发布状态：blocked
- 阻塞原因：新建context，需完成审核
"@
}

function Set-RequiredStagesPending {
    param([string]$Content, [string[]]$RequiredStages)
    $section = Get-NovelStageSection -Content $Content
    $updated = $section.Value
    foreach ($stage in $RequiredStages) {
        $row = Get-NovelStageRow -Section $updated -Stage $stage
        $replacement = "| $stage | pending | 控制绑定已变化 | 重新审核 |"
        $updated = $updated.Remove($row.Index, $row.Length).Insert($row.Index, $replacement)
    }
    return $Content.Substring(0, $section.Index) + $updated + $Content.Substring($section.Index + $section.Length)
}

function Set-PublicationBlocked {
    param([string]$Content)
    $updated = $Content
    foreach ($field in @('发布状态', '阻塞原因')) {
        $pattern = '(?m)^\s*-\s*' + [regex]::Escape($field) + '\s*[：:].*$'
        $matches = [regex]::Matches($updated, $pattern)
        if ($matches.Count -ne 1) { throw "Publication 字段必须且只能有一项 $field（实际 $($matches.Count) 项）" }
    }
    $updated = [regex]::Replace($updated, '(?m)^\s*-\s*发布状态\s*[：:].*$', '- 发布状态：blocked')
    $updated = [regex]::Replace($updated, '(?m)^\s*-\s*阻塞原因\s*[：:].*$', '- 阻塞原因：控制绑定已变化，需重新审核')
    return $updated
}

function Set-CanonicalControlBinding {
    param([string]$Content, [object[]]$BindingFields)
    $normalized = $Content -replace "`r`n", "`n"
    $normalized = [regex]::Replace($normalized, '(?ms)^## Control Binding\s*\n.*?(?=^##\s|\z)', '')
    foreach ($field in $BindingFields) {
        $linePattern = '(?m)^\s*-\s*' + [regex]::Escape($field.Name) + '\s*[：:].*\n?'
        $normalized = [regex]::Replace($normalized, $linePattern, '')
    }
    $heading = [regex]::Match($normalized, '(?m)^#\s+.+$')
    if (-not $heading.Success) { throw 'context 缺少 H1 标题，无法插入 Control Binding' }
    $bindingLines = @($BindingFields | ForEach-Object { "- $($_.Name)：$($_.Value)" }) -join "`n"
    $block = "## Control Binding`n$bindingLines"
    $before = $normalized.Substring(0, $heading.Index + $heading.Length).TrimEnd()
    $after = $normalized.Substring($heading.Index + $heading.Length).TrimStart("`r", "`n")
    return ($before + "`n`n" + $block + "`n`n" + $after).TrimEnd() + "`n"
}

function Write-ContextTransactional {
    param([string]$Path, [string]$Content)
    $directory = Split-Path -Parent ([System.IO.Path]::GetFullPath($Path))
    if (-not (Test-Path -LiteralPath $directory -PathType Container)) { throw "context 目录不存在: $directory" }
    $id = [guid]::NewGuid().ToString('N')
    $temporary = Join-Path $directory ('.context-new-' + $id + '.tmp')
    $backup = Join-Path $directory ('.context-old-' + $id + '.bak')
    $existed = Test-Path -LiteralPath $Path -PathType Leaf
    $backedUp = $false
    $installed = $false
    try {
        Set-NovelUtf8NoBomContent -Path $temporary -Content $Content
        $roundTrip = Get-Content -LiteralPath $temporary -Raw -Encoding UTF8
        if (-not [string]::Equals($roundTrip, $Content, [System.StringComparison]::Ordinal)) { throw '临时 context 内容校验失败' }
        if ($existed) {
            Move-Item -LiteralPath $Path -Destination $backup
            $backedUp = $true
        }
        Move-Item -LiteralPath $temporary -Destination $Path
        $installed = $true
        $written = Get-Content -LiteralPath $Path -Raw -Encoding UTF8
        if (-not [string]::Equals($written, $Content, [System.StringComparison]::Ordinal)) { throw 'context 写入后内容校验失败' }
        if ($backedUp -and (Test-Path -LiteralPath $backup -PathType Leaf)) { Remove-Item -LiteralPath $backup -Force }
    }
    catch {
        $failure = $_.Exception.Message
        $rollbackErrors = @()
        if ($installed -and (Test-Path -LiteralPath $Path -PathType Leaf)) {
            try { Remove-Item -LiteralPath $Path -Force }
            catch { $rollbackErrors += $_.Exception.Message }
        }
        if ($backedUp -and (Test-Path -LiteralPath $backup -PathType Leaf)) {
            try { Move-Item -LiteralPath $backup -Destination $Path -Force }
            catch { $rollbackErrors += $_.Exception.Message }
        }
        if (Test-Path -LiteralPath $temporary -PathType Leaf) {
            try { Remove-Item -LiteralPath $temporary -Force }
            catch { $rollbackErrors += $_.Exception.Message }
        }
        if (Test-Path -LiteralPath $backup -PathType Leaf) { $rollbackErrors += "保留原 context 备份：$backup" }
        $suffix = if ($rollbackErrors.Count -gt 0) { '; 回滚异常: ' + ($rollbackErrors -join ' | ') } else { '; 已恢复原context' }
        throw "context 事务写入失败: $failure$suffix"
    }
}

if ([string]::IsNullOrWhiteSpace($ChapterPath) -or [string]::IsNullOrWhiteSpace($ContextPath)) {
    Stop-ContextBindingSync -Message '必须提供 -ChapterPath 与 -ContextPath' -Kind Configuration
}
if (-not (Test-Path -LiteralPath $ChapterPath -PathType Leaf)) {
    Stop-ContextBindingSync -Message "章节文件不存在: $ChapterPath" -Kind Business
}

$helperPath = Join-Path $PSScriptRoot 'project-config.ps1'
try {
    if (-not (Test-Path -LiteralPath $helperPath -PathType Leaf)) { throw "项目配置解析器不存在: $helperPath" }
    . $helperPath
    $projectConfig = Import-NovelProjectConfig -ConfigPath $ConfigPath -AnchorPath $ChapterPath
    if ($null -eq $projectConfig) { throw '未发现 *-project.json；同步绑定必须使用 manifest' }

    $bodySetting = [string](Get-NovelNestedValue -InputObject $projectConfig.Data -Path @('paths', 'body'))
    $workflowSetting = [string](Get-NovelNestedValue -InputObject $projectConfig.Data -Path @('paths', 'workflow'))
    $canonSetting = [string](Get-NovelNestedValue -InputObject $projectConfig.Data -Path @('paths', 'canonRegistry'))
    $contractsSetting = [string](Get-NovelNestedValue -InputObject $projectConfig.Data -Path @('paths', 'contracts'))
    if ([string]::IsNullOrWhiteSpace($bodySetting) -or [string]::IsNullOrWhiteSpace($workflowSetting) -or
        [string]::IsNullOrWhiteSpace($canonSetting) -or [string]::IsNullOrWhiteSpace($contractsSetting)) {
        throw 'manifest 缺少 paths.body/workflow/canonRegistry/contracts'
    }
    $bodyDirectory = Resolve-NovelProjectPath -ProjectConfig $projectConfig -Path $bodySetting
    $workflowDirectory = Resolve-NovelProjectPath -ProjectConfig $projectConfig -Path $workflowSetting
    $canonPath = Resolve-NovelProjectPath -ProjectConfig $projectConfig -Path $canonSetting
    $contractsDirectory = Resolve-NovelProjectPath -ProjectConfig $projectConfig -Path $contractsSetting
    if (-not (Test-Path -LiteralPath $bodyDirectory -PathType Container)) { throw "paths.body 目录不存在: $bodyDirectory" }
    if (-not (Test-Path -LiteralPath $workflowDirectory -PathType Container)) { throw "paths.workflow 目录不存在: $workflowDirectory" }
    if (-not (Test-Path -LiteralPath $contractsDirectory -PathType Container)) { throw "paths.contracts 目录不存在: $contractsDirectory" }

    $workflow = Get-NovelObjectProperty -InputObject $projectConfig.Data -Name 'workflow'
    if ($null -eq $workflow) { throw 'manifest 缺少 workflow' }
    $fieldNames = @(
        ConvertTo-BindingFieldName -Value ([string](Get-NovelObjectProperty -InputObject $workflow -Name 'contextChapterField')) -ManifestPath 'workflow.contextChapterField'
        ConvertTo-BindingFieldName -Value ([string](Get-NovelObjectProperty -InputObject $workflow -Name 'chapterIdField')) -ManifestPath 'workflow.chapterIdField'
        ConvertTo-BindingFieldName -Value ([string](Get-NovelObjectProperty -InputObject $workflow -Name 'contextHashField')) -ManifestPath 'workflow.contextHashField'
        ConvertTo-BindingFieldName -Value ([string](Get-NovelObjectProperty -InputObject $workflow -Name 'canonVersionField')) -ManifestPath 'workflow.canonVersionField'
        ConvertTo-BindingFieldName -Value ([string](Get-NovelObjectProperty -InputObject $workflow -Name 'canonHashField')) -ManifestPath 'workflow.canonHashField'
        ConvertTo-BindingFieldName -Value ([string](Get-NovelObjectProperty -InputObject $workflow -Name 'contractHashField')) -ManifestPath 'workflow.contractHashField'
    )
    if (@($fieldNames | Select-Object -Unique).Count -ne 6) { throw 'workflow Control Binding 六字段名必须互不相同' }
    $requiredStages = @(ConvertTo-NovelArray (Get-NovelObjectProperty -InputObject $workflow -Name 'requiredPassedStages') | ForEach-Object { [string]$_ })
    if ($requiredStages.Count -eq 0 -or @($requiredStages | Where-Object { [string]::IsNullOrWhiteSpace($_) }).Count -gt 0) {
        throw 'workflow.requiredPassedStages 必须是非空列表'
    }
    $requiredStages = @($requiredStages | Select-Object -Unique)
}
catch { Stop-ContextBindingSync -Message $_.Exception.Message -Kind Configuration }

$chapterItem = Get-Item -LiteralPath $ChapterPath
$contextFullPath = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($ContextPath)
if (-not (Test-NovelPathWithinRoot -Path $chapterItem.FullName -Root $bodyDirectory)) {
    Stop-ContextBindingSync -Message "章节文件不在 manifest paths.body 内: $($chapterItem.FullName)" -Kind Business
}
if (-not (Test-NovelPathWithinRoot -Path $contextFullPath -Root $workflowDirectory)) {
    Stop-ContextBindingSync -Message "context 不在 manifest paths.workflow 内: $contextFullPath" -Kind Business
}
if ($chapterItem.Name -notmatch '^第(\d+)章_(.+)\.md$') {
    Stop-ContextBindingSync -Message "章节文件名不符合第N章_章名.md: $($chapterItem.Name)" -Kind Business
}
$chapterNumber = [int]$Matches[1]
$fileTitle = $Matches[2].Trim()
$chapterId = 'CH-{0:D4}' -f $chapterNumber
if ([System.IO.Path]::GetFileName($contextFullPath) -ne "第${chapterNumber}章_context.md") {
    Stop-ContextBindingSync -Message "context 文件名必须为 第${chapterNumber}章_context.md" -Kind Business
}

try {
    $chapterContent = Get-Content -LiteralPath $chapterItem.FullName -Raw -Encoding UTF8
    $firstLine = ($chapterContent -split '\r?\n' | Where-Object { -not [string]::IsNullOrWhiteSpace($_) } | Select-Object -First 1)
    if ($firstLine -notmatch '^#\s+第(\d+|[一二三四五六七八九十百千万〇零两]+)章\s+(.+?)\s*$') {
        Stop-ContextBindingSync -Message '正文 H1 章名格式无效' -Kind Business
    }
    $h1Number = ConvertFrom-NovelChineseNumber -Text $Matches[1]
    $h1Title = $Matches[2].Trim()
    if ($h1Number -ne $chapterNumber -or $h1Title -ne $fileTitle) {
        Stop-ContextBindingSync -Message "文件名与 H1 错绑: file=$chapterNumber/$fileTitle, H1=$h1Number/$h1Title" -Kind Business
    }

    $canonDocument = Import-RequiredJson -Path $canonPath -Label 'Canon 注册表'
    $contractPath = Join-Path $contractsDirectory ($chapterId + '.json')
    if (-not (Test-Path -LiteralPath $contractPath -PathType Leaf)) {
        Stop-ContextBindingSync -Message "缺少章节契约: $contractPath" -Kind Configuration
    }
    $contractDocument = Import-RequiredJson -Path $contractPath -Label '章节契约'
    $canonVersion = [string](Get-NovelObjectProperty -InputObject $canonDocument.Data -Name 'canonVersion')
    $canonProjectCode = [string](Get-NovelObjectProperty -InputObject $canonDocument.Data -Name 'projectCode')
    $contractProjectCode = [string](Get-NovelObjectProperty -InputObject $contractDocument.Data -Name 'projectCode')
    $contractChapterId = [string](Get-NovelObjectProperty -InputObject $contractDocument.Data -Name 'chapterId')
    $contractNumber = Get-NovelObjectProperty -InputObject $contractDocument.Data -Name 'number'
    $contractTitle = [string](Get-NovelObjectProperty -InputObject $contractDocument.Data -Name 'title')
    $contractCanonVersion = [string](Get-NovelObjectProperty -InputObject $contractDocument.Data -Name 'canonVersion')
    $contractStatus = [string](Get-NovelObjectProperty -InputObject $contractDocument.Data -Name 'planStatus')
    if ([string]::IsNullOrWhiteSpace($canonVersion) -or [string]::IsNullOrWhiteSpace($canonProjectCode) -or
        [string]::IsNullOrWhiteSpace($contractProjectCode) -or [string]::IsNullOrWhiteSpace($contractChapterId) -or
        $null -eq $contractNumber -or [string]::IsNullOrWhiteSpace($contractTitle) -or
        [string]::IsNullOrWhiteSpace($contractCanonVersion) -or [string]::IsNullOrWhiteSpace($contractStatus)) {
        throw 'Canon 或章节契约缺少必需身份字段'
    }
    if ($contractStatus -ne 'scene_ready') {
        Stop-ContextBindingSync -Message "章节契约尚未 scene_ready: $contractStatus" -Kind Business
    }
    if ($canonProjectCode -ne $projectConfig.ProjectCode -or $contractProjectCode -ne $projectConfig.ProjectCode) {
        Stop-ContextBindingSync -Message "projectCode 错绑: manifest=$($projectConfig.ProjectCode), canon=$canonProjectCode, contract=$contractProjectCode" -Kind Business
    }
    if ($contractChapterId -ne $chapterId -or [int]$contractNumber -ne $chapterNumber) {
        Stop-ContextBindingSync -Message "章节契约身份错绑: expected=$chapterId/$chapterNumber, actual=$contractChapterId/$contractNumber" -Kind Business
    }
    if ($contractTitle -ne $fileTitle) {
        Stop-ContextBindingSync -Message "章节契约标题错绑: file='$fileTitle', contract='$contractTitle'" -Kind Business
    }
    if ($contractCanonVersion -ne $canonVersion) {
        Stop-ContextBindingSync -Message "章节契约 Canon 版本错绑: canon=$canonVersion, contract=$contractCanonVersion" -Kind Business
    }

    $bodyHash = Get-NovelFileSha256 -Path $chapterItem.FullName
    $canonHash = Get-NovelFileSha256 -Path $canonDocument.Path
    $contractHash = Get-NovelFileSha256 -Path $contractDocument.Path
}
catch {
    Stop-ContextBindingSync -Message $_.Exception.Message -Kind Configuration
}

$bindingValues = @([string]$chapterNumber, $chapterId, $bodyHash, $canonVersion, $canonHash, $contractHash)
$bindingFields = @()
for ($i = 0; $i -lt 6; $i++) {
    $bindingFields += [pscustomobject]@{ Name = [string]$fieldNames[$i]; Value = [string]$bindingValues[$i] }
}

$created = $false
$bindingChanged = $false
$contextUpdated = $false
$invalidatedStages = @()

if (-not (Test-Path -LiteralPath $contextFullPath -PathType Leaf)) {
    if (-not $CreateIfMissing) {
        Stop-ContextBindingSync -Message "context 不存在；如需创建请传入 -CreateIfMissing: $contextFullPath" -Kind Business
    }
    $newContent = New-MinimalWorkflowContext -ChapterNumber $chapterNumber -ChapterId $chapterId -ChapterTitle $fileTitle -ProjectCode $projectConfig.ProjectCode -ManifestPath $projectConfig.Path -ChapterFullPath $chapterItem.FullName -BindingFields $bindingFields
    $created = $true
    $contextUpdated = $true
}
else {
    try { $oldContent = Get-Content -LiteralPath $contextFullPath -Raw -Encoding UTF8 }
    catch { Stop-ContextBindingSync -Message "读取 context 失败: $($_.Exception.Message)" -Kind Configuration }

    foreach ($field in $bindingFields) {
        $pattern = '(?m)^\s*-\s*' + [regex]::Escape($field.Name) + '\s*[：:]\s*(.*?)\s*$'
        $matches = [regex]::Matches($oldContent, $pattern)
        if ($matches.Count -ne 1 -or $matches[0].Groups[1].Value.Trim() -ne $field.Value) {
            $bindingChanged = $true
        }
    }
    try {
        $newContent = Set-CanonicalControlBinding -Content $oldContent -BindingFields $bindingFields
        if ($bindingChanged) {
            $newContent = Set-RequiredStagesPending -Content $newContent -RequiredStages $requiredStages
            $newContent = Set-PublicationBlocked -Content $newContent
            $invalidatedStages = @($requiredStages)
        }
    }
    catch { Stop-ContextBindingSync -Message $_.Exception.Message -Kind Configuration }
    $oldNormalized = ($oldContent -replace "`r`n", "`n").TrimEnd() + "`n"
    $contextUpdated = -not [string]::Equals($oldNormalized, $newContent, [System.StringComparison]::Ordinal)
}

if ($contextUpdated) {
    try { Write-ContextTransactional -Path $contextFullPath -Content $newContent }
    catch { Stop-ContextBindingSync -Message $_.Exception.Message -Kind Configuration }
}

$result = [pscustomobject]@{
    Success = $true
    Created = $created
    ContextUpdated = $contextUpdated
    BindingChanged = $bindingChanged
    ChapterNumber = $chapterNumber
    ChapterId = $chapterId
    ChapterTitle = $fileTitle
    Context = $contextFullPath
    BodySha256 = $bodyHash
    CanonVersion = $canonVersion
    CanonSha256 = $canonHash
    ContractSha256 = $contractHash
    InvalidatedStages = @($invalidatedStages)
    ExitCode = 0
}

if ($Json) { $result | ConvertTo-Json -Depth 5 }
else {
    $action = if ($created) { '已创建' } elseif ($contextUpdated) { '已更新' } else { '无变化' }
    Write-Host "context Control Binding ${action}: $contextFullPath" -ForegroundColor Green
    if ($bindingChanged) { Write-Warning '控制绑定已变化；必需阶段已置为 pending，发布已阻断。' }
}
exit 0
