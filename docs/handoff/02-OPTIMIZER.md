# 02 · 联合规划：接入手册、精确口径与 P4 验收

**不要另写一套贪心规划器。** 仓库提供的是一个可运行、可测试的有限时域 JS 求解核心。用它作第一版生产适配的计算底座、后续加速器的对照实现。它不是全量 FGO 数据库，不会自行从账号构造合法队伍；当前没有完成 Windows Flutter 或实服验证。以下路径相对仓库根。

## 先跑这个例子

```powershell
node --test packages/optimizer/test/optimizer.test.cjs
node packages/optimizer/demo.cjs
node -e "const p=require('./packages/optimizer/src/sheba.js'),x=require('./packages/optimizer/fixtures/winter.json');console.table(p.curve(x,[0,40,80,120,160],{mode:'material',beam:0}).map(r=>({budget:r.grossLimit,status:r.status,runs:r.plan?.runs})))"
```

- [纯 JS 核心](../../packages/optimizer/src/sheba.js) 有 CommonJS 和无模块脚本两种入口，无安装依赖。测试用 Node 内置模块，生产不调用 Node。见 [完整输入](../../packages/optimizer/fixtures/winter.json) 与 [测试](../../packages/optimizer/test/optimizer.test.cjs)。
- 合成例中 1 个素材 = 1000 子单位。两窗各新增 40 自然 AP；金苹果 2 留 1，每枚 120 AP。第一窗至少 2 场，每场 1 X、1 条带；第 2 条带奖 1 Y 和 1 枚 40 AP 苹果。第二窗每场 0.5 X、0.5 Y。第一窗只有 1 壶茶可用。茶壶只改变预先计算的羁绊，不改变票数。
- demo 使用 material、stonesFirst、beam=0。验收：5 场，前三场 I 队（其中一场喝茶），后两场 II 队。消耗 200 AP，投入 120 苹果 AP、返还 40，净 80，期望 X=4、Y=2；A 400、B 200，3 石，换队一次。不是“吃 80 AP 可以开局”。40 AP 返还在第 2 场结算之后才出现。第三种候选队不是强制使用。
- 去掉启动用的预算，硬目标不满足：plan 是 null，closest 只供解释。把第二窗自然 AP 算到第一窗、把回赠 40 计成启动资金、或把重复快照视作再次获得都属于失败。
- UI 样稿是另一组虚构算例。正式 UI 使用下面的 solveJSON 数据，不复用 HTML 中的简化决策公式。

## 模型边界和接线

输入有三段来源：P1 账号现状；P2 游戏资料、所选活动与奖励规则；P3 用户认可模板 × 可调后排 × 可调礼装 × 茶壶开关 × 已解锁羁绊边界生成的可行配置。各配置互为备选。不要先分配关卡预算再补队伍；所有备选进入**同一次**搜索。单关上游返回的一条最长计划并非完整候选集。

```js
const api = require('./packages/optimizer/src/sheba.js');
const input = require('./packages/optimizer/fixtures/winter.json');
const options = {mode:'balanced', beam:64, maxNodes:100000, stonesFirst:false,
                 weights:[0.55,0.35,0.10], switchLoss:0};
const r = api.solve(input,options);
const same = JSON.parse(api.solveJSON(JSON.stringify({input,options})));
const series = api.curve(input,[0,40,80,120],options);
```

Flutter 经宿主在专用工作线程一次加载固定脚本，调用全局 SHEBA.solveJSON，参数以绑定接口传入 JSON 字符串；没有绑定时只准调用固定封装，用框架安全传递的字符串，不把任何用户数据拼成代码。桥接层自己保留 requestId、accountKey、snapshotId、planRevision、dataVersion、ruleVersion、inputHash；收到结果逐项比对，过时丢弃。JS API 同步，不占用 UI isolate。独立运行时不可跨线程共享对象。中止方式是撤销请求并回收该工作单元，保留上次已验证结果；不要假称引擎支持断点续算。

### 输入 v1：精确契约

所有 ID 为非空字符串，同类型内唯一。所有离散数为非负安全整数，除 weights、switchLoss 外不传浮点；JS 计算不能超过安全整数。按**本次规划增量**编码，不传原始账号，也不传任何凭据。下表未列字段不生效，Dart 侧应做严格 schema 校验，拒绝把未实现规则静默忽略。

| 字段 | 转换与约束 |
|---|---|
| version | 1。版本不符停止，显示需要升级适配器。 |
| selectedEvents | 只包含用户手选的已有 Chaldea 统计的活动 ID。常驻本单设用户勾选的分组 ID。 |
| targets | 数组 {id,need,priority?,hard?}。need > 0，priority 越大越优先，默认 0；hard=true 要求期望值达到。无需求的素材不要放入 items；副产物按步骤回放展示，不计分。 |
| people | 按共享羁绊组归并的 {id,remaining,weight?,stones?:[{at,amount}]}。remaining 是从账号当前点数到实际解锁上限和个人目标中较低者的剩余点数。weight 默认 1，可提高优先对象，排除不是 weight=0 而是不能补到可调槽。at 为相对当前点数尚差多少，严格递增、为正且不越上限；只传真实尚未越过的石头档，amount 正整数。 |
| apples | {id,ap,stock,reserve?,limit?}。ap 为满体规则按区服求出的单枚恢复值；stock 是同步库存，reserve 永不投入，limit 控制整个周期毛使用枚数，含返还后再次使用的枚数。每类独立；不增加用石回体选项。 |
| windows | 按时间先后排列 {id,ap,maxRuns,carryCap?,tea?,teaUntil?}。ap 仅本窗新增，可在首窗计入当前体力一次。进入本窗先将上窗剩余截到 carryCap（默认全留），再加新增 AP。maxRuns 是有限计算上界而非用户每日刷本时间；需覆盖所有可行次数。tea 为新增数量，teaUntil 是最后可用窗 ID，含该窗，默认本窗；不同批次可插入零场发放窗，先消耗临期的。 |
| choices | 每条表示一次完整刷取，详见下文。 |
| locks | 可选 {id,choices:[变体 ID],min?,max?}。计数为这些变体在所有窗内的总和。锁定次数令两端相同；指定关卡或队伍时包含其合法变体，排除的变体给 max=0。只锁剩余场次；已执行从计划目标中扣一次。 |
| tracks | 可选 [{id}]，分别代表活动积分、已固定兑换序列的凭证、抽箱券等的新增累计。不得让不同活动共用同名货币轨道。 |
| rewards | 可选 {id,track,first,every?,limit?,items?,apples?}。first 是距离下一笔未入账奖励的增量阈值（>0）。every 为重复间距，limit 为剩余次数，均默认 1。跨多个阈值按实际个数结算。一次性奖励各建一条，重复箱从下一完整箱开始。 |

#### 每个 choice 的字段

| 字段 | 约定 |
|---|---|
| id / event / window / quest / team | 变体唯一 ID；活动 ID；时间窗 ID；精确关卡进度（包含阶段），用户已认可模板及修订 ID。重复出现于不同窗时另建 id。 |
| setup | 真实换队指纹：包含有序从者与形态、助战、礼装实例、站位、冠位等；同一队只开关茶壶不换指纹。按同一指纹计算换队次数，与 quest、team 的显示名分离。 |
| approved / source / samples | 必须有 approved:true、source:'chaldea' 且样本数为正。内核跳过未选活动和缺统计行并返回 skipped；不认可队伍作为构造错误抛出。上游还需验证该服版本、阶段、活动开放、统计有效性、模型来源。用户个人修正仅作用于已有统计，保留原始样本、值与修改记录。 |
| ap / items / tracks | 正整数成本，及每局按 ID 索引的期望素材、轨道增量。含掉落礼装等最终效果；未设键为 0，未知目标键报错。 |
| bond / tea | 每位本局的最终增量，尚未按上限截断。茶壶变体带 tea:true 且已计算加成；内核只消耗茶壶不再乘倍数。 |
| requireRoom | 可自动轮换、刷满后不再占位的羁绊组 ID 数组。锁定战斗角色不在这里，不会因刷满影响队伍可用性。 |
| minBond / beforeBond | 相对输入起点的累计增量，入场时分别要求 ≥ 和 <。跨越被动界限时本局仍按旧加成，下一局改用新变体。生成完整相邻区间，不得留空或重叠；绝不以此模拟未喂的梦火。 |

#### 核心外的必须处理项

1. **需求**：remaining(Q,B,S) = max(0,Q−max(0,S−B))。建计划时 B=80、手填新增 Q=100、同步 S=105，则剩 75；重复同步仍为 75。多条养成计划先合并再扣库存一次。目标不改；消耗造成的净增回落不是刷取流水。已经扣过的外部收入先对账，见 P2.02。
2. **定点数**：按每种物品独立统一单位，样例 ×1000。优先保留掉落次数/样本数的有理数；能安全取公分母时无损转换。若用倍率 S 四舍五入，每条路径 N 场单项误差最多 N/(2S)，接近硬门槛、奖励档和排序边界时用原始比率重放并提高精度重算；不足以证明时不能标“已证明最优”。只有均值时不展示伪精确置信概率。单一二项掉落模型有依据时才计算二项概率；多掉落和跨素材相关性需逐局联合样本或明确假设。对国家服预测不造数据。
3. **间接收益**：内核的轨道是累计触发，非自由交易所。A/B 两件都需同一种券 8 张，当前 10 张时不能给它们各设 first=8。将选择 A/选择 B/不兑换分支独立编译；既定顺序 A→B 的阈值依次是 8、16，再减去已持余额。小规模枚举合法前缀和重置策略，每种分别求解，再按**所有方案同一归一化尺度**选解。规模过大截断时为候选；后续可扩展引擎加入消费型动作。已可领取但尚未领取的奖励先由用户确认，和新获得分开。按期望货币跨阈值仅属预测；缺抽箱分布不用部分箱奖励为别的关卡融资。
4. **账号/日期**：纯求解只认识顺序窗，不负责日历或运营事件结束预测。用活动开放/关闭、茶壶到期、目标池扣款与确认的奖励时点切窗，不增加素材截止日或每日作战时间限制。重叠活动共享同一窗新增 AP，不能每活动算一份；天生回体按可消费的保守供给计入。升御主等级、特殊回体、活动变更等需要上层分窗/重算。共斗结束不承诺场次；结果分阶段展示。
5. **上界**：每窗 maxRuns 可取（此前可带入的 AP 上界＋新 AP＋全部可用苹果 AP＋预先证明有上限的返还 AP）除以最低成本向下取整，再用已知次数限制收紧。重复箱先求有限界：若每 k 场至少花 c AP 且最多回 r<c，可按有效成本 c-r 加首段富余上界；否则需独立有效上限。不得用“只搜前 500 次”来宣称全局最优。模型不处理随时间变化的苹果面额、任意 AP 封顶规则或连续的自然回体时间，将输入和重放范围写在测试里。

## 如何求解、解释和扩展

每层多刷一场。状态包含当前窗、该窗场次、可用 AP、各苹果余量/毛投入/已回赠、按到期窗分组的茶、各素材和轨道累计、羁绊组增量、锁定计数、上次配置、换队次数。允许停在任一可行状态，也能跳到以后窗口，不能倒回。相同后续状态只保留换队更少者，保存前驱用于分段回放。现金流顺序是进窗 → 检查变体和茶 → 仅为当前一局补足 AP → 扣费 → 结算掉落和羁绊 → 结算跨档奖励 → 下一场。未到手的回赠绝不支付产生它的那一场。

- **硬条件先于所有评分**。人数、礼装、COST、助战、脚本依赖由适配器先校验；不能从求解器的可行性反推实战能通关。
- 材料按每项 min(已获/需求,1)，每级比较最差满足率、平均满足率；等级从高到低。排序评分规范到小数点后 12 位，硬门槛用原始整数。综合材料效用每档取最差与均值的平均，再按 1、1/2、1/4… 归一化。未达满的素材不会因为超刷别的素材被抵消。
- 羁绊分数为所有按上限截断的有效增量乘个人权重之和。stonesFirst=true 时先比实际跨过的石头门槛，同石再看有效分。输出里 totalBond、weightedBond、stones 是三个不同量。
- save：优先满足需求再省苹果、总 AP 和场次。material：优先满足需求再省苹果、提升有效羁绊。bond：满足硬目标后先提高羁绊或石头，再比较素材、苹果。balanced：从**当前候选非支配集**以材料、所选羁绊指标、毛苹果 AP 比较，按各自最大值归一化，最小化最大加权遗憾，平手比遗憾之和，最后按 material 顺序破同分。默认权重 [0.55,0.35,0.10] 可调；这是实现选择，不代表唯一“拐点”。每条预算线独立求解，不用插值编造中间方案。
- switchLoss=0 默认仅同收益同成本下优先少切换；0.01 允许相对原方案每档最差和平均满足度、羁绊与石头最多损失 1%，不多用苹果、不放弃硬条件。允许损失时另保留受约束的近似方案，beforeSwitchReduction 显示原值。选择“减少换队”时展示对比。
- grossLimit 是本次允许**实际吃下的苹果 AP 总和**；appleCountLimit 是跨全部苹果种类的**实际毛消耗枚数上限**（两者可分别或同时给出，省略即不限制）。枚数上限按每次支付实际增加的苹果枚数计数，不由面额推导；分类 stock/reserve/limit 独立生效，所得返还仍可滚动使用但计入新的实际消耗枚数。若要求某段固定苹果种类或精确等式，v1 只支持全局分类上限，应在 P4.04 增加支付维度和测试，不能错当全局上限。
- opt.beam 为保留宽度上限（默认 64，0 表示不截束）；搜索根据剩余节点预算、深度及上一层消耗自动调小宽度。maxNodes 默认 100000，计支付枚举与候选扩展量，不是毫秒。非零 switchLoss 保存额外近似路径，占用更多内存。大数据先跑窄束再后台加宽，多轮不能覆盖更好的可行解；合并时必须按统一目标重新排名。
- status：optimal = 枚举完当前输入的离散模型；candidate = 有解但有截断；infeasible = 枚举完且硬条件无解；unknown = 搜索提前结束且还没发现可行解。**证明仅限该输入与比较规则**。上层若截去编队、交易分支、期限或作近似，产品结果至多为候选；有限搜索未找到方案不等于无解。
- 结果 plan.steps 按连续相同变体合并，after 为该段末累计（不是段增量）。leftAp 是最后一次动作后余额，空方案为 0，并非周期末余额。grossAppleAp、netAppleAp 是毛消耗及扣除返还后的净额，后者可以为负。frontier 是摘要，选中点要用冻结输入、选项和对应约束重算或保留前驱；不能把摘要当完整执行步骤。closest 只是缺口线索，不是可执行方案。

## P4 必须逐步落地

| 编号 | 具体工作与落点 | 通过标准 |
|---|---|---|
| P4.01 | packages/optimizer/lib/src/input_builder.dart：用 P1–3 数据创建只读请求，固定缩放、资料、变体、奖励来源和校验；转换到 fixture 结构；附 ID 回查表。 | 逐字段验证冬季样例；缺统计活动不可选；目标为 0 的条目只展示不计分；同一从者、AP、茶、礼装库存不重复。 |
| P4.02 | adapters/solver_js、packages/optimizer/lib/src/worker.dart：打包 JS 原文与摘要，独立工作单元调用 solveJSON；加入超时、中止、旧请求回收。 | Node、无模块 VM、Flutter 对相同 JSON 的输出一致；主界面可拖动；过期结果不会覆盖新账号。 |
| P4.03 | 建窗、进度、轨道编译器。对商店竞争、抽箱重置枚举互斥序列；逐笔重放原始掉落与支付；记录可达分支证据。 | 10 券两商品只能买一件；两个重叠活动自然 AP 不翻倍；0 AP 不靠未来奖励开局；一项跨两档且不重复。 |
| P4.04 | 做求解器锁、保留、分段苹果约束与冲突解释。若加入分阶段分类苹果 min/max，需同步修改可行性、去重键、输出及测试。支持固定关卡次数、队伍、已完成量和未完成重排。 | 固定 1000 场已完成 200 剩 800；资源不足锁仍在；先列理论 AP 下界和分类缺口，再单独求放宽一项的建议，未经确认不落库。 |
| P4.05 | app/lib/features/planner：四方案、材料档、羁绊/石、减少切换、预算曲线、采用一段、保存对比。按预算格点缓存、先算用户当前点；从回放计算每段差额、副产物与羁绊门槛日期。 | 首个例子对齐；硬目标无解不显示“采用”；增加预算可以不花完；未喂梦火不会进入曲线和攒石。 |
| P4.06 | 做独立全枚举小例、记录长线性能并加速。先按硬上限筛掉不合法变体，缓存合法组合，再做事件边界跳步或列生成。连续刷 k 场要停在羁绊阈值、奖励、锁、茶壶、活动切换之前；没有证明时不能剪掉所有短段。 | 以现有 24 测试为基线，新增 ≥100 个含多窗/返还/锁的种子样本，与独立小枚举逐项比；另测 3 活动、10 模板、上千场的首解时间、内存、取消响应。记录机型及样本，不伪造速度。 |
| P4.07 | 保存计划修订与执行记录，更新账号后重算。脚本只是用户选择的导出附件；用 revision 识别关联的模拟变动。 | 重算重复执行 2 次不重复减库存/次数或发石；切换账号隔离；修改前排只使相关时间线过期；不操作外部运行端。 |

**合并门槛**：本章任一变更，先跑全部 Node 测试和对应 Flutter 包的测试，再做独立重放；只改 UI 也须保留与正式求解结果一一对应的检查。每个 P4.xx 一次可追踪提交，脚本见 [逐步交付](ops/README.md)。

## R4 定向返修登记

- **P4.401（次数锁贯通）**：`PlannerProblemAssembler.assemble` 以当前草稿 `userLocks` 和已完成台账 `completedRunsByLockId` 重新编译剩余 `SolverLock`，供基础 bundle、每个奖励分支、对比/曲线/重排共用；不再沿用上一版 `existing.request.locks`。锁绑定缺失、已完成超上限通过 `PlannerProblemContext.hardConstraintError` 阻断；`CashflowReplayVerifier` 增加逐场锁核对；choice ID 由 `PlannerChoiceIdentity.stableId` 按业务配置确定性生成，禁止使用候选数组下标。详见 `artifacts/P4.401/verification.md`。
- **P4.402（进度台账准入）**：`WorkspaceController.recordActivePlanProgress` 只接受当前有效结果与当前 `planRevision`、精确 `step_<index>`、当前许可 request 中且与步骤事件/时窗/关卡一致的必填 `actualChoiceId`、由实际选择推导的覆盖锁；同一事件 ID 在 plan 内先做幂等/异载荷拒绝，写 SQLite 前再复核实时账号/草稿/修订/输入指纹，插入成功后才更新内存台账。页面进度提交携带当前账号/草稿/输入指纹。详见 `artifacts/P4.402/verification.md`。
- **P4.403（规划时钟）**：默认规划时间改为可前进生产时钟（`setEvaluationClock` 注入点），不再回退到快照 `serverAtUtc/importedAtUtc`；显式 `setEventEvaluationTimeUtc` 优先。`PlannerProblemContext` 保存锚定 `evaluationTimeUtc` 与 `planningValidUntilUtc`（最早未来活动/关卡边界与区服 04:00 日切），并纳入输入指纹。缓存有效期内不因时钟秒/毫秒变化重算；跨边界或重开使旧评价/采用失效并重建。`EventScopeFilter` 对整窗未开始的活动最终原因优先 `outsideFarmingWindow`，未来已确认有统计仍可规划。详见 `artifacts/P4.403/verification.md`。
- **P4.404（零预算性能与曲线隔离）**：`sheba.js` 在扩展状态前计算当前预算点的安全乐观 AP 上界（当前 AP + 未来各窗口自然 AP + 当前库存及全部可达奖励/返还苹果 AP，分别受 `appleCountLimit`、`grossLimit`、每类苹果 `limit` 和库存/储备约束）；仅当该上界小于全局最低单场 AP 时跳过该状态。编译器保留库存 horizon 上界，不删除其他预算点库存/变体。`OptimizerWorkspaceEvaluator` 只对候选数≤200 且候选×预算格点≤4000 的小问题同步内联曲线，其余先发布当前预算方案再惰性附加曲线。bundle 与摘要由 `build_bundles.cjs` 重建。详见 `artifacts/P4.404/verification.md`。
- **P4.405（QuickJS 关闭）**：`QuickJsHost.dispose` 共享 Future；空闲时发送 `dispose` 并等待明确 isolate 退出（正常路径取消失效 timeout 计时器），有在途命令时立即杀 isolate、失败 pending、关端口。`abortSync` 供同步 owner 释放；`QuickJsSolverWorker`、`SolverJobCoordinator`、`OptimizerWorkspaceEvaluator` 均共享关闭 Future 并提供同步中止路径；`WorkspaceController.dispose` 走 `disposeNow`，迟到/在途结果取消且不能复活。详见 `artifacts/P4.405/verification.md`。
- **P4.406（验收闭环）**：正式页面长期覆盖 J0–J4、后排/锁定礼装实例/次数锁/页面进度/新快照/冷重开、双草稿与同名 CN/JP；跨区服与真实固定日期夹具统一使用外部受控时钟，不再依赖快照时间冻结。批末全量 app 151/151、全部包与适配器测试及分析通过，独立隔离原始审计 29/4/0 且兼容组 5/5。详见 `artifacts/P4.406/verification.md`。
- **P4.501（次数锁归属）**：`_completedRunsByLocks` 仅用有效 `actualChoiceId` 与当前锁当前覆盖范围对账，历史可复用 lockId 不再在明确 choice 不匹配时越权抵扣；缺 choice 的旧记录保留原样、不猜测，并通过 `activeUnreconciledExecutionEventIds` 与锁编辑器待核对提示显式暴露。仅改标签/额度保留进度，部分重叠编辑只保留仍覆盖实际选择的交集，重叠锁、重试、撤销、重排与重启沿用同一台账口径。详见 `artifacts/P4.501/verification.md`。
- **P4.502（阶段记账）**：汇编器从真实候选携带 `choicePhaseById`/`choiceEnemyVersionById`/`choiceQuestNameById`；`PlannerStepBreakdown` 与进度选项带入阶段元数据；`PlannerExecutionCompatibility.matches` 统一 UI 选项启用、控制器首次校验与 SQLite 写入前复核，window/event/quest 与 phase/enemyVersion 必须一致。旧 choice ID 仅按精确 `p:/v:` token 回退，单侧或不同元数据拒绝，合法同阶段换队放行。详见 `artifacts/P4.502/verification.md`。
- **P4.503（合法配置可选与可辨）**：新增按当前编译问题缓存的 `PlannerLegalChoiceOption` 合法域展示模型；锁编辑器与记账选项分离，锁选项按关卡/模板分组、搜索/按需展开、列表视口虚拟化，标签显示开放位从者/礼装/满破/阶段等玩家可识别信息，不输出内部 choiceId；已选与锁绑定摘要同步显示，失效旧绑定保留并标明可纠正。大合法域记账改用按需搜索选择弹窗，面板按草稿 key 隔离；当前无解但合法域存在仍可编辑/纠正锁。详见 `artifacts/P4.503/verification.md`。
- **P4.504（跨时段自动刷新）**：控制器只调度下一条活动 farming/商店/关卡开放关闭边界或区服 04:00 日界（以及活跃草稿 `planningValidUntilUtc`），仅在前台且非显式规划日期启用；壳暂停/销毁/切号取消，恢复前台与导航/标签激活同步复核。跨界后重算活动解析、失效旧采用并按新时钟重排；显式日期、需求库存、活动勾选与既有 CN/JP/未来有统计窗口语义不变。详见 `artifacts/P4.504/verification.md`。
- **P4.505（跨时间窗稳定身份与次数锁继承）**：`PlannerWindowIdentity` 以区服与原始 UTC `[start,end)` 生成版本化稳定窗 ID（`w2_<region>_<startMs>_<endMs>`）；`PlannerProblemAssembler` 先按原始活动/关卡边界切出业务窗并赋稳定 ID，再按 `asOfUtc` 丢弃已结束窗、裁剪当前窗；求解器只保留临时顺序，持久 choice/lock 使用稳定窗身份。过期锁退出当前请求并记 `expiredUserLockIds`，保留草稿与历史、不迁移后继窗；旧 `w_cn_N` 仅在旧序号语义与区服/关卡阶段配置唯一可证时自动映射并记 `legacyChoiceIdAliases`，歧义保持原数据并以 `optimizer.lock_legacy_window_reselect_required` 阻断采用、提示重选时段；执行台账按已证明别名保留历史进度。锁分组、选项、已选与绑定摘要显示区服本地起止时间，步骤段与进度选择使用同一可见时段标签。详见 `artifacts/P4.505/verification.md`。
- **P4.506（执行记录与次数锁统一口径）**：新增 `PlannerLockAccounting`，以已证明的稳定 choiceId 归属执行台账并计算净完成量（旧锁配新记录、旧锁配旧记录、新锁配旧记录、新锁配新记录统一；重叠锁各计一次、重试/撤销按台账签名增量、未证明旧编号不猜测）。`PlannerProblemAssembler` 先解析锁（当前目录/选区/业务窗 + 草稿持久化 `legacyChoiceIdAliases` 证据），再按实际台账事件计数，最后编译 `SolverLock`；`WorkspaceController._ensureDraftAssembly` 传入真实 `ExecutionProgressEvent` 与草稿别名，Draft JSON 最小增量保存 `legacyChoiceIdAliases`（不改表结构，保存/改名/改上限/等价重存跨冷启动保留历史归属）。界面显示、记账校验、重排、采用前复核与最终求解请求共用同一口径；实际改绑不转移旧完成量。验证独立原件筛选 3/3、正式回归 4/4、P4.505 8/8、关联 22/22、analyze 0、check 27/27、demo 0；详见 `artifacts/P4.506/verification.md`。E1/E4仍由下一卡处理。
- **P4.507（原始业务边界与旧锁继承证据）**：`PlannerProblemAssembler` 在固定目录/选区/规则后，先从所选活动的目录关卡（重复可刷、AP 合法、有效 Chaldea 统计）收集原始业务起止并合入切窗边界（含已关闭或未开启的静态合法关卡，仍不进入当前候选），再以同一 `asOfUtc` 求可刷 profile 并分配版本化稳定 `w2_<region>_<startMs>_<endMs>` 身份；自然关本不再合并其他活动窗。旧 `w_cn_N` 解析除唯一窗口证明外，持久化草稿 `legacyChoiceIdAliases` 与 `pendingLegacyChoiceIds` 证据：原证明目标因选区拆分/合并消失且未自然过期时不再自动重绑，保留原锁并阻断采用，只有真实锁编辑器明确按可见时间重选保存才清除待确认；自然时间流逝到目标窗结束后按过期锁退出当前请求，不迁移后继窗。执行记录与锁解析共用同一映射，过期事实与历史页保留。验证独立原件 `audit6_extra_test.dart` 5/5、上两轮原件 14/14、新增正式回归 3/3（E1 边界/+7s/冷开、E4 合并与拆分、唯一正例）、全量 app 61 文件 178/178、`dart analyze lib test` 0、check 27/27、demo 0；详见 `artifacts/P4.507/verification.md`。
- **P4.508（旧执行覆盖判定、历史核对与草稿等价性）**：`PlannerLockAccounting.settle` 统一按执行证据候选集与次数锁业务配置/原始 `[start,end)` UTC 区间并集结算：全候选覆盖按真实 `runsDelta` 只计一次；全不交计 0；部分交叠、空候选或证据不足需核对，核对前不计入并硬阻断采用与写库。重叠锁各计一次，撤销沿原事件证据抵消（重复撤销不重复扣减），同操作幂等而新操作重验上限；候选集只增不减，范围缩小/截断不反推唯一或无交集。`PlannerProblemAssembly` 将统一结算放入 `PlannerProblemContext`，显示、实际 `SolverRequest`、重排、回放、采用校验与记账共用；草稿可选 JSON `executionChoiceEvidence` 持久化源旧 choice、可能稳定 choice 集与玩家确认，原始执行行不改写；真实页面增加独立「旧执行核对」面板，展示执行 ID、识别配置、场次与区服本地时段，支持明确选择、保存、取消，确认后保存/冷开保持。`PlanDraftConfig` 别名 Map 哈希按键排序，与无序相等性一致。验证基线 `audit7` 3/6→最终 6/6、原上三轮 19/19、新增 `p4_508_execution_coverage_test.dart` 8/8（含 F2 全覆盖自动计 1、不同 eventId 额外写入拒绝且无库行、max=2 正对照、F1 早/晚确认与取消/撤销/冷开、三锁交叉与范围缩小）、全量 app 62 文件 186/186、`dart analyze lib test` 0、check 27/27、demo PASS；详见 `artifacts/P4.508/verification.md`。

- **P4.509（执行记录拆窗核对、跨步骤身份与修订一致性）**：`PlannerExecutionKeys` 以结构化 `(stepId,eventId)` 作为结算、待核对列表、候选证据、确认保存、撤销寻址与已撤销集合的键；SQLite 主键、账本与面板状态均按完整执行身份区分，只有计划内唯一事件编号才继续兼容旧裸 eventId 证据。旧裸键遇到同号多执行时不选首条、不复制两条、不静默丢账：受影响锁因 `evidenceAmbiguous` 待核对并硬阻断，未受影响锁/操作保持原判，结构化确认可逐条解除。稳定整段记录的窗口被后续选区拆成多段时，`PlannerProblemAssembler` 按原始 UTC 窗口与当前有效切分边界生成同配置的完整事实候选（包含过期/锁外分段），新格式记录在页面可选前段或后段、取消、保存、冷开、撤销均一致；确认不改原执行行与锁。记账/撤销成功后仅失效该草稿装配缓存，重排与实际求解共用按最新台账结算的 `completedRunsByLockId`，并同步写入 `plan_revisions.inputs_json`，首次结果即一致，同操作重试不增行不生伪修订。P4.509 独立审计限定 P4.508 对“核对可完成、重排共用同一结算”的 VERIFIED 表述超出其独立验证范围——只走整段旧编号或只下单次记账不会暴露拆分后稳定记录与新记录分锁计数错位。验证基线 audit8 组合 G0/G2 通过、G1/G3 业务失败、修订 G4 业务失败 → 修复后 5/5；新增 `p4_509_execution_split_identity_revision_test.dart` 10/10（G0/G1 前段/后段/过期分段/取消/冷开/单次撤销、G2/G3 不同与同号独立计数、换序与逐条撤销/重复撤销、旧裸键歧义与逐条确认/关闭重开、G4 记账重试撤销与冷开修订）；全量 app 与独立原件统计见 `artifacts/P4.509/verification.md`。

- **P4.510（连续拆窗核对、历史撤销与待核对计数）**：`PlannerLockAccounting.selectableChoicesFor` 以执行原始配置、已确认范围（仅作为有效上界）、历史证据候选和当前有效切分边界生成有依据、不重叠的 UTC `[start,end)` 原子分段；页面展示、确认提交校验与结算统一使用该结果，父段在存在更细边界时不再作为终值，已确认父段可继续细分且不恢复被排除时段。历史撤销的来源解析、已冲销集合、最后一条可撤销选择的定位与写入前复核统一为：优先精确 `(stepId,eventId)` 的正向原执行，再允许唯一正向旧来源，多义时拒绝且不猜选；账本与次数锁结算复用同一规则，数据库与内存路径采用一致的确定性排序，重试或失败不产生新行或伪修订。次数锁区域与旧执行核对面板共用实际待核对执行行列表计数（同号不同步骤按两行计，单行涉及多锁只计一行），零时沿用隐藏空态。验证：独立 audit9 scope 2/4、identity 1/3 → 4/4、3/3；新增 `p4_510_scope_reconcile_reversal_count_test.dart` 修前 3/10 → 修后 10/10；全量 app 64 文件 206/206、独立审计合计 37/37、account/optimizer 包测试 26/26 与 33/33、各包 analyze 0、check 27/27、demo exit 0、真实 QuickJS 生产路径验证。详见 `artifacts/P4.510/verification.md`。
- **P4.511（错误结算保护与基线冻结）**：`PlannerExecutionSettlement` 增加不可变 `unresolvedLockIds`、`ambiguousReversalEventIds`、`reversalConflict`、`rawNetRuns`、`version` 与统一阻断判定；`PlannerLockAccounting` 在读入/证据边界统一细分与撤销归因：原始行不改写，多义撤销先计算所有可能来源对每条锁的净影响，影响一致按确定净数结算但保留身份不明标记，影响不一致只标受影响锁未决，链式/缺失来源记冲突；不把“原行身份不确定”误作“净影响不确定”。采用复核以同一结算完成数 + 实际方案逐 choice 场次核对原始用户锁 `min/max`，不验证被自身扣减后的请求；结算版本纳入规划输入指纹。基线隔离副本 `audit10` 3/6（K1/K3/K5 业务失败）→ 修后 K4/K5 精确 `net=1 done=1 remaining=1..1 extra=1 adopted=true`；新增独立参考模型测试（7 时间 + 8 账本设计向量，不导入生产结算）与采用门禁测试共 4/4，既有 P4.508–510 回归 28/28，`dart analyze lib test` 0。本卡仅声明错误采用保护，后续消费者切换与完整组合验收分属 P4.512–515。详见 `artifacts/P4.511/verification.md`。
- **P4.512（统一时间证据与持久化）**：新增 `PlannerLockAccounting.mergeEvidence` 统一读入后的证据规范化——候选集只增不减，确认值仅在同配置、合法稳定区间且不越过原始稳定区间时保留，旧编号由合法确认作为上界；装配器、结算扩展、控制器确认保存与草稿证据合并均走该入口，保证可见候选、可保存答案、持久化与冷开恢复一致。`p4_512_time_vectors_test.dart` 生产结算对 T1–T7 与独立时间模型逐项一致；`p4_512_scope_persistence_test.dart` 覆盖 K0–K3 锁内外分支、动态交集保存/冷开、旧 `w_cn_1` 二次拆分与 B→C→B 连续替换不恢复已排除范围；冻结 `audit10` 6/6，受影响/P4.511 回归合计 38/38、`dart analyze lib test` 0。详见 `artifacts/P4.512/verification.md`。
- **P4.513（统一执行账本与撤销机制）**：`PlannerLockAccounting` 将撤销原行身份与锁净影响分开结算，先精确步骤/事件、后唯一剩余来源，多义组按候选原行对每条锁覆盖是否一致判确定/未决；`unresolvedLockIds` 只标受影响锁，`reversalConflict` 标链式/缺失来源，`ambiguousReversalEventIds` 冻结无把握来源的新撤销。`ExecutionProgressLedger.revert` 拒绝跨 stepId 重复冲销与以负向行为源；`AccountStore.recordExecution` 的四元组单事务去重已覆盖真实双路径。生产 L1–L8 向量测试 1/1、L3 页面测试 1/1、K4/K5 均 `done=1 remaining=1..1 extra=1 adopted=true`，G3/H4–H6 与专项 24/24，optimizer 34/34，app/optimizer analyze 0。详见 `artifacts/P4.513/verification.md`。
- **P4.514（切换全部消费者）**：`WorkspaceController._settlementForTab` 成为页面总数、分锁数、待核对/核对、确认归属、求解、重排、修订、采用和写入校验的唯一结算入口；不再保留 SQL SUM/内存净数、旧 `completedByLock` 别名推断、空 choice 手工扫描或草稿证据直读等旁路。修订记录与规划指纹纳入 `settlementVersion` 及草稿锁/证据/旧别名；模拟事实落库后崩溃重建测试 1/1（1 行不重复、版本与修订一致），双草稿/同名 CN JP/迟到响应/生命周期/结算 51/51，`dart analyze lib test` 0；旧路径迁移与删除清单见 `docs/handoff/P4.514-consumer-migration.md`，证据 `artifacts/P4.514/verification.md`。
- **P4.515（组合验证与收尾）**：1,920 小域穷举（15 原始集合×16 锁集合×8 边界开关）逐组验证确认/保存读回/重排幂等，独立参考补充“确认片段与锁部分相交=待核对”契约；64×40=2,560 固定种子状态序列逐步对照独立模型，覆盖事实记录/重试/撤销、锁增改删、确认/取消/保存恢复/范围边界，具备失败保存与删除最小化（自测 6→2，正式 0 失败）。三类隔离故障注入 clean K1/K3/K5 全绿、注入后业务断言必败（非编译/超时）。正式 App 222、account 26、optimizer 34、analyze/Node check/demo 全绿；独立审计 40/40 校验未变、overlay 分组 43/43 全绿。详见 `artifacts/P4.515/verification.md`。

- **P4.516（阻止超额冲销与完整撤销虚假未决）**：`PlannerLockAccounting` 先按完整操作键 `(stepId,eventId)` 去重同操作重试，区分独立负行；撤销来源优先精确步骤/事件，强制整笔相反量值，超额、部分、链式、缺失、重复消费独立负行均进入 `reversalConflict` 并保留原始行；精确或唯一完整抵消来源进入 `neutralizedSourceKeys`，对任意锁贡献恒 0，不再生成虚假时段待核对，未抵消的真实待核对项保留。独立参考模型同步校验量值与完整一一匹配。新增 `p4_516_settlement_reversal_guard_test.dart` 7/7；隔离 `audit11` M0–M4 通过，M5 仍 22/96 差异留给 P4.517；受影响 19/19、analyze 0。详见 `artifacts/P4.516/verification.md`。

- **P4.517（关联撤销的来源与净影响分离）**：精确步骤来源预留后，fallback 负行按 `(targetEventId,完整量值)` 分区；同分区内为完全二分匹配，负行多于原行判冲突。每锁按源行 `covered/notCovered/reviewRequired` 与未匹配数 `u=n-m` 判定：`u=0` 时所有合法配法耗尽全部源行、净贡献恒 0 且保留来源歧义；`u>0` 时按未匹配覆盖数下上界判定确定或仅标该锁未决。来源身份与净影响独立输出，不猜配、不允许重复撤销。M5 96/96 差异归零，新增 `p4_517_linked_reversal_net_impact_test.dart` 3/3（手算断言、24 行序置换、96 组三方一致、生产 AccountStore 同库冷开真实采用链），合并回归 16/16、L3 页面与 G4 通过、隔离 `audit11` 6/6、目标 analyze 0。详见 `artifacts/P4.517/verification.md`。

- **P4.518（整合随机、真实持久化契约与故障注入收尾）**：`p4_515_random_state_sequences_test.dart` 重写为 64 seeds×40 步=2,560 步的统一状态序列：同一份事实、真实 `AccountStore` 与 `ExecutionProgressLedger`、证据/锁/计划草稿、生产 `PlannerLockAccounting.settle` 与独立 `refSettleCombined` 逐步对照，覆盖 13 类动作（新增/取消事件与拆并窗、锁增改删、确认/取消/保存恢复、记账/重试/撤销、快照范围更新），有效动作 2,276 + 前提不足 284，正式 64 seeds 全过且失败目录无 JSON。新增 `p4_518_persistence_contract_test.dart` 1/1：真实 `createPortable→registerAccount/createBlankPlanDraft→AccountStore.recordExecution→confirmLegacyExecutionAttribution→saveActiveTab→saveDraft` 写 SQLite，连续两次销毁重建冷开验证确认 choice、可选取间、待核对=0、完成=1、净=1；K1 注入下该契约测试和 P4.512 K1 页面同时失败。三类项目外隔离故障注入 clean K1/K3/K5 规则/边界与页面全绿，注入后每类两层均为业务断言失败且无编译失败（K1 保存前剥离 `confirmedChoiceId`，K3 旧号只返回确认父段，K5 多义组跳过负行投影）。正式隔离副本 App 233/233、`dart analyze lib test` 0、9 packages 158/158 与 7 adapters 49/49（各 pub/analyze/test 0）、Node check 27/27 与 3,968 fixture outcomes、demo exit0；独立 overlay 冻结组 25+4+1+4+3+6=43/43 且 M 组 6/6、M5 96/96；审计原件 SHA256 48/48 未改。详见 `artifacts/P4.518/verification.md`。

- **P4.519（完整事实判定撤销合法配对与可撤销范围）**：执行事实投影（`PlannerExecutionIdentityFact`/控制器 `factsOfRecords`）保留 `actualChoiceId`；配置身份剥离窗口 token（稳定/旧编号/拆窗同配置等价，关卡/阶段/模板/编成/茶不同不等价），空选择/空 `b:` 配置为缺失而非具体配置，缺失与已知相容、仅两个已知不同配置矛盾。全部负行（含空引用）参与分类：空引用、链式、缺失目标、量值不符、精确步骤配置矛盾、无可用来源及整体不存在覆盖所有有效负行的合法一对一匹配均报冲突且保留原行/不扣总数；fallback 按 `(reversedEventId,|runsDelta|)` 分组，有界二分图匹配判定覆盖可行性，强制边/禁用源匹配求可能消费来源、来源多义与必须匹配集合，需要净贡献区间时用有界 0/1 最小费用流求每锁匹配覆盖数上下界；所有合法配对净贡献一致才结算，否则只标受影响锁未决。`lastRevertableSourceIndex` 只冻结已消耗或任一合法配对可能消耗的原行键，N6 同号 `+2` 行仍可撤销且步骤过滤一致。仓库两个独立参考模型同步加入配置相容、空引用冲突与按合法匹配可能消费源判可撤销。基线隔离 N7 `productionErrors=168/referenceErrors=168/missingOnly=34,missingErrors=0`，N1/N3/N4/N5/N6 业务失败、N0/N2 通过；修后 audit N0–N7 全过（N7 `366: productionErrors=0/referenceErrors=0/missingOnly=34/missingErrors=0`；N1/N4/N5 明确冲突并拒绝采用/新增，行数与修订增量为 0；N3 恢复采用与新增；N6 纯选择器返回索引 2），M0–M5 6/6 且 M5 96/96 零差异；新增 `p4_519_configuration_truth_test.dart` 9/9（N7 366 组独立枚举、N0–N5 真实 SQLite 冷开采用/写入门禁与 N5R 可写容量对照），受影响正式回归 11 文件 47/47（含 T/L、K4/K5、G4、改写的 P4.510 配置语义断言与新配置回归），`dart analyze lib test` 0。详见 `artifacts/P4.519/verification.md`。

- **P4.520（配置负行随机覆盖、配置域固化与收尾验收）**：`p4_515_random_state_sequences_test.dart` 正常随机 64×40=2,560 步保持同事实拆窗/确认/撤销/重试/重排/保存恢复，`fact.reverse` 生成正确配置（134 次）与缺配置（61 次）负行，前提不足 2 次；故意矛盾/空引用负例另置 32 固定 seed 测试，各有 32 次正常对照可行、32 次配置矛盾与 32 次空引用冲突被阻断且参考模型同判、原行保留，并具备 seed/首个偏差/最短合成重放失败产物。同步修正 `refSettleCombined` 对配置不兼容但同组未消费正行的覆盖不确定判定。新增 `p4_520_configuration_domain_test.dart` 2/2：手算已知+未知混合与五例全排列，366 组合×5 行序（1,830 次）生产与独立参考零差异。三类隔离故障复验：clean 规则组与三页面全绿，K1/K3/K5 注入后规则/边界层与页面/采用层均业务断言失败（K5 按新 `ambiguousGroups/sources` 结构等价注入并记录）。最终暂存树隔离副本正式 App 245/245（原 233 全保留 + P4.519 9 + P4.520 3）、analyze 0；9 packages 158/158、7 adapters 49/49；Node check 27/27 与 3,968 fixture outcomes、demo 0；独立原件 43/43 + M 6/6（96/96）+ N 8/8（N7 366/366 生产与参考零差异），审计目录 51/51 哈希未变。详见 `artifacts/P4.520/verification.md`。

### 已交付的独立检查（不抵消 P4 接入验收）

在基础 24 项之外，另附 [双窗穷举对照](../../packages/optimizer/test/windows.test.cjs)。仓库根运行 `node docs/handoff/ops/check.cjs` 会同时跑两份测试。第一份含 120 组双关卡独立枚举，第二份固定种子生成 240 组双窗实例：每窗最多 3 次、两队、首窗达标返还、后窗指定队伍有最低次数、跨窗共享羁绊。对照程序不调用求解器的支付与转移代码，直接计算每个次数向量是否有足够启动资金、至少需要的苹果量和相应目标值。首窗同一 AP 成本的返还关卡可前置，所以只要首次奖励前确有两场成本，就可检查返还后的总量；该简化只对这组夹具有效。正式接入后补充多果种、过期茶壶、互斥商店、多石门槛、真实引擎回放和性能检查，不得仅凭这些样例勾掉 P4.06。
