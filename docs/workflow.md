# 从一个场景到一份可核对的发布稿

本页讲文件与审批。开工前先看 [2.0 创作与选稿](v2.md)，多版本必须先选出唯一工作稿，再进入本文的绑定流程。

下列命令从**新建的示例工作区**执行，假定已运行 [README](../README.md) 的 `-Example` 命令。若直接从仓库根目录查看脚本，则将 `./.agents/skills` 换成 `./skills`。只在自己信任的项目上运行脚本，先审查 manifest 指向的读写目录、规则和引用文件。

## 1. 找到正确的文件

| 资料 | 示例路径 | 作用 |
|---|---|---|
| Manifest | [harbor-project.json](../examples/harbor/harbor-project.json) | 选择书、路径、字数、阶段、时间预算与规划窗口 |
| Canon | [control/canon.json](../examples/harbor/control/canon.json) | 作者确定的硬事实，如渡口放船的规矩 |
| Contract | [control/contracts/CH-0001.json](../examples/harbor/control/contracts/CH-0001.json) | 第 1 章要发生什么、谁做选择、哪些内容先不揭示 |
| Context | `workflow/第1章_context.md` | 当前章读过什么、事实锁、审核状态与版本哈希 |
| Learnings | `learnings/` | 已发布事实的可追溯索引；不能覆盖 Canon 或正文 |
| 正文与发布稿 | `drafts/`、`published/` | 前者可修改，后者是审核后逐字节复制的章节 |

自动查找从目标文件向上寻找 `*-project.json`。同目录有多份时必须显式指定。manifest 中的相对路径以该文件所在目录为基准；命令行相对路径以当前工作目录为基准。六个技能共享脚本，部署时不要拆散或改名。

```powershell
$skills = './.agents/skills'
$bible = "$skills/novel-bible/scripts"
$pipeline = "$skills/novel-chapter-pipeline/scripts"
$manifest = './harbor-project.json'
$chapter = './drafts/第1章_第二声钟.md'
$context = './workflow/第1章_context.md'

pwsh "$bible/validate-project.ps1" -ManifestPath $manifest
pwsh "$bible/build-dependency-map.ps1" -ManifestPath $manifest -Check
```

修改 Canon 或契约后，确认变动合理再去掉 `-Check` 重建依赖图。依赖图是派生文件，不要手填哈希。硬设定和已经发布的事实冲突时停下，先记录变更范围与迁移方案。

## 2. 起草与绑定

正文文件名使用 `第1章_第二声钟.md`，首个非空行用 `# 第一章 第二声钟` 或 `# 第1章 第二声钟`。不要拼入提纲、审核意见或工具日志。文件名、标题、契约的章号与章名必须一致。

有了候选稿，才可建立或刷新记录：

```powershell
pwsh "$pipeline/sync-context-binding.ps1" -ConfigPath $manifest -ChapterPath $chapter -ContextPath $context -CreateIfMissing
```

首次生成的记录不是通过证明。审核时明确主角亲见、推断和仍然未知的事实。若改写了正文，去掉 `-CreateIfMissing` 重新运行，查看 `InvalidatedStages` 并按新版本重审。不要单独刷新哈希并恢复旧状态。

## 3. 审核、校验与同步

先审情节。无参考样本则文风阶段记为 `skipped`，直接做一次终审。再执行：

```powershell
pwsh "$pipeline/run-chapter-gates.ps1" -ConfigPath $manifest -ChapterPath $chapter -Json
```

门禁串联字数、单章内容审计和逐行审计。示例的 100–500 字只是为了快捷演练；新书默认 2800–3200 字。调整项目中的 `quality.minChars` 和 `quality.maxChars`，不要为通过某一章随意降低全书标准。项目禁词配置见 [quality.json](../examples/harbor/control/quality.json)。

Agent 或作者据实写入交接和审核结论。通过门禁后，逐项核对需要同步的新增事实、来源与章末状态。没有实际读者数据时，复盘信号保留 `null`。脚本不会替作者审稿，也不会自动把阶段改成通过。

## 4. 本地导出

**新建示例在此处应被拒绝。** 只有完成了上一步真实审核和事实同步，且作者要求本地导出，才运行以下命令：

```powershell
pwsh "$pipeline/publish-chapter.ps1" -ChapterPath $chapter -ContextPath $context -ConfigPath $manifest -PublishDir ./published -Json
```

- `## Stage Status` 必须唯一，`workflow.requiredPassedStages` 的每一项都要有且仅有一行 `passed`。其他表里的通过记录不算。不要把 `done` 或 `skipped` 阶段列入这一清单。
- 核对正文、Canon、契约的版本绑定。同名旧稿默认不覆盖；确认已有备份并获作者授权后才加 `-ReplaceExisting`。脚本的事务备份不是长期版本库。
- 导出不改规划进度。核对输出和记录后，由作者或 Agent 按项目实际进度维护 `planning.draftedThrough`，再扩展下一批细纲、契约和复盘窗口。此处的“发布”不涉及外部平台。

## 5. 开新书与排错

空白项目初始详细窗口为 0，只做结构校验。第一章先补硬设定、标题、文风、细纲及 `scene_ready` 契约；将 `detailedHorizon` 调到 1，按 [reader-loop.json](../examples/harbor/control/reader-loop.json) 增加覆盖第一章的复盘批次。项目码、Canon 版本、篇 ID、时间预算要相互匹配。单时间线可用 1:1，`jDays` 为篇内日数上限。之后按需逐步扩展，不用一次编完所有章名。

| 情况 | 下一步 |
|---|---|
| `0` | 指定检查通过。使用 `-SchemaOnly` 时只保证结构检查通过，另看 `ReadyForWriting`。 |
| `1` | 检查字数、内容、绑定、阶段或文件冲突。项目严格校验有警告时也可能返回 1。 |
| `2` | 检查路径、JSON、脚本部署和配置。可对校验、绑定、门禁、发布命令加 `-Json` 读取详情。 |
| 绑定变化 | 比对文件内容与换行符，重新绑定并重审。保留正式稿，别用新计划覆盖历史事实。 |
| 上次导出中断 | 先备份现场，核对正文与 Context。保留 `.publish-*`、`.context-*` 文件供恢复，不要直接清理。 |

日常写作使用仓库外的独立工作区。Context 和诊断输出可能含本机绝对路径。分享技能时不要附带工作区、阅读样本、真实读者数据或全局配置。
