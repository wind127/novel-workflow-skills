# Novel Workflow Skills 2.0 · 中文长篇小说创作工具箱

**再敲一声钟，末班船就开。多等一个人，阿荻得赔掉今晚的工钱。**

[English](README.md) · [一键部署](#部署自己的写作工作区) · [从空白新书开始](#从空白新书开始) · [已有小说如何升级](docs/v2.md) · [六个技能的分工](#哪个技能负责什么)

写连载时，哪一句能让人往下读？改到第三稿，主角会不会提前知道谜底？六个 Agent Skills 帮长篇作者试写关键场面、对照前文审稿，记住人物知道什么、读者还不能知道什么。

[![《第二声钟》四稿首句对读。A 写敲钟，B 听脚步，C 有人朝岸上招手，D 船上的人挪出位置。](docs/images/first-lines.svg)](benchmarks/read.html)

**挑一句，接着读**　[A 稿](examples/harbor/drafts/第1章_第二声钟.md) · [B 稿](benchmarks/harbor/three/第1章_第二声钟.md) · [C 稿](benchmarks/harbor/one/第1章_第二声钟.md) · [D 稿](benchmarks/harbor/two/第1章_第二声钟.md) · [换个故事《借一只耳朵》](benchmarks/progression/第1章_借一只耳朵.md)

## 部署自己的写作工作区

**一键部署 Prompt**　发给能在本机执行命令的 AI 助手。

```text
按 https://github.com/wind127/novel-workflow-skills 的 README.zh-CN.md 建空白新书并验证六个技能，缺配置再问我，给我写作入口。
```

### 从空白新书开始

需要 Git 和 PowerShell 7.2+（`pwsh`）。在本机新目录下执行。以下命令创建的工作区叫 `my-book`，项目码为 `mybook`。已有同名目录就换新路径，不读旧稿，不覆盖已有配置。脚本无需额外密钥，写作时使用已配置的 AI 助手。

```powershell
git clone https://github.com/wind127/novel-workflow-skills.git
cd novel-workflow-skills
pwsh -NoProfile -File ./tools/new-workspace.ps1 -Destination ../my-book -ProjectCode mybook -Mode Pro -Profile general
```

**验收**　确认 `schemaPassed=True`，`my-book/.agents/skills/` 下有六份 `SKILL.md`，`drafts/` 为空。返回工作区和 `mybook-project.json` 的路径。新书还没规划首章，出现 `EMPTY_HORIZON` 和 `readyForWriting=False` 属于正常情况。

用支持 Agent Skills 的客户端打开 `my-book`。若客户端未自动识别，直接指定相应的 `SKILL.md`。把故事构想接在这句后面。

```text
用 $novel-bible 读取 mybook-project.json，根据我的构想建立设定、首章细纲和场景契约，重建依赖图并校验，先不写正文。
```

首章计划确认后再写作。

```text
用 $novel-chapter-pipeline 按 Pro 写第一章，给关键场面试写两种演法，选一种写全。完成终审和检查后停下，等我决定是否导出。
```

项目码以英文字母开头，可含数字、下划线和短横线，最长 40 个字符。书名和正文可以用中文。写悬疑小说时可将 `-Profile general` 改为 `-Profile mystery`，例如“旧物修复师每修好一件东西，就会忘掉一件自己的往事”。

**已有小说**　不要在旧书目录运行初始化命令。先按[旧书升级说明](docs/v2.md)检查同名技能，获得授权后再用 `$novel-bible` 梳理设定，参考[项目配置](examples/harbor/harbor-project.json)建立入口。

### 用示例练习

可选。在工具仓库根目录另建一个练习目录，保留自己的工作区。

```powershell
pwsh -NoProfile -File ./tools/new-workspace.ps1 -Destination ../harbor-demo -Example
```

看到 `readyForWriting=True` 后，打开 `harbor-demo`。

```text
用 $novel-review-optimizer 审核 drafts/第1章_第二声钟.md。
对照 harbor-project.json 与 CH-0001，区分已发生事实、人物推断和不可提前揭示的信息。
只给审稿意见，不改正文，不导出。
```

回看[场景契约](examples/harbor/control/contracts/CH-0001.json)的 `forbiddenReveals`，检查评语有没有把“河心钟声的来源”当成已经揭晓的事实。

也可以下载[四稿试读页](benchmarks/read.html)（点 **Download raw file**），在浏览器中切换版本，先选最想追读的一稿，再展开页尾看写法。四篇来自一份旧稿和三次定向练习，篇幅有别。

## 选档位，别给每章同样的预算

| 模式 | 实际写什么 | 适合 |
|---|---|---|
| Fast | 一份整稿，做首读和事实检查 | 过渡章、已有清楚写法的日常场景 |
| Pro · 默认 | 同一处关键场面试写两种演法，胜出的一版写全章，再检查最弱处 | 常规连载 |
| Master | 三份完整候选，匿名初读，多视角审查，最后只保留一个正式工作稿 | 开篇、转折、卷末高潮 |

新书可用 `-Profile general`（通用）、`progression`（成长、经营、竞技）、`mystery`（悬疑）、`relationship`（关系）。档位不影响审批要求。没有参考样本也做原创声音复读，不要求模仿其他作者。

## 哪个技能负责什么

| 入口 | 用在什么时候 | 交付 |
|---|---|---|
| [novel-bible](skills/novel-bible/SKILL.md) | 开书、改设定、排细纲 | 硬设定、滚动规划、场景契约 |
| [novel-chapter-pipeline](skills/novel-chapter-pipeline/SKILL.md) | 完整写章、续写、恢复、批量或导出 | 阶段记录、版本绑定、本地发布稿 |
| [novel-generator](skills/novel-generator/SKILL.md) | 只想要草稿或重写场景 | 候选正文、交接说明 |
| [novel-review-optimizer](skills/novel-review-optimizer/SKILL.md) | 审核逻辑、人物选择和前后承接 | 事实锁或具体返工建议 |
| [novel-style-transfer](skills/novel-style-transfer/SKILL.md) | 有已分类且可使用的文风样本 | 不改变情节事实的表达修订 |
| [novel-final-review](skills/novel-final-review/SKILL.md) | 结构已定，只修文字 | 终审稿、修改摘要和遗留问题 |

## 从草稿到导出

```text
场景契约 → 候选稿 → 剧情审核与事实锁 → 可选文风修订 → 文字终审
                ↑ 发现剧情问题时退回                 ↓
      本地发布稿 ← 核对版本与阶段状态 ← 同步已发生事实 ← 三道脚本检查
```

- **规划和事实分开。** 场景契约写计划，事实锁记下本章已经发生的事。不能把后文计划当成角色已知的信息。
- **审核和版本绑定。** 正文、硬设定或契约的原始字节变化后，不能沿用旧审批。换行符和编码变化也会影响 SHA-256。
- **文学判断留给人和 Agent。** 统计预警不能证明一章不好读。通过脚本也不代表因果成立。角色动机、阅读体验和事实锁仍需实读。
- **导出仅限本地。** 目标必须匹配项目配置，已有同名发布稿默认不覆盖。工具不提供自动连载、云端同步或备份服务。

[命令与排错](docs/workflow.md) · [六技能协同契约](skills/novel-chapter-pipeline/references/collaboration-contract.md) · [章节记录模板](skills/novel-chapter-pipeline/references/workflow-artifacts.md) · [设定变更与迁移](skills/novel-bible/references/project-control.md)

## 本地检查与导出

PowerShell 脚本只做本地检查和导出，无需第三方模块或 API 密钥，不调用模型，也不会把书稿发到网文平台。试写和审稿由你使用的助手完成。

在仓库根目录运行以下命令，可用临时项目检查字数、章节审计和逐行检查，并确认通过三项检查的未审核稿仍会被拒绝导出。去掉 `-SmokeOnly` 可运行完整回归测试。

```powershell
pwsh -NoProfile -File ./tools/test.ps1 -SmokeOnly
```

## 怎么评估成稿

从 [2.0 使用与旧书升级](docs/v2.md) 开始，或直接看[实测报告](benchmarks/study-2.0.md)。同题独立创作的 12 组稿件中，初版 Pro 有 9 组在两种展示顺序下都获模型评读者选择，3 组意见分歧。没有真人投票。报告列出这轮发现的缺陷、修订和新题复测，详见[匿名评读方法](benchmarks/README.md)。

[连载评测指南](benchmarks/serial.md)提供三步命令，从扫描整卷、冻结连续选段到核对读者的原句证据。分开看追读、选择、声音、兑现和连续性。自审、模型评语和真人票各自统计。[连读与新题实测](benchmarks/study-2.0.1.md)还保留了改后仍有分歧的地方。
