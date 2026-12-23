#include "infrastructure/engines/cursor_engine.hpp"

#include "infrastructure/engines/grok_daemon_client.hpp"
#include "infrastructure/os/engine_helpers.hpp"
#include "infrastructure/storage/jsonl_mirror_store.hpp"
#include "shell_util.hpp"

#include <algorithm>
#include <cctype>
#include <chrono>
#include <cstdlib>
#include <filesystem>
#include <fstream>
#include <mutex>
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

bool IsCursorDesktopInstalled() {
#ifdef _WIN32
  std::string local_app = GetEnvString("LOCALAPPDATA");
  return !local_app.empty() &&
         (PathExists(local_app + "\\Programs\\grok-build\\Grok Build.exe") ||
          PathExists(local_app + "\\Programs\\cursor\\Cursor.exe"));
#else
  return PathExists("/Applications/Grok Build.app") ||
         PathExists("/Applications/Cursor.app") ||
         PathExists(HomeDir() + "/Applications/Grok Build.app") ||
         PathExists(HomeDir() + "/Applications/Cursor.app");
#endif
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

std::vector<std::string> FetchCursorCliModels(const std::string& agent_bin) {
  static std::mutex models_mu;
  static std::vector<std::string> cached_models;
  std::lock_guard<std::mutex> lk(models_mu);
  if (cached_models.empty()) {
    auto mr = RunCommand(ShellQuote(agent_bin) + " --list-models 2>/dev/null", "", 5000);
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

}  // namespace

bool CursorEngine::IsDesktopAppRunning() {
#ifdef _WIN32
  return HasWindowsProcess({"Grok Build.exe", "Cursor.exe"});
#elif defined(__APPLE__)
  return PgrepMatch("(Grok Build|Cursor)\\.app/Contents/MacOS/(Grok Build|Cursor)");
#else
  return PgrepMatch("grok-build|cursor", true);
#endif
}

ToolCheckResult CursorEngine::Check() {
  ToolCheckResult r;
  r.id = Id();
  r.display_name = DisplayName();
  r.mode = "summary_handoff";
  const bool app_installed = IsCursorDesktopInstalled();
  r.app_running = IsDesktopAppRunning();
  int grok_count = CountFilesMatching(HomeDir() + "/.grok/agent-host-daemon/sessions", "meta.json", 2);
  r.session_count = grok_count > 0
                        ? grok_count
                        : CountFilesMatching(HomeDir() + "/.cursor/projects", ".jsonl", 5);
  std::string agent_bin = FindCursorAgentBin();

  if (!app_installed && agent_bin.empty()) {
    r.state = ToolState::kNotInstalled;
    r.detail = "未检测到 Grok Build（原 Cursor）或 agent CLI";
    r.fix_hint = CursorInstallHint();
    return r;
  }

  GrokDaemonProbeResult daemon = ProbeGrokDaemon();
  if (daemon.status == GrokDaemonStatus::kReady) {
    r.state = ToolState::kReady;
    r.mode = "desktop_live";
    r.app_running = true;
    r.default_model = "auto";
    r.permission_modes = {"auto", "plan"};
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
  if (app_installed && !r.app_running) {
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
    r.permission_modes = {"auto", "plan"};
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
  std::string local_app = GetEnvString("LOCALAPPDATA");
  return LaunchDesktopByPlatform(
      Id(), IsDesktopAppRunning(),
      {local_app + "\\Programs\\grok-build\\Grok Build.exe",
       local_app + "\\Programs\\cursor\\Cursor.exe"},
      {"Grok Build", "Cursor"}, {"grok-build", "cursor"});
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
  const char* py = R"PY(
import json, os
home = os.path.expanduser("~")
seen = {}
sess_dir = os.path.join(home, ".grok/agent-host-daemon/sessions")
if os.path.isdir(sess_dir):
    for sid in os.listdir(sess_dir):
        mp = os.path.join(sess_dir, sid, "meta.json")
        if not os.path.isfile(mp): continue
        try:
            m = json.load(open(mp))
            if m.get("isArchived"): continue
            ts = int(m.get("updatedAtMs") or m.get("createdAtMs") or 0)
            for wp in (m.get("workspacePaths") or []):
                wp = str(wp).rstrip("/")
                if wp and os.path.isdir(wp) and ts > seen.get(wp, -1): seen[wp] = ts
        except Exception:
            pass
picker = os.path.join(home, ".grok/build-desktop/picker-cache.json")
if os.path.isfile(picker):
    try:
        for acc in (json.load(open(picker)).get("accounts") or {}).values():
            for wp, info in (((acc.get("slots") or {}).get("remotes") or {}).get("value") or {}).items():
                wp = str(wp).rstrip("/")
                ts = int((info or {}).get("atMs") or 0)
                if wp and os.path.isdir(wp) and ts > seen.get(wp, -1): seen[wp] = ts
    except Exception:
        pass
for wp, _ in sorted(seen.items(), key=lambda kv: kv[1], reverse=True)[:100]:
    name = (os.path.basename(wp) or wp).replace("\t", " ").replace("\n", " ")
    print(f"{wp}\t{name}\t{wp}")
)PY";
  auto r = RunCommand(std::string("python3 -c ") + ShellQuote(py), "", 4000);
  auto out = r.exit_code == 0 ? JsonlMirrorStore::ParseProjectTsv(Id(), r.stdout_text)
                              : std::vector<ProjectSummary>{};
  if (out.empty()) {
    std::string root = HomeDir() + "/.cursor/projects";
    if (PathExists(root)) {
      std::error_code ec;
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

std::vector<SessionSummary> CursorEngine::ListSessions(int limit) {
  std::string sock = FindGrokDaemonSocket();
  if (!sock.empty()) {
    auto live = ListGrokDaemonSessions(sock, limit);
    if (!live.empty()) return live;
  }
  const char* py = R"PY(
import datetime, json, os, re, sys
limit = int(sys.argv[1])
home = os.path.expanduser("~")
by_sid = {}
def fmt_ms(ms):
    try:
        v = float(ms)
        if v <= 0: return ""
        if v > 1e11: v /= 1000.0
        return datetime.datetime.fromtimestamp(v, tz=datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")
    except Exception:
        return ""
sess_dir = os.path.join(home, ".grok/agent-host-daemon/sessions")
if os.path.isdir(sess_dir):
    for sid in os.listdir(sess_dir):
        mp = os.path.join(sess_dir, sid, "meta.json")
        if not os.path.isfile(mp): continue
        try:
            m = json.load(open(mp))
            if m.get("isArchived"): continue
            real_sid = m.get("sessionId") or sid
            title = (m.get("title") or "").strip()
            wps = m.get("workspacePaths") or []
            cwd = str(wps[0]).rstrip("/") if wps else ""
            upd_ms = int(m.get("updatedAtMs") or m.get("createdAtMs") or 0)
            by_sid[real_sid] = (upd_ms, real_sid, title or real_sid, cwd, fmt_ms(upd_ms), "grok_build")
        except Exception:
            pass
cur_proj = os.path.join(home, ".cursor/projects")
if os.path.isdir(cur_proj):
    for slug in os.listdir(cur_proj):
        tr = os.path.join(cur_proj, slug, "agent-transcripts")
        if not os.path.isdir(tr): continue
        for sid in os.listdir(tr):
            fp = os.path.join(tr, sid, f"{sid}.jsonl")
            if not os.path.isfile(fp): continue
            try:
                upd_ms = int(os.path.getmtime(fp) * 1000)
                prev = by_sid.get(sid)
                if prev and prev[0] >= upd_ms: continue
                title = prev[2] if prev else sid
                if not prev:
                    first = open(fp, encoding="utf-8", errors="ignore").readline()
                    m_q = re.search(r"<user_query>\s*(.*?)\s*</user_query>", first, re.S)
                    if m_q and m_q.group(1).strip():
                        title = m_q.group(1).strip()[:60]
                cwd = prev[3] if (prev and prev[3]) else slug
                by_sid[sid] = (upd_ms, sid, title, cwd, fmt_ms(upd_ms), "cursor_cli")
            except Exception:
                pass
for _, sid, title, cwd, upd, st in sorted(by_sid.values(), key=lambda x: x[0], reverse=True)[:limit]:
    print(f"{sid}\t{title.replace(chr(9), ' ').replace(chr(10), ' ')}\t{cwd.replace(chr(9), ' ').replace(chr(10), ' ')}\t{upd}\t{st}")
)PY";
  auto r = RunCommand(std::string("python3 -c ") + ShellQuote(py) + " " + std::to_string(limit), "", 5000);
  return r.exit_code == 0 ? JsonlMirrorStore::ParseSessionTsv(Id(), r.stdout_text)
                          : std::vector<SessionSummary>{};
}

std::vector<SessionMessage> CursorEngine::ReadSession(const std::string& session_id, int max_messages) {
  std::vector<SessionMessage> msgs;
  std::string grok_path = FindSessionFileByPrefix(
      HomeDir() + "/.grok/agent-host-daemon/projects", session_id, ".jsonl");
  std::string cursor_path = FindSessionFileByPrefix(
      HomeDir() + "/.cursor/projects", session_id, ".jsonl");
  std::string path = grok_path;
  if (path.empty()) {
    path = cursor_path;
  } else if (!cursor_path.empty()) {
    std::error_code ec1, ec2;
    auto t1 = fs::last_write_time(grok_path, ec1);
    auto t2 = fs::last_write_time(cursor_path, ec2);
    if (!ec1 && !ec2 && t2 > t1) path = cursor_path;
  }
  std::ifstream in(path);
  std::string line;
  while (std::getline(in, line)) {
    if (line.find("\"role\":\"user\"") != std::string::npos) {
      std::string t = Trim(ExtractTagInner(ExtractJsonStringField(line, "text"), "user_query"));
      if (!t.empty()) msgs.push_back({"user", t});
    } else if (line.find("\"role\":\"assistant\"") != std::string::npos) {
      std::string t = Trim(ExtractJsonStringField(line, "text"));
      if (!t.empty()) msgs.push_back({"assistant", t});
    }
  }
  if (static_cast<int>(msgs.size()) > max_messages) {
    msgs.erase(msgs.begin(), msgs.end() - max_messages);
  }
  return msgs;
}

ActionResult CursorEngine::CreateSession(const std::string& cwd,
                                         const std::string& prompt,
                                         const std::string& /*title*/,
                                         const std::string& /*project_id*/,
                                         const ToolProgressFn& on_progress,
                                         const SessionOptions& options) {
  std::string effective_cwd = JsonlMirrorStore::ResolveWorkspaceDir(cwd);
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
    return SendGrokDaemonMessage(sock, new_sid, prompt, options.model, on_progress);
  }
  if (IsCursorDesktopInstalled() && !IsDesktopAppRunning()) {
    return MakeCursorError(
        "", "desktop_live", "TOOL_NOT_READY",
        "Grok Build 桌面端未启动，请先在电脑打开（或点「在电脑上打开」）后再发消息",
        "在电脑上打开 Grok Build，或直接点击一键启动");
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
  auto cr = RunCommand(ShellQuote(agent_bin) + " create-chat", effective_cwd, 8000, true);
  if (cr.exit_code != 0 && IsCursorAuthError(cr.stdout_text + cr.stderr_text)) {
    CheckCursorAuth(agent_bin, false);
    return MakeCursorError("", "summary_handoff", "AUTH_REQUIRED",
                           "Grok Build 尚未授权登录，请先在电脑完成授权后再发消息", CursorLoginHint());
  }
  std::string new_sid = Trim(cr.stdout_text);
  if (new_sid.empty()) {
    return MakeCursorError("", "summary_handoff", "CREATE_FAILED", Trim(cr.stderr_text));
  }
  return SendMessage(new_sid, effective_cwd, prompt, "", on_progress, options);
}

ActionResult CursorEngine::SendMessage(const std::string& session_id,
                                       const std::string& cwd,
                                       const std::string& prompt,
                                       const std::string& /*mode_override*/,
                                       const ToolProgressFn& on_progress,
                                       const SessionOptions& options) {
  std::string sock = FindGrokDaemonSocket();
  if (!sock.empty()) {
    return SendGrokDaemonMessage(sock, session_id, prompt, options.model, on_progress);
  }
  if (IsCursorDesktopInstalled() && !IsDesktopAppRunning()) {
    return MakeCursorError(
        session_id, "desktop_live", "TOOL_NOT_READY",
        "Grok Build 桌面端未启动，请先在电脑打开（或点「在电脑上打开」）后再发消息",
        "在电脑上打开 Grok Build，或直接点击一键启动");
  }

  ActionResult res;
  res.tool_id = Id();
  res.session_id = session_id;
  res.mode = "summary_handoff";
  std::string agent_bin = FindCursorAgentBin();
  if (agent_bin.empty()) {
    return MakeCursorError(session_id, "summary_handoff", "TOOL_NOT_READY",
                           "Grok Build 命令行工具尚未安装，请先安装并授权", CursorInstallHint());
  }
  if (CheckCursorAuth(agent_bin, true) == CursorAuthState::kNotLoggedIn) {
    return MakeCursorError(session_id, "summary_handoff", "AUTH_REQUIRED",
                           "Grok Build 尚未授权登录，请先在电脑完成授权后再发消息", CursorLoginHint());
  }
  std::string effective_cwd = JsonlMirrorStore::ResolveWorkspaceDir(cwd);
  std::string cmd = ShellQuote(agent_bin) + " -p --trust";
  if (options.permission_mode == "plan") {
    cmd += " --mode plan";
  } else {
    cmd += " --force";
  }
  if (!options.model.empty() && options.model != "auto") {
    cmd += " --model " + ShellQuote(options.model);
  }
  if (!session_id.empty()) cmd += " --resume " + ShellQuote(session_id);
  if (!effective_cwd.empty()) cmd += " --workspace " + ShellQuote(effective_cwd);
  cmd += " --output-format stream-json " + ShellQuote(prompt);

  constexpr int kCursorTurnTimeoutMs = 30 * 60 * 1000;
  std::string accumulated, result_text, runtime_sid = session_id;
  bool result_is_error = false, got_result = false;
  auto on_line = [&](const std::string& line) {
    if (line.empty() || line[0] != '{') return;
    std::string type = ExtractJsonStringField(line, "type");
    std::string sid = ExtractJsonStringField(line, "session_id");
    if (!sid.empty()) runtime_sid = sid;
    if (type == "assistant") {
      std::string text = ExtractJsonStringField(line, "text");
      if (Trim(text).empty()) return;
      if (!accumulated.empty()) accumulated += "\n\n";
      accumulated += text;
      if (on_progress) on_progress(runtime_sid, accumulated);
    } else if (type == "result") {
      got_result = true;
      result_text = ExtractJsonStringField(line, "result");
      result_is_error = ExtractJsonBoolField(line, "is_error", false);
    }
  };
  auto r = RunCommand(cmd, effective_cwd, kCursorTurnTimeoutMs, false, on_line);
  res.session_id = runtime_sid;
  const bool run_failed = (r.exit_code != 0) || result_is_error;
  if (run_failed) {
    const std::string err_source =
        (got_result && result_is_error ? result_text : "") + "\n" + r.stderr_text;
    if (IsCursorAuthError(err_source.empty() ? r.stdout_text : err_source)) {
      CheckCursorAuth(agent_bin, false);
      res.error_code = "AUTH_REQUIRED";
      res.error_message = "Grok Build 尚未授权登录，请先在电脑完成授权后再发消息";
      res.fix_hint = CursorLoginHint();
      return res;
    }
  }
  std::string reply = !accumulated.empty() ? accumulated : Trim(result_text);
  if (r.timed_out) {
    if (!reply.empty()) {
      res.ok = true;
      res.reply_text = reply + "\n\n（Grok Build 本轮执行超过 30 分钟，已中止，以上为已产出内容）";
      return res;
    }
    res.error_code = "TIMEOUT";
    res.error_message = "Grok Build 本轮执行超过 30 分钟仍未结束，已中止";
    res.fix_hint = "可在电脑端 Grok Build 中继续查看该会话";
    return res;
  }
  if (r.exit_code == 0 && !result_is_error) {
    res.ok = true;
    res.reply_text = reply.empty() ? "Grok Build 已执行完成（无文本回复）" : reply;
    return res;
  }
  res.error_code = "SEND_FAILED";
  std::string err = got_result && result_is_error ? Trim(result_text) : Trim(r.stderr_text);
  if (err.empty()) err = Trim(r.stdout_text);
  if (err.size() > 800) {
    size_t start = err.size() - 800;
    while (start < err.size() && (static_cast<unsigned char>(err[start]) & 0xC0) == 0x80) ++start;
    err = err.substr(start);
  }
  res.error_message =
      err.empty() ? ("Grok Build 进程异常退出（exit=" + std::to_string(r.exit_code) + "）") : err;
  return res;
}

ActionResult CursorEngine::DeleteSession(const std::string& session_id) {
  ActionResult res;
  res.tool_id = Id();
  res.session_id = session_id;
  std::string sock = FindGrokDaemonSocket();
  if (!sock.empty()) {
    std::string err;
    if (DeleteGrokDaemonSession(sock, session_id, &err)) {
      res.ok = true;
      res.mode = "desktop_live";
      res.reply_text = "已从 Grok Build 桌面端删除该会话";
      return res;
    }
  }
  std::string trash_dir = HomeDir() + "/.agent-pocket/trash/cursor";
  std::error_code ec;
  fs::create_directories(trash_dir, ec);
  std::string p = FindSessionFileByPrefix(HomeDir() + "/.cursor/projects", session_id, ".jsonl");
  if (!p.empty()) fs::rename(p, trash_dir + "/" + fs::path(p).filename().string(), ec);
  res.ok = true;
  res.mode = "soft_delete";
  res.reply_text = "已移入回收站 (~/.agent-pocket/trash/cursor)";
  return res;
}

}  // namespace agent_pocket
