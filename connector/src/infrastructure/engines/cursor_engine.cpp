#include "infrastructure/engines/cursor_engine.hpp"

#include "infrastructure/os/engine_helpers.hpp"
#include "infrastructure/storage/jsonl_mirror_store.hpp"
#include "shell_util.hpp"

#include <algorithm>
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

bool IsCursorLoggedIn(const std::string& agent_bin) {
  if (agent_bin.empty()) return false;
  auto st = RunCommand(ShellQuote(agent_bin) + " status 2>&1", "", 4000);
  return st.exit_code == 0 && !IsCursorAuthError(st.stdout_text + st.stderr_text);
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
#ifdef _WIN32
  std::string local_app = GetEnvString("LOCALAPPDATA");
  bool app_installed = !local_app.empty() &&
      (PathExists(local_app + "\\Programs\\grok-build\\Grok Build.exe") ||
       PathExists(local_app + "\\Programs\\cursor\\Cursor.exe"));
#else
  bool app_installed = PathExists("/Applications/Grok Build.app") ||
                       PathExists("/Applications/Cursor.app") ||
                       PathExists(HomeDir() + "/Applications/Grok Build.app") ||
                       PathExists(HomeDir() + "/Applications/Cursor.app");
#endif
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
  if (agent_bin.empty()) {
    r.state = ToolState::kNeedsSetup;
    r.detail = "已发现 IDE 历史 transcript（不碰 state.vscdb），尚未安装 agent CLI";
    r.fix_hint = CursorInstallHint();
    return r;
  }
  if (IsCursorLoggedIn(agent_bin)) {
    r.state = ToolState::kReady;
    r.default_model = "auto";
    r.permission_modes = {"auto", "plan"};
    r.default_permission_mode = "auto";
    r.supports_session_config = true;
    r.supports_model_switch_in_session = true;
    static std::mutex models_mu;
    static std::vector<std::string> cached_models;
    {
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
          if (!id.empty() && id.find(' ') == std::string::npos) {
            cached_models.push_back(id);
          }
        }
        if (cached_models.empty()) cached_models = {"auto"};
      }
      r.models = cached_models;
    }
    r.detail = r.app_running
                   ? "Grok Build 桌面端与 CLI 均在线（支持 stream-json 续跑与 IDE 历史摘要接力）"
                   : "Grok Build CLI 已就绪（无头模式可随时派活；桌面端当前未启动）";
    return r;
  }
  r.state = ToolState::kNeedsSetup;
  r.detail = "Grok Build 命令行尚未授权登录（直接复用你的账号，免配 API Key）";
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
  if (IsCursorLoggedIn(agent_bin)) {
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
  const char* py = R"PY(
import datetime, json, os, sys
limit = int(sys.argv[1])
home = os.path.expanduser("~")
rows = []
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
            rows.append((upd_ms, real_sid, title or real_sid, cwd, fmt_ms(upd_ms), "grok_build"))
        except Exception:
            pass
for _, sid, title, cwd, upd, st in sorted(rows, key=lambda x: x[0], reverse=True)[:limit]:
    print(f"{sid}\t{title.replace(chr(9), ' ').replace(chr(10), ' ')}\t{cwd.replace(chr(9), ' ').replace(chr(10), ' ')}\t{upd}\t{st}")
)PY";
  auto r = RunCommand(std::string("python3 -c ") + ShellQuote(py) + " " + std::to_string(limit), "", 5000);
  auto out = r.exit_code == 0 ? JsonlMirrorStore::ParseSessionTsv(Id(), r.stdout_text)
                              : std::vector<SessionSummary>{};
  if (out.empty()) {
    std::string cursor_projects = HomeDir() + "/.cursor/projects";
    if (PathExists(cursor_projects)) {
      struct Item { fs::file_time_type mtime; std::string project, sid, file_path; };
      std::vector<Item> items;
      std::error_code ec;
      for (const auto& proj : fs::directory_iterator(cursor_projects, ec)) {
        fs::path tr = proj.path() / "agent-transcripts";
        if (!fs::is_directory(tr, ec)) continue;
        for (const auto& sess : fs::directory_iterator(tr, ec)) {
          if (!sess.is_directory(ec)) continue;
          std::string sid = sess.path().filename().string();
          fs::path f = sess.path() / (sid + ".jsonl");
          if (fs::exists(f, ec)) {
            items.push_back({fs::last_write_time(f, ec), proj.path().filename().string(), sid, f.string()});
          }
        }
      }
      std::sort(items.begin(), items.end(), [](const Item& a, const Item& b) { return a.mtime > b.mtime; });
      for (int i = 0; i < std::min<int>(limit, static_cast<int>(items.size())); ++i) {
        SessionSummary s;
        s.tool_id = Id();
        s.session_id = items[i].sid;
        s.project_path = items[i].project;
        s.title = items[i].sid;
        std::ifstream in(items[i].file_path);
        std::string first_line;
        if (std::getline(in, first_line)) {
          std::string q = ExtractTagInner(ExtractJsonStringField(first_line, "text"), "user_query");
          if (!q.empty()) s.title = JsonlMirrorStore::TruncateUtf8Safe(q, 60);
        }
        s.status = "transcript_jsonl";
        out.push_back(std::move(s));
      }
    }
  }
  return out;
}

std::vector<SessionMessage> CursorEngine::ReadSession(const std::string& session_id, int max_messages) {
  std::vector<SessionMessage> msgs;
  std::string path = FindSessionFileByPrefix(
      HomeDir() + "/.grok/agent-host-daemon/projects", session_id, ".jsonl");
  if (path.empty()) {
    path = FindSessionFileByPrefix(HomeDir() + "/.cursor/projects", session_id, ".jsonl");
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
  ActionResult res;
  res.tool_id = Id();
  res.mode = "summary_handoff";
  std::string agent_bin = FindCursorAgentBin();
  if (agent_bin.empty()) {
    res.error_code = "TOOL_NOT_READY";
    res.error_message = "Grok Build 命令行工具尚未安装，请先安装并授权";
    res.fix_hint = CursorInstallHint();
    return res;
  }
  if (!IsCursorLoggedIn(agent_bin)) {
    res.error_code = "AUTH_REQUIRED";
    res.error_message = "Grok Build 尚未授权登录，请先在电脑完成授权后再发消息";
    res.fix_hint = CursorLoginHint();
    return res;
  }
  std::string effective_cwd = JsonlMirrorStore::ResolveWorkspaceDir(cwd);
  auto cr = RunCommand(ShellQuote(agent_bin) + " create-chat", effective_cwd, 8000, true);
  if (IsCursorAuthError(cr.stdout_text + cr.stderr_text)) {
    res.error_code = "AUTH_REQUIRED";
    res.error_message = "Grok Build 尚未授权登录，请先在电脑完成授权后再发消息";
    res.fix_hint = CursorLoginHint();
    return res;
  }
  res.session_id = Trim(cr.stdout_text);
  if (res.session_id.empty()) {
    res.error_code = "CREATE_FAILED";
    res.error_message = Trim(cr.stderr_text);
    return res;
  }
  return SendMessage(res.session_id, effective_cwd, prompt, "", on_progress, options);
}

ActionResult CursorEngine::SendMessage(const std::string& session_id,
                                       const std::string& cwd,
                                       const std::string& prompt,
                                       const std::string& /*mode_override*/,
                                       const ToolProgressFn& on_progress,
                                       const SessionOptions& options) {
  ActionResult res;
  res.tool_id = Id();
  res.session_id = session_id;
  res.mode = "summary_handoff";
  std::string agent_bin = FindCursorAgentBin();
  if (agent_bin.empty()) {
    res.error_code = "TOOL_NOT_READY";
    res.error_message = "Grok Build 命令行工具尚未安装，请先安装并授权";
    res.fix_hint = CursorInstallHint();
    return res;
  }
  if (!IsCursorLoggedIn(agent_bin)) {
    res.error_code = "AUTH_REQUIRED";
    res.error_message = "Grok Build 尚未授权登录，请先在电脑完成授权后再发消息";
    res.fix_hint = CursorLoginHint();
    return res;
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
  if (IsCursorAuthError(r.stdout_text + r.stderr_text)) {
    res.error_code = "AUTH_REQUIRED";
    res.error_message = "Grok Build 尚未授权登录，请先在电脑完成授权后再发消息";
    res.fix_hint = CursorLoginHint();
    return res;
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
