---
name: novel-chapter-pipeline
description: 编排中文小说的完整写章、续写、重写、批量创作、中断恢复和本地导出。依项目配置串联候选稿、剧情审核、可选文风修订、终审、门禁与事实同步。只需一个阶段时使用对应技能。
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

## 2. 默认快速路径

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

Generator 写完整场景。首次落稿后，按 manifest 的 `paths.body` 与 `paths.workflow` 绑定正文和 Context：

```powershell
pwsh <本技能目录>/scripts/sync-context-binding.ps1 -ChapterPath <工作稿> -ContextPath <本章Context> -ConfigPath <项目manifest> -CreateIfMissing
```

把元数据写入 Context 的 `Generator Handoff`，并设置 `generator=done`；不更新 Fact Lock 或 learnings。后续正文有改动时去掉 `-CreateIfMissing` 重新绑定，检查脚本列出的失效项；审核针对最新字节版本，不能从旧版复制通过标记。

### 剧情审核

Review 检查因果、选择、连续性、力量边界与伏笔。通过后建立 Fact Lock，并设置 `review-optimizer=passed`；目标或因果不成立退回 Generator，设定或细纲错误退回 Bible。

### 表达定稿

- 有参考：Style 按模块⑪的分类场景卡选一个主样本；复合场景最多两个。
- 无参考：标记 `style-transfer=skipped`，直接交 Final。
- 出现两项以上持续漂移，或用户要求严格匹配，才启用试写与完整对比。

Style 完成且 Fact Lock 无漂移时设置 `style-transfer=done`。任何表达阶段都不得改变 Fact Lock。

### 最终终审

Final 只修明确文字问题；Fact Lock 无漂移且硬问题清零后设置 `final-review=passed`。发现结构问题退回 Review，持续文风问题退回 Style。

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
