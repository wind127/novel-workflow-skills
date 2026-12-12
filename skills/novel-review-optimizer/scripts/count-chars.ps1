#!/usr/bin/env pwsh
<#
.SYNOPSIS
    统计小说章节正文字数（兼容纯正文与旧元数据格式，排除空白字符）
.DESCRIPTION
    默认每章正文 2800-3200 字（不含空白）；项目配置或显式参数可覆盖。
    该脚本提供确定性的字数统计，避免手工估算的偏差。
.PARAMETER Path
    章节文件路径或包含章节文件的目录。默认为当前目录。
.PARAMETER Thresholds
    自定义阈值，格式为 "min-max"（如 "3500-4500"）。
.PARAMETER Json
    以 JSON 格式输出结果。
.EXAMPLE
    ./count-chars.ps1 -Path ./output
.EXAMPLE
    ./count-chars.ps1 -Path ./output/第01章.md -Thresholds "3500-4500"
.EXAMPLE
    ./count-chars.ps1 -Path ./output -Json
#>

param(
    [string]$Path = ".",
    [string]$Thresholds = "2800-3200",
    [string]$ConfigPath,
    [switch]$Json
)

$ErrorActionPreference = 'Stop'

function Stop-CharacterCount {
    param([string]$Message, [ValidateSet('Business', 'Configuration')][string]$Kind)
    $code = if ($Kind -eq 'Business') { 1 } else { 2 }
    if ($Json) {
        [pscustomobject]@{ isClean = $false; errorType = $Kind; error = $Message; exitCode = $code } | ConvertTo-Json -Depth 3
    }
    else { Write-Error $Message -ErrorAction Continue }
    exit $code
}

$thresholdsExplicit = $PSBoundParameters.ContainsKey('Thresholds')
$helperPath = Join-Path (Split-Path -Parent (Split-Path -Parent $PSScriptRoot)) 'novel-chapter-pipeline\scripts\project-config.ps1'
try {
    if (-not (Test-Path -LiteralPath $helperPath -PathType Leaf)) {
        throw "项目配置解析器不存在: $helperPath"
    }
    . $helperPath
    $projectConfig = Import-NovelProjectConfig -ConfigPath $ConfigPath -AnchorPath $Path
    if (-not $thresholdsExplicit -and $null -ne $projectConfig) {
        $configuredMin = Get-NovelNestedValue -InputObject $projectConfig.Data -Path @('quality', 'minChars')
        $configuredMax = Get-NovelNestedValue -InputObject $projectConfig.Data -Path @('quality', 'maxChars')
        if ($null -ne $configuredMin -and $null -ne $configuredMax) {
            $Thresholds = "$([int]$configuredMin)-$([int]$configuredMax)"
        }
    }
    if ($Thresholds -notmatch '^(\d+)-(\d+)$') {
        throw "Thresholds 格式无效，应为 min-max: $Thresholds"
    }
    $minThreshold = [int]$Matches[1]
    $maxThreshold = [int]$Matches[2]
    if ($maxThreshold -lt $minThreshold) {
        throw "Thresholds 区间无效: $Thresholds"
    }
}
catch {
    Stop-CharacterCount -Message $_.Exception.Message -Kind Configuration
}

function Get-BodyCharCount {
    param([string]$FilePath)

    $content = Get-Content -LiteralPath $FilePath -Raw -Encoding UTF8
    if (-not $content) { return 0 }

    # 旧稿有生产元数据时从首个分隔线后开始；纯正文从 H1 后开始。
    # 正文中的 '---' 是场景分隔，不得作为头部结束标记。
    $body = ""
    $lines = $content -split '\r?\n'
    $hasProductionMetadata = $content -match '> \*\*(本章概要|本章爽点|情绪曲线|涉及角色|涉及地点)\*\*'
    $bodyStart = 0
    if ($hasProductionMetadata) {
        for ($i = 0; $i -lt $lines.Count; $i++) {
            if ($lines[$i].Trim() -eq '---') { $bodyStart = $i + 1; break }
        }
    }
    elseif ($lines.Count -gt 0 -and $lines[0].Trim() -match '^#\s+') {
        $bodyStart = 1
    }
    for ($i = $bodyStart; $i -lt $lines.Count; $i++) {
        if ($lines[$i].Trim() -match '^> \*\*章末钩子') { break }
        $body += $lines[$i] + "`n"
    }

    # Remove all whitespace characters to count only visible text
    $charsOnly = $body -replace '\s', ''
    return $charsOnly.Length
}

function Get-Status {
    param([int]$Count)
    if ($Count -lt $minThreshold) { return "UNDER" }
    if ($Count -gt $maxThreshold) { return "OVER" }
    return "OK"
}

# Collect all markdown chapter files
$chapterPattern = "第*.md"
if (-not (Test-Path -LiteralPath $Path)) {
    Stop-CharacterCount -Message "章节路径不存在: $Path" -Kind Business
}
try {
    if (Test-Path -LiteralPath $Path -PathType Container) {
        $files = @(Get-ChildItem -LiteralPath $Path -Filter $chapterPattern |
            Where-Object { $_.Name -match '^第\d+章_' } |
            Sort-Object Name)
    }
    else {
        $files = @(Get-Item -LiteralPath $Path)
        if ($files[0].Name -notmatch '^第\d+章_.+\.md$') {
            Stop-CharacterCount -Message "章节文件名不符合第N章_章名.md契约: $($files[0].Name)" -Kind Business
        }
    }
}
catch { Stop-CharacterCount -Message "读取章节路径失败: $($_.Exception.Message)" -Kind Configuration }

if ($files.Count -eq 0) {
    Stop-CharacterCount -Message "未找到标准章节文件（模式: 第N章_*.md；规则文档、蓝图和提示词不会参与扫描）" -Kind Business
}

# Count each chapter
$results = @()
$grandTotal = 0

try {
    foreach ($file in $files) {
        $count = Get-BodyCharCount -FilePath $file.FullName
        $grandTotal += $count
        $status = Get-Status $count

        $results += [PSCustomObject]@{
            Chapter  = $file.Name
            CharCount = $count
            Status   = $status
            Path     = $file.FullName
        }
    }
}
catch { Stop-CharacterCount -Message "字数统计工具执行失败: $($_.Exception.Message)" -Kind Configuration }

# Output
$okCount = @($results | Where-Object Status -eq "OK").Count
$underCount = @($results | Where-Object Status -eq "UNDER").Count
$overCount = @($results | Where-Object Status -eq "OVER").Count
$failureCount = $underCount + $overCount

if ($Json) {
    $output = @{
        threshold = @{ min = $minThreshold; max = $maxThreshold }
        summary = @{
            total = $results.Count
            ok = $okCount
            under = $underCount
            over = $overCount
            grandTotalChars = $grandTotal
            averageChars = [math]::Round($grandTotal / $results.Count)
        }
        chapters = $results | Select-Object Chapter, CharCount, Status
        projectConfig = if ($null -ne $projectConfig) { $projectConfig.Path } else { $null }
    }
    $output | ConvertTo-Json -Depth 3
}
else {
    Write-Host "字数统计阈值: ${minThreshold}-${maxThreshold} 字" -ForegroundColor Cyan
    Write-Host ""

    $results | Format-Table -Property @(
        @{Label = "章节"; Expression = { $_.Chapter.Substring(0, [Math]::Min(12, $_.Chapter.Length)) }; Width = 14 },
        @{Label = "字数"; Expression = { $_.CharCount }; Width = 8 },
        @{Label = "状态"; Expression = {
            switch ($_.Status) {
                "OK"    { "✅ 达标" }
                "UNDER" { "⚠️ 不足" }
                "OVER"  { "⚠️ 超标" }
            }
        }; Width = 10 }
    )

    Write-Host ""
    Write-Host "========" -ForegroundColor Cyan
    Write-Host "达标: $okCount | 不足: $underCount | 超标: $overCount" -ForegroundColor White
    Write-Host "总字数: $grandTotal | 平均: $([math]::Round($grandTotal / $results.Count))" -ForegroundColor White

    # List problem chapters
    $problems = $results | Where-Object { $_.Status -ne "OK" }
    if ($problems) {
        Write-Host ""
        Write-Host "需要处理的章节:" -ForegroundColor Yellow
        foreach ($p in $problems) {
            $gap = if ($p.Status -eq "UNDER") { $minThreshold - $p.CharCount } else { $p.CharCount - $maxThreshold }
            $dir = if ($p.Status -eq "UNDER") { "缺" } else { "超" }
            Write-Host "  $($p.Chapter): $($p.CharCount)字 (${dir}${gap}字)" -ForegroundColor Yellow
        }
    }

}

if ($failureCount -gt 0) { exit 1 }
exit 0
