# 示巴 · 逐步交付与归档

在 **PowerShell 7.2+** 的仓库根运行；以下假设本目录在 `docs/handoff/ops/`。使用独占工作树；编译、测试及后台生成代码结束后再暂存。不得让两个任务并发操作同一索引。脚本不负责安装工具、执行任意测试命令、配置认证或自动解决 Git 冲突。

## 一次性设置

1. 用户指定的仓库为 `https://github.com/Sakauma/SHEBA.git`，目标分支为 main。先核实本地目录、分支、远端读写地址和既有提交。如果远端已有历史，应从其最新 main 开始，保留已有内容；不要在已有工具和项目文件的目录强行覆盖。若远端为空且本地没有初始化过，才在根执行 `git init -b main`，仅在缺少 origin 时执行 `git remote add origin https://github.com/Sakauma/SHEBA.git`。有冲突或没有写权限就停下，交给仓库所有者处理。
2. 将同目录 gitignore.template 的规则**合并**进根 .gitignore；不存在时可复制。建议根 .gitattributes 包含一行 `* text=auto eol=lf`。SDK 与工具放 tools/，真实样本、本机配置和上游检出在忽略区；只提交取用上游所需的公开版本锁、适配代码与合成测试数据。
3. 不在 URL、日志、命令行、文档中粘贴凭据，用本机凭据管理。只信任自己审核的仓库配置和 Git hooks。若远端禁止直推 main，先与用户确定分支/PR 方案，不绕过仓库规则。

## 每一步：验证 → 暂存 → 预检 → 提交推送 → 回读

1. 按总表给每个原子步骤分配唯一编号 P0.01～P7.99（也支持如 P4.103）。执行该步相关测试、回归和手工检查，记录输入版本、命令、退出码及通过/失败数量。受阻的验收不得记作通过。公开进度表仅记录去敏结论；详细证据放 artifacts/步骤号/。
2. 按实际修改**手列全部相对文件名**，包括进度表；改名同时列旧路径和新路径，不填目录或通配符。先确认未暂存改动及未跟踪文件，不得笼统暂存整个仓库。示例仅在确实只改了这两个文件时适用：

~~~powershell
$ops = 'docs/handoff/ops'
$target = 'https://github.com/Sakauma/SHEBA.git'
$plan = @{
    Step = 'P0.01'
    Branch = 'main'
    Message = 'chore: define repository hygiene'
    Files = @('.gitignore', '.gitattributes')
}
git status --short
git --literal-pathspecs add -- $plan.Files
if ($LASTEXITCODE) { throw '暂存失败' }
git diff --cached --stat
git diff --cached
& "$ops/Step.ps1" @plan
~~~

3. 默认只做本地预检：仓库根、分支、进行中的合并、忽略区、无其他 tracked 修改、空白错误、暂存集合必须精确一致。检查暂存 blob，拒绝常见账号/密钥、缓存、SDK、gitlink、符号链接、超过 4 MiB 的文件和未列明的二进制。规则是补充，仍要人工查看差异和媒体来源；脚本不扫描所有历史，也不会替你判定测试真伪。若误报，先核查脱敏、路径或测试数据设计。
4. 预检通过，再显式声明已验收并发布。**首次且仅当整个远端为空、本地没有父提交时**追加 -Bootstrap。只执行其中正确的一项：

~~~powershell
# 首次空库
& "$ops/Step.ps1" @plan -Publish -Verified -ExpectedOrigin $target -Bootstrap
~~~

~~~powershell
# 后续每一步，先按当前步骤重新设置 $plan
& "$ops/Step.ps1" @plan -Publish -Verified -ExpectedOrigin $target
~~~

5. 脚本先检查 origin 唯一读写地址以及远端分支尖端等于本地直接父提交，再提交并普通快进推送单一分支，最后重新查询远端。只有输出 **PUBLISHED + 步骤号 + 分支 + SHA** 且 .local/sheba/receipts/步骤号.json 已生成才可进入下一步。收据不是远端认证证书；需公开审计时按 SHA 核对托管平台历史。
6. 已有本地提交但推送超时/中断：**保留工作树和 pending.json**，确认本地 HEAD 的信息及文件集合均为原步骤，再用同一组变量执行下面命令。若远端已有相同 SHA，只补收据；若首次空远端尚未收到提交，保留 -Bootstrap。

~~~powershell
& "$ops/Step.ps1" @plan -Resume -Publish -Verified -ExpectedOrigin $target
~~~

远端领先、分叉、凭据错误或分支保护时停在当前步。不要重复 commit，不要跳步或强推。核对 HEAD、远端和临时收据，与所有者协调之后再验收；已有提交不得通过修改历史来复用编号。

## 阶段归档（可选）

先检查预期 SHA 下的产物，至少保留验证报告。只允许 artifacts/步骤号/ 直接包含 verification.md、checks.json、test-results.xml、build-info.txt 及 SHEBA-*.zip。ZIP 先人工解包试运行并排查样本、日志和用户数据；脚本只校验文件哈希，不检查压缩包内部。

~~~powershell
$bundle = @{ Step = 'P0.01'; Files = @('verification.md','checks.json') }
& "$ops/Archive.ps1" @bundle
# 核实文件名、SHA-256、收据和证据版本后：
& "$ops/Archive.ps1" @bundle -Save -Verified
~~~

归档要求该步骤本地推送收据及提交位于当前历史。成功后 archive/步骤号/提交SHA/ 下含副本及 manifest.json。只复制、逐个复算 SHA-256，不覆盖原归档；中断留下的 .partial 不算成功。缓存、构建临时目录、失败日志保持隔离，不自动删除、不进发布包。后续需要清理时先列清单并另行确认。

**验证范围**：用临时本地仓库和本地 bare 仓库验证中文带空格文件、空库首推、断线后重试、远端分叉阻断、秘密标记/真实样本路径拒绝、清单越界与归档校验。没有用这些测试访问用户仓库或验证平台权限。
