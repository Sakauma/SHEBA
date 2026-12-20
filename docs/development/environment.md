# SHEBA · Windows x64 开发环境搭建与预检指南

本文记录 **示巴（SHEBA）** 在 Windows x64 下的通用受控环境搭建、版本核验、隔离缓存调用及原生构建路线。所有版本锚点以 [upstream/versions.json](../../upstream/versions.json) 为准；单机详细诊断与日志写入被 Git 忽略的 `artifacts/P0.01/`，不提交进公共仓库。

## 1. 基础宿主与仓库前置条件

- **主平台**：Windows 10/11 x64。
- **Shell**：PowerShell 7.2+（`pwsh`）。`docs/handoff/ops/` 下的 `Invoke-Flutter.ps1`、`Step.ps1`、`Common.ps1`、`Archive.ps1` 均要求 `#requires -Version 7.2`。
- **Node.js**：Node 22（无 npm 依赖即可运行离线交接检查、预检脚本与 JS 联合求解器测试；不要为上游网页报告提前升级系统 Node）。
- **WSL**：仅作为纯逻辑测试辅助环境，**禁止**在 Windows 与 WSL 之间混用 Flutter 缓存、构建树、路径或锁文件。
- **Git 仓库规则**：
  - 始终在既有仓库根目录执行，不重新 `git init`，不强推或覆盖已有历史。
  - `git remote get-url origin` 与 `git remote get-url --push origin` 必须严格为 `https://github.com/Sakauma/SHEBA.git`，且当前位于 `main` 分支并与 `origin/main` 对齐。
  - `.gitattributes` 强制 `* text=auto eol=lf`；提交文本文件须为 UTF-8（无 BOM）、LF 换行、无行尾空白。
  - `tools/`、`.local/`、`artifacts/`、`archive/` 必须始终处于 `.gitignore` 忽略区，零已跟踪文件。

## 2. 受控工具目录（`tools/`）与固定版本

所有新增本机 SDK、下载安装包与包缓存一律放在仓库根的 `tools/` 目录内，与源码隔离，且**不修改系统永久 PATH 或注册表**。

| 组件 | 固定版本 / 标识 | 核验依据 | 存放位置 |
|---|---|---|---|
| Flutter SDK | `3.50.0` stable x64 | Git HEAD `ab2912035e160d9cad6306df307576da6128ebdb` | `tools/flutter/` |
| Dart SDK | `3.14.0`（随 Flutter 内置） | `tools/flutter/bin/cache/dart-sdk/version` | `tools/flutter/bin/cache/dart-sdk/` |
| Flutter 官方归档 | `flutter_windows_3.50.0-stable.zip` | SHA-256 `35fb843409c80a1c69b64bbae1756bba437222f909622d83540e266e1759aab8` | `tools/flutter-3.50.0-verified.zip` |
| VS Build Tools 引导器 | `18.13.2`（仅存证，默认不执行） | SHA-256 `d21268058d4c823964e42a1dd475b60df473f95ea2a0d4bcdb71b47311c2ab91` + Microsoft 有效 Authenticode 签名 | `tools/vs_BuildTools.exe` |
| 工具隔离缓存 | pub / tmp / nuget / npm / gradle | 由 `Invoke-Flutter.ps1` 按次注入环境变量 | `tools/cache/` |

新机缺失 Flutter 时，先经开发者确认，从 [Flutter 官方归档](https://docs.flutter.dev/install/archive) 下载同版本压缩包至 `tools/`，核验官方清单与 SHA-256 后再解压至 `tools/flutter/`，并确认不存在 `tools/flutter/flutter/` 嵌套目录。

## 3. 受控调用 Flutter 与网络代理说明

从仓库根、应用目录或单个包目录通过 [Invoke-Flutter.ps1](../handoff/ops/Invoke-Flutter.ps1) 调用 Flutter。该脚本仅在当前进程设置 `PATH`、`FLUTTER_ROOT`、`PUB_CACHE=tools/cache/pub`、`TEMP`/`TMP=tools/cache/tmp`、`FLUTTER_SUPPRESS_ANALYTICS=true`、`DART_SUPPRESS_ANALYTICS=true` 与 `CI=true`，退出时恢复原进程环境。

在 PowerShell 7+ 中直接执行：

```powershell
$F = Join-Path (git rev-parse --show-toplevel) 'docs/handoff/ops/Invoke-Flutter.ps1'
& $F -Arguments @('--version')
& $F -Arguments @('doctor', '-v')
```

若从 Windows PowerShell 5.1 转发调用 `pwsh`，请使用 `-Command` 保留数组参数（避免 `-File` 在跨进程边界丢失第二个参数）：

```powershell
pwsh -NoProfile -Command "& '.\docs\handoff\ops\Invoke-Flutter.ps1' -Arguments @('doctor', '-v')"
```

- **仅关注 Windows 桌面项**：忽略 Android/移动端提示，不为手机链路下载 Android SDK。
- **`pub.dev` 连通性**：在受控 `PUB_CACHE=tools/cache/pub` 下直接访问 `https://pub.dev`，不污染用户全局 `%LOCALAPPDATA%\Pub\Cache`。
- **代理与 TLS 提示**：若本机配置了 `HTTP_PROXY`/`HTTPS_PROXY` 导致 `flutter doctor` 的 `Network resources` 对 `github.com` 或 `cocoapods.org` 报 TLS 握手失败（但 `pub.dev` 与 Git OpenSSL 正常），请先核查代理规则与 `NO_PROXY`，**切勿为绕过警告关闭系统或工具的 TLS 校验**。

## 4. Windows 原生 C++ 构建路线

编译运行 Windows 桌面应用（P0.02 起）必须具备 **Visual Studio C++ 桌面开发工作负载**，同时满足三项组件：

1. **MSVC x64 工具集**（`cl.exe` x64）
2. **Windows 10/11 SDK**（Windows Kits）
3. **CMake**

VS Code、单独的 VC++ 运行库、LLVM-MinGW 或未经执行的 `tools/vs_BuildTools.exe` 引导器均**不能**替代上述工具链。项目支持两条明确路线，未获授权前严禁擅自向系统盘安装组件，也不得把缺失环境标记为通过：

### 路线 A：本机安装 Visual Studio C++ 桌面开发工作负载

- 微软安装器即便指定自定义路径，仍会将部分共享组件写入系统盘。
- 在严格目录隔离约束下，默认仅在 `tools/` 保留已完成 SHA-256 与 Microsoft Authenticode 签名核验的 `vs_BuildTools.exe`，**不自动执行安装**。
- 仅在仓库所有者明确授权后安装该工作负载，随后以 `flutter doctor -v`、`node tests/preflight/check.cjs --require-windows-toolchain` 与真实 `flutter build windows --debug` 验收。

### 路线 B：隔离 Windows x64 构建机 / 托管 GitHub Actions Runner

- 对照上游 Chaldea 固定提交 `980ee5c7664f8707dce58c3dc35e417f298eb74d` 的 Windows 构建作业（`.github/workflows/deploy-github-release.yml`）。
- 仅检出待验工作树的公开源文件，禁止上传本地缓存、凭据或真实账号数据。
- 在构建机工作区 `tools/` 按官方清单与 SHA-256 展开 Flutter `3.50.0`，复用构建机预装 MSVC、Windows SDK 与 CMake，并记录三项实测版本。
- 若采用 GitHub Actions：必须**事先取得仓库所有者许可**启用临时验证分支与最小权限工作流（`permissions: contents: read`，第三方 Action 锁定完整提交 SHA，无需签名密钥）；验证通过后将**同一 SHA** 快进至 `main` 并核对，不再以 `Step.ps1` 二次提交。
- 在路线 A 与路线 B 均未获许可并实测通过前，Windows 原生构建状态必须诚实记录为 `BLOCKED`。

## 5. 可重复离线与预检命令

在仓库根目录执行：

```powershell
# 1. 交接包基线（上游锚点、Markdown 链接、38 步 ID、25 项求解器测试、3968 项 UI 样例）
node docs/handoff/ops/check.cjs

# 2. 求解器标准样例输出核对
node packages/optimizer/demo.cjs

# 3. 预检逻辑单元测试（含负例：错分支/错远端/错版本/嵌套 SDK/伪签名/缺失 MSVC）
node --test tests/preflight/preflight.test.cjs

# 4. 本机受控环境与版本身份预检（默认全量核验 SHA-256、签名与 flutter doctor）
node tests/preflight/check.cjs

# 可选参数：
#   --json                       输出机器可读报告（可重定向至 artifacts/P0.01/checks.json）
#   --require-windows-toolchain  本机缺少 MSVC/SDK/CMake 时以退出码 2 失败
#   --online                     额外核对 origin/main 远端 HEAD 与 pub.dev 直连可达性
#   --skip-zip-hash              快速复检时跳过 1.8 GB Flutter 压缩包重复哈希
```
