# 六技能协同契约

本协议统一 `novel-bible`、`novel-chapter-pipeline`、`novel-generator`、`novel-review-optimizer`、`novel-style-transfer` 与 `novel-final-review` 的工件所有权、状态和返工路由。

## 1. 入口与编排

- 规划、改设定、改细纲或建立迁移时，以 `novel-bible` 为入口。
- 完整写章、续写、重写、批量生产、恢复中断或发布时，以 `novel-chapter-pipeline` 为唯一编排者。
- 只请求草稿、剧情审核、文风迁移或终审时，可直接调用对应阶段技能；只完成该阶段并给出下一步，不越权发布。
- 流水线模式下，各阶段只更新自己拥有的正文版本、`Read Index`、Handoff 和状态行；Pipeline 负责跨阶段状态、绑定、learnings 与发布。

## 2. 项目发现与权威顺序

按以下顺序确定 manifest：用户显式路径 → 当前 Context 已绑定路径 → 从目标文件向上找到的唯一 `*-project.json`。找不到时只在单阶段、低保证模式下继续；找到多个时停止并要求用户指定。

统一权威顺序：

```text
用户当前决定
→ hard Canon
→ 哈希绑定的已发布事实
→ 当前章节契约
→ 项目模块与滚动细纲
→ learnings 检索投影
→ 候选稿
```

Canon 与已发布事实冲突时，不得由正文阶段自行裁决；转 `novel-bible` 建立 migration。

## 3. 工件所有权

| 技能 | 可以写入 | 不得写入 |
|---|---|---|
| `novel-bible` | 十二模块、Canon、契约、迁移、依赖图 | 章节正文、阶段通过状态、发布稿 |
| `novel-generator` | 候选正文、Generator Handoff | Canon、契约、Fact Lock、learnings、发布稿 |
| `novel-review-optimizer` | 审核结论、局部结构修复、Review Handoff、Fact Lock | 外部文风迁移、learnings、发布稿 |
| `novel-style-transfer` | 表达定稿、Style Handoff | 故事事实、Canon、契约、learnings、发布稿 |
| `novel-final-review` | 明确文字修复、Final Review Handoff | 结构重写、完整文风迁移、learnings、发布稿 |
| `novel-chapter-pipeline` | Context、绑定、门禁结果、Learnings Diff、发布稿 | 代替阶段技能重写正文或静默修改上游事实 |

模式与评选见 [阅读体验与选择](quality-modes.md)。Master 的三份候选和初读记录不参与正式状态机。Pipeline 负责隔离与选择，Generator 只落一份选中正文，Review 在绑定后核实事实。正式采用才按授权更新阅读记录；偏好不得自动转正。

## 4. 唯一状态词

| 阶段 | 允许状态 |
|---|---|
| `generator` | `pending / done / rework / blocked` |
| `review-optimizer` | `pending / passed / rework / blocked` |
| `style-transfer` | `skipped / pending / done / rework / blocked` |
| `final-review` | `pending / passed / rework / blocked` |
| `final-gate` | `pending / passed / failed` |
| `learnings-sync` | `pending / passed / blocked` |
| `Publication` | `pending / published / blocked` |

“候选稿”“表达定稿”是正文版本标签，不是 Context 状态词。无参考文本时把 `style-transfer` 标为 `skipped`，只执行一次 `final-review`。

## 5. 最小 Handoff

- **Generator**：实际读取、核心事件、人物选择与代价、章末状态、待审疑点。
- **Review**：结论、阻塞问题、证据、最小修法、Fact Lock、返工路由。
- **Style**：场景分类、样本位置、采用/禁借机制、Fact Lock 核对、严格路径是否触发。
- **Final Review**：修改摘要、未解决项、Fact Lock 核对、脚本硬问题数量。

Handoff 只放 Context 或独立审核结果，不得进入章节正文。

## 6. 失效规则

- Canon 或章节契约变化：刷新绑定，并让 `generator` 及其下游重新确认。
- 正文事实或事件变化：`review-optimizer` 及其下游失效。
- 仅表达变化且 Fact Lock 不变：可保留旧评语作为证据。重新绑定后仍要针对新版确认所有失效阶段，包括脚本重置的 Review；不得照抄旧通过状态。
- Final Review 若意外改变 Fact Lock：撤销该改动并退回 Review；不得把它当作终审通过。
- 任一正文、Canon 或 Contract 哈希漂移：Publication 立即 `blocked`，按 manifest 的必需阶段重新审核。
- Learnings 条目无法追溯到绑定定稿：`learnings-sync=blocked`，不得发布。

使用 `sync-context-binding.ps1` 刷新绑定时，漂移只能使状态失效，不能自动授予任何 `passed`。

## 7. 返工路由

吸引力修订按问题所在层返工：缺竞争、选择或收益由Bible重排事件；已有事件被重复动作/核验淹没由Generator修场景；情绪声量与叙述距离由Style处理；Final只修明确文字问题。编辑审读可判断改动是否落实，不能据此填造留存、商业收益或真人共鸣。阶段可以由同一作者按不同技能串行执行，报告中须标明自审。

| 问题所有者 | 返回技能 |
|---|---|
| 世界规则、Canon、契约、章节功能或伏笔时机 | `novel-bible` |
| 场景目标、阻力、选择、代价、因果或章末局面 | `novel-generator` |
| 连续性、结构证据、Fact Lock 或局部结构修复 | `novel-review-optimizer` |
| 参考样本迁移、叙述距离、段落承载或持续文风漂移 | `novel-style-transfer` |
| 错字、病句、标点、称谓和明确语体问题 | `novel-final-review` |
| 绑定、状态、门禁、同步或发布 | `novel-chapter-pipeline` |

下游只报告并路由上游问题，不替上游修改其权威工件。
