#include "infrastructure/storage/jsonl_mirror_store.hpp"

#include "infrastructure/storage/json_sqlite_helpers.hpp"
#include "shell_util.hpp"

#include <algorithm>
#include <chrono>
#include <filesystem>
#include <fstream>
#include <map>
#include <set>
#include <sstream>

namespace fs = std::filesystem;

namespace agent_pocket {

int64_t JsonlMirrorStore::NowMs() {
  return std::chrono::duration_cast<std::chrono::milliseconds>(
             std::chrono::system_clock::now().time_since_epoch())
      .count();
}

std::string JsonlMirrorStore::TruncateUtf8Safe(const std::string& s, size_t max_bytes) {
  if (s.size() <= max_bytes) return s;
  size_t n = max_bytes;
  while (n > 0 && (static_cast<unsigned char>(s[n]) & 0xC0) == 0x80) --n;
  return s.substr(0, n);
}

std::string JsonlMirrorStore::MirrorDir(const std::string& tool_id) {
  return HomeDir() + "/.agent-pocket/" + tool_id + "-sessions";
}

std::string JsonlMirrorStore::TrashDir(const std::string& tool_id) {
  return HomeDir() + "/.agent-pocket/trash/" + tool_id;
}

std::string JsonlMirrorStore::SanitizeKey(const std::string& sid) {
  std::string out;
  out.reserve(sid.size());
  for (char ch : sid) {
    if ((ch >= 'a' && ch <= 'z') || (ch >= 'A' && ch <= 'Z') || (ch >= '0' && ch <= '9') ||
        ch == '-' || ch == '_') {
      out.push_back(ch);
    } else {
      out.push_back('_');
    }
  }
  return out.empty() ? "unknown" : out;
}

MirrorMeta JsonlMirrorStore::ReadMeta(const std::string& tool_id, const std::string& session_id) {
  MirrorMeta meta;
  if (session_id.empty()) return meta;
  std::string path = MirrorDir(tool_id) + "/" + SanitizeKey(session_id) + ".jsonl";
  std::ifstream in(path);
  if (!in.is_open()) return meta;
  std::string line;
  while (std::getline(in, line)) {
    if (ExtractJsonStringField(line, "type") != "meta") continue;
    meta.found = true;
    std::string csid = ExtractJsonStringField(line, "cli_sid");
    std::string cwd = ExtractJsonStringField(line, "cwd");
    std::string title = ExtractJsonStringField(line, "title");
    if (!csid.empty()) meta.cli_sid = csid;
    if (!cwd.empty()) meta.cwd = cwd;
    if (!title.empty()) meta.title = title;
    meta.is_handoff = ExtractJsonBoolField(line, "handoff", false);
  }
  return meta;
}

void JsonlMirrorStore::AppendTurn(const std::string& tool_id,
                                  const std::string& session_id,
                                  const std::string& cli_sid,
                                  const std::string& cwd,
                                  const std::string& title,
                                  bool is_handoff,
                                  const std::string& user_text,
                                  const std::string& assistant_text) {
  if (session_id.empty()) return;
  std::string dir = MirrorDir(tool_id);
  std::error_code ec;
  fs::create_directories(dir, ec);
  std::string path = dir + "/" + SanitizeKey(session_id) + ".jsonl";

  MirrorMeta prev = ReadMeta(tool_id, session_id);
  std::string final_cli_sid = cli_sid.empty() ? prev.cli_sid : cli_sid;
  std::string final_cwd = cwd.empty() ? prev.cwd : cwd;
  std::string final_title = !title.empty() ? title : prev.title;
  bool final_handoff = is_handoff || prev.is_handoff;

  std::ofstream out(path, std::ios::app);
  if (!out.is_open()) return;
  out << "{\"type\":\"meta\",\"session_id\":\"" << JsonEscape(session_id)
      << "\",\"cli_sid\":\"" << JsonEscape(final_cli_sid)
      << "\",\"cwd\":\"" << JsonEscape(final_cwd)
      << "\",\"title\":\"" << JsonEscape(final_title)
      << "\",\"handoff\":" << (final_handoff ? "true" : "false")
      << ",\"updated_at_ms\":" << NowMs() << "}\n";
  if (!Trim(user_text).empty()) {
    out << "{\"role\":\"user\",\"text\":\"" << JsonEscape(user_text)
        << "\",\"ts\":" << NowMs() << "}\n";
  }
  if (!Trim(assistant_text).empty()) {
    out << "{\"role\":\"assistant\",\"text\":\"" << JsonEscape(assistant_text)
        << "\",\"ts\":" << NowMs() << "}\n";
  }
}

ActionResult JsonlMirrorStore::SoftDelete(const std::string& tool_id,
                                          const std::string& session_id) {
  ActionResult res;
  res.tool_id = tool_id;
  res.session_id = session_id;
  std::string trash_dir = TrashDir(tool_id);
  std::error_code ec;
  fs::create_directories(trash_dir, ec);

  std::string safe_key = SanitizeKey(session_id);
  std::string mirror_p = MirrorDir(tool_id) + "/" + safe_key + ".jsonl";
  if (PathExists(mirror_p)) {
    fs::rename(mirror_p, trash_dir + "/" + safe_key + ".jsonl", ec);
  }
  std::ofstream marker(trash_dir + "/" + session_id + ".deleted");
  marker << NowMs() << "\n";

  res.ok = true;
  res.mode = "soft_delete";
  res.reply_text = "已从手机会话列表移除（本机原始会话保留）";
  return res;
}

void JsonlMirrorStore::EnqueuePendingDelete(const std::string& tool_id,
                                            const std::string& session_id) {
  if (tool_id.empty() || session_id.empty()) return;
  std::string trash_dir = TrashDir(tool_id);
  std::error_code ec;
  fs::create_directories(trash_dir, ec);
  std::string path = trash_dir + "/" + SanitizeKey(session_id) + ".pending_delete";
  std::ofstream out(path, std::ios::trunc);
  if (out.is_open()) {
    out << session_id << "\n" << NowMs() << "\n";
  }
}

std::vector<std::string> JsonlMirrorStore::ListPendingDeletes(const std::string& tool_id) {
  std::vector<std::string> out;
  if (tool_id.empty()) return out;
  std::string trash_dir = TrashDir(tool_id);
  if (!PathExists(trash_dir)) return out;
  std::error_code ec;
  const std::string suffix = ".pending_delete";
  for (const auto& entry : fs::directory_iterator(trash_dir, ec)) {
    if (!entry.is_regular_file(ec)) continue;
    std::string fn = entry.path().filename().string();
    if (fn.size() <= suffix.size() ||
        fn.compare(fn.size() - suffix.size(), suffix.size(), suffix) != 0) {
      continue;
    }
    std::string sid;
    std::ifstream in(entry.path());
    if (in.is_open()) std::getline(in, sid);
    sid = Trim(sid);
    if (sid.empty()) sid = fn.substr(0, fn.size() - suffix.size());
    if (!sid.empty()) out.push_back(std::move(sid));
  }
  return out;
}

void JsonlMirrorStore::RemovePendingDelete(const std::string& tool_id,
                                           const std::string& session_id) {
  if (tool_id.empty() || session_id.empty()) return;
  std::error_code ec;
  std::string path = TrashDir(tool_id) + "/" + SanitizeKey(session_id) + ".pending_delete";
  fs::remove(path, ec);
}

std::vector<ProjectSummary> JsonlMirrorStore::ParseProjectTsv(const std::string& tool_id,
                                                              const std::string& stdout_text) {
  std::vector<ProjectSummary> out;
  std::istringstream iss(stdout_text);
  std::string line;
  while (std::getline(iss, line)) {
    if (line.empty()) continue;
    size_t p1 = line.find('\t');
    if (p1 == std::string::npos) continue;
    size_t p2 = line.find('\t', p1 + 1);
    if (p2 == std::string::npos) continue;
    ProjectSummary ps;
    ps.tool_id = tool_id;
    ps.id = line.substr(0, p1);
    ps.name = line.substr(p1 + 1, p2 - p1 - 1);
    ps.path = line.substr(p2 + 1);
    if (!ps.id.empty() || !ps.path.empty()) out.push_back(std::move(ps));
  }
  return out;
}

std::vector<SessionSummary> JsonlMirrorStore::ParseSessionTsv(const std::string& tool_id,
                                                              const std::string& stdout_text) {
  std::vector<SessionSummary> out;
  std::istringstream iss(stdout_text);
  std::string line;
  while (std::getline(iss, line)) {
    if (line.empty()) continue;
    std::vector<std::string> cols;
    size_t start = 0;
    while (true) {
      size_t tab = line.find('\t', start);
      if (tab == std::string::npos) {
        cols.push_back(line.substr(start));
        break;
      }
      cols.push_back(line.substr(start, tab - start));
      start = tab + 1;
    }
    if (cols.size() >= 5 && !cols[0].empty()) {
      SessionSummary s;
      s.tool_id = tool_id;
      s.session_id = cols[0];
      s.title = cols[1];
      s.project_path = cols[2];
      s.updated_at = cols[3];
      s.status = cols[4];
      out.push_back(std::move(s));
    }
  }
  return out;
}

std::vector<SessionMessage> JsonlMirrorStore::ParseMessageJsonLines(const std::string& stdout_text,
                                                                    int max_messages) {
  std::vector<SessionMessage> msgs;
  std::istringstream iss(stdout_text);
  std::string line;
  while (std::getline(iss, line)) {
    std::string role = ExtractJsonStringField(line, "role");
    if (role != "user" && role != "assistant") continue;
    std::string text = Trim(ExtractJsonStringField(line, "text"));
    if (!text.empty()) msgs.push_back({role, text});
  }
  if (max_messages > 0 && static_cast<int>(msgs.size()) > max_messages) {
    msgs.erase(msgs.begin(), msgs.end() - max_messages);
  }
  return msgs;
}

std::string JsonlMirrorStore::ExtractStreamJsonAssistantText(const std::string& line) {
  size_t pos = line.find("\"type\":\"text\"");
  if (pos != std::string::npos) {
    std::string t = ExtractJsonStringField(line.substr(pos), "text");
    if (!t.empty()) return t;
  }
  return ExtractJsonStringField(line, "text");
}

std::string JsonlMirrorStore::NormalizeWorkspacePath(const std::string& cwd) {
  std::string p = Trim(cwd);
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
    if (!ec && !canon.empty()) p = canon.string();
  }
  return StripTrailingSlash(p);
}

bool JsonlMirrorStore::EnsureWorkspaceDir(const std::string& cwd,
                                          std::string* out_effective_cwd,
                                          std::string* out_error) {
  std::string raw = Trim(cwd);
  if (raw.empty() || raw == "/" || raw == "\\") {
    std::string fallback = ResolveWorkspaceDir("");
    if (out_effective_cwd) *out_effective_cwd = fallback;
    return !fallback.empty();
  }
  std::string norm = NormalizeWorkspacePath(raw);
  fs::path target(norm);
  if (!target.is_absolute()) {
    if (out_error) *out_error = "工作目录必须是本地绝对路径: " + norm;
    return false;
  }
  std::error_code ec;
  if (!fs::is_directory(target, ec)) {
    if (fs::exists(target, ec)) {
      if (out_error) *out_error = "目标工作目录路径已存在且不是文件夹: " + norm;
      return false;
    }
    fs::create_directories(target, ec);
    if (ec || !fs::is_directory(target, ec)) {
      if (out_error) *out_error = "无法在电脑上创建目标项目目录: " + norm;
      return false;
    }
  }
  if (out_effective_cwd) *out_effective_cwd = NormalizeWorkspacePath(norm);
  return true;
}

std::string JsonlMirrorStore::ResolveWorkspaceDir(const std::string& cwd) {
  std::string dir = NormalizeWorkspacePath(cwd);
  std::error_code ec;
  if (dir.empty() || dir == "/" || dir == "\\" || !fs::is_directory(fs::path(dir), ec)) {
    std::string home = HomeDir();
    if (!home.empty() && PathExists(home)) return home;
    return "";
  }
  return dir;
}

std::vector<std::pair<std::string, int64_t>> JsonlMirrorStore::ListMirroredWorkspaces(
    const std::string& tool_id) {
  if (tool_id.empty()) return {};
  std::error_code ec;
  std::set<std::string> deleted_ids;
  fs::path trash_dir(TrashDir(tool_id));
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

  std::map<std::string, int64_t> seen;
  fs::path mirror_dir(MirrorDir(tool_id));
  if (fs::is_directory(mirror_dir, ec)) {
    for (const auto& entry : fs::directory_iterator(mirror_dir, ec)) {
      if (!entry.is_regular_file(ec)) continue;
      std::string fn = entry.path().filename().string();
      if (fn.size() <= 6 || fn.compare(fn.size() - 6, 6, ".jsonl") != 0) continue;
      std::string stem = fn.substr(0, fn.size() - 6);
      if (deleted_ids.count(stem) > 0) continue;

      std::ifstream in(entry.path());
      std::string line, sid = stem, cwd;
      int64_t ts_ms = 0;
      bool has_meta = false;
      while (std::getline(in, line)) {
        nlohmann::json d;
        if (!ParseJsonText(line, &d) || !d.is_object() || JsonString(d, "type") != "meta") {
          continue;
        }
        has_meta = true;
        std::string s = Trim(JsonString(d, "session_id"));
        if (!s.empty()) sid = s;
        std::string c = Trim(JsonString(d, "cwd"));
        if (!c.empty()) cwd = c;
        int64_t t = JsonInt64(d, "updated_at_ms", 0);
        if (t > ts_ms) ts_ms = t;
      }
      if (!has_meta || deleted_ids.count(sid) > 0) continue;
      if (ts_ms <= 0) ts_ms = FileMtimeMs(entry.path().string());
      std::string wp = NormalizeWorkspacePath(cwd);
      if (wp.empty() || wp == "/" || wp == "\\" || !fs::is_directory(fs::path(wp), ec)) continue;
      auto it = seen.find(wp);
      if (it == seen.end() || ts_ms > it->second) seen[wp] = ts_ms;
    }
  }

  std::vector<std::pair<std::string, int64_t>> out(seen.begin(), seen.end());
  std::sort(out.begin(), out.end(),
            [](const auto& a, const auto& b) { return a.second > b.second; });
  return out;
}

}  // namespace agent_pocket
