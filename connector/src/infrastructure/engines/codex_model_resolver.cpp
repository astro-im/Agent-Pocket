#include "infrastructure/engines/codex_model_resolver.hpp"

#include "infrastructure/storage/json_sqlite_helpers.hpp"

#include <algorithm>
#include <cctype>
#include <climits>
#include <fstream>
#include <sstream>

#ifdef _WIN32
#ifndef NOMINMAX
#define NOMINMAX
#endif
#include <windows.h>
#else
#include <cerrno>
#include <cstring>
#include <fcntl.h>
#include <sys/file.h>
#include <sys/socket.h>
#include <sys/un.h>
#include <unistd.h>
#endif

namespace agent_pocket {

namespace {

struct CachedModelEntry {
  std::string slug;
  std::string visibility;
  bool supported_in_api = true;
  int priority = INT_MAX;
  size_t order = 0;
};

bool ContainsString(const std::vector<std::string>& list, const std::string& value) {
  return std::find(list.begin(), list.end(), value) != list.end();
}

void PushUnique(std::vector<std::string>& list, const std::string& value) {
  if (!ContainsString(list, value)) list.push_back(value);
}

std::string ReadFileText(const std::string& path) {
  std::ifstream in(path);
  if (!in.is_open()) return "";
  std::ostringstream ss;
  ss << in.rdbuf();
  return ss.str();
}

size_t SkipWs(const std::string& s, size_t pos) {
  while (pos < s.size() && std::isspace(static_cast<unsigned char>(s[pos]))) ++pos;
  return pos;
}

// Parses a JSON string literal starting at s[pos] == '"'. Advances pos past closing '"'.
bool ParseJsonString(const std::string& s, size_t& pos, std::string& out) {
  if (pos >= s.size() || s[pos] != '"') return false;
  ++pos;
  out.clear();
  while (pos < s.size()) {
    char c = s[pos++];
    if (c == '"') return true;
    if (c == '\\' && pos < s.size()) {
      char esc = s[pos++];
      switch (esc) {
        case '"': out.push_back('"'); break;
        case '\\': out.push_back('\\'); break;
        case '/': out.push_back('/'); break;
        case 'n': out.push_back('\n'); break;
        case 'r': out.push_back('\r'); break;
        case 't': out.push_back('\t'); break;
        default: out.push_back(esc); break;
      }
    } else {
      out.push_back(c);
    }
  }
  return false;
}

// Skips any JSON value starting at pos, respecting nested braces/brackets and string escapes.
bool SkipJsonValue(const std::string& s, size_t& pos) {
  pos = SkipWs(s, pos);
  if (pos >= s.size()) return false;
  char c = s[pos];
  if (c == '"') {
    std::string dummy;
    return ParseJsonString(s, pos, dummy);
  }
  if (c == '{' || c == '[') {
    char open_ch = c;
    char close_ch = (c == '{') ? '}' : ']';
    int depth = 0;
    while (pos < s.size()) {
      char ch = s[pos];
      if (ch == '"') {
        std::string dummy;
        if (!ParseJsonString(s, pos, dummy)) return false;
        continue;
      }
      if (ch == open_ch) ++depth;
      else if (ch == close_ch) {
        --depth;
        if (depth == 0) {
          ++pos;
          return true;
        }
      }
      ++pos;
    }
    return false;
  }
  while (pos < s.size()) {
    char ch = s[pos];
    if (ch == ',' || ch == '}' || ch == ']' || std::isspace(static_cast<unsigned char>(ch))) {
      return true;
    }
    ++pos;
  }
  return true;
}

// Parses a single model object `{ ... }` extracting only top-level fields of that object.
bool ParseModelObject(const std::string& s, size_t& pos, CachedModelEntry& entry) {
  pos = SkipWs(s, pos);
  if (pos >= s.size() || s[pos] != '{') return false;
  ++pos;
  while (pos < s.size()) {
    pos = SkipWs(s, pos);
    if (pos >= s.size()) return false;
    if (s[pos] == '}') {
      ++pos;
      return true;
    }
    std::string key;
    if (!ParseJsonString(s, pos, key)) return false;
    pos = SkipWs(s, pos);
    if (pos >= s.size() || s[pos] != ':') return false;
    ++pos;
    pos = SkipWs(s, pos);
    if (key == "slug" && pos < s.size() && s[pos] == '"') {
      if (!ParseJsonString(s, pos, entry.slug)) return false;
    } else if (key == "visibility" && pos < s.size() && s[pos] == '"') {
      if (!ParseJsonString(s, pos, entry.visibility)) return false;
    } else if (key == "supported_in_api") {
      if (s.compare(pos, 4, "true") == 0) {
        entry.supported_in_api = true;
        pos += 4;
      } else if (s.compare(pos, 5, "false") == 0) {
        entry.supported_in_api = false;
        pos += 5;
      } else if (!SkipJsonValue(s, pos)) {
        return false;
      }
    } else if (key == "priority") {
      size_t start = pos;
      if (pos < s.size() && (s[pos] == '-' || std::isdigit(static_cast<unsigned char>(s[pos])))) {
        if (s[pos] == '-') ++pos;
        while (pos < s.size() && std::isdigit(static_cast<unsigned char>(s[pos]))) ++pos;
        try {
          entry.priority = std::stoi(s.substr(start, pos - start));
        } catch (...) {
          entry.priority = INT_MAX;
        }
      } else if (!SkipJsonValue(s, pos)) {
        return false;
      }
    } else {
      if (!SkipJsonValue(s, pos)) return false;
    }
    pos = SkipWs(s, pos);
    if (pos < s.size() && s[pos] == ',') ++pos;
  }
  return false;
}

// Finds the value start position of a top-level key in a JSON object `{ ... }`.
size_t FindTopLevelKeyValuePos(const std::string& s, const std::string& target_key) {
  size_t pos = SkipWs(s, 0);
  if (pos >= s.size() || s[pos] != '{') return std::string::npos;
  ++pos;
  while (pos < s.size()) {
    pos = SkipWs(s, pos);
    if (pos >= s.size() || s[pos] == '}') return std::string::npos;
    std::string key;
    if (!ParseJsonString(s, pos, key)) return std::string::npos;
    pos = SkipWs(s, pos);
    if (pos >= s.size() || s[pos] != ':') return std::string::npos;
    ++pos;
    pos = SkipWs(s, pos);
    if (key == target_key) return pos;
    if (!SkipJsonValue(s, pos)) return std::string::npos;
    pos = SkipWs(s, pos);
    if (pos < s.size() && s[pos] == ',') ++pos;
  }
  return std::string::npos;
}

std::string ToLowerAscii(std::string s) {
  for (char& c : s) c = static_cast<char>(std::tolower(static_cast<unsigned char>(c)));
  return s;
}

}  // namespace

bool CodexModelResolver::IsAutoModel(const std::string& model) {
  std::string m = ToLowerAscii(Trim(model));
  return m.empty() || m == "auto";
}

std::string CodexModelResolver::BuildModelFlag(const std::string& model) {
  if (IsAutoModel(model)) return "";
  return " -m " + ShellQuote(Trim(model));
}

std::string CodexModelResolver::BuildImageFlags(const std::vector<std::string>& image_paths) {
  std::string out;
  for (const auto& p : image_paths) {
    if (!p.empty() && PathExists(p)) out += " -i " + ShellQuote(p);
  }
  return out;
}

std::string CodexModelResolver::ReadAuthMode(const std::string& codex_dir) {
  std::string content = ReadFileText(codex_dir + "/auth.json");
  if (!content.empty()) {
    std::string mode = ToLowerAscii(Trim(ExtractJsonStringField(content, "auth_mode")));
    if (!mode.empty()) return mode;
    std::string api_key = Trim(ExtractJsonStringField(content, "OPENAI_API_KEY"));
    if (!api_key.empty()) return "apikey";
  }
  if (!Trim(GetEnvString("OPENAI_API_KEY")).empty()) return "apikey";
  return "";
}

std::string CodexModelResolver::ReadConfigModel(const std::string& codex_dir) {
  std::ifstream in(codex_dir + "/config.toml");
  if (!in.is_open()) return "";
  std::string line;
  while (std::getline(in, line)) {
    std::string t = Trim(line);
    if (t.empty() || t[0] == '#') continue;
    if (t[0] == '[') break;  // Top-level keys only.
    if (t.rfind("model", 0) != 0 || t.size() <= 5) continue;
    char next = t[5];
    if (next != ' ' && next != '\t' && next != '=') continue;
    size_t eq = t.find('=');
    if (eq == std::string::npos) continue;
    std::string val = Trim(t.substr(eq + 1));
    size_t hash = val.find('#');
    if (hash != std::string::npos) val = Trim(val.substr(0, hash));
    if (val.size() >= 2 &&
        ((val.front() == '"' && val.back() == '"') ||
         (val.front() == '\'' && val.back() == '\''))) {
      val = val.substr(1, val.size() - 2);
    }
    return Trim(val);
  }
  return "";
}

std::vector<std::string> CodexModelResolver::ParseAccessibleModelsJson(
    const std::string& json_content,
    const std::string& auth_mode) {
  std::vector<std::string> result;
  size_t pos = FindTopLevelKeyValuePos(json_content, "models");
  if (pos == std::string::npos || pos >= json_content.size() || json_content[pos] != '[') {
    return result;
  }
  ++pos;
  std::vector<CachedModelEntry> entries;
  bool require_api = (ToLowerAscii(auth_mode) == "apikey");
  size_t order = 0;
  while (pos < json_content.size()) {
    pos = SkipWs(json_content, pos);
    if (pos >= json_content.size() || json_content[pos] == ']') break;
    if (json_content[pos] == '{') {
      CachedModelEntry entry;
      entry.order = order++;
      if (!ParseModelObject(json_content, pos, entry)) break;
      bool visible = entry.visibility.empty() || entry.visibility == "list";
      if (!entry.slug.empty() && visible && (!require_api || entry.supported_in_api)) {
        entries.push_back(std::move(entry));
      }
    } else if (!SkipJsonValue(json_content, pos)) {
      break;
    }
    pos = SkipWs(json_content, pos);
    if (pos < json_content.size() && json_content[pos] == ',') ++pos;
  }
  std::stable_sort(entries.begin(), entries.end(),
                   [](const CachedModelEntry& a, const CachedModelEntry& b) {
                     if (a.priority != b.priority) return a.priority < b.priority;
                     return a.order < b.order;
                   });
  for (const auto& e : entries) PushUnique(result, e.slug);
  return result;
}

std::vector<std::string> CodexModelResolver::LoadAccessibleModels(const std::string& codex_dir) {
  std::string json_content = ReadFileText(codex_dir + "/models_cache.json");
  if (json_content.empty()) return {};
  return ParseAccessibleModelsJson(json_content, ReadAuthMode(codex_dir));
}

std::vector<std::string> CodexModelResolver::BuildCandidateSequence(
    const std::string& requested_model,
    const std::string& config_model,
    const std::vector<std::string>& accessible_models) {
  std::vector<std::string> candidates;
  std::string req = Trim(requested_model);
  std::string cfg = Trim(config_model);
  bool has_catalog = !accessible_models.empty();
  bool cfg_is_valid = cfg.empty() || !has_catalog || ContainsString(accessible_models, cfg);

  if (!IsAutoModel(req)) {
    if (!has_catalog || ContainsString(accessible_models, req)) {
      PushUnique(candidates, req);
    }
    // If req is outside the account's accessible catalog, bypass it immediately
    // and start directly from the account's accessible models.
    for (const auto& m : accessible_models) PushUnique(candidates, m);
    if (cfg_is_valid) PushUnique(candidates, "");
    return candidates;
  }

  // Auto mode: prefer omitting -m when config.toml is empty or valid for this account.
  // If config.toml pins a model that is NOT in this account's accessible catalog
  // (e.g. stale/cross-account model), bypass config.toml directly.
  if (cfg_is_valid) {
    PushUnique(candidates, "");
    for (const auto& m : accessible_models) PushUnique(candidates, m);
  } else {
    for (const auto& m : accessible_models) PushUnique(candidates, m);
  }
  return candidates;
}

bool CodexModelResolver::IsModelUnsupportedError(const std::string& stdout_text,
                                                 const std::string& stderr_text) {
  auto has_marker = [](const std::string& raw) {
    std::string s = ToLowerAscii(raw);
    return s.find("model_not_found") != std::string::npos ||
           s.find("model_not_in_accessible_catalog") != std::string::npos ||
           s.find("is not supported when using codex") != std::string::npos ||
           s.find("does not exist or you do not have access") != std::string::npos ||
           s.find("not supported for this account") != std::string::npos ||
           s.find("unsupported_model") != std::string::npos ||
           s.find("invalid_model") != std::string::npos;
  };
  return has_marker(stdout_text) || has_marker(stderr_text);
}

std::string CodexModelResolver::FormatCodexError(
    const std::string& stdout_text,
    const std::string& stderr_text,
    const std::vector<std::string>& accessible_models) {
  std::istringstream iss(stdout_text);
  std::string line;
  std::string best_msg;
  while (std::getline(iss, line)) {
    if (line.find("\"type\":\"turn.failed\"") == std::string::npos &&
        line.find("\"type\":\"error\"") == std::string::npos) {
      continue;
    }
    std::string msg = ExtractJsonStringField(line, "message");
    if (msg.empty()) continue;
    std::string trimmed = Trim(msg);
    if (!trimmed.empty() && trimmed.front() == '{') {
      std::string inner = ExtractJsonStringField(trimmed, "message");
      if (!inner.empty()) trimmed = Trim(inner);
    }
    if (!trimmed.empty()) best_msg = trimmed;
  }
  if (!best_msg.empty()) {
    if (IsModelUnsupportedError(stdout_text, stderr_text)) {
      if (!accessible_models.empty()) {
        best_msg += "（当前账号可用模型: ";
        for (size_t i = 0; i < accessible_models.size() && i < 4; ++i) {
          if (i > 0) best_msg += ", ";
          best_msg += accessible_models[i];
        }
        best_msg += "；建议在会话设置中切换为「auto」或上述模型）";
      } else {
        best_msg += "（可在会话设置中切换为「auto」或其他当前账号支持的模型）";
      }
    }
    return best_msg;
  }
  std::string fallback = Trim(stderr_text.empty() ? stdout_text : stderr_text);
  if (fallback.size() > 600) fallback = fallback.substr(0, 600) + "...";
  return fallback.empty() ? "Codex 执行失败" : fallback;
}

std::string CodexModelResolver::ExtractExecReply(const std::string& stdout_text) {
  std::string reply;
  std::istringstream iss(stdout_text);
  std::string line;
  while (std::getline(iss, line)) {
    if (line.find("agent_message") == std::string::npos) continue;
    nlohmann::json d;
    if (!ParseJsonText(line, &d) || !d.is_object()) continue;
    if (JsonString(d, "type") == "agent_message") {
      std::string t = JsonString(d, "text");
      if (!t.empty()) reply = std::move(t);
    } else if (JsonString(d, "type") == "item.completed" &&
               d.contains("item") && d["item"].is_object() &&
               JsonString(d["item"], "type") == "agent_message") {
      std::string t = JsonString(d["item"], "text");
      if (!t.empty()) reply = std::move(t);
    }
  }
  return !reply.empty() ? reply : ExtractJsonStringField(stdout_text, "text");
}

std::string CodexModelResolver::ExtractSessionModelFromStream(std::istream& in, int max_lines) {
  std::string line;
  std::string model;
  for (int i = 0; i < max_lines && std::getline(in, line); ++i) {
    if (line.find("\"turn_context\"") == std::string::npos &&
        line.find("\"thread_settings_applied\"") == std::string::npos) {
      continue;
    }
    nlohmann::json d;
    if (!ParseJsonText(line, &d) || !d.is_object() ||
        !d.contains("payload") || !d["payload"].is_object()) {
      continue;
    }
    std::string m = SanitizeInlineText(JsonString(d["payload"], "model"));
    if (!m.empty()) model = std::move(m);
  }
  return model;
}

bool CodexModelResolver::IsQueueSubcommandUnsupported(const std::string& stdout_text,
                                                      const std::string& stderr_text) {
  std::string combined = ToLowerAscii(stdout_text + "\n" + stderr_text);
  return combined.find("unrecognized subcommand 'queue'") != std::string::npos ||
         combined.find("unknown command 'queue'") != std::string::npos ||
         combined.find("unknown subcommand") != std::string::npos;
}

bool CodexModelResolver::IsQueueResumeUnavailable(const std::string& stdout_text,
                                                  const std::string& stderr_text) {
  std::string combined = ToLowerAscii(stdout_text + "\n" + stderr_text);
  return combined.find("could not resume thread") != std::string::npos ||
         combined.find("start a local daemon or specify a server with --remote") !=
             std::string::npos ||
         combined.find("message was queued, but could not resume") != std::string::npos;
}

bool CodexModelResolver::IsThreadStoreConflict(const std::string& stdout_text,
                                               const std::string& stderr_text) {
  std::string combined = ToLowerAscii(stdout_text + "\n" + stderr_text);
  return combined.find("thread-store conflict") != std::string::npos ||
         combined.find("failed to acquire thread writer lock") != std::string::npos;
}

bool CodexModelResolver::IsLocalDaemonRunning(const std::string& codex_dir) {
  if (codex_dir.empty()) return false;
#ifdef _WIN32
  std::string sock = codex_dir + "\\app-server-control\\app-server-control.sock";
  std::string pid1 = codex_dir + "\\app-server-daemon\\app-server.pid";
  std::string pid2 = codex_dir + "\\app-server-daemon\\daemon.pid";
  return PathExists(sock) && (PathExists(pid1) || PathExists(pid2));
#else
  std::string sock_path = codex_dir + "/app-server-control/app-server-control.sock";
  if (!PathExists(sock_path)) return false;
  sockaddr_un addr{};
  if (sock_path.size() >= sizeof(addr.sun_path)) return false;
  int fd = ::socket(AF_UNIX, SOCK_STREAM, 0);
  if (fd < 0) return false;
  int flags = ::fcntl(fd, F_GETFL, 0);
  if (flags >= 0) ::fcntl(fd, F_SETFL, flags | O_NONBLOCK);
  addr.sun_family = AF_UNIX;
  std::memcpy(addr.sun_path, sock_path.c_str(), sock_path.size() + 1);
  int rc = ::connect(fd, reinterpret_cast<const sockaddr*>(&addr), sizeof(addr));
  int err = errno;
  ::close(fd);
  return rc == 0 || err == EINPROGRESS || err == EAGAIN || err == EWOULDBLOCK;
#endif
}

bool CodexModelResolver::IsThreadWriterLocked(const std::string& codex_dir,
                                              const std::string& session_id) {
  if (codex_dir.empty() || session_id.empty()) return false;
  if (session_id.find('/') != std::string::npos ||
      session_id.find('\\') != std::string::npos ||
      session_id.find("..") != std::string::npos) {
    return false;
  }
  std::string lock_path = codex_dir + "/thread-writer-locks/" + session_id + ".lock";
  if (!PathExists(lock_path)) return false;
#ifdef _WIN32
  HANDLE h = ::CreateFileA(lock_path.c_str(), GENERIC_READ | GENERIC_WRITE,
                           FILE_SHARE_READ | FILE_SHARE_WRITE, nullptr, OPEN_EXISTING,
                           FILE_ATTRIBUTE_NORMAL, nullptr);
  if (h == INVALID_HANDLE_VALUE) {
    return ::GetLastError() == ERROR_SHARING_VIOLATION;
  }
  OVERLAPPED ov{};
  BOOL acquired = ::LockFileEx(
      h, LOCKFILE_EXCLUSIVE_LOCK | LOCKFILE_FAIL_IMMEDIATELY, 0, 1, 0, &ov);
  if (!acquired) {
    DWORD err = ::GetLastError();
    ::CloseHandle(h);
    return err == ERROR_LOCK_VIOLATION;
  }
  ::UnlockFileEx(h, 0, 1, 0, &ov);
  ::CloseHandle(h);
  return false;
#else
  int fd = ::open(lock_path.c_str(), O_RDONLY | O_CLOEXEC);
  if (fd < 0) return false;
  if (::flock(fd, LOCK_EX | LOCK_NB) == 0) {
    ::flock(fd, LOCK_UN);
    ::close(fd);
    return false;
  }
  int err = errno;
  ::close(fd);
  return err == EWOULDBLOCK || err == EAGAIN;
#endif
}

bool CodexModelResolver::ShouldPreferDesktopQueue(bool daemon_running,
                                                  bool thread_locked,
                                                  const std::string& requested_model,
                                                  const std::string& permission_mode) {
  // Active desktop-loaded thread holds the writer lock; `exec resume` would fail with
  // `thread-store conflict`, so `codex queue` is required to inject into the live thread.
  if (thread_locked) return true;
  // Without a shared local daemon, `codex queue --resume` cannot wake an unloaded thread
  // (it exits 0 with a warning and strands the message in queue_1.sqlite).
  if (!daemon_running) return false;
  // `codex queue` inherits the thread's existing model/sandbox and cannot apply overrides.
  return IsAutoModel(requested_model) && permission_mode != "plan";
}

CodexModelFallbackResult CodexModelResolver::RunWithFallback(
    const std::string& codex_dir,
    const std::string& requested_model,
    const std::function<ExecResult(const std::string& model_flag)>& runner,
    int max_attempts) {
  CodexModelFallbackResult out;
  std::string config_model = ReadConfigModel(codex_dir);
  auto accessible = LoadAccessibleModels(codex_dir);
  auto queue = BuildCandidateSequence(requested_model, config_model, accessible);
  if (queue.empty()) queue.push_back("");

  std::vector<std::string> tried;
  std::string initial_model = queue.front();
  size_t idx = 0;
  int limit = std::max(1, max_attempts);

  while (idx < queue.size() && out.attempts < limit) {
    std::string candidate = queue[idx++];
    if (ContainsString(tried, candidate)) continue;
    tried.push_back(candidate);
    ++out.attempts;

    out.exec = runner(BuildModelFlag(candidate));
    out.used_model = candidate;
    out.fell_back = (out.attempts > 1) ||
                    (!IsAutoModel(requested_model) && candidate != Trim(requested_model));
    if (out.exec.exit_code == 0) return out;

    if (!IsModelUnsupportedError(out.exec.stdout_text, out.exec.stderr_text)) {
      return out;
    }

    // Codex CLI may have refreshed models_cache.json during the failed turn; reload it.
    auto refreshed = LoadAccessibleModels(codex_dir);
    for (const auto& m : refreshed) {
      if (!ContainsString(tried, m)) PushUnique(queue, m);
    }
    if (!ContainsString(tried, "") &&
        (config_model.empty() || ContainsString(refreshed, config_model))) {
      PushUnique(queue, "");
    }
  }
  return out;
}

}  // namespace agent_pocket
