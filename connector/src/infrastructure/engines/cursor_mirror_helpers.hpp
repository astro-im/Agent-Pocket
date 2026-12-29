#pragma once

#include "infrastructure/os/engine_helpers.hpp"
#include "infrastructure/storage/json_sqlite_helpers.hpp"
#include "infrastructure/storage/jsonl_mirror_store.hpp"
#include "shell_util.hpp"
#include "tools.hpp"

#include <filesystem>
#include <fstream>
#include <map>
#include <set>
#include <string>

namespace agent_pocket {

struct CursorMirrorEntry {
  std::string sid;
  std::string cwd;
  std::string title;
  int64_t upd_ms = 0;
};

struct CursorSessionRow {
  int64_t upd_ms = 0;
  std::string sort_iso;
  SessionSummary summary;
};

inline void LoadCursorMirrorState(std::set<std::string>* out_deleted,
                                  std::map<std::string, CursorMirrorEntry>* out_mirrors) {
  namespace fs = std::filesystem;
  std::error_code ec;
  fs::path trash_dir(JsonlMirrorStore::TrashDir("cursor"));
  if (fs::is_directory(trash_dir, ec)) {
    for (const auto& entry : fs::directory_iterator(trash_dir, ec)) {
      std::string fn = entry.path().filename().string();
      if (fn.size() > 8 && fn.compare(fn.size() - 8, 8, ".deleted") == 0) {
        out_deleted->insert(fn.substr(0, fn.size() - 8));
      } else if (fn.size() > 6 && fn.compare(fn.size() - 6, 6, ".jsonl") == 0) {
        out_deleted->insert(fn.substr(0, fn.size() - 6));
      }
    }
  }
  fs::path mirror_dir(JsonlMirrorStore::MirrorDir("cursor"));
  if (!fs::is_directory(mirror_dir, ec)) return;
  for (const auto& entry : fs::directory_iterator(mirror_dir, ec)) {
    if (!entry.is_regular_file(ec)) continue;
    std::string fn = entry.path().filename().string();
    if (fn.size() <= 6 || fn.compare(fn.size() - 6, 6, ".jsonl") != 0) continue;
    std::string stem = fn.substr(0, fn.size() - 6);
    if (out_deleted->count(stem) > 0) continue;
    std::ifstream in(entry.path());
    std::string line;
    CursorMirrorEntry m;
    m.sid = stem;
    bool has_meta = false;
    while (std::getline(in, line)) {
      nlohmann::json d;
      if (!ParseJsonText(line, &d) || !d.is_object()) continue;
      if (JsonString(d, "type") == "meta") {
        has_meta = true;
        std::string s = Trim(JsonString(d, "session_id"));
        if (!s.empty()) m.sid = s;
        std::string csid = Trim(JsonString(d, "cli_sid"));
        if (!csid.empty() && csid != m.sid) out_deleted->insert(csid);
        std::string c = Trim(JsonString(d, "cwd"));
        if (!c.empty()) m.cwd = JsonlMirrorStore::NormalizeWorkspacePath(c);
        std::string ti = SanitizeInlineText(JsonString(d, "title"));
        if (!ti.empty()) m.title = ti;
        int64_t ts = JsonInt64(d, "updated_at_ms", 0);
        if (ts > m.upd_ms) m.upd_ms = ts;
      } else if (m.title.empty() && JsonString(d, "role") == "user") {
        std::string u = SanitizeInlineText(JsonString(d, "text"));
        if (!u.empty()) m.title = JsonlMirrorStore::TruncateUtf8Safe(u, 48);
      }
    }
    if (!has_meta || m.sid.empty() || out_deleted->count(m.sid) > 0) continue;
    if (m.upd_ms <= 0) m.upd_ms = FileMtimeMs(entry.path().string());
    (*out_mirrors)[m.sid] = std::move(m);
  }
}

inline void OverlayCursorMirrors(const std::string& tool_id,
                                 const std::map<std::string, CursorMirrorEntry>& mirrors,
                                 const std::string& filter_cwd,
                                 std::map<std::string, CursorSessionRow>* by_sid) {
  namespace fs = std::filesystem;
  for (const auto& [sid, m] : mirrors) {
    if (!filter_cwd.empty() && m.cwd != filter_cwd) continue;
    auto it = by_sid->find(sid);
    if (it != by_sid->end()) {
      std::string& cur_path = it->second.summary.project_path;
      if (!m.cwd.empty() && (cur_path.empty() || !fs::path(cur_path).is_absolute())) {
        cur_path = SanitizeInlineText(m.cwd);
      }
      if (!m.title.empty() &&
          (it->second.summary.title.empty() || it->second.summary.title == sid)) {
        it->second.summary.title = m.title;
      }
      if (m.upd_ms > it->second.upd_ms) {
        it->second.upd_ms = m.upd_ms;
        it->second.summary.updated_at = FormatEpochIsoUtc(static_cast<double>(m.upd_ms));
        it->second.sort_iso = it->second.summary.updated_at;
      }
      continue;
    }
    SessionSummary ss;
    ss.tool_id = tool_id;
    ss.session_id = sid;
    ss.title = m.title.empty() ? sid : m.title;
    ss.project_path = SanitizeInlineText(m.cwd);
    ss.updated_at = FormatEpochIsoUtc(static_cast<double>(m.upd_ms));
    ss.status = "cursor_cli";
    (*by_sid)[sid] = CursorSessionRow{m.upd_ms, ss.updated_at, std::move(ss)};
  }
}

inline void ScanCursorCliTranscripts(const std::string& tool_id,
                                     const std::string& home,
                                     const std::set<std::string>& deleted_ids,
                                     std::map<std::string, CursorSessionRow>* by_sid) {
  namespace fs = std::filesystem;
  std::error_code ec;
  fs::path cur_proj = fs::path(home) / ".cursor" / "projects";
  if (!fs::is_directory(cur_proj, ec)) return;
  for (const auto& p_entry : fs::directory_iterator(cur_proj, ec)) {
    if (!p_entry.is_directory(ec)) continue;
    std::string slug = p_entry.path().filename().string();
    fs::path tr = p_entry.path() / "agent-transcripts";
    if (!fs::is_directory(tr, ec)) continue;
    for (const auto& s_entry : fs::directory_iterator(tr, ec)) {
      std::string sid = s_entry.path().filename().string();
      if (deleted_ids.count(sid) > 0) continue;
      fs::path fp = s_entry.path() / (sid + ".jsonl");
      if (!fs::is_regular_file(fp, ec)) continue;
      int64_t upd_ms = FileMtimeMs(fp.string());
      auto it = by_sid->find(sid);
      if (it != by_sid->end() && it->second.upd_ms >= upd_ms) continue;
      std::string title = (it != by_sid->end()) ? it->second.summary.title : sid;
      if (it == by_sid->end()) {
        std::ifstream in(fp);
        std::string first_line;
        if (std::getline(in, first_line)) {
          std::string q = ExtractTagInner(ExtractJsonStringField(first_line, "text"), "user_query");
          q = SanitizeInlineText(q);
          if (!q.empty()) title = JsonlMirrorStore::TruncateUtf8Safe(q, 60);
        }
      }
      std::string cwd = (it != by_sid->end() && !it->second.summary.project_path.empty())
                            ? it->second.summary.project_path
                            : slug;
      SessionSummary ss;
      ss.tool_id = tool_id;
      ss.session_id = sid;
      ss.title = title;
      ss.project_path = SanitizeInlineText(cwd);
      ss.updated_at = FormatEpochIsoUtc(static_cast<double>(upd_ms));
      ss.status = "cursor_cli";
      (*by_sid)[sid] = CursorSessionRow{upd_ms, ss.updated_at, std::move(ss)};
    }
  }
}

}  // namespace agent_pocket
