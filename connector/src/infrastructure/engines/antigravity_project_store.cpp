#include "infrastructure/engines/antigravity_project_store.hpp"

#include "infrastructure/storage/json_sqlite_helpers.hpp"
#include "shell_util.hpp"

#include <algorithm>
#include <cctype>
#include <chrono>
#include <filesystem>
#include <mutex>
#include <vector>

namespace fs = std::filesystem;

namespace agent_pocket::agy_projects {

namespace {

std::string ProjectsConfigDir() {
  return HomeDir() + "/.gemini/config/projects";
}

bool IsDriveLetterPrefix(const std::string& s, size_t offset) {
  return s.size() > offset + 1 &&
         std::isalpha(static_cast<unsigned char>(s[offset])) &&
         s[offset + 1] == ':';
}

}  // namespace

bool SameDirectoryPath(const std::string& a, const std::string& b) {
  std::string na = NormalizeDirectoryPath(a);
  std::string nb = NormalizeDirectoryPath(b);
  if (na.empty() || nb.empty()) return false;
#ifdef _WIN32
  std::replace(na.begin(), na.end(), '\\', '/');
  std::replace(nb.begin(), nb.end(), '\\', '/');
  std::transform(na.begin(), na.end(), na.begin(),
                 [](unsigned char c) { return static_cast<char>(std::tolower(c)); });
  std::transform(nb.begin(), nb.end(), nb.begin(),
                 [](unsigned char c) { return static_cast<char>(std::tolower(c)); });
#endif
  return na == nb;
}

std::string ExtractFirstResourceFolderUri(const nlohmann::json& doc) {
  if (!doc.contains("projectResources") || !doc["projectResources"].is_object()) return "";
  const auto& pr = doc["projectResources"];
  if (!pr.contains("resources") || !pr["resources"].is_array()) return "";
  for (const auto& item : pr["resources"]) {
    if (!item.is_object()) continue;
    std::string uri = JsonString(item, "folderUri");
    if (uri.empty() && item.contains("gitFolder") && item["gitFolder"].is_object()) {
      uri = JsonString(item["gitFolder"], "folderUri");
    }
    if (!uri.empty()) return uri;
  }
  return "";
}

std::string UrlDecodePath(const std::string& in) {
  std::string out;
  out.reserve(in.size());
  for (size_t i = 0; i < in.size(); ++i) {
    if (in[i] == '%' && i + 2 < in.size() &&
        std::isxdigit(static_cast<unsigned char>(in[i + 1])) &&
        std::isxdigit(static_cast<unsigned char>(in[i + 2]))) {
      int hi = std::isdigit(static_cast<unsigned char>(in[i + 1]))
                   ? (in[i + 1] - '0')
                   : (std::tolower(static_cast<unsigned char>(in[i + 1])) - 'a' + 10);
      int lo = std::isdigit(static_cast<unsigned char>(in[i + 2]))
                   ? (in[i + 2] - '0')
                   : (std::tolower(static_cast<unsigned char>(in[i + 2])) - 'a' + 10);
      out.push_back(static_cast<char>((hi << 4) | lo));
      i += 2;
    } else {
      out.push_back(in[i]);
    }
  }
  return out;
}

std::string PathToFileUri(const std::string& abs_path) {
  std::string p = StripTrailingSlash(Trim(abs_path));
  if (p.empty()) return "";
  std::replace(p.begin(), p.end(), '\\', '/');

  bool is_win_drive = IsDriveLetterPrefix(p, 0);
  if (!is_win_drive && p[0] != '/') return "";

  static constexpr char kHex[] = "0123456789ABCDEF";
  std::string encoded;
  encoded.reserve(p.size() + 16);
  for (size_t i = 0; i < p.size(); ++i) {
    unsigned char ch = static_cast<unsigned char>(p[i]);
    bool unreserved = std::isalnum(ch) || ch == '-' || ch == '.' || ch == '_' ||
                      ch == '~' || ch == '/';
    bool keep_drive_colon = is_win_drive && i == 1 && ch == ':';
    if (unreserved || keep_drive_colon) {
      encoded.push_back(static_cast<char>(ch));
    } else {
      encoded.push_back('%');
      encoded.push_back(kHex[(ch >> 4) & 0x0F]);
      encoded.push_back(kHex[ch & 0x0F]);
    }
  }
  return (is_win_drive ? "file:///" : "file://") + encoded;
}

std::string FileUriToPath(const std::string& uri) {
  std::string s = Trim(uri);
  if (s.rfind("file://", 0) == 0) {
    s = s.substr(7);
  }
  if (!s.empty() && s[0] == '/' && IsDriveLetterPrefix(s, 1)) {
    s = s.substr(1);
  }
  return StripTrailingSlash(UrlDecodePath(s));
}

std::string NormalizeDirectoryPath(const std::string& raw_path) {
  std::string p = Trim(raw_path);
  if (p.empty()) return "";
  if (p == "~") {
    p = HomeDir();
  } else if (p.rfind("~/", 0) == 0 || p.rfind("~\\", 0) == 0) {
    p = HomeDir() + "/" + p.substr(2);
  }
  std::error_code ec;
  fs::path fp(p);
  if (fs::exists(fp, ec)) {
    fs::path canon = fs::weakly_canonical(fp, ec);
    if (!ec && !canon.empty()) {
      p = canon.string();
    }
  }
  return StripTrailingSlash(p);
}

std::vector<ProjectSummary> LoadConfiguredProjects(const std::string& tool_id) {
  struct TimedProject {
    int64_t mtime_ms = 0;
    ProjectSummary summary;
  };
  std::vector<TimedProject> rows;
  std::string dir = ProjectsConfigDir();
  std::error_code ec;
  if (!fs::is_directory(dir, ec)) return {};

  for (const auto& entry : fs::directory_iterator(
           dir, fs::directory_options::skip_permission_denied, ec)) {
    if (!entry.is_regular_file(ec)) continue;
    if (entry.path().extension() != ".json") continue;

    nlohmann::json doc;
    if (!LoadJsonFile(entry.path().string(), &doc) || !doc.is_object()) continue;
    if (doc.contains("sidecar") && doc["sidecar"].is_object()) continue;
    if (JsonBool(doc, "isWorkspaceOnly", false)) continue;
    if (JsonBool(doc, "archived", false)) continue;

    std::string uri = ExtractFirstResourceFolderUri(doc);
    if (uri.empty()) continue;
    std::string path = FileUriToPath(uri);
    if (path.empty()) continue;

    std::string id = Trim(JsonString(doc, "id"));
    if (id.empty()) id = entry.path().stem().string();
    std::string name = Trim(JsonString(doc, "name"));
    if (name.empty()) name = BasenameOfPath(path);
    if (name.empty()) name = id.substr(0, 8);

    ProjectSummary ps;
    ps.tool_id = tool_id;
    ps.id = std::move(id);
    ps.name = SanitizeInlineText(name);
    ps.path = SanitizeInlineText(path);
    rows.push_back({FileMtimeMs(entry.path().string()), std::move(ps)});
  }

  std::sort(rows.begin(), rows.end(), [](const TimedProject& a, const TimedProject& b) {
    if (a.mtime_ms != b.mtime_ms) return a.mtime_ms > b.mtime_ms;
    return a.summary.name < b.summary.name;
  });

  std::vector<ProjectSummary> out;
  out.reserve(rows.size());
  for (auto& r : rows) out.push_back(std::move(r.summary));
  return out;
}

namespace {

std::string StatStamp(const std::string& p) {
  std::error_code ec;
  fs::path fp(p);
  auto t = fs::last_write_time(fp, ec);
  if (ec) return "0:0";
  uintmax_t sz = fs::is_regular_file(fp, ec) && !ec ? fs::file_size(fp, ec) : 0;
  return std::to_string(static_cast<int64_t>(t.time_since_epoch().count())) + ":" +
         std::to_string(ec ? 0ULL : static_cast<unsigned long long>(sz));
}

}  // namespace

ProjectLookup LoadProjectLookup() {
  const std::string db_path = HomeDir() + "/.gemini/antigravity/conversation_summaries.db";
  const std::string cache_path =
      HomeDir() + "/.gemini/antigravity/plugin_data/agy-powertools/db-events-cache.json";
  const std::string stamp =
      StatStamp(ProjectsConfigDir()) + "|" + StatStamp(db_path) + "|" +
      StatStamp(db_path + "-wal") + "|" + StatStamp(cache_path);

  static std::mutex lookup_mu;
  static std::string cached_stamp;
  static std::chrono::steady_clock::time_point cached_at{};
  static ProjectLookup cached_lookup;
  {
    std::lock_guard<std::mutex> g(lookup_mu);
    auto now = std::chrono::steady_clock::now();
    if (!cached_stamp.empty() &&
        (cached_stamp == stamp || (now - cached_at) < std::chrono::seconds(10))) {
      return cached_lookup;
    }
  }

  ProjectLookup lk;
  for (const auto& p : LoadConfiguredProjects()) {
    if (!p.id.empty() && !p.path.empty()) {
      lk.pid_info[p.id] = {p.name, p.path};
    }
  }

  SqliteReadOnlyDb db;
  if (db.Open(db_path)) {
    db.ForEachRow(
        "SELECT conversation_id, project_id, workspace_uris FROM conversation_summaries "
        "WHERE workspace_uris != '' AND workspace_uris != '[]' "
        "ORDER BY last_modified_time DESC",
        {}, [&](sqlite3_stmt* stmt) {
          std::string cid = SqliteReadOnlyDb::ColText(stmt, 0);
          std::string pid = SqliteReadOnlyDb::ColText(stmt, 1);
          nlohmann::json uris;
          if (!ParseJsonText(SqliteReadOnlyDb::ColText(stmt, 2), &uris) ||
              !uris.is_array() || uris.empty() || !uris[0].is_string()) {
            return;
          }
          std::string p = FileUriToPath(uris[0].get<std::string>());
          if (p.empty()) return;
          auto entry = std::make_pair(BasenameOfPath(p), p);
          if (!pid.empty() && lk.pid_info.count(pid) == 0) lk.pid_info[pid] = entry;
          if (!cid.empty() && lk.conv_info.count(cid) == 0) lk.conv_info[cid] = entry;
        });
  }

  nlohmann::json cache;
  if (LoadJsonFile(cache_path, &cache) &&
      cache.is_object() && cache.contains("files") && cache["files"].is_object()) {
    for (const auto& [_, fobj] : cache["files"].items()) {
      if (!fobj.is_object() || !fobj.contains("events") || !fobj["events"].is_array()) continue;
      for (const auto& ev : fobj["events"]) {
        if (!ev.is_object()) continue;
        std::string cid = JsonString(ev, "conversationId");
        std::string ppath = StripTrailingSlash(JsonString(ev, "projectPath"));
        if (!cid.empty() && !ppath.empty() && lk.conv_info.count(cid) == 0) {
          lk.conv_info[cid] = {JsonString(ev, "projectName"), ppath};
        }
      }
    }
  }
  {
    std::lock_guard<std::mutex> g(lookup_mu);
    cached_stamp = stamp;
    cached_at = std::chrono::steady_clock::now();
    cached_lookup = lk;
  }
  return lk;
}

}  // namespace agent_pocket::agy_projects
