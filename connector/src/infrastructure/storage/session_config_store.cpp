#include "infrastructure/storage/session_config_store.hpp"

#include "shell_util.hpp"

#include <filesystem>
#include <fstream>
#include <map>
#include <mutex>
#include <sstream>
#include <utility>

namespace fs = std::filesystem;

namespace agent_pocket {

namespace {

std::mutex g_config_mu;

std::string StorePath() { return HomeDir() + "/.agent-pocket/session_configs.tsv"; }

std::string SanitizeField(const std::string& s) {
  std::string out;
  out.reserve(s.size());
  for (char c : s) {
    if (c == '\t' || c == '\r' || c == '\n') continue;
    out.push_back(c);
  }
  return Trim(out);
}

using Key = std::pair<std::string, std::string>;

std::map<Key, SessionOptions> ReadAllLocked() {
  std::map<Key, SessionOptions> entries;
  std::ifstream in(StorePath());
  if (!in.is_open()) return entries;
  std::string line;
  while (std::getline(in, line)) {
    if (line.empty()) continue;
    std::vector<std::string> parts;
    std::stringstream ss(line);
    std::string field;
    while (std::getline(ss, field, '\t')) {
      parts.push_back(field);
    }
    if (parts.size() < 2) continue;
    SessionOptions opts;
    if (parts.size() >= 3) opts.model = parts[2];
    if (parts.size() >= 4) opts.permission_mode = parts[3];
    entries[{parts[0], parts[1]}] = std::move(opts);
  }
  return entries;
}

void WriteAllLocked(const std::map<Key, SessionOptions>& entries) {
  std::string path = StorePath();
  std::error_code ec;
  fs::create_directories(fs::path(path).parent_path(), ec);
  std::string tmp = path + ".tmp";
  {
    std::ofstream out(tmp, std::ios::trunc);
    if (!out.is_open()) return;
    for (const auto& kv : entries) {
      if (kv.second.model.empty() && kv.second.permission_mode.empty()) continue;
      out << SanitizeField(kv.first.first) << '\t' << SanitizeField(kv.first.second) << '\t'
          << SanitizeField(kv.second.model) << '\t' << SanitizeField(kv.second.permission_mode)
          << '\n';
    }
  }
  fs::rename(tmp, path, ec);
}

}  // namespace

SessionOptions SessionConfigStore::Load(const std::string& tool_id, const std::string& session_id) {
  if (tool_id.empty() || session_id.empty()) return {};
  std::lock_guard<std::mutex> lk(g_config_mu);
  auto entries = ReadAllLocked();
  auto it = entries.find({tool_id, session_id});
  return it != entries.end() ? it->second : SessionOptions{};
}

void SessionConfigStore::Save(const std::string& tool_id,
                              const std::string& session_id,
                              const SessionOptions& options) {
  if (tool_id.empty() || session_id.empty()) return;
  std::lock_guard<std::mutex> lk(g_config_mu);
  auto entries = ReadAllLocked();
  Key k{SanitizeField(tool_id), SanitizeField(session_id)};
  SessionOptions merged = entries[k];
  if (!options.model.empty()) merged.model = SanitizeField(options.model);
  if (!options.permission_mode.empty()) {
    merged.permission_mode = SanitizeField(options.permission_mode);
  }
  entries[k] = merged;
  WriteAllLocked(entries);
}

void SessionConfigStore::Remove(const std::string& tool_id, const std::string& session_id) {
  if (tool_id.empty() || session_id.empty()) return;
  std::lock_guard<std::mutex> lk(g_config_mu);
  auto entries = ReadAllLocked();
  if (entries.erase({tool_id, session_id}) > 0) {
    WriteAllLocked(entries);
  }
}

}  // namespace agent_pocket
