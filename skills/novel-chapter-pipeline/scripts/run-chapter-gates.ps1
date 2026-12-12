<#
.SYNOPSIS
    Run the standard deterministic gates for one finalized novel chapter.
.DESCRIPTION
    Wraps count-chars, audit-chapters, and line-audit with the correct parameter names.
    audit-chapters is directory-based, so this script audits a temporary single-chapter
    directory to avoid repeatedly scanning unrelated chapters during routine single-chapter work.
#>

param(
    [string]$ChapterPath,
    [int]$MinChars = 2800,
    [int]$MaxChars = 3200,
    [string]$ConfigPath,
    [string]$ForbiddenTermsPath,
    [switch]$DualRegister,
    [switch]$SingleRegister,
    [switch]$Json
)

$ErrorActionPreference = "Stop"
$minCharsExplicit = $PSBoundParameters.ContainsKey('MinChars')
$maxCharsExplicit = $PSBoundParameters.ContainsKey('MaxChars')

function Stop-ChapterGates {
    param([string]$Message, [ValidateSet('Business', 'Configuration')][string]$Kind)
    $code = if ($Kind -eq 'Business') { 1 } else { 2 }
    if ($Json) {
        [pscustomobject]@{ Passed = $false; ErrorType = $Kind; Error = $Message; ExitCode = $code; Results = @() } | ConvertTo-Json -Depth 4
    }
    else { Write-Error $Message -ErrorAction Continue }
    exit $code
}

if ([string]::IsNullOrWhiteSpace($ChapterPath) -or -not (Test-Path -LiteralPath $ChapterPath -PathType Leaf)) {
    Stop-ChapterGates -Message "章节文件不存在: $ChapterPath" -Kind Business
}

$chapterItem = Get-Item -LiteralPath $ChapterPath
if ($chapterItem.Name -notmatch '^第\d+章_.+\.md$') {
    Stop-ChapterGates -Message "章节文件名不符合门禁契约（第N章_章名.md）: $($chapterItem.Name)" -Kind Business
}

$helperPath = Join-Path $PSScriptRoot 'project-config.ps1'
try {
    if (-not (Test-Path -LiteralPath $helperPath -PathType Leaf)) {
        throw "项目配置解析器不存在: $helperPath"
    }
    . $helperPath
    $projectConfig = Import-NovelProjectConfig -ConfigPath $ConfigPath -AnchorPath $chapterItem.FullName
    if ($null -ne $projectConfig) {
        $configuredMin = Get-NovelNestedValue -InputObject $projectConfig.Data -Path @('quality', 'minChars')
        $configuredMax = Get-NovelNestedValue -InputObject $projectConfig.Data -Path @('quality', 'maxChars')
        if (-not $minCharsExplicit -and $null -ne $configuredMin) { $MinChars = [int]$configuredMin }
        if (-not $maxCharsExplicit -and $null -ne $configuredMax) { $MaxChars = [int]$configuredMax }
    }
    if ($MinChars -lt 0 -or $MaxChars -lt $MinChars) { throw "字数区间无效: $MinChars-$MaxChars" }
    if ($DualRegister -and $SingleRegister) { throw '-DualRegister 与 -SingleRegister 不能同时使用' }
}
catch {
    Stop-ChapterGates -Message $_.Exception.Message -Kind Configuration
}

$pipelineRoot = Split-Path -Parent (Split-Path -Parent $PSCommandPath)
$skillsRoot = Split-Path -Parent $pipelineRoot
$countScript = Join-Path $skillsRoot 'novel-review-optimizer\scripts\count-chars.ps1'
$auditScript = Join-Path $skillsRoot 'novel-review-optimizer\scripts\audit-chapters.ps1'
$lineScript = Join-Path $skillsRoot 'novel-final-review\scripts\line-audit.ps1'

foreach ($script in @($countScript, $auditScript, $lineScript)) {
    if (-not (Test-Path -LiteralPath $script -PathType Leaf)) {
        Stop-ChapterGates -Message "门禁脚本不存在: $script" -Kind Configuration
    }
}

$results = @()
$overallExitCode = 0

function Add-GateResult {
    param([string]$Name, [int]$ExitCode, [string]$Summary)
    $script:results += [pscustomobject]@{
        Gate = $Name
        ExitCode = $ExitCode
        Passed = ($ExitCode -eq 0)
        Summary = $Summary
    }
    if ($ExitCode -eq 2 -or $ExitCode -notin @(0, 1, 2)) { $script:overallExitCode = 2 }
    elseif ($ExitCode -eq 1 -and $script:overallExitCode -eq 0) { $script:overallExitCode = 1 }
}

function Invoke-GateProcess {
    param(
        [string]$Name,
        [string[]]$Arguments
    )

    $previousErrorAction = $ErrorActionPreference
    try {
        # Windows PowerShell 5.1 turns native stderr into ErrorRecord objects; collect them
        # without letting the wrapper terminate before it can record the child exit code.
        $ErrorActionPreference = 'Continue'
        $output = & $script:powerShellExecutable @Arguments 2>&1
        $code = $LASTEXITCODE
    }
    catch {
        $output = @("子门禁启动失败: $($_.Exception.Message)")
        $code = 2
    }
    finally { $ErrorActionPreference = $previousErrorAction }
    $summary = ($output | Select-Object -Last 12) -join "`n"
    Add-GateResult -Name $Name -ExitCode $code -Summary $summary
    return $code
}

try {
    $powerShellExecutable = (Get-Process -Id $PID -ErrorAction Stop).Path
}
catch {
    $powerShellExecutable = if ($PSVersionTable.PSEdition -eq 'Core') { 'pwsh' } else { 'powershell.exe' }
}

$sharedArgs = @()
if ($null -ne $projectConfig) { $sharedArgs += @('-ConfigPath', $projectConfig.Path) }
elseif (-not [string]::IsNullOrWhiteSpace($ConfigPath)) { $sharedArgs += @('-ConfigPath', $ConfigPath) }
if (-not [string]::IsNullOrWhiteSpace($ForbiddenTermsPath)) { $sharedArgs += @('-ForbiddenTermsPath', $ForbiddenTermsPath) }
if ($DualRegister) { $sharedArgs += '-DualRegister' }
if ($SingleRegister) { $sharedArgs += '-SingleRegister' }

$thresholds = "$MinChars-$MaxChars"

$countArgs = @('-NoProfile', '-File', $countScript, '-Path', $chapterItem.FullName, '-Thresholds', $thresholds)
if ($null -ne $projectConfig) { $countArgs += @('-ConfigPath', $projectConfig.Path) }
Invoke-GateProcess -Name 'count-chars' -Arguments $countArgs | Out-Null

$tempRoot = [System.IO.Path]::GetTempPath()
$tempDir = Join-Path $tempRoot ("novel-chapter-gate-" + [guid]::NewGuid().ToString('N'))
try {
    New-Item -ItemType Directory -Path $tempDir | Out-Null
    Copy-Item -LiteralPath $chapterItem.FullName -Destination (Join-Path $tempDir $chapterItem.Name)
    $auditArgs = @('-NoProfile', '-File', $auditScript, '-OutputDir', $tempDir, '-MinChars', "$MinChars", '-MaxChars', "$MaxChars") + $sharedArgs
    Invoke-GateProcess -Name 'audit-chapters-single' -Arguments $auditArgs | Out-Null
}
catch {
    Add-GateResult -Name 'audit-chapters-single' -ExitCode 2 -Summary "单章临时审计目录处理失败: $($_.Exception.Message)"
}
finally {
    if (Test-Path -LiteralPath $tempDir -PathType Container) {
        try {
            $resolvedTemp = (Resolve-Path -LiteralPath $tempDir).Path
            $resolvedRoot = (Resolve-Path -LiteralPath $tempRoot).Path
            if ($resolvedTemp.StartsWith($resolvedRoot, [System.StringComparison]::OrdinalIgnoreCase) -and
                (Split-Path -Leaf $resolvedTemp).StartsWith('novel-chapter-gate-', [System.StringComparison]::OrdinalIgnoreCase)) {
                Remove-Item -LiteralPath $resolvedTemp -Recurse -Force
            }
            else { throw "临时目录安全校验失败: $resolvedTemp" }
        }
        catch { Add-GateResult -Name 'temporary-cleanup' -ExitCode 2 -Summary $_.Exception.Message }
    }
}

$lineArgs = @('-NoProfile', '-File', $lineScript, '-ChapterPath', $chapterItem.FullName) + $sharedArgs
Invoke-GateProcess -Name 'line-audit' -Arguments $lineArgs | Out-Null

if ($Json) {
    [pscustomobject]@{
        Passed = ($overallExitCode -eq 0)
        ExitCode = $overallExitCode
        Chapter = $chapterItem.FullName
        MinChars = $MinChars
        MaxChars = $MaxChars
        ConfigPath = if ($null -ne $projectConfig) { $projectConfig.Path } else { $null }
        Results = $results
    } | ConvertTo-Json -Depth 5
}
else {
    Write-Host "单章门禁结果: $($chapterItem.Name)"
    foreach ($r in $results) {
        $mark = if ($r.Passed) { 'PASS' } else { 'FAIL' }
        Write-Host "[$mark] $($r.Gate)"
        if (-not $r.Passed) { Write-Host $r.Summary }
    }
}

exit $overallExitCode
