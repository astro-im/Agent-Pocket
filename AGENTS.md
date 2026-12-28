# Agent-Pocket · 独立项目约定

## 状态与定位

- **独立项目**（已从 Astro 拆出独立立项，位于独立仓库 `Agent-Pocket/`）。
- **Astro 仅作为第三方可靠消息中转基础能力**（复用 `im-server-core` 独立 `app_id` 租户 + 双端统一 `im_net_sdk` C++ Core SDK），本项目不隶属 `Astro/product-hub`。
- 当前阶段：**Phase 0 开发启动**（电脑端 `connector/` C++ + `im_net_sdk` 最小闭环优先，移动端 `app/` Flutter + `im_net_sdk` FFI 随后接入）。

## 仓库结构

- `docs/`：产品设计、APP 设计、技术路径（`03-技术路径.md`）、高保真规格、开源参考与 IM 中转层需求清单
- `prototype/`：静态 HTML 交互高保真原型（手机 + iPad 分栏）
- `connector/`：电脑端 C++ 单二进制守护进程（直接链接 `im_net_sdk` C ABI，内置 Antigravity / Codex / DSH / Cursor 四工具体检引导与创建/发送/接收适配）
- `app/`：手机 / iPad 端 Flutter 原生工程（通过 FFI 调用 `im_net_sdk`）

## 核心架构红线

- **零新增自有业务后端**：IM 完全作为零业务语义的可靠消息中转层（`RelayTransport`），不耦合 IM 好友、备注、拉黑、群聊。
- **双端统一 `im_net_sdk`**：手机/iPad（Flutter FFI）与电脑（C++ 原生链接）共用同一颗 C++ Core SDK，统一走 `CUSTOM` JSON 信封协议。
- **账号命名与机器/用户区分规范**：Connector 首次自动创建的机器账号统一使用 `ap_node_<os>_<10位小写字母数字>`（`<os>` 为 `mac` / `win` / `lin`），`nickname` 统一为 `PC-<hostname>`；移动端人工注册（`registerWithAccount`）禁止使用保留前缀 `ap_node_` 与历史兼容前缀 `pc_`（不区分大小写）。已存在的 `pc_*` 历史机器凭据保持兼容，无需重新配对。
- **安全与移除**：配对码本机生成与核对（错 3 次换新码）、Ed25519 公钥锁主（`owner_user_id` + 签名验签）、本地租约仲裁；**移除电脑 = 下发持久化 `CUSTOM(pair.revoke)` 令电脑立即停止任务、解绑并退出**。
- **永久冻结的 v1 运维控制通道**：`connector.update`、`connector.updated`、`pair.revoke` 属于独立于业务同步协议（`node.*` / `session.*`）的永久冻结 v1 运维协议，禁止做破坏性字段修改；App 端必须始终保留可手动触发 `connector.update` 的常驻入口，且不得因未知/空版本号拒绝下发更新指令，确保任何历史版本升级后都不会丢失远程自更新能力。
- **产品边界**：不做公开机器人平台、群 Bot、多 Bot 协作、远程桌面或交互式 PTY 终端；会话优先，单机零机器 UI；统一用语“会话 / 项目 / 任务 / 审批 / 电脑”，不用“机器人”“Bot”。
- **输出规范**：中文；命令、路径、代码保持原样；不把未验证的能力写成已支持。
- **工具运行态监测与四态模型**：工具状态必须严格区分 `ready`（就绪）、`not_running`（已配置但桌面端未启动）、`needs_setup`（缺失插件或登录态）、`not_installed`（未安装）并附带 `app_running` 布尔字段；禁止将“软件未启动”混报为 `needs_setup` 或在桌面端未开时假报 `ready`（如 Codex 桌面模式）。Connector 后台轮询需同时比对 `state` 与 `app_running` 并在变化时主动推送 `node.tools`，同时支持 `tool.launch` 远程拉起桌面端。
- **第一性原理、DDD 与模块化开发红线**（详见 [docs/10-工程架构与开发规范.md](docs/10-工程架构与开发规范.md) 与 [docs/09-AI引擎接入规范.md](docs/09-AI引擎接入规范.md)）：
  - **规模硬上限**：新建代码文件建议 ≤ 350 行、硬上限 **≤ 600 行**，全仓任何源码文件绝对上限 **≤ 1,000 行**，单函数 ≤ 80 行；禁止向既有文件堆砌新职责。
  - **DDD 四层单向依赖**：严格区分 `domain/`（纯模型与端口接口）→ `application/`（用例编排与注册表）→ `infrastructure/`（具体引擎适配器、存储、OS、IM SDK）→ `interfaces/` / `presentation/`（CLI / 协议 / UI），`domain/` 与 `application/` 严禁出现 `#ifdef _WIN32` / 平台宏或直接耦合具体引擎实现。
  - **设计模式强制选型**：AI 引擎扩展必须通过 `IAgentEngine` + `EngineRegistry`（策略 + 注册表模式）独立成 `connector/src/infrastructure/engines/<id>_engine.cpp`，流式 CLI / Buddy 引擎必须继承 `StreamCliEngineBase`（模板方法模式），镜像与软删除统一走 `JsonlMirrorStore`（仓储模式）；移动端多态消息渲染遵循「布局槽位 `MessageSlot` + 统一外壳 `MessageRowShell` + 策略接口 `IMessageRenderer` + 注册表 `MessageRendererRegistry` + 窄回调 `MessageActionCallbacks`」；严禁再写巨型 `if (tool_id == ...)` 或 `if (m.kind == ...)` 分发链。
- **`CUSTOM` 消息 UTF-8 安全与单包上限红线**：`im_net_sdk` 的 `CUSTOM` 信封底层走 Protobuf3 `string`，且 Dart FFI 解码默认严格校验 UTF-8。C++ 端严禁对可能含多字节字符（如中文标题、命令摘要、正文）的 `std::string` 直接按字节 `.substr(0, N)` 截断，必须统一使用 `JsonlMirrorStore::TruncateUtf8Safe`；`JsonEscape` 必须做 UTF-8 合法性清洗（非法字节替换为 U+FFFD），App 端 FFI 字符串解码统一使用 `utf8.decode(..., allowMalformed: true)`。长回复（`stream.*`）与 `node.sessions` 需做单包字节上限保护（≤ 28 KB UTF-8 安全截断），严禁将原始 CLI `--json` 整段 stdout 直接塞进回复正文。
- **即时回执与离线持久化消息补拉红线**：任何耗时同步/半同步引擎（流式 CLI、`codex exec` 等）收到 `session.create` / `task.submit` 后，必须先立刻回发 `task.ack` 再执行耗时调用，禁止等整轮任务结束才回执（避免移动端 12 秒超时误落「未读」）。移动端除监听实时 `customMessages` 外，重连上线后必须按每台机器持久化的 `last_custom_seq` 游标通过 `im_sdk_message_pull_messages` 补拉离线持久化 `CUSTOM` 消息并幂等回放（首次无游标时按 `convMaxSeq - 30` 起拉），避免锁屏/后台期间丢失 `task.ack`、`stream.final`、`error`、`session.notify`。
