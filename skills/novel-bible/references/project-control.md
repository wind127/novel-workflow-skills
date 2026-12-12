# 小说项目控制面

当项目进入连续写作、改设定、重写旧章或批量发布阶段时，先建立结构化控制面。Markdown宝典负责创意与解释；JSON控制面只保存必须稳定、必须校验的契约。

## 工件

| 工件 | 唯一职责 |
|---|---|
| `项目码-project.json` | 项目manifest：路径、模块清单、权威顺序、规划窗口、逐篇公共时钟预算、字数、语体和workflow字段 |
| `项目码-control/canon.json` | 稳定claim ID、hard/soft/hypothesis/unresolved/deprecated状态、值、有效章段和来源 |
| `项目码-control/dependency-map.json` | 由canon的`impacts`与章节契约的`reads`自动生成；禁止手改 |
| `项目码-control/migrations.json` | 变更原因、受影响工件、状态和验收条件 |
| `项目码-control/quality-rules.json` | 项目专属硬禁词与人工预警，不在通用脚本内硬编码题材词 |
| `项目码-control/reader-loop.json` | 五章批次的产品承诺、待验证风险、真实读者信号与修订决策；未采集指标保持空值 |
| `项目码-control/contracts/CH-NNNN.json` | 稳定章节ID下的可修订章名、细纲、场景因果和Canon读写 |
| `项目码-workflow/第N章_context.md` | 阶段状态与正文、Canon、场景契约的原始字节哈希绑定 |

## 权威规则

1. 用户当前指令最高。
2. `hard` canon 是作者意图真源；已发布正文是故事内已经发生的真源。
3. 二者冲突时不得静默覆盖。先建立migration，明确改正文、改canon或保留为有意不可靠信息。
4. `.learnings` 只是已发布事实的检索缓存。它不能把正文错误升级成作者硬设定。
5. 章名和细纲允许修订，`CH-NNNN`不随标题变化。场景契约负责计划，workflow负责生成、审核和发布状态，两者不得互相复制状态。
6. 行号不是稳定引用。用claim ID、Chapter ID、文件路径、标题锚和正文证据定位；workflow保存正文、Canon与场景契约的原始字节SHA-256。
7. 读者反馈能触发章名、细纲和未写场景契约修订，但不是故事事实证据，不能单独覆盖Canon或已发布事件；无来源数据不得填数。

## 改动流程

1. 新建migration并标为`pending`或`in_progress`，记录变更原因、保留规则、影响范围与验收条件。
2. 涉及Canon值或权威规划时，在canon新增或修改claim，更新`canonVersion`；纯表达校正不虚造设定改变。
3. 修改命中的模块、细纲和契约，在claim的`impacts`登记受影响工件；按当前Canon与契约生成dependency map。
4. 正文重写、learnings和workflow属于章节流水线。设定改完只登记待迁移，不刷新旧正文的`passed`或把新计划写成已发生事实。
5. 从 `novel-bible` 技能目录运行 `scripts/validate-project.ps1`；迁移范围的严格检查通过后，为每个影响工件登记`updated / regenerated / reviewed-no-change / superseded`处置。
6. 需要 Git 证据时，仅在作者授权后提交实际变更，再把提交号、验证结果和处置写回 migration 并标为 `complete`。没有提交证据就保留待完成状态，不得让“完成”记录自证自身提交。

## 发布绑定

context的`Control Binding`至少包含章节号、Chapter ID、正文SHA-256、Canon版本、Canon SHA-256和Contract SHA-256。发布脚本必须对当前文件重新计算原始字节哈希，并核对manifest列出的必需阶段；任何一项漂移都回到相应审核阶段，不能沿用旧的`passed`。

## 规划粒度

- 近端：未来约25—60章，使用完整场景契约。
- 产品复盘：近端每五章登记一次承诺、入口问题、兑现、主要风险和真实信号；没有平台数据时保持`null`，只做有证据的编辑复盘。
- 时间预算：`planning.arcTimeBudgets`必须连续覆盖全书章号；进入详细窗口的契约用可解析的篇内日标登记，日标不得倒退或超过该篇J预算。
- 中端：再后1—2篇，锁目标、失败链、关键选择和伏笔依赖。
- 远端：只锁不变量、反转前置条件和终局边界；章名与单章事件保持可修改。

“已有700个章号”不等于“已有700个可写场景”。验证应检查规划层级是否诚实，而不是强迫远期伪装成详细规划。
