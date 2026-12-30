---
name: tool-lifecycle-monitoring
description: >-
  Guidelines and reference for monitoring desktop AI tool running state
  (Antigravity, Codex, DSH, Grok Build/Cursor, WorkBuddy, QwenWorkCN, OpenCode), maintaining
  the 4-state tool model (ready / not_running / needs_setup / not_installed), and
  implementing remote desktop app launch (tool.launch) and auth (tool.login) across
  Connector (C++) and App (Flutter). Use when adding or modifying tool adapters,
  doctor checks, tool status UI, or remote launch flows in Agent-Pocket.
---

# Agent-Pocket 桌面端工具运行态监测与远程启动手册

## 1. 四态模型与协议字段

Connector (`connector/src/tools.hpp`, `dispatcher.cpp`) 与 Flutter (`app/lib/src/pocket_controller.dart`, `main.dart`) 必须保持一致：

| `state` | 含义 | 手机端展示 |
| :--- | :--- | :--- |
| `ready` | 已配置且可直接派活 | 绿点「就绪空闲」 |
| `not_running` | 插件/登录态已就绪，但桌面端软件未启动 | 灰点「未启动」+ 中性卡片「在电脑上打开」按钮 |
| `needs_setup` | 缺少桥接插件、未登录或桥接未生效 | 黄点「待配置」+ 复制命令引导卡 |
| `not_installed` | 本机未安装对应软件及 CLI | 灰/黄提示安装 |

同步字段：`app_running: bool`（与 `state` 一同纳入 `PollDesktopActivity()` 的 `BuildToolsSig()` 变化签名，每 ~8s 检查一次并在变化时推送 `node.sync`）。

## 2. 跨平台进程检测避坑

- **macOS (`pgrep -f`)**：必须匹配完整 `.app/Contents/MacOS/<Binary>` 路径，避免误命中无关系统服务或浏览器扩展：
  - `antigravity`: `Antigravity\.app/Contents/MacOS/Antigravity`
  - `dsh`: `DeepSeek Harness\.app/Contents/MacOS/DeepSeek Harness`
  - `codex`: `(Codex|ChatGPT)\.app/Contents/MacOS/(Codex|ChatGPT)`（避免误命中 `ChatGPT for Chrome`）
  - `cursor`: `(Grok Build|Cursor)\.app/Contents/MacOS/(Grok Build|Cursor)`（避免误命中系统 `CursorUIViewService`）
  - `workbuddy`: `ps -axo command` 匹配 `WorkBuddy.app/Contents/MacOS/`，并剔除 `--type=`（Electron 子进程）与 `codebuddy-lite-wb.mjs`（Connector 自身无头 CLI 子进程）
  - `qwen`: `ps -axo command` 匹配 `(QwenWorkCN|QwenWork).app/Contents/MacOS/(QwenWorkCN|QwenWork)`，并剔除 `--type=`、`cli.js`、`flash-cli-acp.mjs`
  - `opencode`: `ps -axo command` 匹配 `OpenCode.app/Contents/MacOS/`，并剔除 `--type=`、`opencode-cli`、`serve --service`（防止将后台常驻 `opencode serve --service` 误判为桌面 GUI 窗口已启动）
- **Windows**：使用 `tasklist /FO CSV /NH` 匹配 `"<ExeName>.exe"`（小写比对，含 `WorkBuddy.exe`、`QwenWorkCN.exe` / `QwenWork.exe`、`OpenCode.exe`）。
- **Linux**：使用 `pgrep -fi` 匹配可执行名。

## 3. 四款工具判定矩阵

1. **Antigravity**：
   - 插件路径：`~/.gemini/config/plugins/agent-pocket-bridge/hooks.json`
   - `ListConversations` 可达 → `ready` (`app_running=true`)
   - 插件已装且 `!app_running` → `not_running`
   - 插件已装且 `app_running` 但端点未同步 → `needs_setup`（提示打开任意会话同步端点）
2. **DSH (DeepSeek Harness)**：
   - 插件路径：`~/.dsh/profiles/desktop/node_modules/@agent-pocket/dsh-bridge`
   - 桌面桥接 `/health` 存活 → `ready` (`mode=desktop_live`, `app_running=true`)
   - 已配 `DEEPSEEK_API_KEY` + CLI 可用 → `ready` (`mode=cli_native`)
   - 有桌面凭证且插件已装：`!app_running` → `not_running`；`app_running` 但桥接未响应 → `needs_setup`（提示重启 DSH）
3. **GPT (Codex)**：
   - 登录态 `~/.codex/auth.json` + CLI 存在：若本机安装了桌面端 App（`Codex.app` / `ChatGPT.app`）且 `!app_running` → 必须报 `not_running`，避免 `codex queue` 干等 20s。
4. **Grok Build (Cursor)**：
   - 优先直连桌面端守护进程 `~/.grok/agent-host-daemon/daemon.sock`（Connect-RPC HTTP/2 `agent.v1.AgentHostService`：`ListModels` / `ListSessions` / `CreateSession` / `SendMessage` / `AttachSession` / `DeleteSession`），实现 `desktop_live` 手机与桌面窗口实时联动；
   - 严格区分四态：未授权（`ListModels` 或 `agent status` 报未登录）→ `needs_setup`；已安装桌面端但 `!app_running` / `daemon.sock` 不可达 → `not_running`；桌面端在线且守护进程已就绪 → `ready`。
5. **WorkBuddy（腾讯）**：
   - 复用 `WorkBuddy.app` 内置 `codebuddy-lite-wb.mjs`（`ELECTRON_RUN_AS_NODE=1` + `CODEBUDDY_CONFIG_DIR=~/.workbuddy`）或独立 `codebuddy` CLI；
   - 检测到非 `$wbEncrypted` 的 CLI 登录态或 `CODEBUDDY_API_KEY` / `CODEBUDDY_AUTH_TOKEN` 即 `ready`（无头 `-p --output-format stream-json` 执行）；未完成 CLI `/login` 时报 `needs_setup`（同时可读 `~/.workbuddy/workbuddy.db` 与 `projects/*/*.jsonl` 桌面历史，并支持 `tool.login` 远程拉起授权终端）。
6. **千问 (QwenWorkCN)**：
   - 复用 `QwenWorkCN.app` 内置 `Contents/Resources/bin/qoderclicn`；
   - `qoderclicn status` 已登录（或配置 `QODER_PERSONAL_ACCESS_TOKEN`）即 `ready`；未登录报 `needs_setup`（同时可读 `~/.qwenworkcn/.harness/flash-cli/qwenwork/qwenwork.db` 桌面会话与工区，支持 `tool.login` 一键远程执行 `qoderclicn login` 唤起浏览器授权）。
7. **OpenCode (`opencode`)**：
   - 查找 `~/.opencode/bin/opencode`、`/opt/homebrew/bin/opencode`、PATH `opencode` 或桌面端内置 CLI；
   - 走 `cli_native` 无头流式模式（`opencode run --format json --auto` + `--session <sid>` 原生续聊 + `--model` / `--agent plan` / `--file`），只读共享 `~/.local/share/opencode/opencode.db`（`project` / `session_v2` / `session_message` / `session_part`）；
   - 本地 `opencode.db`（`credential` / `account` / `control_account`）、`auth.json` 或常见模型 API Key 环境变量就绪即 `ready`；未登录报 `needs_setup`（支持 `tool.login` 一键打开 `opencode auth login` 授权终端）；桌面端与 CLI 均未安装时严格报 `not_installed`。

## 4. 远程启动协议 (`tool.launch` / `tool.launched`)

- 手机端调用 `PocketController.launchTool(toolId)` 发送持久化 `CUSTOM(kind: "tool.launch", tool: "<id>")`，维护防连点 loading 状态与超时兜底。
- Connector 在异步线程调用 `LaunchDesktopTool(tool_id)`（macOS `open -a` / Windows `start "" <exe>` / Linux `nohup`），立即回执 `tool.launched`，并在成功启动后延迟 `3s`、`7s` 自动复检工具签名，变化时主动推送 `node.sync`。

## 5. 修改后验证清单

1. 编译并验证 Connector：
   ```bash
   cmake --build connector/build --target agent-pocket -j
   ./connector/build/agent-pocket doctor
   ./connector/build/agent-pocket selftest
   ```
2. 静态检查与单元测试 Flutter：
   ```bash
   cd app && flutter analyze lib/main.dart lib/src/pocket_controller.dart
   flutter test test/workspace_cache_test.dart test/im_connection_and_messages_test.dart test/completion_feedback_test.dart
   ```
