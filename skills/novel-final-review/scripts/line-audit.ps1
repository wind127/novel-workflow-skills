#!/usr/bin/env pwsh
<#
.SYNOPSIS
    对单章小说正文执行逐字级审计，并读取项目级语体与禁词配置。
.DESCRIPTION
    检查 11 项：
    1. 近距重复词（人名/代词/动词）
    2. 句长异常（超长/碎片）
    3. 标点异常（英文混入/连续重复）
    4. 的字密度
    5. 了字密度
    6. 弱动作词
    7. 段落异常
    8. 对话标签重复
    9. 引号配对
    10. 数字用法
    11. 项目配置禁词检测
.PARAMETER ChapterPath
    章节文件路径。
.PARAMETER Json
    JSON 输出。
#>

param(
    [string]$ChapterPath,
    [string]$ConfigPath,
    [string]$ForbiddenTermsPath,
    [string[]]$ModernRegisterMarkers,
    [string[]]$AncientRegisterMarkers,
    [switch]$DualRegister,
    [switch]$SingleRegister,
    [switch]$Json
)

$ErrorActionPreference = 'Stop'

function Stop-LineAudit {
    param([string]$Message, [ValidateSet('Business', 'Configuration')][string]$Kind)
    $code = if ($Kind -eq 'Business') { 1 } else { 2 }
    if ($Json) {
        [pscustomobject]@{ isClean = $false; errorType = $Kind; error = $Message; exitCode = $code } | ConvertTo-Json -Depth 3
    }
    else { Write-Error $Message -ErrorAction Continue }
    exit $code
}

$modernMarkersExplicit = $PSBoundParameters.ContainsKey('ModernRegisterMarkers')
$ancientMarkersExplicit = $PSBoundParameters.ContainsKey('AncientRegisterMarkers')

if ([string]::IsNullOrWhiteSpace($ChapterPath) -or -not (Test-Path -LiteralPath $ChapterPath -PathType Leaf)) {
    Stop-LineAudit -Message "文件不存在: $ChapterPath" -Kind Business
}

$helperPath = Join-Path (Split-Path -Parent (Split-Path -Parent $PSScriptRoot)) 'novel-chapter-pipeline\scripts\project-config.ps1'
try {
    if (-not (Test-Path -LiteralPath $helperPath -PathType Leaf)) {
        throw "项目配置解析器不存在: $helperPath"
    }
    . $helperPath
    $projectConfig = Import-NovelProjectConfig -ConfigPath $ConfigPath -AnchorPath $ChapterPath
    if ($DualRegister -and $SingleRegister) {
        throw '-DualRegister 与 -SingleRegister 不能同时使用'
    }
    $configuredDual = $null
    if ($null -ne $projectConfig) {
        $configuredDualValue = Get-NovelNestedValue -InputObject $projectConfig.Data -Path @('quality', 'dualRegister')
        $configuredDual = ConvertTo-NovelBoolean -Value $configuredDualValue -FieldName 'quality.dualRegister'
    }
    if ($DualRegister) { $useDualRegister = $true }
    elseif ($SingleRegister) { $useDualRegister = $false }
    elseif ($null -ne $configuredDual) { $useDualRegister = $configuredDual }
    else { $useDualRegister = $false }

    if ($modernMarkersExplicit) { $modernMarkers = @($ModernRegisterMarkers) }
    elseif ($null -ne $projectConfig) {
        $modernMarkers = @(ConvertTo-NovelArray (Get-NovelNestedValue -InputObject $projectConfig.Data -Path @('quality', 'registerMarkers', 'modern')))
    }
    elseif ($useDualRegister) { $modernMarkers = @('现实', '地球', '书外') }
    else { $modernMarkers = @() }

    if ($ancientMarkersExplicit) { $ancientMarkers = @($AncientRegisterMarkers) }
    elseif ($null -ne $projectConfig) {
        $ancientMarkers = @(ConvertTo-NovelArray (Get-NovelNestedValue -InputObject $projectConfig.Data -Path @('quality', 'registerMarkers', 'ancient')))
    }
    else { $ancientMarkers = @() }

    if ($useDualRegister -and @($modernMarkers | Where-Object { -not [string]::IsNullOrWhiteSpace([string]$_) }).Count -eq 0) {
        throw '双语体审计缺少 modern register markers'
    }
    $qualityRules = Import-NovelQualityRules -ProjectConfig $projectConfig -RulesPath $ForbiddenTermsPath
}
catch {
    Stop-LineAudit -Message $_.Exception.Message -Kind Configuration
}

try { $content = Get-Content -LiteralPath $ChapterPath -Raw -Encoding UTF8 }
catch { Stop-LineAudit -Message "读取章节失败: $($_.Exception.Message)" -Kind Configuration }
$lines = $content -split '\r?\n'

# 旧稿从生产元数据后的分隔线取正文；纯正文从 H1 后开始。
$bodyLines = @()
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
    $bodyLines += $lines[$i]
}
$bodyText = $bodyLines -join "`n"
$bodyOnlyChars = $bodyText -replace '\s', ''
$bodyLineStart = $bodyStart + 1

# 双语体分段完全由项目配置的 register markers 决定；单语体扫描全文。
try {
    $ancientText = Get-NovelAncientRegisterText -Lines $bodyLines -DualRegister $useDualRegister -ModernMarkers $modernMarkers -AncientMarkers $ancientMarkers
}
catch {
    Stop-LineAudit -Message "语体配置错误: $($_.Exception.Message)" -Kind Configuration
}

$issues = @()
$warnings = @()

if ($hasProductionMetadata -or $content -match '> \*\*(章末钩子|下章预告)\*\*') {
    $issues += "正文混入生产元数据或审核说明"
}

# ============================================================
# PARAGRAPH SPLITTING (used by checks 1, 7)
# ============================================================
$paragraphs = @()
$paraLineMap = @{}
$paraIdx = 0
$currentPara = @()
$lineInBody = 0
foreach ($line in $bodyLines) {
    $t = $line.Trim()
    if ($t.Length -eq 0) {
        if ($currentPara.Count -gt 0) { $paragraphs += ,($currentPara -join ""); $currentPara = @(); $paraIdx++ }
    } else {
        if ($currentPara.Count -eq 0) { $paraLineMap[$paraIdx] = $bodyLineStart + $lineInBody }
        $currentPara += $t
    }
    $lineInBody++
}
if ($currentPara.Count -gt 0) { $paragraphs += ,($currentPara -join ""); if (-not $paraLineMap.ContainsKey($paraIdx)) { $paraLineMap[$paraIdx] = $bodyLineStart + $lineInBody - $currentPara.Count + 1 } }

# ============================================================
# 1. NEAR-DISTANCE WORD REPETITION
# ============================================================
$repeatedWords = @()
for ($p = 0; $p -lt $paragraphs.Count; $p++) {
    $para = $paragraphs[$p]; $loc = $paraLineMap[$p]
    $taCount = ([regex]::Matches($para, '他[^们]')).Count
    if ($taCount -ge 5) { $repeatedWords += "P$($p+1)(L$loc): 代词'他'重复 ${taCount}次" }
    foreach ($verb in @('看', '走', '说', '道', '站')) {
        $vCount = ([regex]::Matches($para, $verb)).Count
        if ($vCount -ge 4) { $repeatedWords += "P$($p+1)(L$loc): 动词'$verb'重复 ${vCount}次"; break }
    }
}
if ($repeatedWords.Count -gt 0) { $warnings += "近距重复词预警: $($repeatedWords -join '; ') — 判断是否为有意复现" }

# ============================================================
# 2. SENTENCE LENGTH ANOMALIES
# ============================================================
$flatBody = $bodyText -replace '\s', ''
$sentences = @($flatBody -split '[。！？]' | Where-Object { $_.Length -gt 0 })
$over40 = @($sentences | Where-Object { $_.Length -gt 40 })
$under5 = @($sentences | Where-Object { $_.Length -lt 5 })
if ($over40.Count -gt 0) {
    $top3 = ($over40 | Sort-Object Length -Descending | Select-Object -First 3 | ForEach-Object { "$($_.Length)字: $($_.Substring(0, [Math]::Min(20, $_.Length)))..." }) -join ' | '
    $warnings += "长句预警(>40字): $($over40.Count)句 — $top3（结合语义与节奏人工判断）"
}
if ($under5.Count -gt 3) {
    $top3 = ($under5 | ForEach-Object { "$($_.Length)字: $_" } | Select-Object -First 5) -join ' | '
    $warnings += "碎片句(<5字): $($under5.Count)句 — $top3"
}

# ============================================================
# 3. PUNCTUATION ANOMALIES
# ============================================================
$englishPunct = [regex]::Matches($bodyText, '[,;:!?]')
if ($englishPunct.Count -gt 0) {
    $samples = ($englishPunct | Select-Object -First 5 | ForEach-Object { $_.Value }) -join ' '
    $issues += "英文标点混入: $($englishPunct.Count)处 ($samples)"
}
$consecPunct = [regex]::Matches($bodyText, '[。，！？、]{2,}')
if ($consecPunct.Count -gt 0) { $issues += "连续重复标点: $($consecPunct.Count)处" }

# ============================================================
# 4. "的" DENSITY
# ============================================================
$deHighLines = @()
$bodyLineNum = $bodyLineStart
foreach ($line in $bodyLines) {
    $t = $line.Trim()
    if ($t.Length -gt 0) {
        $deCount = ([regex]::Matches($t, '的')).Count
        if ($deCount -ge 3) { $deHighLines += "L${bodyLineNum}:${deCount}个的" }
    }
    $bodyLineNum++
}
if ($deHighLines.Count -gt 0) { $warnings += "高密度'的': $($deHighLines -join ', ')" }

# ============================================================
# 5. "了" DENSITY
# ============================================================
$leHighLines = @()
$bodyLineNum = $bodyLineStart
foreach ($line in $bodyLines) {
    $t = $line.Trim()
    if ($t.Length -gt 0) {
        $leCount = ([regex]::Matches($t, '了')).Count
        if ($leCount -ge 2) { $leHighLines += "L${bodyLineNum}:${leCount}个了" }
    }
    $bodyLineNum++
}
if ($leHighLines.Count -gt 0) { $warnings += "高密度'了': $($leHighLines -join ', ')" }

# ============================================================
# 6. WEAK ACTION WORDS
# ============================================================
$weakActions = @('看了看', '想了想', '走了走', '笑了笑', '坐了坐', '站了站', '听了听', '摇了摇', '点了点头', '摇了摇头', '走过去', '走回来', '沉默了一会儿', '过了一会儿', '随后', '然后', '接着')
$weakFound = @()
foreach ($wa in $weakActions) {
    $count = ([regex]::Matches($bodyText, [regex]::Escape($wa))).Count
    if ($count -gt 0) { $weakFound += "$wa×$count" }
}
if ($weakFound.Count -ge 3) { $warnings += "弱动作/流水账词: $($weakFound -join ', ')" }

# ============================================================
# 7. PARAGRAPH ANOMALIES
# ============================================================
$longParas = @(); $soloParas = @(); $paraNum = 0
foreach ($line in $bodyLines) {
    $t = $line.Trim()
    if ($t.Length -eq 0) { continue }
    $paraNum++
    $paraChars = ($t -replace '\s', '').Length
    if ($paraChars -gt 250) { $longParas += "P${paraNum}:${paraChars}字" }
    if ($paraChars -lt 15 -and $t -notmatch '[“”"]') { $soloParas += "P${paraNum}:${paraChars}字" }
}
if ($longParas.Count -gt 0) { $warnings += "长段预警(>250字): $($longParas -join ', ') — 只检查是否难读" }
if ($soloParas.Count -gt 0) { $warnings += "孤句短段(<15字+非对白): $($soloParas.Count)段" }

# ============================================================
# 8. DIALOGUE TAG REPETITION
# ============================================================
$prevTag = ""; $repeatTags = @(); $bodyLineNum = $bodyLineStart
foreach ($line in $bodyLines) {
    $t = $line.Trim()
    if ($t -match '[“”"]' -and $t -notmatch '^[“”"].*[“”"]$') {
        if ($t -match '说|道|问') {
            $tagMatch = [regex]::Match($t, '(说|道|问)')
            if ($tagMatch.Success) {
                $currentTag = $tagMatch.Value
                if ($currentTag -eq $prevTag -and $currentTag -ne "") { $repeatTags += "L${bodyLineNum}:$currentTag" }
                $prevTag = $currentTag
            }
        }
    }
    $bodyLineNum++
}
if ($repeatTags.Count -ge 3) { $warnings += "对话标签连续重复: $($repeatTags -join ', ')" }

# ============================================================
# 9. QUOTE PAIRING
# ============================================================
$leftCount = ([regex]::Matches($bodyText, '“')).Count
$rightCount = ([regex]::Matches($bodyText, '”')).Count
if ($leftCount -ne $rightCount) {
    $diff = [Math]::Abs($leftCount - $rightCount)
    $issues += ('引号不配对: 左={0}, 右={1} (差{2})' -f $leftCount, $rightCount, $diff)
}

# ============================================================
# 10. NUMBER CONSISTENCY
# ============================================================
$arabicNums = [regex]::Matches($bodyText, '\d{2,}').Count
$chineseNums = [regex]::Matches($bodyText, '[零一二三四五六七八九十百千万亿]{2,}').Count
if ($arabicNums -gt 0 -and $chineseNums -gt 0) {
    $warnings += "数字用法混用: 阿拉伯${arabicNums}处 + 中文${chineseNums}处"
}

# ============================================================
# 11. PROJECT FORBIDDEN-TERM DETECTION
# ============================================================
$ancientHardHits = @(Find-NovelRuleHits -Text $ancientText -Rules $qualityRules.AncientHard)
$globalHardHits = @(Find-NovelRuleHits -Text $bodyText -Rules $qualityRules.GlobalHard)
$hardHits = @($ancientHardHits) + @($globalHardHits)
if ($hardHits.Count -gt 0) {
    $details = @($hardHits | ForEach-Object {
        $suggestion = if ([string]::IsNullOrWhiteSpace($_.Replacement)) { '' } else { "→$($_.Replacement)" }
        "$($_.Id)[$($_.Pattern)]×$($_.Count)$suggestion"
    })
    $issues += "命中项目硬禁词: $($details -join ', ')"
}
$warningTermHits = @(Find-NovelRuleHits -Text $bodyText -Rules $qualityRules.Warnings)
if ($warningTermHits.Count -gt 0) {
    $details = @($warningTermHits | ForEach-Object { "$($_.Id)[$($_.Pattern)]×$($_.Count)" })
    $warnings += "命中项目预警词: $($details -join ', ') — 需人工复核"
}

# ============================================================
# DIRECT EMOTION WORD CHECK (style-rules §2.1)
# ============================================================
$emotionPattern = '愤怒|悲伤|感动|震惊|恐惧|绝望|欣慰|难过|喜悦|惊讶|激动'
$emoMatches = [regex]::Matches($bodyText, $emotionPattern)
if ($emoMatches.Count -ge 3) {
    $grouped = ($emoMatches | ForEach-Object { $_.Value } | Group-Object | ForEach-Object { "$($_.Name)×$($_.Count)" }) -join ','
    $warnings += "直接情绪词预警: $($emoMatches.Count)处 ($grouped) — 检查是否准确且必要，不机械替换"
}

# ============================================================
# SIMILE DENSITY CHECK (style-rules §8)
# ============================================================
$xiangCount = ([regex]::Matches($bodyText, '像')).Count
$bodyCharCount = $bodyOnlyChars.Length
$xiangPer1k = if ($bodyCharCount -gt 0) { [math]::Round($xiangCount / $bodyCharCount * 1000, 1) } else { 0 }
if ($xiangPer1k -gt 3.5) {
    $warnings += "比喻密度预警: '像' ${xiangPer1k}/千字 ($($xiangCount)处) — 结合具体段落判断"
}

# ============================================================
# HIGH-FREQUENCY BODY ACTION CHECK
# ============================================================
$bodyActions = @('皱眉', '攥拳', '沉默', '心头一震', '倒吸冷气', '脸色一变', '脸色发白', '眼眶一红', '浑身一颤')
$actionFound = @()
foreach ($act in $bodyActions) {
    $c = ([regex]::Matches($bodyText, [regex]::Escape($act))).Count
    if ($c -ge 3) { $actionFound += "$act×$c" }
}
if ($actionFound.Count -gt 0) {
    $warnings += "高频身体动作(≥3次): $($actionFound -join ', ') — 结合人物、场景与重复功能人工判断"
}

# ============================================================
# CHAPTER OPENING HOOK CHECK (style-rules §7.1)
# ============================================================
$first200 = $bodyOnlyChars.Substring(0, [Math]::Min(200, $bodyOnlyChars.Length))
$hookWords = '谁|为何|为什么|哪|何处|怎么|是否|能不能|发生|出现|发现|失去|得到|到来|离开|打开|关闭|阻止|选择|代价|危险|秘密|真相|死亡|活着'
if ($first200 -notmatch $hookWords) {
    $warnings += "开章钩子: 前200字未检测到悬念/疑问/物证/冲突信号，需人工确认"
}

# ============================================================
# CHAPTER ENDING HOOK CHECK (style-rules §7.3)
# ============================================================
if ($content -match '> \*\*章末钩子\*\*[：:]\s*(.+)$') {
    $hookText = $Matches[1].Trim()
    if ($hookText -match '更大的阴谋|一切才刚刚开始|危险已经来了|无人知道|风暴将至') {
        $warnings += "章末说明疑似泛泛悬念: '$hookText' — 正文不应包含章末钩子说明"
    } elseif ($hookText -notmatch '谁|为何|为什么|哪|何处|怎么|是否|能否|发生|出现|发现|失去|得到|到来|离开|打开|关闭|阻止|选择|代价|危险|秘密|真相|死亡|活着') {
        $warnings += "章末钩子具体性不足: '$hookText' — 需人工确认是否有具体下一问"
    }
}

# ============================================================
# OUTPUT
# ============================================================
$totalIssues = $issues.Count
$totalWarnings = $warnings.Count
$avgSentence = if ($sentences.Count -gt 0) { [math]::Round(($sentences | Measure-Object Length -Average).Average, 1) } else { 0 }
$maxSentence = if ($sentences.Count -gt 0) { ($sentences | Measure-Object Length -Maximum).Maximum } else { 0 }
$pctOver40 = if ($sentences.Count -gt 0) { [math]::Round($over40.Count / $sentences.Count * 100, 1) } else { 0 }

if ($Json) {
    @{
        chapter = (Split-Path $ChapterPath -Leaf)
        auditTime = (Get-Date -Format "yyyy-MM-dd HH:mm:ss")
        stats = @{ bodyChars = $bodyCharCount; sentenceCount = $sentences.Count; avgSentenceLen = $avgSentence; maxSentenceLen = $maxSentence; pctOver40 = $pctOver40; paragraphCount = $paraNum }
        issues = @{ total = $totalIssues; items = $issues }
        warnings = @{ total = $totalWarnings; items = $warnings }
        configuration = @{
            projectConfig = if ($null -ne $projectConfig) { $projectConfig.Path } else { $null }
            forbiddenTerms = $qualityRules.Path
            dualRegister = $useDualRegister
            modernMarkers = @($modernMarkers)
            ancientMarkers = @($ancientMarkers)
        }
        isClean = ($totalIssues -eq 0)
    } | ConvertTo-Json -Depth 3
} else {
    Write-Host "逐行审计: $(Split-Path $ChapterPath -Leaf)" -ForegroundColor Cyan
    Write-Host "审计时间: $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')  |  正文: ${bodyCharCount}字  |  句数: $($sentences.Count)  |  均句: ${avgSentence}字  |  最长: ${maxSentence}字  |  超40字: ${pctOver40}%" -ForegroundColor Cyan
    Write-Host ""

    if ($issues.Count -gt 0) {
        Write-Host "硬问题 ($totalIssues):" -ForegroundColor Red
        foreach ($i in $issues) { Write-Host "  ❌ $i" -ForegroundColor Red }
    } else { Write-Host "✅ 无硬问题" -ForegroundColor Green }

    if ($warnings.Count -gt 0) {
        Write-Host ""
        Write-Host "预警 ($totalWarnings):" -ForegroundColor Yellow
        foreach ($w in $warnings) { Write-Host "  ⚠️  $w" -ForegroundColor Yellow }
    }

    Write-Host ""
    if ($totalIssues -eq 0) { Write-Host "结果: 通过" -ForegroundColor Green } else { Write-Host "结果: 需修复 ($totalIssues 项)" -ForegroundColor Red }
}

if ($totalIssues -gt 0) { exit 1 }
exit 0
