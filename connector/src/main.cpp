#include "dispatcher.hpp"
#include "relay_client.hpp"
#include "shell_util.hpp"
#include "tools.hpp"

#include <signal.h>
#include <sys/stat.h>

#include <atomic>
#include <chrono>
#include <filesystem>
#include <fstream>
#include <iostream>
#include <string>
#include <thread>
#include <unordered_map>
#include <vector>

namespace fs = std::filesystem;
using namespace agent_pocket;

namespace {

std::atomic<bool> g_stop_requested{false};

void OnSignal(int) {
  g_stop_requested.store(true);
}

std::unordered_map<std::string, std::string> LoadDotEnv(const std::string& path) {
  std::unordered_map<std::string, std::string> kv;
  std::ifstream in(path);
  std::string line;
  while (std::getline(in, line)) {
    std::string t = Trim(line);
    if (t.empty() || t[0] == '#') continue;
    size_t eq = t.find('=');
    if (eq == std::string::npos) continue;
    std::string k = Trim(t.substr(0, eq));
    std::string v = Trim(t.substr(eq + 1));
    if (v.size() >= 2 && ((v.front() == '"' && v.back() == '"') ||
                          (v.front() == '\'' && v.back() == '\''))) {
      v = v.substr(1, v.size() - 2);
    }
    kv[k] = v;
  }
  return kv;
}

void PrintUsage() {
  std::cout
      << "Agent-Pocket Connector (C++ · im_net_sdk " << RelayClient::SdkVersion() << ")\n\n"
      << "用法:\n"
      << "  agent-pocket setup [--force]                         桌面端一次性安装引导（初始化目录、体检四工具、生成自启配置与配对码）\n"
      << "  agent-pocket doctor                                  体检四款主力工具并给出 1 步补齐引导\n"
      << "  agent-pocket up [--app-id ID --secret S --nav URL]   启动本机引导、生成配对码并初始化 IM 中转\n"
      << "  agent-pocket sessions [--tool all|antigravity|codex|dsh|cursor] [--limit 5]\n"
      << "                                                       读取本地会话列表\n"
      << "  agent-pocket read --tool T --session ID [--limit 6]  读取指定会话的最近消息正文\n"
      << "  agent-pocket create --tool T --cwd PATH --prompt P   在指定工具创建会话\n"
      << "  agent-pocket send --tool T --session ID --cwd PATH --prompt P [--mode queue|exec]\n"
      << "                                                       向指定会话发送消息 / 续跑\n"
      << "  agent-pocket selftest                                离线自测配对/防爆破/鉴权/去重/cli.exec/pair.revoke 闭环\n"
      << "  agent-pocket status                                  查看 SDK 版本与本机就绪摘要\n";
}

int PrintDoctorReport(const std::vector<ToolCheckResult>& results) {
  int ready_count = 0;
  std::cout << "\n  [1/2] 本机工具体检（Antigravity / GPT Codex / DSH / Cursor）\n";
  for (const auto& t : results) {
    const char* icon = "✗";
    const char* label = "未安装";
    if (t.state == ToolState::kReady) {
      icon = "✓";
      label = "就绪";
      ++ready_count;
    } else if (t.state == ToolState::kNeedsSetup) {
      icon = "⚠";
      label = "待补齐";
    }
    std::cout << "    " << icon << " " << t.display_name;
    for (size_t i = t.display_name.size(); i < 14; ++i) std::cout << ' ';
    std::cout << label << "（" << t.session_count << " 个会话 · " << t.detail << "）\n";
    if (!t.fix_hint.empty()) {
      std::cout << "        └─ 引导: " << t.fix_hint << "\n";
    }
  }
  return ready_count;
}

std::string ArgValue(int argc, char** argv, const std::string& flag, const std::string& def = "") {
  for (int i = 2; i + 1 < argc; ++i) {
    if (flag == argv[i]) return argv[i + 1];
  }
  return def;
}

}  // namespace

int main(int argc, char** argv) {
  if (argc < 2) {
    PrintUsage();
    return 0;
  }

  std::string cmd = argv[1];
  if (cmd == "-h" || cmd == "--help" || cmd == "help") {
    PrintUsage();
    return 0;
  }

  if (cmd == "status") {
    std::cout << "Agent-Pocket Connector v0.1.0\n";
    std::cout << "  im_net_sdk: " << RelayClient::SdkVersion() << "\n";
    auto results = RunFourToolDoctor();
    int ready = PrintDoctorReport(results);
    std::cout << "\n  摘要: " << ready << "/" << results.size() << " 款工具已就绪\n";
    return 0;
  }

  if (cmd == "setup") {
    bool force = false;
    for (int i = 2; i < argc; ++i) {
      if (std::string("--force") == argv[i]) force = true;
    }

    std::string data_dir = HomeDir() + "/.agent-pocket";
    std::string cfg_path = data_dir + "/config.json";
    std::error_code ec;
    fs::create_directories(data_dir + "/sdk_data", ec);
    ::chmod(data_dir.c_str(), 0700);

    bool already_done = PathExists(cfg_path);
    std::cout << "\n============================================================\n";
    std::cout << "  Agent-Pocket 桌面端安装引导  v0.1.0 (im_net_sdk "
              << RelayClient::SdkVersion() << ")\n";
    std::cout << "============================================================\n";
    if (already_done && !force) {
      std::cout << "\n  ✓ 检测到本机已完成过首次安装引导（" << cfg_path << "）\n"
                << "    如需重新执行完整引导，请运行: agent-pocket setup --force\n";
    }

    std::cout << "\n  [步骤 1/4] 本机配置目录初始化\n";
    std::cout << "    ✓ 数据目录就绪: " << data_dir << " (权限 0700)\n";

    auto results = RunFourToolDoctor();
    int ready = 0;
    std::cout << "\n  [步骤 2/4] 本机主力工具自动体检（Antigravity / GPT Codex / DSH / Cursor）\n";
    for (const auto& t : results) {
      const char* icon = (t.state == ToolState::kReady) ? "✓"
                         : (t.state == ToolState::kNeedsSetup ? "⚠" : "✗");
      const char* label = (t.state == ToolState::kReady) ? "就绪"
                          : (t.state == ToolState::kNeedsSetup ? "待补齐" : "未安装");
      if (t.state == ToolState::kReady) ++ready;
      std::cout << "    " << icon << " " << t.display_name;
      for (size_t i = t.display_name.size(); i < 14; ++i) std::cout << ' ';
      std::cout << label << "（" << t.session_count << " 个会话 · " << t.detail << "）\n";
      if (!t.fix_hint.empty()) {
        std::cout << "        └─ 下一步: " << t.fix_hint << "\n";
      }
    }

    // Write launchd plist template for macOS background daemon
    std::string plist_path = data_dir + "/com.agentpocket.connector.plist";
    {
      std::ofstream plist(plist_path);
      plist << "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n"
            << "<!DOCTYPE plist PUBLIC \"-//Apple//DTD PLIST 1.0//EN\" "
               "\"http://www.apple.com/DTDs/PropertyList-1.0.dtd\">\n"
            << "<plist version=\"1.0\"><dict>\n"
            << "  <key>Label</key><string>com.agentpocket.connector</string>\n"
            << "  <key>ProgramArguments</key><array>\n"
            << "    <string>" << HomeDir() << "/.local/bin/agent-pocket</string>\n"
            << "    <string>up</string>\n"
            << "  </array>\n"
            << "  <key>RunAtLoad</key><true/>\n"
            << "  <key>KeepAlive</key><true/>\n"
            << "</dict></plist>\n";
    }
    std::cout << "\n  [步骤 3/4] 后台常驻与开机自启模板\n";
    std::cout << "    ✓ 已生成 macOS launchd 配置: " << plist_path << "\n";
    std::cout << "      启用自启命令: cp " << plist_path
              << " ~/Library/LaunchAgents/ && launchctl load ~/Library/LaunchAgents/com.agentpocket.connector.plist\n";

    auto pair = RelayClient::GeneratePairingCode();
    if (!already_done || force) {
      std::ofstream cfg(cfg_path);
      cfg << "{\n"
          << "  \"version\": 1,\n"
          << "  \"onboarding_completed\": true,\n"
          << "  \"endpoint_short_id\": \"" << pair.endpoint_short_id << "\",\n"
          << "  \"sdk_version\": \"" << RelayClient::SdkVersion() << "\"\n"
          << "}\n";
    }

    std::cout << "\n  [步骤 4/4] 手机连接配对（已就绪 " << ready << "/" << results.size()
              << " 款工具，其余补齐后自动热生效）\n";
    std::cout << "    配对码  " << pair.Formatted() << "   （10 分钟有效，错 3 次自动换新）\n";
    std::cout << "    配对页  pocket.astro/pair\n";
    std::cout << "\n  ✓ 首次安装引导完成！后续日常运行只需执行: agent-pocket up\n\n";
    return 0;
  }

  if (cmd == "doctor") {
    std::cout << "\n  Agent-Pocket Connector v0.1.0 (C++ · im_net_sdk "
              << RelayClient::SdkVersion() << ")\n";
    auto results = RunFourToolDoctor();
    int ready = PrintDoctorReport(results);
    std::cout << "\n  结论: " << ready << "/" << results.size()
              << " 款工具已就绪（未就绪工具不影响其他工具使用，补齐后再次运行 doctor 即可热生效）。\n\n";
    return 0;
  }

  if (cmd == "up") {
    bool run_once = false;
    for (int i = 2; i < argc; ++i) {
      if (std::string("--once") == argv[i]) run_once = true;
    }

    std::cout << "\n  Agent-Pocket Connector v0.1.0 (C++ · im_net_sdk "
              << RelayClient::SdkVersion() << ")\n";
    auto results = RunFourToolDoctor();
    int ready = PrintDoctorReport(results);

    std::string state_dir = HomeDir() + "/.agent-pocket";
    std::error_code ec;
    fs::create_directories(state_dir + "/sdk_data", ec);
    ::chmod(state_dir.c_str(), 0700);

    auto dotenv = LoadDotEnv(state_dir + "/.env");
    auto get_cfg = [&](const std::string& flag, const char* env_key) {
      std::string v = ArgValue(argc, argv, flag, GetEnvString(env_key));
      if (v.empty()) {
        auto it = dotenv.find(env_key);
        if (it != dotenv.end()) v = it->second;
      }
      return v;
    };

    std::string app_id = get_cfg("--app-id", "AGENT_POCKET_APP_ID");
    std::string secret = get_cfg("--secret", "AGENT_POCKET_CLIENT_SECRET");
    std::string nav = get_cfg("--nav", "AGENT_POCKET_NAV_URL");

    if (app_id.empty() || secret.empty() || nav.empty()) {
      auto pair = RelayClient::GeneratePairingCode();
      std::cout << "\n  [2/2] 连接手机（已就绪 " << ready
                << " 款工具可立即使用，其余补齐后自动热生效）\n";
      std::cout << "    配对码  " << pair.Formatted()
                << "     10 分钟后失效（错 3 次或超时自动换新码）\n";
      std::cout << "    配对页  pocket.astro/pair（非 TTY / Agent 窗口直接复制上面配对码粘贴）\n";
      std::cout << "\n  [提示] 尚未配置 ~/.agent-pocket/.env（AGENT_POCKET_APP_ID / CLIENT_SECRET / NAV_URL），当前仅完成本机自检。\n\n";
      return 0;
    }

    RelayConfig cfg;
    cfg.storage_dir = state_dir + "/sdk_data";
    cfg.environment = "prod";
    cfg.app_id = app_id;
    cfg.client_secret = secret;
    cfg.nav_type = (nav.rfind("http", 0) == 0) ? "http" : "tcp";
    cfg.nav_host = nav;
    cfg.nav_port = 0;

    RelayClient relay;
    ConnectorDispatcher* active_dispatcher = nullptr;
    std::string err;
    if (!relay.Initialize(
            cfg,
            [&](const IncomingCustomEvent& ev) {
              if (active_dispatcher) active_dispatcher->HandleIncoming(ev);
            },
            &err)) {
      std::cerr << "\n  ✗ IM 中转层初始化失败: " << err << "\n";
      return 1;
    }

    std::cout << "\n  [2/2] 正在连接 Astro IM 中转服务（app_id=" << app_id
              << ", nav=" << nav << "）...\n";
    std::string endpoint_uid;
    if (!relay.ConnectAndAuthenticate(state_dir, &endpoint_uid, &err)) {
      std::cerr << "  ✗ 连接/登录中转服务失败: " << err << "\n";
      return 1;
    }

    auto pair = RelayClient::GeneratePairingCode(endpoint_uid);
    ConnectorDispatcher dispatcher(
        state_dir,
        pair,
        [&](const OutgoingEnvelope& out) {
          std::string send_err;
          return relay.SendCustom(out.to_uid, out.json, out.need_persist, out.need_push, &send_err);
        },
        [&]() {
          std::cout << "\n  ✓ 收到主人 pair.revoke 指令：已清空绑定并停止工作。\n";
          g_stop_requested.store(true);
        });
    active_dispatcher = &dispatcher;

    std::cout << "  ✓ 已接入 Astro IM 中转通道！本机端点 ID: " << endpoint_uid << "\n";
    if (dispatcher.IsPaired()) {
      std::cout << "  ✓ 已绑定主人账号: " << dispatcher.OwnerUserId() << "（自动恢复监听中）\n";
    } else {
      std::cout << "    配对码  " << pair.Formatted()
                << "     10 分钟后失效（错 3 次或超时自动换新码）\n";
      std::cout << "    配对页  pocket.astro/pair（手机扫码或粘贴配对码即可认领）\n";
    }

    if (run_once) {
      std::cout << "  ✓ --once 联调检查通过，正在安全断开退出。\n\n";
      relay.Shutdown();
      return 0;
    }

    ::signal(SIGINT, OnSignal);
    ::signal(SIGTERM, OnSignal);
    std::cout << "  ✓ 后台中转监听运行中（按 Ctrl+C 退出）...\n";
    while (!g_stop_requested.load()) {
      std::this_thread::sleep_for(std::chrono::milliseconds(200));
    }
    relay.Shutdown();
    return 0;
  }

  if (cmd == "selftest") {
    std::string tmp_dir = "/tmp/agent-pocket-selftest";
    std::error_code ec;
    fs::remove_all(tmp_dir, ec);

    std::vector<OutgoingEnvelope> sent;
    bool shutdown_called = false;
    auto initial_pair = RelayClient::GeneratePairingCode("104829");
    std::string orig_code = initial_pair.one_time_code;

    ConnectorDispatcher d(
        tmp_dir, initial_pair,
        [&](const OutgoingEnvelope& out) {
          sent.push_back(out);
          return true;
        },
        [&]() { shutdown_called = true; });

    auto fail = [&](const char* name) {
      std::cerr << "✗ selftest failed: " << name << "\n";
      fs::remove_all(tmp_dir, ec);
      return 1;
    };

    // 1. 3 wrong pairing attempts must rotate the code
    for (int i = 0; i < 3; ++i) {
      d.HandleIncoming({"m" + std::to_string(i), "phone_1", "pc_1",
                        "{\"v\":1,\"kind\":\"pair.hello\",\"id\":\"bad_" + std::to_string(i) +
                            "\",\"code\":\"WRONG0\"}",
                        "", i + 1, true});
    }
    if (d.ActivePairingCode().one_time_code == orig_code) return fail("3-strike code rotation");

    // 2. Valid pair.hello + pair.confirm locks owner_user_id
    std::string valid_code = d.ActivePairingCode().one_time_code;
    if (!d.HandleIncoming({"m10", "phone_owner", "pc_1",
                           "{\"v\":1,\"kind\":\"pair.hello\",\"id\":\"h1\",\"code\":\"" + valid_code + "\"}",
                           "", 10, true})) {
      return fail("pair.hello");
    }
    if (!d.HandleIncoming({"m11", "phone_owner", "pc_1",
                           "{\"v\":1,\"kind\":\"pair.confirm\",\"id\":\"c1\",\"code\":\"" + valid_code +
                               "\",\"owner_pub\":\"ed25519_test\"}",
                           "", 11, true})) {
      return fail("pair.confirm");
    }
    if (!d.IsPaired() || d.OwnerUserId() != "phone_owner") return fail("owner lock");

    // 3. Stranger command must be dropped
    if (d.HandleIncoming({"m12", "stranger", "pc_1",
                          "{\"v\":1,\"kind\":\"node.sync\",\"id\":\"s1\"}", "", 12, true})) {
      return fail("stranger rejection");
    }

    // 4. Owner node.sync + duplicate id dedup
    if (!d.HandleIncoming({"m13", "phone_owner", "pc_1",
                           "{\"v\":1,\"kind\":\"node.sync\",\"id\":\"sync_1\"}", "", 13, true})) {
      return fail("owner node.sync");
    }
    if (d.HandleIncoming({"m14", "phone_owner", "pc_1",
                          "{\"v\":1,\"kind\":\"node.sync\",\"id\":\"sync_1\"}", "", 14, true})) {
      return fail("client_msg_id dedup");
    }

    // 5. Owner cli.exec
    if (!d.HandleIncoming({"m15", "phone_owner", "pc_1",
                           "{\"v\":1,\"kind\":\"cli.exec\",\"id\":\"cli_1\",\"cwd\":\"/tmp\",\"cmd\":\"echo pocket_ok\"}",
                           "", 15, true})) {
      return fail("cli.exec");
    }
    if (sent.empty() || sent.back().json.find("pocket_ok") == std::string::npos) {
      return fail("cli.exec output");
    }

    // 6. Owner pair.revoke clears owner & invokes shutdown
    if (!d.HandleIncoming({"m16", "phone_owner", "pc_1",
                           "{\"v\":1,\"kind\":\"pair.revoke\",\"id\":\"rev_1\"}", "", 16, true})) {
      return fail("pair.revoke");
    }
    if (!d.IsRevoked() || d.IsPaired() || !shutdown_called) return fail("revoke shutdown");

    fs::remove_all(tmp_dir, ec);
    std::cout << "✓ selftest 全部通过（6/6：配对错3次换码 / 公钥锁主 / 陌生人拦截 / 幂等去重 / cli.exec / pair.revoke 停机），共发出 "
              << sent.size() << " 条协议回执。\n";
    return 0;
  }

  if (cmd == "sessions") {
    std::string tool = ArgValue(argc, argv, "--tool", "all");
    int limit = std::stoi(ArgValue(argc, argv, "--limit", "5"));
    auto list = ListToolSessions(tool, limit);
    std::cout << "共读取到 " << list.size() << " 条会话（filter=" << tool << "）：\n";
    for (const auto& s : list) {
      std::cout << "  [" << s.tool_id << "] " << s.session_id.substr(0, 12)
                << " | " << s.status
                << " | " << (s.title.empty() ? s.project_path : s.title) << "\n";
    }
    return 0;
  }

  if (cmd == "read") {
    std::string tool = ArgValue(argc, argv, "--tool");
    std::string sid = ArgValue(argc, argv, "--session");
    int limit = std::stoi(ArgValue(argc, argv, "--limit", "6"));
    if (tool.empty() || sid.empty()) {
      std::cerr << "缺少参数: --tool 和 --session 为必填\n";
      return 2;
    }
    auto msgs = ReadToolSession(tool, sid, limit);
    std::cout << "读取到 " << msgs.size() << " 条消息 [" << tool << ":" << sid << "]：\n";
    for (const auto& m : msgs) {
      std::string preview = m.text;
      if (preview.size() > 180) {
        size_t cut = 180;
        while (cut > 0 && (static_cast<unsigned char>(preview[cut]) & 0xC0) == 0x80) --cut;
        preview = preview.substr(0, cut) + "...";
      }
      std::cout << "  [" << m.role << "] " << preview << "\n";
    }
    return 0;
  }

  if (cmd == "create") {
    std::string tool = ArgValue(argc, argv, "--tool");
    std::string cwd = ArgValue(argc, argv, "--cwd", "/Users/dylan/workspace");
    std::string prompt = ArgValue(argc, argv, "--prompt");
    std::string title = ArgValue(argc, argv, "--title");
    if (tool.empty() || prompt.empty()) {
      std::cerr << "缺少参数: --tool 和 --prompt 为必填\n";
      return 2;
    }
    auto res = CreateToolSession(tool, cwd, prompt, title);
    if (res.ok) {
      std::cout << "✓ 创建成功 [" << res.tool_id << "] mode=" << res.mode
                << " session_id=" << res.session_id << "\n"
                << res.reply_text << "\n";
      return 0;
    }
    std::cerr << "✗ 创建失败 [" << res.error_code << "]: " << res.error_message << "\n";
    if (!res.fix_hint.empty()) std::cerr << "  引导: " << res.fix_hint << "\n";
    return 1;
  }

  if (cmd == "send") {
    std::string tool = ArgValue(argc, argv, "--tool");
    std::string sid = ArgValue(argc, argv, "--session");
    std::string cwd = ArgValue(argc, argv, "--cwd", "/Users/dylan/workspace");
    std::string prompt = ArgValue(argc, argv, "--prompt");
    std::string mode = ArgValue(argc, argv, "--mode");
    if (tool.empty() || sid.empty() || prompt.empty()) {
      std::cerr << "缺少参数: --tool、--session 和 --prompt 为必填\n";
      return 2;
    }
    auto res = SendToolMessage(tool, sid, cwd, prompt, mode);
    if (res.ok) {
      std::cout << "✓ 发送成功 [" << res.tool_id << "] mode=" << res.mode
                << " session_id=" << res.session_id << "\n"
                << res.reply_text << "\n";
      return 0;
    }
    std::cerr << "✗ 发送失败 [" << res.error_code << "]: " << res.error_message << "\n";
    if (!res.fix_hint.empty()) std::cerr << "  引导: " << res.fix_hint << "\n";
    return 1;
  }

  std::cerr << "未知命令: " << cmd << "\n";
  PrintUsage();
  return 2;
}
