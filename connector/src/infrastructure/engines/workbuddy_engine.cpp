#include "infrastructure/engines/workbuddy_engine.hpp"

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

struct WorkBuddyCliRunner {
  bool found = false;
  bool is_bundled_electron = false;
  std::string electron_bin;
  std::string script_path;
  std::string standalone_bin;
};

WorkBuddyCliRunner FindRunner() {
  WorkBuddyCliRunner out;
#ifdef _WIN32
  std::string home = HomeDir();
  std::string local_app = GetEnvString("LOCALAPPDATA");
  for (const std::string& c : {home + "\\.local\\bin\\codebuddy.cmd",
                               home + "\\.local\\bin\\codebuddy.exe"}) {
    if (!home.empty() && IsExecutable(c)) {
      out.found = true;
      out.standalone_bin = c;
      return out;
    }
  }
  for (const char* name : {"codebuddy.cmd", "codebuddy.exe", "cbc.cmd"}) {
    auto r = RunCommand(std::string("where.exe ") + name + " 2>NUL", "", 2000);
    std::string line = Trim(r.stdout_text);
    if (!line.empty()) {
      size_t nl = line.find_first_of("\r\n");
      std::string first = (nl == std::string::npos) ? line : Trim(line.substr(0, nl));
      if (!first.empty() && IsExecutable(first)) {
        out.found = true;
        out.standalone_bin = first;
        return out;
      }
    }
  }
  if (!local_app.empty()) {
    for (const std::string& root : {local_app + "\\Programs\\WorkBuddy",
                                    local_app + "\\Programs\\workbuddy"}) {
      std::string exe = root + "\\WorkBuddy.exe";
      std::string mjs = root + "\\resources\\app.asar.unpacked\\cli\\dist\\codebuddy-lite-wb.mjs";
      if (PathExists(exe) && PathExists(mjs)) {
        out.found = true;
        out.is_bundled_electron = true;
        out.electron_bin = exe;
        out.script_path = mjs;
        return out;
      }
    }
  }
#elif defined(__APPLE__)
  for (const std::string& app :
       {std::string("/Applications/WorkBuddy.app"), HomeDir() + "/Applications/WorkBuddy.app"}) {
    std::string mjs = app + "/Contents/Resources/app.asar.unpacked/cli/dist/codebuddy-lite-wb.mjs";
    std::string elec = app + "/Contents/MacOS/Electron";
    if (!IsExecutable(elec)) elec = app + "/Contents/MacOS/WorkBuddy";
    if (IsExecutable(elec) && PathExists(mjs)) {
      out.found = true;
      out.is_bundled_electron = true;
      out.electron_bin = elec;
      out.script_path = mjs;
      return out;
    }
  }
  for (const std::string& c : {HomeDir() + "/.local/bin/codebuddy", HomeDir() + "/.local/bin/cbc"}) {
    if (IsExecutable(c)) {
      out.found = true;
      out.standalone_bin = c;
      return out;
    }
  }
  auto r = RunCommand("which codebuddy 2>/dev/null || which cbc 2>/dev/null", "", 2000);
  std::string p = Trim(r.stdout_text);
  if (!p.empty() && IsExecutable(p)) {
    out.found = true;
    out.standalone_bin = p;
  }
#else
  for (const std::string& c : {HomeDir() + "/.local/bin/codebuddy", HomeDir() + "/.local/bin/cbc"}) {
    if (IsExecutable(c)) {
      out.found = true;
      out.standalone_bin = c;
      return out;
    }
  }
  auto r = RunCommand("which codebuddy 2>/dev/null || which cbc 2>/dev/null", "", 2000);
  std::string p = Trim(r.stdout_text);
  if (!p.empty() && IsExecutable(p)) {
    out.found = true;
    out.standalone_bin = p;
  }
#endif
  return out;
}

std::string BuildCliCommand(const WorkBuddyCliRunner& runner, const std::string& args) {
  std::string wb_cfg = HomeDir() + "/.workbuddy";
#ifdef _WIN32
  std::string inner = "set \"CODEBUDDY_CONFIG_DIR=" + wb_cfg + "\" && set \"WORKBUDDY_CONFIG_DIR=" +
                      wb_cfg + "\" && ";
  inner += runner.is_bundled_electron
               ? ("set \"ELECTRON_RUN_AS_NODE=1\" && " + ShellQuote(runner.electron_bin) + " " +
                  ShellQuote(runner.script_path))
               : ShellQuote(runner.standalone_bin);
  if (!args.empty()) inner += " " + args;
  return inner;
#else
  std::string cmd = "CODEBUDDY_CONFIG_DIR=" + ShellQuote(wb_cfg) +
                    " WORKBUDDY_CONFIG_DIR=" + ShellQuote(wb_cfg);
  cmd += runner.is_bundled_electron
             ? (" ELECTRON_RUN_AS_NODE=1 " + ShellQuote(runner.electron_bin) + " " +
                ShellQuote(runner.script_path))
             : (" " + ShellQuote(runner.standalone_bin));
  if (!args.empty()) cmd += " " + args;
  return cmd;
#endif
}

bool IsDesktopInstalled() {
#ifdef _WIN32
  std::string local_app = GetEnvString("LOCALAPPDATA");
  return !local_app.empty() &&
         (PathExists(local_app + "\\Programs\\WorkBuddy\\WorkBuddy.exe") ||
          PathExists(local_app + "\\Programs\\workbuddy\\WorkBuddy.exe"));
#elif defined(__APPLE__)
  return PathExists("/Applications/WorkBuddy.app") ||
         PathExists(HomeDir() + "/Applications/WorkBuddy.app");
#else
  return false;
#endif
}

}  // namespace

bool WorkBuddyEngine::IsDesktopAppRunning() {
#ifdef _WIN32
  return HasWindowsProcess({"workbuddy.exe"});
#elif defined(__APPLE__)
  std::string table = CachedProcessTableSnapshot();
  if (table.empty()) return false;
  std::istringstream iss(table);
  std::string line;
  while (std::getline(iss, line)) {
    if (line.find("WorkBuddy.app/Contents/MacOS/") != std::string::npos &&
        line.find("--type=") == std::string::npos &&
        line.find("codebuddy-lite-wb.mjs") == std::string::npos) {
      return true;
    }
  }
  return false;
#else
  return PgrepMatch("workbuddy", true);
#endif
}

bool WorkBuddyEngine::IsCliAvailable() const { return FindRunner().found; }

bool WorkBuddyEngine::IsCliLoggedIn() const {
  if (!GetEnvString("CODEBUDDY_API_KEY").empty() ||
      !GetEnvString("CODEBUDDY_AUTH_TOKEN").empty()) {
    return true;
  }
  for (const std::string& cfg :
       {HomeDir() + "/.workbuddy/settings.json", HomeDir() + "/.codebuddy/settings.json"}) {
    if (!PathExists(cfg)) continue;
    std::ifstream in(cfg);
    std::stringstream ss;
    ss << in.rdbuf();
    std::string body = ss.str();
    if (!ExtractJsonStringField(body, "CODEBUDDY_API_KEY").empty() ||
        !ExtractJsonStringField(body, "CODEBUDDY_AUTH_TOKEN").empty()) {
      return true;
    }
  }
#ifdef _WIN32
  std::string auth_dir = GetEnvString("LOCALAPPDATA") + "\\CodeBuddyExtension\\Data\\Public\\auth";
#elif defined(__APPLE__)
  std::string auth_dir =
      HomeDir() + "/Library/Application Support/CodeBuddyExtension/Data/Public/auth";
#else
  std::string auth_dir = HomeDir() + "/.local/share/CodeBuddyExtension/Data/Public/auth";
#endif
  if (!PathExists(auth_dir)) return false;
  std::error_code ec;
  for (const auto& entry : fs::directory_iterator(auth_dir, ec)) {
    if (!entry.is_regular_file(ec)) continue;
    std::string fn = entry.path().filename().string();
    if (fn.size() < 5 || fn.substr(fn.size() - 5) != ".info") continue;
    std::ifstream in(entry.path());
    std::stringstream ss;
    ss << in.rdbuf();
    std::string content = ss.str();
    if (content.find("\"accessToken\"") != std::string::npos &&
        content.find("\"$wbEncrypted\"") == std::string::npos) {
      return true;
    }
  }
  return false;
}

std::string WorkBuddyEngine::InstallHint() const {
  return "请先安装腾讯 WorkBuddy 桌面端（https://www.workbuddy.cn），或执行 npm i -g @tencent-ai/codebuddy-code";
}

std::string WorkBuddyEngine::LoginHint() const {
  auto runner = FindRunner();
  if (!runner.found) return InstallHint();
#ifdef _WIN32
  if (runner.is_bundled_electron) {
    return "PowerShell 执行: $env:ELECTRON_RUN_AS_NODE='1'; $env:CODEBUDDY_CONFIG_DIR=\"$HOME\\.workbuddy\"; & \"" +
           runner.electron_bin + "\" \"" + runner.script_path + "\"（进入后输入 /login 完成浏览器授权）";
  }
  return "在电脑终端执行: codebuddy（进入后输入 /login 完成浏览器授权）";
#else
  if (runner.is_bundled_electron) {
    return "在电脑终端执行: ELECTRON_RUN_AS_NODE=1 CODEBUDDY_CONFIG_DIR=\"$HOME/.workbuddy\" " +
           ShellQuote(runner.electron_bin) + " " + ShellQuote(runner.script_path) +
           "（进入后输入 /login 完成浏览器授权）";
  }
  return "在电脑终端执行: CODEBUDDY_CONFIG_DIR=\"$HOME/.workbuddy\" " +
         ShellQuote(runner.standalone_bin) + "（进入后输入 /login 完成浏览器授权）";
#endif
}

std::string WorkBuddyEngine::BuildTurnCommand(const std::string& resume_sid,
                                              const std::string& /*effective_cwd*/,
                                              const std::string& prompt,
                                              const SessionOptions& options) const {
  std::string perm = (options.permission_mode == "plan") ? "plan" : "bypassPermissions";
  std::string args = "-p --permission-mode " + perm + " --output-format stream-json";
  if (!options.model.empty() && options.model != "auto") {
    args += " --model " + ShellQuote(options.model);
  }
  if (!resume_sid.empty()) args += " --resume " + ShellQuote(resume_sid);
  args += " " + ShellQuote(prompt);
  return BuildCliCommand(FindRunner(), args);
}

bool WorkBuddyEngine::IsAuthErrorOutput(const std::string& text) const {
  std::string lower = text;
  std::transform(lower.begin(), lower.end(), lower.begin(),
                 [](unsigned char c) { return static_cast<char>(std::tolower(c)); });
  return lower.find("authentication required") != std::string::npos ||
         lower.find("authentication failed") != std::string::npos ||
         lower.find("please use /login") != std::string::npos ||
         lower.find("not logged in") != std::string::npos ||
         lower.find("unauthorized") != std::string::npos;
}

ToolCheckResult WorkBuddyEngine::Check() {
  ToolCheckResult r;
  r.id = Id();
  r.display_name = DisplayName();
  r.mode = "summary_handoff";
  r.app_running = IsDesktopAppRunning();
  r.models = {"auto",    "glm-5v-turbo", "glm-5.1",      "glm-5.0-turbo",      "glm-5.0",
              "glm-4.7", "kimi-k2.5",    "minimax-m2.7", "deepseek-v3-2-volc"};
  r.default_model = "auto";
  r.permission_modes = {"auto", "plan"};
  r.default_permission_mode = "auto";
  r.supports_session_config = true;
  r.supports_model_switch_in_session = true;

  bool app_installed = IsDesktopInstalled();
  auto runner = FindRunner();
  std::string wb_dir = HomeDir() + "/.workbuddy";
  std::string wb_db = wb_dir + "/workbuddy.db";
  if (PathExists(wb_db)) {
    static std::mutex cnt_mu;
    static int64_t cached_sig = -2;
    static int cached_cnt = 0;
    int64_t sig = FileMtimeSignature(wb_db) ^ (FileMtimeSignature(wb_db + "-wal") * 31);
    bool hit = false;
    {
      std::lock_guard<std::mutex> lk(cnt_mu);
      if (sig == cached_sig) {
        r.session_count = cached_cnt;
        hit = true;
      }
    }
    if (!hit) {
      auto cnt = RunCommand(
          "python3 -c \"import os,sqlite3; p=os.path.expanduser('~/.workbuddy/workbuddy.db'); "
          "c=sqlite3.connect(p); print(c.execute('SELECT COUNT(*) FROM sessions WHERE deleted_at IS NULL OR deleted_at<=0').fetchone()[0])\" 2>/dev/null",
          "", 2500);
      r.session_count = std::atoi(Trim(cnt.stdout_text).c_str());
      std::lock_guard<std::mutex> lk(cnt_mu);
      cached_sig = sig;
      cached_cnt = r.session_count;
    }
  }

  if (!app_installed && !runner.found) {
    r.state = ToolState::kNotInstalled;
    r.detail = "未检测到腾讯 WorkBuddy 桌面端或 CLI";
    r.fix_hint = InstallHint();
    return r;
  }
  if (!runner.found) {
    r.state = ToolState::kNeedsSetup;
    r.detail = "已发现 WorkBuddy，但未找到内置 CLI 执行引擎";
    r.fix_hint = InstallHint();
    return r;
  }
  if (IsCliLoggedIn()) {
    r.state = ToolState::kReady;
    r.detail = r.app_running
                   ? "WorkBuddy 桌面端与 CLI 均在线（支持 stream-json 实时流式续跑与桌面会话接力）"
                   : "WorkBuddy CLI 已就绪（无头模式可随时派活；桌面端当前未启动）";
    return r;
  }
  r.state = ToolState::kNeedsSetup;
  r.detail = "已同步 WorkBuddy 桌面会话历史（命令行无头派活需完成一次 /login 授权）";
  r.fix_hint = LoginHint();
  return r;
}

ActionResult WorkBuddyEngine::LaunchDesktopApp() {
  ActionResult res;
  res.tool_id = Id();
  if (IsDesktopAppRunning()) {
    res.ok = true;
    res.reply_text = "软件已在电脑端运行";
    return res;
  }
#ifdef _WIN32
  std::string local_app = GetEnvString("LOCALAPPDATA");
  for (const std::string& exe : {local_app + "\\Programs\\WorkBuddy\\WorkBuddy.exe",
                                 local_app + "\\Programs\\workbuddy\\WorkBuddy.exe"}) {
    if (!local_app.empty() && PathExists(exe)) {
      if (std::system(("start \"\" " + ShellQuote(exe)).c_str()) == 0) {
        res.ok = true;
        res.reply_text = "已在电脑端启动 WorkBuddy，正在等待服务就绪…";
        return res;
      }
      res.error_code = "LAUNCH_FAILED";
      res.error_message = "拉起 WorkBuddy 失败";
      return res;
    }
  }
  res.error_code = "APP_NOT_INSTALLED";
  res.error_message = "未在电脑上找到 WorkBuddy 桌面端";
  return res;
#elif defined(__APPLE__)
  if (!IsDesktopInstalled()) {
    res.error_code = "APP_NOT_INSTALLED";
    res.error_message = "未在 /Applications 中找到 WorkBuddy.app";
    return res;
  }
  if (RunCommand("open -a 'WorkBuddy' >/dev/null 2>&1", "", 5000).exit_code != 0) {
    res.error_code = "LAUNCH_FAILED";
    res.error_message = "无法打开 WorkBuddy（请检查本机应用权限）";
    return res;
  }
  res.ok = true;
  res.reply_text = "已在电脑端启动 WorkBuddy，正在等待服务就绪…";
  return res;
#else
  res.error_code = "APP_NOT_INSTALLED";
  res.error_message = "当前系统暂不支持拉起 WorkBuddy 桌面端";
  return res;
#endif
}

ActionResult WorkBuddyEngine::TriggerLogin() {
  ActionResult res;
  res.tool_id = Id();
  auto runner = FindRunner();
  if (!runner.found) {
    res.error_code = "CLI_NOT_INSTALLED";
    res.error_message = "电脑尚未安装 WorkBuddy 桌面端或 CLI";
    res.fix_hint = InstallHint();
    return res;
  }
  if (IsCliLoggedIn()) {
    res.ok = true;
    res.reply_text = "WorkBuddy 已完成登录授权，正在刷新状态…";
    return res;
  }
#ifdef _WIN32
  int rc = std::system(("start \"WorkBuddy Login\" cmd /k \"" + BuildCliCommand(runner, "") + "\"").c_str());
  if (rc != 0) {
    res.error_code = "LOGIN_LAUNCH_FAILED";
    res.error_message = "无法在电脑端拉起 WorkBuddy 登录终端，请手动执行授权命令";
    res.fix_hint = LoginHint();
    return res;
  }
#elif defined(__APPLE__)
  std::string dir = HomeDir() + "/.agent-pocket";
  std::error_code ec;
  fs::create_directories(dir, ec);
  std::string script = dir + "/workbuddy-login.command";
  {
    std::ofstream out(script);
    out << "#!/usr/bin/env bash\n"
        << "echo '=== WorkBuddy 命令行授权引导 ==='\n"
        << "echo '进入交互界面后，请输入 /login 并按回车完成浏览器授权（授权成功后可输入 /exit 退出）'\n"
        << "echo ''\n"
        << "exec " << BuildCliCommand(runner, "") << "\n";
  }
  RunCommand("chmod +x " + ShellQuote(script), "", 2000);
  if (RunCommand("open " + ShellQuote(script), "", 4000).exit_code != 0) {
    res.error_code = "LOGIN_LAUNCH_FAILED";
    res.error_message = "无法在电脑端打开终端授权窗口，请复制命令手动执行";
    res.fix_hint = LoginHint();
    return res;
  }
#else
  res.error_code = "LOGIN_LAUNCH_FAILED";
  res.error_message = "请在电脑终端运行 WorkBuddy CLI 后输入 /login 完成授权";
  res.fix_hint = LoginHint();
  return res;
#endif
  res.ok = true;
  res.reply_text = "已在电脑端打开 WorkBuddy 授权终端，请在终端输入 /login 完成浏览器授权，完成后手机端会自动刷新";
  return res;
}

std::vector<ProjectSummary> WorkBuddyEngine::ListProjects() {
  const char* py = R"PY(
import os, sqlite3
db_path = os.path.expanduser("~/.workbuddy/workbuddy.db")
seen = {}
if os.path.isfile(db_path):
    try:
        conn = sqlite3.connect(db_path)
        for sql in [
            "SELECT path, last_opened_at FROM workspaces",
            "SELECT primary_folder_path, updated_at FROM spaces WHERE deleted_at <= 0 AND primary_folder_path IS NOT NULL",
            "SELECT cwd, updated_at FROM sessions WHERE (deleted_at IS NULL OR deleted_at <= 0)",
        ]:
            try:
                for p, ts in conn.execute(sql):
                    wp = str(p or "").strip().rstrip("/")
                    t = int(ts or 0)
                    if wp and os.path.isdir(wp) and t > seen.get(wp, -1):
                        seen[wp] = t
            except Exception:
                pass
        conn.close()
    except Exception:
        pass
for wp, _ in sorted(seen.items(), key=lambda kv: kv[1], reverse=True)[:100]:
    name = (os.path.basename(wp) or wp).replace("\t", " ").replace("\n", " ")
    print(f"{wp}\t{name}\t{wp}")
)PY";
  auto r = RunCommand(std::string("python3 -c ") + ShellQuote(py), "", 3500);
  return r.exit_code == 0 ? JsonlMirrorStore::ParseProjectTsv(Id(), r.stdout_text)
                          : std::vector<ProjectSummary>{};
}

std::vector<SessionSummary> WorkBuddyEngine::ListSessions(int limit) {
  std::string home = HomeDir();
  std::string wb_db = home + "/.workbuddy/workbuddy.db";
  int64_t sig = FileMtimeSignature(wb_db) ^
                (FileMtimeSignature(wb_db + "-wal") * 31) ^
                (FileMtimeSignature(home + "/.agent-pocket/workbuddy-sessions") * 131) ^
                (FileMtimeSignature(home + "/.agent-pocket/trash/workbuddy") * 257);
  static std::mutex cache_mu;
  static int64_t cached_sig = -2;
  static int cached_limit = -1;
  static std::vector<SessionSummary> cached_sessions;
  {
    std::lock_guard<std::mutex> lk(cache_mu);
    if (sig == cached_sig && limit <= cached_limit) {
      if (static_cast<int>(cached_sessions.size()) <= limit) return cached_sessions;
      return std::vector<SessionSummary>(cached_sessions.begin(), cached_sessions.begin() + limit);
    }
  }

  const char* py = R"PY(
import datetime, json, os, sqlite3, sys
limit = int(sys.argv[1])
home = os.path.expanduser("~")
trash_dir = os.path.join(home, ".agent-pocket/trash/workbuddy")
deleted_ids = {fn[:-8] if fn.endswith(".deleted") else fn[:-6]
               for fn in (os.listdir(trash_dir) if os.path.isdir(trash_dir) else [])
               if fn.endswith((".deleted", ".jsonl"))}

def fmt_ms(ms):
    try:
        v = float(ms)
        if v <= 0: return ""
        if v > 1e11: v /= 1000.0
        return datetime.datetime.fromtimestamp(v, tz=datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")
    except Exception:
        return ""

by_sid = {}
db_path = os.path.join(home, ".workbuddy/workbuddy.db")
if os.path.isfile(db_path):
    try:
        conn = sqlite3.connect(db_path)
        for sid, title, cwd, upd_ms, status in conn.execute(
            "SELECT id, COALESCE(NULLIF(custom_title,''), title, ''), cwd, COALESCE(updated_at, created_at, 0), COALESCE(status, 'completed') "
            "FROM sessions WHERE (deleted_at IS NULL OR deleted_at <= 0)"
        ):
            sid = str(sid or "").strip()
            if sid and sid not in deleted_ids:
                by_sid[sid] = (int(upd_ms or 0), sid, str(title or "").strip() or sid, str(cwd or "").strip(), fmt_ms(upd_ms), str(status or "workbuddy"))
        conn.close()
    except Exception:
        pass

mirror_dir = os.path.join(home, ".agent-pocket/workbuddy-sessions")
if os.path.isdir(mirror_dir):
    for fn in os.listdir(mirror_dir):
        if not fn.endswith(".jsonl"): continue
        fp = os.path.join(mirror_dir, fn)
        try:
            meta = None
            for line in open(fp, errors="ignore"):
                d = json.loads(line)
                if d.get("type") == "meta": meta = d
            if meta:
                sid = str(meta.get("session_id") or fn[:-6]).strip()
                if not sid or sid in deleted_ids: continue
                upd_ms = int(meta.get("updated_at_ms") or (os.path.getmtime(fp) * 1000))
                prev = by_sid.get(sid)
                title = str(meta.get("title") or (prev[2] if prev else "") or sid).strip()
                cwd = str(meta.get("cwd") or (prev[3] if prev else "")).strip()
                if not prev or upd_ms >= prev[0]:
                    by_sid[sid] = (upd_ms, sid, title, cwd, fmt_ms(upd_ms), "workbuddy")
        except Exception:
            pass

for _, sid, title, cwd, upd, st in sorted(by_sid.values(), key=lambda x: x[0], reverse=True)[:limit]:
    print(f"{sid}\t{title.replace(chr(9), ' ').replace(chr(10), ' ')}\t{cwd.replace(chr(9), ' ').replace(chr(10), ' ')}\t{upd}\t{st}")
)PY";
  auto r = RunCommand(std::string("python3 -c ") + ShellQuote(py) + " " + std::to_string(limit), "", 5000);
  auto out = r.exit_code == 0 ? JsonlMirrorStore::ParseSessionTsv(Id(), r.stdout_text)
                              : std::vector<SessionSummary>{};
  if (r.exit_code == 0) {
    std::lock_guard<std::mutex> lk(cache_mu);
    cached_sig = sig;
    cached_limit = limit;
    cached_sessions = out;
  }
  return out;
}

std::vector<SessionMessage> WorkBuddyEngine::ReadSession(const std::string& session_id,
                                                         int max_messages) {
  const char* py = R"PY(
import json, os, re, sys
sid = sys.argv[1]
home = os.path.expanduser("~")
safe_key = re.sub(r"[^A-Za-z0-9_-]", "_", sid) or "unknown"
out = []
found_native = False
for root_base in [os.path.join(home, ".workbuddy/projects"), os.path.join(home, ".codebuddy/projects")]:
    if not os.path.isdir(root_base): continue
    for root, _, files in os.walk(root_base):
        if (sid + ".jsonl") in files:
            found_native = True
            for line in open(os.path.join(root, sid + ".jsonl"), errors="ignore"):
                try: d = json.loads(line)
                except Exception: continue
                if d.get("type") != "message": continue
                role = d.get("role", "")
                if role not in ("user", "assistant"): continue
                txt = "".join(c.get("text", "") for c in (d.get("content") or []) if isinstance(c, dict))
                if role == "user":
                    txt = re.sub(r"<system-reminder\b[^>]*>.*?</system-reminder>", "", txt, flags=re.S).strip()
                    m = re.search(r"<user_query>(.*?)</user_query>", txt, flags=re.S)
                    if m: txt = m.group(1).strip()
                if txt.strip(): out.append((role, txt.strip()))
            break
    if found_native: break

mirror_fp = os.path.join(home, ".agent-pocket/workbuddy-sessions", safe_key + ".jsonl")
if os.path.isfile(mirror_fp):
    is_handoff, mirror_msgs = False, []
    for line in open(mirror_fp, errors="ignore"):
        try: d = json.loads(line)
        except Exception: continue
        if d.get("type") == "meta" and d.get("handoff"): is_handoff = True
        elif d.get("role") in ("user", "assistant") and str(d.get("text") or "").strip():
            mirror_msgs.append((d["role"], str(d["text"]).strip()))
    if not found_native or is_handoff:
        out.extend(mirror_msgs)

for role, txt in out:
    print(json.dumps({"role": role, "text": txt}, ensure_ascii=False))
)PY";
  auto r = RunCommand(std::string("python3 -c ") + ShellQuote(py) + " " + ShellQuote(session_id), "", 5000);
  return r.exit_code == 0 ? JsonlMirrorStore::ParseMessageJsonLines(r.stdout_text, max_messages)
                          : std::vector<SessionMessage>{};
}

}  // namespace agent_pocket
