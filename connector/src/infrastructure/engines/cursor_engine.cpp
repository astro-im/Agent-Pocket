#include "infrastructure/engines/cursor_engine.hpp"

#include "infrastructure/engines/cursor_mirror_helpers.hpp"
#include "infrastructure/engines/grok_daemon_client.hpp"
#include "infrastructure/engines/grok_daemon_interactions.hpp"
#include "infrastructure/os/engine_helpers.hpp"
#include "infrastructure/storage/json_sqlite_helpers.hpp"
#include "infrastructure/storage/jsonl_mirror_store.hpp"
#include "shell_util.hpp"

#include <algorithm>
#include <atomic>
#include <cctype>
#include <chrono>
#include <cstdlib>
#include <filesystem>
#include <fstream>
#include <map>
#include <mutex>
#include <set>
#include <sstream>

namespace fs = std::filesystem;

namespace agent_pocket {

namespace {

std::string CursorInstallHint() {
#ifdef _WIN32
  return "PowerShell 执行: irm 'https://cursor.com/install?win32=true' | iex && agent.cmd login";
#else
  return "终端执行: curl -fsS https://cursor.com/install | bash && agent login";
#endif
}

std::string CursorLoginHint() {
#ifdef _WIN32
  return "在电脑 PowerShell / CMD 执行: agent.cmd login（注意带 .cmd 后缀，避免 Windows 将无后缀 agent 当文本打开；在弹出的浏览器点授权即可）";
#else
  return "在电脑终端执行一次: agent login（在弹出的浏览器点授权即可）";
#endif
}

bool IsCursorAuthError(const std::string& text) {
  std::string lower = text;
  std::transform(lower.begin(), lower.end(), lower.begin(),
                 [](unsigned char c) { return static_cast<char>(std::tolower(c)); });
  return lower.find("authentication required") != std::string::npos ||
         lower.find("not logged in") != std::string::npos ||
         lower.find("unauthorized") != std::string::npos ||
         lower.find("please log in") != std::string::npos ||
         lower.find("please login") != std::string::npos ||
         lower.find("run 'agent login'") != std::string::npos ||
         lower.find("run `agent login`") != std::string::npos ||
         lower.find("cursor_api_key") != std::string::npos;
}

std::string FindCursorAgentBin() {
#ifdef _WIN32
  std::string local_app = GetEnvString("LOCALAPPDATA");
  std::vector<std::string> candidates;
  if (!local_app.empty()) {
    candidates.push_back(local_app + "\\cursor-agent\\agent.cmd");
    candidates.push_back(local_app + "\\cursor-agent\\cursor-agent.cmd");
    candidates.push_back(local_app + "\\cursor-agent\\agent.exe");
    candidates.push_back(local_app + "\\cursor-agent\\cursor-agent.exe");
  }
  std::string home = HomeDir();
  if (!home.empty()) {
    candidates.push_back(home + "\\.local\\bin\\agent.cmd");
    candidates.push_back(home + "\\.local\\bin\\agent.exe");
    candidates.push_back(home + "\\.local\\bin\\cursor-agent.cmd");
    candidates.push_back(home + "\\.local\\bin\\cursor-agent.exe");
  }
  for (const auto& c : candidates) {
    if (IsExecutable(c)) return c;
  }
  for (const char* name : {"agent.cmd", "cursor-agent.cmd", "agent.exe", "cursor-agent.exe"}) {
    auto r = RunCommand(std::string("where.exe ") + name + " 2>NUL", "", 2000);
    std::string out = Trim(r.stdout_text);
    if (!out.empty()) {
      size_t nl = out.find_first_of("\r\n");
      std::string first = (nl == std::string::npos) ? out : Trim(out.substr(0, nl));
      if (!first.empty() && IsExecutable(first)) return first;
    }
  }
  return "";
#else
  for (const std::string& c :
       {HomeDir() + "/.local/bin/agent", HomeDir() + "/.local/bin/cursor-agent"}) {
    if (IsExecutable(c)) return c;
  }
  auto r = RunCommand("which agent 2>/dev/null || which cursor-agent 2>/dev/null", "", 2000);
  std::string p = Trim(r.stdout_text);
  return (!p.empty() && IsExecutable(p)) ? p : "";
#endif
}

enum class CursorAuthState { kLoggedIn, kNotLoggedIn, kUnknown };

CursorAuthState CheckCursorAuth(const std::string& agent_bin, bool allow_cache = true) {
  if (agent_bin.empty()) return CursorAuthState::kNotLoggedIn;
  static std::mutex auth_mu;
  static CursorAuthState cached_state = CursorAuthState::kUnknown;
  static std::chrono::steady_clock::time_point cached_at{};

  const auto now = std::chrono::steady_clock::now();
  if (allow_cache) {
    std::lock_guard<std::mutex> lk(auth_mu);
    if (cached_state == CursorAuthState::kLoggedIn &&
        (now - cached_at) < std::chrono::seconds(60)) {
      return cached_state;
    }
  }

  auto st = RunCommand(ShellQuote(agent_bin) + " status 2>&1", "", 8000);
  const std::string combined = st.stdout_text + "\n" + st.stderr_text;
  if (st.timed_out) {
    std::lock_guard<std::mutex> lk(auth_mu);
    return cached_state == CursorAuthState::kLoggedIn ? CursorAuthState::kLoggedIn
                                                      : CursorAuthState::kUnknown;
  }
  CursorAuthState result =
      (!IsCursorAuthError(combined) && st.exit_code == 0)
          ? CursorAuthState::kLoggedIn
          : CursorAuthState::kNotLoggedIn;
  {
    std::lock_guard<std::mutex> lk(auth_mu);
    cached_state = result;
    cached_at = now;
  }
  return result;
}

std::string GrokBuildInstallHint() {
  return "请改用 Grok Build 桌面端（不要使用旧版 Cursor），安装并登录 Grok Build 后即可与手机实时联动";
}

bool IsGrokBuildInstalled() {
#ifdef _WIN32
  std::string local_app = GetEnvString("LOCALAPPDATA");
  return (!local_app.empty() &&
          PathExists(local_app + "\\Programs\\grok-build\\Grok Build.exe")) ||
         PathExists(HomeDir() + "\\.grok\\agent-host-daemon");
#elif defined(__APPLE__)
  return PathExists("/Applications/Grok Build.app") ||
         PathExists(HomeDir() + "/Applications/Grok Build.app") ||
         PathExists(HomeDir() + "/.grok/agent-host-daemon/daemon.sock");
#else
  return PathExists(HomeDir() + "/.grok/agent-host-daemon");
#endif
}

std::string ReadAppPackageVersion(const std::string& pkg_json_path) {
  nlohmann::json pkg;
  if (!LoadJsonFile(pkg_json_path, &pkg) || !pkg.is_object()) return "";
  return Trim(JsonString(pkg, "version"));
}

std::string DetectLegacyCursorVersion() {
#ifdef _WIN32
  std::string local_app = GetEnvString("LOCALAPPDATA");
  std::string prog_files = GetEnvString("ProgramFiles");
  for (const std::string& base :
       {local_app.empty() ? std::string() : (local_app + "\\Programs\\cursor"),
        prog_files.empty() ? std::string() : (prog_files + "\\cursor")}) {
    if (base.empty() || !PathExists(base + "\\Cursor.exe")) continue;
    std::string v = ReadAppPackageVersion(base + "\\resources\\app\\package.json");
    return v.empty() ? "installed" : v;
  }
  return "";
#elif defined(__APPLE__)
  for (const std::string& app :
       {std::string("/Applications/Cursor.app"), HomeDir() + "/Applications/Cursor.app"}) {
    if (!PathExists(app)) continue;
    std::string v = ReadAppPackageVersion(app + "/Contents/Resources/app/package.json");
    return v.empty() ? "installed" : v;
  }
  return "";
#else
  return PathExists(HomeDir() + "/.cursor/projects") ? "installed" : "";
#endif
}

std::string FormatLegacyCursorMessage(const std::string& legacy_ver) {
  std::string ver_tag =
      (!legacy_ver.empty() && legacy_ver != "installed") ? ("（v" + legacy_ver + "）") : "";
  return "检测到电脑仅安装了旧版 Cursor" + ver_tag +
         "，未安装 Grok Build；旧版 Cursor 不支持与桌面端实时同步，请安装 Grok Build 替代 Cursor";
}

ActionResult MakeCursorError(const std::string& sid, const std::string& mode,
                             const std::string& code, const std::string& msg,
                             const std::string& hint = "") {
  ActionResult res;
  res.tool_id = "cursor";
  res.session_id = sid;
  res.mode = mode;
  res.error_code = code;
  res.error_message = msg;
  res.fix_hint = hint;
  return res;
}

ActionResult MakeGrokBuildRequiredError(const std::string& sid, const std::string& legacy_ver) {
  return MakeCursorError(sid, "desktop_live", "GROK_BUILD_REQUIRED",
                         FormatLegacyCursorMessage(legacy_ver), GrokBuildInstallHint());
}

std::vector<std::string> FetchCursorCliModels(const std::string& agent_bin) {
  static std::mutex models_mu;
  static std::vector<std::string> cached_models;
  std::lock_guard<std::mutex> lk(models_mu);
  if (cached_models.empty()) {
    auto mr = RunCommand(SystemProxyEnvPrefix() + ShellQuote(agent_bin) + " --list-models", "", 5000);
    std::istringstream iss(mr.stdout_text);
    std::string line;
    while (std::getline(iss, line) && cached_models.size() < 12) {
      std::string t = Trim(line);
      size_t sep = t.find(" - ");
      if (sep == std::string::npos || sep == 0) continue;
      std::string id = Trim(t.substr(0, sep));
      if (!id.empty() && id.find(' ') == std::string::npos) cached_models.push_back(id);
    }
    if (cached_models.empty()) cached_models = {"auto"};
  }
  return cached_models;
}

ActionResult MakeDesktopNotRunningError(const std::string& sid) {
  return MakeCursorError(
      sid, "desktop_live", "TOOL_NOT_READY",
      "Grok Build 桌面端未启动，请先在电脑打开（或点「在电脑上打开」）后再发消息",
      "在电脑上打开 Grok Build，或直接点击一键启动");
}

size_t CountUserMessages(const std::vector<SessionMessage>& msgs) {
  size_t n = 0;
  for (const auto& m : msgs) {
    if (m.role == "user") ++n;
  }
  return n;
}

ActionResult RunGrokDaemonTurn(IGrokInteractionAdapter& interactions,
                               const std::string& sock,
                               const std::string& session_id,
                               const std::string& effective_cwd,
                               const std::string& mirror_title,
                               const std::string& prompt,
                               const std::string& model,
                               const ToolProgressFn& on_progress) {
  auto baseline = interactions.ReadTranscriptMessages(FindLatestGrokTranscriptPath(session_id), 0);
  uint64_t turn_seq = BeginGrokTrackedTurn(session_id, prompt, CountUserMessages(baseline));
  std::atomic<bool> accepted{false};
  auto on_accepted = [&]() {
    accepted.store(true);
    JsonlMirrorStore::AppendTurn("cursor", session_id, session_id, effective_cwd, mirror_title,
                                 false, prompt, "");
  };
  ToolProgressFn wrapped = [&](const std::string& rsid, const std::string& md) {
    UpdateGrokTrackedTurnAssistant(session_id, turn_seq, md);
    if (on_progress) on_progress(rsid, md);
  };
  ActionResult res = SendGrokDaemonMessage(sock, session_id, prompt, model, wrapped, on_accepted);
  if (res.ok) {
    CompleteGrokTrackedTurn(session_id, turn_seq, res.reply_text);
    JsonlMirrorStore::AppendTurn("cursor", session_id, session_id, effective_cwd, mirror_title,
                                 false, accepted.load() ? "" : prompt, res.reply_text);
  } else if (accepted.load()) {
    CompleteGrokTrackedTurn(session_id, turn_seq, "");
  } else {
    CancelGrokTrackedTurn(session_id, turn_seq);
  }
  return res;
}

std::string BuildCursorCliCommand(const std::string& agent_bin, const std::string& session_id,
                                  const std::string& effective_cwd, const std::string& prompt,
                                  const SessionOptions& options) {
  std::string cmd = SystemProxyEnvPrefix() + ShellQuote(agent_bin) + " -p --trust";
  cmd += (options.permission_mode == "plan") ? " --mode plan" : " --force";
  if (!options.model.empty() && options.model != "auto") {
    cmd += " --model " + ShellQuote(options.model);
  }
  if (!session_id.empty()) cmd += " --resume " + ShellQuote(session_id);
  if (!effective_cwd.empty()) cmd += " --workspace " + ShellQuote(effective_cwd);
  cmd += " --output-format stream-json " + ShellQuote(prompt);
  return cmd;
}

std::vector<SessionMessage> ReadCombinedCursorTranscripts(IGrokInteractionAdapter& interactions,
                                                          const std::string& session_id,
                                                          std::string* out_latest_path) {
  if (out_latest_path) out_latest_path->clear();
  if (session_id.empty()) return {};
  std::vector<std::string> paths = FindAllGrokTranscriptPaths(session_id);
  MirrorMeta meta = JsonlMirrorStore::ReadMeta("cursor", session_id);
  if (!meta.cli_sid.empty() && meta.cli_sid != session_id) {
    for (auto& p : FindAllGrokTranscriptPaths(meta.cli_sid)) {
      if (std::find(paths.begin(), paths.end(), p) == paths.end()) {
        paths.push_back(std::move(p));
      }
    }
    std::sort(paths.begin(), paths.end(), [](const std::string& a, const std::string& b) {
      return FileMtimeMs(a) < FileMtimeMs(b);
    });
  }
  if (paths.empty()) return {};
  if (out_latest_path) *out_latest_path = paths.back();

  std::vector<SessionMessage> combined;
  for (const auto& p : paths) {
    auto msgs = interactions.ReadTranscriptMessages(p, 0);
    if (msgs.empty()) continue;
    if (combined.empty()) {
      combined = std::move(msgs);
      continue;
    }
    std::string last_user;
    for (auto it = combined.rbegin(); it != combined.rend(); ++it) {
      if (it->role == "user" && !Trim(it->text).empty()) {
        last_user = Trim(it->text);
        break;
      }
    }
    bool is_superset = false;
    if (!last_user.empty()) {
      for (const auto& m : msgs) {
        if (m.role == "user" && Trim(m.text) == last_user) {
          is_superset = true;
          break;
        }
      }
    }
    if (is_superset && msgs.size() >= combined.size()) {
      combined = std::move(msgs);
      continue;
    }
    for (auto& m : msgs) {
      if (!combined.empty() && combined.back().role == m.role &&
          Trim(combined.back().text) == Trim(m.text)) {
        continue;
      }
      combined.push_back(std::move(m));
    }
  }
  return combined;
}

ActionResult RunCursorCliTurn(IGrokInteractionAdapter& interactions,
                              const std::string& agent_bin,
                              const std::string& session_id,
                              const std::string& effective_cwd,
                              const std::string& mirror_title,
                              const std::string& prompt,
                              const ToolProgressFn& on_progress,
                              const SessionOptions& options) {
  ActionResult res;
  res.tool_id = "cursor";
  res.session_id = session_id;
  res.mode = "summary_handoff";
  MirrorMeta meta = JsonlMirrorStore::ReadMeta("cursor", session_id);
  const std::string resume_sid = !meta.cli_sid.empty() ? meta.cli_sid : session_id;
  std::string cmd = BuildCursorCliCommand(agent_bin, resume_sid, effective_cwd, prompt, options);

  uint64_t turn_seq = 0;
  if (!session_id.empty()) {
    auto base = ReadCombinedCursorTranscripts(interactions, session_id, nullptr);
    turn_seq = BeginGrokTrackedTurn(session_id, prompt, CountUserMessages(base));
  }
  constexpr int kCursorTurnTimeoutMs = 30 * 60 * 1000;
  std::string accumulated, result_text, runtime_sid = resume_sid;
  bool result_is_error = false, got_result = false;
  auto on_line = [&](const std::string& line) {
    if (line.empty() || line[0] != '{') return;
    std::string type = ExtractJsonStringField(line, "type");
    std::string sid = ExtractJsonStringField(line, "session_id");
    if (!sid.empty()) runtime_sid = sid;
    if (type == "assistant") {
      std::string text = Trim(ExtractJsonStringField(line, "text"));
      if (text.empty()) return;
      if (accumulated.find(text) == std::string::npos) {
        if (!accumulated.empty()) accumulated += "\n\n";
        accumulated += text;
      }
      const std::string report_sid = session_id.empty() ? runtime_sid : session_id;
      UpdateGrokTrackedTurnAssistant(report_sid, turn_seq, accumulated);
      if (on_progress) on_progress(report_sid, accumulated);
    } else if (type == "result") {
      got_result = true;
      result_text = ExtractJsonStringField(line, "result");
      result_is_error = ExtractJsonBoolField(line, "is_error", false);
    }
  };
  auto r = RunCommand(cmd, effective_cwd, kCursorTurnTimeoutMs, false, on_line);
  const std::string logical_sid = session_id.empty() ? runtime_sid : session_id;
  res.session_id = logical_sid;
  if ((r.exit_code != 0 || result_is_error) &&
      IsCursorAuthError(((got_result && result_is_error) ? result_text : "") + "\n" +
                        (r.stderr_text.empty() ? r.stdout_text : r.stderr_text))) {
    CancelGrokTrackedTurn(logical_sid, turn_seq);
    CheckCursorAuth(agent_bin, false);
    return MakeCursorError(logical_sid, "summary_handoff", "AUTH_REQUIRED",
                           "Grok Build 尚未授权登录，请先在电脑完成授权后再发消息", CursorLoginHint());
  }
  std::string reply = !accumulated.empty() ? accumulated : Trim(result_text);
  if (r.timed_out && !reply.empty()) {
    res.ok = true;
    res.reply_text = reply + "\n\n（Grok Build 本轮执行超过 30 分钟，已中止，以上为已产出内容）";
  } else if (r.timed_out) {
    CancelGrokTrackedTurn(logical_sid, turn_seq);
    return MakeCursorError(logical_sid, "summary_handoff", "TIMEOUT",
                           "Grok Build 本轮执行超过 30 分钟仍未结束，已中止",
                           "可在电脑端 Grok Build 中继续查看该会话");
  } else if (r.exit_code == 0 && !result_is_error) {
    res.ok = true;
    res.reply_text = reply.empty() ? "Grok Build 已执行完成（无文本回复）" : reply;
  } else {
    CancelGrokTrackedTurn(logical_sid, turn_seq);
    std::string err = got_result && result_is_error ? Trim(result_text) : Trim(r.stderr_text);
    if (err.empty()) err = Trim(r.stdout_text);
    err = JsonlMirrorStore::TruncateUtf8Safe(err, 800);
    return MakeCursorError(
        logical_sid, "summary_handoff", "SEND_FAILED",
        err.empty() ? ("Grok Build 进程异常退出（exit=" + std::to_string(r.exit_code) + "）") : err);
  }
  CompleteGrokTrackedTurn(logical_sid, turn_seq, res.reply_text);
  if (!logical_sid.empty()) {
    JsonlMirrorStore::AppendTurn("cursor", logical_sid, runtime_sid, effective_cwd, mirror_title,
                                 false, prompt, res.reply_text);
  }
  return res;
}

}  // namespace

bool CursorEngine::IsDesktopAppRunning() {
#ifdef _WIN32
  return HasWindowsProcess({"Grok Build.exe"});
#elif defined(__APPLE__)
  return PgrepMatch("Grok Build\\.app/Contents/MacOS/Grok Build");
#else
  return PgrepMatch("grok-build", true);
#endif
}

ToolCheckResult CursorEngine::Check() {
  ToolCheckResult r;
  r.id = Id();
  r.display_name = DisplayName();
  r.mode = "summary_handoff";
  const bool grok_installed = IsGrokBuildInstalled();
  const std::string legacy_cursor_ver = DetectLegacyCursorVersion();
  r.app_running = IsDesktopAppRunning();
  int grok_count = CountFilesMatching(HomeDir() + "/.grok/agent-host-daemon/sessions", "meta.json", 2);
  r.session_count = grok_count > 0
                        ? grok_count
                        : CountFilesMatching(HomeDir() + "/.cursor/projects", ".jsonl", 5);
  std::string agent_bin = FindCursorAgentBin();

  GrokDaemonProbeResult daemon = ProbeGrokDaemon();
  if (daemon.status == GrokDaemonStatus::kReady) {
    r.state = ToolState::kReady;
    r.mode = "desktop_live";
    r.app_running = true;
    r.default_model = "auto";
    r.permission_modes = {"auto", "ask", "plan"};
    r.default_permission_mode = "auto";
    r.supports_session_config = true;
    r.supports_model_switch_in_session = true;
    r.models = daemon.models.empty() ? std::vector<std::string>{"auto"} : daemon.models;
    r.detail = "Grok Build 桌面端在线（实时联动：手机与桌面窗口同步）";
    return r;
  }
  if (daemon.status == GrokDaemonStatus::kUnauthenticated) {
    r.state = ToolState::kNeedsSetup;
    r.detail = "Grok Build 桌面端尚未登录授权，请先在电脑 Grok Build 完成登录";
    r.fix_hint = "在电脑 Grok Build 窗口登录账号后即可自动就绪";
    return r;
  }
  if (!grok_installed) {
    if (!legacy_cursor_ver.empty() || !agent_bin.empty()) {
      r.state = ToolState::kNeedsSetup;
      r.app_running = false;
      r.detail = FormatLegacyCursorMessage(legacy_cursor_ver);
      r.fix_hint = GrokBuildInstallHint();
      return r;
    }
    r.state = ToolState::kNotInstalled;
    r.detail = "未检测到 Grok Build 桌面端";
    r.fix_hint = GrokBuildInstallHint();
    return r;
  }
  if (!r.app_running) {
    if (!agent_bin.empty() && CheckCursorAuth(agent_bin, true) == CursorAuthState::kNotLoggedIn) {
      r.state = ToolState::kNeedsSetup;
      r.detail = "Grok Build 尚未授权登录（请先完成登录再启动桌面端）";
      r.fix_hint = CursorLoginHint();
      return r;
    }
    r.state = ToolState::kNotRunning;
    r.detail = "Grok Build 桌面端未启动（打开桌面端后即可与手机实时联动）";
    r.fix_hint = "在电脑上打开 Grok Build，或直接点击一键启动";
    return r;
  }
  if (agent_bin.empty()) {
    r.state = ToolState::kNeedsSetup;
    r.detail = "Grok Build 桌面端守护进程尚未就绪，且未安装 agent CLI";
    r.fix_hint = CursorInstallHint();
    return r;
  }
  CursorAuthState auth = CheckCursorAuth(agent_bin, true);
  if (auth == CursorAuthState::kNotLoggedIn) {
    r.state = ToolState::kNeedsSetup;
    r.detail = "Grok Build 命令行尚未授权登录（直接复用你的账号，免配 API Key）";
    r.fix_hint = CursorLoginHint();
    return r;
  }
  if (auth == CursorAuthState::kLoggedIn) {
    r.state = ToolState::kReady;
    r.default_model = "auto";
    r.permission_modes = {"auto", "ask", "plan"};
    r.default_permission_mode = "auto";
    r.supports_session_config = true;
    r.supports_model_switch_in_session = true;
    r.models = FetchCursorCliModels(agent_bin);
    r.detail = r.app_running
                   ? "Grok Build 桌面端与 CLI 均在线（支持 stream-json 续跑与 IDE 历史摘要接力）"
                   : "Grok Build CLI 已就绪（无头模式可随时派活）";
    return r;
  }
  r.state = ToolState::kNeedsSetup;
  r.detail = "Grok Build 登录态检测超时或未完成授权，请检查网络或重新授权";
  r.fix_hint = CursorLoginHint();
  return r;
}

ActionResult CursorEngine::LaunchDesktopApp() {
  if (!IsGrokBuildInstalled()) {
    return MakeGrokBuildRequiredError("", DetectLegacyCursorVersion());
  }
  std::string local_app = GetEnvString("LOCALAPPDATA");
  return LaunchDesktopByPlatform(
      Id(), IsDesktopAppRunning(),
      {local_app + "\\Programs\\grok-build\\Grok Build.exe"},
      {"Grok Build"}, {"grok-build"});
}

ActionResult CursorEngine::TriggerLogin() {
  ActionResult res;
  res.tool_id = Id();
  std::string agent_bin = FindCursorAgentBin();
  if (agent_bin.empty()) {
    res.error_code = "CLI_NOT_INSTALLED";
    res.error_message =
        "电脑尚未安装 agent CLI，请先安装后再授权（可点「复制给 AI 执行」让电脑里的 AI 自动安装）";
    res.fix_hint = CursorInstallHint();
    return res;
  }
  if (CheckCursorAuth(agent_bin, false) == CursorAuthState::kLoggedIn) {
    res.ok = true;
    res.reply_text = "Grok Build 已完成登录授权，正在刷新状态…";
    return res;
  }
#ifdef _WIN32
  if (std::system(("start \"Grok Build Login\" " + ShellQuote(agent_bin) + " login").c_str()) != 0) {
    res.error_code = "LOGIN_LAUNCH_FAILED";
    res.error_message = "无法在电脑端拉起授权窗口，请改用「复制给 AI 执行」或手动运行 agent.cmd login";
    res.fix_hint = CursorLoginHint();
    return res;
  }
#else
  std::string log_dir = HomeDir() + "/.agent-pocket";
  std::error_code ec;
  fs::create_directories(log_dir, ec);
  std::string cmd = "nohup " + ShellQuote(agent_bin) + " login > " +
                    ShellQuote(log_dir + "/cursor-login.log") + " 2>&1 < /dev/null &";
  if (std::system(cmd.c_str()) != 0) {
    res.error_code = "LOGIN_LAUNCH_FAILED";
    res.error_message = "无法在电脑端发起授权，请改用「复制给 AI 执行」或手动运行 agent login";
    res.fix_hint = CursorLoginHint();
    return res;
  }
#endif
  res.ok = true;
  res.reply_text = "已在电脑端发起登录授权，请在弹出的浏览器中点击「授权」，完成后手机端会自动刷新";
  return res;
}

std::vector<ProjectSummary> CursorEngine::ListProjects() {
  const std::string home = HomeDir();
  std::map<std::string, int64_t> seen;
  auto record_wp = [&](const std::string& raw_wp, int64_t ts) {
    std::string wp = StripTrailingSlash(raw_wp);
    if (wp.empty()) return;
    std::error_code ec;
    if (!fs::is_directory(fs::path(wp), ec)) return;
    auto it = seen.find(wp);
    if (it == seen.end() || ts > it->second) seen[wp] = ts;
  };

  std::error_code ec;
  fs::path sess_dir = fs::path(home) / ".grok" / "agent-host-daemon" / "sessions";
  if (fs::is_directory(sess_dir, ec)) {
    for (const auto& entry : fs::directory_iterator(sess_dir, ec)) {
      nlohmann::json m;
      if (!LoadJsonFile((entry.path() / "meta.json").string(), &m) || !m.is_object()) continue;
      if (JsonBool(m, "isArchived")) continue;
      int64_t ts = JsonInt64(m, "updatedAtMs", JsonInt64(m, "createdAtMs", 0));
      if (m.contains("workspacePaths") && m["workspacePaths"].is_array()) {
        for (const auto& item : m["workspacePaths"]) {
          if (item.is_string()) record_wp(item.get<std::string>(), ts);
        }
      }
    }
  }

  nlohmann::json picker;
  if (LoadJsonFile((fs::path(home) / ".grok" / "build-desktop" / "picker-cache.json").string(),
                   &picker) &&
      picker.is_object() && picker.contains("accounts") && picker["accounts"].is_object()) {
    for (const auto& [_, acc] : picker["accounts"].items()) {
      if (!acc.is_object() || !acc.contains("slots") || !acc["slots"].is_object()) continue;
      const auto& slots = acc["slots"];
      if (!slots.contains("remotes") || !slots["remotes"].is_object()) continue;
      const auto& remotes = slots["remotes"];
      if (!remotes.contains("value") || !remotes["value"].is_object()) continue;
      for (const auto& [wp, info] : remotes["value"].items()) {
        int64_t ts = info.is_object() ? JsonInt64(info, "atMs", 0) : 0;
        record_wp(wp, ts);
      }
    }
  }

  for (const auto& [wp, ts] : JsonlMirrorStore::ListMirroredWorkspaces(Id())) {
    record_wp(wp, ts);
  }

  std::vector<std::pair<std::string, int64_t>> sorted(seen.begin(), seen.end());
  std::sort(sorted.begin(), sorted.end(),
            [](const auto& a, const auto& b) { return a.second > b.second; });
  std::vector<ProjectSummary> out;
  for (size_t i = 0; i < sorted.size() && i < 100; ++i) {
    ProjectSummary ps;
    ps.tool_id = Id();
    ps.id = sorted[i].first;
    ps.name = SanitizeInlineText(BasenameOfPath(sorted[i].first));
    ps.path = sorted[i].first;
    out.push_back(std::move(ps));
  }
  if (out.empty()) {
    std::string root = HomeDir() + "/.cursor/projects";
    if (PathExists(root)) {
      int added = 0;
      for (const auto& entry : fs::directory_iterator(root, ec)) {
        if (!entry.is_directory(ec)) continue;
        std::string slug = entry.path().filename().string();
        if (slug.rfind("Users-", 0) != 0) continue;
        if (!fs::is_directory(entry.path() / "agent-transcripts", ec)) continue;
        ProjectSummary ps;
        ps.tool_id = Id();
        ps.id = slug;
        ps.name = slug.size() > 28 ? slug.substr(slug.size() - 28) : slug;
        ps.path = "/" + slug;
        std::replace(ps.path.begin(), ps.path.end(), '-', '/');
        out.push_back(std::move(ps));
        if (++added >= 10) break;
      }
    }
  }
  return out;
}

std::vector<SessionSummary> CursorEngine::ListSessionsForProject(const std::string& project_path,
                                                                 int limit) {
  std::string target = JsonlMirrorStore::NormalizeWorkspacePath(project_path);
  if (target.empty() || limit <= 0) return {};

  std::set<std::string> deleted_ids;
  std::map<std::string, CursorMirrorEntry> mirrors;
  LoadCursorMirrorState(&deleted_ids, &mirrors);
  std::map<std::string, CursorSessionRow> by_sid;

  std::string sock = FindGrokDaemonSocket();
  if (!sock.empty()) {
    for (auto& s : ListGrokDaemonSessions(sock, 200)) {
      if (deleted_ids.count(s.session_id) > 0) continue;
      std::string norm_path = JsonlMirrorStore::NormalizeWorkspacePath(s.project_path);
      auto mit = mirrors.find(s.session_id);
      if (norm_path.empty() && mit != mirrors.end()) norm_path = mit->second.cwd;
      if (norm_path != target) continue;
      s.project_path = target;
      std::string sid = s.session_id;
      std::string iso = s.updated_at;
      by_sid[sid] = CursorSessionRow{0, std::move(iso), std::move(s)};
    }
  }

  std::error_code ec;
  fs::path sess_dir = fs::path(HomeDir()) / ".grok" / "agent-host-daemon" / "sessions";
  if (fs::is_directory(sess_dir, ec)) {
    for (const auto& entry : fs::directory_iterator(sess_dir, ec)) {
      nlohmann::json m;
      if (!LoadJsonFile((entry.path() / "meta.json").string(), &m) || !m.is_object()) continue;
      if (JsonBool(m, "isArchived")) continue;
      std::string dir_sid = entry.path().filename().string();
      std::string real_sid = JsonString(m, "sessionId", dir_sid);
      if (real_sid.empty()) real_sid = dir_sid;
      if (deleted_ids.count(real_sid) > 0) continue;
      std::string cwd;
      if (m.contains("workspacePaths") && m["workspacePaths"].is_array() &&
          !m["workspacePaths"].empty() && m["workspacePaths"][0].is_string()) {
        cwd = JsonlMirrorStore::NormalizeWorkspacePath(m["workspacePaths"][0].get<std::string>());
      }
      if (cwd != target) continue;
      int64_t upd_ms = JsonInt64(m, "updatedAtMs", JsonInt64(m, "createdAtMs", 0));
      auto it = by_sid.find(real_sid);
      if (it != by_sid.end()) {
        it->second.upd_ms = upd_ms;
        continue;
      }
      std::string title = SanitizeInlineText(JsonString(m, "title"));
      SessionSummary ss;
      ss.tool_id = Id();
      ss.session_id = real_sid;
      ss.title = title.empty() ? real_sid : title;
      ss.project_path = target;
      ss.updated_at = FormatEpochIsoUtc(static_cast<double>(upd_ms));
      ss.status = "grok_desktop";
      by_sid[real_sid] = CursorSessionRow{upd_ms, ss.updated_at, std::move(ss)};
    }
  }

  OverlayCursorMirrors(Id(), mirrors, target, &by_sid);

  std::vector<CursorSessionRow> rows;
  rows.reserve(by_sid.size());
  for (auto& [_, row] : by_sid) rows.push_back(std::move(row));
  std::sort(rows.begin(), rows.end(), [](const CursorSessionRow& a, const CursorSessionRow& b) {
    if (a.upd_ms != b.upd_ms && a.upd_ms > 0 && b.upd_ms > 0) return a.upd_ms > b.upd_ms;
    return a.sort_iso > b.sort_iso;
  });
  std::vector<SessionSummary> out;
  for (size_t i = 0; i < rows.size() && static_cast<int>(i) < limit; ++i) {
    out.push_back(std::move(rows[i].summary));
  }
  return out;
}

std::vector<SessionSummary> CursorEngine::ListSessions(int limit) {
  std::set<std::string> deleted_ids;
  std::map<std::string, CursorMirrorEntry> mirrors;
  LoadCursorMirrorState(&deleted_ids, &mirrors);

  std::string sock = FindGrokDaemonSocket();
  if (!sock.empty()) {
    auto live = ListGrokDaemonSessions(sock, limit);
    if (!live.empty()) {
      std::set<std::string> seen;
      std::vector<SessionSummary> out;
      for (auto& s : live) {
        if (deleted_ids.count(s.session_id) > 0) continue;
        auto mit = mirrors.find(s.session_id);
        if (mit != mirrors.end()) {
          if (s.project_path.empty() && !mit->second.cwd.empty()) s.project_path = mit->second.cwd;
          if ((s.title.empty() || s.title == s.session_id) && !mit->second.title.empty()) {
            s.title = mit->second.title;
          }
        }
        seen.insert(s.session_id);
        out.push_back(std::move(s));
      }
      for (const auto& [sid, m] : mirrors) {
        if (seen.count(sid) > 0 || static_cast<int>(out.size()) >= limit) continue;
        SessionSummary ss;
        ss.tool_id = Id();
        ss.session_id = sid;
        ss.title = m.title.empty() ? sid : m.title;
        ss.project_path = SanitizeInlineText(m.cwd);
        ss.updated_at = FormatEpochIsoUtc(static_cast<double>(m.upd_ms));
        ss.status = "cursor_cli";
        out.push_back(std::move(ss));
      }
      return out;
    }
  }

  const std::string home = HomeDir();
  std::map<std::string, CursorSessionRow> by_sid;
  std::error_code ec;

  fs::path sess_dir = fs::path(home) / ".grok" / "agent-host-daemon" / "sessions";
  if (fs::is_directory(sess_dir, ec)) {
    for (const auto& entry : fs::directory_iterator(sess_dir, ec)) {
      std::string dir_sid = entry.path().filename().string();
      nlohmann::json m;
      if (!LoadJsonFile((entry.path() / "meta.json").string(), &m) || !m.is_object()) continue;
      if (JsonBool(m, "isArchived")) continue;
      std::string real_sid = JsonString(m, "sessionId", dir_sid);
      if (real_sid.empty()) real_sid = dir_sid;
      if (deleted_ids.count(real_sid) > 0) continue;
      std::string title = SanitizeInlineText(JsonString(m, "title"));
      std::string cwd;
      if (m.contains("workspacePaths") && m["workspacePaths"].is_array() &&
          !m["workspacePaths"].empty() && m["workspacePaths"][0].is_string()) {
        cwd = StripTrailingSlash(m["workspacePaths"][0].get<std::string>());
      }
      int64_t upd_ms = JsonInt64(m, "updatedAtMs", JsonInt64(m, "createdAtMs", 0));
      SessionSummary ss;
      ss.tool_id = Id();
      ss.session_id = real_sid;
      ss.title = title.empty() ? real_sid : title;
      ss.project_path = SanitizeInlineText(cwd);
      ss.updated_at = FormatEpochIsoUtc(static_cast<double>(upd_ms));
      ss.status = "grok_desktop";
      by_sid[real_sid] = CursorSessionRow{upd_ms, ss.updated_at, std::move(ss)};
    }
  }

  ScanCursorCliTranscripts(Id(), home, deleted_ids, &by_sid);
  OverlayCursorMirrors(Id(), mirrors, "", &by_sid);

  std::vector<CursorSessionRow> rows;
  rows.reserve(by_sid.size());
  for (auto& [_, row] : by_sid) rows.push_back(std::move(row));
  std::sort(rows.begin(), rows.end(),
            [](const CursorSessionRow& a, const CursorSessionRow& b) { return a.upd_ms > b.upd_ms; });
  std::vector<SessionSummary> out;
  for (size_t i = 0; i < rows.size() && static_cast<int>(i) < limit; ++i) {
    out.push_back(std::move(rows[i].summary));
  }
  return out;
}

std::vector<SessionMessage> CursorEngine::ReadSession(const std::string& session_id, int max_messages) {
  std::string latest_path;
  auto native_msgs = ReadCombinedCursorTranscripts(interactions_, session_id, &latest_path);
  return MergeGrokSessionMessages(session_id, latest_path, std::move(native_msgs), max_messages);
}

ActionResult CursorEngine::CreateSession(const std::string& cwd,
                                         const std::string& prompt,
                                         const std::string& title,
                                         const std::string& /*project_id*/,
                                         const ToolProgressFn& on_progress,
                                         const SessionOptions& options) {
  std::string effective_cwd;
  std::string dir_err;
  if (!JsonlMirrorStore::EnsureWorkspaceDir(cwd, &effective_cwd, &dir_err)) {
    return MakeCursorError("", "desktop_live", "WORKDIR_CREATE_FAILED", dir_err,
                           "请检查目录路径与读写权限后重试");
  }
  std::string sock = FindGrokDaemonSocket();
  if (!sock.empty()) {
    std::string new_sid, err;
    bool is_auth = false;
    if (!CreateGrokDaemonSession(sock, effective_cwd, &new_sid, &err, &is_auth)) {
      return MakeCursorError(
          "", "desktop_live", is_auth ? "AUTH_REQUIRED" : "CREATE_FAILED",
          is_auth ? "Grok Build 桌面端尚未登录授权，请先在电脑 Grok Build 完成登录"
                  : (err.empty() ? "Grok Build 桌面端创建会话失败" : err));
    }
    std::string mirror_title =
        !title.empty() ? title : JsonlMirrorStore::TruncateUtf8Safe(prompt, 48);
    return RunGrokDaemonTurn(interactions_, sock, new_sid, effective_cwd, mirror_title, prompt,
                             options.model, on_progress);
  }
  if (!IsGrokBuildInstalled()) {
    return MakeGrokBuildRequiredError("", DetectLegacyCursorVersion());
  }
  if (!IsDesktopAppRunning()) {
    return MakeDesktopNotRunningError("");
  }

  std::string agent_bin = FindCursorAgentBin();
  if (agent_bin.empty()) {
    return MakeCursorError("", "summary_handoff", "TOOL_NOT_READY",
                           "Grok Build 命令行工具尚未安装，请先安装并授权", CursorInstallHint());
  }
  if (CheckCursorAuth(agent_bin, true) == CursorAuthState::kNotLoggedIn) {
    return MakeCursorError("", "summary_handoff", "AUTH_REQUIRED",
                           "Grok Build 尚未授权登录，请先在电脑完成授权后再发消息", CursorLoginHint());
  }
  auto cr = RunCommand(SystemProxyEnvPrefix() + ShellQuote(agent_bin) + " create-chat", effective_cwd, 8000, true);
  if (cr.exit_code != 0 && IsCursorAuthError(cr.stdout_text + cr.stderr_text)) {
    CheckCursorAuth(agent_bin, false);
    return MakeCursorError("", "summary_handoff", "AUTH_REQUIRED",
                           "Grok Build 尚未授权登录，请先在电脑完成授权后再发消息", CursorLoginHint());
  }
  std::string new_sid = Trim(cr.stdout_text);
  if (new_sid.empty()) {
    return MakeCursorError("", "summary_handoff", "CREATE_FAILED", Trim(cr.stderr_text));
  }
  std::string mirror_title =
      !title.empty() ? title : JsonlMirrorStore::TruncateUtf8Safe(prompt, 48);
  return RunCursorCliTurn(interactions_, agent_bin, new_sid, effective_cwd, mirror_title, prompt,
                          on_progress, options);
}

ActionResult CursorEngine::SendMessage(const std::string& session_id,
                                       const std::string& cwd,
                                       const std::string& prompt,
                                       const std::string& /*mode_override*/,
                                       const ToolProgressFn& on_progress,
                                       const SessionOptions& options) {
  std::string effective_cwd = JsonlMirrorStore::ResolveWorkspaceDir(cwd);
  std::string sock = FindGrokDaemonSocket();
  if (!sock.empty()) {
    return RunGrokDaemonTurn(interactions_, sock, session_id, effective_cwd, "", prompt,
                             options.model, on_progress);
  }
  if (!IsGrokBuildInstalled()) {
    return MakeGrokBuildRequiredError(session_id, DetectLegacyCursorVersion());
  }
  if (!IsDesktopAppRunning()) {
    return MakeDesktopNotRunningError(session_id);
  }
  std::string agent_bin = FindCursorAgentBin();
  if (agent_bin.empty()) {
    return MakeCursorError(session_id, "summary_handoff", "TOOL_NOT_READY",
                           "Grok Build 命令行工具尚未安装，请先安装并授权", CursorInstallHint());
  }
  if (CheckCursorAuth(agent_bin, true) == CursorAuthState::kNotLoggedIn) {
    return MakeCursorError(session_id, "summary_handoff", "AUTH_REQUIRED",
                           "Grok Build 尚未授权登录，请先在电脑完成授权后再发消息", CursorLoginHint());
  }
  return RunCursorCliTurn(interactions_, agent_bin, session_id, effective_cwd, "", prompt,
                          on_progress, options);
}

ActionResult CursorEngine::DeleteSession(const std::string& session_id) {
  ClearGrokTrackedSession(session_id);
  ActionResult res;
  res.tool_id = Id();
  res.session_id = session_id;
  std::error_code ec;
  std::string mirror_p = JsonlMirrorStore::MirrorDir(Id()) + "/" +
                         JsonlMirrorStore::SanitizeKey(session_id) + ".jsonl";
  std::string sock = FindGrokDaemonSocket();
  if (!sock.empty()) {
    std::string err;
    if (DeleteGrokDaemonSession(sock, session_id, &err)) {
      fs::remove(mirror_p, ec);
      res.ok = true;
      res.mode = "desktop_live";
      res.reply_text = "已从 Grok Build 桌面端删除该会话";
      return res;
    }
  }
  std::string trash_dir = JsonlMirrorStore::TrashDir(Id());
  fs::create_directories(trash_dir, ec);
  if (PathExists(mirror_p)) {
    fs::rename(mirror_p, trash_dir + "/" + fs::path(mirror_p).filename().string(), ec);
  }
  std::string p = FindLatestGrokTranscriptPath(session_id);
  if (!p.empty()) fs::rename(p, trash_dir + "/" + fs::path(p).filename().string(), ec);
  res.ok = true;
  res.mode = "soft_delete";
  res.reply_text = "已移入回收站 (~/.agent-pocket/trash/cursor)";
  return res;
}

bool CursorEngine::IsSessionRunning(const std::string& session_id) {
  if (HasActiveGrokTrackedTurn(session_id)) return true;
  return interactions_.IsSessionRunning(FindGrokDaemonSocket(), session_id);
}

PendingInteraction CursorEngine::DetectPendingApproval(const std::string& session_id) {
  return interactions_.DetectPendingApproval(FindGrokDaemonSocket(), session_id);
}

ActionResult CursorEngine::SubmitApprovalDecision(const std::string& session_id,
                                                  const std::string& approval_id,
                                                  const std::string& decision,
                                                  const std::string& reason) {
  return interactions_.SubmitApprovalDecision(FindGrokDaemonSocket(), session_id, approval_id,
                                              decision, reason);
}

}  // namespace agent_pocket
