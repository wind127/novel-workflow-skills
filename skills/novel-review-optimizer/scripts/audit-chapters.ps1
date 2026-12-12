#!/usr/bin/env pwsh
<#
.SYNOPSIS
    批量审计小说章节的正文纯度、字数区间与可量化风格预警。
.DESCRIPTION
    对 output/ 目录下所有章节文件执行确定性检查：
    1. 正文是否误混入生产元数据（概要、爽点、情绪曲线、章末钩子、下章预告）
    4. 正文字数是否在硬性要求范围内
    5. 章末钩子是否与下一章实际标题匹配
    6. 现代词汇检测（对照文风指南禁用词汇表，含 IT/官僚/通用三类）
    7. 段落长度预警（默认参考线 250 字，不自动判错）
    8. 句长分布预警：平均句长、超长句、最长句
    9. 破折号密度预警：定位可能的连环从句，交由人工判断
    10.直接情绪词预警：只定位密集处，不机械限制表达
.PARAMETER OutputDir
    包含章节文件的 output 目录路径。
.PARAMETER MinChars
    最低正文字数（默认 2800）。
.PARAMETER MaxChars
    最高正文字数（默认 3200）。
.PARAMETER MaxAvgSentence
    平均句长人工复核参考线（默认 32 字）。以——分隔的从句不算断句。
.PARAMETER MaxDashPerPara
    单段 —— 密度人工复核参考线（默认 2）。
.PARAMETER MaxEmotionWords
    单章直接情绪词人工复核参考线（默认 2）。
.PARAMETER Json
    以 JSON 格式输出完整审计结果。
.EXAMPLE
    ./audit-chapters.ps1 -OutputDir ./output
.EXAMPLE
    ./audit-chapters.ps1 -OutputDir ./output -MinChars 3000 -MaxChars 5000 -Json
#>

param(
    [string]$OutputDir,
    [int]$MinChars = 2800,
    [int]$MaxChars = 3200,
    [int]$MaxAvgSentence = 32,
    [int]$MaxDashPerPara = 2,
    [int]$MaxEmotionWords = 2,
    [string]$ConfigPath,
    [string]$ForbiddenTermsPath,
    [string[]]$ModernRegisterMarkers,
    [string[]]$AncientRegisterMarkers,
    [switch]$DualRegister,
    [switch]$SingleRegister,
    [switch]$Json
)

$ErrorActionPreference = 'Stop'

function Stop-ChapterAudit {
    param([string]$Message, [ValidateSet('Business', 'Configuration')][string]$Kind)
    $code = if ($Kind -eq 'Business') { 1 } else { 2 }
    if ($Json) {
        [pscustomobject]@{ isClean = $false; errorType = $Kind; error = $Message; exitCode = $code } | ConvertTo-Json -Depth 3
    }
    else { Write-Error $Message -ErrorAction Continue }
    exit $code
}

if ([string]::IsNullOrWhiteSpace($OutputDir)) {
    Stop-ChapterAudit -Message '必须提供 -OutputDir' -Kind Business
}

$minCharsExplicit = $PSBoundParameters.ContainsKey('MinChars')
$maxCharsExplicit = $PSBoundParameters.ContainsKey('MaxChars')
$modernMarkersExplicit = $PSBoundParameters.ContainsKey('ModernRegisterMarkers')
$ancientMarkersExplicit = $PSBoundParameters.ContainsKey('AncientRegisterMarkers')

$helperPath = Join-Path (Split-Path -Parent (Split-Path -Parent $PSScriptRoot)) 'novel-chapter-pipeline\scripts\project-config.ps1'
try {
    if (-not (Test-Path -LiteralPath $helperPath -PathType Leaf)) {
        throw "项目配置解析器不存在: $helperPath"
    }
    . $helperPath
    $projectConfig = Import-NovelProjectConfig -ConfigPath $ConfigPath -AnchorPath $OutputDir

    if ($null -ne $projectConfig) {
        $configuredMin = Get-NovelNestedValue -InputObject $projectConfig.Data -Path @('quality', 'minChars')
        $configuredMax = Get-NovelNestedValue -InputObject $projectConfig.Data -Path @('quality', 'maxChars')
        if (-not $minCharsExplicit -and $null -ne $configuredMin) { $MinChars = [int]$configuredMin }
        if (-not $maxCharsExplicit -and $null -ne $configuredMax) { $MaxChars = [int]$configuredMax }
    }
    if ($MinChars -lt 0 -or $MaxChars -lt $MinChars) {
        throw "字数区间无效: $MinChars-$MaxChars"
    }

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
    Stop-ChapterAudit -Message $_.Exception.Message -Kind Configuration
}

if (-not (Test-Path -LiteralPath $OutputDir -PathType Container)) {
    Stop-ChapterAudit -Message "目录不存在: $OutputDir" -Kind Business
}

try {
    $files = @(Get-ChildItem -LiteralPath $OutputDir -Filter "第*.md" | Where-Object { $_.Name -match '^第\d+章_' } | Sort-Object Name)
}
catch { Stop-ChapterAudit -Message "扫描章节目录失败: $($_.Exception.Message)" -Kind Configuration }
if ($files.Count -eq 0) {
    Stop-ChapterAudit -Message "在 $OutputDir 中未找到标准章节文件（模式: 第N章_*.md；规则文档、蓝图和提示词不会参与扫描）" -Kind Business
}

# Build chapter name map for hook verification
$chapterMap = @{}
foreach ($f in $files) {
    if ($f.Name -match '^第(\d+)章_(.+)\.md$') {
        $num = [int]$Matches[1]
        $title = $Matches[2]
        $chapterMap[$num] = @{ Title = $title; FileName = $f.Name }
    }
}

$results = @()

try {
foreach ($file in $files) {
    $content = Get-Content -LiteralPath $file.FullName -Raw -Encoding UTF8
    $issues = @()
    $warnings = @()
    $chapterNum = 0

    if ($file.Name -match '^第(\d+)章_') {
        $chapterNum = [int]$Matches[1]
    }

    # --- PUBLISHED BODY PURITY ---
    $headerFields = @{
        "本章概要" = $content -match '> \*\*本章概要\*\*'
        "本章爽点" = $content -match '> \*\*本章爽点\*\*'
        "情绪曲线" = $content -match '> \*\*情绪曲线\*\*'
        "涉及角色" = $content -match '> \*\*涉及角色\*\*'
        "涉及地点" = $content -match '> \*\*涉及地点\*\*'
    }
    foreach ($field in $headerFields.GetEnumerator()) {
        if ($field.Value) {
            $issues += "正文混入生产元数据: $($field.Key)"
        }
    }

    if ($content -match '> \*\*章末钩子\*\*') {
        $issues += "正文混入生产元数据: 章末钩子"
    }
    if ($content -match '> \*\*下章预告\*\*') {
        $issues += "正文混入生产元数据: 下章预告"
    }

    # --- WORD COUNT CHECK ---
    # 兼容旧稿：旧稿有生产元数据时，从首个分隔线后取正文；纯正文从 H1 后开始。
    # 正文中的 '---' 是场景分隔，不得误判为头部结束。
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
    $charCount = ($body -replace '\s', '').Length

    # 双语体分段完全由项目配置的 register markers 决定；单语体扫描全文。
    try {
        $ancientBody = Get-NovelAncientRegisterText -Lines @($body -split "`n") -DualRegister $useDualRegister -ModernMarkers $modernMarkers -AncientMarkers $ancientMarkers
    }
    catch {
        $issues += "语体配置错误: $($_.Exception.Message)"
        $ancientBody = $body
    }

    if ($charCount -lt $MinChars) {
        $issues += "字数不足: ${charCount}字 (最低${MinChars}字, 缺$($MinChars - $charCount)字)"
    }
    elseif ($charCount -gt $MaxChars) {
        $issues += "字数超标: ${charCount}字 (最高${MaxChars}字, 超$($charCount - $MaxChars)字)"
    }

    # --- PROJECT FORBIDDEN-TERM CHECK ---
    $ancientHardHits = @(Find-NovelRuleHits -Text $ancientBody -Rules $qualityRules.AncientHard)
    $globalHardHits = @(Find-NovelRuleHits -Text $body -Rules $qualityRules.GlobalHard)
    $hardHits = @($ancientHardHits) + @($globalHardHits)
    if ($hardHits.Count -gt 0) {
        $details = @($hardHits | ForEach-Object {
            $suggestion = if ([string]::IsNullOrWhiteSpace($_.Replacement)) { '' } else { "→$($_.Replacement)" }
            "$($_.Id)[$($_.Pattern)]×$($_.Count)$suggestion"
        })
        $issues += "命中项目硬禁词: $($details -join ', ')"
    }
    $warningTermHits = @(Find-NovelRuleHits -Text $body -Rules $qualityRules.Warnings)
    if ($warningTermHits.Count -gt 0) {
        $details = @($warningTermHits | ForEach-Object { "$($_.Id)[$($_.Pattern)]×$($_.Count)" })
        $warnings += "命中项目预警词: $($details -join ', ') — 需人工复核"
    }

    # --- FOURTH-WALL CHECK: CHAPTER NUMBER REFERENCES ---
    # 正文中严禁出现"第X章"引用（第四面墙破裂）。
    # 检测 "第" + (数字/中文数字) + "章" 模式。
    # 双语体下用 $ancientBody：现实线的元叙事章节引用由项目语体边界豁免。
    if ($ancientBody -match '第[0-9零一二三四五六七八九十百]+章') {
        $issues += "第四面墙破裂: 正文含章节号引用，应以故事内时间/事件指代前文"
    }

    # --- PARAGRAPH LENGTH + DASH RUN-ON CHECK ---
    # 段落以空行分隔；本格式中每段通常占一行。
    $bodyLines = $body -split "`n"
    $longParas = @()
    $dashRunOns = @()
    $paraNum = 0
    foreach ($line in $bodyLines) {
        $t = $line.Trim()
        if ($t.Length -eq 0) { continue }
        $paraNum++
        $paraChars = ($line -replace '\s', '').Length
        if ($paraChars -gt 250) {
            $longParas += "P${paraNum}:${paraChars}字"
        }
        # 破折号连环句：单段内 —— 数量 > MaxDashPerPara 说明从句被焊接成 run-on。
        # 默认 2 与 output/文风指南.md 的“单段 —— 不超过 2 个”保持一致。
        $dashInPara = ([regex]::Matches($line, '——')).Count
        if ($dashInPara -gt $MaxDashPerPara) {
            $dashRunOns += "P${paraNum}:${dashInPara}个——"
        }
    }
    if ($longParas.Count -gt 0) {
        $warnings += "长段预警(>250字): $($longParas -join ', ') — 仅检查是否难读，不按长度自动拆段"
    }
    if ($dashRunOns.Count -gt 0) {
        $warnings += "破折号密集预警(单段>${MaxDashPerPara}个——): $($dashRunOns -join ', ') — 结合语义人工判断"
    }

    # --- SENTENCE LENGTH ANALYSIS (铁律一/铁律三/11.1：单句≤40字，短句推进) ---
    # 关键：—— 故意不作为断句符。"用——把三五个从句焊成一句不喘气的长句"正是
    # 要捕捉的滑坡——它能骗过"段落≤250字"检查（只要不单独成段），却让平均句长翻倍。
    $flat = $body -replace '[“”"「」『』]', '' -replace '\s', ''
    $sentences = @($flat -split '[。！？]' | Where-Object { $_.Length -gt 0 })
    $sentenceCount = $sentences.Count
    $over40 = @($sentences | Where-Object { $_.Length -gt 40 })
    $over60 = @($sentences | Where-Object { $_.Length -gt 60 })
    if ($sentenceCount -gt 0) {
        $maxLen = ($sentences | Measure-Object Length -Maximum).Maximum
        $avgLen = [math]::Round(($sentences | Measure-Object Length -Average).Average, 1)
        $pctOver40 = [math]::Round($over40.Count / $sentenceCount * 100, 1)
    }
    else {
        $maxLen = 0; $avgLen = 0; $pctOver40 = 0
    }
    $dashCount = ([regex]::Matches($body, '——')).Count
    $dashPer1k = if ($charCount -gt 0) { [math]::Round($dashCount / $charCount * 1000, 1) } else { 0 }

    # 平均句长只用于发现漂移，不脱离语境判定优劣。
    if ($avgLen -gt $MaxAvgSentence) {
        $warnings += "平均句长预警: ${avgLen}字 (参考线${MaxAvgSentence}字, 最长${maxLen}字, 超40字句占${pctOver40}%) — 需人工检查是否清楚"
    }

    # --- EMOTION WORD CAP (铁律六：直接情绪词应 <3 处) ---
    $emotionPattern = '愤怒|悲伤|感动|震惊|恐惧|绝望|欣慰|难过|喜悦|惊讶|激动'
    $emoMatches = [regex]::Matches($body, $emotionPattern)
    if ($emoMatches.Count -gt $MaxEmotionWords) {
        $grouped = ($emoMatches | ForEach-Object { $_.Value } | Group-Object | ForEach-Object { "$($_.Name)×$($_.Count)" }) -join ','
        $warnings += "直接情绪词预警: $($emoMatches.Count)处 ($grouped) — 需人工检查是否准确且必要"
    }

    # --- SIMILE DENSITY CHECK (铁律十：—— 比喻密度) ---
    # "像" 作为比喻引导词在解释型叙述中占比过高，是文笔退化的协变信号。
    $xiangCount = ([regex]::Matches($body, '像')).Count
    $xiangPer1k = if ($charCount -gt 0) { [math]::Round($xiangCount / $charCount * 1000, 1) } else { 0 }
    if ($xiangPer1k -gt 3.5) {
        $warnings += "比喻密度预警: '像' ${xiangPer1k}/千字 ($($xiangCount)处) — 只检查具体段落是否喧宾夺主"
    }

    # --- NON-BLOCKING STYLE WARNINGS (需人工复核，不替代章节吸引力检查) ---
    $actionPattern = '翻开|递出|按下|点亮|盖印|停住|揭开|合上|推|放|抽出|拔|落下|砸|撞|退|跪|起身|伸手|收回|握|捏|抬头|低头|转身|关上|打开|封住|碎|裂|亮|灭|浸|烧|写|划|敲|扣'
    $evidencePattern = '物件|器物|工具|衣物|食物|书信|地图|伤口|脚印|气味|声音|火光|水迹|道路|门窗'
    $conflictPattern = '却|但|只是|偏偏|忽然|已经|不能|不准|拦|压|封|罚|扣|审|问责|反噬|威胁|危险|死|错|改|抹|藏|阻|逼|冷|静'
    $weakActionPattern = '看了看|想了想|走过去|走回来|沉默了一会儿|过了一会儿|随后|然后|接着|与此同时'
    $abstractEmotionPattern = '复杂|沉重|压抑|凝重|难以言喻|五味杂陈|心中一震|心里一沉|十分|非常'

    $lowDensityStreak = 0
    $maxLowDensityStreak = 0
    foreach ($line in $bodyLines) {
        $t = $line.Trim()
        if ($t.Length -eq 0) { continue }
        $hasSignal = ($t -match $actionPattern) -or ($t -match $evidencePattern) -or ($t -match $conflictPattern)
        if ((($t -replace '\s', '').Length -gt 45) -and -not $hasSignal) {
            $lowDensityStreak++
            if ($lowDensityStreak -gt $maxLowDensityStreak) { $maxLowDensityStreak = $lowDensityStreak }
        }
        else { $lowDensityStreak = 0 }
    }
    if ($maxLowDensityStreak -ge 2) {
        $warnings += "疑似信息密度不足: 连续${maxLowDensityStreak}段缺少动作/物证/冲突信号（需人工复核）"
    }

    $actionCount = ([regex]::Matches($body, $actionPattern)).Count
    $actionPer1k = if ($charCount -gt 0) { [math]::Round($actionCount / $charCount * 1000, 1) } else { 0 }
    if ($charCount -gt 0 -and $actionPer1k -lt 8) {
        $warnings += "疑似动作推进不足: 动作词密度 ${actionPer1k}/千字，检查关键动作是否有可见后果"
    }

    $weakActionCount = ([regex]::Matches($body, $weakActionPattern)).Count
    if ($weakActionCount -ge 8) {
        $warnings += "疑似流水账: 弱推进/顺序词 ${weakActionCount}处，检查路程/闲聊/等待是否无功能"
    }

    $abstractEmotionCount = ([regex]::Matches($body, $abstractEmotionPattern)).Count
    if ($abstractEmotionCount -ge 10) {
        $warnings += "疑似空泛抒情: 抽象情绪/评价词 ${abstractEmotionCount}处，检查是否已用身体/物件/动作承载"
    }

    if ($content -match '> \*\*章末钩子\*\*[：:]\s*(.+)$') {
        $hookText = $Matches[1].Trim()
        if ($hookText -match '更大的阴谋|一切才刚刚开始|危险已经来了|无人知道|风暴将至') {
            $warnings += "章末钩子疑似泛泛悬念: '$hookText'"
        }
        elseif ($hookText -notmatch '谁|为何|为什么|哪|何处|怎么|是否|能否|发生|出现|发现|失去|得到|到来|离开|打开|关闭|阻止|选择|代价|危险|秘密|真相|死亡|活着') {
            $warnings += "章末钩子具体性不足: '$hookText'（需人工确认是否有下一问）"
        }
    }

    # --- HOOK-NEXT CHAPTER CONSISTENCY ---
    if ($chapterNum -gt 0 -and $content -match '> \*\*下章预告\*\*[：:]\s*.+?第(\d+)章') {
        $nextNum = [int]$Matches[1]
        if ($chapterMap.ContainsKey($nextNum)) {
            # Hook references exist and next chapter exists — OK
        }
        else {
            if ($nextNum -gt 0) {
                $issues += "下章预告指向第${nextNum}章，但该文件不存在"
            }
        }
    }

    $results += [PSCustomObject]@{
        Chapter      = $file.Name
        CharCount    = $charCount
        CharStatus   = if ($charCount -lt $MinChars) { "UNDER" }
                       elseif ($charCount -gt $MaxChars) { "OVER" }
                       else { "OK" }
        AvgSentence  = $avgLen
        MaxSentence  = $maxLen
        PctOver40    = $pctOver40
        DashPer1k    = $dashPer1k
        XiangCount   = $xiangCount
        XiangPer1k   = $xiangPer1k
        EmotionWords = $emoMatches.Count
        IssueCount   = $issues.Count
        Issues       = $issues -join "; "
        WarningCount = $warnings.Count
        Warnings     = $warnings -join "; "
        IsClean      = ($issues.Count -eq 0)
    }
}
}
catch {
    Stop-ChapterAudit -Message "章节审计工具执行失败: $($_.Exception.Message)" -Kind Configuration
}

$totalIssues = ($results | Measure-Object IssueCount -Sum).Sum
if ($null -eq $totalIssues) { $totalIssues = 0 }

# Output
if ($Json) {
    $output = @{
        auditTime = (Get-Date -Format "yyyy-MM-dd HH:mm:ss")
        thresholds = @{
            minChars = $MinChars; maxChars = $MaxChars
            maxAvgSentence = $MaxAvgSentence; maxDashPerPara = $MaxDashPerPara
            maxEmotionWords = $MaxEmotionWords
            maxXiangPer1k = 3.5
        }
        configuration = @{
            projectConfig = if ($null -ne $projectConfig) { $projectConfig.Path } else { $null }
            forbiddenTerms = $qualityRules.Path
            dualRegister = $useDualRegister
            modernMarkers = @($modernMarkers)
            ancientMarkers = @($ancientMarkers)
        }
        summary = @{
            totalChapters = $results.Count
            cleanChapters = @($results | Where-Object IsClean).Count
            issuesFound = ($results | Measure-Object IssueCount -Sum).Sum
            warningsFound = ($results | Measure-Object WarningCount -Sum).Sum
            charOk = @($results | Where-Object CharStatus -eq "OK").Count
            charUnder = @($results | Where-Object CharStatus -eq "UNDER").Count
            charOver = @($results | Where-Object CharStatus -eq "OVER").Count
        }
        chapters = $results | Select-Object Chapter, CharCount, CharStatus, AvgSentence, MaxSentence, PctOver40, DashPer1k, XiangCount, XiangPer1k, EmotionWords, IssueCount, Issues, WarningCount, Warnings
    }
    $output | ConvertTo-Json -Depth 4
}
else {
    Write-Host "小说章节审计报告" -ForegroundColor Cyan
    Write-Host "审计时间: $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')" -ForegroundColor Cyan
    Write-Host "字数阈值: ${MinChars}-${MaxChars} 字 | 平均句长预警线: ${MaxAvgSentence}字 | 单段——预警线: ${MaxDashPerPara}" -ForegroundColor Cyan
    Write-Host ""

    $cleanCount = @($results | Where-Object IsClean).Count
    $totalWarnings = ($results | Measure-Object WarningCount -Sum).Sum

    Write-Host "========" -ForegroundColor Cyan
    Write-Host "章节总数: $($results.Count) | 无硬问题: $cleanCount | 硬问题数: $totalIssues | 预警数: $totalWarnings" -ForegroundColor White
    Write-Host "字数达标: $(@($results | Where-Object CharStatus -eq 'OK').Count) | 不足: $(@($results | Where-Object CharStatus -eq 'UNDER').Count) | 超标: $(@($results | Where-Object CharStatus -eq 'OVER').Count)" -ForegroundColor White
    Write-Host ""

    $problemChapters = $results | Where-Object { -not $_.IsClean }
    if ($problemChapters) {
        Write-Host "硬问题章节:" -ForegroundColor Yellow
        foreach ($ch in $problemChapters) {
            Write-Host "  $($ch.Chapter)  [均句${($ch.AvgSentence)}字 最长${($ch.MaxSentence)}字 ——密度${($ch.DashPer1k)}/千字 像密度${($ch.XiangPer1k)}/千字]" -ForegroundColor Yellow
            $ch.Issues -split '; ' | ForEach-Object {
                Write-Host "    - $_" -ForegroundColor DarkYellow
            }
        }
    }
    else {
        Write-Host "✅ 所有章节通过硬审计！" -ForegroundColor Green
    }

    $warningChapters = $results | Where-Object { $_.WarningCount -gt 0 }
    if ($warningChapters) {
        Write-Host ""
        Write-Host "非阻塞文风预警（需人工复核）:" -ForegroundColor Magenta
        foreach ($ch in $warningChapters) {
            Write-Host "  $($ch.Chapter)" -ForegroundColor Magenta
            $ch.Warnings -split '; ' | ForEach-Object {
                Write-Host "    - $_" -ForegroundColor DarkMagenta
            }
        }
    }

}

if ($totalIssues -gt 0) { exit 1 }
exit 0
