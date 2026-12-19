# Agent-Pocket · 独立项目约定

## 状态与定位

- **独立项目**（已从 Astro 拆出独立立项，根目录 `/Users/dylan/workspace/Agent-Pocket`）。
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
- **安全与移除**：配对码本机生成与核对（错 3 次换新码）、Ed25519 公钥锁主（`owner_user_id` + 签名验签）、本地租约仲裁；**移除电脑 = 下发持久化 `CUSTOM(pair.revoke)` 令电脑立即停止任务、解绑并退出**。
- **产品边界**：不做公开机器人平台、群 Bot、多 Bot 协作、远程桌面或交互式 PTY 终端；会话优先，单机零机器 UI；统一用语“会话 / 项目 / 任务 / 审批 / 电脑”，不用“机器人”“Bot”。
- **输出规范**：中文；命令、路径、代码保持原样；不把未验证的能力写成已支持。
