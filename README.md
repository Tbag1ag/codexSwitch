# codexSwitch

**[下载 codexSwitch 1.0.0 通用版 DMG](https://github.com/Tbag1ag/codexSwitch/releases/download/v1.0.0/codexSwitch-1.0.0-universal.dmg)**　·　[版本说明与校验值](https://github.com/Tbag1ag/codexSwitch/releases/tag/v1.0.0)　·　[MIT 许可证](LICENSE)

在 Mac 菜单栏看 Codex 用量，在已登录的账号之间切换。点双向箭头，就能在「已用」和「剩余」之间切换。点「切换」后有 5 秒可以撤销。

<p><img src="assets/home-test.png" width="340" alt="已用 17% 的示例账号"> <img src="assets/home-left.png" width="340" alt="同一示例账号剩余 83%"></p>
<img src="assets/island-test.png" width="340" alt="5 秒内可以撤销">

这是独立的社区工具，使用 [CodexBar](https://github.com/steipete/CodexBar) 的命令行组件。项目与 OpenAI 和 CodexBar 上游没有隶属关系。截图使用虚构账号。

## 安装正式版

**macOS 14 及以上 · Apple Silicon 和 Intel 通用包 · 无需编译**

1. 下载上方 DMG。退出旧版 codexSwitch，打开磁盘映像，把 **codexSwitch.app** 拖到 **Applications（应用程序）**，再推出磁盘映像。
2. 确认已安装 Codex 桌面客户端和 [CodexBar](https://github.com/steipete/CodexBar/releases/latest)。在 CodexBar 设置中选择 **Providers → Codex → Add Account**，登录要切换的账号。已配置好账号的用户可跳过这一步。
3. 从「应用程序」打开 codexSwitch，点击菜单栏的百分比查看用量。可以退出 CodexBar 的图形界面，请保留它的应用包，供 codexSwitch 使用其中的命令行组件。

> **首次打开**　本版使用本地签名，尚未通过 Apple Developer ID 签名和公证。若 macOS 提示无法验证开发者，请先核对来源和 [SHA-256 校验值](https://github.com/Tbag1ag/codexSwitch/releases/download/v1.0.0/SHA256SUMS.txt)。仅在信任此版本时，按照 [Apple 说明](https://support.apple.com/zh-cn/102445) 在「系统设置 → 隐私与安全性」中允许打开该应用。若系统提示恶意软件或文件损坏，请停止安装。无需关闭系统安全功能。

DMG 仅打包 codexSwitch，不含第三方软件。依赖 macOS 自带的 Ruby。已在 Apple Silicon、macOS 27.2 和 CodexBar 0.88.3 环境测试。Intel 与低版本系统尚未实机验证。

## 使用前请了解

- **切换会更改这台 Mac 上 Codex 的默认登录。** 请先保存工作，等重要任务结束。倒计时结束且检查通过后，工具请求 Codex 正常退出，通过 CodexBarCLI 切换登录，再打开原客户端。若应用拒绝退出，就停止。其他终端中已运行的任务可能仍保留原账号。
- 工具用 CodexBarCLI 读取托管账号和 OAuth 用量，菜单里只显示遮盖过的邮箱及已核实的额度。账号登录、授权和令牌由上游工具管理。此项目不要求粘贴令牌。
- 切换前通过不带登录信息的 HEAD 请求检查 `codex-cloud-backend.chatgpt.com`。支持直连或系统中指向本机的 HTTPS 代理。其他代理配置可能导致预检停止。工具不会修改系统网络配置。
- 支持应用标识为 `com.openai.codex` 的 Codex 桌面客户端。普通 ChatGPT 聊天应用不能用于这项切换。无匹配客户端或检测到多个运行实例会停止。

## 可选的对话分区同步

**默认关闭，仍在试验中。** 仅适用于同一台 Mac 上、共享同一本地项目和对话记录的账号。没有这项需求可以跳过本节。

先检查 [agent-desktop](https://github.com/vercel-labs/agent-desktop) 的权限和安装说明。验证环境使用 Node.js 18 以上和 npm 包 `agent-desktop@1.2.0`。可执行文件需位于 `/opt/homebrew/bin/agent-desktop` 或 `/usr/local/bin/agent-desktop`。在设置中开启「切号后对话分区保持一致」，按系统提示允许辅助功能。该权限允许程序观察和操作屏幕上的其他应用，请只对自己信任的构建开启。

切号时保持 Mac 解锁、Codex 主窗口和侧栏可见，等操作结束再移动鼠标。同步会临时展开分区，读取置顶、分区、项目和独立对话的名称与顺序，再通过客户端菜单与拖动调整目标布局。目标账号已有的置顶和分组可能被调整，最近记录由客户端自行排序。不会复制聊天正文或转移其他账号的云端历史。

程序只读查询 `~/.codex/state_5.sqlite` 的项目与对话标识，使用类型、唯一标题与本机 ID 交叉核对。侧栏本身没有提供可独立验证的云端 ID。不同账号的同名内容仍有误认风险。如果切号前读不到任何置顶和分区条目、无法确认匹配关系、需要删除分区或窗口不稳定，同步会停止。切换前采集失败会保留原账号。切换后同步中断时账号可能已经改变，已经移动的条目不会自动回滚。请检查两边布局后再继续。

分区清单含标题和顺序，保存在 `~/Library/Application Support/codexSwitch/Layouts/`，文件只允许当前用户读写。备份仅供人工核对，可自行清理。请勿在公开 issue 中上传备份、令牌、原始日志或未遮挡的截图。关闭分区同步时，账号切换无需辅助功能、agent-desktop 或分区数据库。

## 开发与验证

只想用软件的用户下载 DMG 即可。开发者可安装 Apple 命令行工具或 Xcode，在源码根目录运行以下命令。

```bash
bash test.sh             # 回归测试
bash build.sh            # 构建本机架构的应用
bash package-dmg.sh      # 在 build/ 下生成通用 DMG
```

需要从源码安装时运行 `bash install.command`，默认安装到 `~/Applications`。请避免同时运行两个副本。

自动化测试使用模拟账号、临时数据库和界面样本。实机检查覆盖用量读取、撤销和侧栏核对。真实账号双向切换仍需进一步验证。更多细节见[测试与隐私](SECURITY.md)。

卸载时退出并移除 codexSwitch.app。删除本地分区备份前先确认无需保留。移除工具不会退出 Codex 或删除上游托管的账号。
