# 示巴 · SHEBA

面向国服与日服的 Windows 个人规划工作台。项目以 FGO 的未来观测透镜「示巴」命名。

**当前是开发交接与算法验证阶段，不是可用的桌面发行版。** 计划用全新的桌面界面衔接账号快照、养成、活动刷取、羁绊、攒石、抽卡模拟、战斗回放与手动脚本导出。

## 项目边界

- 账号数据仅在本地处理。仓库只接收可公开的代码、说明与合成样例。
- 只在用户选择的关卡和编队内分配资源。上场角色与作战动作由用户决定。
- 第三方运行端独立于本项目。脚本为文件交换，不接管执行。
- 代码采用 [AGPL-3.0](LICENSE)。第三方依赖、游戏数据和素材各自保留原有权利，不随本仓库重新授权。

## 从这里开始

- **交接给开发模型**：[执行总指令](docs/handoff/00-START.md) · [38 步进度表](docs/handoff/PROGRESS.md)
- [工程与验收](docs/handoff/01-ROADMAP.md) · [联合求解接口](docs/handoff/02-OPTIMIZER.md) · [业务模块实现](docs/handoff/03-MODULES.md) · [桌面 UI](docs/handoff/04-UI-SPEC.md)
- [离线交互原型](docs/handoff/ui/index.html)：检出仓库后用浏览器打开本地 HTML。样例仅用于验证交互。
- [可复用计算核心](packages/optimizer/src/sheba.js) · [跨活动算例](packages/optimizer/fixtures/winter.json) · [逐步推送与归档](docs/handoff/ops/README.md) · [固定来源](upstream/versions.json)

在仓库根用 Node.js 22 执行（无 npm 依赖）：

```sh
node docs/handoff/ops/check.cjs
node packages/optimizer/demo.cjs
```

合成例的预期结果为 5 场、200 AP、600 有效羁绊、3 石。求解器只对输入中已经验证的队伍变体与离散时间窗负责；搜索截断后明确标成候选，不把小规模验证等同于真实账号全局最优。
