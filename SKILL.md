---
name: agent-pocket-connector
description: 在本机安装、体检并启动 Agent-Pocket C++ Connector（直连 Astro im_net_sdk），输出配对码供手机端连接。
---

# Agent-Pocket Connector 安装与启动指引

1. 若已预置编译产物，直接运行 `agent-pocket up`；若从源码构建：
   ```bash
   cd connector
   cmake -S . -B build -DCMAKE_BUILD_TYPE=Release
   cmake --build build --target agent-pocket -j
   ./build/agent-pocket up
   ```
2. 启动后会自动体检本机 **Antigravity / GPT (Codex) / DSH / Cursor** 四款工具状态，并输出 `{短ID}-{6位一次性码}` 配对码。
3. 若某工具标黄 `⚠ 待补齐`，按输出的一行引导命令补齐登录或凭证后再次执行 `agent-pocket doctor` 即可热生效，不阻塞已就绪工具连接手机。
