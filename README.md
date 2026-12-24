# Agent-Pocket

> **把手机变成你电脑上 Agent 的遥控器。**
>
> 独立立项项目，底层实时消息与可靠中转能力由 **AstroIM** 提供技术支持（零自建业务服务器，与 AstroIM 主业务解耦）。

## 技术支持（Powered by AstroIM）

Agent-Pocket 的跨设备实时通信与可靠消息中转层由 **[AstroIM](https://github.com/astro-im)** 提供底层技术支持，使整个项目无需自建任何业务服务器即可实现手机/iPad 与电脑端的低延迟安全互联：

- **双端统一通信内核（`im_net_sdk`）**：电脑端（C++ 原生链接 C ABI）与手机 / iPad 端（Flutter Dart FFI + XCFramework）共用同一颗 C++ Core SDK，全量信令统一走 `CUSTOM` JSON 信封协议。
- **高可靠中转与断线零丢包**：依托 AstroIM 独立 `app_id` 租户隔离、长连接实时投递、离线消息持久化及基于游标的消息补拉（`pull_messages`），保障任务流、权限审批与远程解绑等关键消息不丢不重。
- **天然多端同步与好友验证配对**：iPhone / iPad 登录同一 AstroIM 账号即共用同一个 `owner_user_id`；配对通过携带 6 位一次性配对码的 IM 好友申请一步完成（电脑端开启加好友验证，验码通过才同意好友并锁主，未通过则直接拒审不产生残留会话），同时天然具备多端好友列表同步与实时在线绿点。
- **零业务语义与本地隐私隔离**：AstroIM 仅作为纯消息中转通道，不解析 Agent-Pocket 业务信封，也不存储用户的代码、工区或本地会话数据；配对码校验与主人鉴权均在本地完成。

## 仓库目录

- `connector/`：电脑端 C++ 单二进制 Connector（直接链接 `im_net_sdk` C ABI，负责 4+1 工具自检引导、配对验签、会话 CRUD、桌面端新消息 Watcher 与插件桥接）
- `app/`：手机 / iPad 端 Flutter 原生 App（`im_net_sdk` XCFramework + Dart FFI，低眩光暗/浅双主题、Markdown 渲染、CLI 抽屉、Git Diff 卡片、未读提醒）
- `docs/`：完整产品设计、APP 设计、技术路径、高保真规格与系统架构
  - [01-产品设计.md](docs/01-产品设计.md)
  - [02-APP设计.md](docs/02-APP设计.md)
  - [03-技术路径.md](docs/03-技术路径.md)
  - [05-高保真规格.md](docs/05-高保真规格.md)
  - [06-开源参考.md](docs/06-开源参考.md)
  - [07-IM中转层需求清单.md](docs/07-IM中转层需求清单.md)
  - [08-系统架构设计.md](docs/08-系统架构设计.md)
- `prototype/`：静态 HTML 交互高保真原型（手机 + iPad 双布局）

## 一键安装（预编译单包 · 国内 OSS 极速源 + GitHub 双源容灾 · 单次授权）

- **Windows (PowerShell，免管理员 / 免编译)**：
  ```powershell
  irm https://agent-pocket-9h6wm4-public-bj.oss-cn-beijing.aliyuncs.com/releases/install.ps1 | iex
  ```
  *(海外 GitHub 备用源：`irm https://github.com/astro-im/Agent-Pocket/releases/latest/download/install.ps1 | iex`)*
- **macOS / Linux**：
  ```bash
  curl -fsSL https://agent-pocket-9h6wm4-public-bj.oss-cn-beijing.aliyuncs.com/releases/install.sh | bash -s -- --up
  ```
  *(海外 GitHub 备用源：`curl -fsSL https://github.com/astro-im/Agent-Pocket/releases/latest/download/install.sh | bash -s -- --up`)*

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

## AI 安装与历史版本更新指引（Agent 请按此执行）

当用户让你帮他**全新安装、从历史旧版本升级更新、或重新配对** Agent-Pocket Connector 时，请按以下规则执行：

1. **全新安装与历史版本更新统一执行同一条一键命令**（见上方“一键安装”）：
   - **不要 `git clone` 仓库、不要手写编译步骤、不要拆成多条命令**，确保只触发一次终端授权。
   - **当用户要求“更新 / 升级 Connector”时（即使本机装的是 v0.1.x / v0.2.x 等历史旧版），必须重新执行对应系统的一键安装命令**，不要只跑 `agent-pocket start` / `agent-pocket up`（那只会启动旧二进制）。
   - 一键脚本是**幂等覆盖升级**：会自动下载最新预编译二进制、同步更新 Antigravity / DSH 桥接插件、停止旧进程并自动创建/刷新后台常驻服务（macOS LaunchAgent / Linux `systemd --user` / Windows 后台守护），**完整保留 `~/.agent-pocket/owner.json` 既有绑定**。
   - 仅当确认已是最新版本且只需拉起服务时，才直接运行 `agent-pocket start`（后台常驻）或 `agent-pocket up`（前台调试）。
2. **返回结果 / 配对码**：
   - 升级场景：告知用户已更新并重启后台服务（如 Antigravity 插件有更新，可提示用户在需要时重启一次 Antigravity 桌面端使新 Hook 生效）。
   - 首次绑定场景：等待终端输出 `{电脑ID}-{6位码}` 配对码并直接发给用户。
3. **已绑定电脑升级 / 换绑与重新配对处理**：
   - **已互加好友的既有绑定**：升级重启后自动恢复监听，无需重新配对。
   - **旧版本未互加好友、隐私策略收紧后发消息不通、或手机提示「无权访问该电脑」**：在电脑端执行 `agent-pocket unpair && agent-pocket restart` 生成新配对码，并在手机端点击「重新输入配对码 / 扫码」（或移除后重新添加）完成重绑；如需作为全新设备彻底重置（更换端点 ID），可执行 `agent-pocket stop && rm -rf ~/.agent-pocket && agent-pocket start`。
   - **若检测到本机已绑定其他账号（切勿静默解绑）**：当输出提示 `已绑定主人账号: <owner_id>`（本机 `~/.agent-pocket/owner.json` 已存在绑定）时，先不要自动解绑，告知用户原账号 ID 并让其确认：
     1. **保留原绑定**：不做解绑，继续使用原账号连接。
     2. **换绑新账号**：待用户确认后，执行 `agent-pocket unpair && agent-pocket restart`（原账号将立即失效），再把新生成的配对码发给用户。

## CI 发布预编译包（GitHub Actions）

工作流见 [release-connector.yml](.github/workflows/release-connector.yml)，在推送 `v*` 标签或手动触发 `workflow_dispatch` 时自动构建并发布 `agent-pocket-windows-x64.zip`、`agent-pocket-macos-arm64.tar.gz`、`agent-pocket-linux-x64.tar.gz` 与安装脚本到 GitHub Releases。

仓库 Secrets 配置：
- **默认中转凭证（编译期注入，实现零配置开箱即用，源码零硬编码）**：`AGENT_POCKET_APP_ID`、`AGENT_POCKET_CLIENT_SECRET`、`AGENT_POCKET_NAV_URL`
- **`im_net_sdk` 依赖（二选一）**：
  - **推荐（最快）**：`IM_NET_SDK_WINDOWS_URL`、`IM_NET_SDK_MACOS_ARM64_URL`、`IM_NET_SDK_LINUX_X64_URL`（指向预编译 `im_net_sdk` 压缩包，跳过重编 SDK）
  - **源码方式**：`IM_NET_SDK_TOKEN`（具备 `AstroTalk2026/im_net_sdk` 只读权限的 PAT）

## 本地源码开发（Connector C++）

```bash
cd connector
# 优先链接预编译 im_net_sdk（推荐）：
cmake -G Ninja -S . -B build -DCMAKE_BUILD_TYPE=Release -DIM_NET_SDK_PREBUILT_DIR=/path/to/im_net_sdk_prebuilt
# 或从源码编译：
cmake -S . -B build -DIM_NET_SDK_DIR=/path/to/Astro/sdks/im_net_sdk
cmake --build build --target agent-pocket -j
./build/agent-pocket doctor     # 体检本机 AI 工具状态与引导
./build/agent-pocket sessions   # 读取本机工具会话列表
./build/agent-pocket start      # 后台常驻启动（或 ./build/agent-pocket up 前台调试）
```
