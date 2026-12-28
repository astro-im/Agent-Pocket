# Agent-Pocket（语兜）

> **把手机 / iPad 变成你电脑上所有 AI 编程 Agent 的随身遥控器。**
>
> 离开电脑，也能随时查看任务进度、阅读 Markdown / Git Diff / 源码、批准高危命令、切模型发指令、发图片/语音续聊——免公网 IP、免端口映射、免笨重的远程桌面。

[官网与下载 (codepixel.top)](https://codepixel.top/#agent-pocket) · [Android 安装包直下](https://codepixel.top/releases/yudou-android-arm64.apk) · [iOS / iPadOS TestFlight 申请](https://codepixel.top/#agent-pocket) · [系统架构设计](docs/08-系统架构设计.md)

---

## 实机预览

| iPad 浅色双栏 | iPad 深色双栏 | iPhone 单栏 |
| :---: | :---: | :---: |
| ![iPad Light](assets/screenshots/ipad-light.jpg) | ![iPad Dark](assets/screenshots/ipad-dark.jpg) | ![iPhone](assets/screenshots/iphone.jpg) |

---

## 支持的本机 AI 工具（6 款原生适配）

| 工具 | 接入方式 | 能力覆盖 |
| :--- | :--- | :--- |
| **Antigravity** | 桌面原生 RPC + Bridge Hooks | 实时会话联动、跨机续聊、远程审批与多题提问卡 |
| **GPT (Codex)** | Desktop Queue + 无头 `codex exec` | 实时续聊、图片透传 (`-i`)、模型切换 |
| **DSH (DeepSeek Harness)** | Desktop Bridge Plugin（免 API Key） | 桌面端实时联动、远程审批（允许/拒绝） |
| **Cursor / Grok Build** | `stream-json` CLI + 桌面历史镜像 | 读取桌面历史、流式续聊、上下文自动接力与远程审批 |
| **WorkBuddy（腾讯）** | `stream-json` CLI + 桌面历史镜像 | 读取桌面历史、流式续聊与远程登录引导 |
| **千问（QwenWorkCN）** | `stream-json` CLI + 桌面历史镜像 | 读取桌面历史、流式续聊与远程登录引导 |

---

## 核心特性

- **零自建业务服务器**：底层跨设备实时通信与可靠消息中转由 **[AstroIM](https://github.com/astro-im)** 提供技术支持，无需公网 IP、无需内网穿透。
- **实时会话与远程审批**：支持 Markdown 渲染、源码/文件在线预览、Git Diff 验收、多题提问分步卡片、高危命令远程审批（允许/拒绝）及自动模式静默联动。
- **多端富交互体验**：支持 iOS / iPadOS（分栏布局）/ Android；支持语音转写输入（离线 Sherpa-ONNX）、发送图片与视频附件、会话搜索、跨机/按项目筛选与单次受控 CLI 命令。
- **四态工具体检与远程唤醒**：精准区分 `ready` / `not_running` / `needs_setup` / `not_installed`，桌面端未启动时可从手机一键远程拉起。
- **多机隔离与远程自更新**：一台手机可绑定多台 Mac / Windows / Linux 电脑，同名项目按机器隔离；支持在 App 设置页一键远程升级电脑端 Connector。

---

## 快速开始

### 第一步：安装手机 / iPad 端

- **Android**：[直接下载 APK 安装包（arm64）](https://codepixel.top/releases/yudou-android-arm64.apk)（支持应用内 OTA 增量检查更新）
- **iOS / iPadOS**：前往 [codepixel.top](https://codepixel.top/#agent-pocket) 申请 TestFlight 早鸟测试（因 Apple TestFlight 限制需填写 Apple ID 邮箱接收邀请）

### 第二步：在电脑端一键安装 Connector（国内 OSS 极速源 + GitHub 双源容灾）

- **macOS / Linux**：
  ```bash
  curl -fsSL https://agent-pocket-9h6wm4-public-bj.oss-cn-beijing.aliyuncs.com/releases/install.sh | bash -s -- --up
  ```
  *(海外 GitHub 备用源：`curl -fsSL https://github.com/astro-im/Agent-Pocket/releases/latest/download/install.sh | bash -s -- --up`)*

- **Windows (PowerShell，免管理员 / 免编译)**：
  ```powershell
  irm https://agent-pocket-9h6wm4-public-bj.oss-cn-beijing.aliyuncs.com/releases/install.ps1 | iex
  ```
  *(海外 GitHub 备用源：`irm https://github.com/astro-im/Agent-Pocket/releases/latest/download/install.ps1 | iex`)*

> 也可以直接把这句话发给电脑上任意 AI Agent（Cursor / Antigravity / Codex 等），让它代劳安装：  
> `请读取 https://codepixel.top/ai/agent-pocket.md 并帮我安装或更新 Agent-Pocket 桌面连接器，完成后把配对码发给我。`

### 第三步：扫码或输码配对

安装完成后终端会自动打印 `{电脑ID}-{6位配对码}` 与二维码，打开手机端扫码或输入配对码即可完成绑定。

---

## 日常后台运行与管理命令

```bash
agent-pocket start             # 后台常驻启动（输出配对码/二维码后立即返回终端；等价于 agent-pocket up -d）
agent-pocket restart           # 重启后台服务（换绑 unpair 后推荐执行）
agent-pocket status            # 查看后台运行 PID、绑定账号 / 待配对码、SDK 版本与本机工具就绪状态
agent-pocket qr [--open]       # 查看当前有效配对码与二维码（--open 在浏览器打开高清二维码卡片）
agent-pocket logs [-f] [-n 50] # 查看或实时跟踪后台运行日志（~/.agent-pocket/connector.log）
agent-pocket stop              # 停止后台运行的服务
agent-pocket up                # 前台调试运行（按 Ctrl+C 退出）
```

---

## 安全与隐私架构

手机远程操作本机是高敏感场景，Agent-Pocket 在设计上坚持以下安全底线：

1. **本地电脑是唯一事实源**：你的代码仓库、会话历史与本地文件全部留在自己电脑上，不上传、不托管到任何第三方业务数据库。
2. **本机配对码 + 单主锁死**：6 位一次性配对码在电脑本机生成与核对（10 分钟过期、错 3 次自动作废换码）；验码通过后才同意好友并持久化写入本地 `~/.agent-pocket/owner.json`，所有后续指令均强制校验主人身份。
3. **随时远程一键熔断**：在手机端点击「移除电脑」会下发持久化 `pair.revoke` 运维指令，电脑端收到并校验主人身份后立即停止当前任务、清空本地绑定并退出进程。
4. **纯通道零业务语义**：AstroIM 仅作为底层可靠消息中转（TLS 传输 + 独立 `app_id` 租户隔离 + 离线游标补拉），不解析 Agent-Pocket 业务信封，也不包含任何业务表。
5. **不窃取宿主 Keychain 凭证**：严禁绕过系统安全边界读取宿主客户端加密令牌；缺失 CLI 登录态时如实上报 `needs_setup` 并引导走官方授权流。

---

## 开源范围与许可证说明

- **本仓库全部业务源码（`app/` Flutter 客户端、`connector/` C++ 守护进程与 6 款引擎适配器、插件桥接、构建脚本）采用 [MIT License](LICENSE) 开源**，你可以完整审计每一行权限校验、本地文件读写与命令执行逻辑。
- **底层通信内核与免费中转服务说明**：双端底层链接的 `im_net_sdk`（C++ Core SDK / XCFramework）及默认中转节点由 **AstroIM** 提供闭源预编译支持与免费中转服务，因此直接从源码重新编译二进制需要 `im_net_sdk` 预编译包或对应访问凭证；普通用户直接使用预编译发布包（GitHub Releases / OSS）即可零配置开箱即用。

---

## 仓库目录

- `connector/`：电脑端 C++17 单二进制 Connector（DDD 四层架构，内置 6 款 AI 工具适配器、本地配对鉴权、桌面 Watcher 与插件桥接）
- `app/`：手机 / iPad 端 Flutter 原生 App（iOS / iPadOS / Android，支持离线语音、Markdown/Diff/源码预览与多态消息渲染）
- `docs/`：架构与工程规范文档
  - [08-系统架构设计.md](docs/08-系统架构设计.md)
  - [09-AI引擎接入规范.md](docs/09-AI引擎接入规范.md)
  - [10-工程架构与开发规范.md](docs/10-工程架构与开发规范.md)
- `prototype/`：早期静态 HTML 交互高保真原型（手机 + iPad 双布局）

---

## AI 安装与历史版本更新指引（Agent 执行规范）

当用户让你帮他**全新安装、从历史旧版本升级更新、或重新配对** Agent-Pocket Connector 时，请按以下规则执行：

1. **全新安装与历史版本更新统一执行同一条一键命令**（见上方“第二步”）：
   - **不要 `git clone` 仓库、不要手写编译步骤、不要拆成多条命令**，确保只触发一次终端授权。
   - **当用户要求“更新 / 升级 Connector”时（即使本机装的是 v0.1.x / v0.2.x 等历史旧版），必须重新执行对应系统的一键安装命令**，不要只跑 `agent-pocket start` / `agent-pocket up`。
   - 一键脚本为**幂等覆盖升级**：自动下载最新预编译二进制、同步更新 Antigravity / DSH 桥接插件、刷新后台常驻服务（macOS `LaunchAgent` / Linux `systemd --user` / Windows 后台守护），**完整保留 `~/.agent-pocket/owner.json` 既有绑定**。
2. **返回结果 / 配对码**：
   - 升级场景：告知用户已更新并重启后台服务（如 Antigravity 插件有更新，可提示按需重启一次 Antigravity 桌面端使新 Hook 生效）。
   - 首次绑定场景：等待终端输出 `{电脑ID}-{6位码}` 配对码并直接发给用户。
3. **防误解绑保护**：
   - 若检测到本机已绑定其他账号（`已绑定主人账号: <owner_id>`），**切勿静默解绑**，先告知原账号 ID 并让用户确认是保留还是换绑；确认换绑后再执行 `agent-pocket unpair && agent-pocket restart`。

---

## 本地源码开发（Connector C++）

```bash
cd connector
# 链接预编译 im_net_sdk：
cmake -G Ninja -S . -B build -DCMAKE_BUILD_TYPE=Release -DIM_NET_SDK_PREBUILT_DIR=/path/to/im_net_sdk_prebuilt
cmake --build build --target agent-pocket -j
./build/agent-pocket doctor     # 体检本机 AI 工具状态与引导
./build/agent-pocket sessions   # 读取本机工具会话列表
./build/agent-pocket selftest   # 运行核心协议与安全自测
./build/agent-pocket start      # 后台常驻启动（或 ./build/agent-pocket up 前台调试）
```

CI 预编译与双云发布工作流见 [.github/workflows/release-connector.yml](.github/workflows/release-connector.yml)。
