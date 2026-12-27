#include "infrastructure/engines/workbuddy_engine.hpp"

#include "infrastructure/os/engine_helpers.hpp"
#include "infrastructure/storage/json_sqlite_helpers.hpp"
#include "infrastructure/storage/jsonl_mirror_store.hpp"
#include "shell_util.hpp"

#include <algorithm>
#include <cctype>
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
      SqliteReadOnlyDb db;
      if (db.Open(wb_db)) {
        r.session_count = static_cast<int>(db.QueryInt64(
            "SELECT COUNT(*) FROM sessions WHERE deleted_at IS NULL OR deleted_at<=0"));
      }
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
  std::map<std::string, int64_t> seen;
  SqliteReadOnlyDb db;
  if (db.Open(HomeDir() + "/.workbuddy/workbuddy.db")) {
    const char* queries[] = {
        "SELECT path, last_opened_at FROM workspaces",
        "SELECT primary_folder_path, updated_at FROM spaces WHERE deleted_at <= 0 AND primary_folder_path IS NOT NULL",
        "SELECT cwd, updated_at FROM sessions WHERE (deleted_at IS NULL OR deleted_at <= 0)",
    };
    std::error_code ec;
    for (const char* sql : queries) {
      db.ForEachRow(sql, {}, [&](sqlite3_stmt* stmt) {
        std::string wp = StripTrailingSlash(Trim(SqliteReadOnlyDb::ColText(stmt, 0)));
        int64_t ts = SqliteReadOnlyDb::ColInt64(stmt, 1);
        if (wp.empty() || !fs::is_directory(fs::path(wp), ec)) return;
        auto it = seen.find(wp);
        if (it == seen.end() || ts > it->second) seen[wp] = ts;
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

  std::set<std::string> deleted_ids;
  std::error_code ec;
  fs::path trash_dir = fs::path(home) / ".agent-pocket" / "trash" / "workbuddy";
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
  SqliteReadOnlyDb db;
  if (db.Open(wb_db)) {
    db.ForEachRow(
        "SELECT id, COALESCE(NULLIF(custom_title,''), title, ''), cwd, "
        "COALESCE(updated_at, created_at, 0), COALESCE(status, 'completed'), COALESCE(model, '') "
        "FROM sessions WHERE (deleted_at IS NULL OR deleted_at <= 0)",
        {}, [&](sqlite3_stmt* stmt) {
          std::string sid = Trim(SqliteReadOnlyDb::ColText(stmt, 0));
          if (sid.empty() || deleted_ids.count(sid) > 0) return;
          std::string title = SanitizeInlineText(SqliteReadOnlyDb::ColText(stmt, 1));
          std::string cwd = StripTrailingSlash(SanitizeInlineText(SqliteReadOnlyDb::ColText(stmt, 2)));
          int64_t upd_ms = SqliteReadOnlyDb::ColInt64(stmt, 3);
          std::string status = Trim(SqliteReadOnlyDb::ColText(stmt, 4));
          std::string model = SanitizeInlineText(SqliteReadOnlyDb::ColText(stmt, 5));
          SessionSummary ss;
          ss.tool_id = Id();
          ss.session_id = sid;
          ss.title = title.empty() ? sid : title;
          ss.project_path = cwd;
          ss.updated_at = FormatEpochIsoUtc(static_cast<double>(upd_ms));
          ss.status = status.empty() ? "workbuddy" : status;
          ss.model = model;
          by_sid[sid] = {upd_ms, std::move(ss)};
        });
  }

  fs::path mirror_dir = fs::path(home) / ".agent-pocket" / "workbuddy-sessions";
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
      if (sid.empty() || deleted_ids.count(sid) > 0) continue;
      int64_t upd_ms = JsonInt64(meta, "updated_at_ms", FileMtimeMs(entry.path().string()));
      auto it = by_sid.find(sid);
      if (it != by_sid.end() && upd_ms < it->second.upd_ms) continue;
      std::string title = SanitizeInlineText(JsonString(meta, "title"));
      if (title.empty() && it != by_sid.end()) title = it->second.summary.title;
      if (title.empty()) title = sid;
      std::string cwd = StripTrailingSlash(SanitizeInlineText(JsonString(meta, "cwd")));
      if (cwd.empty() && it != by_sid.end()) cwd = it->second.summary.project_path;
      SessionSummary ss;
      ss.tool_id = Id();
      ss.session_id = sid;
      ss.title = title;
      ss.project_path = cwd;
      ss.updated_at = FormatEpochIsoUtc(static_cast<double>(upd_ms));
      ss.status = "workbuddy";
      by_sid[sid] = {upd_ms, std::move(ss)};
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

std::vector<SessionMessage> WorkBuddyEngine::ReadSession(const std::string& session_id,
                                                         int max_messages) {
  std::vector<SessionMessage> out;
  const std::string home = HomeDir();
  std::string safe_key = session_id;
  for (char& c : safe_key) {
    if (!std::isalnum(static_cast<unsigned char>(c)) && c != '_' && c != '-') c = '_';
  }
  if (safe_key.empty()) safe_key = "unknown";

  bool found_native = false;
  static const std::regex kSysReminderRe(R"(<system-reminder\b[^>]*>[\s\S]*?</system-reminder>)");
  std::error_code ec;
  for (const std::string& root_base :
       {home + "/.workbuddy/projects", home + "/.codebuddy/projects"}) {
    if (!fs::is_directory(root_base, ec)) continue;
    std::string target_name = session_id + ".jsonl";
    for (const auto& entry : fs::recursive_directory_iterator(
             root_base, fs::directory_options::skip_permission_denied, ec)) {
      if (!entry.is_regular_file(ec) || entry.path().filename().string() != target_name) continue;
      found_native = true;
      std::ifstream in(entry.path());
      std::string line;
      while (std::getline(in, line)) {
        nlohmann::json d;
        if (!ParseJsonText(line, &d) || !d.is_object()) continue;
        if (JsonString(d, "type") != "message") continue;
        std::string role = JsonString(d, "role");
        if (role != "user" && role != "assistant") continue;
        std::string txt;
        if (d.contains("content") && d["content"].is_array()) {
          for (const auto& c : d["content"]) {
            if (c.is_object()) txt += JsonString(c, "text");
          }
        }
        if (role == "user") {
          txt = Trim(std::regex_replace(txt, kSysReminderRe, ""));
          txt = ExtractTagInner(txt, "user_query");
        }
        txt = Trim(txt);
        if (!txt.empty()) out.push_back({role, std::move(txt)});
      }
      break;
    }
    if (found_native) break;
  }

  fs::path mirror_fp = fs::path(home) / ".agent-pocket" / "workbuddy-sessions" / (safe_key + ".jsonl");
  if (fs::is_regular_file(mirror_fp, ec)) {
    bool is_handoff = false;
    std::vector<SessionMessage> mirror_msgs;
    std::ifstream in(mirror_fp);
    std::string line;
    while (std::getline(in, line)) {
      nlohmann::json d;
      if (!ParseJsonText(line, &d) || !d.is_object()) continue;
      if (JsonString(d, "type") == "meta" && JsonBool(d, "handoff")) {
        is_handoff = true;
      } else {
        std::string role = JsonString(d, "role");
        std::string txt = Trim(JsonString(d, "text"));
        if ((role == "user" || role == "assistant") && !txt.empty()) {
          mirror_msgs.push_back({std::move(role), std::move(txt)});
        }
      }
    }
    if (!found_native || is_handoff) {
      out.insert(out.end(), std::make_move_iterator(mirror_msgs.begin()),
                 std::make_move_iterator(mirror_msgs.end()));
    }
  }
  if (static_cast<int>(out.size()) > max_messages) {
    out.erase(out.begin(), out.end() - max_messages);
  }
  return out;
}

}  // namespace agent_pocket
