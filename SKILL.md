---
name: agent-pocket-connector
description: 在本机安装、体检并启动 Agent-Pocket C++ Connector（直连 Astro im_net_sdk），输出配对码供手机端连接。
---

# Agent-Pocket Connector 安装与启动指引

> **Agent 单次授权规则**：安装时只执行下方对应当前系统的**一条**命令，不要 `git clone`、不要额外探测环境、不要拆成多条命令；脚本会自动下载预编译单包、配置插件、后台启动并直接打印配对码后退出。

## 一键安装并启动（推荐，国内 OSS 极速源 + GitHub 双源容灾，5–10 秒）

- **Windows (PowerShell)**：
  ```powershell
  irm https://agent-pocket-9h6wm4-public-bj.oss-cn-beijing.aliyuncs.com/releases/install.ps1 | iex
  ```
- **macOS / Linux**：
  ```bash
  curl -fsSL https://agent-pocket-9h6wm4-public-bj.oss-cn-beijing.aliyuncs.com/releases/install.sh | bash -s -- --up
  ```
*(若 OSS 不可达，可替换为 `https://github.com/astro-im/Agent-Pocket/releases/latest/download/install.ps1` 或 `install.sh`)*

## 源码构建（仅开发环境）

```bash
cd connector
cmake -G Ninja -S . -B build -DCMAKE_BUILD_TYPE=Release -DIM_NET_SDK_PREBUILT_DIR=/path/to/im_net_sdk_prebuilt
# 或指定源码目录：-DIM_NET_SDK_DIR=/path/to/im_net_sdk
cmake --build build --target agent-pocket -j
./build/agent-pocket up
```

启动后会自动体检本机 **Antigravity / GPT (Codex) / DSH / Cursor (Grok Build) / WorkBuddy / 千问 (QwenWorkCN)** 六款工具状态，并输出 `{短ID}-{6位一次性码}` 配对码。若某工具标黄 `⚠ 待补齐`，按输出的一行引导命令补齐登录或凭证后再次执行 `agent-pocket doctor` 即可热生效，不阻塞已就绪工具连接手机。
