#include "infrastructure/engines/antigravity_engine.hpp"

#include "infrastructure/engines/antigravity_approval_helpers.hpp"
#include "infrastructure/engines/antigravity_artifact_helpers.hpp"
#include "infrastructure/engines/antigravity_project_rpc.hpp"
#include "infrastructure/engines/antigravity_project_store.hpp"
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
#include <sstream>
#include <thread>
#include <unordered_set>

namespace fs = std::filesystem;

namespace agent_pocket {

namespace {

struct AntigravityEndpoint {
  std::string ls_addr;
  std::string csrf;
  bool from_env = false;
};

std::string AntigravityEndpointFile() {
  return HomeDir() + "/.agent-pocket/agy-bridge/endpoint.json";
}

AntigravityEndpoint ResolveEndpoint() {
  AntigravityEndpoint ep;
  ep.ls_addr = GetEnvString("ANTIGRAVITY_LS_ADDRESS");
  ep.csrf = GetEnvString("ANTIGRAVITY_CSRF_TOKEN");
  if (!ep.ls_addr.empty() && !ep.csrf.empty()) {
    ep.from_env = true;
    return ep;
  }
  std::ifstream in(AntigravityEndpointFile());
  if (!in.is_open()) return ep;
  std::stringstream buf;
  buf << in.rdbuf();
  std::string json = buf.str();
  ep.ls_addr = ExtractJsonStringField(json, "ls_address");
  ep.csrf = ExtractJsonStringField(json, "csrf_token");
  return ep;
}

enum class SidecarSendStatus { kOk, kUnavailable, kFailed };

SidecarSendStatus SendViaSidecar(const std::string& session_id,
                                 const std::string& prompt,
                                 const std::string& model = "",
                                 std::string* err_out = nullptr) {
  std::ifstream in(HomeDir() + "/.agent-pocket/agy-bridge/sidecar.json");
  if (!in.is_open()) {
    if (err_out) *err_out = "sidecar_not_ready";
    return SidecarSendStatus::kUnavailable;
  }
  std::stringstream buf;
  buf << in.rdbuf();
  std::string json = buf.str();
  std::string token = ExtractJsonStringField(json, "token");
  int port = 0;
  size_t ppos = json.find("\"port\"");
  if (ppos != std::string::npos) {
    size_t colon = json.find(':', ppos);
    if (colon != std::string::npos) port = std::atoi(json.c_str() + colon + 1);
  }
  if (port <= 0 || token.empty() || session_id.empty()) {
    if (err_out) *err_out = "sidecar_not_ready";
    return SidecarSendStatus::kUnavailable;
  }
  std::string health_cmd =
      "curl -sS --max-time 2 -H " + ShellQuote("x-agent-pocket-token: " + token) + " " +
      ShellQuote("http://127.0.0.1:" + std::to_string(port) + "/health");
  auto hr = RunCommand(health_cmd, "", 3000);
  if (hr.exit_code != 0 || (hr.stdout_text.find("\"ok\": true") == std::string::npos &&
                            hr.stdout_text.find("\"ok\":true") == std::string::npos)) {
    if (err_out) *err_out = "sidecar_unreachable";
    return SidecarSendStatus::kUnavailable;
  }
  std::string body = "{\"conversation_id\":\"" + JsonEscape(session_id) +
                     "\",\"prompt\":\"" + JsonEscape(prompt) + "\"";
  if (!model.empty()) {
    body += ",\"model\":\"" + JsonEscape(model) + "\"";
  }
  body += "}";
  std::string cmd =
      "curl -sS --max-time 25 -X POST -H " + ShellQuote("Content-Type: application/json") +
      " -H " + ShellQuote("x-agent-pocket-token: " + token) + " -d " + ShellQuote(body) + " " +
      ShellQuote("http://127.0.0.1:" + std::to_string(port) + "/send");
  auto r = RunCommand(cmd, "", 27000);
  if (r.exit_code == 0 && (r.stdout_text.find("\"ok\": true") != std::string::npos ||
                           r.stdout_text.find("\"ok\":true") != std::string::npos)) {
    return SidecarSendStatus::kOk;
  }
  if (err_out) {
    std::string e = ExtractJsonStringField(r.stdout_text, "error");
    *err_out = !e.empty() ? e : Trim(r.stdout_text + " " + r.stderr_text);
  }
  return SidecarSendStatus::kFailed;
}

std::string RpcCurl(const AntigravityEndpoint& ep,
                    const std::string& method,
                    const std::string& body,
                    int max_time_sec) {
  return "curl -sS --max-time " + std::to_string(max_time_sec) + " -X POST " +
         ShellQuote("http://" + ep.ls_addr + "/product.v1.ConversationService/" + method) +
         " -H " + ShellQuote("Content-Type: application/json") +
         " -H " + ShellQuote("Connect-Protocol-Version: 1") +
         " -H " + ShellQuote("x-antigravity-csrf-token: " + ep.csrf) +
         " -d " + ShellQuote(body);
}

enum class RpcDeleteStatus { kDeleted, kUnreachable, kFailed };

RpcDeleteStatus TryRpcDeleteConversation(const AntigravityEndpoint& ep,
                                         const std::string& session_id,
                                         std::string* err_out = nullptr) {
  if (ep.ls_addr.empty() || ep.csrf.empty()) return RpcDeleteStatus::kUnreachable;
  auto r = RunCommand(
      RpcCurl(ep, "DeleteConversation",
              "{\"conversationId\":\"" + JsonEscape(session_id) + "\"}", 6),
      "", 7000);
  if (r.exit_code != 0) {
    if (err_out) *err_out = Trim(r.stdout_text + " " + r.stderr_text);
    return RpcDeleteStatus::kUnreachable;
  }
  if (r.stdout_text.find("\"code\":") == std::string::npos ||
      r.stdout_text.find("not_found") != std::string::npos ||
      r.stdout_text.find("NOT_FOUND") != std::string::npos) {
    return RpcDeleteStatus::kDeleted;
  }
  if (err_out) *err_out = Trim(r.stdout_text + " " + r.stderr_text);
  return RpcDeleteStatus::kFailed;
}

int FlushPendingDeletes(const AntigravityEndpoint& ep) {
  if (ep.ls_addr.empty() || ep.csrf.empty()) return 0;
  auto pending = JsonlMirrorStore::ListPendingDeletes("antigravity");
  if (pending.empty()) return 0;
  int flushed = 0;
  for (const auto& sid : pending) {
    auto st = TryRpcDeleteConversation(ep, sid);
    if (st == RpcDeleteStatus::kDeleted) {
      JsonlMirrorStore::RemovePendingDelete("antigravity", sid);
      ++flushed;
    } else if (st == RpcDeleteStatus::kUnreachable) {
      break;
    }
  }
  return flushed;
}

std::vector<std::string> DiscoverAntigravityModels(const AntigravityEndpoint& ep) {
  static std::mutex mu;
  static std::string cached_addr;
  static std::vector<std::string> cached_models;
  std::lock_guard<std::mutex> lk(mu);
  if (!cached_models.empty() && cached_addr == ep.ls_addr) return cached_models;
  if (ep.ls_addr.empty() || ep.csrf.empty()) return {"flash", "pro", "flash_lite"};

  auto r = RunCommand(
      RpcCurl(ep, "CreateConversation", "{\"model\":\"__agent_pocket_list_models__\"}", 3), "",
      4000);
  const std::string marker = "available models:";
  size_t pos = r.stdout_text.find(marker);
  if (pos == std::string::npos) return {"flash", "pro", "flash_lite"};

  std::string tail = r.stdout_text.substr(pos + marker.size());
  size_t end_paren = tail.find(" (error ID:");
  if (end_paren != std::string::npos) tail = tail.substr(0, end_paren);
  size_t end_quote = tail.find('"');
  if (end_quote != std::string::npos) tail = tail.substr(0, end_quote);

  std::vector<std::string> parsed;
  std::stringstream ss(tail);
  std::string item;
  while (std::getline(ss, item, ',')) {
    std::string m = Trim(item);
    if (!m.empty()) parsed.push_back(m);
  }
  if (parsed.empty()) return {"flash", "pro", "flash_lite"};
  cached_addr = ep.ls_addr;
  cached_models = parsed;
  return cached_models;
}

}  // namespace

bool AntigravityEngine::IsDesktopAppRunning() {
#ifdef _WIN32
  return HasWindowsProcess({"Antigravity.exe"});
#elif defined(__APPLE__)
  return PgrepMatch("Antigravity\\.app/Contents/MacOS/Antigravity");
#else
  return PgrepMatch("antigravity", true);
#endif
}

ToolCheckResult AntigravityEngine::Check() {
  ToolCheckResult r;
  r.id = Id();
  r.display_name = DisplayName();
  r.mode = "desktop_live";
  r.models = {"flash", "pro", "flash_lite"};
  r.default_model = "flash";
  r.permission_modes = {"auto", "ask", "turbo", "plan"};
  r.default_permission_mode = "auto";
  r.supports_session_config = true;
  r.supports_model_switch_in_session = true;

#ifdef _WIN32
  std::string local_app = GetEnvString("LOCALAPPDATA");
  bool app_installed = !local_app.empty() &&
      (PathExists(local_app + "\\Programs\\Antigravity\\Antigravity.exe") ||
       PathExists(local_app + "\\Programs\\antigravity\\Antigravity.exe"));
#else
  bool app_installed = PathExists("/Applications/Antigravity.app") ||
                       PathExists(HomeDir() + "/Applications/Antigravity.app");
#endif
  r.app_running = IsDesktopAppRunning();
  auto ep = ResolveEndpoint();
  std::string brain_dir = HomeDir() + "/.gemini/antigravity/brain";
  bool plugin_installed =
      PathExists(HomeDir() + "/.gemini/config/plugins/agent-pocket-bridge/hooks.json");

  if (!app_installed && ep.ls_addr.empty() && !r.app_running) {
    r.state = ToolState::kNotInstalled;
    r.detail = "未检测到 Antigravity 桌面端";
    r.fix_hint = "安装 Antigravity 桌面端后重新运行 agent-pocket doctor";
    return r;
  }
  if (!ep.ls_addr.empty() && !ep.csrf.empty()) {
    auto out = RunCommand(RpcCurl(ep, "ListConversations", "{\"pageSize\": 100}", 3), "", 4000);
    if (out.exit_code == 0 && out.stdout_text.find("\"conversations\"") != std::string::npos) {
      r.models = DiscoverAntigravityModels(ep);
      if (!r.models.empty()) {
        r.default_model = r.models.front();
        for (const auto& m : r.models) {
          if (m == "gemini-4-neon-medium") {
            r.default_model = m;
            break;
          }
        }
      }
      int flushed = FlushPendingDeletes(ep);
      int count = 0;
      size_t pos = 0;
      while ((pos = out.stdout_text.find("\"rootConversationId\"", pos)) != std::string::npos) {
        ++count;
        pos += 20;
      }
      r.session_count = count > flushed ? (count - flushed) : 0;
      r.state = ToolState::kReady;
      r.app_running = true;
      r.detail = ep.from_env
                     ? "ConversationService 在线（桌面侧边栏实时联动）"
                     : "ConversationService 在线（已通过 Bridge 自动发现，桌面侧边栏实时联动）";
      return r;
    }
  }
  if (PathExists(brain_dir)) {
    std::error_code ec;
    for (const auto& entry : fs::directory_iterator(brain_dir, ec)) {
      if (entry.is_directory(ec)) ++r.session_count;
    }
  }
  if (plugin_installed) {
    if (!r.app_running) {
      r.state = ToolState::kNotRunning;
      r.detail = "Antigravity 桌面端未启动（已装桥接插件，打开即可实时联动）";
      r.fix_hint = "在电脑上打开 Antigravity 桌面端，或直接点击一键启动";
    } else {
      r.state = ToolState::kNeedsSetup;
      r.detail = "Antigravity 桌面端已运行，等待自动同步本地端点";
      r.fix_hint = "在 Antigravity 中打开任意会话即可自动热生效（无需重跑安装）";
    }
  } else {
    r.state = ToolState::kNeedsSetup;
    r.detail = "已安装桌面端，尚未安装 Antigravity Bridge 桥接插件";
    r.fix_hint = "重新运行一键安装脚本即可自动装入桥接插件并绑定本地服务";
  }
  return r;
}

ActionResult AntigravityEngine::LaunchDesktopApp() {
  std::string local_app = GetEnvString("LOCALAPPDATA");
  return LaunchDesktopByPlatform(
      Id(), IsDesktopAppRunning(),
      {local_app + "\\Programs\\Antigravity\\Antigravity.exe",
       local_app + "\\Programs\\antigravity\\Antigravity.exe"},
      {"Antigravity"}, {"antigravity"});
}

namespace {

std::vector<nlohmann::json> FetchAntigravityConversations(const AntigravityEndpoint& ep,
                                                          int max_items,
                                                          const std::string& project_id_filter = "") {
  std::vector<nlohmann::json> out;
  if (ep.ls_addr.empty() || ep.csrf.empty() || max_items <= 0) return out;
  std::string page_token;
  for (int page = 0; page < 5 && static_cast<int>(out.size()) < max_items; ++page) {
    int page_size = std::min(100, max_items - static_cast<int>(out.size()));
    nlohmann::json req = {{"pageSize", page_size}};
    if (!project_id_filter.empty()) req["projectId"] = project_id_filter;
    if (!page_token.empty()) req["pageToken"] = page_token;
    auto r = RunCommand(RpcCurl(ep, "ListConversations", req.dump(), 4), "", 5000);
    nlohmann::json resp;
    if (r.exit_code != 0 || !ParseJsonText(r.stdout_text, &resp) || !resp.is_object() ||
        !resp.contains("conversations") || !resp["conversations"].is_array()) {
      break;
    }
    const auto& batch = resp["conversations"];
    if (batch.empty()) break;
    for (const auto& c : batch) {
      if (c.is_object()) out.push_back(c);
      if (static_cast<int>(out.size()) >= max_items) break;
    }
    page_token = JsonString(resp, "nextPageToken");
    if (page_token.empty()) break;
  }
  return out;
}

SessionSummary AntigravityConvToSummary(const std::string& tool_id,
                                        const nlohmann::json& c,
                                        const agy_projects::ProjectLookup& lk) {
  SessionSummary s;
  s.tool_id = tool_id;
  s.session_id = JsonString(c, "id");
  if (c.contains("annotations") && c["annotations"].is_object()) {
    s.title = SanitizeInlineText(JsonString(c["annotations"], "title"));
  }
  if (c.contains("state") && c["state"].is_object()) {
    const auto& st = c["state"];
    if (s.title.empty()) s.title = SanitizeInlineText(JsonString(st, "summary"));
    s.status = JsonString(st, "runState");
    s.updated_at = JsonString(st, "updateTime");
  }
  std::string pid = (c.contains("metadata") && c["metadata"].is_object())
                        ? JsonString(c["metadata"], "projectId")
                        : "";
  if (pid == "outside-of-project") {
    s.project_path = pid;
  } else {
    auto pit = lk.pid_info.find(pid);
    auto cit = lk.conv_info.find(s.session_id);
    if (pit != lk.pid_info.end() && !pit->second.second.empty()) {
      s.project_path = pit->second.second;
    } else if (cit != lk.conv_info.end() && !cit->second.second.empty()) {
      s.project_path = cit->second.second;
    } else {
      s.project_path = pid;
    }
  }
  return s;
}

}  // namespace

std::vector<ProjectSummary> AntigravityEngine::ListProjects() {
  auto ep = ResolveEndpoint();
  static std::mutex proj_cache_mu;
  static std::string proj_cache_addr;
  static std::chrono::steady_clock::time_point proj_cache_at{};
  static std::vector<ProjectSummary> proj_cache;
  {
    std::lock_guard<std::mutex> g(proj_cache_mu);
    auto now = std::chrono::steady_clock::now();
    if (!proj_cache.empty() && proj_cache_addr == ep.ls_addr &&
        (now - proj_cache_at) < std::chrono::seconds(30)) {
      return proj_cache;
    }
  }

  std::vector<ProjectSummary> out;
  std::unordered_set<std::string> emitted_pids;
  std::vector<ProjectSummary> authoritative;
  bool live_ok = false;

  if (!ep.ls_addr.empty() && !ep.csrf.empty()) {
    authoritative = agy_projects::ListLiveProjects(ep.ls_addr, ep.csrf, Id(), &live_ok);
  }
  if (!live_ok) {
    authoritative = agy_projects::LoadConfiguredProjects(Id());
  }

  std::map<std::string, ProjectSummary> by_pid;
  for (const auto& p : authoritative) {
    if (!p.id.empty()) by_pid[p.id] = p;
  }

  if (!ep.ls_addr.empty() && !ep.csrf.empty()) {
    auto convs = FetchAntigravityConversations(ep, 300);
    if (!convs.empty()) {
      auto lk = agy_projects::LoadProjectLookup();
      std::vector<std::string> pids_order;
      std::unordered_set<std::string> seen_pids;
      for (const auto& c : convs) {
        std::string pid = (c.contains("metadata") && c["metadata"].is_object())
                              ? JsonString(c["metadata"], "projectId")
                              : "";
        std::string cid = JsonString(c, "id");
        if (pid.empty() || pid == "outside-of-project") continue;
        if (seen_pids.insert(pid).second) pids_order.push_back(pid);
        auto cit = lk.conv_info.find(cid);
        if (cit != lk.conv_info.end() && lk.pid_info.count(pid) == 0) {
          lk.pid_info[pid] = cit->second;
        }
      }

      for (const auto& pid : pids_order) {
        auto live_it = by_pid.find(pid);
        if (live_it != by_pid.end()) {
          emitted_pids.insert(pid);
          out.push_back(live_it->second);
          continue;
        }
        if (live_ok) continue;
        auto it = lk.pid_info.find(pid);
        if (it == lk.pid_info.end()) continue;
        std::string name = it->second.first;
        std::string path = StripTrailingSlash(it->second.second);
        if (name.empty()) name = BasenameOfPath(path);
        if (name.empty()) name = pid.substr(0, 8);
        ProjectSummary ps;
        ps.tool_id = Id();
        ps.id = pid;
        ps.name = SanitizeInlineText(name);
        ps.path = SanitizeInlineText(path);
        emitted_pids.insert(pid);
        out.push_back(std::move(ps));
      }
    }
  }

  for (auto& cp : authoritative) {
    if (emitted_pids.insert(cp.id).second) {
      out.push_back(std::move(cp));
    }
  }
  {
    std::lock_guard<std::mutex> g(proj_cache_mu);
    proj_cache_addr = ep.ls_addr;
    proj_cache_at = std::chrono::steady_clock::now();
    proj_cache = out;
  }
  return out;
}

std::vector<SessionSummary> AntigravityEngine::ListSessions(int limit) {
  agy_approval::TouchConnectorHeartbeat();
  std::vector<SessionSummary> out;
  auto ep = ResolveEndpoint();
  if (ep.ls_addr.empty() || ep.csrf.empty()) return out;
  FlushPendingDeletes(ep);
  auto pending_vec = JsonlMirrorStore::ListPendingDeletes(Id());
  std::unordered_set<std::string> pending_set(pending_vec.begin(), pending_vec.end());

  auto convs = FetchAntigravityConversations(ep, limit);
  auto lk = agy_projects::LoadProjectLookup();
  for (const auto& c : convs) {
    SessionSummary s = AntigravityConvToSummary(Id(), c, lk);
    if (!s.session_id.empty() && pending_set.find(s.session_id) == pending_set.end()) {
      out.push_back(std::move(s));
      if (static_cast<int>(out.size()) >= limit) break;
    }
  }
  return out;
}

std::vector<SessionSummary> AntigravityEngine::ListSessionsForProject(
    const std::string& project_path, int limit) {
  std::vector<SessionSummary> out;
  std::string target = agy_projects::NormalizeDirectoryPath(project_path);
  if (target.empty() || limit <= 0) return out;
  auto ep = ResolveEndpoint();
  if (ep.ls_addr.empty() || ep.csrf.empty()) return out;
  FlushPendingDeletes(ep);
  auto pending_vec = JsonlMirrorStore::ListPendingDeletes(Id());
  std::unordered_set<std::string> pending_set(pending_vec.begin(), pending_vec.end());

  auto lk = agy_projects::LoadProjectLookup();
  std::vector<std::string> matched_pids;
  for (const auto& [pid, info] : lk.pid_info) {
    if (agy_projects::NormalizeDirectoryPath(info.second) == target) matched_pids.push_back(pid);
  }
  std::unordered_set<std::string> seen_sids;
  if (!matched_pids.empty()) {
    for (const auto& pid : matched_pids) {
      for (const auto& c : FetchAntigravityConversations(ep, limit, pid)) {
        SessionSummary s = AntigravityConvToSummary(Id(), c, lk);
        if (s.session_id.empty() || pending_set.count(s.session_id) > 0 ||
            !seen_sids.insert(s.session_id).second) {
          continue;
        }
        s.project_path = target;
        out.push_back(std::move(s));
        if (static_cast<int>(out.size()) >= limit) return out;
      }
    }
    return out;
  }
  for (const auto& c : FetchAntigravityConversations(ep, 300)) {
    SessionSummary s = AntigravityConvToSummary(Id(), c, lk);
    if (s.session_id.empty() || pending_set.count(s.session_id) > 0) continue;
    if (agy_projects::NormalizeDirectoryPath(s.project_path) == target) {
      out.push_back(std::move(s));
      if (static_cast<int>(out.size()) >= limit) break;
    }
  }
  return out;
}

std::vector<SessionMessage> AntigravityEngine::ReadSession(const std::string& session_id,
                                                           int max_messages) {
  std::vector<SessionMessage> msgs;
  auto push_trimmed = [&](const std::string& role, const std::string& text) {
    std::string t = Trim(text);
    if (!t.empty()) msgs.push_back({role, t});
  };
  std::string brain_root = HomeDir() + "/.gemini/antigravity/brain";
  std::string path = brain_root + "/" + session_id + "/.system_generated/logs/transcript.jsonl";
  if (!PathExists(path)) path = FindSessionFileByPrefix(brain_root, session_id, "transcript.jsonl");
  std::ifstream in(path);
  std::string line;
  bool awaiting_ask_answer = false;
  while (std::getline(in, line)) {
    if (line.find("\"type\":\"USER_INPUT\"") != std::string::npos) {
      awaiting_ask_answer = false;
      push_trimmed("user", ExtractTagInner(ExtractJsonStringField(line, "content"), "USER_REQUEST"));
    } else if (line.find("\"type\":\"SYSTEM_MESSAGE\"") != std::string::npos) {
      std::string inner = ExtractTagInner(ExtractJsonStringField(line, "content"), "SYSTEM_MESSAGE");
      const std::string marker = "用户在手机端继续追问（请直接在当前会话回复并执行）：";
      size_t pos = inner.find(marker);
      if (pos != std::string::npos) {
        awaiting_ask_answer = false;
        push_trimmed("user", inner.substr(pos + marker.size()));
      }
    } else if (line.find("\"type\":\"PLANNER_RESPONSE\"") != std::string::npos) {
      awaiting_ask_answer = (line.find("\"name\":\"ask_question\"") != std::string::npos ||
                             line.find("\"name\": \"ask_question\"") != std::string::npos);
      push_trimmed("assistant", ExtractJsonStringField(line, "content"));
      agy_artifacts::AppendArtifactsFromPlannerLine(line, &msgs);
    } else if (awaiting_ask_answer && line.find("\"type\":\"GENERIC\"") != std::string::npos) {
      std::string content = ExtractJsonStringField(line, "content");
      size_t a1_pos = content.find("\nA1:");
      if (a1_pos == std::string::npos && content.rfind("A1:", 0) == 0) a1_pos = 0;
      if (a1_pos != std::string::npos) {
        std::string ans = Trim(a1_pos == 0 ? content : content.substr(a1_pos + 1));
        if (!ans.empty()) push_trimmed("user", ans);
        awaiting_ask_answer = false;
      }
    }
  }
  if (static_cast<int>(msgs.size()) > max_messages) {
    msgs.erase(msgs.begin(), msgs.end() - max_messages);
  }
  return msgs;
}

std::string AntigravityEngine::DetectSessionModel(const std::string& session_id) {
  if (session_id.empty()) return "";
  std::string brain_root = HomeDir() + "/.gemini/antigravity/brain";
  std::string path = brain_root + "/" + session_id + "/.system_generated/logs/transcript.jsonl";
  if (!PathExists(path)) path = FindSessionFileByPrefix(brain_root, session_id, "transcript.jsonl");
  if (path.empty()) return "";
  std::ifstream in(path);
  std::string line, model;
  while (std::getline(in, line)) {
    if (line.find("PLANNER_RESPONSE") == std::string::npos) continue;
    nlohmann::json d;
    if (!ParseJsonText(line, &d) || !d.is_object()) continue;
    if (JsonString(d, "type") != "PLANNER_RESPONSE") continue;
    std::string m = SanitizeInlineText(JsonString(d, "model"));
    if (!m.empty()) model = std::move(m);
  }
  return model;
}

ActionResult AntigravityEngine::CreateSession(const std::string& cwd,
                                              const std::string& prompt,
                                              const std::string& title,
                                              const std::string& project_id,
                                              const ToolProgressFn& /*on_progress*/,
                                              const SessionOptions& options) {
  ActionResult res;
  res.tool_id = Id();
  res.mode = "desktop_live";
  auto ep = ResolveEndpoint();
  if (ep.ls_addr.empty() || ep.csrf.empty()) {
    res.error_code = "TOOL_NOT_READY";
    res.error_message = "未检测到 Antigravity 本地服务端点";
    res.fix_hint = "请打开 Antigravity 桌面端并进入任意会话，连接器会自动同步端点";
    return res;
  }
  std::string resolved_pid = Trim(project_id);
  std::string effective_cwd = Trim(cwd);
  agy_projects::EnsureProjectResult ensured;
  if (!resolved_pid.empty() || !effective_cwd.empty()) {
    ensured = agy_projects::ResolveExistingLiveProject(ep.ls_addr, ep.csrf, resolved_pid,
                                                       effective_cwd);
    if (!ensured.ok) {
      res.error_code = ensured.error_code;
      res.error_message = ensured.error_message;
      res.fix_hint = ensured.fix_hint;
      return res;
    }
    resolved_pid = ensured.project_id;
    if (!ensured.project_path.empty()) effective_cwd = ensured.project_path;
  }

  std::string safe_title = title.empty() ? JsonlMirrorStore::TruncateUtf8Safe(prompt, 48) : title;
  std::string eff_model = options.model.empty() ? "flash" : options.model;
  nlohmann::json req = {
      {"title", safe_title},
      {"model", eff_model},
      {"tags", nlohmann::json::array({"agent-pocket"})},
      {"prompt", nlohmann::json::array({nlohmann::json{{"text", prompt}}})},
  };
  if (!resolved_pid.empty()) req["projectId"] = resolved_pid;
  const std::string body = req.dump();

  ExecResult r = RunCommand(RpcCurl(ep, "CreateConversation", body, 10), effective_cwd, 12000);

  if (r.exit_code == 0) {
    nlohmann::json resp;
    std::string actual_pid;
    if (ParseJsonText(r.stdout_text, &resp) && resp.is_object()) {
      const nlohmann::json conv =
          (resp.contains("conversation") && resp["conversation"].is_object())
              ? resp["conversation"]
              : resp;
      res.session_id = JsonString(conv, "id");
      if (conv.contains("metadata") && conv["metadata"].is_object()) {
        actual_pid = JsonString(conv["metadata"], "projectId");
      }
    } else {
      res.session_id = ExtractJsonStringField(r.stdout_text, "id");
    }

    if (!res.session_id.empty()) {
      if (!resolved_pid.empty() && actual_pid != resolved_pid) {
        res.error_code = "PROJECT_BIND_FAILED";
        res.error_message = "Antigravity 会话未能绑定到目标项目（期望 " + resolved_pid +
                            "，实际 " + (actual_pid.empty() ? "空" : actual_pid) + "）";
        res.fix_hint = "请确认 Antigravity 桌面端已加载 ~/.gemini/config/projects 配置后重试";
        return res;
      }
      std::string sess_dir = HomeDir() + "/.agent-pocket/agy-bridge/sessions";
      std::error_code ec;
      fs::create_directories(sess_dir, ec);
      std::ofstream af(sess_dir + "/" + res.session_id + ".active");
      af << "1\n";
      agy_approval::TouchConnectorHeartbeat();
      if (!options.permission_mode.empty()) {
        ApplySessionOptions(res.session_id, options);
      }
      res.ok = true;
      res.reply_text = !ensured.project_name.empty()
                           ? ("已在 Antigravity 项目（" + ensured.project_name +
                              "）创建会话并启动执行（桌面侧边栏实时可见）")
                           : "已在 Antigravity 创建会话并启动执行（桌面侧边栏实时可见）";
      return res;
    }
  }
  res.error_code = "CREATE_FAILED";
  res.error_message = Trim(r.stdout_text + " " + r.stderr_text);
  return res;
}

ActionResult AntigravityEngine::ApplySessionOptions(const std::string& session_id,
                                                    const SessionOptions& options) {
  ActionResult res;
  res.ok = true;
  res.tool_id = Id();
  res.session_id = session_id;
  res.mode = "hook_live_permission";
  if (!session_id.empty() && !options.permission_mode.empty()) {
    std::string mode = options.permission_mode;
    if (mode == "plan" || mode == "ask" || mode == "auto" || mode == "turbo") {
      std::string sess_dir = HomeDir() + "/.agent-pocket/agy-bridge/sessions";
      std::error_code ec;
      fs::create_directories(sess_dir, ec);
      std::ofstream pf(sess_dir + "/" + session_id + ".permission", std::ios::trunc);
      pf << mode << "\n";
      if (mode != "auto" && mode != "turbo") {
        fs::remove(sess_dir + "/" + session_id + ".allow_session", ec);
        fs::remove(sess_dir + "/" + session_id + ".allow_commands.json", ec);
      }
    }
  }
  res.reply_text = "已实时更新 Antigravity 会话权限";
  return res;
}

ActionResult AntigravityEngine::SendMessage(const std::string& session_id,
                                            const std::string& /*cwd*/,
                                            const std::string& prompt,
                                            const std::string& /*mode_override*/,
                                            const ToolProgressFn& /*on_progress*/,
                                            const SessionOptions& options) {
  ActionResult res;
  res.tool_id = Id();
  res.session_id = session_id;
  if (session_id.empty()) {
    res.error_code = "INVALID_SESSION";
    res.error_message = "缺少 Antigravity 会话 ID，无法在原会话回复";
    return res;
  }
  if (!options.permission_mode.empty()) {
    ApplySessionOptions(session_id, options);
  }

  std::string bridge_root = HomeDir() + "/.agent-pocket/agy-bridge";
  std::string pending_q = bridge_root + "/pending/" + session_id + ".question.json";
  std::error_code ec;

  if (PathExists(pending_q)) {
    std::string inbox_dir = bridge_root + "/inbox";
    fs::create_directories(inbox_dir, ec);
    std::string tmp = inbox_dir + "/" + session_id + ".answer.json.tmp";
    { std::ofstream out(tmp); out << "{\"answer\":\"" << JsonEscape(prompt) << "\"}"; }
    fs::rename(tmp, inbox_dir + "/" + session_id + ".answer.json", ec);
    res.ok = true;
    res.mode = "hook_live_question";
    res.reply_text = "已将你的选择直接注入原 Antigravity 会话继续执行";
    return res;
  }

  auto cur_q = DetectPendingQuestion(session_id);
  if (cur_q.found && !cur_q.can_reply_remotely) {
    res.error_code = "DESKTOP_QUESTION_PENDING";
    res.error_message = "该会话正停在电脑端 Antigravity 提问弹窗上，无法远程注入原会话";
    res.fix_hint = "请先在电脑 Antigravity 窗口完成选择或取消该提问，再继续在本会话回复";
    return res;
  }

  std::string sess_dir = bridge_root + "/sessions";
  std::string active_path = sess_dir + "/" + session_id + ".active";
  bool had_active = PathExists(active_path);
  fs::create_directories(sess_dir, ec);
  { std::ofstream af(active_path); af << "1\n"; }
  agy_approval::TouchConnectorHeartbeat();

  std::string sidecar_err;
  std::string eff_model = Trim(options.model);
  if (eff_model.empty()) {
    eff_model = Trim(SessionConfigStore::Load(Id(), session_id).model);
  }
  auto st = SendViaSidecar(session_id, prompt, eff_model, &sidecar_err);
  if (st == SidecarSendStatus::kOk) {
    res.ok = true;
    res.mode = "sidecar_live";
    res.reply_text = "已将消息直接发回原 Antigravity 会话继续执行";
    return res;
  }
  if (!had_active) fs::remove(active_path, ec);

  if (st == SidecarSendStatus::kUnavailable) {
    res.error_code = "SIDECAR_NOT_READY";
    res.error_message = "Antigravity 原会话续聊服务未就绪";
    res.fix_hint = "请确认电脑端 Antigravity 已打开并启用了 agent-pocket-bridge 插件";
    return res;
  }
  res.error_code = "SIDECAR_SEND_FAILED";
  res.error_message = sidecar_err.empty() ? "向原 Antigravity 会话发送消息失败"
                                          : ("向原 Antigravity 会话发送失败: " + sidecar_err);
  return res;
}

ActionResult AntigravityEngine::UpdateSession(const std::string& session_id,
                                              const std::string& new_title,
                                              bool archive_flag) {
  ActionResult res;
  res.tool_id = Id();
  res.session_id = session_id;
  auto ep = ResolveEndpoint();
  if (!ep.ls_addr.empty() && !ep.csrf.empty()) {
    std::ostringstream ann;
    ann << "{";
    bool first = true;
    if (!new_title.empty()) {
      ann << "\"title\":\"" << JsonEscape(new_title) << "\"";
      first = false;
    }
    if (archive_flag) {
      if (!first) ann << ",";
      ann << "\"archived\":true";
    }
    ann << "}";
    std::string body = "{\"conversationId\":\"" + JsonEscape(session_id) +
                       "\",\"annotations\":" + ann.str() + "}";
    auto r = RunCommand(RpcCurl(ep, "UpdateConversation", body, 6), "", 7000);
    if (r.exit_code == 0 && r.stdout_text.find("\"code\":") == std::string::npos) {
      res.ok = true;
      res.mode = "desktop_live";
      res.reply_text = "已同步更新 Antigravity 会话";
      return res;
    }
    res.error_code = "UPDATE_FAILED";
    res.error_message = Trim(r.stdout_text + " " + r.stderr_text);
    return res;
  }
  res.ok = true;
  res.mode = "local_meta";
  res.reply_text = "已更新会话标题";
  return res;
}

ActionResult AntigravityEngine::DeleteSession(const std::string& session_id) {
  ActionResult res;
  res.tool_id = Id();
  res.session_id = session_id;
  if (session_id.empty()) {
    res.error_code = "INVALID_SESSION_ID";
    res.error_message = "会话 ID 为空";
    return res;
  }
  auto ep = ResolveEndpoint();
  std::string err;
  auto st = TryRpcDeleteConversation(ep, session_id, &err);
  if (st == RpcDeleteStatus::kDeleted) {
    JsonlMirrorStore::RemovePendingDelete(Id(), session_id);
    res.ok = true;
    res.mode = "desktop_live";
    res.reply_text = "已删除 Antigravity 会话";
    return res;
  }
  if (st == RpcDeleteStatus::kUnreachable) {
    JsonlMirrorStore::EnqueuePendingDelete(Id(), session_id);
    res.ok = true;
    res.mode = "pending_delete";
    res.reply_text = "Antigravity 桌面端未运行，已加入待删队列，打开后将自动同步删除";
    return res;
  }
  res.error_code = "DELETE_FAILED";
  res.error_message = err;
  return res;
}

void AntigravityEngine::NotifyMobileSessionViewed(const std::string& session_id) {
  agy_approval::MarkSessionMobileViewed(session_id);
}

bool AntigravityEngine::IsSessionRunning(const std::string& session_id) {
  if (session_id.empty()) return false;
  auto ep = ResolveEndpoint();
  if (ep.ls_addr.empty() || ep.csrf.empty()) return false;
  auto st = RunCommand(
      RpcCurl(ep, "GetConversation", "{\"conversationId\":\"" + JsonEscape(session_id) + "\"}", 3),
      "", 4000);
  return st.stdout_text.find("RUN_STATE_RUNNING") != std::string::npos;
}

PendingInteraction AntigravityEngine::DetectPendingQuestion(const std::string& session_id) {
  PendingInteraction out;
  if (session_id.empty()) return out;
  std::string hook_q =
      HomeDir() + "/.agent-pocket/agy-bridge/pending/" + session_id + ".question.json";
  if (PathExists(hook_q)) {
    std::ifstream qf(hook_q);
    std::ostringstream qss;
    qss << qf.rdbuf();
    std::string qjson = Trim(qss.str());
    if (!qjson.empty()) {
      out.found = true;
      out.can_reply_remotely = true;
      out.data_json = qjson;
      return out;
    }
  }
  std::string tr_path = HomeDir() + "/.gemini/antigravity/brain/" + session_id +
                        "/.system_generated/logs/transcript.jsonl";
  if (!PathExists(tr_path)) return out;
  // A native Antigravity ask_question prompt keeps the conversation in RUN_STATE_RUNNING while
  // waiting for user input. If ConversationService is reachable and reports idle, any trailing
  // ask_question in the transcript was already cancelled or terminated on desktop.
  auto ep = ResolveEndpoint();
  if (!ep.ls_addr.empty() && !ep.csrf.empty()) {
    auto st = RunCommand(
        RpcCurl(ep, "GetConversation",
                "{\"conversationId\":\"" + JsonEscape(session_id) + "\"}", 2),
        "", 3000);
    if (st.exit_code == 0 && st.stdout_text.find("\"runState\"") != std::string::npos &&
        st.stdout_text.find("RUN_STATE_RUNNING") == std::string::npos) {
      return out;
    }
  }
  std::ifstream in(tr_path);
  std::vector<std::string> lines;
  std::string line;
  while (std::getline(in, line)) {
    std::string t = Trim(line);
    if (!t.empty()) lines.push_back(std::move(t));
  }
  std::vector<nlohmann::json> tail_records;
  static const std::regex kAnsRe(R"((^|\n)A\d+:\s)");
  int start = std::max(0, static_cast<int>(lines.size()) - 24);
  for (int i = static_cast<int>(lines.size()) - 1; i >= start; --i) {
    nlohmann::json d;
    if (!ParseJsonText(lines[static_cast<size_t>(i)], &d) || !d.is_object()) continue;
    std::string t = JsonString(d, "type");
    if (t == "USER_INPUT") break;
    if (t == "PLANNER_RESPONSE") {
      if (d.contains("tool_calls") && d["tool_calls"].is_array()) {
        const auto& tcs = d["tool_calls"];
        for (const auto& tc : tcs) {
          if (!tc.is_object() || JsonString(tc, "name") != "ask_question") continue;
          size_t done_generics = 0;
          bool answered_text = false;
          for (const auto& rec : tail_records) {
            std::string rt = JsonString(rec, "type");
            std::string content = JsonString(rec, "content");
            if (rt == "GENERIC" && JsonString(rec, "status") == "DONE") ++done_generics;
            if (rt == "GENERIC" &&
                (std::regex_search(content, kAnsRe) ||
                 content.find("User answered") != std::string::npos ||
                 content.find("用户在手机端") != std::string::npos)) {
              answered_text = true;
            }
            if (rt == "SYSTEM_MESSAGE" && content.find("用户在手机端") != std::string::npos) {
              answered_text = true;
            }
          }
          bool answered = (done_generics >= std::max<size_t>(1, tcs.size())) || answered_text;
          if (!answered && tc.contains("args") && tc["args"].is_object() &&
              tc["args"].contains("questions")) {
            // For active mobile-driven sessions, give pre_ask_question.py a short grace window
            // after PLANNER_RESPONSE is written to transcript.jsonl to create
            // pending/<sid>.question.json before falling back to read-only desktop mode.
            std::string active_path =
                HomeDir() + "/.agent-pocket/agy-bridge/sessions/" + session_id + ".active";
            if (PathExists(active_path)) {
              int64_t created_sec =
                  agy_approval::ParseIso8601UtcEpochSec(JsonString(d, "created_at"));
              int64_t now_sec = agy_approval::NowEpochSec();
              if (created_sec > 0 && (now_sec - created_sec) < 8) {
                return out;
              }
            }
            nlohmann::json qs;
            const auto& raw_qs = tc["args"]["questions"];
            if (raw_qs.is_string()) {
              ParseJsonText(raw_qs.get<std::string>(), &qs);
            } else {
              qs = raw_qs;
            }
            if (qs.is_array() && !qs.empty()) {
              out.found = true;
              out.can_reply_remotely = false;
              out.data_json =
                  nlohmann::json({{"step", JsonInt64(d, "step_index", 0)}, {"questions", qs}})
                      .dump();
            }
          }
          break;
        }
      }
      break;
    }
    tail_records.push_back(std::move(d));
  }
  return out;
}

PendingInteraction AntigravityEngine::DetectPendingApproval(const std::string& session_id) {
  if (session_id.empty()) return {};
  agy_approval::TouchConnectorHeartbeat();
  auto hook = agy_approval::ReadValidHookApproval(session_id);
  if (hook.found) return hook;
  return agy_approval::DetectNativeAntigravityApproval(
      session_id, [this](const std::string& sid) { return IsSessionRunning(sid); });
}

ActionResult AntigravityEngine::SubmitApprovalDecision(const std::string& session_id,
                                                       const std::string& approval_id,
                                                       const std::string& decision,
                                                       const std::string& reason) {
  return agy_approval::SubmitAntigravityHookApproval(session_id, approval_id, decision, reason);
}

}  // namespace agent_pocket
