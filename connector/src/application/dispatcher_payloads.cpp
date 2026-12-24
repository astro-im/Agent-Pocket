#include "application/dispatcher_payloads.hpp"

#include "shell_util.hpp"

#include <algorithm>
#include <chrono>
#include <cstdlib>
#include <filesystem>
#include <map>
#include <mutex>
#include <sstream>
#include <vector>

namespace fs = std::filesystem;

#ifndef AGENT_POCKET_VERSION
#define AGENT_POCKET_VERSION "0.3.10"
#endif
#ifndef AGENT_POCKET_GIT_SHA
#define AGENT_POCKET_GIT_SHA "dev"
#endif

namespace agent_pocket::dispatcher_detail {

int64_t NowSec() {
  return std::chrono::duration_cast<std::chrono::seconds>(
             std::chrono::system_clock::now().time_since_epoch())
      .count();
}

int64_t NowMs() {
  return std::chrono::duration_cast<std::chrono::milliseconds>(
             std::chrono::system_clock::now().time_since_epoch())
      .count();
}

std::string HostOs() {
#ifdef _WIN32
  return "windows";
#elif defined(__APPLE__)
  return "macos";
#else
  return "linux";
#endif
}

std::string PathSep() {
#ifdef _WIN32
  return "\\";
#else
  return "/";
#endif
}

std::string HostName() {
  return GetHostName();
}

#ifndef AGENT_POCKET_VERSION
#define AGENT_POCKET_VERSION "0.3.10"
#endif
#ifndef AGENT_POCKET_GIT_SHA
#define AGENT_POCKET_GIT_SHA "dev"
#endif
#ifndef AGENT_POCKET_REPO_DIR
#define AGENT_POCKET_REPO_DIR ""
#endif

static int CompareSemverSimple(const std::string& a, const std::string& b) {
  auto parse = [](const std::string& s) {
    std::vector<int> v;
    std::stringstream ss(s);
    std::string item;
    while (std::getline(ss, item, '.')) {
      try {
        v.push_back(std::stoi(item));
      } catch (...) {
        v.push_back(0);
      }
    }
    return v;
  };
  auto pa = parse(a);
  auto pb = parse(b);
  size_t n = std::max(pa.size(), pb.size());
  for (size_t i = 0; i < n; ++i) {
    int va = i < pa.size() ? pa[i] : 0;
    int vb = i < pb.size() ? pb[i] : 0;
    if (va != vb) return va < vb ? -1 : 1;
  }
  return 0;
}

std::string BuildVersionFieldsJson() {
  static std::mutex mu;
  static int64_t last_check_sec = 0;
  static std::string cached_latest;
  static std::string cached_latest_ver;

  std::string local_sha = AGENT_POCKET_GIT_SHA;
  std::string local_ver = AGENT_POCKET_VERSION;
  std::string latest_sha;
  std::string latest_ver;
  {
    std::lock_guard<std::mutex> lk(mu);
    int64_t now = NowSec();
    if (now - last_check_sec > 600 || (cached_latest.empty() && cached_latest_ver.empty())) {
      last_check_sec = now;
      // 1. Primary: Aliyun OSS connector-latest.json (fast & git-free in mainland China)
#ifdef _WIN32
      auto oss_r = RunCommand(
          "curl.exe -fsSL --max-time 4 "
          "\"https://agent-pocket-9h6wm4-public-bj.oss-cn-beijing.aliyuncs.com/releases/connector-latest.json\" 2>NUL",
          "", 5000);
#else
      auto oss_r = RunCommand(
          "curl -fsSL --max-time 4 "
          "'https://agent-pocket-9h6wm4-public-bj.oss-cn-beijing.aliyuncs.com/releases/connector-latest.json' 2>/dev/null",
          "", 5000);
#endif
      if (oss_r.exit_code == 0 && !oss_r.stdout_text.empty()) {
        std::string c = Trim(ExtractJsonStringField(oss_r.stdout_text, "commit"));
        std::string v = Trim(ExtractJsonStringField(oss_r.stdout_text, "version"));
        if (c.size() >= 7) cached_latest = c.substr(0, 7);
        if (!v.empty()) cached_latest_ver = v;
      }
      // 2. Fallback: GitHub git ls-remote
      if (cached_latest.empty()) {
        auto r = RunCommand(
            "git ls-remote https://github.com/astro-im/Agent-Pocket.git HEAD",
            "", 4000);
        std::string out = Trim(r.stdout_text);
        if (out.size() >= 7) {
          cached_latest = out.substr(0, 7);
        }
      }
    }
    latest_sha = cached_latest;
    latest_ver = cached_latest_ver;
  }

  bool has_update = false;
  if (!latest_ver.empty() && CompareSemverSimple(latest_ver, local_ver) > 0) {
    has_update = true;
  } else if (!latest_sha.empty() && local_sha != "dev" && latest_sha != local_sha) {
    // Only flag commit drift when remote version is >= local version
    if (latest_ver.empty() || CompareSemverSimple(latest_ver, local_ver) >= 0) {
      has_update = true;
    }
  }
  return "\"os\":\"" + HostOs() +
         "\",\"connector_version\":\"" + JsonEscape(local_ver) +
         "\",\"connector_commit\":\"" + JsonEscape(local_sha) +
         "\",\"latest_commit\":\"" + JsonEscape(latest_sha) +
         "\",\"update_available\":" + (has_update ? "true" : "false");
}

std::string BuildToolsJsonFrom(const std::vector<ToolCheckResult>& results) {
  std::ostringstream os;
  os << "[";
  for (size_t i = 0; i < results.size(); ++i) {
    if (i > 0) os << ",";
    const auto& t = results[i];
    const char* st = (t.state == ToolState::kReady)        ? "ready"
                     : (t.state == ToolState::kNeedsSetup) ? "needs_setup"
                     : (t.state == ToolState::kNotRunning) ? "not_running"
                                                           : "not_installed";
    os << "{\"id\":\"" << JsonEscape(t.id) << "\","
       << "\"name\":\"" << JsonEscape(t.display_name) << "\","
       << "\"state\":\"" << st << "\","
       << "\"app_running\":" << (t.app_running ? "true" : "false") << ","
       << "\"mode\":\"" << JsonEscape(t.mode) << "\","
       << "\"session_count\":" << t.session_count << ","
       << "\"detail\":\"" << JsonEscape(t.detail) << "\","
       << "\"fix_hint\":\"" << JsonEscape(t.fix_hint) << "\","
       << "\"default_model\":\"" << JsonEscape(t.default_model) << "\","
       << "\"models\":[";
    for (size_t j = 0; j < t.models.size(); ++j) {
      if (j > 0) os << ",";
      os << "\"" << JsonEscape(t.models[j]) << "\"";
    }
    os << "],\"default_permission_mode\":\"" << JsonEscape(t.default_permission_mode) << "\","
       << "\"permission_modes\":[";
    for (size_t j = 0; j < t.permission_modes.size(); ++j) {
      if (j > 0) os << ",";
      os << "\"" << JsonEscape(t.permission_modes[j]) << "\"";
    }
    os << "],\"supports_session_config\":" << (t.supports_session_config ? "true" : "false")
       << ",\"supports_model_switch_in_session\":"
       << (t.supports_model_switch_in_session ? "true" : "false") << "}";
  }
  os << "]";
  return os.str();
}

std::string BuildToolsJson() {
  return BuildToolsJsonFrom(RunFourToolDoctor());
}

std::string BuildToolsSig(const std::vector<ToolCheckResult>& results) {
  std::string sig;
  for (const auto& t : results) {
    sig += t.id + ":" + std::to_string(static_cast<int>(t.state)) + ":" +
           (t.app_running ? "1" : "0") + ";";
  }
  return sig;
}

std::string BuildProjectsJson(const std::vector<ProjectSummary>& projects) {
  std::ostringstream os;
  os << "[";
  for (size_t i = 0; i < projects.size(); ++i) {
    if (i > 0) os << ",";
    const auto& p = projects[i];
    os << "{\"tool_id\":\"" << JsonEscape(p.tool_id) << "\","
       << "\"id\":\"" << JsonEscape(p.id) << "\","
       << "\"name\":\"" << JsonEscape(p.name) << "\","
       << "\"path\":\"" << JsonEscape(p.path) << "\"}";
  }
  os << "]";
  return os.str();
}

std::string BuildSessionsJson(const std::vector<ProjectSummary>& projects) {
  auto raw_sessions = ListToolSessions("all", 60);

  // Interleave sessions across tools (round-robin) so every tool gets fair coverage
  // even when we enforce a safe single-message payload budget for the IM relay.
  std::map<std::string, std::vector<SessionSummary>> by_tool;
  std::vector<std::string> tool_order;
  for (auto& s : raw_sessions) {
    if (by_tool.find(s.tool_id) == by_tool.end()) {
      tool_order.push_back(s.tool_id);
    }
    by_tool[s.tool_id].push_back(std::move(s));
  }
  std::vector<SessionSummary> sessions;
  sessions.reserve(raw_sessions.size());
  size_t round = 0;
  while (true) {
    bool pushed = false;
    for (const auto& tid : tool_order) {
      auto& vec = by_tool[tid];
      if (round < vec.size()) {
        sessions.push_back(std::move(vec[round]));
        pushed = true;
      }
    }
    if (!pushed) break;
    ++round;
  }

  // Keep total sessions JSON safely under 48 KB so the full node.sync envelope fits cleanly.
  constexpr size_t kMaxSessionsJsonBytes = 48 * 1024;
  std::string out = "[";
  size_t emitted = 0;
  for (size_t i = 0; i < sessions.size(); ++i) {
    const auto& s = sessions[i];
    std::string proj_name;
    std::string proj_path = s.project_path;
    bool matched = false;
    // 1. Exact match by project id or path within same tool
    for (const auto& p : projects) {
      if (p.tool_id == s.tool_id && !s.project_path.empty() &&
          (p.id == s.project_path || p.path == s.project_path)) {
        proj_name = p.name;
        if (!p.path.empty()) proj_path = p.path;
        matched = true;
        break;
      }
    }
    // 2. Exact match by real filesystem path across any tool
    if (!matched && !s.project_path.empty() &&
        (s.project_path[0] == '/' || s.project_path.find('\\') != std::string::npos)) {
      for (const auto& p : projects) {
        if (!p.path.empty() && p.path == s.project_path) {
          proj_name = p.name;
          matched = true;
          break;
        }
      }
      if (!matched) {
        std::string trimmed = s.project_path;
        while (trimmed.size() > 1 && (trimmed.back() == '/' || trimmed.back() == '\\')) {
          trimmed.pop_back();
        }
        std::string base = fs::path(trimmed).filename().string();
        proj_name = base.empty() ? trimmed : base;
        proj_path = trimmed;
        matched = true;
      }
    }
    if (!matched) {
      if (s.project_path == "outside-of-project") {
        proj_name = "未归属项目";
        proj_path.clear();
      } else if (s.tool_id == "antigravity" && s.project_path.size() == 36 &&
                 s.project_path[8] == '-' && s.project_path[13] == '-') {
        // Avoid leaking raw Antigravity projectId UUID when workspace URI is unavailable
        proj_name.clear();
        proj_path.clear();
      } else {
        proj_name = s.project_path;
      }
    }
    std::string custom_title = GetCustomSessionTitle(s.tool_id, s.session_id);
    std::string eff_title = custom_title.empty() ? s.title : custom_title;
    SessionOptions opts = GetToolSessionOptions(s.tool_id, s.session_id);
    std::string eff_model = (!opts.model.empty() && opts.model != "auto" && opts.model != "Auto")
                                ? opts.model
                                : (!s.model.empty() ? s.model : opts.model);
    bool has_pending_a = (s.tool_id == "antigravity") &&
                         DetectPendingToolApproval(s.tool_id, s.session_id).found;
    std::ostringstream item;
    if (emitted > 0) item << ",";
    item << "{\"tool_id\":\"" << JsonEscape(s.tool_id) << "\","
         << "\"runtime_session_id\":\"" << JsonEscape(s.session_id) << "\","
         << "\"title\":\"" << JsonEscape(eff_title) << "\","
         << "\"project_name\":\"" << JsonEscape(proj_name) << "\","
         << "\"project_path\":\"" << JsonEscape(proj_path) << "\","
         << "\"updated_at\":\"" << JsonEscape(s.updated_at) << "\","
         << "\"status\":\"" << JsonEscape(s.status) << "\","
         << "\"has_pending_approval\":" << (has_pending_a ? "true" : "false");
    if (!eff_model.empty()) {
      item << ",\"model\":\"" << JsonEscape(eff_model) << "\"";
    }
    if (!opts.permission_mode.empty()) {
      item << ",\"permission_mode\":\"" << JsonEscape(opts.permission_mode) << "\"";
    }
    item << "}";
    std::string chunk = item.str();
    if (out.size() + chunk.size() + 1 > kMaxSessionsJsonBytes) {
      break;
    }
    out += chunk;
    ++emitted;
  }
  out += "]";
  return out;
}

bool IsTemporarySessionTitle(const std::string& title) {
  std::string t = Trim(title);
  if (t.size() < 6) return false;
  std::string prefix = t.substr(0, 6);
  for (char& ch : prefix) {
    ch = static_cast<char>(std::tolower(static_cast<unsigned char>(ch)));
  }
  return prefix == "[temp]";
}

}  // namespace agent_pocket::dispatcher_detail
