# codexSwitch

[下载 v0.1.0 预览版源码和安装脚本](https://github.com/Tbag1ag/codexSwitch/releases/download/v0.1.0/codexSwitch-v0.1.0-source.zip) · [版本说明](https://github.com/Tbag1ag/codexSwitch/releases/tag/v0.1.0) · [MIT 许可证](LICENSE)

在 Mac 菜单栏看 Codex 用量，在已登录的账号之间切换。点双向箭头，就能在「已用」和「剩余」之间切换。点「切换」后有 5 秒可以撤销。

<p><img src="assets/home-test.png" width="340" alt="已用 17% 的示例账号"> <img src="assets/home-left.png" width="340" alt="同一示例账号剩余 83%"></p>
<img src="assets/island-test.png" width="340" alt="5 秒内可以撤销">

这是独立的社区工具，使用 [CodexBar](https://github.com/steipete/CodexBar) 的命令行组件。项目与 OpenAI 和 CodexBar 上游没有隶属关系。截图使用虚构账号。

## 安装预览版

适合已安装 Codex 桌面客户端的 Mac。编译目标为 macOS 14 及以上，本机验证环境为 Apple Silicon、macOS 27.2。未完成 Intel 和早期系统实机测试。

1. 安装 [CodexBar](https://github.com/steipete/CodexBar/releases)，放进「应用程序」。在设置里找到 Providers → Codex → Add Account，按官方流程登录，确认至少两个账号可用。可以退出上游的菜单栏应用，请保留它的应用包供工具调用。已验证的上游版本为 0.88.3。
2. 打开「终端」，执行 `xcode-select --install`。已安装 Apple 命令行工具或 Xcode 可跳过。需要系统 Ruby、Swift、AppKit 和 SwiftUI。
3. 下载上方源码 ZIP 并解压。在「终端」输入 `cd `（末尾留一个空格），将解压后的 codexSwitch 文件夹拖进终端，按回车。先查看 `install.command` 和 `build.sh`，再运行以下命令。

```bash
bash install.command
```

脚本在本地编译、签名并安装到 `~/Applications/codexSwitch.app`。安装不需要管理员密码。可从 Finder 拖到程序坞。升级前先退出 codexSwitch。重新编译后，macOS 可能要求重新授权。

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

```bash
bash test.sh
bash build.sh
```

测试使用模拟账号、临时数据库和界面样本。构建脚本输出临时应用路径。自动化测试不会退出正在运行的 Codex 或切换真实账号。发布预览版验证包括读取真实用量和取消切换，仍需在测试账号上做双向切换验收。

卸载时退出并移除 codexSwitch.app。删除本地分区备份前先确认无需保留。移除工具不会退出 Codex 或删除上游托管的账号。
