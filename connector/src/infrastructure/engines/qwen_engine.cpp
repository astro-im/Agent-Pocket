#include "infrastructure/engines/qwen_engine.hpp"

#include "infrastructure/os/engine_helpers.hpp"
#include "infrastructure/storage/jsonl_mirror_store.hpp"
#include "shell_util.hpp"

#include <algorithm>
#include <chrono>
#include <cstdlib>
#include <filesystem>
#include <mutex>
#include <sstream>

namespace fs = std::filesystem;

namespace agent_pocket {

namespace {

std::string FindQwenCliBin() {
#ifdef _WIN32
  std::string local_app = GetEnvString("LOCALAPPDATA");
  std::string home = HomeDir();
  std::vector<std::string> candidates;
  if (!local_app.empty()) {
    candidates.push_back(local_app + "\\Programs\\QwenWorkCN\\resources\\bin\\qoderclicn.exe");
    candidates.push_back(local_app + "\\Programs\\QwenWork\\resources\\bin\\qoderclicn.exe");
  }
  if (!home.empty()) {
    candidates.push_back(home + "\\.local\\bin\\qoderclicn.exe");
    candidates.push_back(home + "\\.qoder-cn\\bin\\qoderclicn\\qoderclicn.exe");
  }
  for (const auto& c : candidates) {
    if (IsExecutable(c)) return c;
  }
  for (const char* name : {"qoderclicn.exe", "qoderclicn.cmd"}) {
    auto r = RunCommand(std::string("where.exe ") + name + " 2>NUL", "", 2000);
    std::string out = Trim(r.stdout_text);
    if (!out.empty()) {
      size_t nl = out.find_first_of("\r\n");
      std::string first = (nl == std::string::npos) ? out : Trim(out.substr(0, nl));
      if (!first.empty() && IsExecutable(first)) return first;
    }
  }
  return "";
#elif defined(__APPLE__)
  for (const std::string& c : {
           std::string("/Applications/QwenWorkCN.app/Contents/Resources/bin/qoderclicn"),
           HomeDir() + "/Applications/QwenWorkCN.app/Contents/Resources/bin/qoderclicn",
           std::string("/Applications/QwenWork.app/Contents/Resources/bin/qoderclicn"),
           HomeDir() + "/.local/bin/qoderclicn",
           HomeDir() + "/.qoder-cn/bin/qoderclicn/qoderclicn",
       }) {
    if (IsExecutable(c)) return c;
  }
  auto r = RunCommand("which qoderclicn 2>/dev/null", "", 2000);
  std::string p = Trim(r.stdout_text);
  return (!p.empty() && IsExecutable(p)) ? p : "";
#else
  for (const std::string& c :
       {HomeDir() + "/.local/bin/qoderclicn", HomeDir() + "/.qoder-cn/bin/qoderclicn/qoderclicn"}) {
    if (IsExecutable(c)) return c;
  }
  auto r = RunCommand("which qoderclicn 2>/dev/null", "", 2000);
  std::string p = Trim(r.stdout_text);
  return (!p.empty() && IsExecutable(p)) ? p : "";
#endif
}

bool IsDesktopInstalled() {
#ifdef _WIN32
  std::string local_app = GetEnvString("LOCALAPPDATA");
  return !local_app.empty() &&
         (PathExists(local_app + "\\Programs\\QwenWorkCN\\QwenWorkCN.exe") ||
          PathExists(local_app + "\\Programs\\QwenWork\\QwenWork.exe"));
#elif defined(__APPLE__)
  return PathExists("/Applications/QwenWorkCN.app") ||
         PathExists(HomeDir() + "/Applications/QwenWorkCN.app") ||
         PathExists("/Applications/QwenWork.app") ||
         PathExists(HomeDir() + "/Applications/QwenWork.app");
#else
  return false;
#endif
}

}  // namespace

bool QwenEngine::IsDesktopAppRunning() {
#ifdef _WIN32
  return HasWindowsProcess({"qwenworkcn.exe", "qwenwork.exe"});
#elif defined(__APPLE__)
  std::string table = CachedProcessTableSnapshot();
  if (table.empty()) return false;
  std::istringstream iss(table);
  std::string line;
  while (std::getline(iss, line)) {
    if ((line.find("QwenWorkCN.app/Contents/MacOS/QwenWorkCN") != std::string::npos ||
         line.find("QwenWork.app/Contents/MacOS/QwenWork") != std::string::npos) &&
        line.find("--type=") == std::string::npos &&
        line.find("cli.js") == std::string::npos &&
        line.find("flash-cli-acp.mjs") == std::string::npos) {
      return true;
    }
  }
  return false;
#else
  return PgrepMatch("qwenworkcn|qwenwork", true);
#endif
}

bool QwenEngine::IsCliAvailable() const { return !FindQwenCliBin().empty(); }

bool QwenEngine::IsCliLoggedIn() const {
  if (!GetEnvString("QODER_PERSONAL_ACCESS_TOKEN").empty()) return true;
  std::string cli_bin = FindQwenCliBin();
  if (cli_bin.empty()) return false;
  static std::mutex auth_mu;
  static bool cached_logged_in = false;
  static std::chrono::steady_clock::time_point last_check{};
  auto now = std::chrono::steady_clock::now();
  {
    std::lock_guard<std::mutex> lk(auth_mu);
    if (cached_logged_in &&
        std::chrono::duration_cast<std::chrono::seconds>(now - last_check).count() < 30) {
      return true;
    }
  }
  auto st = RunCommand(ShellQuote(cli_bin) + " status 2>&1", "", 4000);
  bool ok = st.exit_code == 0 && !IsAuthErrorOutput(st.stdout_text + st.stderr_text);
  {
    std::lock_guard<std::mutex> lk(auth_mu);
    cached_logged_in = ok;
    last_check = std::chrono::steady_clock::now();
  }
  return ok;
}

std::string QwenEngine::InstallHint() const {
  return "请先安装千问桌面端（QwenWorkCN），安装后内置命令行引擎会自动被识别";
}

std::string QwenEngine::LoginHint() const {
  std::string cli_bin = FindQwenCliBin();
  if (cli_bin.empty()) return InstallHint();
  return "在电脑终端执行一次: " + ShellQuote(cli_bin) + " login（在弹出的浏览器点授权即可）";
}

namespace {

bool IsQwenModelCatalogFresh(int max_age_sec) {
  std::string models_root = HomeDir() + "/.qoder-cn/.models";
  std::error_code ec;
  if (!fs::is_directory(models_root, ec)) return false;
  auto now_fs = fs::file_time_type::clock::now();
  for (const auto& dir_entry : fs::directory_iterator(models_root, ec)) {
    if (!dir_entry.is_directory(ec)) continue;
    for (const auto& f : fs::directory_iterator(dir_entry.path(), ec)) {
      if (!f.is_regular_file(ec)) continue;
      std::string fn = f.path().filename().string();
      if (fn.rfind("catalog", 0) != 0) continue;
      auto mtime = fs::last_write_time(f.path(), ec);
      if (ec) continue;
      auto age = std::chrono::duration_cast<std::chrono::seconds>(now_fs - mtime).count();
      if (age >= 0 && age < max_age_sec) return true;
    }
  }
  return false;
}

void RefreshQwenModelCatalog() {
  std::string cli_bin = FindQwenCliBin();
  if (cli_bin.empty()) return;
  RunCommand(ShellQuote(cli_bin) + " --list-models", "", 8000);
}

}  // namespace

void QwenEngine::PrepareBeforeTurn() const {
  // qoderclicn v1.1.75 headless (-p) fails with "No models are available in the current catalog"
  // whenever ~/.qoder-cn/.models/<uid>/catalog-* is missing or older than ~1200s.
  if (!IsQwenModelCatalogFresh(600)) {
    RefreshQwenModelCatalog();
  }
}

bool QwenEngine::PrepareRetryAfterTurnFailure(const std::string& /*error_text*/) const {
  RefreshQwenModelCatalog();
  return true;
}

std::string QwenEngine::BuildTurnCommand(const std::string& resume_sid,
                                         const std::string& effective_cwd,
                                         const std::string& prompt) const {
  std::string cmd = ShellQuote(FindQwenCliBin()) + " -p --permission-mode bypass_permissions";
  if (!effective_cwd.empty()) cmd += " -w " + ShellQuote(effective_cwd);
  if (!resume_sid.empty()) cmd += " -r " + ShellQuote(resume_sid);
  cmd += " -o stream-json " + ShellQuote(prompt);
  return cmd;
}

bool QwenEngine::IsAuthErrorOutput(const std::string& text) const {
  std::string lower = text;
  std::transform(lower.begin(), lower.end(), lower.begin(),
                 [](unsigned char c) { return static_cast<char>(std::tolower(c)); });
  return lower.find("not logged in") != std::string::npos ||
         lower.find("authentication_failed") != std::string::npos ||
         lower.find("authentication failed") != std::string::npos ||
         lower.find("please run /login") != std::string::npos ||
         lower.find("please login first") != std::string::npos ||
         lower.find("unauthorized") != std::string::npos;
}

ToolCheckResult QwenEngine::Check() {
  ToolCheckResult r;
  r.id = Id();
  r.display_name = DisplayName();
  r.mode = "summary_handoff";
  r.app_running = IsDesktopAppRunning();

  bool app_installed = IsDesktopInstalled();
  std::string cli_bin = FindQwenCliBin();
  std::string qw_db = HomeDir() + "/.qwenworkcn/.harness/flash-cli/qwenwork/qwenwork.db";
  if (PathExists(qw_db)) {
    static std::mutex cnt_mu;
    static int64_t cached_sig = -2;
    static int cached_cnt = 0;
    int64_t sig = FileMtimeSignature(qw_db) ^ (FileMtimeSignature(qw_db + "-wal") * 31);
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
          "python3 -c \"import os,sqlite3; p=os.path.expanduser('~/.qwenworkcn/.harness/flash-cli/qwenwork/qwenwork.db'); "
          "c=sqlite3.connect(p); print(c.execute('SELECT COUNT(*) FROM session WHERE time_archived IS NULL').fetchone()[0])\" 2>/dev/null",
          "", 2500);
      r.session_count = std::atoi(Trim(cnt.stdout_text).c_str());
      std::lock_guard<std::mutex> lk(cnt_mu);
      cached_sig = sig;
      cached_cnt = r.session_count;
    }
  }

  if (!app_installed && cli_bin.empty()) {
    r.state = ToolState::kNotInstalled;
    r.detail = "未检测到千问桌面端（QwenWorkCN）";
    r.fix_hint = InstallHint();
    return r;
  }
  if (cli_bin.empty()) {
    r.state = ToolState::kNeedsSetup;
    r.detail = "已发现千问桌面端，但未找到内置命令行引擎";
    r.fix_hint = InstallHint();
    return r;
  }
  if (IsCliLoggedIn()) {
    r.state = ToolState::kReady;
    r.detail = r.app_running
                   ? "千问桌面端与命令行引擎均在线（支持 stream-json 流式执行与桌面会话接力）"
                   : "千问命令行引擎已就绪（无头模式可随时派活；桌面端当前未启动）";
    return r;
  }
  r.state = ToolState::kNeedsSetup;
  r.detail = "已同步千问桌面会话历史（命令行引擎尚未授权登录，免配 API Key）";
  r.fix_hint = LoginHint();
  return r;
}

ActionResult QwenEngine::LaunchDesktopApp() {
  ActionResult res;
  res.tool_id = Id();
  if (IsDesktopAppRunning()) {
    res.ok = true;
    res.reply_text = "软件已在电脑端运行";
    return res;
  }
#ifdef _WIN32
  std::string local_app = GetEnvString("LOCALAPPDATA");
  for (const std::string& exe : {local_app + "\\Programs\\QwenWorkCN\\QwenWorkCN.exe",
                                 local_app + "\\Programs\\QwenWork\\QwenWork.exe"}) {
    if (!local_app.empty() && PathExists(exe)) {
      if (std::system(("start \"\" " + ShellQuote(exe)).c_str()) == 0) {
        res.ok = true;
        res.reply_text = "已在电脑端启动千问桌面端，正在等待服务就绪…";
        return res;
      }
      res.error_code = "LAUNCH_FAILED";
      res.error_message = "拉起千问桌面端失败";
      return res;
    }
  }
  res.error_code = "APP_NOT_INSTALLED";
  res.error_message = "未在电脑上找到千问桌面端";
  return res;
#elif defined(__APPLE__)
  std::string target;
  for (const std::string& name : {"QwenWorkCN", "QwenWork"}) {
    if (PathExists("/Applications/" + name + ".app") ||
        PathExists(HomeDir() + "/Applications/" + name + ".app")) {
      target = name;
      break;
    }
  }
  if (target.empty()) {
    res.error_code = "APP_NOT_INSTALLED";
    res.error_message = "未在 /Applications 中找到 QwenWorkCN.app";
    return res;
  }
  if (RunCommand("open -a " + ShellQuote(target) + " >/dev/null 2>&1", "", 5000).exit_code != 0) {
    res.error_code = "LAUNCH_FAILED";
    res.error_message = "无法打开 " + target + "（请检查本机应用权限）";
    return res;
  }
  res.ok = true;
  res.reply_text = "已在电脑端启动 " + target + "，正在等待服务就绪…";
  return res;
#else
  res.error_code = "APP_NOT_INSTALLED";
  res.error_message = "当前系统暂不支持拉起千问桌面端";
  return res;
#endif
}

ActionResult QwenEngine::TriggerLogin() {
  ActionResult res;
  res.tool_id = Id();
  std::string cli_bin = FindQwenCliBin();
  if (cli_bin.empty()) {
    res.error_code = "CLI_NOT_INSTALLED";
    res.error_message = "电脑尚未安装千问桌面端（QwenWorkCN），请先安装后再发起授权";
    res.fix_hint = InstallHint();
    return res;
  }
  if (IsCliLoggedIn()) {
    res.ok = true;
    res.reply_text = "千问命令行引擎已完成登录授权，正在刷新状态…";
    return res;
  }
#ifdef _WIN32
  if (std::system(("start \"QwenWork Login\" " + ShellQuote(cli_bin) + " login").c_str()) != 0) {
    res.error_code = "LOGIN_LAUNCH_FAILED";
    res.error_message = "无法在电脑端拉起千问授权窗口，请按提示手动执行 login";
    res.fix_hint = LoginHint();
    return res;
  }
#else
  std::string dir = HomeDir() + "/.agent-pocket";
  std::error_code ec;
  fs::create_directories(dir, ec);
  std::string cmd = "nohup " + ShellQuote(cli_bin) + " login > " +
                    ShellQuote(dir + "/qwen-login.log") + " 2>&1 < /dev/null &";
  if (std::system(cmd.c_str()) != 0) {
    res.error_code = "LOGIN_LAUNCH_FAILED";
    res.error_message = "无法在电脑端发起千问授权，请按提示手动执行 login";
    res.fix_hint = LoginHint();
    return res;
  }
#endif
  res.ok = true;
  res.reply_text = "已在电脑端发起千问登录授权，请在弹出的浏览器中确认登录，完成后手机端会自动刷新";
  return res;
}

std::vector<ProjectSummary> QwenEngine::ListProjects() {
  const char* py = R"PY(
import os, sqlite3
home = os.path.expanduser("~")
seen = {}
qw_db = os.path.join(home, ".qwenworkcn/.harness/flash-cli/qwenwork/qwenwork.db")
if os.path.isfile(qw_db):
    try:
        conn = sqlite3.connect(qw_db)
        for sql in [
            "SELECT directory, time_updated FROM session WHERE time_archived IS NULL AND directory IS NOT NULL",
            "SELECT directory, time_used FROM workspace WHERE directory IS NOT NULL",
        ]:
            try:
                for p, ts in conn.execute(sql):
                    wp = str(p or "").strip().rstrip("/")
                    t = int(ts or 0)
                    if wp and wp != "/" and os.path.isdir(wp) and t > seen.get(wp, -1):
                        seen[wp] = t
            except Exception:
                pass
        conn.close()
    except Exception:
        pass
ag_db = os.path.join(home, ".qwenworkcn/app-data/com.qwenwork.qwoffice/host/agent.db")
if os.path.isfile(ag_db):
    try:
        conn = sqlite3.connect(ag_db)
        for p, _ in conn.execute("SELECT root_path, name FROM app_projects WHERE root_path IS NOT NULL"):
            wp = str(p or "").strip().rstrip("/")
            if wp and wp != "/" and os.path.isdir(wp) and wp not in seen:
                seen[wp] = 1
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

std::vector<SessionSummary> QwenEngine::ListSessions(int limit) {
  std::string home = HomeDir();
  std::string qw_db = home + "/.qwenworkcn/.harness/flash-cli/qwenwork/qwenwork.db";
  int64_t sig = FileMtimeSignature(qw_db) ^
                (FileMtimeSignature(qw_db + "-wal") * 31) ^
                (FileMtimeSignature(home + "/.agent-pocket/qwen-sessions") * 131) ^
                (FileMtimeSignature(home + "/.agent-pocket/trash/qwen") * 257);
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
trash_dir = os.path.join(home, ".agent-pocket/trash/qwen")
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
qw_db = os.path.join(home, ".qwenworkcn/.harness/flash-cli/qwenwork/qwenwork.db")
if os.path.isfile(qw_db):
    try:
        conn = sqlite3.connect(qw_db)
        for sid, title, cwd, upd_ms in conn.execute(
            "SELECT id, COALESCE(title, ''), COALESCE(directory, ''), COALESCE(time_updated, time_created, 0) "
            "FROM session WHERE time_archived IS NULL"
        ):
            sid = str(sid or "").strip()
            if sid and sid not in deleted_ids:
                by_sid[sid] = (int(upd_ms or 0), sid, str(title or "").strip() or sid, str(cwd or "").strip(), fmt_ms(upd_ms), "qwenwork")
        conn.close()
    except Exception:
        pass

mirror_dir = os.path.join(home, ".agent-pocket/qwen-sessions")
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
                    by_sid[sid] = (upd_ms, sid, title, cwd, fmt_ms(upd_ms), "qwen_cli")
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

std::vector<SessionMessage> QwenEngine::ReadSession(const std::string& session_id,
                                                    int max_messages) {
  const char* py = R"PY(
import json, os, re, sqlite3, sys
sid = sys.argv[1]
home = os.path.expanduser("~")
safe_key = re.sub(r"[^A-Za-z0-9_-]", "_", sid) or "unknown"
out = []
qw_db = os.path.join(home, ".qwenworkcn/.harness/flash-cli/qwenwork/qwenwork.db")
if os.path.isfile(qw_db):
    try:
        conn = sqlite3.connect(qw_db)
        msgs = conn.execute(
            "SELECT id, data FROM message WHERE session_id = ? ORDER BY time_created ASC", (sid,)
        ).fetchall()
        if msgs:
            parts_by_mid = {}
            for mid, pdata in conn.execute(
                "SELECT message_id, data FROM part WHERE session_id = ? ORDER BY time_created ASC", (sid,)
            ):
                try:
                    pd = json.loads(pdata)
                    if pd.get("type") == "text" and pd.get("text"):
                        parts_by_mid.setdefault(mid, []).append(str(pd["text"]))
                except Exception:
                    pass
            for mid, mdata in msgs:
                try:
                    role = json.loads(mdata).get("role", "")
                    if role not in ("user", "assistant"): continue
                    txt = "\n".join(parts_by_mid.get(mid, [])).strip()
                    if not txt: continue
                    if out and out[-1][0] == "assistant" and role == "assistant":
                        out[-1] = ("assistant", out[-1][1] + "\n\n" + txt)
                    else:
                        out.append((role, txt))
                except Exception:
                    pass
        conn.close()
    except Exception:
        pass
mirror_fp = os.path.join(home, ".agent-pocket/qwen-sessions", safe_key + ".jsonl")
if os.path.isfile(mirror_fp):
    for line in open(mirror_fp, errors="ignore"):
        try: d = json.loads(line)
        except Exception: continue
        if d.get("role") in ("user", "assistant") and str(d.get("text") or "").strip():
            out.append((d["role"], str(d["text"]).strip()))
for role, txt in out:
    print(json.dumps({"role": role, "text": txt}, ensure_ascii=False))
)PY";
  auto r = RunCommand(std::string("python3 -c ") + ShellQuote(py) + " " + ShellQuote(session_id), "", 5000);
  return r.exit_code == 0 ? JsonlMirrorStore::ParseMessageJsonLines(r.stdout_text, max_messages)
                          : std::vector<SessionMessage>{};
}

}  // namespace agent_pocket
