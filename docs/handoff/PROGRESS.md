# 示巴 · 交付账本

表中 **38 个步骤指桌面应用开发**，不是已经完成的工作。已有交接资料、演示与 JS 内核是起点，不据此把任何 Flutter 步骤标为完成。顺序自上而下。编号关联手册：[01 基座与验收](01-ROADMAP.md) · [02 联合规划](02-OPTIMIZER.md) · [03 业务](03-MODULES.md)；每一步都要应用 [04 桌面规范](04-UI-SPEC.md)。

每步在提交中将 TODO 改为 VERIFIED，填“命令或用例 ID、通过数、验收范围”。推送到目标分支并核对 SHA 后才算 DONE。自身 SHA 不写回自身；从提交主题与本地收据追溯。阻塞写入本机 `.local/sheba/session.md`，切勿伪造通过。真实验收和模拟测试要分开。

| 步骤 | 目标 | 手册 | 验证 | 公开证据摘要 |
|---|---|---|---|---|
| P0.01 | 工具链与版本身份 | 01 | VERIFIED | check.cjs 25/25+3968 UI；preflight.test.cjs 6/6；preflight/check.cjs 实测 Flutter 3.50.0/Dart 3.14.0、归档与引导器 SHA-256/签名、pub.dev 隔离缓存通过；本机缺失 MSVC/SDK/CMake，Windows 原生构建路线 BLOCKED 待决策 |
| P0.02 | Windows 空壳启动和包分层 | 01 | VERIFIED | VS Build Tools 18.13.2/MSVC 14.52/Win11SDK 26100/CMake 4.3.1 preflight PASS；contracts 11/11+app 10/10+analyze 0；Windows debug 构建 SHEBA.exe 并实机启窗「示巴 · SHEBA」(1280x720) 正常关闭退出码 0；check.cjs 通过 |
| P0.03 | 上游版本、许可与最小适配 | 01 | VERIFIED | verify.cjs --require-checkouts 6/6 PASS（4 锁定上游 SHA/LICENSE/anchor/无子模块 + NOTICES.md + 5 合成夹具 SHA-256）；upstream.test.cjs 7/7（含 SHA/许可/锚点/夹具篡改负例与干净树重建）；4 公开适配包（chaldea_laplace/bond_js/converter_js/fgocapture）analyze 0 问题且 dart test 9/9 PASS；check.cjs 通过 |
| P0.04 | Laplace 逐动作对照探针 | 01 | VERIFIED | sync_upstream.cjs 从锁定 Chaldea 980ee5c 复现抽取 113 个真实核心文件并解耦 db/AtlasApi/弹窗/日志端口；未改动的上游 Chaldea 980ee5c 离线生成 3 面 12 动作最低乱数(random=900)金标并登记 tests/fixtures/index.json；adapters/chaldea_laplace analyze 0 问题且 flutter test 9/9 PASS（逐动作 0 差异、1099/damageSelections 强制回落 900、差异定位 Wave/Turn/Action/field、2x 重放与并发会话隔离、缺技能/缺换人决策负例、严格 HttpOverrides 断网）；verify.cjs 6/6、upstream.test.cjs 7/7、check.cjs 通过 |
| P0.05 | JS 宿主三组探针 | 01 | VERIFIED | 核验锁定 ElvynForge/flutter_js@94bb036 Windows x64 quickjs_c_bridge.dll（MIT，677,376 B，SHA-256 校验，省去缺失符号 jsSetMemoryLimit），以 Dart 3.14 Native Assets(hook/build.dart) 零插件符号链接打包；adapters/js_host 实现独立 Worker Isolate + SHA-256 白名单 loadFixedAsset + 无 eval 的 jsCall callJSON + dispose，build_bundles.cjs 可复现产出 3 份 ES2020 脚本与摘要；adapters/js_host analyze 0 且 flutter test 4/4 PASS（Probe1 winter 逐字段对齐 Node、Probe2 bond 1 锁定+1 可调位越过/已领/缺点数与禁用梦火对齐 Node、Probe3 converter 3W3T/3W4T/缺动作对齐 Node、宿主篡改/未知函数/6 次连续零残留/dispose）；app analyze 0 且 flutter test 11/11 PASS（含 3 脚本 rootBundle 打包探针）；verify.cjs 6/6、upstream.test.cjs 7/7、check.cjs 通过 |
| P0.06 | 设计系统和多标签工作区 | 01 | VERIFIED | 实现 SHEBA 浅/深双色设计系统（ThemeExtension 对比度自检 >=4.5:1/3.0:1、等宽数字、缺失待补充与 0 分离、单轴折线图、冻结首列数据表、可调分割面板）与多标签对象工作区（accountKey+objectType+instanceUuid 去重、深拷贝草稿、未保存关闭撤销与保存失败重试/放弃、CN/JP 同名切号与请求版本号防污染、Ctrl+K/Tab/W/Shift+T/S/Z/F6/Esc 键盘流、SQLite v1->v2 迁移与 800x600 最小窗口保护）；contracts 11/11、app analyze 0 与 flutter test 26/26 PASS（含 1440x900/1280x720/1024x768/800x600 x 深浅色 x 100%/125%/150% 24 格零溢出与零反模式检查）；Windows debug 构建 SHEBA.exe 并实机启窗「示巴 · SHEBA」(1280x720) 正常关闭退出码 0；check.cjs 通过 |
| P0.07 | 游戏数据更新、缓存与回滚 | 01 | VERIFIED | 实现独立只读资料库 packages/game_data（gamedata/catalog.db+内容寻址 blobs/+staging/ 与 userdata/ 物理隔离，低盘检、增量复用、大小/MD5/本地 SHA-256 校验、结构与引用完整性检验、单事务指针切换、崩断恢复、单事务回滚、旧计划版本固定防 GC、CN/JP 活动统计门槛与未来视零编造边界、cache/images 懒加载占位与授权分离）及 adapters/chaldea_data 动态分片解析（零 AtlasApi 联网）；接入 app 离线启动/区服切换/手动刷新/回滚 UI；game_data analyze 0 且 7/7（覆盖 10 项更新/断链/损坏/错区服/崩断/回滚/幂等/离线/计划固定/活动统计矩阵）、chaldea_data 3/3、contracts 11/11、app analyze 0 且 28/28 PASS；Windows debug 构建 SHEBA.exe 并实机离线启窗验证三层目录隔离(userdata/gamedata/cache)与正常关闭退出码 0；verify.cjs 6/6、upstream.test.cjs 7/7、check.cjs 通过 |
| P1.01 | 三层存储与账号身份 | 03 | VERIFIED | 新建纯 Dart 包 packages/account（AccountIdentityResolver 确定性不透明 UUID AccountKey <-> (region,channel,gameUserId) 严格隔离国/日服同号并保留超 int64 渠道 appUid，拒绝未确认渠道与区服错配；SQLite v1->v2->v3 迁移与失败回滚，区分 Layer1 gamedata/catalog.db 与 Layer2 不可变快照/DataPresence(0/缺失/继承)/去重/历史顺序/同刻冲突/回滚 及 Layer3 计划修订/幂等执行进度；PortableDatabaseManager 实现 VACUUM INTO+SHA-256 清单导出与临时库完整性校验恢复，拒绝篡改/损坏归档）；接入 app 登记账号身份与隔离工作区；account analyze 0 且 6/6、contracts 11/11、game_data 7/7、app analyze 0 且 31/31 PASS；Windows debug 构建 SHEBA.exe 并实机启窗「示巴 · SHEBA」(1280x720) 验证三层目录与正常关闭退出码 0；verify.cjs 6/6、check.cjs 通过 |
| P1.02 | 导出文件解析与校验 | 03 | VERIFIED | 实现纯函数白名单解析校验链路 packages/account/lib/src/import（CaptureDecoder/CaptureNormalizer/CaptureValidator/CaptureImportPipeline：原始<=32 MiB/解码<=48 MiB/深度<=32/表行<=50000 限额与防炸弹有界解压，按内容识别明文 JSON、Base64、URL 编码/URL 安全 Base64、BOM 与 gzip，展开单元素/cache.replaced/mstData；零落库拒收凭据文件、Chaldea 个人备份、增量响应、多账号混入、缺身份与负值；严守 DataPresent(0) 与 DataMissing 分离、总石与免费/付费石交叉核验不重复相加、单一权威货币、排除已撤回卡并合并冠位/追加技能/纹章/指令卡/保管室与玛修 5+exceed 上限，保留未知 ID 待重映射与批量独立解析）；接入 app 桌面手动导入预检与确认提交 UI；account analyze 0 且 13/13、contracts 11/11、game_data 7/7、app analyze 0 且 33/33 PASS；Windows debug 构建 SHEBA.exe 并实机启窗「示巴 · SHEBA」正常关闭退出码 0；verify.cjs 6/6、check.cjs 通过 |
| P1.03 | 快照、历史比较与账号报告 | 03 | VERIFIED | 实现 packages/account/lib/src/{diff/snapshot_diff,report/account_report}.dart（SnapshotDiffEngine 拒绝跨账号对比，严格区分 DataPresent/DataMissing/DataInherited，库存 100->80 标注为「净变动 -20」绝不误作「消耗 20」，覆盖货币/库存/卡片实例/共享羁绊与上限/卡池原始计数差异；AccountReportBuilder 分离已确认库存、待补充缺失项、待图鉴映射项、卡池实录计数与 Layer-3 执行进度对账 500-200=300 幂等重放与快照确认，支持时段过滤、同刻冲突差异预览与回切活动快照）；接入 app 桌面账号报告/历史/净变动对比/回切 UI 与 CN/JP 切换隔离；account analyze 0 且 16/16、contracts 11/11、game_data 7/7、app analyze 0 且 34/34 PASS；Windows debug 构建 SHEBA.exe 并实机启窗「示巴 · SHEBA」正常关闭退出码 0；verify.cjs 6/6、check.cjs 通过 |
| P1.04 | FGOCapture 独立文件桥 | 03 | VERIFIED | 实现 adapters/fgocapture/lib/src/{output_locator,runner,bridge}.dart（FgoCaptureOutputLocator 仅扫隔离任务目录 导入文件/*_toplogin.json 及回退 */chaldea/toplogin_*.json，拒收重解析点/路径越界/过期文件/auth.json/auth_full.json/status.json/meta.json/decoded/_raw 且实行双轮写稳检查、不删改用户文件；ProcessFgoCaptureRunner 固定 argv 与 runInShell=false 按 taskId 追踪并仅终止本任务进程；FgoCaptureSyncCoordinator 严格执行 idle->starting->waitingForExport->parsing->validating->committed/failed/canceled 状态机、退出码 0 无有效文件必判失败、双区多文件逐号确认且取消后丢弃迟到文件）；接入 app（0 新增外部依赖，配置外部 exe 路径、一次性环境确认、实时状态/取消、双区独立确认落库与手动导入并存）；adapters/fgocapture analyze 0 且 9/9 PASS（含 FakeRunner 6 情形矩阵与进程隔离单测），account 16/16、contracts 11/11、game_data 7/7、app analyze 0 且 35/35 PASS；Windows debug 构建 SHEBA.exe 并实机启窗「示巴 · SHEBA」正常关闭退出码 0；verify.cjs 6/6、check.cjs 通过（注：以上为脱敏模拟进程与只读文件桥验收，真机模拟器实测单独列项） |
| P2.01 | 游戏数据版本与账号图鉴 | 03 | VERIFIED | 扩展只读版本化目录 packages/game_data/lib/src/catalog.dart（按稳定 DecimalId 建立 servants/craftEssences/commandCodes/mysticCodes/classBoards/items/wars/events/quests 与图鉴号反查索引，补齐从者再临/技能/追加技能/灵衣材料表与星盘格子材料）与 adapters/chaldea_data（离线解析 Chaldea 980ee5c 分片、零 AtlasApi 联网）；实现解耦 RosterViewBuilder（严格弱序排序、同图鉴号保留多实例差异、共享羁绊严格仅绑一份、保管室可查不进可部署阵容、解码 P1.02 userEquip/userSvtCoin 规范绑定御主礼装与从者硬币且零幽灵未知项、未知 ID 留作「待图鉴映射」并于资料升级后自动补映射、严守 DataPresent(0) 与待补充分离）；接入 app 桌面「图鉴」视图（区服/版本标识、千条虚拟化列表筛选、可调右侧详情检查器、从实例显式创建养成计划、LazyImageCache 离线矢量占位与 CN/JP 切换隔离）；game_data analyze 0 且 13/13、chaldea_data analyze 0 且 4/4、contracts 11/11、account 16/16、fgocapture 9/9、app analyze 0 且 39/39（含 1020 条虚拟化筛选、多实例共享羁绊、待图鉴映射升级修复、P1.02 端到端 userEquip/userSvtCoin 绑定零未知项、CN/JP 隔离与 800x600 零溢出）PASS；Windows debug 构建 SHEBA.exe 并实机启窗「示巴 · SHEBA」正常关闭退出码 0；verify.cjs 6/6、upstream.test.cjs 7/7、check.cjs 通过 |
| P2.02 | 养成与素材需求 | 03 | VERIFIED | 新建纯 Dart 包 packages/material（sheba_material，仅依赖 sheba_contracts 与 sheba_game_data，0 新增外部依赖）：实现无状态 UpgradeCostCalculator（逐项拆解再临/主动技/追加技/灵衣/圣杯含玛修 80->90 免费/3-5★芙芙/从者硬币/梦火/职阶星盘与 QP 分列，保留来源溯源，拒绝 target<cur，缺失成本表返回 DataMissing 绝不按免费算）、统一 DemandLine 与 DemandBuilder（无安全库存与单项截止日；手填 Q=100 保持 100；养成先求和再一次性扣库存 60+30-50=40 经编辑为 15 进求解；预扣外部确定收入写入排除表；删除目标绝不复活）及 S02 库存对账与溢出效用封顶（B=80/Q=100 经 S=80->105->105 保持 Q=100 且剩余 100->75->75，145 相对 100 溢出 45 计分 100）；接入 app 桌面「养成」页面与图鉴「创建养成计划」直连，经 Layer-3 account_plan_revisions 持久化且不被快照覆盖；material analyze 0 且 8/8、contracts 11/11、game_data 13/13、chaldea_data 4/4、account 16/16、fgocapture 9/9、app analyze 0 且 42/42（含图鉴->预填->编辑->溯源->Layer-3 持久化、S02 对账不双计与删后不复活、CN/JP 隔离与 800x600 零溢出）PASS；Windows debug 构建 SHEBA.exe 并实机启窗「示巴 · SHEBA」正常关闭退出码 0；verify.cjs 6/6、upstream.test.cjs 7/7、check.cjs 通过 |
| P2.03 | 活动筛选与直接掉落 | 03 | VERIFIED | 扩展 packages/contracts 精确 BigInt 约分有理数运算（RationalQuantity +/*/multiplyInt）、packages/game_data（CatalogEventWindow 兑换期判定、CatalogQuest 阶段/敌人版本/基础羁绊/次数上限、EventScopeFilter 关卡时间窗与多原因细分）与 adapters/chaldea_data（离线解析阶段/版本/羁绊/上限，零 AtlasApi 联网）；在 packages/material/lib/src/event_drops.dart 实现 EventDropEngine 与无损 QuestProfile（严格执行 用户选择 ∩ Chaldea 有效统计 ∩ 可刷时间窗，兑换期不可刷本、缺统计子关单独排除、无统计活动不可纳入候选、国服未来视零编造；保留直接素材/活动货币/积分全部掉落，精确计算每堆固定 +k 与百分比 +p%，缺堆数时停用 +k 并标明诊断绝不默认当场次；仅允许对已收录 Chaldea 关卡作可撤回个人修正并保留原值/时间/数据版本与一键恢复）；接入 app 桌面「活动」视图与 Layer-3 account_plan_revisions（plan_id=event_drop_scope）持久化，资料升级不自动勾选新活动且快照同步不覆盖用户选择；material analyze 0 且 12/12（8 P2.02 + 4 P2.03，覆盖 A/B/C 准入、5400/1800/+1->72、100/+50%->150、+3 动态礼装重算、缺堆数停用、可撤回修正、兑换期排除与版本升级不自动勾选）、contracts 11/11、game_data 13/13、chaldea_data 4/4、account 16/16、fgocapture 9/9、app analyze 0 且 45/45（含 3 项 P2.03 桌面 UI、Layer-3 持久化、CN/JP 隔离与 800x600 零溢出）PASS；Windows debug 构建 SHEBA.exe 并实机启窗「示巴 · SHEBA」正常关闭退出码 0；verify.cjs 6/6、upstream.test.cjs 7/7、check.cjs 通过 |
| P2.04 | 商店、点数、箱池与返还 | 03 | TODO | — |
| P3.01 | 已解锁羁绊与奖励门槛 | 03 | TODO | — |
| P3.02 | 指定阵容、可调槽位与礼装约束 | 03 | TODO | — |
| P3.03 | 逐池攒石与羁绊联动 | 03 | TODO | — |
| P3.04 | 抽卡模拟和多池预算 | 03 | TODO | — |
| P4.01 | 编译器：转换真实输入 | 02 | TODO | — |
| P4.02 | 后台 JS 求解与请求隔离 | 02 | TODO | — |
| P4.03 | 时间窗与间接收益、现金流重放 | 02 | TODO | — |
| P4.04 | 队伍、次数、分段苹果约束与冲突 | 02 | TODO | — |
| P4.05 | 四种方案、曲线与对比 | 02 | TODO | — |
| P4.06 | 独立验算与长线求解加速 | 02 | TODO | — |
| P4.07 | 进度与快照重排 | 02 | TODO | — |
| P5.01 | Laplace 运行边界 | 03 | TODO | — |
| P5.02 | 最低乱数与逐回合验证 | 03 | TODO | — |
| P5.03 | 共用时间线和编辑器 | 03 | TODO | — |
| P6.01 | 共享配队检索、导入与另存 | 03 | TODO | — |
| P6.02 | BB 脚本基础转换 | 03 | TODO | — |
| P6.03 | 高级策略、模板与无损往返 | 03 | TODO | — |
| P6.04 | 只导出、逐项复核与版本认证 | 03 | TODO | — |
| P7.01 | 端到端验收矩阵 S01–S12 | 01 | TODO | — |
| P7.02 | 迁移、备份、恢复与账号隔离 | 01 | TODO | — |
| P7.03 | 视觉、交互与性能复核 | 01 | TODO | — |
| P7.04 | Windows 便携包及干净机验证 | 01 | TODO | — |
| P7.05 | 归档与最终交付 | 01 | TODO | — |

## 恢复顺序

1. 读本表和本地 pending；重放上次未成功推送的同一提交，不重复提交。
2. 检查 `git log --oneline --first-parent -50` 与收据；本地失去收据时查远端主分支是否已有该步，禁止重复执行已推送的步骤。
3. 选首个尚未验收的编号，打开对应手册，读该步上下文与前后依赖。修复已验收的步骤用独立的三位后缀，例如 P4.101，另加一行，不修改发布历史。
4. 阶段总结只记录实际运行的命令、承载环境和结果，不能混入账号、访问凭据、录屏或未经处理的日志。
