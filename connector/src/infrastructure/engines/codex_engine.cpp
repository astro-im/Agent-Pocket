#include "infrastructure/engines/codex_engine.hpp"

#include "infrastructure/engines/codex_model_resolver.hpp"
#include "infrastructure/engines/codex_project_sync.hpp"
#include "infrastructure/os/engine_helpers.hpp"
#include "infrastructure/storage/json_sqlite_helpers.hpp"
#include "infrastructure/storage/jsonl_mirror_store.hpp"
#include "shell_util.hpp"

#include <algorithm>
#include <filesystem>
#include <fstream>
#include <map>
#include <set>
#include <sstream>

namespace fs = std::filesystem;

namespace agent_pocket {

std::string CodexEngine::FindCodexCommand() {
#ifdef _WIN32
  for (const char* name : {"codex.cmd", "codex.exe", "codex.bat"}) {
    auto r = RunCommand(std::string("where.exe ") + name + " 2>NUL", "", 2000);
    std::string out = Trim(r.stdout_text);
    if (!out.empty()) {
      size_t nl = out.find_first_of("\r\n");
      std::string first = (nl == std::string::npos) ? out : Trim(out.substr(0, nl));
      if (!first.empty() && IsExecutable(first)) return ShellQuote(first);
    }
  }
  std::string local_app = GetEnvString("LOCALAPPDATA");
  if (!local_app.empty()) {
    for (const std::string& cand : {
             local_app + "\\Programs\\Codex\\resources\\codex-cli\\bin\\codex.exe",
             local_app + "\\Programs\\ChatGPT\\resources\\codex-cli\\bin\\codex.exe"}) {
      if (IsExecutable(cand)) return ShellQuote(cand);
    }
  }
  for (const char* name : {"npx.cmd", "npx.exe"}) {
    auto npx = RunCommand(std::string("where.exe ") + name + " 2>NUL", "", 2000);
    if (!Trim(npx.stdout_text).empty()) return "npx -y @openai/codex";
  }
  return "";
#else
  auto r = RunCommand("which codex 2>/dev/null", "", 2000);
  std::string p = Trim(r.stdout_text);
  if (!p.empty() && IsExecutable(p)) return ShellQuote(p);
  std::string home = HomeDir();
  for (const std::string& cand : {
           std::string("/opt/homebrew/bin/codex"),
           std::string("/usr/local/bin/codex"),
           home + "/.local/bin/codex",
#ifdef __APPLE__
           std::string("/Applications/Codex.app/Contents/Resources/codex-cli/bin/codex"),
           home + "/Applications/Codex.app/Contents/Resources/codex-cli/bin/codex",
           std::string("/Applications/ChatGPT.app/Contents/Resources/codex-cli/bin/codex"),
           home + "/Applications/ChatGPT.app/Contents/Resources/codex-cli/bin/codex",
#endif
       }) {
    if (IsExecutable(cand)) return ShellQuote(cand);
  }
  auto npx = RunCommand("which npx 2>/dev/null", "", 2000);
  if (!Trim(npx.stdout_text).empty()) return "npx -y @openai/codex";
  return "";
#endif
}

std::vector<std::string> CodexEngine::DetectAccessibleModels() {
  return CodexModelResolver::LoadAccessibleModels(HomeDir() + "/.codex");
}

std::string CodexEngine::DetectCodexModel() {
  auto models = DetectAccessibleModels();
  if (!models.empty()) return models.front();
  return CodexModelResolver::ReadConfigModel(HomeDir() + "/.codex");
}

std::string CodexEngine::BuildModelFlag(const std::string& requested_model) {
  return CodexModelResolver::BuildModelFlag(requested_model);
}

bool CodexEngine::IsModelUnsupportedError(const std::string& stdout_text,
                                          const std::string& stderr_text) {
  return CodexModelResolver::IsModelUnsupportedError(stdout_text, stderr_text);
}

std::string CodexEngine::FormatCodexError(const std::string& stdout_text,
                                          const std::string& stderr_text) {
  return CodexModelResolver::FormatCodexError(stdout_text, stderr_text, DetectAccessibleModels());
}

bool CodexEngine::IsDesktopAppRunning() {
#ifdef _WIN32
  return HasWindowsProcess({"Codex.exe", "ChatGPT.exe"});
#elif defined(__APPLE__)
  return PgrepMatch("(Codex|ChatGPT)\\.app/Contents/MacOS/(Codex|ChatGPT)");
#else
  return PgrepMatch("codex-desktop|chatgpt", true);
#endif
}

ToolCheckResult CodexEngine::Check() {
  ToolCheckResult r;
  r.id = Id();
  r.display_name = DisplayName();
  r.mode = "desktop_live";

#ifdef _WIN32
  std::string local_app = GetEnvString("LOCALAPPDATA");
  bool app_installed = !local_app.empty() &&
      (PathExists(local_app + "\\Programs\\Codex\\Codex.exe") ||
       PathExists(local_app + "\\Programs\\ChatGPT\\ChatGPT.exe"));
#elif defined(__APPLE__)
  bool app_installed = PathExists("/Applications/Codex.app") ||
                       PathExists(HomeDir() + "/Applications/Codex.app") ||
                       PathExists("/Applications/ChatGPT.app") ||
                       PathExists(HomeDir() + "/Applications/ChatGPT.app");
#else
  bool app_installed = false;
#endif
  r.app_running = IsDesktopAppRunning();
  r.default_model = "auto";
  r.models = {"auto"};
  auto accessible_models = DetectAccessibleModels();
  if (!accessible_models.empty()) {
    for (const auto& m : accessible_models) {
      if (m != "auto") r.models.push_back(m);
    }
  } else {
    std::string cfg_model = CodexModelResolver::ReadConfigModel(HomeDir() + "/.codex");
    if (!cfg_model.empty() && !CodexModelResolver::IsAutoModel(cfg_model)) {
      r.models.push_back(cfg_model);
    }
  }
  r.permission_modes = {"auto", "ask", "plan"};
  r.default_permission_mode = "auto";
  r.supports_session_config = true;
  r.supports_model_switch_in_session = true;

  std::string codex_dir = HomeDir() + "/.codex";
  bool has_dir = PathExists(codex_dir);
  bool has_auth = PathExists(codex_dir + "/auth.json");
  r.session_count = CountLines(codex_dir + "/session_index.jsonl");
  if (r.session_count == 0) {
    r.session_count = CountFilesMatching(codex_dir + "/sessions", ".jsonl", 4);
  }
  std::string codex_cmd = FindCodexCommand();

  if (!has_dir && codex_cmd.empty() && !app_installed) {
    r.state = ToolState::kNotInstalled;
    r.detail = "未检测到 ~/.codex 或 codex CLI";
    r.fix_hint = "执行: npm i -g @openai/codex && codex login";
    return r;
  }
  if (has_auth && !codex_cmd.empty()) {
    if (app_installed && !r.app_running) {
      r.state = ToolState::kNotRunning;
      r.detail = "Codex 桌面端未启动（已登录，打开桌面端后即可实时处理队列任务）";
      r.fix_hint = "在电脑上打开 Codex 桌面端，或直接点击一键启动";
      return r;
    }
    r.state = ToolState::kReady;
    r.detail = r.app_running
                   ? "Codex 桌面端在线（支持 codex queue 桌面入队与 exec resume）"
                   : "已复用 ~/.codex/auth.json（支持 codex queue 桌面入队与 exec resume）";
    return r;
  }
  r.state = ToolState::kNeedsSetup;
  if (!has_auth) {
    r.detail = "缺少 ~/.codex/auth.json 登录态";
    r.fix_hint = "执行: codex login";
  } else {
    r.detail = "已有历史会话与登录态，但缺少 codex CLI";
    r.fix_hint = "执行: npm i -g @openai/codex";
  }
  return r;
}

ActionResult CodexEngine::LaunchDesktopApp() {
  std::string local_app = GetEnvString("LOCALAPPDATA");
  return LaunchDesktopByPlatform(
      Id(), IsDesktopAppRunning(),
      {local_app + "\\Programs\\Codex\\Codex.exe", local_app + "\\Programs\\ChatGPT\\ChatGPT.exe"},
      {"Codex", "ChatGPT"}, {"codex-desktop", "chatgpt"});
}

namespace {

std::vector<SessionSummary> QueryCodexSqliteSessions(const std::string& tool_id,
                                                     const std::string& project_filter,
                                                     int limit) {
  std::vector<SessionSummary> out;
  if (limit <= 0) return out;
  SqliteReadOnlyDb db;
  if (!db.Open(HomeDir() + "/.codex/state_5.sqlite")) return out;

  std::string norm_filter = StripTrailingSlash(Trim(project_filter));
  std::string sql =
      "SELECT id, COALESCE(NULLIF(TRIM(name), ''), title, ''), COALESCE(cwd, ''), "
      "COALESCE(updated_at_ms, updated_at * 1000, 0), COALESCE(model, '') "
      "FROM threads "
      "WHERE archived = 0 "
      "AND COALESCE(thread_source, '') NOT IN ('subagent', 'guardian_review') "
      "AND COALESCE(source, '') NOT LIKE '%\"subagent\"%' ";
  std::vector<std::string> params;
  if (!norm_filter.empty()) {
    sql += "AND RTRIM(RTRIM(cwd, '/'), '\\') = ? ";
    params.push_back(norm_filter);
  }
  sql += "ORDER BY COALESCE(updated_at_ms, updated_at * 1000, 0) DESC "
         "LIMIT " + std::to_string(limit);

  db.ForEachRow(sql, params, [&](sqlite3_stmt* stmt) {
    std::string sid = Trim(SqliteReadOnlyDb::ColText(stmt, 0));
    if (sid.empty()) return;
    std::string title = SanitizeInlineText(SqliteReadOnlyDb::ColText(stmt, 1));
    if (title.size() > 120) title = JsonlMirrorStore::TruncateUtf8Safe(title, 120);
    std::string cwd = StripTrailingSlash(SanitizeInlineText(SqliteReadOnlyDb::ColText(stmt, 2)));
    int64_t upd_ms = SqliteReadOnlyDb::ColInt64(stmt, 3);
    std::string model = SanitizeInlineText(SqliteReadOnlyDb::ColText(stmt, 4));
    SessionSummary ss;
    ss.tool_id = tool_id;
    ss.session_id = sid;
    ss.title = title.empty() ? sid : title;
    ss.project_path = cwd;
    ss.updated_at = FormatEpochIsoUtc(static_cast<double>(upd_ms));
    ss.status = "indexed";
    ss.model = model;
    out.push_back(std::move(ss));
  });
  return out;
}

}  // namespace

std::vector<ProjectSummary> CodexEngine::ListProjects() {
  std::vector<ProjectSummary> out;
  std::set<std::string> seen_paths;
  std::error_code ec;
  for (auto& p : LoadCodexSqliteProjects(Id(), HomeDir() + "/.codex")) {
    std::string wp = JsonlMirrorStore::NormalizeWorkspacePath(p.path);
    if (wp.empty() || !seen_paths.insert(NormalizeCodexPathKey(wp)).second) continue;
    p.path = wp;
    out.push_back(std::move(p));
    if (out.size() >= 100) return out;
  }
  nlohmann::json root;
  if (LoadJsonFile(HomeDir() + "/.codex/.codex-global-state.json", &root) &&
      root.is_object() && root.contains("local-projects") &&
      root["local-projects"].is_object()) {
    for (const auto& [pid, info] : root["local-projects"].items()) {
      if (!info.is_object()) continue;
      std::string wpath;
      if (info.contains("rootPaths") && info["rootPaths"].is_array() &&
          !info["rootPaths"].empty() && info["rootPaths"][0].is_string()) {
        wpath = JsonlMirrorStore::NormalizeWorkspacePath(info["rootPaths"][0].get<std::string>());
      }
      if (wpath.empty() || !fs::is_directory(fs::path(wpath), ec) ||
          !seen_paths.insert(NormalizeCodexPathKey(wpath)).second) {
        continue;
      }
      std::string wname = JsonString(info, "name");
      if (wname.empty()) wname = BasenameOfPath(wpath);
      if (wname.empty()) wname = pid.substr(0, 8);
      ProjectSummary ps;
      ps.tool_id = Id();
      ps.id = pid;
      ps.name = SanitizeInlineText(wname);
      ps.path = SanitizeInlineText(wpath);
      out.push_back(std::move(ps));
      if (out.size() >= 100) return out;
    }
  }
  SqliteReadOnlyDb db;
  if (db.Open(HomeDir() + "/.codex/state_5.sqlite")) {
    db.ForEachRow(
        "SELECT cwd, MAX(COALESCE(updated_at_ms, updated_at * 1000, 0)) AS ts "
        "FROM threads WHERE archived = 0 "
        "AND COALESCE(thread_source, '') NOT IN ('subagent', 'guardian_review') "
        "AND COALESCE(source, '') NOT LIKE '%\"subagent\"%' "
        "AND cwd != '' GROUP BY cwd ORDER BY ts DESC LIMIT 80",
        {}, [&](sqlite3_stmt* stmt) {
          if (out.size() >= 100) return;
          std::string wp = StripTrailingSlash(Trim(SqliteReadOnlyDb::ColText(stmt, 0)));
          if (wp.empty() || !fs::is_directory(fs::path(wp), ec)) return;
          if (!seen_paths.insert(NormalizeCodexPathKey(wp)).second) return;
          ProjectSummary ps;
          ps.tool_id = Id();
          ps.id = wp;
          ps.name = SanitizeInlineText(BasenameOfPath(wp));
          ps.path = SanitizeInlineText(wp);
          out.push_back(std::move(ps));
        });
  }
  return out;
}

std::vector<SessionSummary> CodexEngine::ListSessionsForProject(const std::string& project_path,
                                                                int limit) {
  auto rows = QueryCodexSqliteSessions(Id(), project_path, limit);
  if (!rows.empty()) return rows;
  return IAgentEngine::ListSessionsForProject(project_path, limit);
}

std::vector<SessionSummary> CodexEngine::ListSessions(int limit) {
  auto sqlite_rows = QueryCodexSqliteSessions(Id(), "", limit);
  if (!sqlite_rows.empty()) return sqlite_rows;

  std::vector<SessionSummary> out;
  std::string idx_path = HomeDir() + "/.codex/session_index.jsonl";
  std::ifstream in(idx_path);
  if (!in.is_open()) return out;

  std::vector<std::string> lines;
  std::string line;
  while (std::getline(in, line)) {
    std::string t = Trim(line);
    if (!t.empty()) lines.push_back(std::move(t));
  }
  struct RecentEntry {
    std::string id;
    std::string title;
    std::string updated_at;
  };
  std::vector<RecentEntry> recent;
  std::set<std::string> need;
  int start = std::max(0, static_cast<int>(lines.size()) - limit);
  for (int i = static_cast<int>(lines.size()) - 1; i >= start; --i) {
    nlohmann::json d;
    if (!ParseJsonText(lines[static_cast<size_t>(i)], &d) || !d.is_object()) continue;
    std::string sid = JsonString(d, "id");
    if (sid.empty()) continue;
    need.insert(sid);
    recent.push_back({sid, JsonString(d, "thread_name"), JsonString(d, "updated_at")});
  }
  if (recent.empty()) return out;

  std::map<std::string, std::string> cwd_map;
  std::map<std::string, std::string> model_map;
  std::string sess_root = HomeDir() + "/.codex/sessions";
  std::error_code ec;
  if (fs::is_directory(sess_root, ec)) {
    for (const auto& entry : fs::recursive_directory_iterator(
             sess_root, fs::directory_options::skip_permission_denied, ec)) {
      if (need.empty()) break;
      if (!entry.is_regular_file(ec)) continue;
      std::string fn = entry.path().filename().string();
      bool is_jsonl = fn.size() >= 6 && fn.compare(fn.size() - 6, 6, ".jsonl") == 0;
      bool is_zst = fn.size() >= 10 && fn.compare(fn.size() - 10, 10, ".jsonl.zst") == 0;
      if (!is_jsonl && !is_zst) continue;
      std::string matched;
      for (const auto& sid : need) {
        if (fn.find(sid) != std::string::npos) {
          matched = sid;
          break;
        }
      }
      if (matched.empty()) continue;
      std::string first;
      std::string model;
      if (is_jsonl) {
        std::ifstream sf(entry.path());
        std::getline(sf, first);
        model = CodexModelResolver::ExtractSessionModelFromStream(sf, 25);
      } else {
        auto zr = RunCommand(ShellQuote(FindZstdBin()) + " -dc " + ShellQuote(entry.path().string()),
                             "", 3000, true);
        size_t nl = zr.stdout_text.find('\n');
        first = nl == std::string::npos ? zr.stdout_text : zr.stdout_text.substr(0, nl);
      }
      nlohmann::json meta;
      if (ParseJsonText(first, &meta) && meta.is_object()) {
        std::string cwd;
        if (meta.contains("payload") && meta["payload"].is_object()) {
          cwd = JsonString(meta["payload"], "cwd");
        }
        if (cwd.empty()) cwd = JsonString(meta, "cwd");
        if (!cwd.empty()) cwd_map[matched] = StripTrailingSlash(cwd);
      }
      if (!model.empty()) model_map[matched] = std::move(model);
      need.erase(matched);
    }
  }

  for (const auto& rec : recent) {
    SessionSummary ss;
    ss.tool_id = Id();
    ss.session_id = rec.id;
    ss.title = SanitizeInlineText(rec.title.empty() ? rec.id : rec.title);
    auto it = cwd_map.find(rec.id);
    ss.project_path = it != cwd_map.end() ? StripTrailingSlash(SanitizeInlineText(it->second)) : "";
    ss.updated_at = SanitizeInlineText(rec.updated_at);
    ss.status = "indexed";
    auto mit = model_map.find(rec.id);
    if (mit != model_map.end()) ss.model = mit->second;
    out.push_back(std::move(ss));
  }
  return out;
}

std::vector<SessionMessage> CodexEngine::ReadSession(const std::string& session_id, int max_messages) {
  std::vector<SessionMessage> msgs;
  auto push_trimmed = [&](const std::string& role, const std::string& text) {
    std::string t = Trim(text);
    if (!t.empty()) msgs.push_back({role, t});
  };
  auto parse_stream = [&](std::istream& in) {
    std::string line;
    while (std::getline(in, line)) {
      if (line.find("\"type\":\"task_complete\"") != std::string::npos) {
        push_trimmed("assistant", ExtractJsonStringField(line, "last_agent_message"));
      } else if (line.find("\"role\":\"user\"") != std::string::npos &&
                 line.find("\"input_text\"") != std::string::npos) {
        std::string t = ExtractJsonStringField(line, "text");
        if (t.find("<environment_context>") == std::string::npos &&
            t.find("# AGENTS.md instructions") == std::string::npos) {
          push_trimmed("user", t);
        }
      }
    }
  };
  std::string path = FindSessionFileByPrefix(HomeDir() + "/.codex/sessions", session_id, ".jsonl");
  if (!path.empty()) {
    std::ifstream in(path);
    parse_stream(in);
  } else {
    std::string zpath = FindSessionFileByPrefix(HomeDir() + "/.codex/sessions", session_id, ".jsonl.zst");
    if (!zpath.empty()) {
      auto r = RunCommand(ShellQuote(FindZstdBin()) + " -dc " + ShellQuote(zpath), "", 8000);
      std::istringstream iss(r.stdout_text);
      parse_stream(iss);
    }
  }
  if (static_cast<int>(msgs.size()) > max_messages) {
    msgs.erase(msgs.begin(), msgs.end() - max_messages);
  }
  return msgs;
}

std::string CodexEngine::DetectSessionModel(const std::string& session_id) {
  if (!session_id.empty()) {
    std::string path = FindSessionFileByPrefix(HomeDir() + "/.codex/sessions", session_id, ".jsonl");
    if (!path.empty()) {
      std::ifstream in(path);
      std::string m = CodexModelResolver::ExtractSessionModelFromStream(in, 400);
      if (!m.empty()) return m;
    } else {
      std::string zpath =
          FindSessionFileByPrefix(HomeDir() + "/.codex/sessions", session_id, ".jsonl.zst");
      if (!zpath.empty()) {
        auto r = RunCommand(ShellQuote(FindZstdBin()) + " -dc " + ShellQuote(zpath), "", 5000);
        std::istringstream iss(r.stdout_text);
        std::string m = CodexModelResolver::ExtractSessionModelFromStream(iss, 400);
        if (!m.empty()) return m;
      }
    }
  }
  return CodexModelResolver::ReadConfigModel(HomeDir() + "/.codex");
}

ActionResult CodexEngine::CreateSession(const std::string& cwd,
                                        const std::string& prompt,
                                        const std::string& /*title*/,
                                        const std::string& project_id,
                                        const ToolProgressFn& /*on_progress*/,
                                        const SessionOptions& options) {
  ActionResult res;
  res.tool_id = Id();
  res.mode = "cli_native";
  std::string cmd_bin = FindCodexCommand();
  if (cmd_bin.empty()) {
    res.error_code = "TOOL_NOT_READY";
    res.error_message = "未找到 codex CLI";
    res.fix_hint = "执行: npm i -g @openai/codex";
    return res;
  }
  std::string effective_cwd;
  std::string dir_err;
  if (!JsonlMirrorStore::EnsureWorkspaceDir(cwd, &effective_cwd, &dir_err)) {
    res.error_code = "WORKDIR_CREATE_FAILED";
    res.error_message = dir_err;
    res.fix_hint = "请检查目录路径与读写权限后重试";
    return res;
  }
  std::string perm_flag = (options.permission_mode == "plan") ? " -s read-only" : "";
  std::string img_flags = CodexModelResolver::BuildImageFlags(options.image_paths);
  auto run_exec = [&](const std::string& mflag) {
    std::string cmd = SystemProxyEnvPrefix() + cmd_bin + " exec" + img_flags +
                      " --skip-git-repo-check --json" + perm_flag + mflag + " " +
                      ShellQuote(prompt);
    return RunCommand(cmd, effective_cwd, 180000);
  };
  auto fb = CodexModelResolver::RunWithFallback(HomeDir() + "/.codex", options.model, run_exec);
  const auto& r = fb.exec;
  res.session_id = ExtractJsonStringField(r.stdout_text, "thread_id");
  std::string msg = CodexModelResolver::ExtractExecReply(r.stdout_text);
  if (r.exit_code == 0 && !res.session_id.empty()) {
    SyncCodexProjectForThread(cmd_bin, HomeDir() + "/.codex", effective_cwd, res.session_id,
                              project_id);
    if (msg.empty()) {
      auto hist = ReadSession(res.session_id, 20);
      for (auto it = hist.rbegin(); it != hist.rend(); ++it) {
        if (it->role == "assistant" && !Trim(it->text).empty()) {
          msg = it->text;
          break;
        }
      }
    }
    res.ok = true;
    res.reply_text = msg.empty() ? "Codex 已完成执行（可在会话中刷新查看详情）" : msg;
    return res;
  }
  res.error_code = r.timed_out ? "EXEC_TIMEOUT" : "EXEC_FAILED";
  res.error_message = r.timed_out ? "Codex 执行超时（超过 180 秒，请稍后重试）"
                                  : FormatCodexError(r.stdout_text, r.stderr_text);
  return res;
}

namespace {

ActionResult RunCodexExecResume(const std::string& cmd_bin, const std::string& codex_dir,
                                const std::string& sid, const std::string& cwd,
                                const std::string& prompt, const SessionOptions& options,
                                bool* hit_conflict) {
  std::string perm_flag = (options.permission_mode == "plan") ? " -s read-only" : "";
  std::string img_flags = CodexModelResolver::BuildImageFlags(options.image_paths);
  auto run_resume = [&](const std::string& mflag) {
    return RunCommand(SystemProxyEnvPrefix() + cmd_bin + " exec" + perm_flag + " resume" +
                          img_flags + " --skip-git-repo-check --json" + mflag + " " +
                          ShellQuote(sid) + " " + ShellQuote(prompt),
                      cwd, 180000);
  };
  const auto& r = CodexModelResolver::RunWithFallback(codex_dir, options.model, run_resume).exec;
  if (r.exit_code == 0) {
    std::string msg = CodexModelResolver::ExtractExecReply(r.stdout_text);
    return {true, "codex", sid, "cli_native",
            msg.empty() ? "Codex 已完成执行（可在会话中刷新查看详情）" : msg, "", "", ""};
  }
  if (hit_conflict && CodexModelResolver::IsThreadStoreConflict(r.stdout_text, r.stderr_text)) {
    *hit_conflict = true;
  }
  return {false, "codex", sid, "cli_native", "",
          r.timed_out ? "RESUME_TIMEOUT" : "RESUME_FAILED",
          r.timed_out ? "Codex 执行超时（超过 180 秒，请稍后重试）"
                      : CodexEngine::FormatCodexError(r.stdout_text, r.stderr_text),
          ""};
}

ActionResult RunCodexDesktopQueue(const std::string& cmd_bin, const std::string& sid,
                                  const std::string& cwd, const std::string& prompt,
                                  bool thread_locked, bool* fallback_exec) {
  auto r = RunCommand(cmd_bin + " queue --thread " + ShellQuote(sid) + " --message " +
                          ShellQuote(prompt) + " --resume",
                      cwd, 15000);
  if (r.exit_code == 0) {
    if (!thread_locked &&
        CodexModelResolver::IsQueueResumeUnavailable(r.stdout_text, r.stderr_text)) {
      if (fallback_exec) *fallback_exec = true;
      return {false, "codex", sid, "desktop_live", "", "QUEUE_RESUME_UNAVAILABLE", "", ""};
    }
    return {true, "codex", sid, "desktop_live", "已将消息加入 Codex 桌面端队列，等待回复中...",
            "", "", ""};
  }
  if (fallback_exec &&
      CodexModelResolver::IsQueueSubcommandUnsupported(r.stdout_text, r.stderr_text)) {
    *fallback_exec = true;
  }
  return {false, "codex", sid, "desktop_live", "", "QUEUE_FAILED",
          CodexEngine::FormatCodexError(r.stdout_text, r.stderr_text), ""};
}

}  // namespace

ActionResult CodexEngine::SendMessage(const std::string& session_id,
                                      const std::string& cwd,
                                      const std::string& prompt,
                                      const std::string& mode_override,
                                      const ToolProgressFn& /*on_progress*/,
                                      const SessionOptions& options) {
  std::string cmd_bin = FindCodexCommand();
  if (cmd_bin.empty()) {
    return {false, Id(), session_id, "", "", "TOOL_NOT_READY", "未找到 codex CLI", ""};
  }
  std::string codex_dir = HomeDir() + "/.codex";
  std::string eff_cwd = JsonlMirrorStore::ResolveWorkspaceDir(cwd);
  if (mode_override == "exec") {
    return RunCodexExecResume(cmd_bin, codex_dir, session_id, eff_cwd, prompt, options, nullptr);
  }
  const bool daemon_running = CodexModelResolver::IsLocalDaemonRunning(codex_dir);
  const bool thread_locked = CodexModelResolver::IsThreadWriterLocked(codex_dir, session_id);
  if (options.image_paths.empty() && CodexModelResolver::ShouldPreferDesktopQueue(
          daemon_running, thread_locked, options.model, options.permission_mode)) {
    bool fallback_exec = false;
    ActionResult qr =
        RunCodexDesktopQueue(cmd_bin, session_id, eff_cwd, prompt, thread_locked, &fallback_exec);
    if (qr.ok || !fallback_exec) return qr;
    return RunCodexExecResume(cmd_bin, codex_dir, session_id, eff_cwd, prompt, options, nullptr);
  }
  bool hit_conflict = false;
  ActionResult er =
      RunCodexExecResume(cmd_bin, codex_dir, session_id, eff_cwd, prompt, options, &hit_conflict);
  if (er.ok || !hit_conflict) return er;
  return RunCodexDesktopQueue(cmd_bin, session_id, eff_cwd, prompt, true, nullptr);
}

ActionResult CodexEngine::DeleteSession(const std::string& session_id) {
  ActionResult res;
  res.tool_id = Id();
  res.session_id = session_id;
  std::string trash_dir = HomeDir() + "/.agent-pocket/trash/codex";
  std::error_code ec;
  fs::create_directories(trash_dir, ec);
  std::string p = FindSessionFileByPrefix(HomeDir() + "/.codex/sessions", session_id, ".jsonl");
  if (p.empty()) p = FindSessionFileByPrefix(HomeDir() + "/.codex/sessions", session_id, ".jsonl.zst");
  if (!p.empty()) fs::rename(p, trash_dir + "/" + fs::path(p).filename().string(), ec);
  res.ok = true;
  res.mode = "soft_delete";
  res.reply_text = "已移入回收站 (~/.agent-pocket/trash/codex)";
  return res;
}

PendingInteraction CodexEngine::DetectPendingQuestion(const std::string& session_id) {
  PendingInteraction out;
  std::string codex_dir = HomeDir() + "/.codex/sessions";
  if (session_id.empty() || !PathExists(codex_dir)) return out;

  std::string newest_path;
  int64_t newest_mt = -1;
  std::error_code ec;
  for (const auto& entry : fs::recursive_directory_iterator(
           codex_dir, fs::directory_options::skip_permission_denied, ec)) {
    if (!entry.is_regular_file(ec)) continue;
    std::string fn = entry.path().filename().string();
    if (fn.size() < 6 || fn.compare(fn.size() - 6, 6, ".jsonl") != 0) continue;
    if (fn.find(session_id) == std::string::npos) continue;
    int64_t mt = FileMtimeMs(entry.path().string());
    if (mt > newest_mt) {
      newest_mt = mt;
      newest_path = entry.path().string();
    }
  }
  if (newest_path.empty()) return out;

  nlohmann::json pending_call;
  bool has_pending = false;
  std::set<std::string> answered_ids;
  std::ifstream in(newest_path);
  std::string line;
  while (std::getline(in, line)) {
    nlohmann::json d;
    if (!ParseJsonText(line, &d) || !d.is_object()) continue;
    if (JsonString(d, "type") != "response_item") continue;
    if (!d.contains("payload") || !d["payload"].is_object()) continue;
    const auto& pl = d["payload"];
    std::string ptype = JsonString(pl, "type");
    std::string pname = JsonString(pl, "name");
    if (ptype == "function_call" &&
        (pname == "request_user_input" || pname == "request_user_input_async")) {
      pending_call = pl;
      has_pending = true;
    } else if (ptype == "function_call_output") {
      std::string cid = JsonString(pl, "call_id");
      if (!cid.empty()) answered_ids.insert(cid);
    }
  }
  std::string call_id = has_pending ? JsonString(pending_call, "call_id") : "";
  if (!has_pending || answered_ids.count(call_id) > 0) return out;

  nlohmann::json args = nlohmann::json::object();
  if (pending_call.contains("arguments")) {
    if (pending_call["arguments"].is_string()) {
      ParseJsonText(pending_call["arguments"].get<std::string>(), &args);
    } else if (pending_call["arguments"].is_object()) {
      args = pending_call["arguments"];
    }
  }
  nlohmann::json norm_qs = nlohmann::json::array();
  if (args.is_object() && args.contains("questions") && args["questions"].is_array()) {
    for (const auto& item : args["questions"]) {
      if (!item.is_object()) continue;
      std::string qtext = JsonString(item, "question");
      if (qtext.empty()) qtext = JsonString(item, "title");
      if (qtext.empty()) qtext = JsonString(item, "header", "请选择一项");
      nlohmann::json opts = nlohmann::json::array();
      if (item.contains("options") && item["options"].is_array()) {
        for (const auto& o : item["options"]) {
          if (o.is_object()) {
            std::string label = Trim(JsonString(o, "label"));
            if (label.empty()) label = Trim(JsonString(o, "title"));
            if (label.empty()) label = Trim(JsonString(o, "value"));
            std::string desc = Trim(JsonString(o, "description"));
            if (!label.empty()) opts.push_back(desc.empty() ? label : (label + " — " + desc));
          } else if (o.is_string()) {
            std::string s = Trim(o.get<std::string>());
            if (!s.empty()) opts.push_back(s);
          }
        }
      }
      bool multi = JsonBool(item, "is_multi_select") || JsonBool(item, "multi_select");
      norm_qs.push_back({{"question", qtext}, {"options", opts}, {"is_multi_select", multi}});
    }
  }
  if (!norm_qs.empty()) {
    out.found = true;
    out.can_reply_remotely = true;
    out.data_json = nlohmann::json({{"call_id", call_id}, {"questions", norm_qs}}).dump();
  }
  return out;
}

}  // namespace agent_pocket
