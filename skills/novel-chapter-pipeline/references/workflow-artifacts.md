# 流水线交接工件

用于单章、批量、中断恢复和发布。先按 `collaboration-contract.md` 确定入口、权威顺序和工件所有权，再确定项目 manifest 的 `ConfigPath`，并按其 `paths.workflow` 建立或更新 `第N章_context.md`。正文和发布稿只放 H1 章名与正文；脚本路径从本技能目录解析。

## 目录

1. [路径契约](#1-路径契约)
2. [精简 Context 模板](#2-精简-context-模板)
3. [写入规则](#3-写入规则)
4. [Learnings 与发布门禁](#4-learnings-与发布门禁)

## 1. 路径契约

| 工件 | 路径 |
|---|---|
| 正文工作稿 | `<paths.body>/第N章_章名.md` |
| 流水线状态 | `<paths.workflow>/第N章_context.md` |
| 场景契约 | `<paths.contracts>/<Chapter ID>.json` |
| 发布稿 | `<paths.publish>/第N章_章名.md`，须与 manifest 中的目标目录一致 |

`第N章_章名.md` 是脚本扫描契约。标题表无章名时回到 manifest `paths.titleTable` 或询问用户，不用“待定”发布。

## 2. 精简 context 模板

每章维护一个 context；写结论和行号，不粘贴长段原文或完整脚本输出：

```markdown
# 第N章 Workflow Context

## Control Binding
- 章节号：N
- Chapter ID：CH-NNNN
- 正文 SHA-256：<64位十六进制>
- Canon 版本：<canonVersion>
- Canon SHA-256：<64位十六进制>
- Contract SHA-256：<64位十六进制>

## Chapter Scope
- 项目码：
- 项目 manifest：
- 正文文件：
- 发布目标：
- 章节号与章名：
- 所在篇：
- 上章承接 / 下章约束：

## Reading Experience
- 模式 / 题材 / 本章想让读者等什么：
- 人物各自的打算 / 改变局面的行动：
- 候选差异与取舍 / 评读身份：
- 初读停顿、误解或惊喜的位置：
- 兑现或推进的证据 / 尚未揭晓：
- 章末余味 / 下一步受谁影响：
- 保留的好句或反应 / 仍待作者决定：

## Read Index
| 阶段 | 文件 | 小节/行号 | 用途 |
|---|---|---|---|

## Fact Lock
- 已发生事实：
- 计划事实：
- 待确认事实：
- 结构通过后不可变事实：

## Stage Status
| 阶段 | 状态 | 阻塞问题 | 返工路由 |
|---|---|---|---|
| generator | pending/done/rework/blocked |  |  |
| review-optimizer | pending/passed/rework/blocked |  |  |
| style-transfer | skipped/pending/done/rework/blocked |  |  |
| final-review | pending/passed/rework/blocked |  |  |
| final-gate | pending/passed/failed |  |  |
| learnings-sync | pending/passed/blocked |  |  |

## Stage Handoffs
### Generator
- 状态：
- 实际读取：
- 核心事件 / 选择 / 代价：
- 章末状态：
- 待审疑点：

### Review
- 结论 / 阻塞问题：
- 证据与最小修法：
- Fact Lock：
- 返工路由：

### Style
- 场景分类 / 样本：
- 采用 / 禁借机制：
- Fact Lock 核对：
- 严格路径：

### Final Review
- 修改摘要：
- 未解决项：
- Fact Lock 核对：
- 脚本硬问题：

## Script Gate Results
| 命令 | 结果 | 摘要 | 处理 |
|---|---|---|---|

## Learnings Diff
- Source：
- CHARACTERS.md：
- LOCATIONS.md：
- PLOT_POINTS.md：
- STORY_BIBLE.md：
- ERRORS.md：
- Sync Verification：

## Publication
- 发布文件：
- 发布状态：pending/published/blocked
- 阻塞原因：
```

`Control Binding` 六个字段必须各出现一次。`Chapter ID` 是章节稳定身份；章名或细纲修订时可递增契约 `revision` 并更新标题、场景或来源，但不得换掉同一章的 `chapterId`。契约或 Canon 一经修订，相应 SHA-256 即视为漂移。

发布脚本读取 manifest `workflow.requiredPassedStages`，要求其中每个阶段在 `Stage Status` 唯一标记为 `passed`，并要求 `Publication` 的三行中文键完整。

## 3. 写入规则

- 每个阶段只更新本阶段对应的 `Stage Handoffs`、`Read Index` 和 `Stage Status`。
- `review-optimizer` 通过后填充“结构通过后不可变事实”；后续阶段只能核对和保持，不得改写。
- `Control Binding` 中章号与 Chapter ID 必须匹配正文和场景契约；Canon 版本必须匹配 Canon registry 及契约声明。最终门禁后按最终正文重算正文哈希；Canon 或契约变化时重新核对受影响阶段后再绑定新哈希。
- “候选稿”和“表达定稿”只作为正文版本标签；Context 必须使用协同契约规定的唯一状态词。
- 结构返工或文风返工时，在 `Stage Status` 标出返工路由，不让下游代替上游解决。
- 批量章节必须串行更新 context；第 N+1 章只读取第 N 章 manifest `workflow.requiredPassedStages` 已全部通过且绑定无漂移的状态。

## 4. Learnings 与发布门禁

最终正文通过终审和脚本门禁后，先写 `Learnings Diff`，再把绑定定稿的事实增量投影到 manifest `paths.learnings`。Learnings 是发布事实的检索缓存，不是 Canon 或正文的替代真源，不得用来裁决两者冲突。同步后复检：

1. `Fact Lock` 中的已发生事实可追溯到绑定正文；对应 learnings 只保存检索投影。
2. `计划事实` 和 `待确认事实` 没被写成已发生事实。
3. 重写旧章时，标出受影响的后续章节事实；只修订失效条目，不清空台账。
4. `ERRORS.md` 只记录已确认错误、修复方式和复检状态；若要升级为硬门禁，必须同步到对应 SKILL、审核矩阵或脚本。

未通过复检时，`learnings-sync=blocked`，不得发布。

发布不是新的润色阶段。确认六项绑定均未漂移，且 manifest `workflow.requiredPassedStages` 全部通过后，使用：

```powershell
pwsh <本技能目录>/scripts/publish-chapter.ps1 `
  -ChapterPath <章节文件> `
  -PublishDir <paths.publish对应目录> `
  -ContextPath <context文件> `
  -ConfigPath <项目manifest>
```

发布前必须核对章号、Chapter ID、正文哈希、Canon 版本、Canon 哈希与 Contract 哈希；任一漂移或必需阶段未通过都视为发布阻塞。任何生产元数据、审核报告、样本记录或事实锁进入发布稿，或定稿章节没有按原哈希输出到指定目录，都视为发布失败。
