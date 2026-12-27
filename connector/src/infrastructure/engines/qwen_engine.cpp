#include "infrastructure/engines/qwen_engine.hpp"

#include "infrastructure/os/engine_helpers.hpp"
#include "infrastructure/storage/json_sqlite_helpers.hpp"
#include "infrastructure/storage/jsonl_mirror_store.hpp"
#include "shell_util.hpp"

#include <algorithm>
#include <cctype>
#include <chrono>
#include <cstdlib>
#include <filesystem>
#include <fstream>
#include <map>
#include <mutex>
#include <regex>
#include <set>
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
      auto mr = RunCommand(ShellQuote(cli_bin) + " --list-models", "", 5000);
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
      SqliteReadOnlyDb db;
      if (db.Open(count_db)) {
        r.session_count = static_cast<int>(db.QueryInt64(sql));
      }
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

namespace {
int64_t NormalizeEpochMs(double ts) {
  if (ts <= 0) return 0;
  return ts < 1e11 ? static_cast<int64_t>(ts * 1000.0) : static_cast<int64_t>(ts);
}

std::string StripQwenContextTags(const std::string& text) {
  static const std::regex kCtxRe(R"(<(host|workspace)_context>[\s\S]*?</(host|workspace)_context>)");
  return Trim(std::regex_replace(text, kCtxRe, ""));
}
}  // namespace

std::vector<ProjectSummary> QwenEngine::ListProjects() {
  std::string agents_db = FindQwenAgentsDb();
  std::map<std::string, int64_t> seen;
  std::error_code ec;
  auto add_dir = [&](const std::string& p, double ts) {
    std::string wp = StripTrailingSlash(Trim(p));
    if (wp.empty() || wp == "/" || !fs::is_directory(fs::path(wp), ec)) return;
    int64_t ms = NormalizeEpochMs(ts);
    auto it = seen.find(wp);
    if (it == seen.end() || ms > it->second) seen[wp] = ms;
  };

  SqliteReadOnlyDb adb;
  if (!agents_db.empty() && adb.Open(agents_db)) {
    for (const char* sql : {
             "SELECT path, updated_at FROM projects WHERE path IS NOT NULL",
             "SELECT worktree_path, updated_at FROM chats WHERE deleted_at IS NULL AND worktree_path IS NOT NULL",
         }) {
      adb.ForEachRow(sql, {}, [&](sqlite3_stmt* stmt) {
        add_dir(SqliteReadOnlyDb::ColText(stmt, 0), SqliteReadOnlyDb::ColDouble(stmt, 1));
      });
    }
  }

  SqliteReadOnlyDb qdb;
  if (qdb.Open(HomeDir() + "/.qwenworkcn/.harness/flash-cli/qwenwork/qwenwork.db")) {
    for (const char* sql : {
             "SELECT directory, time_updated FROM session WHERE time_archived IS NULL AND directory IS NOT NULL",
             "SELECT directory, time_used FROM workspace WHERE directory IS NOT NULL",
         }) {
      qdb.ForEachRow(sql, {}, [&](sqlite3_stmt* stmt) {
        add_dir(SqliteReadOnlyDb::ColText(stmt, 0), SqliteReadOnlyDb::ColDouble(stmt, 1));
      });
    }
  }

  for (const auto& [wp, ts] : JsonlMirrorStore::ListMirroredWorkspaces(Id())) {
    auto it = seen.find(wp);
    if (it == seen.end() || ts > it->second) seen[wp] = ts;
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
  return out;
}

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

  std::set<std::string> deleted_ids;
  std::error_code ec;
  fs::path trash_dir = fs::path(home) / ".agent-pocket" / "trash" / "qwen";
  if (fs::is_directory(trash_dir, ec)) {
    for (const auto& entry : fs::directory_iterator(trash_dir, ec)) {
      std::string fn = entry.path().filename().string();
      if (fn.size() > 8 && fn.compare(fn.size() - 8, 8, ".deleted") == 0) {
        deleted_ids.insert(fn.substr(0, fn.size() - 8));
      } else if (fn.size() > 6 && fn.compare(fn.size() - 6, 6, ".jsonl") == 0) {
        deleted_ids.insert(fn.substr(0, fn.size() - 6));
      }
    }
  }

  struct Row {
    int64_t upd_ms = 0;
    SessionSummary summary;
  };
  std::map<std::string, Row> by_sid;
  bool loaded_desktop = false;

  SqliteReadOnlyDb adb;
  if (!agents_db.empty() && adb.Open(agents_db)) {
    loaded_desktop = adb.ForEachRow(
        "SELECT c.id, COALESCE(NULLIF(TRIM(c.name),''), COALESCE(sc.name,'')), "
        "COALESCE(NULLIF(TRIM(c.worktree_path),''), p.path, ''), "
        "COALESCE(c.updated_at, c.created_at, 0), COALESCE(sc.model_level,'') "
        "FROM chats c "
        "LEFT JOIN sub_chats sc ON sc.chat_id = c.id "
        "LEFT JOIN projects p ON p.id = c.project_id "
        "WHERE c.archived_at IS NULL AND c.deleted_at IS NULL",
        {}, [&](sqlite3_stmt* stmt) {
          std::string cid = Trim(SqliteReadOnlyDb::ColText(stmt, 0));
          if (cid.empty() || deleted_ids.count(cid) > 0 || by_sid.count(cid) > 0) return;
          std::string name = SanitizeInlineText(SqliteReadOnlyDb::ColText(stmt, 1));
          std::string cwd = StripTrailingSlash(SanitizeInlineText(SqliteReadOnlyDb::ColText(stmt, 2)));
          int64_t ms = NormalizeEpochMs(SqliteReadOnlyDb::ColDouble(stmt, 3));
          std::string model = SanitizeInlineText(SqliteReadOnlyDb::ColText(stmt, 4));
          SessionSummary ss;
          ss.tool_id = Id();
          ss.session_id = cid;
          ss.title = name.empty() ? cid : name;
          ss.project_path = cwd;
          ss.updated_at = FormatEpochIsoUtc(static_cast<double>(ms));
          ss.status = "qwenwork";
          ss.model = model;
          by_sid[cid] = {ms, std::move(ss)};
        });
  }

  SqliteReadOnlyDb qdb;
  if (!loaded_desktop && qdb.Open(qw_db)) {
    qdb.ForEachRow(
        "SELECT id, COALESCE(title,''), COALESCE(directory,''), COALESCE(time_updated, time_created, 0) "
        "FROM session WHERE time_archived IS NULL AND (parent_id IS NULL OR parent_id = '')",
        {}, [&](sqlite3_stmt* stmt) {
          std::string sid = Trim(SqliteReadOnlyDb::ColText(stmt, 0));
          if (sid.empty() || deleted_ids.count(sid) > 0) return;
          std::string t = SanitizeInlineText(SqliteReadOnlyDb::ColText(stmt, 1));
          std::string cwd = StripTrailingSlash(SanitizeInlineText(SqliteReadOnlyDb::ColText(stmt, 2)));
          int64_t ms = NormalizeEpochMs(SqliteReadOnlyDb::ColDouble(stmt, 3));
          if (t.empty() || t.rfind("New session -", 0) == 0) {
            qdb.ForEachRow(
                "SELECT p.data FROM message m JOIN part p ON p.message_id = m.id "
                "WHERE m.session_id = ? ORDER BY m.time_created ASC, p.time_created ASC LIMIT 6",
                {sid}, [&](sqlite3_stmt* pstmt) {
                  if (!t.empty() && t.rfind("New session -", 0) != 0) return;
                  nlohmann::json pd;
                  if (!ParseJsonText(SqliteReadOnlyDb::ColText(pstmt, 0), &pd) || !pd.is_object()) {
                    return;
                  }
                  if (JsonString(pd, "type") == "text") {
                    std::string cleaned = SanitizeInlineText(StripQwenContextTags(JsonString(pd, "text")));
                    if (!cleaned.empty()) {
                      t = cleaned.size() > 48 ? cleaned.substr(0, 48) : cleaned;
                    }
                  }
                });
          }
          SessionSummary ss;
          ss.tool_id = Id();
          ss.session_id = sid;
          ss.title = t.empty() ? sid : t;
          ss.project_path = cwd;
          ss.updated_at = FormatEpochIsoUtc(static_cast<double>(ms));
          ss.status = "qwenwork";
          by_sid[sid] = {ms, std::move(ss)};
        });
  }

  fs::path mirror_dir = fs::path(home) / ".agent-pocket" / "qwen-sessions";
  if (fs::is_directory(mirror_dir, ec)) {
    for (const auto& entry : fs::directory_iterator(mirror_dir, ec)) {
      if (!entry.is_regular_file(ec)) continue;
      std::string fn = entry.path().filename().string();
      if (fn.size() <= 6 || fn.compare(fn.size() - 6, 6, ".jsonl") != 0) continue;
      std::ifstream in(entry.path());
      std::string line;
      nlohmann::json meta;
      bool has_meta = false;
      while (std::getline(in, line)) {
        nlohmann::json d;
        if (ParseJsonText(line, &d) && d.is_object() && JsonString(d, "type") == "meta") {
          meta = std::move(d);
          has_meta = true;
        }
      }
      if (!has_meta) continue;
      std::string sid = Trim(JsonString(meta, "session_id", fn.substr(0, fn.size() - 6)));
      if (sid.empty() || deleted_ids.count(sid) > 0 ||
          (loaded_desktop && sid.rfind("ses_", 0) == 0)) {
        continue;
      }
      int64_t ms = NormalizeEpochMs(static_cast<double>(
          JsonInt64(meta, "updated_at_ms", FileMtimeMs(entry.path().string()))));
      auto it = by_sid.find(sid);
      if (it != by_sid.end() && ms < it->second.upd_ms) continue;
      std::string title = (it != by_sid.end()) ? it->second.summary.title
                                               : SanitizeInlineText(JsonString(meta, "title", sid));
      if (title.empty()) title = sid;
      std::string cwd = StripTrailingSlash(SanitizeInlineText(JsonString(meta, "cwd")));
      if (cwd.empty() && it != by_sid.end()) cwd = it->second.summary.project_path;
      SessionSummary ss;
      ss.tool_id = Id();
      ss.session_id = sid;
      ss.title = title;
      ss.project_path = cwd;
      ss.updated_at = FormatEpochIsoUtc(static_cast<double>(ms));
      ss.status = "qwen_cli";
      by_sid[sid] = {ms, std::move(ss)};
    }
  }

  std::vector<Row> rows;
  rows.reserve(by_sid.size());
  for (auto& [_, row] : by_sid) rows.push_back(std::move(row));
  std::sort(rows.begin(), rows.end(),
            [](const Row& a, const Row& b) { return a.upd_ms > b.upd_ms; });
  std::vector<SessionSummary> out;
  for (size_t i = 0; i < rows.size() && static_cast<int>(i) < limit; ++i) {
    out.push_back(std::move(rows[i].summary));
  }
  {
    std::lock_guard<std::mutex> lk(cache_mu);
    cached_sig = sig;
    cached_limit = limit;
    cached_sessions = out;
  }
  return out;
}

std::vector<SessionMessage> QwenEngine::ReadSession(const std::string& session_id,
                                                    int max_messages) {
  std::vector<SessionMessage> out;
  auto push_msg = [&](const std::string& role, std::string txt) {
    txt = Trim(txt);
    if (txt.empty() || (role != "user" && role != "assistant")) return;
    if (!out.empty() && out.back().role == "assistant" && role == "assistant") {
      out.back().text += "\n\n" + txt;
    } else {
      out.push_back({role, std::move(txt)});
    }
  };

  std::string agents_db = FindQwenAgentsDb();
  SqliteReadOnlyDb adb;
  if (!agents_db.empty() && adb.Open(agents_db)) {
    std::string chat_id = session_id;
    if (session_id.rfind("ses_", 0) == 0) {
      adb.ForEachRow("SELECT chat_id FROM sub_chats WHERE ext LIKE ? LIMIT 1",
                     {"%" + session_id + "%"}, [&](sqlite3_stmt* stmt) {
                       std::string cid = Trim(SqliteReadOnlyDb::ColText(stmt, 0));
                       if (!cid.empty()) chat_id = cid;
                     });
    }
    adb.ForEachRow(
        "SELECT role, parts FROM messages WHERE chat_id = ? ORDER BY sequence ASC, created_at ASC",
        {chat_id}, [&](sqlite3_stmt* stmt) {
          std::string role = SqliteReadOnlyDb::ColText(stmt, 0);
          nlohmann::json parts;
          if (!ParseJsonText(SqliteReadOnlyDb::ColText(stmt, 1), &parts) || !parts.is_array()) {
            return;
          }
          std::string joined;
          for (const auto& p : parts) {
            if (!p.is_object() || JsonString(p, "type") != "text") continue;
            std::string t = JsonString(p, "text");
            if (t.empty()) continue;
            if (!joined.empty()) joined += "\n";
            joined += t;
          }
          push_msg(role, std::move(joined));
        });
  }

  SqliteReadOnlyDb qdb;
  if (out.empty() && qdb.Open(HomeDir() + "/.qwenworkcn/.harness/flash-cli/qwenwork/qwenwork.db")) {
    std::vector<std::pair<std::string, std::string>> msgs;
    qdb.ForEachRow("SELECT id, data FROM message WHERE session_id = ? ORDER BY time_created ASC",
                   {session_id}, [&](sqlite3_stmt* stmt) {
                     msgs.emplace_back(SqliteReadOnlyDb::ColText(stmt, 0),
                                       SqliteReadOnlyDb::ColText(stmt, 1));
                   });
    if (!msgs.empty()) {
      std::map<std::string, std::string> parts_by_mid;
      qdb.ForEachRow("SELECT message_id, data FROM part WHERE session_id = ? ORDER BY time_created ASC",
                     {session_id}, [&](sqlite3_stmt* stmt) {
                       nlohmann::json pd;
                       if (!ParseJsonText(SqliteReadOnlyDb::ColText(stmt, 1), &pd) ||
                           !pd.is_object() || JsonString(pd, "type") != "text") {
                         return;
                       }
                       std::string t = JsonString(pd, "text");
                       if (t.empty()) return;
                       auto& slot = parts_by_mid[SqliteReadOnlyDb::ColText(stmt, 0)];
                       if (!slot.empty()) slot += "\n";
                       slot += t;
                     });
      for (const auto& [mid, mdata] : msgs) {
        nlohmann::json md;
        if (!ParseJsonText(mdata, &md) || !md.is_object()) continue;
        auto pit = parts_by_mid.find(mid);
        if (pit == parts_by_mid.end()) continue;
        push_msg(JsonString(md, "role"), StripQwenContextTags(pit->second));
      }
    }
  }

  std::string safe_key = session_id;
  for (char& c : safe_key) {
    if (!std::isalnum(static_cast<unsigned char>(c)) && c != '_' && c != '-') c = '_';
  }
  if (safe_key.empty()) safe_key = "unknown";
  std::error_code ec;
  fs::path mirror_fp = fs::path(HomeDir()) / ".agent-pocket" / "qwen-sessions" / (safe_key + ".jsonl");
  if (fs::is_regular_file(mirror_fp, ec)) {
    std::ifstream in(mirror_fp);
    std::string line;
    while (std::getline(in, line)) {
      nlohmann::json d;
      if (!ParseJsonText(line, &d) || !d.is_object()) continue;
      std::string role = JsonString(d, "role");
      std::string txt = Trim(JsonString(d, "text"));
      if ((role == "user" || role == "assistant") && !txt.empty()) {
        out.push_back({std::move(role), std::move(txt)});
      }
    }
  }
  if (static_cast<int>(out.size()) > max_messages) {
    out.erase(out.begin(), out.end() - max_messages);
  }
  return out;
}

}  // namespace agent_pocket
