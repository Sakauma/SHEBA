# 示巴 · SHEBA

面向 Fate/Grand Order 国服与日服的 Windows x64 便携式桌面规划与战斗验证工作台，以未来观测透镜「示巴」命名。项目采用 [AGPL-3.0](LICENSE) 开源许可，全部账号数据仅在本机离线处理。

## 核心能力（v0.1.0）

- **三层便携隔离**：`userdata/`（账号不可变快照、个人计划修订与执行日志）、`gamedata/`（版本化只读离线游戏资料与原子回滚）、`cache/`（可随时清空的图片缓存），国服与日服账号严格按 `(region, channel, gameUserId)` 隔离。
- **图鉴、养成与活动收益**：千条级虚拟化图鉴检索、再临/技能/追加技/灵衣/圣杯/芙芙/星盘消耗拆解、S02 不双计库存对账、Chaldea 有效统计准入与商店/点数/抽箱/苹果返还现金流。
- **羁绊、攒石与抽卡模拟**：共享羁绊与已解锁上限核验（绝不凭梦火库存猜测未来解锁）、分币种整数攒石台账、CN/JP 服务器日历与双向羁绊联动、固定种子可复现多池抽卡模拟。
- **跨活动联合优化**：Windows x64 内嵌 QuickJS 后台求解 `sheba.js`（无 `eval`，取消/超时自动回收 Isolate），支持省果/素材/羁绊/均衡四方案、分段苹果约束、次数锁与反事实冲突解释、独立枚举验算与进度快照重排。
- **最低乱数战斗与只导出脚本**：离线 113 文件 Laplace 最低乱数（`random = 900`）逐回合验证、共用零基时间线编辑器、共享配队解析与「原配 / 我的账号」只读对照、BB 脚本无损往返与原子只导出。

## 便携版快速开始

1. 获取或构建 Windows x64 便携包 `SHEBA-0.1.0-windows-x64.zip`（构建方式见 [Windows 便携打包指南](docs/development/packaging.md)）。
2. 解压至任意**可写目录**（支持中文与空格路径，请勿放入只读的 `Program Files`），直接运行 `SHEBA.exe`。
3. 首次启动会在 `SHEBA.exe` 同级自动创建 `userdata/`、`gamedata/` 与 `cache/` 目录。详细操作请阅读 [用户使用手册](docs/user/guide.md)。

## 文档导航

- **用户文档**：[用户使用手册](docs/user/guide.md) · [变更日志](CHANGELOG.md)
- **开发与打包**：[本地构建环境](docs/development/environment.md) · [Windows 便携打包指南](docs/development/packaging.md) · [直接依赖账本](docs/development/dependencies.md) · [第三方声明](upstream/NOTICES.md)
- **工程交付与交接**：[38 步交付账本](docs/handoff/PROGRESS.md) · [执行总指令](docs/handoff/00-START.md) · [工程与验收](docs/handoff/01-ROADMAP.md) · [联合求解接口](docs/handoff/02-OPTIMIZER.md) · [业务模块实现](docs/handoff/03-MODULES.md) · [桌面 UI 规范](docs/handoff/04-UI-SPEC.md)
- **内核与校验**：[离线交互原型](docs/handoff/ui/index.html) · [可复用计算核心](packages/optimizer/src/sheba.js) · [跨活动算例](packages/optimizer/fixtures/winter.json) · [端到端验收矩阵](tests/scenarios/README.md) · [逐步推送与归档](docs/handoff/ops/README.md) · [固定上游来源](upstream/versions.json)

## 锁定上游版本矩阵

| 上游仓库 | 锁定提交 | 许可证 | 示巴集成方式 |
|---|---|---|---|
| `chaldea-center/chaldea` | `980ee5c7664f8707dce58c3dc35e417f298eb74d` | AGPL-3.0 | 离线抽取 113 文件 Laplace 核心与离线数据分片解析（零 AtlasApi 联网） |
| `Gulzar2000/fgo-bond-planner` | `7be84bf5977e43b0c9098f4ea8078c4a6f413e87` | AGPL-3.0 | SHA-256 锁定 ES2020 `bond_engine.js` 内嵌于 QuickJS 宿主 |
| `NOBU1999/chaldea2bb` | `adf46057c70ab4410991b45a135e602aa33c527f` | MIT | SHA-256 锁定 ES2020 `converter_engine.js` 内嵌于 QuickJS 宿主 |
| `Ankler-wood/fgocapture` | `a95bdce8bebcde3c59d64a0e091eee70edf0f123` | MIT | 仅作独立外部文件桥参考，不随示巴捆绑可执行文件 |

## 验收边界声明（自动化与外部实机分离）

| 验证维度 | 当前状态 | 说明 |
|---|---|---|
| 纯 Dart 与 Flutter 单元测试、S01–S12 端到端矩阵、UI 40 格视觉/DPI 矩阵与冷热性能基准 | **已通过** | 覆盖全部 12 个内部包/适配器与 `app/` 75 项桌面测试，严格离线使用匿名合成夹具 |
| Windows x64 Release 便携包构建、VC++ CRT 审计与精简 `PATH` 双目录中文空格长路径启停 | **已通过** | 实编 `SHEBA-0.1.0-windows-x64.zip` 并在仅含 `System32;Windows` 的 `PATH` 下完成双目录首启与离线重启 |
| 独立物理干净机实测 | **未在独立物理机运行 (`NOT_RUN_SEPARATE_CLEAN_MACHINE`)** | 本机已完成精简 `PATH` 隔离演练，未另行于无开发环境的第二台物理 Windows 机器实测 |
| 真实外部 `FGOCapture.exe` 抓包与第三方 `BBChannel` 导入/运行 | **由用户外部操作 (`NOT_RUN_USER_EXTERNAL`)** | 第三方程序不随示巴分发；示巴仅对只读文件桥、只导出原子写入与 2x 无损往返负责 |

## 仓库自检命令

在仓库根执行（无需额外全局依赖）：

```sh
node docs/handoff/ops/check.cjs
node tests/upstream/verify.cjs --require-checkouts
node packages/optimizer/demo.cjs
```
