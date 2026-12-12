# 怎么知道读者更愿意看哪一版？

[四稿练习](read.html)仅供试读：一份旧版示例，三份基于同一章契约、看过原稿之后的定向练习。三份新稿各有取舍，不能以三选一去比一次旧生成，再把结果当作实验胜率。[成长题材练习](progression/第1章_借一只耳朵.md)示范一次兑现：师兄从催封窑变成等学徒点头。它同样不是盲测数据。

读完再看 [四稿编辑自审与题材切换](editor-notes.md)。先留下自己的意见，避免评语影响第一印象。

## 为一章准备匿名包

从仓库根目录打开 PowerShell 7。下面的三份候选已经包含在仓库：

```powershell
$blind = './skills/novel-chapter-pipeline/scripts/new-blind-read.ps1'
$drafts = @(
  './benchmarks/harbor/one/第1章_第二声钟.md',
  './benchmarks/harbor/two/第1章_第二声钟.md',
  './benchmarks/harbor/three/第1章_第二声钟.md'
)
& $blind -Drafts $drafts -Destination ./blind-read/round-01
```

- 先亲自检查正文是否有来源提示。工具接受 2 或 3 份完整稿，去掉第一个 H1，拒绝仅标题或空白不同的重复稿，随机重排。目标目录必须全新。
- 只向评读者展示 `reader/`。不展示上层 `key.json`，不提前解释创作意图。不要擅自发送私稿。按阅读顺序单独记录第一次停顿、最想保留的句子、读完还想知道什么。不要引导读者数形容词。
- 在 `reader/vote.json` 保留 `bundle`，填 `reader` 为 `human`（真人独立评读）、`model`（独立模型意见）或 `self`（自审）。`choice` 为 A、B、三稿时也可 C，或者 `tie`、`neither`。`evidence` 填选稿的具体正文依据，其他字段按实际感受填，不要代编。作者认得自己写的版本时请用 self。
- 冻结原始选择后再看 key，`sourceIndex` 对应输入顺序，从 1 开始。检查硬伤再选可用底稿，票数不覆盖已批准的设定。key 仅隔离身份，不是加密或防作弊系统。

## 正式新旧对比

[十二道固定题](cases.json)覆盖开篇、人物、成长、关系、对手、反转、失败、喜剧、过渡、高潮、声口以及跨十章连读。每题一票，不按字数或章数加权。

1. 预先确定模型和版本、上下文、篇幅、模式、抽样次数、修订次数及评读者安排。每题分两个互不可见的新会话，分别加载原版和升级版，同题同素材，均不看示例成稿。记录生成成本。Pro 与 Master 分两轮，单稿对单稿，不混报。额外算力带来的收益和同等预算的收益分开。
2. 逐题制作两份正文；第十二题两组分别将十章按顺序拼成一份，统一标题规则，不能只挑最好一章。为每题建立全新子目录。示例中的 old.md 和 v2.md 是**另行生成**的同题稿，不是仓库样例。
3. 固定第一个输入为旧稿，第二个为新稿。每个匿名包由一位未见版本的真人评读，完成票后再揭名。若多人各判一遍，按不同 study 根目录分开，不合并为独立题目。揭名后不改原始票。
4. 对两版各自记录：定位出的硬事实错误、视角越界、重复解释的证据，以及修到可用花了几分钟。十章组另记首次想停的章号、哪些追读承诺兑现或遗失。没有证据请留空，不以脚本预警当作文笔缺陷。

```powershell
$case = '01-bell'
& $blind -Drafts @('./old.md','./v2.md') -CaseId $case -Destination "./study/$case"
pwsh ./tools/measure-study.ps1 -Directory ./study -Json
```

统计器按案例 ID 核对选票和匿名稿的 SHA-256，拒绝版本漂移、未知选项或编号不一致。仅统计声明为真人并给出选择与文字证据的票；不核实投票人的身份和生成参数。平局与两版都弃计入分母，空票、自审、模型意见不计。零票时 `winRate` 为空，只有收齐 12 份有效真人票且至少 9 胜，偏好目标 `targetMet` 才成立。这不是显著性结论，更不是文学质量的倍数。连续性、改稿成本和十章体验单独报告。

`tools/test-v2.ps1` 中的合成票只测试代码。独立创作及模型评读另见[本次实测](study-2.0.md)。真人评测尚未进行。

## 单列模型的双序评读

先把题目数组保存为独立目录下的 `cases.json`。每个题号只用字母、数字、下划线和短横线，不得重复。将前文的二稿匿名包建在同目录 `pairs/<题号>`，保持第一个输入为基线。待全部作者自校完毕再冻结原始文件。以下操作在评读前只运行一次。

```powershell
pwsh ./tools/measure-model-study.ps1 -Directory ./model-study -PrepareReverse
```

它把 A、B 对调后复制到 `reverse/<题号>/reader/`，已有稿件不会被覆盖。给两名互不可见的模型评读者各看一个顺序的正文，只展示对应的 `reader` 下两份 Markdown。两人均先读 A 后读 B，锁定读感后核对题面硬约束。不要给他们展示映射或另一方的评语。作者自审和真人票不用此工具。

分别将结果写入同一研究目录下的 `reviews/批次名-pairs.json` 与 `reviews/批次名-reverse.json`。每文件为 JSON 数组，每个对象至少有字符串 `id`、`choice` 和 `evidence`。选择为 `A`、`B`、`tie` 或 `neither`。另建议保留 `firstPause`、`weakA`、`weakB`、`fix`、`violationsA`、`violationsB`。多章合在一组，记录首次想停的章号。每个顺序每题只收一次。结束后运行

```powershell
pwsh ./tools/measure-model-study.ps1 -Directory ./model-study -Json
```

工具核对两套稿的 SHA-256 后还原来源。同题两个顺序均选同一来源时只计一胜。两人都平局、都弃稿分别记为 `tie` 和 `neither`，任何不一致记 `split`，缺票记 `pending`。它不能验证评读者身份，不能从偏好推出质量倍数。归档时保留题面、两套匿名稿、映射、原始票和生成版本，避免在不同轮次间复用题号目录。
