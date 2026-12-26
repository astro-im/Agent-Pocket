#include "dispatcher.hpp"
#include "infrastructure/os/daemon_manager.hpp"
#include "infrastructure/os/engine_helpers.hpp"
#include "infrastructure/qr/pairing_qr.hpp"
#include "infrastructure/qr/qr_encoder.hpp"
#include "relay_client.hpp"
#include "shell_util.hpp"
#include "tools.hpp"

#include <csignal>
#include <cstdio>
#include <cstdlib>

#include <atomic>
#include <chrono>
#include <condition_variable>
#include <deque>
#include <filesystem>
#include <fstream>
#include <iostream>
#include <mutex>
#include <sstream>
#include <string>
#include <thread>
#include <unordered_map>
#include <vector>

namespace fs = std::filesystem;
using namespace agent_pocket;

#ifndef AGENT_POCKET_VERSION
#define AGENT_POCKET_VERSION "0.3.17"
#endif
#ifndef AGENT_POCKET_DEFAULT_APP_ID
#define AGENT_POCKET_DEFAULT_APP_ID ""
#endif
#ifndef AGENT_POCKET_DEFAULT_CLIENT_SECRET
#define AGENT_POCKET_DEFAULT_CLIENT_SECRET ""
#endif
#ifndef AGENT_POCKET_DEFAULT_NAV_URL
#define AGENT_POCKET_DEFAULT_NAV_URL "https://nav.astro-talk.org"
#endif

namespace {

std::atomic<bool> g_stop_requested{false};
std::atomic<bool> g_restart_requested{false};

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
      << "Agent-Pocket Connector v" << AGENT_POCKET_VERSION << " (C++ · im_net_sdk " << RelayClient::SdkVersion() << ")\n\n"
      << "用法:\n"
      << "  agent-pocket start [--autostart|--no-autostart]      后台启动常驻连接器（输出有效配对码/二维码后立即返回终端）\n"
      << "  agent-pocket stop [--disable-autostart]              停止后台运行的连接器\n"
      << "  agent-pocket restart                                 重启后台运行的连接器（换绑 unpair 后推荐执行）\n"
      << "  agent-pocket logs [-f] [-n 50]                       查看或实时跟踪后台运行日志\n"
      << "  agent-pocket status                                  查看后台运行状态、绑定信息、SDK 版本与工具就绪摘要\n"
      << "  agent-pocket up [-d|--daemon] [--app-id ID --secret S --nav URL]\n"
      << "                                                       启动连接器（默认前台运行；加 -d/--daemon 转入后台常驻）\n"
      << "  agent-pocket qr                                      在终端直接显示当前有效配对二维码与配对码\n"
      << "  agent-pocket setup [--force]                         桌面端一次性安装引导（初始化目录、体检本机工具与配对码）\n"
      << "  agent-pocket doctor                                  体检本机 AI 工具并给出 1 步补齐引导\n"
      << "  agent-pocket sessions [--tool all|antigravity|codex|dsh|cursor|workbuddy|qwen] [--limit 5]\n"
      << "                                                       读取本地会话列表\n"
      << "  agent-pocket read --tool T --session ID [--limit 6]  读取指定会话的最近消息正文\n"
      << "  agent-pocket create --tool T --cwd PATH --prompt P   在指定工具创建会话\n"
      << "  agent-pocket send --tool T --session ID --cwd PATH --prompt P [--mode queue|exec]\n"
      << "                                                       向指定会话发送消息 / 续跑\n"
      << "  agent-pocket selftest                                离线自测配对/防爆破/鉴权/去重/cli.exec/pair.revoke 闭环\n"
      << "  agent-pocket mock-phone --code UID-CODE [--tool dsh] [--cwd PATH] [--prompt P]\n"
      << "                                                       模拟手机端经真实 Astro IM 中转完成配对与远程派活\n"
      << "  agent-pocket unpair                                  清空本机主人绑定（重置后运行 restart 或 start 生成新配对码）\n"
      << "  agent-pocket uninstall                               移除开机自启、桥接插件并卸载本机连接器\n";
}

int PrintDoctorReport(const std::vector<ToolCheckResult>& results) {
  int ready_count = 0;
  std::cout << "\n  [1/2] 本机工具体检（Antigravity / GPT Codex / DSH / Grok Build / WorkBuddy / 千问）\n";
  for (const auto& t : results) {
    const char* icon = "✗";
    const char* label = "未安装";
    if (t.state == ToolState::kReady) {
      icon = "✓";
      label = "就绪";
      ++ready_count;
    } else if (t.state == ToolState::kNotRunning) {
      icon = "○";
      label = "未启动";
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

bool HasFlag(int argc, char** argv, const std::string& flag) {
  for (int i = 2; i < argc; ++i) {
    if (flag == argv[i]) return true;
  }
  return false;
}

std::vector<std::string> CollectRelayOverrideArgs(int argc, char** argv) {
  std::vector<std::string> out;
  for (const char* k : {"--app-id", "--secret", "--nav"}) {
    std::string v = ArgValue(argc, argv, k);
    if (!v.empty()) {
      out.push_back(k);
      out.push_back(v);
    }
  }
  return out;
}

}  // namespace

int main(int argc, char** argv) {
  EnableUtf8Console();
  // connector.log is a redirected file: force line buffering so logs are visible in real time.
  std::setvbuf(stdout, nullptr, _IOLBF, 0);
  if (argc < 2) {
    PrintUsage();
    return 0;
  }

  std::string cmd = argv[1];
  if (cmd == "-h" || cmd == "--help" || cmd == "help") {
    PrintUsage();
    return 0;
  }

  if (cmd == "unpair") {
    std::string state_dir = HomeDir() + "/.agent-pocket";
    std::string owner_path = state_dir + "/owner.json";
    RemovePairingQrFiles(state_dir);
    std::error_code ec;
    auto st = QueryDaemonStatus(state_dir);
    if (fs::exists(owner_path, ec)) {
      fs::remove(owner_path, ec);
      std::cout << "✓ 已清空本机主人绑定（" << owner_path << "）。"
                << (st.running
                        ? "请执行 `agent-pocket restart` 重启后台服务以生成新配对码。\n"
                        : "请执行 `agent-pocket start`（后台）或 `agent-pocket up`（前台）生成新配对码。\n");
    } else {
      std::cout << "当前本机尚未绑定任何手机账号。"
                << (st.running ? "可运行 `agent-pocket qr` 查看当前配对码。\n"
                               : "可运行 `agent-pocket start` 后台启动并生成配对码。\n");
    }
    return 0;
  }

  if (cmd == "start" || cmd == "daemon" || cmd == "restart") {
    DaemonStartOptions opts;
    opts.state_dir = HomeDir() + "/.agent-pocket";
    opts.self_exe = ResolveSelfExecutablePath(argv[0]);
    opts.extra_up_args = CollectRelayOverrideArgs(argc, argv);
    opts.enable_autostart = !HasFlag(argc, argv, "--no-autostart");
    opts.force_autostart = HasFlag(argc, argv, "--autostart");
    opts.restart_if_running = (cmd == "restart");
    return StartConnectorDaemon(opts);
  }

  if (cmd == "stop") {
    std::string state_dir = HomeDir() + "/.agent-pocket";
    return StopConnectorDaemon(state_dir, /*quiet=*/false, HasFlag(argc, argv, "--disable-autostart"));
  }

  if (cmd == "logs" || cmd == "log") {
    int lines = 50;
    std::string n_raw = ArgValue(argc, argv, "-n", ArgValue(argc, argv, "--lines", "50"));
    try {
      lines = std::stoi(n_raw);
    } catch (...) {
      lines = 50;
    }
    bool follow = HasFlag(argc, argv, "-f") || HasFlag(argc, argv, "--follow");
    if (follow) {
      ::signal(SIGINT, OnSignal);
      ::signal(SIGTERM, OnSignal);
    }
    return PrintConnectorLogs(HomeDir() + "/.agent-pocket", lines, follow, g_stop_requested);
  }

  if (cmd == "qr" || cmd == "pair") {
    std::string state_dir = HomeDir() + "/.agent-pocket";
    std::string owner_path = state_dir + "/owner.json";
    if (PathExists(owner_path)) {
      std::ifstream in(owner_path);
      std::ostringstream ss;
      ss << in.rdbuf();
      std::string owner_uid = ExtractJsonStringField(ss.str(), "owner_user_id");
      if (!owner_uid.empty()) {
        std::cout << "✓ 本机已绑定主人账号: " << owner_uid
                  << "（如需绑定新账号，请执行 `agent-pocket unpair && agent-pocket restart`）。\n";
        return 0;
      }
    }
    PairingCode active_pair;
    if (!TryLoadActivePairingCode(state_dir, &active_pair)) {
      std::cerr << "当前没有有效配对码，请先运行 `agent-pocket start`（后台）或 `agent-pocket up`（前台）启动连接器。\n";
      return 1;
    }
    std::cout << "\n  语兜 Agent-Pocket · 手机扫码或输入配对码连接\n"
              << "    配对码    " << active_pair.Formatted() << "  （10 分钟内有效）\n\n"
              << RenderPairingQrTerminal(active_pair, "    ") << "\n";
    return 0;
  }

  if (cmd == "uninstall") {
    std::string state_dir = ArgValue(argc, argv, "--state-dir", HomeDir() + "/.agent-pocket");
    StopConnectorDaemon(state_dir, /*quiet=*/true, /*disable_autostart=*/true);
    ScheduleSelfUninstall(state_dir);
    std::cout << "✓ 已移除开机自启与桥接插件，正在后台清理连接器程序与配置目录（" << state_dir << "）。\n";
    return 0;
  }

  if (cmd == "status") {
    std::string state_dir = HomeDir() + "/.agent-pocket";
    auto dst = QueryDaemonStatus(state_dir);
    std::cout << "Agent-Pocket Connector v" << AGENT_POCKET_VERSION << "\n";
    std::cout << "  im_net_sdk: " << RelayClient::SdkVersion() << "\n";
    if (dst.running) {
      std::cout << "  后台进程:   ✓ 运行中 (PID " << dst.pid << " · " << dst.manager << ")\n";
    } else {
      std::cout << "  后台进程:   ○ 未运行（可执行 `agent-pocket start` 后台启动）\n";
    }
    std::string owner_path = state_dir + "/owner.json";
    if (PathExists(owner_path)) {
      std::ifstream in(owner_path);
      std::ostringstream ss;
      ss << in.rdbuf();
      std::string owner_uid = ExtractJsonStringField(ss.str(), "owner_user_id");
      if (!owner_uid.empty()) {
        std::cout << "  主人绑定:   ✓ 已绑定 " << owner_uid << "\n";
      }
    } else {
      PairingCode active_pair;
      if (TryLoadActivePairingCode(state_dir, &active_pair)) {
        std::cout << "  待配对码:   " << active_pair.Formatted() << "（可执行 `agent-pocket qr` 扫码）\n";
      } else {
        std::cout << "  主人绑定:   ○ 尚未配对\n";
      }
    }
    std::cout << "  运行日志:   " << dst.log_path << "\n";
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
    RestrictPermissions(data_dir, true);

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
    std::cout << "\n  [步骤 2/4] 本机主力工具自动体检（Antigravity / GPT Codex / DSH / Grok Build / WorkBuddy / 千问）\n";
    for (const auto& t : results) {
      const char* icon = (t.state == ToolState::kReady) ? "✓"
                         : (t.state == ToolState::kNotRunning ? "○"
                            : (t.state == ToolState::kNeedsSetup ? "⚠" : "✗"));
      const char* label = (t.state == ToolState::kReady) ? "就绪"
                          : (t.state == ToolState::kNotRunning ? "未启动"
                             : (t.state == ToolState::kNeedsSetup ? "待补齐" : "未安装"));
      if (t.state == ToolState::kReady) ++ready;
      std::cout << "    " << icon << " " << t.display_name;
      for (size_t i = t.display_name.size(); i < 14; ++i) std::cout << ' ';
      std::cout << label << "（" << t.session_count << " 个会话 · " << t.detail << "）\n";
      if (!t.fix_hint.empty()) {
        std::cout << "        └─ 下一步: " << t.fix_hint << "\n";
      }
    }

    std::cout << "\n  [步骤 3/4] 后台常驻启动命令\n";
    std::cout << "    ✓ 后台启动: agent-pocket start   （等价于 agent-pocket up -d）\n";
    std::cout << "    ✓ 状态/停止: agent-pocket status  |  agent-pocket stop\n";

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
    std::cout << "    配对码  " << pair.Formatted() << "   （10 分钟有效，错 3 次自动换新）\n\n"
              << RenderPairingQrTerminal(pair, "    ") << "\n";
    std::cout << "  ✓ 首次安装引导完成！后续后台常驻运行只需执行: agent-pocket start\n\n";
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
    if (HasFlag(argc, argv, "-d") || HasFlag(argc, argv, "--daemon")) {
      DaemonStartOptions opts;
      opts.state_dir = HomeDir() + "/.agent-pocket";
      opts.self_exe = ResolveSelfExecutablePath(argv[0]);
      opts.extra_up_args = CollectRelayOverrideArgs(argc, argv);
      opts.enable_autostart = !HasFlag(argc, argv, "--no-autostart");
      opts.force_autostart = HasFlag(argc, argv, "--autostart");
      return StartConnectorDaemon(opts);
    }
    bool run_once = HasFlag(argc, argv, "--once");

    std::string state_dir = HomeDir() + "/.agent-pocket";
    std::error_code ec;
    fs::create_directories(state_dir + "/sdk_data", ec);
    RestrictPermissions(state_dir, true);
    RotateLogFileIfNeeded(state_dir + "/connector.log");

    ::signal(SIGINT, OnSignal);
    ::signal(SIGTERM, OnSignal);

    ConnectorInstanceLock instance_lock;
    if (!run_once) {
      int holder_pid = 0;
      if (!instance_lock.Acquire(state_dir, &holder_pid)) {
        std::cout << "\n  ⚠ 检测到另一个 Agent-Pocket Connector 实例正在运行"
                  << (holder_pid > 0 ? " (PID " + std::to_string(holder_pid) + ")" : "")
                  << "，当前进程已退出以避免双活冲突。\n\n" << std::flush;
        return 0;
      }
      int cleaned = CleanupStrayConnectorProcesses();
      if (cleaned > 0) {
        std::cout << "  ✓ 已自动清理 " << cleaned << " 个历史残留的旧 Connector 进程。\n"
                  << std::flush;
      }
    }

    std::cout << "\n  Agent-Pocket Connector v" << AGENT_POCKET_VERSION
              << " (C++ · im_net_sdk " << RelayClient::SdkVersion() << ")\n";
    auto results = RunFourToolDoctor();
    int ready = PrintDoctorReport(results);

    auto dotenv = LoadDotEnv(state_dir + "/.env");
    auto get_cfg = [&](const std::string& flag, const char* env_key, const char* builtin_default) {
      std::string v = ArgValue(argc, argv, flag, GetEnvString(env_key));
      if (v.empty()) {
        auto it = dotenv.find(env_key);
        if (it != dotenv.end()) v = it->second;
      }
      if (v.empty() && builtin_default) {
        v = builtin_default;
      }
      return v;
    };

    std::string app_id = get_cfg("--app-id", "AGENT_POCKET_APP_ID", AGENT_POCKET_DEFAULT_APP_ID);
    std::string secret = get_cfg("--secret", "AGENT_POCKET_CLIENT_SECRET", AGENT_POCKET_DEFAULT_CLIENT_SECRET);
    std::string nav = get_cfg("--nav", "AGENT_POCKET_NAV_URL", AGENT_POCKET_DEFAULT_NAV_URL);

    if (app_id.empty() || secret.empty() || nav.empty()) {
      auto pair = RelayClient::GeneratePairingCode();
      std::cout << "\n  [2/2] 连接手机（已就绪 " << ready
                << " 款工具可立即使用，其余补齐后自动热生效）\n";
      std::cout << "    配对码  " << pair.Formatted()
                << "     10 分钟后失效（错 3 次或超时自动换新码）\n\n"
                << RenderPairingQrTerminal(pair, "    ") << "\n";
      std::cout << "  [提示] 尚未配置 ~/.agent-pocket/.env（AGENT_POCKET_APP_ID / CLIENT_SECRET / NAV_URL），当前仅完成本机自检。\n\n";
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
    std::string endpoint_uid;
    std::mutex inbound_mu;
    std::condition_variable inbound_cv;
    std::deque<IncomingCustomEvent> inbound_queue;
    std::deque<FriendRequestEvent> friend_req_queue;
    std::atomic<bool> inbound_stop{false};
    std::string err;
    if (!relay.Initialize(
            cfg,
            [&](const IncomingCustomEvent& ev) {
              if (!endpoint_uid.empty() && ev.sender_user_id == endpoint_uid) return;
              std::cout << "[PC recv] from=" << ev.sender_user_id
                        << " seq=" << ev.server_seq
                        << " persist=" << ev.is_persistent
                        << " data=" << ev.custom_data.substr(0, 120) << "\n" << std::flush;
              {
                std::lock_guard<std::mutex> lk(inbound_mu);
                inbound_queue.push_back(ev);
              }
              inbound_cv.notify_one();
            },
            &err,
            [&](const FriendRequestEvent& req) {
              if (req.status != 0) return;
              std::cout << "[PC friend_req] id=" << req.request_id
                        << " from=" << req.requester_id << "\n" << std::flush;
              {
                std::lock_guard<std::mutex> lk(inbound_mu);
                friend_req_queue.push_back(req);
              }
              inbound_cv.notify_one();
            })) {
      std::cerr << "\n  ✗ IM 中转层初始化失败: " << err << "\n";
      return 1;
    }

    std::cout << "\n  [2/2] 正在连接 Astro IM 中转服务（app_id=" << app_id
              << ", nav=" << nav << "）...\n";
    if (!relay.ConnectAndAuthenticate(state_dir, &endpoint_uid, &err)) {
      std::cerr << "  ✗ 连接/登录中转服务失败: " << err << "\n";
      return 1;
    }

    auto pair = RelayClient::GeneratePairingCode(endpoint_uid);
    FriendActions friend_actions{
        [&](int64_t req_id) {
          std::string ferr;
          bool ok = relay.AcceptFriendRequest(req_id, &ferr);
          if (!ok && !ferr.empty()) std::cerr << "  ⚠ accept_friend_request: " << ferr << "\n";
          return ok;
        },
        [&](int64_t req_id, const std::string& reason) {
          std::string ferr;
          return relay.RejectFriendRequest(req_id, reason, &ferr);
        },
        [&](const std::string& target_uid) { relay.RemoveContact(target_uid); },
    };
    ConnectorDispatcher dispatcher(
        state_dir,
        pair,
        [&](const OutgoingEnvelope& out) {
          std::string send_err;
          return relay.SendCustom(out.to_uid, out.json, out.need_persist, out.need_push, &send_err);
        },
        [&](bool uninstall) {
          if (uninstall) {
            ScheduleSelfUninstall(state_dir);
            std::cout << "\n  ✓ 收到主人 pair.revoke (uninstall=true) 指令：已清空绑定、移除开机自启与插件，退出后将自动卸载连接器。\n";
          } else {
            RemoveAutoStartRegistration();
            std::cout << "\n  ✓ 收到主人 pair.revoke 指令：已清空绑定、移除开机自启并停止工作。\n";
          }
          g_stop_requested.store(true);
        },
        [&]() {
          std::cout << "\n  ✓ 收到主人 connector.update 指令：更新已就绪，正在退出旧进程以重启新版本...\n"
                    << std::flush;
          g_restart_requested.store(true);
          g_stop_requested.store(true);
        },
        std::move(friend_actions),
        [&](const std::string& p, const std::string& c, const std::string& s,
            const std::string& m, bool th, const std::string& dst, int64_t to, std::string* e) {
          return relay.DownloadPrivateMedia(p, c, s, m, th, dst, to, e);
        });
    std::thread inbound_worker([&]() {
      while (true) {
        bool has_freq = false;
        FriendRequestEvent freq;
        bool has_msg = false;
        IncomingCustomEvent ev;
        {
          std::unique_lock<std::mutex> lk(inbound_mu);
          inbound_cv.wait(lk, [&]() {
            return inbound_stop.load() || !friend_req_queue.empty() || !inbound_queue.empty();
          });
          if (!friend_req_queue.empty()) {
            freq = std::move(friend_req_queue.front());
            friend_req_queue.pop_front();
            has_freq = true;
          } else if (!inbound_queue.empty()) {
            // Prioritize interactive commands (session.read, task.submit, approvals)
            // ahead of heavy background syncs (node.sync / sessions.list).
            auto pick = inbound_queue.begin();
            for (auto it = inbound_queue.begin(); it != inbound_queue.end(); ++it) {
              if (it->custom_data.find("\"node.sync\"") == std::string::npos &&
                  it->custom_data.find("\"sessions.list\"") == std::string::npos) {
                pick = it;
                break;
              }
            }
            ev = std::move(*pick);
            inbound_queue.erase(pick);
            has_msg = true;
          } else if (inbound_stop.load()) {
            break;
          }
        }
        if (has_freq) dispatcher.HandleFriendRequest(freq);
        if (has_msg) dispatcher.HandleIncoming(ev);
      }
    });

    std::cout << "  ✓ 已接入 Astro IM 中转通道！本机端点 ID: " << endpoint_uid << "\n";
    relay.PullPendingFriendRequests();
    if (dispatcher.IsPaired()) {
      std::cout << "  ✓ 已绑定主人账号: " << dispatcher.OwnerUserId() << "（自动恢复监听中）\n";
    } else {
      std::cout << "    配对码    " << pair.Formatted()
                << "     10 分钟后失效（错 3 次或超时自动换新码）\n"
                << "    扫码配对  打开语兜 App 点击「扫码连接」直接扫描下方二维码：\n\n"
                << RenderPairingQrTerminal(pair, "    ") << "\n" << std::flush;
    }

    if (run_once) {
      std::cout << "  ✓ --once 联调检查通过，正在安全断开退出。\n\n";
      inbound_stop.store(true);
      inbound_cv.notify_all();
      if (inbound_worker.joinable()) inbound_worker.join();
      relay.Shutdown();
      return 0;
    }

    ::signal(SIGINT, OnSignal);
    ::signal(SIGTERM, OnSignal);
    WriteDaemonPidFile(state_dir);
    std::cout << "  ✓ 后台中转监听运行中（含电脑端新消息监控 · 按 Ctrl+C 退出）...\n" << std::flush;
    std::thread watcher_thread([&]() {
      int ticks = 0;
      while (!g_stop_requested.load()) {
        if (ticks % 20 == 0) {
          dispatcher.PollDesktopActivity();
        }
        ++ticks;
        std::this_thread::sleep_for(std::chrono::milliseconds(200));
      }
    });
    while (!g_stop_requested.load()) {
      std::this_thread::sleep_for(std::chrono::milliseconds(200));
    }
    if (watcher_thread.joinable()) watcher_thread.join();
    inbound_stop.store(true);
    inbound_cv.notify_all();
    if (inbound_worker.joinable()) inbound_worker.join();
    relay.Shutdown();
    RemoveDaemonPidFileIfSelf(state_dir);
    // Return non-zero (EX_TEMPFAIL=75) on update restart so launchd (SuccessfulExit=false)
    // and systemd (Restart=on-failure) automatically relaunch the updated binary.
    return g_restart_requested.load() ? 75 : 0;
  }

  if (cmd == "mock-phone") {
    std::string full_code = ArgValue(argc, argv, "--code");
    std::string tool = ArgValue(argc, argv, "--tool", "dsh");
    std::string cwd = ArgValue(argc, argv, "--cwd", "/Users/dylan/workspace/promotion");
    std::string prompt = ArgValue(argc, argv, "--prompt", "模拟手机远程测试：请只回复一句话：手机远程指令已收到");
    size_t dash = full_code.find('-');
    if (dash == std::string::npos || dash == 0 || dash + 1 >= full_code.size()) {
      std::cerr << "缺少或格式错误的 --code（示例：WU2XSR4A-R4BG5N）\n";
      return 2;
    }
    std::string target_uid = full_code.substr(0, dash);
    std::string pair_code = full_code.substr(dash + 1);

    std::string base_dir = HomeDir() + "/.agent-pocket";
    std::string phone_dir = base_dir + "/mock_phone";
    std::error_code ec;
    fs::create_directories(phone_dir + "/sdk_data", ec);
    RestrictPermissions(phone_dir, true);

    auto dotenv = LoadDotEnv(base_dir + "/.env");
    std::string app_id = dotenv["AGENT_POCKET_APP_ID"];
    std::string secret = dotenv["AGENT_POCKET_CLIENT_SECRET"];
    std::string nav = dotenv["AGENT_POCKET_NAV_URL"];
    if (app_id.empty()) app_id = AGENT_POCKET_DEFAULT_APP_ID;
    if (secret.empty()) secret = AGENT_POCKET_DEFAULT_CLIENT_SECRET;
    if (nav.empty()) nav = AGENT_POCKET_DEFAULT_NAV_URL;
    if (app_id.empty() || secret.empty() || nav.empty()) {
      std::cerr << "缺少 ~/.agent-pocket/.env 配置\n";
      return 1;
    }

    std::mutex mu;
    std::vector<IncomingCustomEvent> inbox;
    auto wait_for_kind = [&](const std::string& expected_kind, int timeout_sec) -> std::string {
      auto deadline = std::chrono::steady_clock::now() + std::chrono::seconds(timeout_sec);
      while (std::chrono::steady_clock::now() < deadline) {
        {
          std::lock_guard<std::mutex> lk(mu);
          for (auto it = inbox.begin(); it != inbox.end(); ++it) {
            std::string k = ExtractJsonStringField(it->custom_data, "kind");
            if (k == expected_kind || k == "error") {
              std::string data = it->custom_data;
              inbox.erase(it);
              return data;
            }
          }
        }
        std::this_thread::sleep_for(std::chrono::milliseconds(100));
      }
      return "";
    };

    RelayConfig cfg;
    cfg.storage_dir = phone_dir + "/sdk_data";
    cfg.environment = "prod";
    cfg.app_id = app_id;
    cfg.client_secret = secret;
    cfg.nav_type = "http";
    cfg.nav_host = nav;
    cfg.nav_port = 0;

    RelayClient phone_relay;
    std::string err;
    if (!phone_relay.Initialize(
            cfg,
            [&](const IncomingCustomEvent& ev) {
              if (ev.sender_user_id == target_uid) {
                std::lock_guard<std::mutex> lk(mu);
                inbox.push_back(ev);
              }
            },
            &err)) {
      std::cerr << "✗ 模拟手机初始化失败: " << err << "\n";
      return 1;
    }

    std::string phone_uid;
    if (!phone_relay.ConnectAndAuthenticate(phone_dir, &phone_uid, &err)) {
      std::cerr << "✗ 模拟手机连接登录失败: " << err << "\n";
      return 1;
    }
    std::cout << "[Phone] ✓ 已上线 Astro IM（app_id=" << app_id << ", phone_uid=" << phone_uid
              << " → 目标电脑=" << target_uid << "）\n" << std::flush;

    std::string send_err;
    // Step 1: send friend request carrying 6-char pairing code -> wait for pair.ack
    if (!phone_relay.SendFriendRequest(target_uid, pair_code, &send_err)) {
      std::cerr << "[Phone] ✗ 好友配对请求发送失败: " << send_err << "\n";
      phone_relay.Shutdown();
      return 1;
    }
    std::string r2 = wait_for_kind("pair.ack", 15);
    if (r2.empty() || ExtractJsonStringField(r2, "kind") != "pair.ack") {
      std::cerr << "[Phone] ✗ 好友配对失败或超时: " << r2 << "\n";
      phone_relay.Shutdown();
      return 1;
    }
    std::cout << "[Phone] ✓ Step 1 好友配对通过并收到 pair.ack（电脑已锁主并返回工具状态）\n" << std::flush;

    // Step 3: session.create
    phone_relay.SendCustom(
        target_uid,
        "{\"v\":1,\"kind\":\"session.create\",\"id\":\"mp_create_" + pair_code +
            "\",\"tool\":\"" + JsonEscape(tool) + "\",\"cwd\":\"" + JsonEscape(cwd) +
            "\",\"prompt\":\"" + JsonEscape(prompt) + "\"}",
        true, false, &send_err);
    std::string r3_ack = wait_for_kind("task.ack", 20);
    std::string r3_fin = wait_for_kind("stream.final", 25);
    std::cout << "[Phone] ✓ Step 3 收到 task.ack: " << r3_ack << "\n" << std::flush;
    std::cout << "[Phone] ✓ Step 3 收到 stream.final: " << r3_fin << "\n" << std::flush;

    // Step 4: cli.exec
    phone_relay.SendCustom(
        target_uid,
        "{\"v\":1,\"kind\":\"cli.exec\",\"id\":\"mp_cli_" + pair_code +
            "\",\"cwd\":\"" + JsonEscape(cwd) + "\",\"cmd\":\"uname -m && pwd\"}",
        true, false, &send_err);
    std::string r4 = wait_for_kind("cli.event", 15);
    std::cout << "[Phone] ✓ Step 4 收到 cli.event: " << r4 << "\n" << std::flush;

    // Step 5: pair.revoke (cleanly unbind & stop test connector)
    phone_relay.SendCustom(
        target_uid,
        "{\"v\":1,\"kind\":\"pair.revoke\",\"id\":\"mp_revoke_" + pair_code + "\"}",
        true, false, &send_err);
    std::string r5 = wait_for_kind("pair.revoked", 15);
    std::cout << "[Phone] ✓ Step 5 收到 pair.revoked: " << r5 << "\n" << std::flush;

    phone_relay.Shutdown();
    std::cout << "\n✓ 线上 Astro IM (9H6WM4) 端到端全链路闭环实测 5/5 全部通过！\n";
    return 0;
  }

  if (cmd == "pull") {
    std::string peer = ArgValue(argc, argv, "--peer");
    if (peer.empty()) {
      std::cerr << "缺少参数: --peer <uid>\n";
      return 2;
    }
    std::string state_dir = HomeDir() + "/.agent-pocket";
    auto dotenv = LoadDotEnv(state_dir + "/.env");
    RelayConfig cfg;
    cfg.storage_dir = state_dir + "/sdk_data";
    cfg.environment = "prod";
    cfg.app_id = dotenv["AGENT_POCKET_APP_ID"].empty() ? std::string(AGENT_POCKET_DEFAULT_APP_ID) : dotenv["AGENT_POCKET_APP_ID"];
    cfg.client_secret = dotenv["AGENT_POCKET_CLIENT_SECRET"].empty() ? std::string(AGENT_POCKET_DEFAULT_CLIENT_SECRET) : dotenv["AGENT_POCKET_CLIENT_SECRET"];
    cfg.nav_type = "http";
    cfg.nav_host = dotenv["AGENT_POCKET_NAV_URL"].empty() ? std::string(AGENT_POCKET_DEFAULT_NAV_URL) : dotenv["AGENT_POCKET_NAV_URL"];

    RelayClient relay;
    std::string err, uid;
    int pulled = 0;
    if (!relay.Initialize(
            cfg,
            [&](const IncomingCustomEvent& ev) {
              ++pulled;
              std::cout << "[Pulled] seq=" << ev.server_seq << " from=" << ev.sender_user_id
                        << " data=" << ev.custom_data << "\n" << std::flush;
            },
            &err) ||
        !relay.ConnectAndAuthenticate(state_dir, &uid, &err)) {
      std::cerr << "✗ 连接失败: " << err << "\n";
      return 1;
    }
    std::cout << "已登录 " << uid << "，开始按游标补拉 peer=" << peer << " ...\n" << std::flush;
    relay.PullAfterSeq(peer, 0, 50);
    std::this_thread::sleep_for(std::chrono::seconds(4));
    std::cout << "补拉完成，共解码 CUSTOM 消息 " << pulled << " 条。\n";
    relay.Shutdown();
    return 0;
  }

  if (cmd == "selftest") {
    std::string tmp_dir = "/tmp/agent-pocket-selftest";
    std::error_code ec;
    fs::remove_all(tmp_dir, ec);

    std::vector<OutgoingEnvelope> sent;
    std::vector<int64_t> accepted_reqs;
    std::vector<std::string> rejected_reasons;
    std::vector<std::string> removed_friends;
    bool shutdown_called = false;
    bool uninstall_requested = false;
    auto initial_pair = RelayClient::GeneratePairingCode("104829");
    std::string orig_code = initial_pair.one_time_code;

    ConnectorDispatcher d(
        tmp_dir, initial_pair,
        [&](const OutgoingEnvelope& out) {
          sent.push_back(out);
          return true;
        },
        [&](bool uninstall) {
          shutdown_called = true;
          uninstall_requested = uninstall;
        },
        nullptr,
        FriendActions{
            [&](int64_t id) {
              accepted_reqs.push_back(id);
              return true;
            },
            [&](int64_t /*id*/, const std::string& reason) {
              rejected_reasons.push_back(reason);
              return true;
            },
            [&](const std::string& uid) { removed_friends.push_back(uid); },
        });

    auto fail = [&](const char* name) {
      std::cerr << "✗ selftest failed: " << name << "\n";
      fs::remove_all(tmp_dir, ec);
      return 1;
    };

    // 0. QR encoding & pairing artifact files lifecycle
    auto qr_mat = EncodeQrCode(BuildPairingQrUri(initial_pair));
    if (qr_mat.size != 25 || !qr_mat.At(0, 0) || qr_mat.At(1, 1) || !qr_mat.At(2, 2)) {
      return fail("QR Version-2 matrix encoding");
    }
    if (!PathExists(tmp_dir + "/pairing.json")) {
      return fail("pairing.json generated on startup");
    }

    // 0b. Attachment resolver & offline DownloadPrivateMedia safety
    if (std::string att_err; !RunAttachmentResolverSelfTest(&att_err)) return fail(att_err.c_str());

    // 1. 3 wrong friend-request pairing attempts must rotate code & reject with reason
    for (int i = 0; i < 3; ++i) {
      if (d.HandleFriendRequest({100 + i, "phone_1", "WRONG0", 0})) {
        return fail("wrong friend request unexpectedly accepted");
      }
    }
    if (d.ActivePairingCode().one_time_code == orig_code) return fail("3-strike code rotation");
    if (rejected_reasons.size() != 3 || rejected_reasons.back() != "PAIR_CODE_ROTATED") {
      return fail("friend request reject reasons");
    }
    PairingCode loaded_rotated;
    if (!TryLoadActivePairingCode(tmp_dir, &loaded_rotated) ||
        loaded_rotated.one_time_code != d.ActivePairingCode().one_time_code) {
      return fail("pairing.json updated on rotation");
    }

    // 2. Valid friend request accepts, locks owner_user_id, sends pair.ack & cleans QR files
    std::string valid_code = d.ActivePairingCode().one_time_code;
    if (!d.HandleFriendRequest({200, "phone_owner", valid_code, 0})) {
      return fail("valid friend request pairing");
    }
    if (!d.IsPaired() || d.OwnerUserId() != "phone_owner" || accepted_reqs.size() != 1) {
      return fail("owner lock & friend accept");
    }
    if (sent.empty() || ExtractJsonStringField(sent.back().json, "kind") != "pair.ack") {
      return fail("pair.ack after friend accept");
    }
    if (PathExists(tmp_dir + "/pairing.json")) {
      return fail("pairing.json removed after accept");
    }
    // Another account's friend request after pairing must be rejected with ALREADY_PAIRED
    if (d.HandleFriendRequest({201, "phone_other", valid_code, 0}) ||
        rejected_reasons.back() != "ALREADY_PAIRED") {
      return fail("already-paired friend request rejection");
    }

    // 2b. Self-echoed outgoing messages must be ignored without replying
    size_t sent_before_echo = sent.size();
    if (d.HandleIncoming({"m11b", "104829", "phone_owner",
                          "{\"v\":1,\"kind\":\"pair.meta\",\"ts\":1}", "", 0, true, ""}) ||
        sent.size() != sent_before_echo) return fail("self-echo suppression");

    // 3. Stranger command must be dropped
    if (d.HandleIncoming({"m12", "stranger", "pc_1",
                          "{\"v\":1,\"kind\":\"node.sync\",\"id\":\"s1\"}", "", 12, true, ""})) {
      return fail("stranger rejection");
    }

    // 4. Owner node.sync + duplicate id dedup
    if (!d.HandleIncoming({"m13", "phone_owner", "pc_1",
                           "{\"v\":1,\"kind\":\"node.sync\",\"id\":\"sync_1\"}", "", 13, true, ""})) {
      return fail("owner node.sync");
    }
    if (d.HandleIncoming({"m14", "phone_owner", "pc_1",
                          "{\"v\":1,\"kind\":\"node.sync\",\"id\":\"sync_1\"}", "", 14, true, ""})) {
      return fail("client_msg_id dedup");
    }

    // 5. Owner cli.exec
    if (!d.HandleIncoming({"m15", "phone_owner", "pc_1",
                           "{\"v\":1,\"kind\":\"cli.exec\",\"id\":\"cli_1\",\"cwd\":\"/tmp\",\"cmd\":\"echo pocket_ok\"}",
                           "", 15, true, ""})) return fail("cli.exec");
    if (sent.empty() || sent.back().json.find("pocket_ok") == std::string::npos) {
      return fail("cli.exec output");
    }

    // 6. Owner pair.revoke (with uninstall:true) clears owner & invokes shutdown
    if (!d.HandleIncoming({"m16", "phone_owner", "pc_1",
                           "{\"v\":1,\"kind\":\"pair.revoke\",\"id\":\"rev_1\",\"uninstall\":true}", "", 16, true, ""})) {
      return fail("pair.revoke");
    }
    if (!d.IsRevoked() || d.IsPaired() || !shutdown_called || !uninstall_requested ||
        removed_friends.size() != 1 || removed_friends.front() != "phone_owner") {
      return fail("revoke shutdown/uninstall/remove_friend");
    }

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
