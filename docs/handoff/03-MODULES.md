# 示巴 · SHEBA｜03 业务模块实施手册

**给负责实现的开发模型。** 从 P0 的运行环境与验证样例继续。按 P1 → P2 → P3 → P4（独立规划器说明）→ P5 → P6 → P7 顺序执行。每个二级编号是一次独立的实现、验证、提交与推送，不要等大阶段结束才提交。本文列出的新类型、路径、测试名都是**应实现的契约**，不是已经存在的 API。上游符号才是可按链接查阅的源码。

## 读法与边界

- 先建本步最小失败测试，再做领域逻辑、适配器和可操作入口，最后跑本步验收及回归。Flutter 包测试放在对应包的 `test/`；可复用的合成样本放 `tests/fixtures/`；跨包测试由应用的 `integration_test/` 或独立宿主跑，别把测试散在无 `pubspec.yaml` 的目录。在对应包运行 `flutter analyze`、`flutter test`；另运行总指南指定的仓库检查与推送步骤。
- 生产数据只在本地用户目录。Git 跟踪合成样本、字段说明、固定版依赖清单及测试，不跟踪账号、实际抓包文件、共享链接内容、上游工具产生的目录、第三方私有资源表或未获许可的图片。文中的数字均为合成验收值，不是游戏规则。
- 新代码只依赖本项目定义的端口。上游类型、全局数据库、脚本加载、版本探测分别封装在 `adapters/` 中。所有 JS 均来自项目锁定的本地构建资源，数据用结构化消息传递；导入的 JSON/文本绝不当代码执行。只为实际缺失的功能维护小补丁和差异测试，禁止手改下载缓存。
- 桌面文案保留业务对象、数量和操作。例如显示「还差 15 个」「第 2 面 · 选定技能目标」，无需在 UI 常驻开发注意事项、免责小字、数据链路说明。技术细节写入本地诊断或按需展开的来源面板；不得把错误静默当成功。
- **用户选择决定可用编队。** 规划器在认可的候选中选队、选关、分配次数；只在允许的羁绊位安排从者，在解锁礼装位安排礼装。战斗验证和筛选展示证据，不替用户重新配一整队。BBChannel 仅做 JSON 互操作。

### 源码锚点（首次建档和每次升级都要核对）

| 项目 | 固定版本与许可证 | 用途与限度 |
|---|---|---|
| Chaldea | [980ee5c / AGPL-3.0](https://github.com/chaldea-center/chaldea/blob/980ee5c7664f8707dce58c3dc35e417f298eb74d/LICENSE) | 业务模型、账号解析参考、养成/掉落、Laplace、抽卡。按提交而非浮动标签锁定，非整包界面和更新器。|
| FGOCapture | [a95bdce / MIT](https://github.com/Ankler-wood/fgocapture/blob/a95bdce8bebcde3c59d64a0e091eee70edf0f123/LICENSE) | 只对接公开文件格式与独立工具，保留本地文件入口。|
| fgo-bond-planner | [7be84bf / AGPL-3.0](https://github.com/Gulzar2000/fgo-bond-planner/blob/7be84bf5977e43b0c9098f4ea8078c4a6f413e87/LICENSE) | 单关编队、羁绊、奖励门槛。跨活动选择与真实解锁上限由示巴约束。|
| chaldea2bb | [adf4605 / MIT](https://github.com/NOBU1999/chaldea2bb/blob/adf46057c70ab4410991b45a135e602aa33c527f/LICENSE) | 只抽取独立转换核心，额外实现高级字段无损编辑、语义对照。|

把引用到的上游路径、完整提交、资源散列、本地补丁、许可证及署名写入依赖清单。源代码许可与在线服务使用、游戏图片再分发是不同问题。四个适配器分别做一条升级对照测试；遇到结构变化先冻结最近通过版本，不让未验证的新程序替换主程序。

## P1｜本地账号 → 快照 → 报告

### P1.01 三层存储与账号身份

**落点**：`packages/account/lib/src/{identity,snapshot,store}.dart`、`app/lib/data/`、`packages/account/test/snapshot_store_test.dart`。

1. 共享游戏数据只读，按 `dataVersion` 加载；账号事实层保存不可变快照；个人层保存养成、目标、模板、锁定及进度修订。分三层不要求三个数据库进程。可使用一个可写 SQLite 管理后两层，以便原子更新；先建按顺序迁移和回滚测试。
2. 建立 `accountKey`：内部本地 UUID，唯一业务键为 `(region, channel, gameUserId)`。CN 和 JP 分开；渠道无法可靠判断时要求本地确认，不能把文件名、昵称、好友码或“当前活动标签”当真实身份。内部持久化的外部 ID 用十进制字符串；在固定上游要求整数时才转换，超出 JS 安全整数范围的 ID 保持字符串。
3. 主键/唯一键最少如下。所有读取和编辑都带 `accountKey`。每个工作区标签持有自己的上下文，即使同步途中切换账号也不会把结果写入新标签。

| 记录 | 唯一键或约束 | 另存字段 |
|---|---|---|
| account | accountKey；区服+渠道+游戏 ID 唯一 | 本地别名、activeSnapshotId |
| snapshot | snapshotId；同账号相同来源时点和内容指纹去重 | serverAt、importedAt、sourceKind、sourceVersion、dataVersion、completeness |
| inventory / ownedCard / bond | (snapshotId, itemId / instanceId / bondGroupId) | 数量与来源状态 / 卡种与实例练度 / 点数、等级、已解锁上限 |
| plan / revision | (accountKey, planId, revision) | baseSnapshotId、输入、锁定、所用规则版本 |
| execution | (accountKey, planId, stepId, eventId) | 已执行次数增量、记录时间、确认状态、撤销关联 ID |

4. 跨层请求带 `{accountKey, snapshotId, dataVersion, planId, planRevision, requestId}`。不依赖计划的请求可省略两项计划字段。每次提交前比较当前上下文，过期结果只作历史查看。规则版本也参与计算缓存键。
5. 实现本软件自己的完整备份、恢复和迁移；清单记录版本、文件长度与校验值，恢复到临时库检查后交换。**不实现 Chaldea 用户备份导入**；游戏账号文件、单份配队、BB 脚本是三个不同入口。

**验收**：同数字 ID 的 CN 与 JP 形成两个账号；两个标签并发同步不串库；旧快照可读，计划不被刷新覆盖；重复提交事件只计一次；迁移失败后上一版本仍可打开。

### P1.02 导出文件解析与校验

**落点**：`adapters/fgocapture/`、`packages/account/lib/src/import/`、`tests/fixtures/account/`。

1. 建立纯函数 `decode(bytes) → sourceDocument`、`normalize(sourceDocument, context) → SnapshotDraft`、`validate(draft) → issues`。读取 UTF-8/BOM；按内容区分 JSON 与 Base64 包装的 JSON，不靠扩展名猜区服。限制原始字节、解码后长度、嵌套深度和记录数；超限或多义文件不给出半份可提交结果。遵循 [FGOCapture 输出约定][capture-output] 和 [readCaptureText/readCapture][bond-read]。
2. 识别单元素封装、`cache.replaced`、`mstData` 或直接主体。批量选择多个文件时各自解析、各自显示账号和状态。不要把网络差量响应当完整快照。先验证身份及所需数据表，再交给可能把缺项默认转为 0 的上游实体。
3. 建立**白名单**映射；其余原始字段在内存内丢弃。持久化上游 ID 与版本，以便图鉴更新后补映射；不保存原文件或调试文本到长期快照。[实体定义][mst]、[库存导入][stock-import]、[登录记录][login] 是核对入口。

| 来源 | 规范化输出 | 关键处理 |
|---|---|---|
| userGame | userId、昵称、等级、freeStone、chargeStone、stone、qp 等 | 总石与分项交叉核验，绝不把总石再与分项相加；冲突保留差异待核对。|
| userLogin | totalLoginCount、seqLoginCount、lastLoginAt | 保存原始累计、连续与时间，展示所需周期另算。|
| userItem、从者币、御主礼装等 | 物品 ID→数量、从者币、礼装等级 | 以目录常量识别呼符、四种苹果、茶壶、梦火；同一货币多来源只认一个权威值。|
| userSvt、userSvtStorage | instanceId、svtId、等级、再临、显示形态、技能、宝具、芙芙、保管室 | 用数据目录区分从者与概念礼装；记录多个实例、礼装突破及等级；追加技能、纹章等从相关表合并。|
| userSvtCollection | svtId、friendship、friendshipRank、friendshipExceedCount | 形成共享羁绊对象；同种多实例不重复计奖励；缺精确点数或上限时标记缺失。|
| userGacha、活动进度相关表 | 仅原记录支持的池级计数、进度、时间 | 不从计数反推每抽结果、消费方式或精确保底进度。|

4. 定义 `present(v) / missing / inherited(fromSnapshot)`。明确的零是零。缺失字段不清空；仅明确完整且约定“缺行即零”的表可归零。继承项标来源；缺失关键羁绊事实的从者退出精确羁绊计算，不能将旧上限冒充新证据。遇到未知种类留待重映射，避免丢弃数量。

**验收**：同一合成数据的 JSON、Base64、带 BOM 形式产生同一业务草稿；截断、未知版本、不同账号混入、无身份、全表缺失、超大输入分别返回可定位错误且零落库。显式 0 与缺失分别有单测。

### P1.03 快照与账号报告

**落点**：`packages/account/lib/src/{sync,diff,report}/`、`app/lib/features/account/`。

1. 以 serverAt 为主、导入时间为辅。去重键基于规范化业务数据和来源时间，而非文件路径。相同文件重导不新建奖励，仍可记一次同步事件；内容相同但真实采集时点不同可保留新快照。早到的历史数据只入历史，同时间不同内容需比对，不能静默覆盖。
2. 单事务执行：写快照 → 写从属记录 → 检查身份和完整性 → 切换 activeSnapshotId。提交后再发变更事件；刷新素材剩余、实际羁绊、苹果预算、攒石预测和计划版本提示。规划锁、手工编辑和原始计划不随快照覆盖。失败回滚，重试复用请求 ID。
3. 报告包含账号概览、从者/宝具/练度分布、羁绊进度、素材与苹果、登录、卡池统计、两次快照差异。可按服务器和期间过滤。字段未知显示缺项；取得时间、估算分组与真实池计数分开。参考 [报告入口][report] 和 [UserGachaEntity][gacha-entity]。只看得到库存 100→80 时展示净变动 −20，不写成「消耗 20」。
4. 记录执行进度只影响剩余局数等任务约束，绝不再从新快照扣掉已用苹果或把预期掉落记入真实库存。若快照还未追上最近手动记录，将其列作「待同步」；未同步的资源估算与真实值分栏。用户可确认某次快照已覆盖哪些执行记录。

**验收**：在事务的第 2 步注入失败，旧快照仍是当前；重复导入、倒序导入均不把 103 石变回 100 或累加为 203。500 局记录完成 200 后重新导入，剩余 300 局；同一进度事件重放仍是 300。

### P1.04 FGOCapture 文件桥接

**落点**：`adapters/fgocapture/lib/src/{runner,output_locator}.dart`、`app/lib/features/sync/`。先写 FakeRunner，再接[上游独立工具接口][capture-cli]。

1. 「同步账号」只由用户发起。版本锁定的本地工具从明确配置的路径调用，固定参数列表、不拼接 shell；启动前展示必要的一次性环境确认。由独立工具处理其自身交互。手动选择已有导出文件始终可用，不要求用户安装 Chaldea。
2. 状态机：`idle → starting → waitingForExport → parsing → validating → committed`；任一步可进入 `failed / canceled`。每次任务使用私有任务 ID 及隔离输出区或启动前文件基线，仅接收本次产生、写完且位于约定导出目录的目标文件。过滤重解析点、无关文件、日志和同名历史文件。多账号分别确认归属，不按「最新一份」覆盖。
3. 以真实文件解析和事务结果为准；工具退出成功并不代表同步成功。超时/取消只管理本次启动的进程，不结束其他实例。默认不把原始文件复制进应用数据库、备份、日志和仓库；不清理用户原文件。
4. 测试使用脱敏模拟导出器：先写半份、再写完整、写过期文件、无文件、写两份不同区服、取消后迟到六种情形。只读文件和模拟进程通过后，真实工具及区服的测试单独列证据，未经使用者实测不要标记端到端完成。

### P1.101 私有文件隔离（存量修复）

**落点**：根 `.gitignore`。只按根目录产物与专有凭据文件名追加精确忽略规则：`/results/`、`/mitm-confdir/`、`/state/`、`/report_assets/`、`/settings.json` 与 `auth_full.json`；不使用 `*.json` 宽泛规则，`tests/fixtures/account/` 下的普通合成 JSON 保持可跟踪。已跟踪或已暂存私有内容时停止并交回协调，不清理历史、不移动原件。

### P1.102 账号导入兼容与登录计数缺失（存量修复）

**落点**：`packages/account/lib/src/import/decoder.dart`、`packages/quartz/lib/src/ledger.dart`、`app/lib/features/quartz/quartz_snapshot_mapper.dart`、`app/lib/shell/workspace_controller.dart`。大输入 Base64 字母表与尾部填充改为有界线性检查，保留大小、深度、条数限制和畸形输入拒绝；仅当 `cache.replaced` 缺少 `userLogin`、未被删除且 `cache.updated.userLogin` 存在唯一有效同账号行时，按白名单补入登录身份、累计天数、连续天数与最后登录时间，异账号拒绝，歧义/身份不明保持未知，纯增量仍拒绝，已有主表与其他 updated 表不得覆盖。`QuartzSnapshotBaseline` 与 `RecurringScheduleConfig` 保留 `DataPresence`/可空语义：登录计数缺失时不生成依赖该计数的日常登录与累计里程碑收益，但保留已知余额、周常/月常与已知来源；显式 0 仍从零展开，显式非零按实际值展开。

### P1.103 真实导入入口的统一分类投影（存量修复）

**落点**：`packages/account/lib/src/classification_projection.dart`、`packages/account/lib/src/import/{models,validator}.dart`、`packages/account/lib/src/report/account_report.dart`、`app/lib/features/import/catalog_import_classifier.dart`、`app/lib/shell/workspace_controller.dart`。`ImportCatalogClassifier` 由生效区服的已验证 `DataCatalog` 适配得到，按核对过的从者/礼装/物品目录分类，不按 ID 区间猜测；预览入口（文件、字节、FGOCapture 文件桥）按已确认区服或内容推断区服选择目录分类器，无法确定区服时不跨区猜测。Layer-2 快照统一保存与目录状态无关的原始业务 ID/结构类别，界面、账号报告、图鉴、羁绊及分享差异读取由当前有效目录动态投影出的不可变副本；目录缺失时保留原始 ID 和未知状态，刷新、区服切换、回滚与账号报告重算后同步更新，原快照及内容指纹不被改写，重复导入仍按原始内容幂等去重。

## P2｜图鉴、养成、活动直接与间接收益

### P2.01 游戏数据版本与账号图鉴

**落点**：`packages/game_data/lib/src/{manifest,catalog,update}/`、`adapters/chaldea_data/`、`app/lib/features/roster/`。

1. P1 先靠最小目录夹具跑通。此步接入 [Chaldea 数据包][chaldea-data]；以清单声明的文件和版本为准，不把某次打包的分片编号写死。记录 `dataVersion, sourceCommit, schemaVersion, region, fetchedAt, fileDigests`。程序版本与游戏数据版本分开。检查更新只下载差异部分到暂存目录，校验并试解析后切换；失败保持上版可用，已有计划继续引用原版本直到用户接受重新计算。
2. 建索引：服务区→实装时间，svtId↔图鉴号，卡种→形态/COST/特性/技能/宝具/羁绊曲线，itemId→素材/货币，eventId↔warId↔questId，关卡阶段与敌人版本，强化材料表，活动奖励，卡池与公告时间。不要用译名连接数据。国服与日服同号不等同于同一实装状态或相同技能。
3. 在账号图鉴按持有、保管室、星级、职阶、练度、宝具、羁绊、目标筛选；从者详情展示实例差异、礼装与指令纹章。保管室从者/礼装可查，不默认加入可部署阵容；助战与本地持有单独记录。大图延迟加载；断网时已缓存条目可用，图片缺失不影响计算。
4. 页面提供从选中实例创建养成计划、从模板打开伤害计算的动作；首次建立计划后再跳转，不把筛选当作自动配队。

**验收**：同图鉴号两实例的等级可不同、羁绊只一份；新增资料成功映射先前未知项；断网仍可打开目录、查看已存计划；缺文件、损坏分片和更新中断都回到可用版本。

### P2.02 养成目标与素材需求

**落点**：`packages/material/lib/src/{upgrade_cost,demand,inventory_projection}.dart`、`app/lib/features/material/`。参考 [ItemCenter.calcOneSvt][item-center]、[Free 本输入][free-input]、[求解器约束][lp-input]。

1. 将 `calcOneSvt` 的输入改成明确传入的资料表、当前实例状态与目标。按实际区服支持的再临、技能、追加技能、灵衣等逐项累计「从当前到目标」的差额，记录每笔消费来源。等级目标不低于当前值；未知升级成本标缺数据，不能当免费。QP、从者币、通用素材独立列示。
2. 两条入口都汇入 `DemandLine(itemId, source, requested, baseStock, snapshotId, priority, hard, revision)`。
   - 手填：输入 100 就是本轮还要新增 100。已有库存 80 时，首次求解仍是 100。
   - 养成：将选中目标的消耗**先求和、后扣库存一次**，可扣显式选中的外部确定收入，得到预填值；点击应用后，以用户最终编辑值建本轮目标。将已预扣的收入 ID 放入排除表，避免 P4 再计。若这些来源后来实际进入快照，也要用对账标记排除其对本轮净增量的重复贡献；做不到识别时默认不预扣。
3. 同步不改 `requested`。首次建目标时库存 B、手填新增量 Q、当前可比库存 S：本轮净增进度 `clamp(S−B, 0, Q)`，剩余 `Q−进度`。前提是两份数据都有效且已经排除上一步提前记入的收入。若中途消耗，净增进度会回落；不是逐笔获得记录。用户修改「还要刷」时另起修订，以当前库存重新设 B，保留旧目标及快照。养成目标变更仅提供差异预览和明确的重新预填操作。
4. 不加安全库存、不加单项截止日期。未选择或非正数不进优化目标；非法负数作为输入错误。超额素材与未设需求的物品计入实际预期清单，不计入素材效用。硬目标、优先级和不可达原因交给 P4，不用假关卡填平。

**验收矩阵**：

| 输入 | 期望 |
|---|---|
| 两项养成分别需 60 和 30，同一素材库存 50 | 预填 40；编辑为 15 后首次求解取 15 |
| B=80，Q=100，S 从 80 到 105 到 105 | 剩余 100→75→75，目标始终 100 |
| 目标 100，预计获得 145 | 展示 145、溢出 45、计分 100 |
| 旧目标明细被删除但缓存仍有数量 | 只遍历启用行，不复活已删除目标 |

### P2.03 活动筛选与直接掉落

**落点**：`packages/game_data/lib/src/event_scope.dart`、`packages/material/lib/src/drop_profile.dart`、`app/lib/features/events/`。

1. 按账号、计划保存被勾选的活动和关卡，默认不因数据更新悄悄增加活动。参照 [Chaldea 限时活动选择][event-select] 与 [素材掉落统计筛选][event-drops]。候选集合 = 用户选择 ∩ Chaldea 已有有效统计 ∩ 所选服务器规划时段与开放阶段 ∩ 用户认可模板。无队伍的关卡仍可在目录查看，但未绑定前不进联合求解。
2. 检查 `dropData.eventFreeDrops[questId]` 存在，样本数为正，关卡为可刷 Free 或可重复击退战，阶段、体力、配置有效。零 AP、非 AP 入场或共享次数限制不能直接当作不限次数的常规本，须有对应的资源或次数约束。部分关卡无统计只排除这些关卡；全活动无合格关卡则不纳入。活动开放时间只用于资源可用性，不添加刷本速度或每日在线工时。
3. **严守来源**：不在求解时对缺失统计临时回查 Atlas，不自行把另一区服活动套入，更不能靠手动建关绕过缺统计限制。Chaldea 已关联的样本来源与目标区服分开存；缺来源标未知，不虚构国服实测。上游素材展示页的「10 次样本」是页面过滤条件，不是所有求解器通则。使用版本化有效性规则；对小样本展示样本量。只允许对已收录统计的数值做可撤回的个人修正，另存原值、单位、修改时间与适用数据版本。
4. 把直接素材、活动道具、积分都保留。上游单活动页面会筛掉部分非活动素材，不照搬整个过滤逻辑。按 [QuestBonusPlan 的掉落加成计算][event-formula] 区分：

```text
每场基础件数 = items[id] / runs
每场平均堆数 = groups[id] / runs
固定每堆 +k：每场期望 = 基础件数 + 平均堆数 × k
百分比点数 +p%：每场期望 = 基础件数 × (1 + p / 100)
```

加成由当前模板、形态、礼装及满破状态计算。缺堆数时不把件数当堆数；若按上游回退规则估算须记录规则来源，否则停用该项加成。只在展示时舍入；将量与样本分母或统一定点量传给 P4。已知每场均值不等于每场独立掉落概率。仅当拿到相应分布与采样前提时才给概率估计，不用多个期望值相乘充当联合达标概率。
5. 输出 `QuestProfile`：区服、活动、关卡、阶段、敌人版本、窗口、单次 AP、上限、基础羁绊、样本来源、各物品基础与加成参数、可用模板 ID。将「可刷关卡」与「可兑换活动」分成两种时间窗口，活动结束后兑换期内不再计可刷次数。

**验收**：A 选中有统计、B 选中无统计、C 未选中有统计，仅 A 可入候选；A 的无统计子关排除。100 场 5400 件、1800 堆，+1 后是 72 件/场；基础 100 点、+50% 后应为 150。改变活动加成礼装会改变此关收益。

### P2.101 真实地图结构与统计准入（存量修复）

**落点**：`adapters/chaldea_data/lib/src/chaldea_catalog_parser.dart`、`packages/game_data/lib/src/{catalog,event_scope}.dart`、`packages/material/lib/src/event_drops.dart`、`app/lib/shell/workspace_controller.dart`、`app/lib/features/events/event_drops_view.dart`。

1. 地图解析同时覆盖 `war.spots[].quests`、既有 `war.quests` 与单独 `quests`；以 `CatalogQuest.variantKey = questId#p{phase}#{enemyVersion}` 去重，重复关卡合为一项，`questsForWar/questsForEvent` 返回全部阶段/版本变体。相同稳定键的冲突按确定性来源优先级 `quests > war.quests > war.spots.quests` 取舍，并把取舍与保留的多阶段说明写入 `DataCatalog.questResolutionNotes`；不静默丢弃可解释差异。
2. `CatalogQuestDropStat` 记录 Chaldea `freeDrops` 阶段键 `questId * 100 + phase` 的阶段。`DataCatalog` 同时保存按变体/按阶段的掉落索引，`dropStatForQuest` 只匹配同阶段变体；旧 `eventFreeDropsByQuestId` 仅保留单阶段无歧义项，不能用另一阶段或另一区服的统计补齐缺失阶段。无法归属的直接键、未匹配阶段写入解析说明。
3. `EventScopeFilter` 与 `EventDropEngine` 改为遍历全部任务变体，按变体身份保留候选/排除原因（`excludedQuestVariants`，旧 `excludedQuests` 保持兼容）；只有用户勾选、处于生效区服可刷窗口且具有有效 Chaldea 统计的关卡进入候选。无统计、未勾选、已过期、仅兑换期、未来视无统计、非可重复、无效 AP 都有明确原因。个人掉数修正按阶段/敌人版本限定，不跨阶段生效；未重写求解器。

**验收实测**：A05 探针由 `flat=1 nested=1`（修前 nested=0）通过；新增 parser/engine/生产控制器测试覆盖嵌套/平铺/单独去重、阶段与版本保留、冲突说明、CN/JP 时间窗与统计隔离、同关多阶段掉落/AP/羁绊/样本数不串、全部排除原因及阶段限定修正。`chaldea_data` 新增 2 项且全量 7/7；`game_data` 新增 2 项且全量 15/15；`material` 新增 2 项且全量 18/18；`app` 新增 1 项且受影响事件 UI/控制器回归 7/7，各包 analyze 0 错。

### P2.04 商店、点数、抽箱与资源返还

**落点**：`packages/material/lib/src/event_rewards/`，对外只暴露 `initialState`、`applyRuns`、`claim` 一类可重放的纯操作。参考 [ItemCenter.calcOneEvent][event-rewards] 的奖励目录，不把上游整场总收益直接赠给计划。

1. 建立 `RewardState`：活动道具余额、已兑换次数、积分与已领档位、当前箱与剩余明细、返还苹果分类、已生效奖励唯一键。默认真实进度来自快照；缺少时让用户核对，未确认的首通或一次性奖励不可反复领取。
2. 商店：按剩余库存、价格、货币、个人勾选和所需数量做整数兑换。多件商品共用货币时输出互斥分支给 P4，不对每项都使用全部余额。点数：只在首次越过已启用阈值时计奖；已有进度从下一档算。
3. 抽箱：有限箱按各自奖励表，重复箱按可重复规则；区分清箱、可提前重置与当前半箱。缺少箱内分布时仅按已确认或完整清箱保守计入，不把半箱期望道具当已拿到的整只苹果。
4. 先消费本段可用 AP，再累计收益，再按可兑换时点领取，再将返还苹果加入后续预算。记录毛消耗、返还、净消耗和每种余量。期望掉落触发的返还属于预测分支；实刷时由新快照核实，未取得不得作为已持有资源。不得借用未来返还启动当前段，也不得把奖励累计到账号快照。
5. 将奖励 ID 与 P3 攒石账本共享，例如 `region/eventId/shopId/ordinal`、`region/eventId/boxIndex/rewardId/ordinal`。快照核销和跨模块合并时一个来源只入账一次。

**验收**：11 枚币，商品单价 4、剩余 2 件，最多换 2 件且剩 3；两商品同价 8 且各可兑一件，只有 10 枚币时至多兑一件；剩余 0 AP 且无可动用苹果，不得靠刷下一场返还启动；从第 2 箱中途重算不再结算第 1 箱。

## P3｜羁绊、攒石与抽卡模拟

### P3.01 只读羁绊引擎

**落点**：`adapters/fgo_bond_planner/`、`packages/bond/lib/src/{catalog,session,reward}.dart`。固定 [engine.js][bond-plan]，先在 Node 跑合同样例，再在应用实际使用的 JS 宿主跑相同 JSON。二者结果按字段比较，不能只测 Node。

1. 调用 `createBondEngine()` 取得 `readCapture` 和 `plan`。生产侧从合规的 P1 快照投影出必要字段，不再把整份原始文件送进 JS。需要模拟 `readCapture` 的输入时只传归一化后的从者与礼装子集；使用目录中的真实成长阈值、特性、可用形态及 COST。没有精确点数、等级或已解锁信息时，不用等级下限猜精确值。
2. 按 [readCapture 的实际模型][bond-read] 将羁绊登记在同一共享组。普通/特殊上限由区服与适配器规则解析，保留来源字段并验证 `rank ≤ unlockedRank`。需要推算上限时采用对应版本规则，不能把持有梦火数、个人愿望等级或 `allowFixed15` 当成已解锁。已解锁的高级羁绊可以继续刷。
3. **正式求解和推荐模拟分离**。正式调用前从白名单新建配置，不覆盖用户对象；避免上游 [自动进入喂梦火分支][bond-plan]。示例是接口片段，其他必要字段由单关上下文提供：

```js
const actual = {
  ...validatedBase,                         // 含 quest、level、maxCost、apBudget、runLimit 等
  mode: 'runs', optimizeQuartz: goal === 'quartz',
  autoLanterns: 0, manualLanterns: [], lanternCatchUpIds: [],
  finishLanterns: true,                     // 可用已解锁上限，逐人目标另做限额
  formations: candidates.map(team =>
    team.map(slot => ({ ...slot, allowFixed15: false })))
};
const result = engine.plan(catalog, account, actual, onProgress);
if (result.feeds?.length) throw Error('unconfirmed_unlock');
```

若配置含非空 `formations`，上游优先读取它；不要只设 `slots`。返回后逐人再次截断至已解锁上限，逐人目标作为有效计分上限。**如果截断影响排序、阈值或可用队伍，必须重新求解或在候选选择前施加约束，不能只修改最终显示。** 对上游不支持的逐人目标，使用候选段模拟重算。正式输出禁止新增 `feeds`，禁止把假设升级后获得的团队效果提前生效。
4. 梦火建议走单独的 `recommendationId` 和账户副本；允许比较「若使用」的收益，但不进入真实候选、预算曲线、卡池收入或执行记录。只有新同步数据确认上限提高后重新生成正式候选。
5. 解析 `steps, runs, total, switches, quartz, ap, shortfalls, proven, unsupported, missingThresholds`。零收益的 `fillOnly` 参考队不算执行场次。单关 `proven` 不代表全局最优；发生截断、补丁重算、未支持约束或超时时降级记录证据。进度回调按 requestId 节流，取消后丢弃迟到消息。

**验收**：合成成长数组长 16，索引 n 值为 (n+1)×120，两个五星 ID 701/702 成本均 4、点数分别 737/712、等级 6/5，单局 +12、35 AP、仅一个候选位，优先羁绊石时选 702 并预估 3 石；新快照 724 点、等级 6 后再算，不再预估同一笔 3 石。该样例只用于测试内核。另测已达实际上限且有梦火库存、缺失精确点数、未确认假想解锁三种情形，正式新增均为零或明确缺资料。

### P3.02 队伍槽位、礼装与候选段

**落点**：`packages/bond/lib/src/{formation,candidate_segment,validator}.dart`、`app/lib/features/bond/`。参照 [上游编队与约束准备][bond-prep]。

1. `TeamTemplate` 有稳定 ID、修订、适用关卡集合、槽位、御主礼装和可调字段。槽位区分指定自有从者、助战、可调羁绊位、明确不参战位置；用独立标志锁从者与礼装。上游空槽会自动补人，所以未指定战斗位不能被误传为空白羁绊位；显式留空也不得改变后备顺序。战斗和换人所引用的核心位锁定。用户只想规划部分角色时，允许留出战斗位成本预算或绑定已有模板，不推断整队。
2. 指定、优先、普通、排除分离。排除与指定冲突时显示冲突项；不偷偷解除。优先只影响可选槽的排名。按个人目标计算有效羁绊，对已达目标但仍须在场的核心位保留站位，超目标收益单列。上游助战处理偏重位置与礼装，具体助战、形态、技能和宝具要求由本地模板保留。
3. 礼装池按可用实例数、满破、形态、限定、COST 和槽位验证。上游 [inventory 归并][bond-read] 仅能代表可用状态，不足以证明同状态下有多张，必须再以实例级多重集合校验。助战礼装独立。活动掉落礼装即使没有羁绊效果也要从 P2 补候选；先枚举合法的锁定礼装组合，再调羁绊引擎安排剩余位。返回后重新核验 COST、持有数、互斥、助战、所选活动。
4. 单关单队生成多个可比的 `CandidateSegment`，不能只给 P4 一个“最优队”。按有效羁绊、奖励门槛、掉落加成、有无茶壶等至少生成不同边界候选，保留不被其他候选同时压倒的方案。字段含 `questRef, templateRevision, members, ceInstances, support, cost, materialProfile, bondByGroup, teaBatchId, nextBoundary, constraints, provenance`。
5. 接 P4 时每段从**当前模拟状态**重新计算，状态按羁绊共享组、剩余预算、活动时段和模板修订区分。最近升级、达到目标/上限、茶壶到期、队伍变化、活动切换或箱奖励触发时拆段。跨段更新后再求下一段，不能对各关独立跑整份预算后相加。不同茶壶批次按有效期和实际收益安排；没有有效收益就不消耗。换队代价计及从者、位置、礼装变化；默认同收益少换队，可按显式损失容忍度重新搜索。

**验收**：两个候选同时需要一张仅有一份的礼装，在不同阶段可复用，同一队不能占两槽；相同羁绊组跨两关只发一次门槛奖励；过期茶壶不进入下一场。两队低收益差且切换频繁时，减少换队方案必须通过原硬条件复核。

### P3.03 逐池攒石台账与羁绊联动

**落点**：`packages/quartz/lib/src/{calendar,ledger,banner_plan,bond_link}.dart`、`app/lib/features/quartz/`。阅读 [SaintQuartzPlan.solve][sq-solve]、[计划扣石字段][sq-pending] 与[卡池日期来源][sq-jp]。不能直接套用日服日期，也不要照抄上游合并苹果的折算。

1. `Inventory` 分开保存免费石、付费石、呼符及可兑换资源。区服时间由独立日历提供；存 UTC，展示和切日按服务器规则，不读电脑时区作为游戏时区。国服采用已确认时间优先，日服时间推导仅进预测列；日服只排已知、常规或手工计划。未来视卡池可显示，不代表 P2 可以引入无掉落统计的活动。
2. 生成 `LedgerEntry(sourceKey, availableAt, currency, quantity, evidence, status, accountKey, scenarioId)`。从最新快照之后开始逐日展开登录、累计登录、周常、商店、活动、任务、羁绊等奖励，各规则按区服、时间、是否已领及所需条件判断。区分已到账、已确认日程、条件达成、个人假设；各层用开关汇总，现有余额只来自快照。重复来源按唯一键归并。
3. 奖励键如 `bond/<groupId>/<rank>`；用于卡池的条件收入必须有到达该等级的可靠时间上界。段横跨开池时刻且无法确认先后时只列潜力，不预先给该池。计划无具体完成时刻时使用所在时段结束作为保守边界；无边界时不计入某池预算。换快照后重建预测，实际等级过线的旧奖励作废。
4. 按计划消费时间、用户排序、稳定 ID 排序。同日多个池、跨日活动、同秒未知先后的收支都要测试。逐币种显示期初、新增、计划支出、可执行支出、缺口、期末；池间结余滚动。做不到的支出作为缺口，不借用下一池收入，不静默把免费石当付费石。
5. 反向调用 P4：选择卡池与目标短缺量，传入截止该池消费前的**规划窗口**、现有选择与资源预算，请求羁绊石优先候选。不是增加素材截止日期。只有用户采纳后才替换原计划；不要把本次候选收入又作为新一轮起始余额。

**验收**：合成初始免费石 100、呼符 2，A 池前可达条件收入 3，A 预算 60 石和 1 符；B 池前再到账 10 石，B 预算 60 石。含条件方案 A 结余 43 石和 1 符，B 可用 53 石、短缺 7；关闭条件收入后短缺 10。若新快照 A 池前是 103 石且已跨门槛，则不得再加 3 石。

### P3.04 抽卡模拟与多池预算

**落点**：`packages/quartz/lib/src/summon/`、`app/lib/features/summon/`。参考 [summonWithGuarantee / randomSummon][summon] 和 [GachaProbData][gacha-pool]。这些是行为参考，不是所有服务器、卡池和年代共用的完整规则。

1. `PoolRule` 含区服、池 ID、规则版本、有效期、卡表与权重、单次/整组支付、额外次数、保底规则与计数器范围、数据来源。目录未覆盖的机制须明确标为待补，禁止默用其他卡池。检查权重非负、总量和条件子池非空；按版本测试边界与取整。
2. `Scenario` 克隆 P3.03 预算，设置顺序、目标卡及数量、抽数/石/符限额、停抽条件和余额转入下一池策略。每个购买动作作为原子单位：先检查余额 → 扣对应币种 → 生成完整批次与保底结果 → 更新计数 → 判断停抽。整批中途达到目标不退部分费用，不能把模拟结果写成真实抽卡历史。
3. 将随机源注入每个抽样和洗牌步骤，不能只替换一次初始化。单次回放保存种子、算法版本、池表版本、计划和消费流水；多次试验按样本独立重建状态，汇总目标成功率、消费分布与到达下一池时的余额分位数。模拟频率与官方公布的单抽概率分别标注。
4. 从攒石页打开模拟，默认带入所选情景；采用模拟支出时只建立新预算修订。取消、重跑、切换账号不修改主账本。

**验收**：使用 100% 命中和 0% 命中的合成池验证支付与停抽；再测整批首抽命中、单次不足、保证触发前后、池间不共享计数及相同种子回放。通过后接 P4，先用可枚举的小样本验证预算没有重复计算。

### P4.101 首次请求必须从用户状态产生（存量修复）

**落点**：`app/lib/features/planner/planner_problem_assembler.dart`、`app/lib/shell/workspace_controller.dart`、`app/lib/shell/workspace_view.dart`、`app/lib/features/bond/bond_overview_view.dart`、`packages/bond/lib/src/candidate_segment.dart`。

1. 新增唯一生产组装器 `PlannerProblemAssembler.assemble`：从当前账号 P1 快照/目录事实、`MaterialDevelopmentState`（原始需求 + 对账剩余量 + 基线）、`EventScopeState` / `EventDropResolution`（已选活动、可刷关卡与真实掉率）、已加载羁绊概览与四类苹果、已保存 `BondTemplateState` 的模板/策略修订、真实活动时间窗，汇编成经 `OptimizerInputBuilder.compile` 严格校验的 `PlannerProblemContext`；不生成合成关卡、默认模板、演示预算或其他区服数据。
2. 控制器按账号保存生产组装结果与可解释诊断（`plannerAssemblyForAccount`），新建草稿带入当前已选活动与有效素材目标；已有草稿跟随正式活动/目标范围，保留自身预算/模式。活动、目标、快照、资料、羁绊模板变化标记失效并重算；用户显式锁由既有问题保留，不静默改写。活动页/素材页/羁绊页分别提供选择、需求与模板认可入口，请求因真实状态变化而改变，不只更新展示列表。
3. 手填目标保持 `requested = Q`（新增量），不按当前库存改写成补到；养成预填沿用 P2.02 的「先合并、再扣库存一次」，用户修改后的需求修订进入对账和请求。四类苹果库存按真实快照库存传入；AP 上限用于单枚恢复值，快照缺当前可用 AP 时记 0 自然 AP 并显式报缺项。模板必须 `approved=true`；缺目录、快照、统计、苹果、羁绊数据或合法编队均给明原因，不从其他服或演示数据补齐。
4. `CandidateSegmentGenerator` 不再把可选从者池/枚举组合先硬截为 12 个或前 24 个再验 Cost：默认枚举全部开放后排组合，在每个完整候选段上由 `FormationValidator` 校验固定从者、礼装实例、换人锚点、助战、Cost、共享羁绊与保管室约束；补充「前 24 个组合全部超 Cost、后续低费组合有解」反例。求解器本身不改。

**验收实测**：A10 探针从 `draftEvents=[] targets=0 problem=null status=waitingData` 修为 `draftEvents=[8001] targets=1 problem=Instance of 'PlannerProblemContext'`；新增生产控制器组装测试记录首次真实编译 `quest=910101 team=tpl_primary@3 templateApproved=true legalSegments=6 choices=6 issues=[current_ap_missing]`，并验证手填 100/改为 15、活动切换、模板撤回认可后候选清空与原因。`app` 新增 1/1 且 P4.05/P4.07/P3.02/P2.02 受影响 UI 回归 9/9，analyze 0；`bond` 新增 1/1 且全量 15/15，analyze 0。

### P4.102 联算、页面响应与隔离

**落点**：`app/lib/features/planner/planner_problem_assembler.dart`、`app/lib/features/planner/optimizer_workspace_evaluator.dart`、`app/lib/features/planner/planner_models.dart`、`app/lib/features/planner/planner_panels.dart`、`app/lib/shell/workspace_controller.dart`、`app/lib/shell/workspace_view.dart`、`app/lib/shell/workspace_models.dart`、`app/lib/features/bond/bond_template_state.dart`、`app/lib/features/bond/bond_overview_view.dart`。

1. 单一装配器现在遍历 `BondTemplateState.templates` 的每个已认可模板 × 区服有效统计关卡 × 用户开放后排/礼装候选，按关卡许可白名单（`approvedTemplatesByQuestId`）过滤后全部进入同一 `SolverRequest`，由后台 `QuickJsSolverWorker` 单次联合优化；不按关卡先分预算。账户模板列表、许可、锁与修订按 `AccountKey` 持久化在既有 Layer-3，`BondTemplateState` 兼容旧 `template` 字段并新增 `templates` 数组；羁绊页补足复制模板、选择编辑对象与逐关卡勾选许可的真实入口。
2. 自然 AP 取用户活动奖励配置的 `previewStartingNaturalAp`，同一真实起止时间窗的多个重叠活动合并为一个优化时间窗并只取一份自然 AP（冲突配置取较小值并报告）；`maxRuns` 上界按自然 AP + 四类真实苹果可恢复 AP 计算，避免只算苹果把合法三场方案截成两场。无圣晶石回体输入，苹果种类/库存/AP 上限仍来自账号快照；目标没有任何当前候选来源时写 `target_source_missing`。
3. 求解请求/结果写入真实后台戳（`solverRequestId/accountKey/snapshotId/planRevision/dataVersion/ruleVersion/inputHash`）供页面与证据核对；`RequestContext` 草稿签名纳入 `baseSnapshotId`。协调器取消/过期响应返回 `discarded`，控制器不写入；`_applyStaleCheckedResult` 同时核对账号、标签、requestId、当前草稿签名与快照；采纳仅接受与当前草稿/账号/快照匹配且带真实求解戳的可执行方案，草稿变化/自动范围变化清除已采纳标记。对比模式结果加 token 与请求版本检查，迟到结果不落入新草稿。
4. 草稿标识改为扫描已持久化标签后分配不冲突序号（`plan-N/draft-N`）；重启后新建不再与旧 `plan-1/draft-1` 撞号，两个草稿可分别重开、保留各自预算/模板/许可。
5. 页面结果增加苹果分种类消耗/返还与总使用、每段预计掉落（物品名）、目标未满足剩余量与原因（数据未齐 / 计算中 / 搜索未完成 / 已证明不可行 / 当前方案未覆盖）；冲突最接近缺口的物品也显示名称。`waitingData`（缺活动/目标/合法候选/窗口或仍在等待）与 `conflict`（真实求解 `infeasible` 证明不可行或 `unknown` 达上限）分开显示与禁止采纳。

**验收实测（合成但全走生产响应链）**：

| 变体 | 实际/期望 | 证据 |
|---|---|---|
| J0 | 3 个合法 choice 同送一次真实 QuickJS；A×T2×2、B×T1×1；毛苹果 80 + 窗自然 40 = 120 AP；黄金果实 2；有效羁绊 U=100、V=200（总 300）；`provenOptimal` | 页面预算/模板/结果测试 `P4.102 J0 requestChoices=3 steps=910101/T2x2,920201/主力周回编队x1 grossAppleAp=80 totalBond=300` |
| J1 | 页面上把苹果上限从 2 调到 1 后重新求解：`infeasible`、无方案、采纳禁用且旧采纳徽标消失，不复用 J0 | 同测试 J1 断言与 `planner_conflict_panel` |
| J2 | 仅快照净增后的重排留给 P4.103（本卡按要求不冒充完成） | — |
| J3 | 页面羁绊许可将 B 从 T1-only 改为 T2-only，A 与全部模板锁保持不变：A×T1×1、A×T2×1、B×T2×1；120 AP、黄金 2、总羁绊 300，`provenOptimal` | `P4.102 J3 steps=910101/主力周回编队x1,910101/T2x1,920201/T2x1 grossAppleAp=80 totalBond=300` |
| J4 | 页面取消活动 B：请求 selectedEvents=`[8001]`、choices=2 无 B；Y 仍在目标且 `target_source_missing:6502`；真实求解 `infeasible`；不可采纳；页面显示未满足/素材Y | `P4.102 J4 selected=[8001] choices=2 issues=[target_source_missing:6502] status=infeasible` |
| 数据未齐 | 清空所有活动后为 `waitingData`、无 conflict/payload，页面显示规划输入待补齐（`events_not_selected`），不误报已证明不可行 | 同测试末尾断言 |

隔离/迟到/重启实测：`P4.102 stale-guard tabs=[A计划:provenOptimal, A计划 副本 2:provenOptimal] A.request=4 B.request=3 workerSolveCalls=6`（切到 B、编辑 A、关闭 C 后释放迟到响应均不覆盖，迟到对比结果清零）；`P4.102 restart drafts=[plan-1/draft-1:旧草稿:budget7, plan-2/draft-2:新草稿:budget3, plan-3/draft-3:重启后新草稿:budget0]`，并验证重启后两模板/关卡许可仍在。

测试：`app` 全量 87/87（新增联算+隔离/重启 3 项；P4.05 四模式真实 QuickJS/P4.07/P3.02/P2.02 回归全过），analyze 0；`bond` 全量 15/15、analyze 0；`check.cjs` 44 步 ID / optimizer 26 / UI 3968 通过。仍未执行 Windows 原生 Release、干净机、真实账号和外部软件独立复验，不将其打勾。

### P4.103 进度与奖励幂等（A07、A09、S02）

**落点**：`app/lib/shell/workspace_controller.dart`、`packages/optimizer/lib/src/{replan,input_builder,models,validator,worker}.dart`、`packages/account/lib/src/{migrations,snapshot,store}.dart`、`app/lib/data/shell_repositories.dart`、`app/lib/features/planner/{planner_models,optimizer_workspace_evaluator}.dart`。

1. **执行进度台账身份**：`ExecutionProgressEvent` / `PlanExecutionEventRecord` 增加 `planRevision`、`actualChoiceId`、`applicableLockIds`；SQLite 迁移 v4（`accountStorageMigrationV4`）为既有 `plan_executions` 增列且保留旧数据。控制器 `recordActivePlanProgress` 从当前求解步骤解析实际 choice（支持显式 `actualChoiceId/choiceId` 或 `step_N`/步骤 quest/team/choice 匹配），只绑定真实覆盖该 choice 的用户锁；显式 `applicableLockIds` 可覆盖。`replanActiveTabFromLatestSnapshot` 用台账按锁净完成场次生成 `completedRunsByLockId`，重叠锁各获完整覆盖（例如 cAB 2 场同时 belongs lockA/lockB → 两锁各完成 2、剩余各 3），不把总场次分摊。撤销沿原事件的 revision/choice/locks 写负差额；重放同事件 key 幂等。控制器从 SQLite 自动水合台账，重启后进度、剩余锁保持；新规划修订号取持久化最大修订 +1，避免重开后撞 `account_plan_revisions` 唯一键。`ExecutionProgressLedger` 提供按 revision/step/choice/locks 聚合与按锁/choice 查询。
2. **素材目标 Q/B/S**：沿用 `DemandBuilder`（手填 Q 不扣库存；养成预填先合并后扣库存一次；显式编辑重设基线）与 `InventoryReconciler`（净增 `clamp(S−B,0,Q)`、剩余 `Q−净增`、负向回落不增加需求、缺失基线/当前库存保留 `DataMissing` 原因、预测不写账号）。J2 快照净增仅改剩余目标，Q 保持 2；重复导入相同库存不重复扣减。
3. **羁绊发石稳定 ID**：`SolverStoneMilestone` 增 `rewardId`，`OptimizerInputBuilder` 写入 `BondRewardRuleTable.rewardIdFor(group, rank)`（`bond/<组>/<等级>`）；schema validator 允许并校验该字段；JS 内核不依赖该附加身份。`ExecutionReplanEngine` 去重优先使用稳定 `rewardId`（旧合成请求无 ID 时保留兼容 fallback），不会按相对剩余点数猜等级，也不误删同组其他等级。控制器 `replanActiveTabFromLatestSnapshot` 默认合并显式 claimed、攒石层已采纳/确认的 `adoptedBondEvents.rewardId` 与快照已实际越过门槛的稳定 ID；储能层 `ProjectedBondRewardEvent.rewardId` 原本即组+等级。连续重排两次后已领等级不再预测，其他等级保留，重启后攒石记录仍生效。
4. **后台并发顺序**：修复 `SolverJobCoordinator` 并发 submit 时后提交者先 await cancel 导致旧提交覆盖 activeStamp 的竞态；加入提交代次，只有最新代次能启动/接受结果，旧代会话统一 staleDiscarded，使连续事件/模板/草稿变更只落最新结果。另修复无已选活动时 `setEventSelected(..., true)` 无法重新勾选有效统计活动的问题。

**验收实测**：

- `packages/optimizer` 新增台账测试：同事件重放幂等；cA 2 次仅 `lockA+lockOverlap` 各+2；cO 3 次 `lockB+lockOverlap`；按 revision/step/choice/locks 聚合正确；撤销后 `lockA=0、lockOverlap=3`。
- `app` 桌面/页面生产链：`P4.103 progress locks after-overlap={lockA: 3, lockB: 3} completed={lockA: 2, lockB: 2} aggregates=[r5/cAB/[lockA, lockB]:2]`；此前 A-only 2 次为 `remaining={lockA:3,lockB:5}`，重放仍 3/5，撤销 5/5；关闭并重开同一便携根后仍保留 2/0 完成、重放幂等、剩余 3/5 与目标 Q=100/remaining=100。
- 发石：`P4.103 reward stableIds=[bond/702/6, bond/702/7] firstDedup=[bond/702/6] remaining=[bond/702/7]`；重启后 `after-restart dedup=[bond/702/6] remaining=[bond/702/7] adopted=[bond/702/6]`。编译测试验证 rank6 差 8 点产 `bond/702/6` 且 rank7 不为误删；两次 replan 后仅 6 被去重、7 保留。
- **J0→J2**（合成原始分片→真实 QuickJS 联算，J0 详见 P4.102）：导入新库存快照 `snap-j2` 后 `targets={6501:1,6502:1}`、`steps=910101/T2×1,920201/主力周回编队×1`、`grossAppleAp=40`、黄金果实 1、总 AP=80、总有效羁绊=200；再导同库存快照 `snap-j2-repeat` 结果完全相同（不重复扣减，Q=2 保持，基线仍为首次 0）；实际值/预测值/剩余锁/发石记录分别由上述测试核对。

测试：`app` 全量 89/89、analyze 0；`packages/optimizer` Flutter 测试 24/24、analyze 0；`packages/account` 全量 26/26、analyze 0；`bond` 15/15；`check.cjs` 45 步 ID / optimizer 26 / UI 3968 通过。未执行 Windows Release/干净机/真实账号独立复验。

### P4.104 商店、苹果与奖励重放（A08）

**落点**：`packages/optimizer/lib/src/{reward_compiler,replay_verifier}.dart`、`app/lib/features/planner/{planner_models,planner_problem_assembler,optimizer_workspace_evaluator}.dart`、`app/lib/shell/workspace_controller.dart`。

1. **同货币商店完整合法分支**：`RewardCompiler.compileEventBranches` 不再只做贪心优先顺序，而按每个（剩余未领）购买槽位枚举目标购买量向量 0..可购上限（含混购、少买、不买），并对有多个已购项的向量枚举资金分配顺序。每笔在余额内的目标购买列为 `immediateShopItems/Apples/Purchases`；余额不足的目标副本转成共享货币 track 的不可分 `SolverReward` 门槛（首场追加需求 `max(1, price - leftover)`，后续累计），已购量与已领取 canonical ID 都先排除，签名按稳定排序去重；分支超出上限标记 `wasTruncated`。
2. **统一尺度比较**：`selectBestBranch` 支持按分支解析 `FixedScaleTable`（`scaleTableResolver`），对每个合法分支用同一原始目标剩余需求计算 immediate+求解增益的统一满足率，再按模式/gross/石/羁绊 tie-break；仅全部已枚举响应穷尽且未截断才给 `optimal`，截断/未知降级 `candidate/unknown`。
3. **正式组装与求值入口**：`PlannerProblemAssembler` 跨所选活动组合互斥分支（总分支上限32并报告截断），为每个分支编译独立 `CompiledSolverBundle`：按该分支 `trackIdByItemId` 重建 choice track 增量，immediate 商店素材从目标剩余需求扣除，immediate 商店苹果加入对应苹果 stock；`PlannerProblemContext.rewardBranches` 携带分支、bundle 与 choice→QuestProfile。`OptimizerWorkspaceEvaluator.evaluate` 对 >1 分支逐一调用真实求解器，统一选择最优分支，并用 `CashflowReplayVerifier` 复核；immediate 素材折算回基础尺度并入预测目标显示，payload 暴露 `rewardBranchId/Description、immediateShopItems/Apples、rewardBranchesEvaluated、rewardBranchWasTruncated、replayViolations`。重排时清除旧分支 bundle（由重排后的单请求继续），避免过时分支覆盖已修订进度。
4. **现金流逐步重放**：`CashflowReplayVerifier.verify` 新增：逐窗口进入执行 carryCap/自然 AP 记录与茶桶到期清理，茶使用必须取当前未过期桶（过期/无茶报 `tea unavailable or expired`）；运行时累计共享羁绊（截断至 verified remaining）并按权重/石门槛重放；检查总羁绊/加权羁绊/石与求解摘要一致；AP 守恒 `totalApSpent + endingAp + carryLoss == totalNaturalAp + grossAppleAp`；已用苹果 AP=报告 gross、返还苹果 AP=报告 returned AP；可选 `grossLimit` 检查；原每苹果库存/限额、掉落 raw-rational 漂移与零启动不借返还检查保留。报告新增 totalBond/weightedBond/stones。

**验收实测**：

- 组件：16 币、每件 8、两类各限购 2、无后续收入、各硬缺 1 件时枚举分支含 immediate `(1,1)` 且无 farming reward；统一比较选中 `{601:1,602:1}`、utility=1.0、status=optimal。10 币时任何分支 immediate 均不满足两类各 1，存在 mixed 的 immediate1 + 阈值6 farm reward 分支。独立暴力枚举三组不同单价/已购量/共享货币/已领 ordinal 的完整分支键集合与编译器完全一致。
- 现金流组件：携带茶（teaUntil=W2）在 W2 饮茶方案 `valid.isValid=true`；已过期（teaUntil=W1）被 W2 清理后报 `tea unavailable or expired`；0 自然 AP/0 苹果/0 茶启动却声称完成 1 场时报 `insufficient AP liquidity`。bond/苹果/AP 摘要守恒校验通过。
- **生产入口改变结果**：合成账号导入原始活动/关卡/掉落统计/商店 JSON（事件 8002，两件单价8、限购2、活动币16、两项硬缺各1、关卡不掉这两种素材），经正式 `refreshCatalog → Snapshot → EventScope → MaterialDemand → PlannerProblemAssembler → OptimizerWorkspaceEvaluator → 真实 QuickJS`：枚举并求解 `branches=12 evaluated=12`，首分支 `branch_1`（不买/目标未满足）不再作为结果，选中 `branch_5`，`status=provenOptimal`，`immediateItems={6502:1,6503:1}`，目标预测 `6502:1.0,6503:1.0`，`replayViolations=[]`（可选自然 AP 带来额外1场羁绊）；只修库不调用生产入口的情形已消除。

测试：`packages/optimizer` Flutter 测试 27/27、analyze 0；`app` 全量 90/90、analyze 0；`account` 26/26、`bond` 15/15（未改）；`check.cjs` 通过（45 步 ID / optimizer 26 Node 例 / UI 3968）。旧 `window_cashflow` 的 10 币分支数断言由完整最大化2分支更新为含少买/不买/混购的5合法分支（不放宽约束）。未执行 Windows Release/干净机/真实账号独立复验。

### P4.105 正式入口联测与批末交付复核

**落点**：`app/lib/shell/workspace_controller.dart`（真实 choice/旧结构发石身份兼容）、`packages/optimizer/lib/src/replan.dart`（旧无 rewardId 的羁绊石门槛兼容）、新增仓库回归 `app/test/account_planner_audit_test.dart`。

1. **A07 真实入口**：`recordActivePlanProgress(stepId:'A')` 当求解尚未完成/无步骤时，直接按请求中真实 choice ID 解析实际选择，再只绑定其适用锁；A/B 各5固定锁下给 A 记2次得 `{A:3,B:5}`，不因缺少显式 actualChoiceId 参数而漏记。
2. **A09 旧结构兼容**：新编译请求仍必须携带稳定 `bond/<组>/<等级>` rewardId；对旧请求缺 rewardId 的门槛，保留旧 key 兼容，并在同组已领 canonical ID 从6开始的连续等级时，按门槛顺序补认该身份，避免旧数据重排重复预测，同时不误删更高等级。新增的稳定 ID 编译→同步回归仍做主路径。
3. **批末回归固定**：将任务包提供的 A05、A07–A11 合成审计探针纳入仓库 `app/test/account_planner_audit_test.dart`（仅补类型/忽略 lint，不改断言）；其中 A05/A10/A11 走正式 catalog/import/account 报告入口，A07 走控制器重排入口，A08 走奖励编译器，A09 走重排去重。另有 P4.102–P4.104 的生产页面/依赖测试作为 J0–J4、截断与现金流基线。
4. **批末基线实测**：`check.cjs` PASS（47 步 ID、optimizer 26 Node 例、UI 3968）；`node packages/optimizer/demo.cjs` 离线样例输出（含 totalBond/weightedBond/stones/lockShortfall）正常退出；optimizer analyze0 + Flutter 27/27；app analyze0 + 全量 96/96（含新增审计6项）；account 26/26、bond 15/15 回归；P4.103 app/optimizer 测试与 P4.104 组件/生产入口测试均通过。J0–J4 实际对照与逐卡 SHA/验证范围、人工复验路径、未测边界见 `artifacts/P4.105/verification.md`。

**边界**：未测独立 Windows 主机/Release 实机、干净机、真实游戏账号、FGOCapture 外部软件、BBChannel/战斗模拟实机；本批目标不含上述外部验证，不将其标为已验。当前无发布阻塞（远端 main 与本地一致，收据齐全）。

### P4.201 草稿隔离与结果身份

**落点**：`app/lib/shell/workspace_controller.dart`、`workspace_models.dart`、`workspace_view.dart`、`app/lib/features/planner/{optimizer_workspace_evaluator,planner_input_identity}.dart`、新增回归 `app/test/features/p4_201_scope_snapshot_test.dart`。

1. **账号默认与草稿选择分离**：不再在每次求值时把账号活动范围覆盖到全部草稿；新草稿仅在创建时读取账号默认集合，已有草稿保留自己的 events 与预算。活动页、侧栏事件复选框和活动范围对话框统一写入当前有效草稿（`setEventSelected`/`setDraftEventSelected`/`updateActivePlanDraft`）；账号级 `selectedEventIds` 作为新草稿默认值并持久化。规划问题按所有草稿选择的并集编译候选，单草稿求值时再按其自身 events 过滤，两个草稿可同时保留不同活动/预算并跨 SQLite 重启保持。
2. **快照事实与目标基线分离**：求解前从当前账号快照刷新草稿 `baseSnapshotId` 与显示目标 `stock/remaining`；素材 `DemandLine.requested(Q)` 与 `baseStock(B)`/原始 `snapshotId` 不被重置，重复导入同库存不重复扣减。新快照后草稿、请求上下文、solver 响应与 stamp 均指向新快照。
3. **完整有效输入指纹**：新增纯 Dart `PlannerInputIdentity`，对 accountKey、planId、当前 snapshotId、草稿过滤后的完整 `SolverRequest`、`SolverOptions`、appleUnitAp、data/rule/plan revision、reward branches 计算规范化稳定哈希；结果载荷的 `solverInputHash` 使用该指纹，草稿 `effectiveInputHash` 持久化并参与 `computeInputSignature()`。结果落地、单段采纳、整案采纳都要重新核对当前快照、完整指纹、账号/草稿、数据/规则/计划修订与 payload；任一共享依赖变化（活动许可、模板修订、快照、目标、锁定、规则）立即清除该账号所有标签的采纳标记并令旧结果失效，非活动页切回时自动触发重算，迟到响应因指纹不符被丢弃。
4. **验收实测**：原始审计应用探针基线 `+2 -11`，修复后 `+6 -7`（R0/R4/R4b/R8/R9base/R10 通过；R1/R2/R3/R5/R6/R7/R9 归后续卡）。R4 第二页取消 B 不影响第一页；R4b 真实点击侧栏后草稿仅 A 且冲突不可采纳；R8 共享许可仅 T2 后 tab0 旧 T1 方案采纳失败，切回重算为 B×T2；R10 新快照后 `draftUsesNew/responseUsesNew/stampUsesNew=true`、苹果 80→40 AP；草稿隔离+SQLite 重启、CN/JP 同 ID 隔离回归均通过。仓库测试 `p4_201_scope_snapshot_test.dart` 5/5；app 全量 101/101、analyze 0。未执行 Release 实机/真实账号/外部软件验证。

### P4.202 时间窗、自然 AP 与苹果枚数预算

**落点**：`app/lib/features/planner/planner_problem_assembler.dart`、`planner_models.dart`、`optimizer_workspace_evaluator.dart`、`planner_input_identity.dart`、`packages/optimizer/src/sheba.js`、`packages/optimizer/lib/src/{models,worker,replay_verifier,independent_verifier,accelerator,conflict_explainer}.dart`、`adapters/solver_js/lib/src/quickjs_solver_worker.dart`、重新生成的 `adapters/js_host/assets/bundles/{sheba_optimizer.js,bundle_manifest.json}` 与 `adapters/js_host/lib/src/bundle_digests.dart`、新增回归 `app/test/features/p4_202_window_budget_test.dart` 与 Node 用例。

1. **原子时间窗与事件可用域**：不再按 `(start,end)` 精确相等把活动合并成整窗。对所有已选活动起止时间排序，相邻边界切出原子区间；每个区间只记录真实覆盖它的活动，候选变体仅生成在该活动开放的各原子段。共享至少一个开放活动且首尾相接的连续原子区间属于同一重叠连通分量，仅在分量首段注入一份自然 AP（分量内配置不一致取较小值并报告 `window_natural_ap_conflict`），后续段 `ap=0`，余额由求解器按顺序结转；相邻但无共享活动、以及不相交活动各自成为新分量并按自身配置注入。R1 同起异尾得到 `[40,0]`，1 枚 40 AP 金苹果只能到 80 AP，三场 120 AP 判冲突不可采纳；部分相交/包含为 `[40,0,0]`，相邻/不相交均为 `[40,40]`。
2. **缺 `actMax` 不再伪造 140**：快照缺有效 `actMax` 时保留 `missing_act_max`，不构造含假设面额的确定方案。黄金/白银果实的恢复量依赖 `actMax`，从 `appleBudgets`、奖励分支的 `apples` 返还和 `immediateShopApples` 中排除，并把任何被排除的正库存/收益及受限状态写入 `PlannerProblemContext.restrictedByMissingActMax`（参与完整输入指纹）。若受限模型无解，评估返回 `waitingData`（不显示可采纳冲突方案）；若自然 AP、青铜 40、赤铜 10 等固定面额资源仍有解，可计算并允许采纳，但结果降级 `candidate/currentBest`、不宣称最优。未知库存不作为零来宣称已证明；无返还预支、无圣晶石回体。
3. **“枚”预算按实际消耗枚数统一约束**：`SolverOptions` 新增可选 `appleCountLimit`（跨所有苹果种类的全局毛消耗实际枚数上限，默认不限）。`sheba.js` 支付栈追踪 `count`，达到上限不再添加苹果；重放验证器、独立 Dart 穷举器同步检查总枚数，加速器在该约束下禁用会改变枚数含义的批量/苹果打包，`ConflictExplainer` 的理论可用 AP 上界按枚数上限取最高面额组合。
4. **曲线、比较、正式求解与重排口径一致**：预算标签含“枚”时 `PlannerInputIdentity.optionsForDraft` 只设 `appleCountLimit=budgetUnits` 不设 `grossLimit`；`SolverCurveRequest.budgetIsAppleCount` 让 QuickJS 曲线上每个格点覆写 `appleCountLimit` 而非 `grossLimit`；缓存键区分枚数轴/AP 轴。标签为 `AP` 时预算直接作为毛 AP，不再乘以金苹果面额。`actualSpent/remainingBudget` 在枚数预算下按 `apples` 总数计算，AP 预算按 `grossAppleAp`；求解结果仍保留 `grossAppleAp/netAppleAp`、每类 `applesUsed/returned`、库存/预留/分类上限及投入、返还与净额逐项守恒，重放对总枚数、毛 AP 与四类资源分别校验。R7：`actMax=80`、仅两枚银苹果各 40、自然 40、预算 1 枚时三场需 120 判冲突不可采纳；预算 2 枚时 `silver=2,gross=80,returned=0`，曲线 1 枚点也无方案。预算 0 枚不消耗苹果。
5. **验收实测**：新增仓库回归 `p4_202_window_budget_test.dart` 4/4（复制到基线为 0/4）；app 全量 105/105、app analyze 0；optimizer Dart 27/27、Node 26/26（新增跨种类枚数/曲线用例）、optimizer analyze 0；`node docs/handoff/ops/check.cjs` 通过（27 Node 例、48 step IDs、3968 UI 样例）。原始审计应用探针由基线 `+2 -11`、P4.201 后 `+6 -7` 修到 `+9 -3`：本卡 R1/R3/R7 通过；剩余 R2（P4.203）、R6（P4.206）、R9（P4.204）。未执行 Release 实机/真实账号/外部软件验证。

### P4.203 关卡模板许可空集与跨页失效

**落点**：`app/lib/shell/workspace_controller.dart`、`app/lib/features/bond/bond_overview_view.dart`、`app/lib/features/planner/planner_problem_assembler.dart`、新增回归 `app/test/features/p4_203_template_permission_test.dart`。

1. **三态许可语义**：`approvedTemplatesByQuestId` 中**缺失该关卡键**＝旧存档/未配置，默认允许所有 `approved=true` 且适用该关卡的模板；**存在显式空列表 `[]`**＝用户取消该关卡全部模板许可，不允许任何模板；**存在非空列表**＝白名单子集（支持裸 `templateId` 或精确 `templateId@revision`）。`setQuestApprovedTemplates` 始终写入排序后的列表（空集合写 `[]`，不再删除键）；`EventScopeState.toInputsJson/fromInputsJson` 原样保留存在的空列表并在 SQLite 重启后恢复。
2. **真页面与空集恢复**：`bond_overview_view.dart` 以 `rawAllowed != null` 判定已配置，仅 `approved` 模板可显示选中/可交互；显式空集时该关全部许可 FilterChip 均未选中，不静默勾回其它 approved 模板。点击取消最后一支写回空列表，候选为 0；重新点击该模板写回 `{templateId}` 并恢复候选。
3. **组装器与采纳阻断**：`PlannerProblemAssembler` 对 `approvedList != null` 一律按白名单过滤（含空列表），空列表记录 `template_not_approved_for_quest` 并说明显式取消全部模板，候选为空；无硬目标来源时问题无解，评估不得给出可采纳旧方案。模板撤销认可（`approved=false`）、修订后 `@旧revision` 失配、模板重置删除后残留白名单，均不会回退或借用其它模板；裸 id 白名单继续允许该模板后续修订，符合既有许可契约。模板/范围变更经 `_recomputeBondOverview`/`_recomputeEventDrops` → `_markAutoPlannerDirty` 立即清除该账号所有标签的整案与分段采纳并触发当前页重算，非活动页切回按 P4.201 完整指纹过期重算。
4. **验收实测**：新增回归 `p4_203_template_permission_test.dart` 4/4（真页面取消最后 T1 后 T1/T2 均未选中、B 候选 0、不可采纳，重勾恢复；显式空集 SQLite 重启后仍阻断；缺失键旧存档默认语义保持；修订 token 失配、撤销/恢复认可、双标签切换与重置删除不回退）。复制到基线为 1/4（三项许可修复用例失败）；app 全量 109/109、app analyze 0；原始审计应用探针由 P4.202 后 `+9 -3` 修到 `+10 -2`：R2 通过（取消唯一 T1 后 `Bchoices=0`、`T1selected=false T2selected=false`），剩余 R6（P4.206）、R9（P4.204）。未执行 Release 实机/真实账号/外部软件；未新增模板删除按钮，只验证重置删除后残留许可不回退。

### P4.204 羁绊候选正确性与规模性能

**落点**：`packages/bond/lib/src/candidate_segment.dart`、`app/lib/features/planner/{planner_models,planner_problem_assembler,planner_input_identity,optimizer_workspace_evaluator}.dart`、`app/lib/shell/workspace_controller.dart`、`app/lib/features/bond/bond_overview_view.dart`、新增回归 `packages/bond/test/p4_204_candidate_exact_test.dart` 与 `app/test/features/p4_204_truncation_test.dart`。

1. **安全剪枝（R9）**：`filterParetoUndominated` 不再用当前单场总羁绊/石/掉落/Cost 跨不同阵容直接删候选。只有未来等价类（questRef、完整有序 `formationFingerprint`、茶批次与倍率、有效/溢出 `bondByGroup` 完整向量、边界类型/剩余场次/触发者/触发等级）内部才做严格支配；跨 beneficiary 组、剩余空间、目标权重、等级/石门槛、礼装实例和真实换队身份全部保留，交给离散求解器按账号真实剩余上限与权重求解。U/V 同场收益 100 但余量 100/200、Cost 1/2 两个候选均保留；R9 从只留 U 得 `bond=100` 修复为 U 一场 + V 两场达到 300，两关 `remainingChoices=4`。
2. **共享羁绊组与合法性边界**：`_buildSegment` 先按 `bondGroupId` 汇总成员数量再计算每场增益 `perServantGain * memberCount`，统一按该组有效剩余空间裁剪并用组级增益推进等级边界，核心溢出单独记录；个人目标取成员/组约束最小值。固定槽/助战/明确留空/换人锚点、保管室排除、重复从者、Cost、职业限制、礼装锁、实例级 MLB/非 MLB 库存、公开过期茶与零收益不耗茶均继续由原校验/生成路径执行，未以任意 Top-K 或缩池替代。
3. **流式与复用**：移除 `adjustableCombos` 全量列表，改为递归流式枚举直接处理成员组合；按“活跃自由礼装槽几何 + 剩余 CE COST 预算”缓存并复用 CE loadout 子问题。为保证“前 24 全非法后续有解”，超预算组合仍调用 validator 产出 `formation.cost_exceeded` 进入 diagnostics，不提前静默丢弃。
4. **显式资源护栏与截断贯穿**：新增可选 `maxCombinations`/`maxCandidateSegments`/`shouldCancel`，结果新增 `truncated`/`truncationReason`（含既有 `maxCandidateServantsPool` 的 `servant_pool_limit`）。自动组装与羁绊预览显式设置 8192 组合/8192 候选段护栏，截断写入 `candidate_generation_truncated` 问题/`PlannerProblemContext.candidateGenerationTruncated` 并进入完整指纹；评估器对截断有解把 `optimal` 降级 `candidate/currentBest`、`isExhaustive=false`，截断无解返回 `waitingData` 而非证明冲突，奖励分支同步；控制器预览结果在 `bond_overview_view.dart` 展示 `bond_candidate_truncated_notice`。取消回调返回 `cancelled` 截断，调用方不得当完备证明；求解/重放继续按实际请求约束逐场复核。
5. **验收实测**：`p4_204_candidate_exact_test.dart` 6/6（U/V、共享组 200/5 场、独立小规模穷举 cost/storage/required/excluded/full、池/组合/段/取消四种截断、礼装锁/单份实例、n=60 四槽护栏 128 候选 20ms）；bond 全量 21/21、analyze 0；`p4_204_truncation_test.dart` 1/1、app 全量 110/110、analyze 0；原始审计应用探针 `+11 -1`：R9/R9base 通过（`bond=300`），剩余仅 R6（P4.206）。同环境审计性能探针 n=10/14/18/22 候选数 210/1001/3060/7315 不变，wallMs `99/331/1784/10072` → `52/75/92/116`（单次本机对照，不作跨机器门槛）；n=60 四槽护栏 20ms/128 候选/`combination_limit`。未执行 Release 实机/真实账号/外部软件，未单独测峰值内存。

### P4.205 商店分支重排与现金流回放

**落点**：`app/lib/shell/workspace_controller.dart`、`app/lib/features/planner/{planner_problem_assembler,optimizer_workspace_evaluator,planner_models}.dart`、`packages/optimizer/lib/src/replay_verifier.dart`、新增回归 `app/test/features/p4_205_shop_replan_replay_test.dart`、`app/test/features/p4_205_replay_evaluator_test.dart` 与 `packages/optimizer/test/window_cashflow_test.dart` 追加用例。

1. **重排不再固定首支/清空分支（R5）**：`replanActiveTabFromLatestSnapshot` 对自动规划账号通过 `_AutoReplanAssemblyOverlay` 把 `ExecutionReplanEngine` 的最新 `nextRevision`、快照 ID、显式库存覆盖、已领奖励、剩余需求与 `replannedRequest.locks` 传回生产 assembler，从最新活动基线重新编译全部互斥商店/抽箱分支与 bundle；手动问题仍走原有请求重排。`PlannerProblemAssembler` 支持 `remainingNeedOverrideByItemId` / `alreadyClaimedBondRewardIds` 并始终保留至少一个编译分支（单分支也有完整 bundle）；`buildEventRewardPreview` 支持显式库存覆盖（在配置基线之后生效）与 `preClaimedRewardIds`，已购次数/已领 ordinal/不同货币命名空间由原基线编译路径执行。
2. **整案和逐场回放**：`CashflowReplayVerifier.verify` 支持 `requestOverride`，除整案守恒/材料/苹果/羁绊/奖励唯一领取/茶过期/不可借未来 AP 外，逐 `steps[i].after` 核对 runs、usedAp、gross/net AppleAp、leftAp、各苹果使用与返还、材料、有效羁绊总值/权重/圣石；整案补苹果使用表核对。单分支也执行回放，多分支在比较前逐支回放。
3. **无效回放降级与采纳护栏**：多分支先剔除违规分支；仍有合法备选时只在合法分支间比较，因无效/截断证据存在强制 `candidate` 且 payload `rewardBranchWasTruncated=true`；全部无效返回 `waitingData` + `optimizer.replay_invalid` 明确失败原因（`nextAction` 说明不代表已证明无解）；单分支违规同样不可采纳。`PlannerSolverPayload.canAdopt => hasPlan && replayViolations.isEmpty`；截断分支空间无可行解返回 waitingData 不冒充 conflict/infeasible；单分支保留编译 bundle 确保缩放/查询表可精确回放，手工无 bundle 时保留 AP/苹果/茶/奖励/羁绊回放而不伪造材料缩放。
4. **验收实测**：原始 R5 探针通过（12 分支、选中 branch_5、`immediateItems={6502:1,6503:1}`；`AUDIT R5 before={6502:1,6503:1} after={6502:1,6503:1} branchesAfter=12 status=provenOptimal`）；`p4_205_shop_replan_replay_test.dart` 2/2（R5 同输入连续重排两次仍各买一件；10 币/已购量/重复领取两次/最新消费余额覆盖无超支、无零分支）；`p4_205_replay_evaluator_test.dart` 4/4（单分支违规、多分支剔除违规选合法备选、全部违规、截断不证明不可行）；optimizer 真实 Node 正例 + 逐场故障注入通过、全量 28/28、analyze 0；app 全量 116/116、analyze 0；审计探针 `+11 -1`（R5 通过，仅余 R6 归 P4.206）。未执行 Release 实机/真实账号/外部软件，未新增独立双活动不同货币应用级用例。

### P4.206 执行进度、分步记录与次数锁

**落点**：`app/lib/shell/workspace_controller.dart`、`app/lib/features/planner/planner_panels.dart`、`app/lib/shell/workspace_view.dart`、新增回归 `app/test/features/p4_206_progress_test.dart`。

1. **持久唯一操作标识（R6 根因）**：`_hydrateExecutionLedger` 恢复已持久化事件 ID 的最大尾部序号；`allocateExecutionOperationId()` 与默认 `recordActivePlanProgress()` 使用单调递增 `exec_<n>`，显式传入的标识也推进序号；跨重启新操作不再与旧 `exec_1` 碰撞。`recordActivePlanProgress` 支持 `operationId`（与 `eventId` 同标识，不一致返回 false）；重试同一操作传同标识由 SQLite `(accountKey,planId,stepId,eventId)` 唯一去重拦截且不可关闭，新操作生成新标识。
2. **正式页面显式表单**：`PlannerExecutionReplanPanel` 改为 StatefulWidget，展示实际计划修订下拉、实际步骤下拉（无 payload 步骤时提供文本）、实际队伍/变体下拉、实际场次输入与相应次数锁复选框（默认按所选队伍/变体覆盖勾选，可显式调整）。原有 `planner_record_progress_button` 仍为正式入口，但提交所选 planRevision/stepId/actualChoiceId/teamId/runsDelta/applicableLockIds，不再无条件写 `step_0`。表单异常时保留同一 operation id 供重试；表单修改视为新操作。面板通过 `PlannerProgressSubmission` 与控制器交互；`workspace_view` 接入当前 solver 步骤、锁与分配器。
3. **记录/重排边界**：事件持久化实际修订、步骤、队伍变体、场次与覆盖锁；进度只写 Layer-3 台账并重排（保留 P4.205 全部分支重建与回放护栏），不改写 Layer-2 快照库存/苹果/奖励或用户目标量。重叠锁按真实覆盖把整场同时计入所有覆盖锁；目标剩余量仍由快照/基线公式重算。
4. **验收实测**：`p4_206_progress_test.dart` 3/3：正式页面记录 1 次→保存→销毁依赖→重开同一临时库同一计划→再点记录累计 2；同事件重试仍 2；撤销回 1；事件 ID 不重复；进度重排保留商店分支与快照库存 16。显式选择 v2、第 2 个实际步骤/队伍、2 场及对应锁，落库字段正确且非 `step_0`。A/B 各锁 5：A 记 2 后剩余 3/5、重放仍 3/5、撤销 5/5；现有 P4.103 重叠锁 cAB 2 场同时计 A/B 各 2 及目标量 100→75→75 回归通过。app 全量 119/119、analyze 0；原始审计探针 `+12 -0` 全通过（`AUDIT R6 before closing accepted=true completed=1` → `after restart samePlan=true accepted=true completed=2 status=provenOptimal`）。未执行 Release 实机/真实账号；未新增“分配操作 ID 后尚未落库即崩溃”的数据库预留表。

### P4.207 独立验收与收口

**范围**：不新增生产特例；以最终 HEAD 运行完整接受矩阵并记录证据。

- **J0–J4 独立核算对照**：`p4_102_joint_planning_ui_test.dart` 生产依赖+真实 QuickJS 页面路径输出 J0 `910101/T2×2 + 920201/主力周回编队×1`（120 AP、2 苹果、总羁绊300）；J1 1 枚苹果上限 conflict/infeasible；J4 取消活动 B 后仅 A、`target_source_missing:6502`、不可采纳；J3 许可改 T2 后 `A×T1 + A×T2 + B×T2`（120 AP、2 苹果、总羁绊300）；J2 两次相同新快照保持目标 `X=1,Y=1`、两关各1场、80 AP、1 枚苹果、总羁绊200。
- **全量回归**：app analyze 0、app 119/119；contracts/game_data/account/material/bond/optimizer/battle/quartz/script 九包 analyze 全 0、合计 150/150；node `docs/handoff/ops/check.cjs` 与 `packages/optimizer/demo.cjs` 均退出 0。
- **审计 overlay**：隔离副本同步 HEAD 后 `ds_probe_test.dart` + `ds_shop_probe_test.dart` 13/13 全通过（R0–R10 含 R4b/R9base，R5/R6/R9 反例均转绿）；`ds_bounded_probe_test.dart` 1/1，候选数 210/1001/3060/7315 不变，wallMs 45/68/86/117 对基线 99/331/1784/10072（单机对照）。P7.03 取消回收 3.38ms。
- **未测声明**：Release 实机、真实账号、干净机、BBChannel/外部软件、跨机性能门槛未验证；未新增单一文件选择器串联全部 J0–J4 的合并脚本（导入预览确认与生产规划/重排分别有生产页面测试，J2 快照通过 AccountStore 注入）。完整矩阵见 `artifacts/P4.207/verification.md`。

### P4.301 草稿独立编译与资源隔离

**范围**：只修账号与联合规划的草稿问题编译；保留 P4.201 的快照/草稿指纹与 P4.204/P4.205 的候选/分支回放语义。

1. 移除 `WorkspaceController._selectedEventIdsForPlanning` 跨标签并集；一个草稿就是一个独立问题。新增 `_ensureDraftAssembly(accountKey, planId, draft)`：先取该草稿 `draft.events` 的实际选择（空草稿才回退账号 scope 默认值），再以该选择调用生产 `PlannerProblemAssembler.assemble` 重新编译时间窗、初始 AP、合法关卡/模板候选、商店/奖励分支、货币轨道、奖励、目标剩余量、次数锁与回放 bundle；账号仅共享不可变快照/图鉴/原始统计/已认可模板等事实。
2. `_draftAssembliesByPlanId` 以草稿选择签名 + 事实纪元 `_plannerFactsEpoch` 缓存；任何共享事实变更经 `_markAutoPlannerDirty` 递增纪元并清发布装配，标签开关/换序改选择签名，均强制重编译。重排 overlay 仍保留同草稿 `locks/planRevision/userLocks/scriptAttachments`。
3. `OptimizerWorkspaceEvaluator` 的 problem provider 改为按 `context.planId` 取该草稿装配；`_evaluateTab` 先编译再计算 `PlannerInputIdentity.fingerprint`；`plannerProblemForAccount`、`_currentEffectiveInputHash`、`_isEvaluationCurrentForTab`、`recordActivePlanProgress`、`replanActiveTabFromLatestSnapshot` 全部读取活动草稿的独立问题。手工 `setPlannerProblemForAccount` 仅保留给旧组件定位测试。
4. **验收实测**：原始 S 组探针在隔离副本同步当前修复后 S0/S1/S3base/S3 全绿（S1 第二草稿 `selected=[8001] conflict shopItems={} branches=1 canAdopt=false`；S3 Aalone `windows=[40] Bchoices=0 provenOptimal gross=40 bond=200`）；新增长期回归 `p4_301_draft_isolation_test.dart` 2/2（基线副本 0/2），覆盖 B-only 与 A-only 草稿的窗口 AP/choices/商店分支/轨道/可采纳性隔离、标签开关、事件换序 canonical 不变、共享许可收紧与恢复、共享库存变化、显式空集、同原始货币 ID 的 B/C 商店轨道隔离、关闭重启重编译；既有规划回归 11 文件 + 本卡 31/31 通过；app analyze 0。证据 `artifacts/P4.301/verification.md`。

### P4.302 活动时间窗口与苹果预算同步

**范围**：默认规划时点、活动/关卡阶段窗口剪裁与草稿预算范围同步；保留 R1/R3/R7 时窗/缺上限/枚数约束与 P4.301 草稿独立编译。

1. `WorkspaceController` 新增 `_effectiveEventEvaluationTimeUtc = 显式时钟 ?? 快照 serverAtUtc ?? 快照 importedAtUtc ?? 当前 UTC`；`_resolveEventDropResolution`、装配 `runAtUtc`、`PlannerProblemContext.evaluationTimeUtc` 与 `PlannerInputIdentity.fingerprint`（v3）统一用该时点，null 不再放开历史。
2. `EventScopeFilter.futureFarmingInterval(window, quest, atUtc)`：事件 `[farmingStart,farmingEnd)` 需 `farmingEnd > asOf`（临界秒 end==asOf 已结束）；关卡有效区间取事件窗与关卡 `openedAtUtc/closedAtUtc` 交集后与 `[asOf,∞)` 相交，正时长才准入。已知未来活动/未来阶段允许规划；过期活动、仅兑换期（farming end ≤ asOf < shopClose）与已关闭关卡阶段排除；`EventDropEngine` 保持 exchange-only 视图。
3. `PlannerProblemAssembler.assemble`：活动剩余窗起点 `max(start, asOf)`；将事件剩余窗与每个合格关卡阶段有效区间并入切点；原子区间仅保留至少一个阶段覆盖者；`activeProfileKeys` 决定各关卡可用窗口/choices（同事件阶段间空档不生成假窗）；自然 AP 仍按共享活动连通分量首窗注入一次，不重复赠送；`windowDateUtcById` 为剩余窗口起点。
4. `_refreshDraftForEvaluation`：非手工草稿且存在活动快照的“枚”预算，`maxBudgetUnits` 随实时库存 = 四类苹果合计；库存增长只抬高上限、不改已选 `budgetUnits`；库存缩至低于已选时夹紧到新上限；无快照不臆造范围。加/减按钮与滑条沿用该上限自动启用/禁用。
5. `QuickJsHost` 对已 SHA-256 验证的默认内置脚本按 asset id 缓存（仅默认 bundle/rootBundle 路径），避免取消重建 worker 时重复读取 rootBundle 资产挂起；自定义 loader/bundle 与篡改资产仍重新校验并拒绝。
6. **验收实测**：原始 S9 探针通过（无 setter：`productionClock=2026-12-05T00:00:00Z eligible=0 adopted=false status=waitingData`；显式同刻 eligible=0）；原始 S7 探针通过（`stock=[5,0,0,0] oldMax=2 newMax=5 selected=2 incrementEnabled=true`）；新增 `p4_302_time_and_budget_test.dart` 4/4（基线 0/4，红为业务断言）：过期/仅兑换/未来活动/阶段切窗 `ap=[40,0]`/临界秒/跨午夜/CN-JP 区服窗、2→5 不改已选、0→有、混合果、减少夹紧、保存重启；既有规划回归+301+302 共 40/40；app analyze 0；game_data 15/15+analyze 0；material 18/18+analyze 0（两处旧“未来窗开始前不可规划”断言按新契约更新）；optimizer Dart 28/28+analyze 0；solver_js 3/3；js_host 4/4+analyze 0。证据 `artifacts/P4.302/verification.md`。

### P4.303 主求解、模式对比与回放语义统一

**范围**：`OptimizerWorkspaceEvaluator` 主求值、`evaluateModeForComparison`、预算曲线共享同一求解/回放/分支选择/受限语义；不改变求解器与奖励编译器本身。

1. 新增 `_resolveSolve`：`_resolveRewardBranches`（多分支）与单支/手工路径。逐支 `filterRequestForDraft → coordinator.submitSolve`（stamp/stale/canceled 判定）→ 有方案逐支 `CashflowReplayVerifier.verify`（bundle、分支 `questProfilesByChoiceId`、`grossLimit/appleCountLimit`）→ **违规分支在排名前剔除** → `RewardCompiler.selectBestBranch(wasTruncated: rewardBranchesTruncated || 有剔除)` 统一排名并降级 `candidate`；仅胜者进入 `_includeImmediateRewardsInPlan`。全空时：有违规→`replay_invalid`；受限/截断/`unknown`→`waitingData`；否则 `infeasible` 冲突（`ConflictExplainer` 仅非多支路径）。
2. 单支/手工路径用题目 `problem.request`（非分支 bundle 的旧请求）；有方案即回放（无分支用 verification-only bundle），违规不产出方案/不可采纳。
3. `_ensureAuxCoordinator`：对比与曲线走独立辅助协调器；生产独占惰性 `QuickJsSolverWorker`（单 host 串行），注入测试 worker 共享；`cancelActive`/`dispose` 覆盖主与辅助。
4. `evaluateModeForComparison` 仅替换 `SolverOptions.mode`（保留其他权重/预算限制），调用 `_resolveSolve` 后用 `_buildEvaluationResult → payload.toComparisonSnapshot(label)`，与直接同模式主评估字段一致；无方案/等待→全零 `hasPlan=false`；违规→`solverStatus='replay_invalid'`；被覆盖→null。
5. 曲线：`_computeUnifiedCurve` 逐预算格点调用 `_resolveSolve`（同模式同回放，回放失败/不可行格点记零）；缓存键 `_curveInputIdentity`（数据/规则版本、revision、规划时点、请求、分支身份/immediate、截断标志）+ 模式/权重/轴/网格；多分支主评估暂不计算曲线（不做虚假可行结论），多分支/惰性曲线归 P4.304。删除旧 `_mapCurvePoints` 与 `_evaluateRewardBranches`。
6. **验收实测**：`review_shop_test.dart` S0/S1/S2 全过（S2 `original/sameModeDirect: provenOptimal {6502:1,6503:1} branches=12 canAdopt=true`，`comparison=optimal hasPlan=true`；S1 第二草稿 conflict；S0 conflict）；新增 `p4_303_unified_solve_test.dart` 3/3（基线副本 0/3）：16 币四模式主=对比全字段一致且各买 1；10 币无兑换来源时四模式主/对比均无方案且曲线不出现正产出；少买/重复购/不买三场景主=对比；回放违规分支剔除、全违规 `replay_invalid` 不入方案/对比/曲线、单支违规、`rewardBranchesTruncated` 双方均 `candidate`；规划回归 17 文件（含 301/302/303）43/43；app analyze 0。

### P4.304 S8 端到端性能与最优性

**范围**：按 DESIGN 第二节先分段测量后优化；保持候选集合、求解结果、回放门槛与截断诚实，不改固定截断/超时/合法变体。

1. **JS 安全终态检查**（`packages/optimizer/src/sheba.js`）：预计算 `variantWindows`；每个状态在遍历 variants 前按窗口检查剩余可扩展性（当前窗 `s.turn < periods[w].count` 或未来窗 `enter(s,w)` 非空且可跑）；无可用窗口即跳过该状态。S8 n=24 去除约 6700 万次终态×全变体无效检查；`visited=8193` 不变，结果一致。
2. **JS 热路径**：`int()` 仅在失败时拼错误消息；`key(s)` 手写整数向量 `join` + JSON 引号 setup（替代嵌套 `JSON.stringify`）；`sumVec/dot/apply` 用 for 循环内联安全检查。内嵌 bundle/manifest/摘要已用 `build_bundles.cjs` 重建，Node 与 QuickJS 对照测试通过。
3. **Dart 身份/序列化复用**：`SolverRequest.toCanonicalJson` Expando 缓存；`filterRequestForDraft` 选择未变时返回原对象；`PlannerInputIdentity.fingerprint` 直接对 canonical 字符串构建信封 + 快速 64-bit 哈希（v4）；evaluator 探针/曲线键复用快速哈希；`OptimizerInputBuilder` 恒等奖励分支复用 base bundle（`PlannerProblemAssembler.compileRewardBranch`）。
4. **首方案优先、曲线惰性**：小问题（choices ≤ 2000 且 rewardBranches ≤ 1）内联曲线保持确定性；大候选只求当前预算并立即回传首方案，控制器在应用后 `_attachLazyCurve` 用独立曲线协调器/worker 计算，按 activeRequestId/stamp/inputHash 校验后 `withCurve` 合并；新评估 `cancelCurveActive()` 取消旧曲线；当前预算格点复用已回放主结果；被取消/取代的格点返回 null 不入缓存。
5. **实测（同宿主，最终 `p4_304_scale_test.dart` / `p4304-targeted.log`）**：
   - S8 n=12：首方案 333ms（首次）/117–139ms（三次热跑），draft 调用 32–194ms，对比 83–121ms；`provenOptimal`、1 场 40AP、0 苹果、羁绊 400。
   - S8 n=24：修前新建 4260ms、107.658s 仍 computing；修后 draft 553–742ms、首方案 2184–2506ms、对比 1618–1701ms（首次+三次热跑均得合法 1 场 40AP 0 苹果方案）；8192 候选 truncated → `currentBest/candidate` 不伪证 optimal，对比同样非 optimal；RSS 实测 278→468MiB 范围。
   - 100 人压力：8192 候选 truncated；draft 639ms；立即改 mode 取消并重算累计 5851ms；再改 AP 预算并延迟曲线累计 17333ms；`candidate`、runs=1；切走并丢弃新草稿不复活、迟到结果不覆盖、最终签名与当前草稿一致；RSS 289→375MiB。
6. **回归**：Node optimizer+windows 27/27（含 120 seeded 独立整数穷举）；Dart optimizer 28/28、solver_js 3/3、js_host 4/4；app 规划回归 18 文件 45/45；app analyze 0。未新增 S8 专门的第二窗口/返还/锁/CE/低 Cost/R9 变体端到端用例（由既有 optimizer 套件覆盖），未测真实账号/Release/实机。证据 `artifacts/P4.304/verification.md`。

### P4.305 分段展示实际后排从者/礼装配置（S4）

**范围**：纯展示与配置身份携带；求解/回放/候选生成语义未改。

1. 模型：`PlannerFormationSlotState`（slotIndex、roleCode/Label、实际 servantId/Name、ceId/Name、ceIsMlb、ceIsSupport）、`PlannerChoiceFormation`（templateId/revision/name、slots、formationFingerprint）、`PlannerFormationChange`（槽位旧→新从者/礼装及满破/助战差异）；`PlannerStepBreakdown` 增 `formation`/`formationChanges`；`PlannerProblemContext.choiceFormationById`。
2. 装配：`PlannerProblemAssembler` 以候选段 `choiceId` 为键，从 `CandidateSegment.members`（6 槽）、`ceInstances`（CePlacement）与模板 `TeamSlotSpec.role` 构造真实槽位/礼装配置，名称取 `catalog.servantsById`/`craftEssencesById`。
3. 求值：`_deriveStepBreakdowns` 用 `problem.choiceFormationById[choiceId]` 取当段配置，并对相邻段比较从者身份（含实例 ID，区分同名）与礼装（ID/名称/满破/助战/有无）；首段不产生 diff，后续无变化为空；不读 `bondDeltas` 推断配置，满羁绊固定从者仍保留在 formation 中。
4. UI：`_StepDetailTile` 新增 `planner_step_formation_<index>` Text：首段显示实际配置（模板名/修订）、非固定槽位实际从者 `名（#ID）`、角色与礼装、固定槽位实际礼装（不重复列出固定前排成员）；后续显示 `换人 · 位置…`、`礼装变化 · 位置…`；无变化显示 `沿用上一步配置（无换人、无礼装变化）`。关卡/模板/场次/苹果/收益保持原控件。
5. **验收实测**：原始审计 `review_flow_test.dart --plain-name "probe S4"` 通过：3 段文本含 `位置 4（可调羁绊位）：U计分从者（#1001）`、`换人 … U…#1001 → V…#1002`、`沿用上一步配置`；bondDeltas `[{1001:100},{1002:100},{1002:100}]`（1003 满绊不在增量但仍在 formation）。新增 `p4_305_formation_detail_test.dart` 2/2：真实生产链路（临时 SQLite/合成导出/真实 QuickJS/`ShebaApp`）断言配置逐段= `[1001,1002,1002]`、UI 文本可见、保存→卸载→同 DB 重开后逐段文本一致；直接渲染 `PlannerStepDetailList` 验证礼装变化（无→月灵髓液满破、午茶→贝拉丽莎满破助战）、同名不同实例 `#1001→#1002`、首段不重复固定前排成员、无变化沿用文案。app 规划回归 18 文件 45/45；app analyze 0。证据 `artifacts/P4.305/verification.md`。
6. **未测**：CE 变化仅覆盖差异层与控件渲染层，端到端夹具未含由真实目录 CE 规则生成的礼装候选；真实账号/Release/实机未测。

### P4.306 真实用户建锁与进度表单步骤/选择约束（S5/S6/R6）

**范围**：次数锁正式创建/编辑/持久化入口；进度登记与覆盖锁校验；不改变求解目标/回放算法。

1. 草稿模型 `PlanDraftConfig.userLocks`：`RunLockSpec` 列表进入 copyWith/deepCopy/toJson/fromJson/相等性/computeInputSignature，随 `saveActiveTab` 持久化；`_draftSelectionSignature` 纳入锁 id/边界/label/choiceIds，锁编辑后强制重装配。
2. 控制器：`saveActiveRunLock` 校验锁 ID、choiceIds 必须全属当前 `request.choices`、边界非负且 max≥min、至少一个边界，经 `RunLockSpec` 校验后写入活动草稿并触发重求值；`deleteActiveRunLock`。装配 `preservedUserLocks` 改取 `draft.userLocks`（草稿为真相源）。
3. `recordActivePlanProgress` 二次校验：数字 `step_N` 必须存在；显式 actualChoiceId 必须是当前合法 choice 且与该步骤 event/window/quest 兼容（步骤缺字段时回退其 choice 字段；非数字 legacy stepId 兼容）；禁止 `step_0` + 别关 choice 落库。覆盖锁由实际 choice 推导（`lock.choiceIds.contains(resolvedChoiceId)`），调用方传非覆盖 lockId 拒绝；修订须 1..当前 planRevision（历史修订可补记）。
4. 进度表单：`PlannerProgressChoiceOption` 来自当前 problem.request.choices；按所选步骤过滤，不兼容选项禁用而非可选；切换步骤重置 choice；锁勾选覆盖由控制器推导。
5. UI：新增 `PlannerRunLockEditorPanel`（key `planner_run_lock_editor`）：现有锁摘要（`planner_lock_summary_<id>`，剩余=min-completed / maxTotalRuns）、编辑 `planner_lock_edit_<id>`、删除 `planner_lock_delete_<id>`、ID/min/max/备注输入、合法变体 FilterChip `planner_lock_choice_<choiceId>`、保存 `planner_lock_save_button`、消息 `planner_lock_form_message`；保存成功清空选择。workspace_view 从当前编译步骤 choice 与现有锁 choice 构造选项。
6. **验收实测**：`p4_306_run_locks_test.dart` 2/2：真实便携 SQLite+合成目录+QuickJS+`ShebaApp` 页面建 A/B(5/5) 并通过 UI 记 A=2 → SQLite events=1、映射 A=2/B=0、摘要 `剩余 3/5`；同 eventId 重试 false 仍 3/5；编辑备注、保存重启后锁与 3/5 保持、UI 撤销回 5/5、删除 lockB；第二例建重叠 `lockAB` 覆盖 A/B，记 A 2 后 lockA=2、lockAB=2、lockB=0，重开后新操作再记 1 累计 3（events 2 个不同 id），重复 dedupe 仍 3，快照 6501 仍 0。`p4_206_progress_test` 3/3、`p4_103`、`p4_07` 通过；审计 S5 探针通过（`saved=[] inserted=false count=0`）、S6 默认空集通过；规划回归 20 文件 49/49；app analyze 0。证据 `artifacts/P4.306/verification.md`。
7. **未测**：真实账号/Release/实机；模板/事件变化致锁 choice 失效后重编译排除的专门 E2E；不适用锁的专门 UI 文案（仅控制器拒绝验证）。

### P4.307 正式入口收口（PARTIAL）

**已交付**：`app/test/features/p4_307_formal_entry_e2e_test.dart` 是长期页面回归（真实 `AppDependencies.createPortable` 空临时根目录/合成原始导出与离线分片、`ShebaApp`，无 `setPlannerProblemForAccount`、无 `commitSnapshot`、无假 worker、无预写草稿/控制器替代业务点击）。页面驱动：账号导入预览+确认→报告→手动硬需求 X=2/Y=1→勾选两活动→在编队页用真实下拉框建 T1(固定自有 U，其余 5 位明确留空)、复制为 T2(固定自有 V)，认可模板并按关卡许可取消 B 的 T2→工作区建草稿、模式选“素材优先”、预算加到 2 枚苹果（快照时间 2026-12-05，无手设时钟）→ J0 实测 A/T2×2 + B/T1×1、totalBond=300 → 页面采用→许可区把 B 改为仅 T2 重算 J3 实测 A/T1×1 + A/T2×1 + B/T2×1、totalBond=300 → 保存、销毁依赖、同根目录重开断言预算/模式/许可/J3 分配保持 → 取消勾选活动 B 后 J4 实测 request 无 920201、payload.hasPlan=false、未保持采用。实跑 PASS（1 testWidgets，19s）；app analyze 0。

**未完成（不可标记全过）**：J1/J2 未写成页面回归；真实开放后排+礼装+次数锁一组未含重新导入/页面记账重启全链路（P4.306 锁 UI 用例不等同完成该组 CE/重新导入）；双草稿迟到请求/CN-JP 同名页面专项未补；本卡收尾要求全量 app/packages/adapters/Node check+demo/QuickJS/R/P/S 重跑未全部执行；Release/真实账号/干净机/外部软件未测。证据 `artifacts/P4.307/verification.md`。状态 PARTIAL。

## P5｜Laplace 最低伤害与可编辑战斗时间线

### P5.01 Laplace 运行边界

**落点**：`adapters/chaldea_battle/`、`packages/battle/lib/src/{scenario,ports,session}.dart`。输入为用户已选阵容和固定资料版本，不让求解器现场配队。

1. 从 P0 的最小可运行战斗开始，先打通一个真实类型的固定样本，不要先搬整套页面。阅读 [上游回放入口][replay]、[运行时输出][share-out]、[技能加载][skill-load]。把全局数据、头像/提示、网络回退、交互选择分别包进目录端口和决策端口，优先复用现有 delegate。保留同版本可执行对照样例。
2. `BattleScenario` 记录区服、questId、phase、enemyHash、数据版本、阵容修订、活动与场地效果、职阶/养成及额外技能状态、御主礼装、助战、技能强化/宝具选择。和上游存在差异的区服技能要按数据版本选用。不能照抄回放页中固定日服的调用。缺敌人版本或关键效果时明确定位缺失项，不在离线测试里隐式请求网络。
3. 每个模拟标签创建独立 `BattleSession`，输入深拷贝；战斗中变动的 HP、NP、冷却和队列不能写回玩家快照。不便立即移除全局状态时，启用单执行队列并隔离会话载入/卸载，用两个标签交错重放证明不存在串状态。
4. 为 `BattleRuntime.getShareData` 保留转换入口，生产端显式验证动作和结果；不要靠 Dart 的调试断言证明胜利。模拟失败仍可保存草稿，但不标为已验证。

**验收**：同一阵容、关卡、选项、动作在上游固定版与新宿主中逐动作比较 HP、NP、目标、胜负和换人后位置，不仅比较最终总伤害；已缓存关卡断网回放不发请求。将差异精确到首个不同动作。

### P5.02 最低乱数与逐回合验证

**落点**：`packages/battle/lib/src/{minimum_damage,replay,trace}.dart`、`adapters/chaldea_battle/`。

1. 独立伤害页对照 [TdDmgSolver][td]。全战斗运行/回放均使用 [attackRateRandomMin][min] 常量。不能只设初始化值：上游 [逐动作回放][per-action] 会把记录里的随机值写回；导入后保留原记录，在执行副本中对每个动作覆盖该字段或在适配器逐步赋值。
2. [回放 delegate][delegate] 还可能从 `damageSelections` 注入指定伤害。最低乱数模式应使用按当前参数计算得到的伤害，不采用导入的手填总伤害。保留其他有效的分歧选择，如强化分支、宝具颜色、换人顺序；缺选择时暂停并让用户补选。不能把原本不确定的出卡、暴击或技能成功率包装成最低伤害必过。
3. 不另写近似伤害公式。直接复用 [战斗伤害结算][damage]，逐击执行，保留伤害修正、过量击杀、NP 回收、敌方剩余 HP、星星与次回合状态。只展示最低乱数主结果，不做批量随机战斗。依赖用户指定手牌的结论保留前提。
4. 保存 `TraceStep(actionId, wave, turn, actor, targets, before, after, damageByTarget, npDelta, decisionIds)`。截图/文本输出之外必须提供机器可读的测试比较。条件脚本只模拟用户明确选择的路径，分支未覆盖不可显示整套已验证。

**验收**：导入故意带高乱数和自定义伤害的分享，执行副本逐动作均按最低值，原文不变；比较独立伤害页与完整战斗相同前置状态下第一击；覆盖单体选敌、全体宝具、击杀边界、NP 回收不足、强制换人、缺选项和多回合。禁止在 UI 额外减一次伤害系数。

### P5.03 共用时间线与编辑器

**落点**：`packages/battle/lib/src/timeline/`、`app/lib/features/battle/`。将计划、共享回放和脚本都挂到稳定的时间线修订上，不维护三份彼此失联的操作。

1. `Timeline(revision, scenarioRef, waves[])` → `Wave(phase, enemySlots, turns[])` → `Turn(id, orderedActions, orderedAttacks, strategies, branches)`。动作至少包含稳定的 actionId、来源、操作者、技能索引、己方目标/敌方站位、条件和分歧参数；攻击按顺序保存 NP 或普通卡、卡色、实体卡序号、纹章与暴击要求。未知扩展另存原树和路径。
2. 区分从者身份与当前站位。时间线内部统一零基索引；显示和 BB 各字段只在边界转换。换人要同时更新「当前前排索引 → 实例」和后备映射，影响后续技能与攻击；delegate 的后备索引不是全队索引。修改前一动作时重算之后的状态，禁止用陈旧目标。
3. 编辑器支持插入、重排、复制、撤销/重做、回到指定回合、修改分歧和复跑。缓存按区服、资料、编队和动作摘要命中。模板引用固定修订；修改模板或影响战斗的礼装时，旧回放保留并提示重验，另存为新版本。仅修改无关后排时也要先比较受影响字段。
4. 保存「仅阵容」「包含动作」「已验证路径」三种能力状态。只有阵容或伤害计算结果可进入编辑器，不得凭伤害数逆推脚本。逐动作完整性检查和 BB 格式检查分开。

**验收**：改动第 1 回合换人后，后续技能必须定位到换入实例；撤销后所有动作与输出恢复。两份标签同时编辑同模板会产生独立修订。每个回合可反查导出字段及触发快照。

## P6｜外部配队、脚本互操作与只导出

### P6.01 外部配队检索与导入

**落点**：`adapters/chaldea_share/`、`packages/battle/lib/src/teams/`、`app/lib/features/teams/`。

1. 先做本地 JSON、分享文本和长链接，按 [BattleShareData][share-parse] 识别 `data` 参数、G 前缀和旧版 H4s。做受限解压、UTF-8 和结构验证，限深度与动作数量；不跟随任意重定向。保留内容指纹、原始版本、原记录及额外键。注意上游 JSON 的 `team` 对应 Dart `formation`；上游 `toJson` 会重建部分元数据，不能仅靠它保存原件。
2. 建 `SharedTeamProvider.search / detail / resolve`，先用本地目录和合成响应测分页、缓存、取消、限流与重复项。按 [上游配队检索界面][team-search] 设计在线入口；在确认服务条款、允许的客户端身份与调用范围后接入实际提供方。公共源码不等于第三方公共服务可任意调用。未确认时保留本地检索与长链接；短码和在线检索单列未接入，不能把模拟服务算成线上验证。账号快照不随搜索发送。
3. 支持按关卡、区服、从者、职阶、礼装、助战、御主礼装、换人、宝具等级、技能、回合、补刀和行动条件筛选。差异列显示「原配 / 我的账号」；不要据此自动替换从者、调整技能、重算出一个替代队或禁止收藏。导入后先保存原方案，再复制到本地可编辑模板。
4. 短链接解析、共享来源的缺数据、服务不可用、过期构建、缺少动作等分别处理。团队检索与共享是读取需求，不默认上传任何本地记录。

**验收**：同一队伍的 JSON、长链接和旧格式恢复相同动作；空动作只得阵容；未知版本保留原文，不能自动转为已兼容；编辑个人副本原件哈希不变；线上失败时本地队伍仍可搜索。

### P6.02 BB 脚本基础转换

**落点**：`adapters/chaldea2bb/`、`packages/script/lib/src/{context,converter,audit}.dart`。先跑合成表，再接用户手选的本地兼容数据。BBChannel 不是本项目的开源依赖，不打包其程序、真实表或脚本。

1. [createContext][bb-context] 需要 Chaldea 的 `baseFunctions/baseSkills/baseTds/mysticCodes` 和适用区服的 `servantInfo/masterInfo/mcNames`。从者按 SN、技能效果按 ID、御主礼装按明确映射验证；找不到时定位到具体角色/技能/礼装。适配表只读、按本地版本缓存，不从一个区服推断另一服。服务区务必显式设置；上游生成对象中存在默认 CH。
2. 把 P5 时间线转换到 [convertTeam][bb-convert] 可读的 `team, actions, delegate, quest, appBuild`，其中参数整体是角色与行动记录，不是单独的 formation。示巴自建记录保留本项目版本和独立兼容标识，不能伪造 Chaldea 构建号以绕过版本复核。对原始回放分配每面回合数；其和必须匹配实际攻击回合。用 [roundsFromWaveTurns][bb-rounds] 校验，不使用有丢回合风险的模糊默认分组。

```js
const ctx = createContext(mappingData);
const out = convertTeam(shareData, ctx, {
  __waveSlots: enemySlotNumbersByWave,  // BB 目标位编号；按真实每面站位提供
  waveTurns: [2, 1, 1],                // 合成例：3 面共 4 回合
  server: verifiedServerCode, emitStrategy: true
});
// out.json 只是草稿；在本项目继续做逐动作语义校验、扩展字段合并和重读。
```

3. [写出端][bb-out] 最多处理三面，面序从 1 起、面内回合从 0 起。四回合三面可表示为 2+1+1，四面则不能直接套三面。检查每个 `roundR_turns` 和 `roundR_turnT_{skill,np,strategy,condition}`，识别出卡顺序与技能目标。助战 `assistIdx`、实体卡、技能与敌方编号不能套同一偏移量。
4. 保存 `ExportAudit(actionId, targetPaths, expected, actual, issueCode)`。上游 warnings 只是线索；本地必须独立核对未知动作、空攻击、回合遗漏、未映射目标、版本差异、技能选项与特殊动作。能证明无数据丢失才进入正式导出。缺失项定位到时间线动作，允许修正后重试或保存内部草稿。

**必须重建的合成金标**：四个角色 ID 101–104，3 号位助战，御主礼装映射 7，标准三面站位。第一面 1 号位技能指定己方 3 号，第二面 2 号位第 2 技能、单体宝具指定敌 3，第三面 2↔4 换人后由当前 2 号位第 1 技能指定己方 1，并按 3→2 顺序释放宝具。

| 断言 | 期望 |
|---|---|
| 三面宝具及回合数 | `[[1],[2],[3,2]]`，每面 1 回合 |
| 三面技能列表 | `[[1,3]]`、`[5,[13,3]]`、`[[12,2,4],[4,1]]` |
| 映射 | `master_equip=7`，`assistIdx=2` |
| 空动作 / 未知动作 / 高于已验证构建 | 分别为拒绝空打法、必须补齐动作、进入兼容性复核 |
| 三面四回合未分面 / 指定 2+1+1 | 前者阻止丢失；后者 4 个攻击回合全数保留 |

### P6.03 高级策略、模板与无损往返

**落点**：`packages/script/lib/src/{document,strategies,conditions,templates,roundtrip}/`、`app/lib/features/script/`。跟踪每个兼容档版本的输入、输出与映射能力。先按已观察的 3.87 文件格式建立测试基线，其他版本和 JP 映射须独立验证。

1. 为导入的 BB JSON 保留原始字节、解析树、字段存在性、已知字段视图和变更路径。未编辑直接原样另存；已编辑只更新目标路径，保留未识别对象、数组顺序、缺键、显式 null、false 与 0 的区别。数组重排时扩展字段跟随稳定节点 ID，不按旧序号错贴；无法定位的扩展要求解决冲突。拒绝含歧义重复键的编辑，禁止从 JSON 实例化代码。
2. 在每一面、每一回合支持有序技能、己/敌目标、御主礼装、换人、多选与特殊技能参数；攻击区支持指定宝具次序、宝具后的指定指令卡、多个优先序列、条件分支、禁忌策略、兜底、暴击星条件、特殊标签和补回合。高级条件用结构化节点，不解析可执行表达式。分支动作必须可定位到回放或标为独立的脚本编辑项，不虚构 Laplace 动作。
3. [上游策略生成][bb-strategy] 能处理普通宝具、指令卡和默认槽，但其默认结构会重设部分高级字段。导入不得先解构再把全量策略交给简化生成器。参考例：第一张 1 号位宝具，第二张 2 号位 Arts，第三张 3 号位 Buster；第二、三张需来自不同从者：

```json
{
  "card1":{"type":0,"cards":[1],"criticalStar":0,"more_or_less":true},
  "card2":{"type":1,"cards":["2A"],"criticalStar":0,"more_or_less":true},
  "card3":{"type":1,"cards":["3B"],"criticalStar":0,"more_or_less":true},
  "breakpoint":[false,true],
  "colorFirst":true
}
```

这是单条策略片段，不是可单独运行的脚本。对应回合另有 `_np:[1]`，`_strategy` 是有序策略数组。两者共同描述动作，不可合成两次宝具。每个 breakpoint 对应一对相邻卡位的不同从者要求；用同位置的两个卡色做反例。历史只读样本对比曾出现 23 条中 2 条断点被默认值覆盖；据此建立**合成**回归，禁止把真实脚本上传到仓库。
4. 普通卡的选择优先级与具体实体卡分开；[纹章标签转换][bb-convert] 使用卡序号关联 `specialKeys` 索引，引用存在时保留原表顺序。手动编辑索引需更新所有引用并对越界报错。细化策略可使用 [checkFineConfig][bb-check] 校验相互覆盖，但未知高级字段要经过保留通道。测试 `colorFirst=false`、非零星数、方向反转、同色不同实体、多个策略、特殊技能未选分支、换人后重复技能、额外回合、未知嵌套键。
5. 将整套脚本、分面、单回合和指令卡策略保存为带版本的模板。应用模板前显示差异并重新绑定角色/目标。跨队复用后需重验，不回写原模板。仅脚本存在而没有回放时，可做脚本编辑和原格式往返，但不声称反推出完整战斗。

**验收**：未编辑文件按字节相等；修改第 2 面单个目标，只允许对应字段及明确重新映射的引用发生语义变化。上述策略往返至少两次后 `breakpoint=[false,true]`，标记、条件、回合和先后顺序无丢失。

### P6.04 导出、复核与版本认证

**落点**：`packages/script/lib/src/{compatibility,export}.dart`、`app/lib/features/script/export/`、`tests/fixtures/bb/`。

1. 预览按面/回合并列「源动作、目标动作、差异」，区分原有脚本的未知原样字段与新转换时确实遗漏的语义。上游版本号通过检查不是运行兼容证明。导出前强制验证技能和宝具顺序、目标、条件路径、卡片策略、辅助映射、每面回合数、特殊键索引及数值范围。
2. 编辑后导出遵循「用户点导出 → 选择新文件 → 写临时文件 → 重读并语义复核 → 成功后落盘」。失败时保留原文件，不能自动覆盖已有脚本。输出只含 BB 所需或原脚本保留的字段；若原始未知字段中含本地隐私信息，区分用户私有原样另存与对外分享，导出前标示待核对字段，不静默删改。调试记录与版本信息存本地旁表。
3. 联合计划可以引用 `templateRevision → timelineRevision → scriptRevision` 并打开预览，**只提供手动文件导出**。不监听外部执行、写入 BB 运行目录、启动程序、导入到 BB、自动换队或执行战斗；所有外部操作由用户完成。
4. 每个区服和版本维护兼容记录：合成解析通过、无损往返通过、用户实际导入确认、真实运行反馈四项分开。开发模型验证到哪项就写哪项；用户尚未操作时，不伪造结果，也不代为执行。回传到公开仓库的只应是匿名版本号、测试编号与结论。

**验收**：取消保存后无新文件；磁盘写入失败不损坏旧文件；导出后重读的动作覆盖率为 100%；无新增进程、无向 BB 程序目录写入。与 P7 交接时交付已知限制、数据版本、跨区服样例清单和未做实机确认的列表。

## 上游升级时最容易漏掉的五条测试

| 触发变化 | 必回归的行为 | 失败时停在哪一层 |
|---|---|---|
| 快照字段变化 | 零值与缺失、同种多实例、重复同步、真实羁绊上限 | 拒绝切换到错误快照，保留旧事实 |
| 活动数据包变化 | 手选范围、无统计排除、堆数/件数、箱数上限、返还顺序 | 数据暂存区，不污染旧计划 |
| 羁绊引擎升级 | 绝无假喂梦火、跨段奖励不重复、礼装实例数量 | 禁用新适配版本，不改用户输入 |
| Laplace 记录变化 | 逐动作最低乱数、伤害覆盖、换人后目标和分歧队列 | 停在首个差异动作，保留可编辑副本 |
| BB JSON 变化 | 2+1+1、宝具后选卡、断点、索引与未知字段往返 | 保留原件及内部草稿，不标记转换成功 |

[capture-output]: https://github.com/Ankler-wood/fgocapture/blob/a95bdce8bebcde3c59d64a0e091eee70edf0f123/README.md#L136-L166
[capture-cli]: https://github.com/Ankler-wood/fgocapture/blob/a95bdce8bebcde3c59d64a0e091eee70edf0f123/README.md#L41-L65
[bond-read]: https://github.com/Gulzar2000/fgo-bond-planner/blob/7be84bf5977e43b0c9098f4ea8078c4a6f413e87/engine.js#L79-L166
[bond-plan]: https://github.com/Gulzar2000/fgo-bond-planner/blob/7be84bf5977e43b0c9098f4ea8078c4a6f413e87/engine.js#L2789-L2868
[bond-prep]: https://github.com/Gulzar2000/fgo-bond-planner/blob/7be84bf5977e43b0c9098f4ea8078c4a6f413e87/engine.js#L277-L443
[mst]: https://github.com/chaldea-center/chaldea/blob/980ee5c7664f8707dce58c3dc35e417f298eb74d/lib/models/gamedata/mst_tables.dart#L456-L806
[stock-import]: https://github.com/chaldea-center/chaldea/blob/980ee5c7664f8707dce58c3dc35e417f298eb74d/lib/app/modules/import_data/import_https_page.dart#L887-L998
[login]: https://github.com/chaldea-center/chaldea/blob/980ee5c7664f8707dce58c3dc35e417f298eb74d/lib/models/gamedata/mst_tables.dart#L1091-L1109
[report]: https://github.com/chaldea-center/chaldea/blob/980ee5c7664f8707dce58c3dc35e417f298eb74d/lib/app/modules/import_data/import_https_page.dart#L718-L800
[gacha-entity]: https://github.com/chaldea-center/chaldea/blob/980ee5c7664f8707dce58c3dc35e417f298eb74d/lib/models/gamedata/mst_tables.dart#L1711-L1733
[chaldea-data]: https://github.com/chaldea-center/chaldea-data/tree/8b846ba9f4c8acd88dbf6495b9209c57a5973fee/dist
[item-center]: https://github.com/chaldea-center/chaldea/blob/980ee5c7664f8707dce58c3dc35e417f298eb74d/lib/app/tools/item_center.dart#L130-L231
[free-input]: https://github.com/chaldea-center/chaldea/blob/980ee5c7664f8707dce58c3dc35e417f298eb74d/lib/app/modules/free_quest_calc/input_tab.dart#L232-L254
[lp-input]: https://github.com/chaldea-center/chaldea/blob/980ee5c7664f8707dce58c3dc35e417f298eb74d/lib/app/tools/glpk_solver.dart#L157-L171
[event-select]: https://github.com/chaldea-center/chaldea/blob/980ee5c7664f8707dce58c3dc35e417f298eb74d/lib/app/modules/event/tabs/limit_event_tab.dart#L55-L122
[event-drops]: https://github.com/chaldea-center/chaldea/blob/980ee5c7664f8707dce58c3dc35e417f298eb74d/lib/app/modules/item/tabs/obtain_event_free.dart#L25-L43
[event-formula]: https://github.com/chaldea-center/chaldea/blob/980ee5c7664f8707dce58c3dc35e417f298eb74d/lib/app/modules/free_quest_calc/event_input.dart#L349-L365
[event-rewards]: https://github.com/chaldea-center/chaldea/blob/980ee5c7664f8707dce58c3dc35e417f298eb74d/lib/app/tools/item_center.dart#L265-L325
[sq-solve]: https://github.com/chaldea-center/chaldea/blob/980ee5c7664f8707dce58c3dc35e417f298eb74d/lib/models/userdata/sq_plan.dart#L65-L129
[sq-pending]: https://github.com/chaldea-center/chaldea/blob/980ee5c7664f8707dce58c3dc35e417f298eb74d/lib/models/userdata/sq_plan.dart#L20
[sq-jp]: https://github.com/chaldea-center/chaldea/blob/980ee5c7664f8707dce58c3dc35e417f298eb74d/lib/models/userdata/sq_plan.dart#L215-L234
[summon]: https://github.com/chaldea-center/chaldea/blob/980ee5c7664f8707dce58c3dc35e417f298eb74d/lib/app/modules/summon/summon_simulator_page.dart#L612-L713
[gacha-pool]: https://github.com/chaldea-center/chaldea/blob/980ee5c7664f8707dce58c3dc35e417f298eb74d/lib/app/modules/summon/gacha/gacha_parser.dart#L57-L152
[replay]: https://github.com/chaldea-center/chaldea/blob/980ee5c7664f8707dce58c3dc35e417f298eb74d/lib/app/modules/battle/utils.dart#L14-L67
[share-out]: https://github.com/chaldea-center/chaldea/blob/980ee5c7664f8707dce58c3dc35e417f298eb74d/lib/app/battle/models/battle.dart#L52-L63
[skill-load]: https://github.com/chaldea-center/chaldea/blob/980ee5c7664f8707dce58c3dc35e417f298eb74d/lib/app/battle/models/battle.dart#L825-L844
[td]: https://github.com/chaldea-center/chaldea/blob/980ee5c7664f8707dce58c3dc35e417f298eb74d/lib/app/modules/battle/td_damage/model.dart#L47-L66
[min]: https://github.com/chaldea-center/chaldea/blob/980ee5c7664f8707dce58c3dc35e417f298eb74d/lib/app/battle/models/user.dart#L589-L607
[per-action]: https://github.com/chaldea-center/chaldea/blob/980ee5c7664f8707dce58c3dc35e417f298eb74d/lib/app/modules/battle/battle_simulation.dart#L113-L136
[delegate]: https://github.com/chaldea-center/chaldea/blob/980ee5c7664f8707dce58c3dc35e417f298eb74d/lib/app/battle/interactions/_delegate.dart#L44-L114
[damage]: https://github.com/chaldea-center/chaldea/blob/980ee5c7664f8707dce58c3dc35e417f298eb74d/lib/app/battle/functions/damage.dart#L405-L454
[share-parse]: https://github.com/chaldea-center/chaldea/blob/980ee5c7664f8707dce58c3dc35e417f298eb74d/lib/models/userdata/battle.dart#L161-L258
[team-search]: https://github.com/chaldea-center/chaldea/blob/980ee5c7664f8707dce58c3dc35e417f298eb74d/lib/app/modules/battle/teams/teams_query_page.dart#L23-L106
[bb-context]: https://github.com/NOBU1999/chaldea2bb/blob/adf46057c70ab4410991b45a135e602aa33c527f/app/resources/js/convert.js#L64-L116
[bb-rounds]: https://github.com/NOBU1999/chaldea2bb/blob/adf46057c70ab4410991b45a135e602aa33c527f/app/resources/js/convert.js#L328-L374
[bb-convert]: https://github.com/NOBU1999/chaldea2bb/blob/adf46057c70ab4410991b45a135e602aa33c527f/app/resources/js/convert.js#L431-L458
[bb-out]: https://github.com/NOBU1999/chaldea2bb/blob/adf46057c70ab4410991b45a135e602aa33c527f/app/resources/js/convert.js#L747-L794
[bb-strategy]: https://github.com/NOBU1999/chaldea2bb/blob/adf46057c70ab4410991b45a135e602aa33c527f/app/resources/js/convert.js#L695-L711
[bb-check]: https://github.com/NOBU1999/chaldea2bb/blob/adf46057c70ab4410991b45a135e602aa33c527f/app/resources/js/convert.js#L188-L242
