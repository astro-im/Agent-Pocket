# Agent-Pocket

> **把手机变成你电脑上 Agent 的遥控器。**
>
> 独立立项项目（与 Astro 解耦；Astro 仅作为底层可靠消息中转基础能力）。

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

## 一键安装（预编译单包 · 5–10 秒 · 单次授权）

- **Windows (PowerShell，免管理员 / 免编译)**：
  ```powershell
  irm https://github.com/astro-im/Agent-Pocket/releases/latest/download/install.ps1 | iex
  ```
- **macOS / Linux**：
  ```bash
  curl -fsSL https://github.com/astro-im/Agent-Pocket/releases/latest/download/install.sh | bash -s -- --up
  ```

## AI 安装指引（Agent 请按此执行）

当用户让你帮他安装、启动或配对 Agent-Pocket Connector 时，请按以下规则执行：

1. **只执行对应当前系统的【一条】一键安装命令**（见上方“一键安装”）：不要 `git clone` 仓库、不要先探测环境、不要拆成多条命令，确保尽量只触发一次终端授权。若本机已安装过 `agent-pocket`，可直接运行 `agent-pocket up`。
2. **返回配对码**：若本机尚未绑定账号，等待终端输出 `{电脑ID}-{6位码}` 配对码并直接发给用户。
3. **若检测到本机已绑定其他账号（切勿静默解绑）**：
   - 当输出提示 `已绑定主人账号: <owner_id>`（本机 `~/.agent-pocket/owner.json` 已存在绑定）时，先不要自动解绑。
   - 告知用户当前已绑定的原账号 ID，并让用户二选一：
     1. **保留原绑定**：不做解绑，继续使用原账号连接。
     2. **换绑新账号**：待用户确认后，执行 `agent-pocket unpair && agent-pocket up`（原账号将立即失效），再把新生成的配对码发给用户。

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
./build/agent-pocket doctor     # 体检本机 Antigravity / Codex / DSH / Cursor 状态与引导
./build/agent-pocket sessions   # 读取四款主力工具的本地会话
./build/agent-pocket up         # 启动引导 + 输出配对码 + 初始化 im_net_sdk 中转通道
```
