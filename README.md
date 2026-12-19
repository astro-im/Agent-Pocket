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

## 快速开始（Connector C++）

```bash
cd connector
cmake -S . -B build -DIM_NET_SDK_DIR=/Users/dylan/workspace/Astro/sdks/im_net_sdk
cmake --build build -j
./build/agent-pocket doctor     # 体检本机 Antigravity / Codex / DSH / Cursor 状态与引导
./build/agent-pocket sessions   # 读取四款主力工具的本地会话
./build/agent-pocket up         # 启动引导 + 输出配对码 + 初始化 im_net_sdk 中转通道
```
