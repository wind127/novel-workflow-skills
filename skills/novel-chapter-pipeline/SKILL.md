---
name: novel-chapter-pipeline
description: 编排中文长篇小说写章、续写、批量、恢复和本地导出。支持 Fast、Pro、Master 三档，按题材跟踪跨章期待、组织候选盲选、正式审核、门禁和版本绑定。
---

# Novel Chapter Pipeline

只负责编排、返工路由、门禁和发布。阶段技能负责正文。

端到端任务先读取 `references/collaboration-contract.md`，再按需读取 `references/workflow-artifacts.md`。每章只维护一个 `第N章_context.md`，记录绑定、事实锁、阶段结论和发布状态；不要粘贴长原文或完整脚本日志。

始终从本 `SKILL.md` 所在目录解析 `references/` 和 `scripts/`；不要假定当前项目根目录另有一份 `./skills`。

## 1. 开工检查

1. 按“用户显式路径 → Context 绑定 → 从目标文件向上发现唯一 manifest”确定项目。
2. 核对 Chapter ID、章号、标题、Canon 版本、契约和正文路径。
3. 有工作稿时先核对 Context；新章节先由 Generator 写出候选稿，再首次创建 Context。没有正文文件时不要创建空稿骗过校验。
4. Canon 与已发布事实冲突时停止正文流程，转 `novel-bible` 建立 migration。

## 2. 先选本章的写法

写章前读 [模式、匿名评选与阅读记录](references/quality-modes.md)。有 manifest 时从本技能目录运行 `pwsh ./scripts/get-writing-brief.ps1 -ConfigPath <manifest> -Chapter <数字章号> -Json`，本次指定可加 `-Mode` 或 `-Profile`。任务单只提供材料，禁止把预估余味或作者偏好当作已发生事实。拿到最近记录后回查命中的正文，确定本章接住哪个期待、哪个人先行动、哪个瞬间值得多给篇幅。

- Fast：直写一版。Pro（默认）：关键片段两种演法，选一写全。Master：同契约三版全文，调用 `scripts/new-blind-read.ps1`，先匿名初读，再核对事实并选出唯一底稿。只在预算允许且作者指定时执行三版。
- 写作前只在规划还未定时才比较不同情节；已交付的场景契约不因模式变化失效。流水线明确传递实际档位、读者期待和题材问题，不把淘汰稿、审美候选或整本历史塞进生成上下文。
- 单阶段任务走对应技能，不为做全流程而擅自扩写。缺少独立读者时明确标为自审，不能称盲评胜出。

检查任务单的 `messages` 时，分清谁看见、谁还没听说。若两人已经有过自然接触，复核暂未传话的依据。每次连续读完一批，试着提前一章交出最迟的那条消息。若故事因此更有张力，优先修改消息到达的时机。不能挪动的情节先退回规划，不暗改已确认事实。题材复查问题见 `revision`，只在与本章有关时使用。

### 正式路径

```text
novel-generator
→ novel-review-optimizer + Fact Lock
→ [有参考文本时] novel-style-transfer
→ novel-final-review
→ 最终门禁
→ Learnings Diff 与增量同步
→ 发布
```

无参考文本时把 `style-transfer=skipped`，只执行一次 Final Review。有参考文本时，Style Transfer 承担表达定稿，Final Review 只核对错字、称谓、标点和明确语体问题。用户明确要求严格终审、旧章重写或质量回归时，才升级对应阶段。

## 3. 最小上下文

从 manifest 定向读取：

- 目标章契约或详细窗口内的细纲、前后承接；
- 上章采用稿结尾；
- 模块⑪的必要文风规则；
- 本章命中的 Canon、人物、地点、能力、物品与伏笔；
- 已发布事实及 learnings 检索结果。

不默认读取十二模块全文、全部历史正文、完整参考文本或旧审核报告。

权威顺序服从 manifest。Canon 与已发布事实冲突时建立 migration，停止相关下游步骤。

## 4. 阶段路由

### 候选稿

Generator 写完整场景。没有外部样本也要在 Pro / Master 的候选稿中按项目声口复读关键段。Master 的未选稿在 workflow 下隔离，通过初读也不等于正式剧情审核。只将选中稿交回 Generator 写入工作稿，不覆盖未获准替换的版本。首次落稿后，按 manifest 的 `paths.body` 与 `paths.workflow` 绑定正文和 Context：

```powershell
pwsh <本技能目录>/scripts/sync-context-binding.ps1 -ChapterPath <工作稿> -ContextPath <本章Context> -ConfigPath <项目manifest> -CreateIfMissing
```

把元数据写入 Context 的 `Generator Handoff`，并设置 `generator=done`；不更新 Fact Lock 或 learnings。后续正文有改动时去掉 `-CreateIfMissing` 重新绑定，检查脚本列出的失效项；审核针对最新字节版本，不能从旧版复制通过标记。

### 剧情审核

先记录正文自己传达的体验，再对照契约。Review 检查因果、选择、连续性、力量边界与伏笔。通过后建立 Fact Lock，并设置 `review-optimizer=passed`；目标或因果不成立退回 Generator，设定或细纲错误退回 Bible。

### 表达定稿

- 有参考：Style 按模块⑪的分类场景卡选一个主样本；复合场景最多两个。
- 无参考：标记 `style-transfer=skipped`，直接交 Final。
- 出现两项以上持续漂移，或用户要求严格匹配，才启用试写与完整对比。

Style 完成且 Fact Lock 无漂移时设置 `style-transfer=done`。任何表达阶段都不得改变 Fact Lock。

### 最终终审

Final 只修明确文字问题；Fact Lock 无漂移且硬问题清零后设置 `final-review=passed`。发现结构问题退回 Review，持续文风问题退回 Style。

Style 或 Final 改了正文后必须重新绑定；实际被重置的阶段均须在最新稿复核。仅文字变化可对照差异和上下文确认原事实锁，不重复整章改写。结构有变则重新审剧情。不得跳过脚本失效项或为追求发表自动复原状态。

### 最终门禁

```powershell
pwsh <本技能目录>/scripts/run-chapter-gates.ps1 `
  -ChapterPath <章节> `
  -ConfigPath <项目manifest>
```

硬问题必须清零；统计预警由人工判断。

## 5. 同步与发布

用户只要草稿或审核时，到请求的阶段就停止。门禁通过后先写 Learnings Diff，再只同步绑定定稿中已经发生的事实。计划、猜测与审核意见不得进入 learnings。

发布前核对 Chapter ID、正文/Canon/Contract 哈希与 manifest 要求的阶段状态：

```powershell
pwsh <本技能目录>/scripts/publish-chapter.ps1 `
  -ChapterPath <章节> `
  -PublishDir <paths.publish对应目录> `
  -ContextPath <context> `
  -ConfigPath <项目manifest>
```

发布仅指在本地导出，只保留 H1 章名与正文。确认用户要求导出；已有同名文件时默认停止，确认已备份且用户明确授权覆盖后才能加 `-ReplaceExisting`。不推送到平台或远端。正式批准只认唯一的 `## Stage Status` 下每个必需阶段唯一一行 `passed`，其他区块的文字记录不计。

## 6. 返工与失效

- 每章最多一次完整结构返工、一次完整风格迁移。
- 预选多稿不是结构返工。每次修改只解决能定位的问题；收益不明就保留原稿。达到上限时报告遗留问题，不自动循环。
- 后续只修已确认的局部问题。
- 下游不替上游改事实。
- Canon、契约、正文或 Fact Lock 变化时，严格按协同契约使受影响阶段失效，不沿用旧 `passed`。
- 批量任务按章串行；下一章只承接上一章已通过且绑定无漂移的状态。

## 7. 完成条件

- 剧情阻塞问题清零，Fact Lock 稳定。
- 用户要求质量回归或吸引力修订时，审读实际集成的章节并记录编辑结论与证据；不以规划、门禁或阶段标签代替。声明由谁审读，不把自审说成独立审读或真人验证。
- 表达定稿未改变事实。
- 硬门禁通过，learnings 只增量同步已发生事实。
- 绑定无漂移，发布稿已输出或用户明确不发布。
- 正式采用后按授权把兑现、仍待回收的期待及情绪变化写入本书阅读记录。未采用的试写只记在对应工作记录；不得自动扩展或批准个人审美偏好。
