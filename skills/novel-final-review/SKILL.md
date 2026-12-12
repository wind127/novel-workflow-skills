---
name: novel-final-review
description: 对已通过结构审核的中文小说章节做发布前文字终审。修正错字、病句、标点、称谓、重复和明确的语体偏差，保持事实锁与既有声口，不重做剧情或文风。
---

# Novel Final Review

只修读者会实际遇到、能明确说明原因的文字问题。先读 `references/final-review-checklist.md`；只有用户要求严格终审或问题复杂时再读 `references/style-rules.md`。

保留已经审核成立的情绪与人物脾气，不把感叹、得意、直接心理、正常背景交代或长短段差异本身当作错误。删除重复说明须确认没有删掉人物立场、读者期待或胜利后的反应。

始终从本 `SKILL.md` 所在目录解析 `references/` 和 `scripts/`；不要假定当前项目根目录另有一份 `./skills`。

## 1. 输入门槛

流水线模式要求 `review-optimizer=passed`；有参考路径时还要求 `style-transfer=done`，无参考路径时要求 `style-transfer=skipped`。读取 manifest、待审正文、模块⑪必要规则和 Fact Lock。专名或称谓有疑问时再定向查 Canon/人物模块。

单独终审缺少 Fact Lock 时可以检查文字，但必须说明无法保证故事事实完全不变，不得标记流水线 `passed`。不要加载完整宝典或整份参考文本。

## 2. 默认短终审

检查：

- 错字、漏字、病句、标点和引号；
- 人名、地名、称谓、物品名；
- POV、时态和双世界语体；
- 重复解释与缺少连接的转场；
- 正文中的审核说明、事实锁或其他生产元数据。

有参考文本且 Style Transfer 已完成时，不再整章重写，只修上述明确问题。

Pro / Master 复读被改动的关键段和前后文，对照初读中最值得保留的一处：人物独有的称呼、读者自行发现答案的停顿、胜利后的正常得意或故意没说完的话有没有被修平？能指出具体损失就退回对应修订人。一次只提有证据的改动，不用统一句长、删除所有语气词或强添悬念来证明终审做过事。

每次修改后核对 Fact Lock。不得改变事件、选择、关系、伤势、物品、能力代价、伏笔或章末局面。

## 3. 确定性检查

```powershell
pwsh <本技能目录>/scripts/line-audit.ps1 `
  -ChapterPath <章节> `
  -ConfigPath <项目manifest>
```

脚本硬问题必须处理；统计预警需要人工判断。

## 4. 输出与路由

- 把 `Final Review Handoff` 写入 Context；单独调用时在正文外返回。
- 至少记录：修改摘要、未解决项、Fact Lock 核对和脚本硬问题数量。
- 没有未解决硬问题且 Fact Lock 无漂移时设置 `final-review=passed`。
- 发现结构问题时设置 `rework` 并退回 Review；持续文风偏差退回 Style；Canon 或契约冲突交 Bible。

不重复结构审核或完整文风迁移，不更新 learnings，不发布。
