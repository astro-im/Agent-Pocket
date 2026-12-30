#include "infrastructure/engines/opencode_store.hpp"

#include "infrastructure/os/engine_helpers.hpp"
#include "infrastructure/storage/json_sqlite_helpers.hpp"
#include "infrastructure/storage/jsonl_mirror_store.hpp"
#include "shell_util.hpp"

#include <algorithm>
#include <filesystem>
#include <fstream>
#include <map>
#include <mutex>
#include <set>

namespace fs = std::filesystem;

namespace agent_pocket {

namespace {

int64_t NormalizeEpochMs(double ts) {
  if (ts <= 0) return 0;
  return ts < 1e11 ? static_cast<int64_t>(ts * 1000.0) : static_cast<int64_t>(ts);
}

std::set<std::string> LoadDeletedOpenCodeIds(const std::string& tool_id) {
  std::set<std::string> deleted_ids;
  std::error_code ec;
  fs::path trash_dir(JsonlMirrorStore::TrashDir(tool_id));
  if (!fs::is_directory(trash_dir, ec)) return deleted_ids;
  for (const auto& entry : fs::directory_iterator(trash_dir, ec)) {
    std::string fn = entry.path().filename().string();
    if (fn.size() > 8 && fn.compare(fn.size() - 8, 8, ".deleted") == 0) {
      deleted_ids.insert(fn.substr(0, fn.size() - 8));
    } else if (fn.size() > 6 && fn.compare(fn.size() - 6, 6, ".jsonl") == 0) {
      deleted_ids.insert(fn.substr(0, fn.size() - 6));
    }
  }
  return deleted_ids;
}

}  // namespace

std::string FindOpenCodeDbPath() {
  std::vector<std::string> candidates;
  std::string xdg_data = GetEnvString("XDG_DATA_HOME");
  if (!xdg_data.empty()) candidates.push_back(xdg_data + "/opencode/opencode.db");
  std::string home = HomeDir();
#ifdef _WIN32
  std::string local_app = GetEnvString("LOCALAPPDATA");
  std::string app_data = GetEnvString("APPDATA");
  if (!local_app.empty()) candidates.push_back(local_app + "\\opencode\\opencode.db");
  if (!app_data.empty()) candidates.push_back(app_data + "\\opencode\\opencode.db");
  if (!home.empty()) candidates.push_back(home + "\\.local\\share\\opencode\\opencode.db");
#else
  if (!home.empty()) candidates.push_back(home + "/.local/share/opencode/opencode.db");
#endif
  for (const auto& p : candidates) {
    if (PathExists(p)) return p;
  }
  return candidates.empty() ? std::string() : candidates.back();
}

std::string FormatOpenCodeModelJson(const std::string& raw_model_json) {
  std::string trimmed = Trim(raw_model_json);
  if (trimmed.empty()) return "";
  if (trimmed.front() != '{') return SanitizeInlineText(trimmed);
  nlohmann::json d;
  if (!ParseJsonText(trimmed, &d) || !d.is_object()) return "";
  std::string provider = JsonString(d, "providerID", JsonString(d, "provider"));
  std::string id = JsonString(d, "id", JsonString(d, "modelID"));
  if (!provider.empty() && !id.empty()) return SanitizeInlineText(provider + "/" + id);
  return SanitizeInlineText(id);
}

bool HasStoredOpenCodeCredentials() {
  std::string db_path = FindOpenCodeDbPath();
  if (!db_path.empty() && PathExists(db_path)) {
    SqliteReadOnlyDb db;
    if (db.Open(db_path)) {
      if (db.QueryInt64("SELECT COUNT(*) FROM credential WHERE COALESCE(active, 1) != 0") > 0 ||
          db.QueryInt64("SELECT COUNT(*) FROM account") > 0 ||
          db.QueryInt64("SELECT COUNT(*) FROM control_account WHERE COALESCE(active, 1) != 0") > 0) {
        return true;
      }
    }
  }
  std::string home = HomeDir();
  std::vector<std::string> auth_files = {home + "/.local/share/opencode/auth.json"};
#ifdef _WIN32
  std::string local_app = GetEnvString("LOCALAPPDATA");
  if (!local_app.empty()) auth_files.push_back(local_app + "\\opencode\\auth.json");
#endif
  for (const auto& auth_fp : auth_files) {
    nlohmann::json d;
    if (PathExists(auth_fp) && LoadJsonFile(auth_fp, &d) && d.is_object() && !d.empty()) {
      return true;
    }
  }
  nlohmann::json cfg;
  std::string cfg_fp = home + "/.config/opencode/opencode.json";
  return PathExists(cfg_fp) && LoadJsonFile(cfg_fp, &cfg) && cfg.is_object() &&
         cfg.contains("provider") && cfg["provider"].is_object() && !cfg["provider"].empty();
}

int CountActiveOpenCodeSessions(const std::string& db_path) {
  if (db_path.empty() || !PathExists(db_path)) return 0;
  std::string trash_dir = JsonlMirrorStore::TrashDir("opencode");
  int64_t sig = FileMtimeSignature(db_path) ^ (FileMtimeSignature(db_path + "-wal") * 31) ^
                (FileMtimeSignature(trash_dir) * 131);
  static std::mutex cnt_mu;
  static int64_t cached_sig = -2;
  static int cached_cnt = 0;
  {
    std::lock_guard<std::mutex> lk(cnt_mu);
    if (sig == cached_sig) return cached_cnt;
  }
  auto deleted = LoadDeletedOpenCodeIds("opencode");
  int count = 0;
  SqliteReadOnlyDb db;
  if (db.Open(db_path)) {
    auto count_row = [&](sqlite3_stmt* stmt) {
      std::string sid = Trim(SqliteReadOnlyDb::ColText(stmt, 0));
      if (!sid.empty() && deleted.count(sid) == 0) ++count;
    };
    if (!db.ForEachRow(
            "SELECT id FROM session_v2 WHERE time_archived IS NULL AND (parent_id IS NULL OR parent_id = '')",
            {}, count_row)) {
      db.ForEachRow(
          "SELECT id FROM session WHERE time_archived IS NULL AND (parent_id IS NULL OR parent_id = '')",
          {}, count_row);
    }
  }
  std::lock_guard<std::mutex> lk(cnt_mu);
  cached_sig = sig;
  cached_cnt = count;
  return count;
}

std::vector<ProjectSummary> ListOpenCodeProjects(const std::string& tool_id) {
  std::map<std::string, int64_t> seen;
  std::error_code ec;
  auto add_dir = [&](const std::string& p, double ts) {
    std::string wp = StripTrailingSlash(Trim(p));
    if (wp.empty() || wp == "/" || !fs::is_directory(fs::path(wp), ec)) return;
    int64_t ms = NormalizeEpochMs(ts);
    auto it = seen.find(wp);
    if (it == seen.end() || ms > it->second) seen[wp] = ms;
  };

  std::string db_path = FindOpenCodeDbPath();
  SqliteReadOnlyDb db;
  if (!db_path.empty() && PathExists(db_path) && db.Open(db_path)) {
    auto row_cb = [&](sqlite3_stmt* stmt) {
      add_dir(SqliteReadOnlyDb::ColText(stmt, 0), SqliteReadOnlyDb::ColDouble(stmt, 1));
    };
    db.ForEachRow(
        "SELECT worktree, COALESCE(time_updated, time_created, 0) FROM project "
        "WHERE time_archived IS NULL AND worktree IS NOT NULL",
        {}, row_cb);
    if (!db.ForEachRow(
            "SELECT directory, COALESCE(time_updated, time_created, 0) FROM session_v2 "
            "WHERE time_archived IS NULL AND directory IS NOT NULL",
            {}, row_cb)) {
      db.ForEachRow(
          "SELECT directory, COALESCE(time_updated, time_created, 0) FROM session "
          "WHERE time_archived IS NULL AND directory IS NOT NULL",
          {}, row_cb);
    }
  }
  for (const auto& [wp, ts] : JsonlMirrorStore::ListMirroredWorkspaces(tool_id)) {
    auto it = seen.find(wp);
    if (it == seen.end() || ts > it->second) seen[wp] = ts;
  }

  std::vector<std::pair<std::string, int64_t>> sorted(seen.begin(), seen.end());
  std::sort(sorted.begin(), sorted.end(),
            [](const auto& a, const auto& b) { return a.second > b.second; });
  std::vector<ProjectSummary> out;
  for (size_t i = 0; i < sorted.size() && i < 100; ++i) {
    out.push_back({tool_id, sorted[i].first, SanitizeInlineText(BasenameOfPath(sorted[i].first)),
                   sorted[i].first});
  }
  return out;
}

std::vector<SessionSummary> ListOpenCodeSessions(const std::string& tool_id, int limit) {
  std::string db_path = FindOpenCodeDbPath();
  std::string mirror_dir_str = JsonlMirrorStore::MirrorDir(tool_id);
  std::string trash_dir_str = JsonlMirrorStore::TrashDir(tool_id);
  int64_t sig = FileMtimeSignature(db_path) ^ (FileMtimeSignature(db_path + "-wal") * 31) ^
                (FileMtimeSignature(mirror_dir_str) * 131) ^
                (FileMtimeSignature(trash_dir_str) * 257);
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

  auto deleted_ids = LoadDeletedOpenCodeIds(tool_id);
  struct Row {
    int64_t upd_ms = 0;
    SessionSummary summary;
  };
  std::map<std::string, Row> by_sid;
  int64_t now_ms = JsonlMirrorStore::NowMs();

  SqliteReadOnlyDb db;
  if (!db_path.empty() && PathExists(db_path) && db.Open(db_path)) {
    bool ok_v2 = db.ForEachRow(
        "SELECT id, COALESCE(title,''), COALESCE(directory,''), "
        "COALESCE(time_updated, time_created, 0), COALESCE(model,''), "
        "COALESCE(time_busy, 0), COALESCE(time_idle, 0) "
        "FROM session_v2 WHERE time_archived IS NULL AND (parent_id IS NULL OR parent_id = '')",
        {}, [&](sqlite3_stmt* stmt) {
          std::string sid = Trim(SqliteReadOnlyDb::ColText(stmt, 0));
          if (sid.empty() || deleted_ids.count(sid) > 0) return;
          std::string custom = LoadCustomSessionTitle(tool_id, sid);
          std::string title = !custom.empty() ? custom : SanitizeInlineText(SqliteReadOnlyDb::ColText(stmt, 1));
          std::string cwd = StripTrailingSlash(SanitizeInlineText(SqliteReadOnlyDb::ColText(stmt, 2)));
          int64_t ms = NormalizeEpochMs(SqliteReadOnlyDb::ColDouble(stmt, 3));
          std::string model = FormatOpenCodeModelJson(SqliteReadOnlyDb::ColText(stmt, 4));
          int64_t busy = SqliteReadOnlyDb::ColInt64(stmt, 5);
          int64_t idle = SqliteReadOnlyDb::ColInt64(stmt, 6);
          bool running = busy > idle && (now_ms - busy) < 30LL * 60 * 1000;
          by_sid[sid] = {ms, {tool_id, sid, title.empty() ? sid : title, cwd,
                              FormatEpochIsoUtc(static_cast<double>(ms)),
                              running ? "RUN_STATE_RUNNING" : "completed", model}};
        });
    if (!ok_v2) {
      db.ForEachRow(
          "SELECT id, COALESCE(title,''), COALESCE(directory,''), COALESCE(time_updated, time_created, 0) "
          "FROM session WHERE time_archived IS NULL AND (parent_id IS NULL OR parent_id = '')",
          {}, [&](sqlite3_stmt* stmt) {
            std::string sid = Trim(SqliteReadOnlyDb::ColText(stmt, 0));
            if (sid.empty() || deleted_ids.count(sid) > 0) return;
            std::string custom = LoadCustomSessionTitle(tool_id, sid);
            std::string title = !custom.empty() ? custom : SanitizeInlineText(SqliteReadOnlyDb::ColText(stmt, 1));
            std::string cwd = StripTrailingSlash(SanitizeInlineText(SqliteReadOnlyDb::ColText(stmt, 2)));
            int64_t ms = NormalizeEpochMs(SqliteReadOnlyDb::ColDouble(stmt, 3));
            by_sid[sid] = {ms, {tool_id, sid, title.empty() ? sid : title, cwd,
                                FormatEpochIsoUtc(static_cast<double>(ms)), "completed", ""}};
          });
    }
  }

  std::error_code ec;
  fs::path mirror_dir(mirror_dir_str);
  if (fs::is_directory(mirror_dir, ec)) {
    for (const auto& entry : fs::directory_iterator(mirror_dir, ec)) {
      if (!entry.is_regular_file(ec)) continue;
      std::string fn = entry.path().filename().string();
      if (fn.size() <= 6 || fn.compare(fn.size() - 6, 6, ".jsonl") != 0) continue;
      std::string sid = fn.substr(0, fn.size() - 6);
      if (deleted_ids.count(sid) > 0 || by_sid.count(sid) > 0) continue;
      MirrorMeta meta = JsonlMirrorStore::ReadMeta(tool_id, sid);
      if (!meta.found) continue;
      int64_t ms = FileMtimeMs(entry.path().string());
      std::string custom = LoadCustomSessionTitle(tool_id, sid);
      std::string title = !custom.empty() ? custom : SanitizeInlineText(meta.title);
      by_sid[sid] = {ms, {tool_id, sid, title.empty() ? sid : title,
                          StripTrailingSlash(SanitizeInlineText(meta.cwd)),
                          FormatEpochIsoUtc(static_cast<double>(ms)), "completed", ""}};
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
  std::lock_guard<std::mutex> lk(cache_mu);
  cached_sig = sig;
  cached_limit = limit;
  cached_sessions = out;
  return out;
}

std::vector<SessionMessage> ReadOpenCodeSessionMessages(const std::string& tool_id,
                                                        const std::string& session_id,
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

  std::string db_path = FindOpenCodeDbPath();
  SqliteReadOnlyDb db;
  if (!db_path.empty() && PathExists(db_path) && db.Open(db_path)) {
    std::map<std::string, std::string> parts_by_mid;
    db.ForEachRow(
        "SELECT message_id, data FROM session_part WHERE session_id = ? AND type = 'text' ORDER BY ordinal ASC",
        {session_id}, [&](sqlite3_stmt* stmt) {
          nlohmann::json pd;
          if (!ParseJsonText(SqliteReadOnlyDb::ColText(stmt, 1), &pd) || !pd.is_object()) return;
          std::string t = JsonString(pd, "text");
          if (t.empty()) return;
          auto& slot = parts_by_mid[SqliteReadOnlyDb::ColText(stmt, 0)];
          if (!slot.empty()) slot += "\n";
          slot += t;
        });
    db.ForEachRow(
        "SELECT id, type, data FROM session_message WHERE session_id = ? ORDER BY seq ASC, time_created ASC",
        {session_id}, [&](sqlite3_stmt* stmt) {
          std::string mid = SqliteReadOnlyDb::ColText(stmt, 0);
          std::string role = SqliteReadOnlyDb::ColText(stmt, 1);
          std::string txt;
          if (role == "user") {
            nlohmann::json md;
            if (ParseJsonText(SqliteReadOnlyDb::ColText(stmt, 2), &md) && md.is_object()) {
              txt = JsonString(md, "text");
            }
          }
          if (txt.empty() && parts_by_mid.count(mid) > 0) txt = parts_by_mid[mid];
          push_msg(role, std::move(txt));
        });
  }

  if (out.empty()) {
    std::string safe_key = JsonlMirrorStore::SanitizeKey(session_id);
    fs::path mirror_fp = fs::path(JsonlMirrorStore::MirrorDir(tool_id)) / (safe_key + ".jsonl");
    std::error_code ec;
    if (fs::is_regular_file(mirror_fp, ec)) {
      std::ifstream in(mirror_fp);
      std::string line;
      while (std::getline(in, line)) {
        nlohmann::json d;
        if (ParseJsonText(line, &d) && d.is_object()) {
          push_msg(JsonString(d, "role"), JsonString(d, "text"));
        }
      }
    }
  }
  if (static_cast<int>(out.size()) > max_messages) {
    out.erase(out.begin(), out.end() - max_messages);
  }
  return out;
}

std::string DetectOpenCodeSessionModel(const std::string& session_id) {
  std::string db_path = FindOpenCodeDbPath();
  SqliteReadOnlyDb db;
  if (session_id.empty() || db_path.empty() || !PathExists(db_path) || !db.Open(db_path)) return "";
  std::string detected;
  db.ForEachRow("SELECT COALESCE(model,'') FROM session_v2 WHERE id = ? LIMIT 1", {session_id},
                [&](sqlite3_stmt* stmt) {
                  detected = FormatOpenCodeModelJson(SqliteReadOnlyDb::ColText(stmt, 0));
                });
  if (!detected.empty()) return detected;
  db.ForEachRow(
      "SELECT data FROM session_message WHERE session_id = ? AND type = 'assistant' ORDER BY seq DESC LIMIT 1",
      {session_id}, [&](sqlite3_stmt* stmt) {
        nlohmann::json md;
        if (ParseJsonText(SqliteReadOnlyDb::ColText(stmt, 0), &md) && md.is_object() &&
            md.contains("model") && md["model"].is_object()) {
          detected = FormatOpenCodeModelJson(md["model"].dump());
        }
      });
  return detected;
}

bool IsOpenCodeSessionBusy(const std::string& session_id) {
  std::string db_path = FindOpenCodeDbPath();
  SqliteReadOnlyDb db;
  if (session_id.empty() || db_path.empty() || !PathExists(db_path) || !db.Open(db_path)) {
    return false;
  }
  bool running = false;
  int64_t now_ms = JsonlMirrorStore::NowMs();
  db.ForEachRow(
      "SELECT COALESCE(time_busy, 0), COALESCE(time_idle, 0) FROM session_v2 WHERE id = ? LIMIT 1",
      {session_id}, [&](sqlite3_stmt* stmt) {
        int64_t busy = SqliteReadOnlyDb::ColInt64(stmt, 0);
        int64_t idle = SqliteReadOnlyDb::ColInt64(stmt, 1);
        running = busy > idle && (now_ms - busy) < 30LL * 60 * 1000;
      });
  return running;
}

}  // namespace agent_pocket
