<#
.SYNOPSIS
    Shared, PowerShell 5.1-compatible project configuration helpers for novel scripts.
.DESCRIPTION
    This file is a dot-sourced library. Project configuration is discovered from an explicit
    -ConfigPath or by walking upward from an anchor path and finding exactly one *-project.json.
#>

function Get-NovelObjectProperty {
    param(
        [AllowNull()]
        [object]$InputObject,
        [Parameter(Mandatory = $true)]
        [string]$Name
    )

    if ($null -eq $InputObject) { return $null }
    if ($InputObject -is [System.Collections.IDictionary]) {
        if ($InputObject.Contains($Name)) { return $InputObject[$Name] }
        return $null
    }

    $property = $InputObject.PSObject.Properties[$Name]
    if ($null -ne $property) { return $property.Value }
    return $null
}

function Get-NovelNestedValue {
    param(
        [AllowNull()]
        [object]$InputObject,
        [Parameter(Mandatory = $true)]
        [string[]]$Path
    )

    $current = $InputObject
    foreach ($part in $Path) {
        $current = Get-NovelObjectProperty -InputObject $current -Name $part
        if ($null -eq $current) { return $null }
    }
    return $current
}

function ConvertTo-NovelArray {
    param([AllowNull()][object]$Value)

    if ($null -eq $Value) { return @() }
    if ($Value -is [string]) { return @($Value) }
    if ($Value -is [System.Collections.IDictionary]) { return @($Value) }
    if ($Value -is [System.Collections.IEnumerable]) { return @($Value) }
    return @($Value)
}

function ConvertTo-NovelBoolean {
    param(
        [AllowNull()]
        [object]$Value,
        [Parameter(Mandatory = $true)]
        [string]$FieldName
    )

    if ($null -eq $Value) { return $null }
    if ($Value -is [bool]) { return $Value }
    if ($Value -is [byte] -or $Value -is [int16] -or $Value -is [int32] -or $Value -is [int64]) {
        if ([int64]$Value -eq 0) { return $false }
        if ([int64]$Value -eq 1) { return $true }
    }

    $text = ([string]$Value).Trim().ToLowerInvariant()
    if ($text -in @('true', '1', 'yes', 'on')) { return $true }
    if ($text -in @('false', '0', 'no', 'off')) { return $false }
    throw "配置字段 $FieldName 必须是布尔值，实际为: $Value"
}

function Resolve-NovelProjectConfigPath {
    param(
        [string]$ConfigPath,
        [string]$AnchorPath
    )

    if (-not [string]::IsNullOrWhiteSpace($ConfigPath)) {
        if (-not (Test-Path -LiteralPath $ConfigPath -PathType Leaf)) {
            throw "项目配置文件不存在: $ConfigPath"
        }
        return (Resolve-Path -LiteralPath $ConfigPath).Path
    }

    $startDirectory = $null
    if (-not [string]::IsNullOrWhiteSpace($AnchorPath) -and (Test-Path -LiteralPath $AnchorPath)) {
        $anchorItem = Get-Item -LiteralPath $AnchorPath
        if ($anchorItem.PSIsContainer) { $startDirectory = $anchorItem.FullName }
        else { $startDirectory = $anchorItem.Directory.FullName }
    }
    if ([string]::IsNullOrWhiteSpace($startDirectory)) {
        $startDirectory = (Get-Location).Path
    }

    $directory = [System.IO.DirectoryInfo]$startDirectory
    while ($null -ne $directory) {
        $candidates = @(Get-ChildItem -LiteralPath $directory.FullName -Filter '*-project.json' -File -ErrorAction SilentlyContinue)
        if ($candidates.Count -gt 1) {
            throw "目录中存在多个 *-project.json，必须显式传入 -ConfigPath: $($directory.FullName)"
        }
        if ($candidates.Count -eq 1) { return $candidates[0].FullName }
        $directory = $directory.Parent
    }
    return $null
}

function Import-NovelProjectConfig {
    param(
        [string]$ConfigPath,
        [string]$AnchorPath
    )

    $resolvedPath = Resolve-NovelProjectConfigPath -ConfigPath $ConfigPath -AnchorPath $AnchorPath
    if ([string]::IsNullOrWhiteSpace($resolvedPath)) { return $null }

    try {
        $raw = Get-Content -LiteralPath $resolvedPath -Raw -Encoding UTF8
        $data = $raw | ConvertFrom-Json
    }
    catch {
        throw "项目配置不是有效 JSON: $resolvedPath ($($_.Exception.Message))"
    }

    $projectCode = Get-NovelNestedValue -InputObject $data -Path @('projectCode')
    if ([string]::IsNullOrWhiteSpace([string]$projectCode)) {
        throw "项目配置缺少 projectCode: $resolvedPath"
    }

    return [pscustomobject]@{
        Path = $resolvedPath
        Root = Split-Path -Parent $resolvedPath
        Data = $data
        ProjectCode = [string]$projectCode
    }
}

function Resolve-NovelProjectPath {
    param(
        [Parameter(Mandatory = $true)]
        [object]$ProjectConfig,
        [Parameter(Mandatory = $true)]
        [string]$Path
    )

    $expanded = [Environment]::ExpandEnvironmentVariables($Path)
    if ([System.IO.Path]::IsPathRooted($expanded)) {
        return [System.IO.Path]::GetFullPath($expanded)
    }
    return [System.IO.Path]::GetFullPath((Join-Path $ProjectConfig.Root $expanded))
}

function Get-NovelStageSection {
    param([string]$Content)
    $sections = [regex]::Matches($Content, '(?ms)^##[ \t]+Stage Status[ \t]*\r?\n.*?(?=^#{1,2}[ \t]|\z)')
    if ($sections.Count -ne 1) { throw "context 必须且只能有一个 Stage Status 区块（实际 $($sections.Count) 个）" }
    return $sections[0]
}

function Get-NovelStageRow {
    param([string]$Section, [string]$Stage)
    $pattern = '(?mi)^[ \t]*\|[ \t]*' + [regex]::Escape($Stage) + '[ \t]*\|(?<status>[^|\r\n]*)(?:\|[^\r\n]*)?(?=\r?$)'
    $rows = [regex]::Matches($Section, $pattern)
    if ($rows.Count -ne 1) { throw "Stage Status 必须且只能有一行 $Stage（实际 $($rows.Count) 行）" }
    return $rows[0]
}

function Assert-NovelStagesPassed {
    param([string]$Content, [string[]]$RequiredStages)
    $section = Get-NovelStageSection -Content $Content
    foreach ($stage in $RequiredStages) {
        $row = Get-NovelStageRow -Section $section.Value -Stage $stage
        if ($row.Groups['status'].Value.Trim() -cne 'passed' -or -not $row.Value.TrimEnd().EndsWith('|')) {
            throw "Stage Status 未通过必需阶段: $stage"
        }
    }
}

function Test-NovelPathWithinRoot {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Path,
        [Parameter(Mandatory = $true)]
        [string]$Root
    )

    $fullPath = [System.IO.Path]::GetFullPath($Path)
    $fullRoot = [System.IO.Path]::GetFullPath($Root).TrimEnd([System.IO.Path]::DirectorySeparatorChar, [System.IO.Path]::AltDirectorySeparatorChar)
    $comparison = if ($IsLinux) { [StringComparison]::Ordinal } else { [StringComparison]::OrdinalIgnoreCase }
    if ([string]::Equals($fullPath, $fullRoot, $comparison)) { return $true }
    $rootPrefix = $fullRoot + [System.IO.Path]::DirectorySeparatorChar
    return $fullPath.StartsWith($rootPrefix, $comparison)
}

function ConvertFrom-NovelChineseNumber {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Text
    )

    if ($Text -match '^\d+$') { return [int]$Text }
    $digits = @{ '零' = 0; '〇' = 0; '一' = 1; '二' = 2; '两' = 2; '三' = 3; '四' = 4; '五' = 5; '六' = 6; '七' = 7; '八' = 8; '九' = 9 }
    $smallUnits = @{ '十' = 10; '百' = 100; '千' = 1000 }
    $total = 0
    $section = 0
    $number = 0
    foreach ($character in $Text.ToCharArray()) {
        $token = [string]$character
        if ($digits.ContainsKey($token)) {
            $number = [int]$digits[$token]
        }
        elseif ($smallUnits.ContainsKey($token)) {
            $unit = [int]$smallUnits[$token]
            if ($number -eq 0) { $number = 1 }
            $section += $number * $unit
            $number = 0
        }
        elseif ($token -eq '万') {
            $section += $number
            if ($section -eq 0) { $section = 1 }
            $total += $section * 10000
            $section = 0
            $number = 0
        }
        else { throw "无法解析中文章序: $Text" }
    }
    return $total + $section + $number
}

function ConvertTo-NovelRuleEntry {
    param(
        [Parameter(Mandatory = $true)]
        [object]$Entry,
        [Parameter(Mandatory = $true)]
        [string]$Scope,
        [Parameter(Mandatory = $true)]
        [int]$Index
    )

    if ($Entry -is [string]) {
        $id = "$Scope-$Index"
        $pattern = [string]$Entry
        $replacement = ''
        $reason = ''
    }
    else {
        $id = [string](Get-NovelObjectProperty -InputObject $Entry -Name 'id')
        $pattern = [string](Get-NovelObjectProperty -InputObject $Entry -Name 'pattern')
        $replacement = [string](Get-NovelObjectProperty -InputObject $Entry -Name 'replacement')
        $reason = [string](Get-NovelObjectProperty -InputObject $Entry -Name 'reason')
        if ([string]::IsNullOrWhiteSpace($id)) { $id = "$Scope-$Index" }
    }

    if ([string]::IsNullOrWhiteSpace($pattern)) {
        throw "禁词规则 $Scope[$Index] 缺少 pattern"
    }
    try {
        $compiled = New-Object System.Text.RegularExpressions.Regex(
            $pattern,
            [System.Text.RegularExpressions.RegexOptions]::None,
            [TimeSpan]::FromSeconds(2)
        )
    }
    catch {
        throw "禁词规则 $id 的 pattern 不是有效正则: $pattern ($($_.Exception.Message))"
    }

    return [pscustomobject]@{
        Id = $id
        Pattern = $pattern
        Replacement = $replacement
        Reason = $reason
        Scope = $Scope
        Regex = $compiled
    }
}

function Import-NovelQualityRules {
    param(
        [AllowNull()]
        [object]$ProjectConfig,
        [string]$RulesPath
    )

    $resolvedPath = $null
    if (-not [string]::IsNullOrWhiteSpace($RulesPath)) {
        if ([System.IO.Path]::IsPathRooted($RulesPath)) {
            $resolvedPath = [System.IO.Path]::GetFullPath($RulesPath)
        }
        elseif ($null -ne $ProjectConfig) {
            $resolvedPath = Resolve-NovelProjectPath -ProjectConfig $ProjectConfig -Path $RulesPath
        }
        else {
            $resolvedPath = [System.IO.Path]::GetFullPath((Join-Path (Get-Location).Path $RulesPath))
        }
    }
    elseif ($null -ne $ProjectConfig) {
        $configuredPath = Get-NovelNestedValue -InputObject $ProjectConfig.Data -Path @('quality', 'forbiddenTermsFile')
        if (-not [string]::IsNullOrWhiteSpace([string]$configuredPath)) {
            $resolvedPath = Resolve-NovelProjectPath -ProjectConfig $ProjectConfig -Path ([string]$configuredPath)
        }
    }

    if ([string]::IsNullOrWhiteSpace($resolvedPath)) {
        return [pscustomobject]@{ Path = $null; AncientHard = @(); GlobalHard = @(); Warnings = @() }
    }
    if (-not (Test-Path -LiteralPath $resolvedPath -PathType Leaf)) {
        throw "禁词配置文件不存在: $resolvedPath"
    }

    try {
        $raw = Get-Content -LiteralPath $resolvedPath -Raw -Encoding UTF8
        $data = $raw | ConvertFrom-Json
    }
    catch {
        throw "禁词配置不是有效 JSON: $resolvedPath ($($_.Exception.Message))"
    }

    $ancient = @()
    $global = @()
    $warnings = @()
    $index = 0
    foreach ($entry in @(ConvertTo-NovelArray (Get-NovelObjectProperty -InputObject $data -Name 'ancientHard'))) {
        $index++
        $ancient += ConvertTo-NovelRuleEntry -Entry $entry -Scope 'ancientHard' -Index $index
    }
    $index = 0
    foreach ($entry in @(ConvertTo-NovelArray (Get-NovelObjectProperty -InputObject $data -Name 'globalHard'))) {
        $index++
        $global += ConvertTo-NovelRuleEntry -Entry $entry -Scope 'globalHard' -Index $index
    }
    $index = 0
    foreach ($entry in @(ConvertTo-NovelArray (Get-NovelObjectProperty -InputObject $data -Name 'warnings'))) {
        $index++
        $warnings += ConvertTo-NovelRuleEntry -Entry $entry -Scope 'warnings' -Index $index
    }

    return [pscustomobject]@{
        Path = $resolvedPath
        AncientHard = @($ancient)
        GlobalHard = @($global)
        Warnings = @($warnings)
    }
}

function Test-NovelRegisterMarker {
    param(
        [Parameter(Mandatory = $true)]
        [AllowEmptyString()]
        [string]$Line,
        [Parameter(Mandatory = $true)]
        [string]$Marker
    )

    if ([string]::IsNullOrWhiteSpace($Marker)) { return $false }
    $pattern = '^〔\s*' + [regex]::Escape($Marker) + '(?:\s*〕|[·:：\s])'
    return $Line -match $pattern
}

function Get-NovelAncientRegisterText {
    param(
        [Parameter(Mandatory = $true)]
        [AllowEmptyCollection()]
        [AllowEmptyString()]
        [string[]]$Lines,
        [bool]$DualRegister,
        [string[]]$ModernMarkers,
        [string[]]$AncientMarkers
    )

    if (-not $DualRegister) { return ($Lines -join "`n") }
    if (@($ModernMarkers | Where-Object { -not [string]::IsNullOrWhiteSpace($_) }).Count -eq 0) {
        throw 'dualRegister=true 时必须配置 quality.registerMarkers.modern'
    }

    $output = @()
    $inModern = $false
    foreach ($line in $Lines) {
        $trimmed = $line.Trim()
        if ($trimmed.Length -eq 0) {
            $output += $line
            continue
        }
        $matched = $false
        foreach ($marker in $ModernMarkers) {
            if (Test-NovelRegisterMarker -Line $trimmed -Marker $marker) {
                $inModern = $true
                $matched = $true
                break
            }
        }
        if ($matched) { continue }

        foreach ($marker in $AncientMarkers) {
            if (Test-NovelRegisterMarker -Line $trimmed -Marker $marker) {
                $inModern = $false
                $matched = $true
                $closingIndex = $line.IndexOf('〕')
                if ($closingIndex -ge 0 -and $closingIndex + 1 -lt $line.Length) {
                    $trailingText = $line.Substring($closingIndex + 1)
                    if (-not [string]::IsNullOrWhiteSpace($trailingText)) { $output += $trailingText }
                }
                break
            }
        }
        if ($matched) { continue }

        # Unknown section markers do not change register. This avoids treating a POV marker such
        # as 〔林晚线〕 as an implicit return to the ancient register.
        if ($trimmed -match '^〔') {
            if (-not $inModern) { $output += $line }
            continue
        }
        if (-not $inModern) { $output += $line }
    }
    return ($output -join "`n")
}

function Find-NovelRuleHits {
    param(
        [AllowEmptyString()]
        [string]$Text,
        [object[]]$Rules
    )

    $hits = @()
    foreach ($rule in @($Rules)) {
        if ($null -eq $rule) { continue }
        try {
            $count = $rule.Regex.Matches($Text).Count
        }
        catch [System.Text.RegularExpressions.RegexMatchTimeoutException] {
            throw "禁词规则 $($rule.Id) 匹配超时，请收窄 pattern: $($rule.Pattern)"
        }
        if ($count -gt 0) {
            $hits += [pscustomobject]@{
                Id = $rule.Id
                Pattern = $rule.Pattern
                Replacement = $rule.Replacement
                Reason = $rule.Reason
                Scope = $rule.Scope
                Count = $count
            }
        }
    }
    return @($hits)
}

function Get-NovelFileSha256 {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Path
    )

    $stream = [System.IO.File]::OpenRead((Resolve-Path -LiteralPath $Path).Path)
    try {
        $algorithm = [System.Security.Cryptography.SHA256]::Create()
        try { $hash = $algorithm.ComputeHash($stream) }
        finally { $algorithm.Dispose() }
    }
    finally { $stream.Dispose() }
    return (($hash | ForEach-Object { $_.ToString('x2') }) -join '')
}

function Set-NovelUtf8NoBomContent {
    param(
        [Parameter(Mandatory = $true)]
        [string]$Path,
        [AllowEmptyString()]
        [string]$Content
    )

    $encoding = New-Object System.Text.UTF8Encoding($false)
    [System.IO.File]::WriteAllText($Path, $Content, $encoding)
}

function Invoke-NovelPublicationTransaction {
    <#
    .SYNOPSIS
        Installs a publication file and updates its workflow context with exception-safe rollback.
    .DESCRIPTION
        Existing publication and context files are backed up before mutation. Any handled copy, hash,
        context-write, verification, or cleanup failure restores both previous states. ContextWriter
        is injectable so rollback behavior can be tested without production-only failure switches.
        This is not crash-atomic across two files; leftover .publish-* or .context-* files after an
        interrupted process must be treated as recovery evidence rather than deleted blindly.
    #>
    param(
        [Parameter(Mandatory = $true)]
        [string]$SourcePath,
        [Parameter(Mandatory = $true)]
        [string]$TargetPath,
        [Parameter(Mandatory = $true)]
        [string]$ContextPath,
        [Parameter(Mandatory = $true)]
        [AllowEmptyString()]
        [string]$UpdatedContext,
        [string]$ExpectedSourceSha256,
        [string]$ExpectedContextSha256,
        [object[]]$BindingFiles,
        [switch]$ReplaceExisting,
        [scriptblock]$ContextWriter
    )

    if (-not (Test-Path -LiteralPath $SourcePath -PathType Leaf)) { throw "事务源文件不存在: $SourcePath" }
    if (-not (Test-Path -LiteralPath $ContextPath -PathType Leaf)) { throw "事务 context 不存在: $ContextPath" }
    $targetDirectory = Split-Path -Parent ([System.IO.Path]::GetFullPath($TargetPath))
    if (-not (Test-Path -LiteralPath $targetDirectory -PathType Container)) { throw "事务目标目录不存在: $targetDirectory" }
    if ($null -eq $ContextWriter) {
        $ContextWriter = { param($Path, $Content) Set-NovelUtf8NoBomContent -Path $Path -Content $Content }
    }

    $sourceHash = Get-NovelFileSha256 -Path $SourcePath
    if (-not [string]::IsNullOrWhiteSpace($ExpectedSourceSha256) -and
        $sourceHash -ne $ExpectedSourceSha256.ToLowerInvariant()) {
        throw "[BUSINESS]事务开始前源文件 SHA-256 已变化: expected=$ExpectedSourceSha256, current=$sourceHash"
    }
    if (-not [string]::IsNullOrWhiteSpace($ExpectedContextSha256)) {
        $currentContextHash = Get-NovelFileSha256 -Path $ContextPath
        if ($currentContextHash -ne $ExpectedContextSha256.ToLowerInvariant()) {
            throw "[BUSINESS]事务开始前 context SHA-256 已变化: expected=$ExpectedContextSha256, current=$currentContextHash"
        }
    }

    function Assert-NovelBindingFilesUnchanged {
        foreach ($binding in @($BindingFiles)) {
            if ($null -eq $binding) { continue }
            $label = [string](Get-NovelObjectProperty -InputObject $binding -Name 'Label')
            $path = [string](Get-NovelObjectProperty -InputObject $binding -Name 'Path')
            $expected = [string](Get-NovelObjectProperty -InputObject $binding -Name 'Sha256')
            if ([string]::IsNullOrWhiteSpace($path) -or [string]::IsNullOrWhiteSpace($expected)) {
                throw "事务绑定文件配置无效: $label"
            }
            if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { throw "[BUSINESS]事务绑定文件消失: $label ($path)" }
            $actual = Get-NovelFileSha256 -Path $path
            if ($actual -ne $expected.ToLowerInvariant()) {
                throw "[BUSINESS]事务绑定文件已变化: $label expected=$expected, current=$actual"
            }
        }
    }

    $transactionId = [guid]::NewGuid().ToString('N')
    $temporaryTarget = Join-Path $targetDirectory ('.publish-new-' + $transactionId + '.tmp')
    $targetBackup = Join-Path $targetDirectory ('.publish-old-' + $transactionId + '.bak')
    $contextDirectory = Split-Path -Parent ([System.IO.Path]::GetFullPath($ContextPath))
    $contextBackup = Join-Path $contextDirectory ('.context-old-' + $transactionId + '.bak')
    $targetExisted = Test-Path -LiteralPath $TargetPath -PathType Leaf
    if ($targetExisted -and -not $ReplaceExisting) {
        throw "[BUSINESS]同名发布稿已存在；确认备份并获授权后再传 -ReplaceExisting：$TargetPath"
    }
    if (Test-Path -LiteralPath $TargetPath -PathType Container) { throw "发布目标是目录：$TargetPath" }
    $targetBackedUp = $false
    $targetInstalled = $false
    $contextBackedUp = $false
    $contextWriteStarted = $false
    $previousErrorAction = $ErrorActionPreference

    try {
        $ErrorActionPreference = 'Stop'
        Copy-Item -LiteralPath $SourcePath -Destination $temporaryTarget
        if ((Get-NovelFileSha256 -Path $temporaryTarget) -ne $sourceHash) {
            throw '临时发布稿 SHA-256 与源文件不一致'
        }

        Copy-Item -LiteralPath $ContextPath -Destination $contextBackup
        $contextBackedUp = $true
        if (-not [string]::IsNullOrWhiteSpace($ExpectedContextSha256) -and
            (Get-NovelFileSha256 -Path $contextBackup) -ne $ExpectedContextSha256.ToLowerInvariant()) {
            throw '[BUSINESS]context 在解析后、事务备份前发生变化'
        }
        Assert-NovelBindingFilesUnchanged
        if ($targetExisted) {
            Move-Item -LiteralPath $TargetPath -Destination $targetBackup
            $targetBackedUp = $true
        }

        Move-Item -LiteralPath $temporaryTarget -Destination $TargetPath
        $targetInstalled = $true
        if ((Get-NovelFileSha256 -Path $TargetPath) -ne $sourceHash) {
            throw '发布稿 SHA-256 与源文件不一致'
        }

        if (-not [string]::IsNullOrWhiteSpace($ExpectedContextSha256) -and
            (Get-NovelFileSha256 -Path $ContextPath) -ne $ExpectedContextSha256.ToLowerInvariant()) {
            throw '[BUSINESS]context 在事务提交前发生并发变化'
        }
        Assert-NovelBindingFilesUnchanged
        $contextWriteStarted = $true
        & $ContextWriter $ContextPath $UpdatedContext | Out-Null
        $actualContext = Get-Content -LiteralPath $ContextPath -Raw -Encoding UTF8
        if (-not [string]::Equals($actualContext, $UpdatedContext, [System.StringComparison]::Ordinal)) {
            throw 'context 写入后内容校验失败'
        }
        Assert-NovelBindingFilesUnchanged

        # Both durable states are now verified. Backup cleanup is post-commit housekeeping;
        # a cleanup warning must not trigger an impossible rollback after a backup was removed.
        $cleanupWarnings = @()
        if ($targetBackedUp -and (Test-Path -LiteralPath $targetBackup -PathType Leaf)) {
            try { Remove-Item -LiteralPath $targetBackup -Force; $targetBackedUp = $false }
            catch { $cleanupWarnings += "旧发布稿备份清理失败: $($_.Exception.Message)" }
        }
        if ($contextBackedUp -and (Test-Path -LiteralPath $contextBackup -PathType Leaf)) {
            try { Remove-Item -LiteralPath $contextBackup -Force; $contextBackedUp = $false }
            catch { $cleanupWarnings += "context 备份清理失败: $($_.Exception.Message)" }
        }

        return [pscustomobject]@{
            TargetPath = (Get-Item -LiteralPath $TargetPath).FullName
            TargetSha256 = $sourceHash
            ReplacedExistingTarget = $targetExisted
            CleanupWarnings = @($cleanupWarnings)
        }
    }
    catch {
        $failureMessage = $_.Exception.Message
        $rollbackErrors = @()

        if ($contextWriteStarted -and $contextBackedUp -and (Test-Path -LiteralPath $contextBackup -PathType Leaf)) {
            try { Copy-Item -LiteralPath $contextBackup -Destination $ContextPath -Force }
            catch { $rollbackErrors += "context 恢复失败，保留 $contextBackup：$($_.Exception.Message)" }
        }

        try {
            if ($targetInstalled -and (Test-Path -LiteralPath $TargetPath -PathType Leaf)) {
                Remove-Item -LiteralPath $TargetPath -Force
            }
            if ($targetBackedUp -and (Test-Path -LiteralPath $targetBackup -PathType Leaf)) {
                Move-Item -LiteralPath $targetBackup -Destination $TargetPath -Force
                $targetBackedUp = $false
            }
        }
        catch { $rollbackErrors += "发布稿恢复失败，请检查 $targetBackup：$($_.Exception.Message)" }

        $discard = @($temporaryTarget)
        if ($rollbackErrors.Count -eq 0) { $discard += $contextBackup }
        foreach ($temporaryPath in $discard) {
            if (Test-Path -LiteralPath $temporaryPath -PathType Leaf) {
                try { Remove-Item -LiteralPath $temporaryPath -Force }
                catch { $rollbackErrors += "临时文件清理失败 $temporaryPath`: $($_.Exception.Message)" }
            }
        }

        $rollbackSuffix = if ($rollbackErrors.Count -gt 0) { '; 回滚异常: ' + ($rollbackErrors -join ' | ') } else { '; 已回滚发布稿与 context' }
        throw "发布事务失败: $failureMessage$rollbackSuffix"
    }
    finally { $ErrorActionPreference = $previousErrorAction }
}
