#!/usr/bin/env pwsh
<#
.SYNOPSIS
    追踪小说文笔风格随章节推进的"漂移"，在长跑中肉眼可见地暴露质量退化。
.DESCRIPTION
    确定性地度量每章的文笔指标，并以"基线章"（默认前 N 章的中位数）为参照，
    标记偏离基线过大的章节。设计动机：

    在一次实跑（50 章）中，平均句长从第 1 章的 ~19 字一路漂到第 34 章的 ~44 字，
    破折号密度从 8/千字 涨到 45/千字 —— 全部躲过了"段落≤250字"这类既有检查，
    因为长句是用 —— 焊接而成、并未单独成段。本脚本把这种缓慢滑坡量化出来。

    度量指标（每章）：
      - 正文字数
      - 平均句长（以 。！？ 断句；—— 不算断句，故意如此）
      - 最长句、超 40 字句占比
      - 破折号密度（—— 每千字）
      - 对话占比（引号内字符 / 正文字符）—— 过高="会说话的脑袋"
      - 平均段长、长段数量（段落节奏）
      - 直接情绪词数（铁律六）
      - 高频身体词（重复动作风险）
      - 非阻塞文风预警：信息密度、动作推进、流水账、空泛抒情、章尾悬念（需人工复核）

    输出每章指标表 + 与基线的偏离标记；可 -Json 供门禁/其他工具消费。
.PARAMETER OutputDir
    包含章节文件的 output 目录路径。
.PARAMETER BaselineCount
    取前几章作为"精品基线"（默认 5）。基线用中位数，抗个别异常章干扰。
.PARAMETER Json
    以 JSON 输出。
.EXAMPLE
    ./style-metrics.ps1 -OutputDir ./output
.EXAMPLE
    ./style-metrics.ps1 -OutputDir ./output -BaselineCount 5 -Json
#>

param(
    [string]$OutputDir,
    [int]$BaselineCount = 5,
    [switch]$FailOnDrift,
    [switch]$Json
)

$ErrorActionPreference = 'Stop'

function Stop-StyleMetrics {
    param([string]$Message, [ValidateSet('Business', 'Configuration')][string]$Kind)
    $code = if ($Kind -eq 'Business') { 1 } else { 2 }
    if ($Json) {
        [pscustomobject]@{ isClean = $false; errorType = $Kind; error = $Message; exitCode = $code } | ConvertTo-Json -Depth 3
    }
    else { Write-Error $Message -ErrorAction Continue }
    exit $code
}

if ([string]::IsNullOrWhiteSpace($OutputDir)) {
    Stop-StyleMetrics -Message '必须提供 -OutputDir' -Kind Business
}

if (-not (Test-Path -LiteralPath $OutputDir -PathType Container)) {
    Stop-StyleMetrics -Message "目录不存在: $OutputDir" -Kind Business
}

try {
    $files = @(Get-ChildItem -LiteralPath $OutputDir -Filter "第*.md" |
        Where-Object { $_.Name -match '^第\d+章_' } |
        Sort-Object { [int]($_.Name -replace '^第(\d+)章.*', '$1') })
}
catch { Stop-StyleMetrics -Message "扫描章节目录失败: $($_.Exception.Message)" -Kind Configuration }

if ($files.Count -eq 0) {
    Stop-StyleMetrics -Message "在 $OutputDir 中未找到标准章节文件（模式: 第N章_*.md；规则文档、蓝图和提示词不会参与扫描）" -Kind Business
}

function Get-Body {
    param([string]$Content)
    $lines = $Content -split '\r?\n'
    $hasProductionMetadata = $Content -match '> \*\*(本章概要|本章爽点|情绪曲线|涉及角色|涉及地点)\*\*'
    $bodyStart = 0
    if ($hasProductionMetadata) {
        for ($i = 0; $i -lt $lines.Count; $i++) {
            if ($lines[$i].Trim() -eq '---') { $bodyStart = $i + 1; break }
        }
    }
    elseif ($lines.Count -gt 0 -and $lines[0].Trim() -match '^#\s+') {
        $bodyStart = 1
    }
    $body = ""
    for ($i = $bodyStart; $i -lt $lines.Count; $i++) {
        if ($lines[$i].Trim() -match '^> \*\*章末钩子') { break }
        $body += $lines[$i] + "`n"
    }
    return $body
}

function Get-Median {
    param([double[]]$Values)
    if ($Values.Count -eq 0) { return 0 }
    $sorted = $Values | Sort-Object
    $mid = [math]::Floor($sorted.Count / 2)
    if ($sorted.Count % 2 -eq 1) { return $sorted[$mid] }
    return [math]::Round(($sorted[$mid - 1] + $sorted[$mid]) / 2, 1)
}

function Test-StyleWarnings {
    param([string]$Body, [int]$CharCount)
    $warnings = @()
    $paragraphs = @($Body -split "`n" | ForEach-Object { $_.Trim() } | Where-Object { $_.Length -gt 0 })
    $actionPattern = '翻开|递出|按下|点亮|盖印|停住|揭开|合上|推|放|抽出|拔|落下|砸|撞|退|跪|起身|伸手|收回|握|捏|抬头|低头|转身|关上|打开|封住|碎|裂|亮|灭|浸|烧|写|划|敲|扣'
    $evidencePattern = '物件|器物|工具|衣物|食物|书信|地图|伤口|脚印|气味|声音|火光|水迹|道路|门窗'
    $conflictPattern = '却|但|只是|偏偏|忽然|已经|不能|不准|拦|压|封|罚|扣|审|问责|反噬|威胁|危险|死|错|改|抹|藏|阻|逼|冷|静'
    $weakActionPattern = '看了看|想了想|走过去|走回来|沉默了一会儿|过了一会儿|随后|然后|接着|与此同时'
    $abstractEmotionPattern = '复杂|沉重|压抑|凝重|难以言喻|五味杂陈|心中一震|心里一沉|十分|非常'

    $lowDensityStreak = 0; $maxLowDensityStreak = 0
    foreach ($p in $paragraphs) {
        $hasSignal = ($p -match $actionPattern) -or ($p -match $evidencePattern) -or ($p -match $conflictPattern)
        if ((($p -replace '\s', '').Length -gt 45) -and -not $hasSignal) {
            $lowDensityStreak++
            if ($lowDensityStreak -gt $maxLowDensityStreak) { $maxLowDensityStreak = $lowDensityStreak }
        } else { $lowDensityStreak = 0 }
    }
    if ($maxLowDensityStreak -ge 2) { $warnings += "信息密度预警" }

    $actionCount = ([regex]::Matches($Body, $actionPattern)).Count
    $actionPer1k = if ($CharCount -gt 0) { [math]::Round($actionCount / $CharCount * 1000, 1) } else { 0 }
    if ($CharCount -gt 0 -and $actionPer1k -lt 8) { $warnings += "动作推进不足" }

    if (([regex]::Matches($Body, $weakActionPattern)).Count -ge 8) { $warnings += "流水账风险" }
    if (([regex]::Matches($Body, $abstractEmotionPattern)).Count -ge 10) { $warnings += "空泛抒情风险" }

    return $warnings
}

$metrics = @()

try {
foreach ($file in $files) {
    $content = Get-Content -LiteralPath $file.FullName -Raw -Encoding UTF8
    $body = Get-Body $content
    $num = [int]($file.Name -replace '^第(\d+)章.*', '$1')

    $charCount = ($body -replace '\s', '').Length

    # 段落指标：正文中非空行视为段落，捕捉节奏密度和长段堆积。
    $paragraphs = @($body -split "`n" | ForEach-Object { $_.Trim() } | Where-Object { $_.Length -gt 0 })
    $paraLengths = @($paragraphs | ForEach-Object { ($_ -replace '\s', '').Length })
    $avgParaLen = if ($paraLengths.Count -gt 0) { [math]::Round(($paraLengths | Measure-Object -Average).Average, 1) } else { 0 }
    $longParaCount = @($paraLengths | Where-Object { $_ -gt 250 }).Count

    # 对话字符（中英文引号都算）
    $dialogueChars = 0
    foreach ($m in [regex]::Matches($body, '[“"「『][^”"」』]*[”"」』]')) {
        $dialogueChars += ($m.Value -replace '\s', '').Length
    }
    $dialoguePct = if ($charCount -gt 0) { [math]::Round($dialogueChars / $charCount * 100, 1) } else { 0 }

    # 句长（—— 故意不断句）
    $flat = $body -replace '[“”"「」『』]', '' -replace '\s', ''
    $sentences = @($flat -split '[。！？]' | Where-Object { $_.Length -gt 0 })
    if ($sentences.Count -gt 0) {
        $avgLen = [math]::Round(($sentences | Measure-Object Length -Average).Average, 1)
        $maxLen = ($sentences | Measure-Object Length -Maximum).Maximum
        $pctOver40 = [math]::Round((@($sentences | Where-Object { $_.Length -gt 40 }).Count) / $sentences.Count * 100, 1)
    }
    else {
        $avgLen = 0; $maxLen = 0; $pctOver40 = 0
    }

    $dashCount = ([regex]::Matches($body, '——')).Count
    $dashPer1k = if ($charCount -gt 0) { [math]::Round($dashCount / $charCount * 1000, 1) } else { 0 }

    $emoCount = ([regex]::Matches($body, '愤怒|悲伤|感动|震惊|恐惧|绝望|欣慰|难过|喜悦|惊讶|激动')).Count
    $bodyWordMatches = [regex]::Matches($body, '皱眉|攥拳|沉默|心头一震|指节|牙关|小指|呼吸|肩膀|脊背|手指|袖口|眼角|后背|头皮')
    $bodyWordCount = $bodyWordMatches.Count
    $xiangCount = ([regex]::Matches($body, '像')).Count
    $xiangPer1k = if ($charCount -gt 0) { [math]::Round($xiangCount / $charCount * 1000, 1) } else { 0 }
    $styleWarnings = Test-StyleWarnings -Body $body -CharCount $charCount

    $metrics += [PSCustomObject]@{
        Num          = $num
        Chapter      = $file.Name
        CharCount    = $charCount
        AvgParagraph = $avgParaLen
        LongParas    = $longParaCount
        AvgSentence  = $avgLen
        MaxSentence  = $maxLen
        PctOver40    = $pctOver40
        DashPer1k    = $dashPer1k
        XiangPer1k   = $xiangPer1k
        DialoguePct  = $dialoguePct
        EmotionWords = $emoCount
        BodyWords    = $bodyWordCount
        StyleWarnings = $styleWarnings
    }
}
}
catch { Stop-StyleMetrics -Message "文风指标工具执行失败: $($_.Exception.Message)" -Kind Configuration }

# 基线：前 BaselineCount 章的中位数
$baseN = [math]::Min($BaselineCount, $metrics.Count)
$baseSet = $metrics | Select-Object -First $baseN
$baseAvg = Get-Median ($baseSet.AvgSentence)
$baseDash = Get-Median ($baseSet.DashPer1k)
$baseDlg = Get-Median ($baseSet.DialoguePct)
$baseXiang = Get-Median ($baseSet.XiangPer1k)

# 漂移判据：相对基线放大到 1.6 倍（或绝对超阈值）即预警
function Test-Drift {
    param($Row)
    $flags = @()
    if ($Row.AvgSentence -gt [math]::Max($baseAvg * 1.6, 32)) { $flags += "句长漂移" }
    if ($Row.DashPer1k   -gt [math]::Max($baseDash * 2.0, 25)) { $flags += "破折号漂移" }
    if ($Row.DialoguePct -gt [math]::Max($baseDlg * 2.0, 35)) { $flags += "对话过载" }
    if ($Row.EmotionWords -ge 8) { $flags += "情绪词集中，复核是否准确" }
    if ($Row.XiangPer1k   -gt [math]::Max($baseXiang * 2.0, 3.5)) { $flags += "比喻过载" }
    if ($Row.LongParas -gt 0) { $flags += "长段落" }
    if ($Row.BodyWords -gt 30) { $flags += "身体词高频" }
    return $flags
}

$drifted = @($metrics | Where-Object { (Test-Drift $_).Count -gt 0 })
$styleWarned = @($metrics | Where-Object { $_.StyleWarnings.Count -gt 0 })

if ($Json) {
    $rows = $metrics | ForEach-Object {
        $f = Test-Drift $_
        [PSCustomObject]@{
            Num = $_.Num; Chapter = $_.Chapter; CharCount = $_.CharCount
            AvgParagraph = $_.AvgParagraph; LongParas = $_.LongParas
            AvgSentence = $_.AvgSentence; MaxSentence = $_.MaxSentence; PctOver40 = $_.PctOver40
            DashPer1k = $_.DashPer1k; XiangPer1k = $_.XiangPer1k; DialoguePct = $_.DialoguePct; EmotionWords = $_.EmotionWords; BodyWords = $_.BodyWords
            DriftFlags = $f
            StyleWarnings = $_.StyleWarnings
        }
    }
    @{
        baseline = @{ count = $baseN; avgSentence = $baseAvg; dashPer1k = $baseDash; xiangPer1k = $baseXiang; dialoguePct = $baseDlg }
        chapters = $rows
        driftedCount = $drifted.Count
        failedOnDrift = ($FailOnDrift -and $drifted.Count -gt 0)
    } | ConvertTo-Json -Depth 4
}
else {
    Write-Host "文笔漂移追踪报告" -ForegroundColor Cyan
    Write-Host "基线（前${baseN}章中位数）: 平均句长 ${baseAvg}字 | 破折号 ${baseDash}/千字 | 像 ${baseXiang}/千字 | 对话 ${baseDlg}%" -ForegroundColor Cyan
    Write-Host ""
    Write-Host ("{0,-5}{1,8}{2,8}{3,8}{4,8}{5,9}{6,9}{7,8}{8,8}{9,8}  {10}" -f "章", "字数", "均段", "长段", "均句长", "最长句", "超40%", "破折/千", "像/千", "对话%", "漂移") -ForegroundColor White
    Write-Host ("-" * 104) -ForegroundColor DarkGray

    foreach ($row in $metrics) {
        $flags = Test-Drift $row
        $color = if ($flags.Count -gt 0) { "Yellow" } else { "Gray" }
        $flagStr = if ($flags.Count -gt 0) { "⚠ " + ($flags -join ',') } else { "" }
            $styleFlagStr = if ($row.StyleWarnings.Count -gt 0) { " | 预警:" + ($row.StyleWarnings -join ',') } else { "" }
            Write-Host ("{0,-5}{1,8}{2,8}{3,8}{4,8}{5,8}{6,8}%{7,9}{8,8}{9,7}%  {10}{11}" -f `
            $row.Num, $row.CharCount, $row.AvgParagraph, $row.LongParas, $row.AvgSentence, $row.MaxSentence, `
            $row.PctOver40, $row.DashPer1k, $row.XiangPer1k, $row.DialoguePct, $flagStr, $styleFlagStr) -ForegroundColor $color
    }

    Write-Host ""
    Write-Host "========" -ForegroundColor Cyan
    Write-Host "漂移章节: $($drifted.Count) / $($metrics.Count)" -ForegroundColor $(if ($drifted.Count -gt 0) { "Yellow" } else { "Green" })
    Write-Host "文风预警章节（非阻塞，需人工复核）: $($styleWarned.Count) / $($metrics.Count)" -ForegroundColor $(if ($styleWarned.Count -gt 0) { "Magenta" } else { "Green" })
    if ($styleWarned.Count -gt 0) {
        Write-Host "提示: 文风预警只定位信息密度、动作推进、流水账、空泛抒情等风险，不替代章节吸引力人工判断。" -ForegroundColor DarkMagenta
    }
    if ($drifted.Count -gt 0) {
        Write-Host "建议: 对上述章节运行 audit-chapters.ps1 获取逐项问题，或触发文笔修复代理。" -ForegroundColor DarkYellow
    }
}

if ($FailOnDrift -and $drifted.Count -gt 0) { exit 1 }
exit 0
