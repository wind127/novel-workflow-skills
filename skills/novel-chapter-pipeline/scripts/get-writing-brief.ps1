#Requires -Version 7.2
param(
    [Parameter(Mandatory)][string]$ConfigPath,
    [Parameter(Mandatory)][ValidateRange(1, 999999)][int]$Chapter,
    [string]$Mode,
    [string]$Profile,
    [switch]$Json
)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'project-config.ps1')
$project = Import-NovelProjectConfig -ConfigPath $ConfigPath
$craft = $project.Data.craft
if (-not $Mode) { $Mode = if ($craft.mode) { $craft.mode } else { 'Pro' } }
if (-not $Profile) { $Profile = if ($craft.profile) { $craft.profile } else { 'general' } }

$budgets = @{
    Fast = @{routes=1; drafts=1; focus='保留一个值得读的变化。整稿首读，不做额外版本。'}
    Pro = @{routes=2; drafts=1; focus='给关键场面两种不同演法，试写最难的瞬间，择一成章。'}
    Master = @{routes=3; drafts=3; focus='同一契约下三份完整候选。匿名初读，选出骨架再复核事实。'}
}
$lenses = @{
    general = '人物要保住什么？选择以后，谁先改变了下一步？'
    progression = '旧积累这一次怎么派上用场？所得改变谁的行动、地位或选项？让胜利有余温。'
    mystery = '读者和人物各自看到了什么？给出能检验的证据，允许合理误判，保留揭示边界。'
    relationship = '双方各想得到什么，又不肯承认什么？让一次回应改变下一次相处的分寸。'
}
if (-not $budgets.ContainsKey($Mode)) { throw "未知 craft.mode：$Mode" }
if (-not $lenses.ContainsKey($Profile)) { throw "未知 craft.profile：$Profile" }

$ledger = @{events=@(); beats=@(); preferences=@()}
if ($craft.ledger) {
    $ledgerPath = Resolve-NovelProjectPath -ProjectConfig $project -Path $craft.ledger
    if (-not (Test-NovelPathWithinRoot -Path $ledgerPath -Root $project.Root)) { throw 'craft.ledger 必须在项目内' }
    $ledger = Get-Content -LiteralPath $ledgerPath -Raw -Encoding utf8 | ConvertFrom-Json -Depth 30
    if ($ledger.projectCode -cne $project.ProjectCode) { throw '阅读记录 projectCode 与当前项目不一致' }
    foreach ($field in @('events','beats','preferences')) {
        if ($ledger.$field -isnot [array]) { throw "阅读记录 $field 必须为数组" }
    }
}
$pending = @{}
foreach ($event in ($ledger.events | Sort-Object { [int]$_.chapter } -Stable)) {
    $number = [int]$event.chapter
    if ($number -ge $Chapter) { continue }
    $id = [string]$event.id
    if ($number -lt 1 -or -not $id.Trim() -or -not ([string]$event.evidence).Trim()) { throw "无效阅读事件：$id" }
    if ($event.state -eq 'open') {
        if ($pending.ContainsKey($id) -or -not ([string]$event.question).Trim()) { throw "重复或缺少问题：$id" }
        $pending[$id] = [ordered]@{id=$id; question=$event.question; since=$number; due=$null}
    }
    elseif ($event.state -notin @('advance','paid','retired') -or -not $pending.ContainsKey($id)) {
        throw "阅读事件缺少前置承诺或状态无效：$id"
    }
    if ($event.state -in @('paid','retired')) {
        $pending.Remove($id)
        continue
    }
    $promise = $pending[$id]
    if ($null -ne $event.due) {
        if ([int]$event.due -lt $number) { throw "预计兑现章早于记录：$id" }
        $promise.due = [int]$event.due
    }
    $promise.last = $number
    $promise.evidence = $event.evidence
    $promise.overdue = $null -ne $promise.due -and $Chapter -gt $promise.due
}
$open = @($pending.Values | Sort-Object @{Expression={ if ($null -eq $_.due) { [int]::MaxValue } else { $_.due } }}, since, id)
$recent = @($ledger.beats | Where-Object { [int]$_.chapter -gt 0 -and [int]$_.chapter -lt $Chapter } |
    Sort-Object { [int]$_.chapter } | Select-Object -Last 10 -Property chapter,turn,emotion,nextMove)
$preferences = @($ledger.preferences | Where-Object {
    $_.status -eq 'approved' -and $_.scope -in @('book',$Profile) -and
    ([string]$_.confirmation).Trim() -and ([string]$_.rule).Trim()
} | ForEach-Object { $_.rule } | Select-Object -Unique)

# A private observation and its later disclosure are different events.
# Return only past evidence. Never infer who knows by scanning future chapters.
$undelivered = @{}
if ($null -ne $ledger.messages -and $ledger.messages -isnot [array]) { throw '阅读记录 messages 必须为数组' }
foreach ($msg in ($ledger.messages | Where-Object { $null -ne $_ -and [int]$_.chapter -lt $Chapter } | Sort-Object { [int]$_.chapter } -Stable)) {
    $id = [string]$msg.id
    if (-not $id.Trim() -or [int]$msg.chapter -lt 1 -or -not ([string]$msg.evidence).Trim()) { throw "无效传信记录：$id" }
    if ($msg.state -eq 'seen') {
        if ($undelivered.ContainsKey($id) -or -not ([string]$msg.holder).Trim() -or -not ([string]$msg.recipient).Trim()) {
            throw "见闻重复或缺少传信双方：$id"
        }
        $undelivered[$id] = [pscustomobject]@{
            id=$id; holder=$msg.holder; recipient=$msg.recipient
            since=[int]$msg.chapter; evidence=$msg.evidence; delay=$null
        }
    }
    elseif ($msg.state -in @('delayed','told','closed') -and $undelivered.ContainsKey($id)) {
        if ($msg.state -eq 'delayed') { $undelivered[$id].delay = $msg.evidence }
        else { $undelivered.Remove($id) }
    }
    else { throw "传信缺少前置见闻或状态无效：$id" }
}
$messages = @($undelivered.Values | Sort-Object since,id)
$budget = $budgets[$Mode]
$brief = [pscustomobject]@{
    projectCode = $project.ProjectCode
    chapter = $Chapter
    mode = $Mode
    profile = $Profile
    routes = $budget.routes
    drafts = $budget.drafts
    approach = $budget.focus
    lens = $lenses[$Profile]
    revision = switch ($Profile) {
        'progression' { '找一次改变输赢的判断。对手当时能看见什么？他损失最小的另一种选择为何不划算？' }
        'mystery' { '从知情者站的位置重走一遍。线索还可能指向哪里？人物有理由这样问吗？' }
        'relationship' { '遮住第二个人的心理说明。只凭下一句话或动作，读者能猜到他愿意让到哪一步吗？' }
        default { '在第一处想跳读的位置停下。此刻在等什么？删去中间一段会丢掉哪项判断或乐趣？' }
    }
    open = @($open | Select-Object -First 6)
    remaining = [Math]::Max(0, $open.Count - 6)
    messages = @($messages | Select-Object -First 6)
    remainingMessages = [Math]::Max(0, $messages.Count - 6)
    recent = $recent
    preferences = $preferences
}
if ($Json) { $brief | ConvertTo-Json -Depth 8 } else { $brief }
