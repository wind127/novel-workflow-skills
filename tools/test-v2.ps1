#Requires -Version 7.2
param(
    [Parameter(Mandatory)][string]$Work,
    [Parameter(Mandatory)][string]$Demo,
    [Parameter(Mandatory)][string]$ContextPath
)
$ErrorActionPreference = 'Stop'
function Assert-Result([bool]$Condition, [string]$Message) {
    if (-not $Condition) { throw "回归失败：$Message" }
}
function Assert-Rejected([scriptblock]$Action, [string]$Reason) {
    try { $null = & $Action }
    catch {
        if ($_.Exception.Message -match $Reason) { return }
        throw
    }
    throw "应该拒绝：$Reason"
}
function Save-TestJson([string]$Path, [object]$Value) {
    $Value | ConvertTo-Json -Depth 50 | Set-Content -LiteralPath $Path -Encoding utf8NoBOM
}
$scripts = Join-Path $Demo '.agents/skills/novel-chapter-pipeline/scripts'
$brief = Join-Path $scripts 'get-writing-brief.ps1'
$blind = Join-Path $scripts 'new-blind-read.ps1'
$measure = Join-Path $PSScriptRoot 'measure-study.ps1'
$manifest = Join-Path $Demo 'harbor-project.json'
$original = Get-Content -Raw -LiteralPath $manifest | ConvertFrom-Json
$sample = & $brief -ConfigPath $manifest -Chapter 1
Assert-Result ($sample.mode -eq 'Pro' -and $sample.profile -eq 'mystery' -and $sample.drafts -eq 1 -and $sample.routes -eq 2) '示例任务单'
Assert-Result ((Get-Content -Raw -LiteralPath $ContextPath) -match '## Reading Experience') '阅读体验记录'
$quick = & $brief -ConfigPath $manifest -Chapter 1 -Mode Fast -Profile relationship
Assert-Result ($quick.routes -eq 1 -and $quick.profile -eq 'relationship') '显式覆盖'
Assert-Result ($quick.revision -like '*心理*' -and $sample.revision -like '*线索*') '题材复查随显式覆盖切换'
$rich = & $brief -ConfigPath $manifest -Chapter 1 -Mode Master
Assert-Result ($rich.drafts -eq 3 -and $rich.routes -eq 3) '精雕预算'
$legacy = Join-Path $Work 'old.json'
Save-TestJson $legacy @{ projectCode = 'legacy' }
$old = & $brief -ConfigPath $legacy -Chapter 1
Assert-Result ($old.mode -eq 'Pro' -and $old.profile -eq 'general' -and $old.open.Count -eq 0) '无 craft 的旧版'
Save-TestJson $legacy @{ projectCode = 'legacy'; craft = @{mode = 'unknown'} }
Assert-Rejected { & $brief -ConfigPath $legacy -Chapter 1 } 'mode'
Write-Host 'PASS 三档预算、题材覆盖、Context 和旧书回退'

$ledger = Join-Path $Demo $original.craft.ledger
$before = Get-Content -Raw -LiteralPath $ledger
try {
    $events = @(
        @{id='bell';chapter=1;state='open';question='钟声来自哪里？';due=2;evidence='CH-0001 结尾'},
        @{id='seat';chapter=1;state='open';question='谁没到？';due=2;evidence='CH-0001 空座'},
        @{id='seat';chapter=2;state='paid';evidence='CH-0002 认出客人'},
        @{id='bell';chapter=4;state='paid';evidence='不应提前看到的答案'}
    )
    $prefs = @(
        @{status='candidate';rule='未经批准'},
        @{status='approved';rule='无依据'},
        @{status='approved';rule='保留话外音';scope='mystery';confirmation='作者确认：本书适用'},
        @{status='approved';rule='不同用途';scope='relationship';confirmation='仅限感情戏'}
    )
    $record = @{projectCode='harbor';events=$events;preferences=$prefs;beats=@(@{chapter=2;turn='错认';emotion='惊疑';nextMove='查船'},@{chapter=3;turn='未来'})}
    Save-TestJson $ledger $record
    $hash = (Get-FileHash -LiteralPath $ledger).Hash
    $current = & $brief -ConfigPath $manifest -Chapter 3
    Assert-Result ($current.open.Count -eq 1 -and $current.open[0].overdue -and $current.open[0].id -eq 'bell') '回看时不偷读未来兑现'
    Assert-Result ($current.preferences.Count -eq 1 -and $current.preferences[0] -eq '保留话外音') '只使用有确认依据的同范围偏好'
    Assert-Result ($current.recent.Count -eq 1 -and $current.recent[0].turn -eq '错认') '隔离本章及未来读感'
    Assert-Result ($hash -eq (Get-FileHash -LiteralPath $ledger).Hash) '生成任务单不能修改记录'
    Assert-Result ($current.messages.Count -eq 0) '旧书无传信记录'
    $record.messages = @(
        @{id='note';chapter=1;state='seen';holder='甲';recipient='乙';evidence='看见灯亮'},
        @{id='note';chapter=2;state='delayed';evidence='两岸断航'},
        @{id='note';chapter=3;state='told';evidence='交给乙的信'}
    )
    Save-TestJson $ledger $record
    $now = & $brief -ConfigPath $manifest -Chapter 3
    Assert-Result ($now.messages.Count -eq 1 -and $now.messages[0].delay -eq '两岸断航' -and $now.messages[0].holder -eq '甲') '分开见闻与送达'
    Assert-Result ((& $brief -ConfigPath $manifest -Chapter 4).messages.Count -eq 0) '消息送达后停止提醒'
    $record.messages = @(@{id='missing';chapter=1;state='told';evidence='未曾出现'})
    Save-TestJson $ledger $record
    Assert-Rejected { & $brief -ConfigPath $manifest -Chapter 3 } '前置见闻'
    $record.projectCode = 'other'
    Save-TestJson $ledger $record
    Assert-Rejected { & $brief -ConfigPath $manifest -Chapter 3 } 'projectCode'
}
finally { Set-Content -LiteralPath $ledger -Value $before -NoNewline }
Write-Host 'PASS 期待兑现、过期提醒、偏好确认、跨书和未来章隔离'

$study = Join-Path $Work '盲选'
$null = New-Item -ItemType Directory -Path $study
$drafts = foreach ($name in @('old','new','third')) {
    $draft = Join-Path $Work "$name.md"
    $line = switch ($name) { 'old' {'潮水正涨。'} 'new' {'他把船又往岸上拖了拖。'} 'third' {'台阶只剩最后一级。'} }
    Set-Content -LiteralPath $draft -Value "# $name`n`n$line"
    $draft
}
$trial = Join-Path $Work 'trial'
$null = & $blind -Drafts $drafts -Destination $trial 6>$null
Assert-Result ((Get-ChildItem -LiteralPath (Join-Path $trial 'reader') -Filter '*.md').Count -eq 3) '三份候选稿'
Assert-Result (-not (Select-String -Path "$trial/reader/*" -Pattern 'old|new|third|sourceIndex|旧版|新版')) '盲包不泄露源文件与版本'
Assert-Rejected { & $blind -Drafts $drafts -Destination $trial } '已存在'
Assert-Rejected { & $blind -Drafts @($drafts[0],$drafts[0]) -Destination (Join-Path $Work 'dup') } '重复'
Write-Host 'PASS 三稿匿名化、拒绝覆盖和重复候选'

$cases = Get-Content -LiteralPath (Join-Path $PSScriptRoot '../benchmarks/cases.json') -Raw | ConvertFrom-Json
Assert-Result ($cases.Count -eq 12 -and ($cases.id | Sort-Object -Unique).Count -eq 12) '评测题覆盖'
$empty = & $measure -Directory $study
Assert-Result ($null -eq $empty.winRate -and -not $empty.complete) '无人投票不算胜率'
$counter = 0
foreach ($case in $cases) {
    $counter++
    $folder = Join-Path $study $case.id
    $null = & $blind -Drafts $drafts[0..1] -Destination $folder -CaseId $case.id 6>$null
    $key = Get-Content -Raw -LiteralPath "$folder/key.json" | ConvertFrom-Json
    $form = Join-Path $folder 'reader/vote.json'
    $vote = Get-Content -Raw -LiteralPath $form | ConvertFrom-Json
    $vote.reader = if ($counter -eq 12) { 'self' } else { 'human' }
    $vote.choice = if ($counter -le 9) { ($key.entries | Where-Object sourceIndex -eq 2).label } else { 'tie' }
    $vote.evidence = '仅用于临时测试的合成意见'
    Save-TestJson $form $vote
}
$subset = & $measure -Directory $study
Assert-Result (-not $subset.complete -and $subset.human -eq 11 -and $subset.wins -eq 9 -and -not $subset.targetMet) '自审不能当真人票'
$vote.reader = 'human'
Save-TestJson $form $vote
$full = & $measure -Directory $study
Assert-Result ($full.complete -and $full.targetMet -and $full.winRate -eq 0.75 -and $full.ties -eq 3) '平局计入分母'
$vote.choice = 'neither'
Save-TestJson $form $vote
Assert-Result ((& $measure -Directory $study).neither -eq 1) '两版均弃须保留'
$vote.choice = 'invalid'
Save-TestJson $form $vote
Assert-Rejected { & $measure -Directory $study } '无效选项'
$vote.choice = 'tie'
Save-TestJson $form $vote
Add-Content -LiteralPath "$folder/reader/A.md" -Value '稿件已改'
Assert-Rejected { & $measure -Directory $study } '漂移'
Write-Host 'PASS 十二题合成计票、排除自审、空票、平局和换稿保护'

$cross = Join-Path $PSScriptRoot 'measure-model-study.ps1'
$trialRoot = Join-Path $Work 'counterbalance'
$null = New-Item -ItemType Directory -Path "$trialRoot/reviews"
$null = New-Item -ItemType Directory -Path "$trialRoot/pairs"
Save-TestJson "$trialRoot/cases.json" @(@{id='order'})
$null = & $blind -Drafts $drafts[0..1] -CaseId order -Destination "$trialRoot/pairs/order" 6>$null
$prepared = & $cross -Directory $trialRoot -PrepareReverse
Assert-Result ($prepared.counts.pending -eq 1 -and -not $prepared.complete) '没有模型意见'
$map = Get-Content "$trialRoot/pairs/order/key.json" -Raw | ConvertFrom-Json
$pick = ($map.entries | Where-Object sourceIndex -eq 2).label
$other = if ($pick -eq 'B') { 'A' } else { 'B' }
$ballot = @{ id='order'; choice=$pick; evidence='仅测试顺序' }
Save-TestJson "$trialRoot/reviews/1-pairs.json" $ballot
Assert-Result ((& $cross -Directory $trialRoot).counts.pending -eq 1) '一票不足'
Save-TestJson "$trialRoot/reviews/2-reverse.json" $ballot
Assert-Result ((& $cross -Directory $trialRoot).counts.split -eq 1) '两次同标签属分歧'
$ballot.choice = $other
Save-TestJson "$trialRoot/reviews/2-reverse.json" $ballot
$matched = & $cross -Directory $trialRoot
Assert-Result ($matched.reader -eq 'model' -and $matched.counts.candidate -eq 1 -and $matched.complete) '反序一致只计一题'
Add-Content -LiteralPath "$trialRoot/reverse/order/reader/B.md" -Value '反序漂移'
Assert-Rejected { & $cross -Directory $trialRoot } '反序稿漂移'
Write-Host 'PASS 模型双序计票、缺票、分歧、反序稿保护'
