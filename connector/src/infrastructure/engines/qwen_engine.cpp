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
#else
  std::vector<std::string> candidates = {
#ifdef __APPLE__
      "/Applications/QwenWorkCN.app/Contents/Resources/bin/qoderclicn",
      HomeDir() + "/Applications/QwenWorkCN.app/Contents/Resources/bin/qoderclicn",
      "/Applications/QwenWork.app/Contents/Resources/bin/qoderclicn",
#endif
      HomeDir() + "/.local/bin/qoderclicn",
      HomeDir() + "/.qoder-cn/bin/qoderclicn/qoderclicn",
  };
  for (const auto& c : candidates) {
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

std::string FindQwenAgentsDb() {
#ifdef _WIN32
  std::string base = GetEnvString("APPDATA");
  for (const char* app : {"QwenWorkCN", "QwenWork"}) {
    if (!base.empty()) {
      std::string p = base + "\\" + app + "\\data\\agents.db";
      if (PathExists(p)) return p;
    }
  }
#elif defined(__APPLE__)
  std::string home = HomeDir();
  for (const char* app : {"QwenWorkCN", "QwenWork"}) {
    std::string p = home + "/Library/Application Support/" + app + "/data/agents.db";
    if (PathExists(p)) return p;
  }
#else
  std::string home = HomeDir();
  for (const char* app : {"QwenWorkCN", "QwenWork"}) {
    std::string p = home + "/.config/" + app + "/data/agents.db";
    if (PathExists(p)) return p;
  }
#endif
  return "";
}

bool IsUuid36(const std::string& s) {
  if (s.size() != 36) return false;
  for (size_t i = 0; i < 36; ++i) {
    if (i == 8 || i == 13 || i == 18 || i == 23) {
      if (s[i] != '-') return false;
    } else {
      char c = s[i];
      bool hex = (c >= '0' && c <= '9') || (c >= 'a' && c <= 'f') || (c >= 'A' && c <= 'F');
      if (!hex) return false;
    }
  }
  return true;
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
                                         const std::string& prompt,
                                         const SessionOptions& options) const {
  std::string perm = (options.permission_mode == "plan") ? "dont_ask" : "bypass_permissions";
  std::string cmd = ShellQuote(FindQwenCliBin()) + " -p --permission-mode " + perm;
  if (!options.model.empty() && options.model != "Auto") {
    cmd += " -m " + ShellQuote(options.model);
  }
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

bool QwenEngine::RequiresFirstTurnHandoff(const std::string& session_id) const {
  return !session_id.empty() && !IsUuid36(session_id);
}

ToolCheckResult QwenEngine::Check() {
  ToolCheckResult r;
  r.id = Id();
  r.display_name = DisplayName();
  r.mode = "summary_handoff";
  r.app_running = IsDesktopAppRunning();
  r.default_model = "Auto";
  r.permission_modes = {"auto", "plan"};
  r.default_permission_mode = "auto";
  r.supports_session_config = true;
  r.supports_model_switch_in_session = true;

  bool app_installed = IsDesktopInstalled();
  std::string cli_bin = FindQwenCliBin();
  if (!cli_bin.empty()) {
    static std::mutex qmodels_mu;
    static std::vector<std::string> cached_qmodels;
    std::lock_guard<std::mutex> lk(qmodels_mu);
    if (cached_qmodels.empty()) {
      auto mr = RunCommand(ShellQuote(cli_bin) + " --list-models 2>/dev/null", "", 5000);
      std::istringstream iss(mr.stdout_text);
      std::string line;
      while (std::getline(iss, line) && cached_qmodels.size() < 16) {
        std::string t = Trim(line);
        if (t.empty() || t == "MODEL" || t.find(' ') != std::string::npos) continue;
        cached_qmodels.push_back(t);
      }
      if (cached_qmodels.empty()) {
        cached_qmodels = {"Auto", "Fast", "Qwen4-Max", "Qwen3.8-Max", "Qwen3.8-Flash",
                          "DeepSeek-V4-Pro", "GLM-5.4"};
      }
    }
    r.models = cached_qmodels;
  }
  std::string agents_db = FindQwenAgentsDb();
  std::string qw_db = HomeDir() + "/.qwenworkcn/.harness/flash-cli/qwenwork/qwenwork.db";
  std::string count_db = !agents_db.empty() ? agents_db : qw_db;
  if (PathExists(count_db)) {
    static std::mutex cnt_mu;
    static int64_t cached_sig = -2;
    static int cached_cnt = 0;
    int64_t sig = FileMtimeSignature(count_db) ^ (FileMtimeSignature(count_db + "-wal") * 31);
    bool hit = false;
    {
      std::lock_guard<std::mutex> lk(cnt_mu);
      if (sig == cached_sig) {
        r.session_count = cached_cnt;
        hit = true;
      }
    }
    if (!hit) {
      std::string sql = !agents_db.empty()
                            ? "SELECT COUNT(*) FROM chats WHERE archived_at IS NULL AND deleted_at IS NULL"
                            : "SELECT COUNT(*) FROM session WHERE time_archived IS NULL AND (parent_id IS NULL OR parent_id = '')";
      auto cnt = RunCommand(
          "python3 -c \"import sqlite3,sys; c=sqlite3.connect(sys.argv[1]); "
          "print(c.execute(sys.argv[2]).fetchone()[0])\" " +
              ShellQuote(count_db) + " " + ShellQuote(sql) + " 2>/dev/null",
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
  std::string local_app = GetEnvString("LOCALAPPDATA");
  return LaunchDesktopByPlatform(
      Id(), IsDesktopAppRunning(),
      {local_app + "\\Programs\\QwenWorkCN\\QwenWorkCN.exe",
       local_app + "\\Programs\\QwenWork\\QwenWork.exe"},
      {"QwenWorkCN", "QwenWork"}, {"qwenworkcn", "qwenwork"});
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
  std::string agents_db = FindQwenAgentsDb();
  const char* py = R"PY(
import os, sqlite3, sys
home = os.path.expanduser("~")
agents_db = sys.argv[1]
seen = {}
def add_dir(p, ts):
    wp = str(p or "").strip().rstrip("/\\")
    if not wp or wp == "/" or not os.path.isdir(wp): return
    v = float(ts or 0)
    ms = int(v * 1000) if 0 < v < 1e11 else int(v)
    if ms > seen.get(wp, -1): seen[wp] = ms

if agents_db and os.path.isfile(agents_db):
    try:
        conn = sqlite3.connect(agents_db)
        for sql in [
            "SELECT path, updated_at FROM projects WHERE path IS NOT NULL",
            "SELECT worktree_path, updated_at FROM chats WHERE deleted_at IS NULL AND worktree_path IS NOT NULL",
        ]:
            try:
                for p, ts in conn.execute(sql): add_dir(p, ts)
            except Exception: pass
        conn.close()
    except Exception: pass

qw_db = os.path.join(home, ".qwenworkcn/.harness/flash-cli/qwenwork/qwenwork.db")
if os.path.isfile(qw_db):
    try:
        conn = sqlite3.connect(qw_db)
        for sql in [
            "SELECT directory, time_updated FROM session WHERE time_archived IS NULL AND directory IS NOT NULL",
            "SELECT directory, time_used FROM workspace WHERE directory IS NOT NULL",
        ]:
            try:
                for p, ts in conn.execute(sql): add_dir(p, ts)
            except Exception: pass
        conn.close()
    except Exception: pass

for wp, _ in sorted(seen.items(), key=lambda kv: kv[1], reverse=True)[:100]:
    name = (os.path.basename(wp) or wp).replace("\t", " ").replace("\n", " ")
    print(f"{wp}\t{name}\t{wp}")
)PY";
  auto r = RunCommand(
      std::string("python3 -c ") + ShellQuote(py) + " " + ShellQuote(agents_db), "", 3500);
  return r.exit_code == 0 ? JsonlMirrorStore::ParseProjectTsv(Id(), r.stdout_text)
                          : std::vector<ProjectSummary>{};
}

namespace {
const char* kListQwenSessionsPy = R"PY(
import datetime, json, os, re, sqlite3, sys
limit, agents_db = int(sys.argv[1]), sys.argv[2]
home = os.path.expanduser("~")
trash_dir = os.path.join(home, ".agent-pocket/trash/qwen")
deleted_ids = {fn[:-8] if fn.endswith(".deleted") else fn[:-6]
               for fn in (os.listdir(trash_dir) if os.path.isdir(trash_dir) else [])
               if fn.endswith((".deleted", ".jsonl"))}
def norm_ms(ts):
    try:
        v = float(ts or 0)
        return (int(v * 1000) if v < 1e11 else int(v)) if v > 0 else 0
    except Exception: return 0
def fmt_ms(ms):
    return datetime.datetime.fromtimestamp(ms / 1000.0, tz=datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ") if ms > 0 else ""
def strip_ctx(t):
    return re.sub(r"<(host|workspace)_context>[\s\S]*?</\1_context>", "", t).strip()

by_sid, loaded_desktop = {}, False
if agents_db and os.path.isfile(agents_db):
    try:
        conn = sqlite3.connect(agents_db)
        for cid, name, cwd, upd in conn.execute(
            "SELECT c.id, COALESCE(NULLIF(TRIM(c.name),''), COALESCE(sc.name,'')), "
            "COALESCE(c.worktree_path,''), COALESCE(c.updated_at, c.created_at, 0) "
            "FROM chats c LEFT JOIN sub_chats sc ON sc.chat_id = c.id "
            "WHERE c.archived_at IS NULL AND c.deleted_at IS NULL"
        ):
            cid = str(cid or "").strip()
            if cid and cid not in deleted_ids and cid not in by_sid:
                ms = norm_ms(upd)
                by_sid[cid] = (ms, cid, str(name or "").strip() or cid, str(cwd or "").strip(), fmt_ms(ms), "qwenwork")
        conn.close(); loaded_desktop = True
    except Exception: pass

qw_db = os.path.join(home, ".qwenworkcn/.harness/flash-cli/qwenwork/qwenwork.db")
if not loaded_desktop and os.path.isfile(qw_db):
    try:
        conn = sqlite3.connect(qw_db)
        for sid, title, cwd, upd_ms in conn.execute(
            "SELECT id, COALESCE(title,''), COALESCE(directory,''), COALESCE(time_updated, time_created, 0) "
            "FROM session WHERE time_archived IS NULL AND (parent_id IS NULL OR parent_id = '')"
        ):
            sid, t = str(sid or "").strip(), str(title or "").strip()
            if not sid or sid in deleted_ids: continue
            if not t or t.startswith("New session -"):
                for (pdata,) in conn.execute(
                    "SELECT p.data FROM message m JOIN part p ON p.message_id = m.id "
                    "WHERE m.session_id = ? ORDER BY m.time_created ASC, p.time_created ASC LIMIT 6", (sid,)
                ):
                    pd = json.loads(pdata)
                    if pd.get("type") == "text" and pd.get("text"):
                        cleaned = strip_ctx(str(pd["text"])).replace("\n", " ")
                        if cleaned: t = cleaned[:48]; break
            ms = norm_ms(upd_ms)
            by_sid[sid] = (ms, sid, t or sid, str(cwd or "").strip(), fmt_ms(ms), "qwenwork")
        conn.close()
    except Exception: pass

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
            if not meta: continue
            sid = str(meta.get("session_id") or fn[:-6]).strip()
            if not sid or sid in deleted_ids or (loaded_desktop and sid.startswith("ses_")): continue
            ms = norm_ms(meta.get("updated_at_ms") or (os.path.getmtime(fp) * 1000))
            prev = by_sid.get(sid)
            title = prev[2] if prev else str(meta.get("title") or sid).strip()
            cwd = str(meta.get("cwd") or (prev[3] if prev else "")).strip()
            if not prev or ms >= prev[0]:
                by_sid[sid] = (ms, sid, title, cwd, fmt_ms(ms), "qwen_cli")
        except Exception: pass

for _, sid, title, cwd, upd, st in sorted(by_sid.values(), key=lambda x: x[0], reverse=True)[:limit]:
    print(f"{sid}\t{title.replace(chr(9), ' ').replace(chr(10), ' ')}\t{cwd.replace(chr(9), ' ').replace(chr(10), ' ')}\t{upd}\t{st}")
)PY";
}  // namespace

std::vector<SessionSummary> QwenEngine::ListSessions(int limit) {
  std::string home = HomeDir();
  std::string agents_db = FindQwenAgentsDb();
  std::string qw_db = home + "/.qwenworkcn/.harness/flash-cli/qwenwork/qwenwork.db";
  int64_t sig = FileMtimeSignature(agents_db) ^ (FileMtimeSignature(agents_db + "-wal") * 17) ^
                FileMtimeSignature(qw_db) ^ (FileMtimeSignature(qw_db + "-wal") * 31) ^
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
  auto r = RunCommand(std::string("python3 -c ") + ShellQuote(kListQwenSessionsPy) + " " +
                          std::to_string(limit) + " " + ShellQuote(agents_db),
                      "", 5000);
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

namespace {
const char* kReadQwenSessionPy = R"PY(
import json, os, re, sqlite3, sys
sid, agents_db = sys.argv[1], sys.argv[2]
home = os.path.expanduser("~")
safe_key = re.sub(r"[^A-Za-z0-9_-]", "_", sid) or "unknown"
out = []
def push_msg(role, txt):
    txt = txt.strip()
    if not txt or role not in ("user", "assistant"): return
    if out and out[-1][0] == "assistant" and role == "assistant":
        out[-1] = ("assistant", out[-1][1] + "\n\n" + txt)
    else: out.append((role, txt))

if agents_db and os.path.isfile(agents_db):
    try:
        conn = sqlite3.connect(agents_db)
        chat_id = sid
        if sid.startswith("ses_"):
            r = conn.execute("SELECT chat_id FROM sub_chats WHERE ext LIKE ?", (f"%{sid}%",)).fetchone()
            if r and r[0]: chat_id = str(r[0])
        for role, parts_raw in conn.execute("SELECT role, parts FROM messages WHERE chat_id = ? ORDER BY sequence ASC, created_at ASC", (chat_id,)):
            parts = json.loads(parts_raw) if parts_raw else []
            push_msg(role, "\n".join(str(p["text"]) for p in parts if isinstance(p, dict) and p.get("type") == "text" and p.get("text")))
        conn.close()
    except Exception: pass

qw_db = os.path.join(home, ".qwenworkcn/.harness/flash-cli/qwenwork/qwenwork.db")
if not out and os.path.isfile(qw_db):
    try:
        conn = sqlite3.connect(qw_db)
        msgs = conn.execute("SELECT id, data FROM message WHERE session_id = ? ORDER BY time_created ASC", (sid,)).fetchall()
        if msgs:
            parts_by_mid = {}
            for mid, pdata in conn.execute("SELECT message_id, data FROM part WHERE session_id = ? ORDER BY time_created ASC", (sid,)):
                pd = json.loads(pdata)
                if pd.get("type") == "text" and pd.get("text"): parts_by_mid.setdefault(mid, []).append(str(pd["text"]))
            for mid, mdata in msgs:
                txt = re.sub(r"<(host|workspace)_context>[\s\S]*?</\1_context>", "", "\n".join(parts_by_mid.get(mid, [])))
                push_msg(json.loads(mdata).get("role", ""), txt)
        conn.close()
    except Exception: pass

mirror_fp = os.path.join(home, ".agent-pocket/qwen-sessions", safe_key + ".jsonl")
if os.path.isfile(mirror_fp):
    for line in open(mirror_fp, errors="ignore"):
        try: d = json.loads(line)
        except Exception: continue
        if d.get("role") in ("user", "assistant") and str(d.get("text") or "").strip():
            out.append((d["role"], str(d["text"]).strip()))
for role, txt in out: print(json.dumps({"role": role, "text": txt}, ensure_ascii=False))
)PY";
}  // namespace

std::vector<SessionMessage> QwenEngine::ReadSession(const std::string& session_id,
                                                    int max_messages) {
  std::string agents_db = FindQwenAgentsDb();
  auto r = RunCommand(std::string("python3 -c ") + ShellQuote(kReadQwenSessionPy) + " " +
                          ShellQuote(session_id) + " " + ShellQuote(agents_db),
                      "", 5000);
  return r.exit_code == 0 ? JsonlMirrorStore::ParseMessageJsonLines(r.stdout_text, max_messages)
                          : std::vector<SessionMessage>{};
}

}  // namespace agent_pocket
