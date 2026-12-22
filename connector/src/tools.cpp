#include "tools.hpp"

#include "shell_util.hpp"

#include <algorithm>
#include <filesystem>
#include <fstream>
#include <set>
#include <sstream>

namespace fs = std::filesystem;

namespace agent_pocket {

namespace {

constexpr const char* kDshCliPath =
    "/Applications/DeepSeek Harness.app/Contents/Resources/runtime/cli/bin/dsh";

struct DshBridgeEndpoint {
  bool alive = false;
  int port = 0;
  std::string token;
};

struct AntigravityEndpoint {
  std::string ls_addr;
  std::string csrf;
  bool from_env = false;
};

std::string AntigravityEndpointFile() {
  return HomeDir() + "/.agent-pocket/agy-bridge/endpoint.json";
}

void PersistAntigravityEndpoint(const std::string& ls_addr, const std::string& csrf) {
  if (ls_addr.empty() || csrf.empty()) return;
  std::string path = AntigravityEndpointFile();
  std::error_code ec;
  fs::create_directories(fs::path(path).parent_path(), ec);
  std::string tmp = path + ".tmp";
  {
    std::ofstream out(tmp);
    if (!out.is_open()) return;
    out << "{\"ls_address\":\"" << JsonEscape(ls_addr)
        << "\",\"csrf_token\":\"" << JsonEscape(csrf) << "\"}\n";
  }
  RestrictPermissions(tmp, false);
  fs::rename(tmp, path, ec);
}

AntigravityEndpoint ResolveAntigravityEndpoint() {
  AntigravityEndpoint ep;
  ep.ls_addr = GetEnvString("ANTIGRAVITY_LS_ADDRESS");
  ep.csrf = GetEnvString("ANTIGRAVITY_CSRF_TOKEN");
  if (!ep.ls_addr.empty() && !ep.csrf.empty()) {
    ep.from_env = true;
    PersistAntigravityEndpoint(ep.ls_addr, ep.csrf);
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

struct AntigravitySidecarEndpoint {
  int port = 0;
  std::string token;
};

AntigravitySidecarEndpoint ReadAntigravitySidecarEndpoint() {
  AntigravitySidecarEndpoint ep;
  std::string state_path = HomeDir() + "/.agent-pocket/agy-bridge/sidecar.json";
  std::ifstream in(state_path);
  if (!in.is_open()) return ep;
  std::stringstream buf;
  buf << in.rdbuf();
  std::string json = buf.str();
  ep.token = ExtractJsonStringField(json, "token");
  size_t ppos = json.find("\"port\"");
  if (ppos != std::string::npos) {
    size_t colon = json.find(':', ppos);
    if (colon != std::string::npos) {
      ep.port = std::atoi(json.c_str() + colon + 1);
    }
  }
  return ep;
}

enum class SidecarSendStatus {
  kOk,
  kUnavailable,
  kFailed,
};

SidecarSendStatus SendViaAntigravitySidecar(const std::string& session_id,
                                            const std::string& prompt,
                                            std::string* err_out = nullptr) {
  auto ep = ReadAntigravitySidecarEndpoint();
  if (ep.port <= 0 || ep.token.empty() || session_id.empty()) {
    if (err_out) *err_out = "sidecar_not_ready";
    return SidecarSendStatus::kUnavailable;
  }

  // Verify the Sidecar is alive & matches our token before sending so stale sidecar.json
  // cleanly falls back without risking duplicate execution.
  std::string health_cmd =
      "curl -sS --max-time 2 -H " + ShellQuote("x-agent-pocket-token: " + ep.token) + " " +
      ShellQuote("http://127.0.0.1:" + std::to_string(ep.port) + "/health");
  auto hr = RunCommand(health_cmd, "", 3000);
  bool healthy = (hr.exit_code == 0 &&
                  (hr.stdout_text.find("\"ok\": true") != std::string::npos ||
                   hr.stdout_text.find("\"ok\":true") != std::string::npos));
  if (!healthy) {
    if (err_out) *err_out = "sidecar_unreachable";
    return SidecarSendStatus::kUnavailable;
  }

  std::string body = "{\"conversation_id\":\"" + JsonEscape(session_id) +
                     "\",\"prompt\":\"" + JsonEscape(prompt) + "\"}";
  std::string cmd =
      "curl -sS --max-time 25 -X POST -H 'Content-Type: application/json' -H " +
      ShellQuote("x-agent-pocket-token: " + ep.token) + " -d " + ShellQuote(body) + " " +
      ShellQuote("http://127.0.0.1:" + std::to_string(ep.port) + "/send");
  auto r = RunCommand(cmd, "", 27000);
  if (r.exit_code == 0 &&
      (r.stdout_text.find("\"ok\": true") != std::string::npos ||
       r.stdout_text.find("\"ok\":true") != std::string::npos)) {
    return SidecarSendStatus::kOk;
  }
  if (err_out) {
    std::string e = ExtractJsonStringField(r.stdout_text, "error");
    *err_out = !e.empty() ? e : Trim(r.stdout_text + " " + r.stderr_text);
  }
  return SidecarSendStatus::kFailed;
}

DshBridgeEndpoint ProbeDshDesktopBridge() {
  DshBridgeEndpoint ep;
  std::string state_path = HomeDir() + "/.agent-pocket/dsh-bridge.json";
  std::ifstream in(state_path);
  if (!in.is_open()) return ep;
  std::stringstream buf;
  buf << in.rdbuf();
  std::string json = buf.str();
  ep.token = ExtractJsonStringField(json, "token");
  size_t ppos = json.find("\"port\"");
  if (ppos != std::string::npos) {
    size_t colon = json.find(':', ppos);
    if (colon != std::string::npos) {
      ep.port = std::atoi(json.c_str() + colon + 1);
    }
  }
  if (ep.port <= 0 || ep.token.empty()) return ep;
  std::string cmd = "curl -sS --max-time 2 -H " +
                    ShellQuote("x-agent-pocket-token: " + ep.token) + " " +
                    ShellQuote("http://127.0.0.1:" + std::to_string(ep.port) + "/health");
  auto r = RunCommand(cmd, "", 2500);
  if (r.exit_code == 0 && r.stdout_text.find("\"ok\":true") != std::string::npos) {
    ep.alive = true;
  }
  return ep;
}

std::string CursorInstallHint() {
#ifdef _WIN32
  return "PowerShell 执行: irm 'https://cursor.com/install?win32=true' | iex && agent.cmd login";
#else
  return "终端执行: curl -fsS https://cursor.com/install | bash && agent login";
#endif
}

std::string CursorLoginHint() {
#ifdef _WIN32
  return "在电脑 PowerShell / CMD 执行: agent.cmd login（注意带 .cmd 后缀，避免 Windows 将无后缀 agent 当文本打开；在弹出的浏览器点授权即可）";
#else
  return "在电脑终端执行一次: agent login（在弹出的浏览器点授权即可）";
#endif
}

bool IsCursorAuthError(const std::string& text) {
  std::string lower = text;
  std::transform(lower.begin(), lower.end(), lower.begin(),
                 [](unsigned char c) { return static_cast<char>(std::tolower(c)); });
  return lower.find("authentication required") != std::string::npos ||
         lower.find("not logged in") != std::string::npos ||
         lower.find("unauthorized") != std::string::npos ||
         lower.find("please log in") != std::string::npos ||
         lower.find("please login") != std::string::npos ||
         lower.find("run 'agent login'") != std::string::npos ||
         lower.find("run `agent login`") != std::string::npos ||
         lower.find("cursor_api_key") != std::string::npos;
}

std::string FindCursorAgentBin() {
#ifdef _WIN32
  std::string local_app = GetEnvString("LOCALAPPDATA");
  std::vector<std::string> candidates;
  if (!local_app.empty()) {
    candidates.push_back(local_app + "\\cursor-agent\\agent.cmd");
    candidates.push_back(local_app + "\\cursor-agent\\cursor-agent.cmd");
    candidates.push_back(local_app + "\\cursor-agent\\agent.exe");
    candidates.push_back(local_app + "\\cursor-agent\\cursor-agent.exe");
  }
  std::string home = HomeDir();
  if (!home.empty()) {
    candidates.push_back(home + "\\.local\\bin\\agent.cmd");
    candidates.push_back(home + "\\.local\\bin\\agent.exe");
    candidates.push_back(home + "\\.local\\bin\\cursor-agent.cmd");
    candidates.push_back(home + "\\.local\\bin\\cursor-agent.exe");
  }
  for (const auto& c : candidates) {
    if (IsExecutable(c)) return c;
  }
  for (const char* name : {"agent.cmd", "cursor-agent.cmd", "agent.exe", "cursor-agent.exe"}) {
    auto r = RunCommand(std::string("where.exe ") + name + " 2>NUL", "", 2000);
    std::string out = Trim(r.stdout_text);
    if (!out.empty()) {
      size_t nl = out.find_first_of("\r\n");
      std::string first = (nl == std::string::npos) ? out : Trim(out.substr(0, nl));
      if (!first.empty() && IsExecutable(first)) return first;
    }
  }
  return "";
#else
  std::string local_agent = HomeDir() + "/.local/bin/agent";
  if (IsExecutable(local_agent)) return local_agent;
  std::string local_ca = HomeDir() + "/.local/bin/cursor-agent";
  if (IsExecutable(local_ca)) return local_ca;
  auto r = RunCommand("which agent 2>/dev/null || which cursor-agent 2>/dev/null", "", 2000);
  std::string p = Trim(r.stdout_text);
  return (!p.empty() && IsExecutable(p)) ? p : "";
#endif
}

bool IsCursorLoggedIn(const std::string& agent_bin) {
  if (agent_bin.empty()) return false;
  auto st = RunCommand(ShellQuote(agent_bin) + " status 2>&1", "", 4000);
  std::string combined = st.stdout_text + st.stderr_text;
  return st.exit_code == 0 && !IsCursorAuthError(combined);
}

std::string ResolveCursorWorkspace(const std::string& cwd) {
  std::string dir = Trim(cwd);
  if (dir.empty() || dir == "/" || dir == "\\" || !PathExists(dir)) {
    std::string home = HomeDir();
    if (!home.empty() && PathExists(home)) return home;
    return "";
  }
  return dir;
}

std::string FindCodexCommand() {
  auto r = RunCommand("which codex 2>/dev/null", "", 2000);
  std::string p = Trim(r.stdout_text);
  if (!p.empty() && IsExecutable(p)) return ShellQuote(p);
  auto npx = RunCommand("which npx 2>/dev/null", "", 2000);
  if (!Trim(npx.stdout_text).empty()) return "npx -y @openai/codex";
  return "";
}

std::string DetectCodexModel() {
  // Prefer a recent working model from ~/.codex/sessions (avoids unsupported config.toml defaults).
  auto r = RunCommand(
      "find \"$HOME/.codex/sessions\" -name '*.jsonl' -type f 2>/dev/null | sort | tail -n 5 | "
      "xargs grep -oh '\"model\":\"[^\"]*\"' 2>/dev/null | grep -v 'gpt-6.2-sol' | tail -n 1 | cut -d'\"' -f4",
      "", 3000);
  std::string m = Trim(r.stdout_text);
  return m.empty() ? "gpt-6-luna" : m;
}

std::string ExtractTagInner(const std::string& s, const std::string& tag) {
  std::string open = "<" + tag + ">";
  std::string close = "</" + tag + ">";
  size_t b = s.find(open);
  if (b == std::string::npos) return Trim(s);
  b += open.size();
  size_t e = s.find(close, b);
  if (e == std::string::npos) return Trim(s.substr(b));
  return Trim(s.substr(b, e - b));
}

std::string FindZstdBin() {
#ifndef _WIN32
  const char* candidates[] = {
      "/opt/homebrew/bin/zstd",
      "/usr/local/bin/zstd",
      "/usr/bin/zstd",
  };
  for (const char* p : candidates) {
    if (IsExecutable(p)) return p;
  }
#endif
  return "zstd";
}

std::string ExtractTextBlockAfterTypeText(const std::string& json) {
  size_t pos = json.rfind("\"type\":\"text\"");
  if (pos == std::string::npos) return "";
  return ExtractJsonStringField(json.substr(pos), "text");
}

std::string FindSessionFileByPrefix(const std::string& root,
                                    const std::string& session_prefix,
                                    const std::string& suffix) {
  if (!PathExists(root) || session_prefix.empty()) return "";
  std::error_code ec;
  for (const auto& entry : fs::recursive_directory_iterator(
           root, fs::directory_options::skip_permission_denied, ec)) {
    if (!entry.is_regular_file(ec)) continue;
    std::string p = entry.path().string();
    if (p.find(session_prefix) != std::string::npos &&
        p.size() >= suffix.size() &&
        p.compare(p.size() - suffix.size(), suffix.size(), suffix) == 0) {
      return p;
    }
  }
  return "";
}

int CountFilesMatching(const std::string& root, const std::string& suffix, int max_depth = 5) {
  if (!PathExists(root)) return 0;
  int count = 0;
  std::error_code ec;
  fs::recursive_directory_iterator it(
      root, fs::directory_options::skip_permission_denied, ec);
  fs::recursive_directory_iterator end;
  while (it != end && !ec) {
    if (it.depth() > max_depth) {
      it.disable_recursion_pending();
    } else if (it->is_regular_file(ec)) {
      std::string name = it->path().filename().string();
      if (name.size() >= suffix.size() &&
          name.compare(name.size() - suffix.size(), suffix.size(), suffix) == 0) {
        ++count;
      }
    }
    it.increment(ec);
  }
  return count;
}

int CountLines(const std::string& path) {
  std::ifstream in(path);
  if (!in.is_open()) return 0;
  int n = 0;
  std::string line;
  while (std::getline(in, line)) {
    if (!line.empty()) ++n;
  }
  return n;
}

ToolCheckResult CheckAntigravity() {
  ToolCheckResult r;
  r.id = "antigravity";
  r.display_name = "Antigravity";
  r.mode = "desktop_live";

#ifdef _WIN32
  std::string local_app = GetEnvString("LOCALAPPDATA");
  bool app_installed =
      !local_app.empty() &&
      (PathExists(local_app + "\\Programs\\Antigravity\\Antigravity.exe") ||
       PathExists(local_app + "\\Programs\\antigravity\\Antigravity.exe"));
#else
  bool app_installed = PathExists("/Applications/Antigravity.app");
#endif
  auto ep = ResolveAntigravityEndpoint();
  std::string brain_dir = HomeDir() + "/.gemini/antigravity/brain";
  bool plugin_installed =
      PathExists(HomeDir() + "/.gemini/config/plugins/agent-pocket-bridge/hooks.json");

  if (!app_installed && ep.ls_addr.empty() && !PathExists(brain_dir)) {
    r.state = ToolState::kNotInstalled;
    r.detail = "未检测到 Antigravity 桌面端";
    r.fix_hint = "安装 Antigravity 桌面端后重新运行 agent-pocket doctor";
    return r;
  }

  if (!ep.ls_addr.empty() && !ep.csrf.empty()) {
    std::string cmd =
        "curl -sS --max-time 3 -X POST " +
        ShellQuote("http://" + ep.ls_addr + "/product.v1.ConversationService/ListConversations") +
        " -H 'Content-Type: application/json' -H 'Connect-Protocol-Version: 1'" +
        " -H " + ShellQuote("x-antigravity-csrf-token: " + ep.csrf) +
        " -d '{\"pageSize\": 100}'";
    auto out = RunCommand(cmd, "", 4000);
    if (out.exit_code == 0 && out.stdout_text.find("\"conversations\"") != std::string::npos) {
      int count = 0;
      size_t pos = 0;
      while ((pos = out.stdout_text.find("\"rootConversationId\"", pos)) != std::string::npos) {
        ++count;
        pos += 20;
      }
      r.session_count = count;
      r.state = ToolState::kReady;
      r.detail = ep.from_env
                     ? "ConversationService 在线（桌面侧边栏实时联动）"
                     : "ConversationService 在线（已通过 Bridge 自动发现，桌面侧边栏实时联动）";
      return r;
    }
  }

  // Fallback count from local brain transcripts
  if (PathExists(brain_dir)) {
    std::error_code ec;
    for (const auto& entry : fs::directory_iterator(brain_dir, ec)) {
      if (entry.is_directory(ec)) ++r.session_count;
    }
  }
  r.state = ToolState::kNeedsSetup;
  if (plugin_installed) {
    r.detail = ep.ls_addr.empty()
                   ? "已安装桥接插件，等待 Antigravity 桌面端上线同步端点"
                   : "Antigravity 桌面端当前未运行或已重启，待自动同步新端点";
    r.fix_hint = "打开 Antigravity 桌面端并进入任意会话即可自动热生效（无需重跑安装）";
  } else {
    r.detail = "已安装桌面端，尚未安装 Antigravity Bridge 桥接插件";
    r.fix_hint = "重新运行一键安装脚本即可自动装入桥接插件并绑定本地服务";
  }
  return r;
}

ToolCheckResult CheckCodex() {
  ToolCheckResult r;
  r.id = "codex";
  r.display_name = "GPT (Codex)";
  r.mode = "desktop_live";

  std::string codex_dir = HomeDir() + "/.codex";
  std::string auth_file = codex_dir + "/auth.json";
  std::string index_file = codex_dir + "/session_index.jsonl";
  bool has_dir = PathExists(codex_dir);
  bool has_auth = PathExists(auth_file);
  r.session_count = CountLines(index_file);
  if (r.session_count == 0) {
    r.session_count = CountFilesMatching(codex_dir + "/sessions", ".jsonl", 4);
  }

  std::string codex_cmd = FindCodexCommand();
  if (!has_dir && codex_cmd.empty()) {
    r.state = ToolState::kNotInstalled;
    r.detail = "未检测到 ~/.codex 或 codex CLI";
    r.fix_hint = "执行: npm i -g @openai/codex && codex login";
    return r;
  }

  if (has_auth && !codex_cmd.empty()) {
    r.state = ToolState::kReady;
    r.detail = "已复用 ~/.codex/auth.json（支持 codex queue 桌面入队与 exec resume）";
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

ToolCheckResult CheckDsh() {
  ToolCheckResult r;
  r.id = "dsh";
  r.display_name = "DSH";
  r.mode = "cli_native";

  std::string dsh_dir = HomeDir() + "/.dsh";
  bool has_cli = IsExecutable(kDshCliPath);
  bool has_dir = PathExists(dsh_dir);
  r.session_count = CountFilesMatching(dsh_dir + "/sessions", ".jsonl.zstd", 4);

  if (!has_cli && !has_dir) {
    r.state = ToolState::kNotInstalled;
    r.detail = "未检测到 DeepSeek Harness.app";
    r.fix_hint = "安装 DeepSeek Harness.app 后重新运行 agent-pocket doctor";
    return r;
  }

  bool has_api_key = !GetEnvString("DEEPSEEK_API_KEY").empty();
  bool has_desktop_cred = PathExists(dsh_dir + "/.credentials.yaml");
  auto bridge = ProbeDshDesktopBridge();

  if (bridge.alive) {
    r.state = ToolState::kReady;
    r.mode = "desktop_live";
    r.detail = "DSH 桌面桥接插件在线（免 Key 复用桌面账号 · 侧边栏实时联动）";
    return r;
  }

  if (has_cli && has_api_key) {
    r.state = ToolState::kReady;
    r.detail = "dsh headless --json 与 --session-id 已就绪（DEEPSEEK_API_KEY 已配置）";
    return r;
  }

  r.state = ToolState::kNeedsSetup;
  if (has_desktop_cred) {
    r.mode = "desktop_live";
    r.detail = "已登录 DSH 桌面账号（免配 API Key；装入 desktop 桥接插件并重启 DSH 即可联动）";
    r.fix_hint = "执行: \"/Applications/DeepSeek Harness.app/Contents/Resources/runtime/cli/bin/dsh\" plugin --profile desktop add /Users/dylan/workspace/Agent-Pocket/connector/plugins/dsh-bridge";
  } else {
    r.detail = "已发现 DSH，待登录账号";
    r.fix_hint = "打开 DeepSeek Harness.app 完成账号登录";
  }
  return r;
}

ToolCheckResult CheckCursor() {
  ToolCheckResult r;
  r.id = "cursor";
  r.display_name = "Grok Build";
  r.mode = "summary_handoff";

#ifdef _WIN32
  std::string local_app = GetEnvString("LOCALAPPDATA");
  bool app_installed = !local_app.empty() &&
      (PathExists(local_app + "\\Programs\\grok-build\\Grok Build.exe") ||
       PathExists(local_app + "\\Programs\\cursor\\Cursor.exe"));
#else
  bool app_installed = PathExists("/Applications/Grok Build.app") || PathExists("/Applications/Cursor.app");
#endif
  std::string grok_sessions = HomeDir() + "/.grok/agent-host-daemon/sessions";
  std::string cursor_projects = HomeDir() + "/.cursor/projects";
  int grok_count = CountFilesMatching(grok_sessions, "meta.json", 2);
  r.session_count = grok_count > 0 ? grok_count : CountFilesMatching(cursor_projects, ".jsonl", 5);
  std::string agent_bin = FindCursorAgentBin();

  if (!app_installed && agent_bin.empty() && !PathExists(grok_sessions) && !PathExists(cursor_projects)) {
    r.state = ToolState::kNotInstalled;
    r.detail = "未检测到 Grok Build（原 Cursor）或 agent CLI";
    r.fix_hint = CursorInstallHint();
    return r;
  }

  if (agent_bin.empty()) {
    r.state = ToolState::kNeedsSetup;
    r.detail = "已发现 IDE 历史 transcript（不碰 state.vscdb），尚未安装 agent CLI";
    r.fix_hint = CursorInstallHint();
    return r;
  }

  if (IsCursorLoggedIn(agent_bin)) {
    r.state = ToolState::kReady;
    r.detail = "Grok Build CLI 已登录（支持 stream-json 续跑与 IDE 历史摘要接力）";
    return r;
  }

  r.state = ToolState::kNeedsSetup;
  r.detail = "Grok Build 命令行尚未授权登录（直接复用你的账号，免配 API Key）";
  r.fix_hint = CursorLoginHint();
  return r;
}

ToolCheckResult CheckPocketManaged() {
  ToolCheckResult r;
  r.id = "pocket";
  r.display_name = "托管线程";
  r.mode = "managed_cli";
  std::string managed_dir = HomeDir() + "/.agent-pocket/managed";
  r.session_count = CountFilesMatching(managed_dir, ".jsonl", 2);
  std::string cmd_bin = FindCodexCommand();
  if (!cmd_bin.empty() && PathExists(HomeDir() + "/.codex/auth.json")) {
    r.state = ToolState::kReady;
    r.detail = "Agent-Pocket 自管持久线程（脱离 IDE 窗口 · 随时无限轮原会话续聊）";
  } else {
    r.state = ToolState::kNeedsSetup;
    r.detail = "需要本机 Codex CLI 登录态作为无头执行后端";
    r.fix_hint = "登录一次 Codex 桌面端或 CLI 即可自动复用";
  }
  return r;
}

}  // namespace

std::vector<ToolCheckResult> RunFourToolDoctor() {
  return {
      CheckAntigravity(),
      CheckCodex(),
      CheckDsh(),
      CheckCursor(),
  };
}

std::vector<ProjectSummary> ListToolProjects(const std::string& tool_filter) {
  std::vector<ProjectSummary> out;
  auto want = [&](const std::string& id) {
    return tool_filter.empty() || tool_filter == "all" || tool_filter == id;
  };

  auto parse_tsv_lines = [&](const std::string& tool_id, const std::string& stdout_text) {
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
  };

  // 1. Antigravity projects (projectId + name + path via ListConversations + conversation_summaries.db)
  if (want("antigravity")) {
    auto ep = ResolveAntigravityEndpoint();
    if (!ep.ls_addr.empty() && !ep.csrf.empty()) {
      const char* py = R"(
import json, os, sqlite3, urllib.parse, urllib.request
addr = os.environ.get("ANTIGRAVITY_LS_ADDRESS", "")
csrf = os.environ.get("ANTIGRAVITY_CSRF_TOKEN", "")
if not addr or not csrf:
    ep_path = os.path.expanduser("~/.agent-pocket/agy-bridge/endpoint.json")
    if os.path.exists(ep_path):
        try:
            ep = json.load(open(ep_path))
            addr = ep.get("ls_address", "")
            csrf = ep.get("csrf_token", "")
        except Exception:
            pass
if not addr or not csrf:
    raise SystemExit(0)
req = urllib.request.Request(
    f"http://{addr}/product.v1.ConversationService/ListConversations",
    data=b'{"pageSize":100}',
    headers={"Content-Type":"application/json","Connect-Protocol-Version":"1","x-antigravity-csrf-token":csrf},
)
with urllib.request.urlopen(req, timeout=4) as resp:
    convs = json.loads(resp.read()).get("conversations", [])

pid_info = {}
# Primary: Antigravity built-in conversation_summaries.db (has project_id -> workspace_uris)
db_path = os.path.expanduser("~/.gemini/antigravity/conversation_summaries.db")
if os.path.exists(db_path):
    try:
        con = sqlite3.connect(f"file:{db_path}?mode=ro", uri=True)
        for pid, uris_raw in con.execute(
            "SELECT project_id, workspace_uris FROM conversation_summaries "
            "WHERE project_id != '' AND workspace_uris != '' AND workspace_uris != '[]' "
            "ORDER BY last_modified_time DESC"
        ):
            if pid in pid_info:
                continue
            try:
                uris = json.loads(uris_raw)
                if isinstance(uris, list) and uris:
                    u = str(uris[0])
                    if u.startswith("file://"):
                        p = urllib.parse.unquote(u[7:])
                    else:
                        p = u
                    p = p.rstrip("/")
                    if p:
                        pid_info[pid] = (os.path.basename(p), p)
            except Exception:
                pass
        con.close()
    except Exception:
        pass

# Secondary fallback: agy-powertools db-events-cache.json
conv_to_proj = {}
cache_path = os.path.expanduser("~/.gemini/antigravity/plugin_data/agy-powertools/db-events-cache.json")
if os.path.exists(cache_path):
    try:
        d = json.load(open(cache_path))
        for fobj in d.get("files", {}).values():
            for ev in fobj.get("events", []):
                cid = ev.get("conversationId")
                if cid and ev.get("projectPath"):
                    conv_to_proj[cid] = (ev.get("projectName", ""), ev.get("projectPath", ""))
    except Exception:
        pass

pids_order = []
seen_pids = set()
for c in convs:
    pid = c.get("metadata", {}).get("projectId", "")
    cid = c.get("id", "")
    if pid and pid != "outside-of-project":
        if pid not in seen_pids:
            seen_pids.add(pid)
            pids_order.append(pid)
        if cid in conv_to_proj and pid not in pid_info:
            pid_info[pid] = conv_to_proj[cid]

for pid in pids_order:
    if pid not in pid_info:
        continue
    name, path = pid_info[pid]
    name = (name or os.path.basename(path) or pid[:8]).replace("\t", " ").replace("\n", " ")
    path = (path or "").replace("\t", " ").replace("\n", " ")
    print(f"{pid}\t{name}\t{path}")
)";
      auto r = RunCommand(std::string("python3 -c ") + ShellQuote(py), "", 5000);
      if (r.exit_code == 0) parse_tsv_lines("antigravity", r.stdout_text);
    }
  }

  // 2. DSH registered workspaces from ~/.dsh/storages/workspace.json
  if (want("dsh")) {
    const char* py = R"(
import json, os
p = os.path.expanduser("~/.dsh/storages/workspace.json")
if not os.path.exists(p):
    raise SystemExit(0)
d = json.load(open(p))
ws_map = d.get("tables", {}).get("workspaces", {})
order = d.get("global", {}).get("workspaceIds", list(ws_map.keys()))
seen = set()
for wid in list(order) + list(ws_map.keys()):
    if wid in seen or wid not in ws_map:
        continue
    seen.add(wid)
    w = ws_map[wid] or {}
    wpath = w.get("path") or ""
    wname = w.get("title") or w.get("name") or os.path.basename(wpath) or wid[:8]
    if wpath:
        print(f"{wid}\t{wname}\t{wpath}")
)";
    auto r = RunCommand(std::string("python3 -c ") + ShellQuote(py), "", 3000);
    if (r.exit_code == 0) parse_tsv_lines("dsh", r.stdout_text);
  }

  // 3. Codex registered local-projects from ~/.codex/.codex-global-state.json
  if (want("codex")) {
    const char* py = R"(
import json, os
p = os.path.expanduser("~/.codex/.codex-global-state.json")
if not os.path.exists(p):
    raise SystemExit(0)
d = json.load(open(p))
projs = d.get("local-projects", {})
for pid, info in list(projs.items())[:100]:
    roots = info.get("rootPaths") or []
    wpath = roots[0] if roots else ""
    wname = info.get("name") or os.path.basename(wpath) or pid[:8]
    if wpath:
        print(f"{pid}\t{wname}\t{wpath}")
)";
    auto r = RunCommand(std::string("python3 -c ") + ShellQuote(py), "", 3000);
    if (r.exit_code == 0) parse_tsv_lines("codex", r.stdout_text);
  }

  // 4. Grok Build (and legacy Cursor fallback) recent workspaces
  if (want("cursor")) {
    const char* py = R"(
import json, os
home = os.path.expanduser("~")
seen = {}
# Primary: Grok Build sessions/*/meta.json workspacePaths (ordered by updatedAtMs)
sess_dir = os.path.join(home, ".grok/agent-host-daemon/sessions")
if os.path.isdir(sess_dir):
    for sid in os.listdir(sess_dir):
        mp = os.path.join(sess_dir, sid, "meta.json")
        if not os.path.isfile(mp):
            continue
        try:
            m = json.load(open(mp))
            if m.get("isArchived"):
                continue
            ts = int(m.get("updatedAtMs") or m.get("createdAtMs") or 0)
            for wp in (m.get("workspacePaths") or []):
                wp = str(wp).rstrip("/")
                if wp and os.path.isdir(wp) and ts > seen.get(wp, -1):
                    seen[wp] = ts
        except Exception:
            pass
# Supplement from Grok Build picker-cache.json
picker = os.path.join(home, ".grok/build-desktop/picker-cache.json")
if os.path.isfile(picker):
    try:
        d = json.load(open(picker))
        for acc in (d.get("accounts") or {}).values():
            rem = ((acc.get("slots") or {}).get("remotes") or {}).get("value") or {}
            for wp, info in rem.items():
                wp = str(wp).rstrip("/")
                ts = int((info or {}).get("atMs") or 0)
                if wp and os.path.isdir(wp) and ts > seen.get(wp, -1):
                    seen[wp] = ts
    except Exception:
        pass
for wp, _ in sorted(seen.items(), key=lambda kv: kv[1], reverse=True)[:100]:
    name = (os.path.basename(wp) or wp).replace("\t", " ").replace("\n", " ")
    print(f"{wp}\t{name}\t{wp}")
)";
    auto r = RunCommand(std::string("python3 -c ") + ShellQuote(py), "", 4000);
    size_t before = out.size();
    if (r.exit_code == 0) parse_tsv_lines("cursor", r.stdout_text);
    // Legacy Cursor fallback if Grok Build has no workspaces
    if (out.size() == before) {
      std::string root = HomeDir() + "/.cursor/projects";
      if (PathExists(root)) {
        std::error_code ec;
        int added = 0;
        for (const auto& entry : fs::directory_iterator(root, ec)) {
          if (!entry.is_directory(ec)) continue;
          std::string slug = entry.path().filename().string();
          if (slug.rfind("Users-", 0) != 0) continue;
          if (!fs::is_directory(entry.path() / "agent-transcripts", ec)) continue;
          ProjectSummary ps;
          ps.tool_id = "cursor";
          ps.id = slug;
          ps.name = slug.size() > 28 ? slug.substr(slug.size() - 28) : slug;
          ps.path = "/" + slug;
          std::replace(ps.path.begin(), ps.path.end(), '-', '/');
          out.push_back(std::move(ps));
          if (++added >= 10) break;
        }
      }
    }
  }

  // 5. Pocket managed thread: reuse deduplicated real workspaces from other tools
  if (want("pocket")) {
    std::set<std::string> seen_paths;
    std::vector<ProjectSummary> base =
        (tool_filter == "all") ? out : ListToolProjects("all");
    for (const auto& p : base) {
      if (p.path.empty() || !PathExists(p.path) || seen_paths.count(p.path)) continue;
      seen_paths.insert(p.path);
      ProjectSummary ps;
      ps.tool_id = "pocket";
      ps.id = p.path;
      ps.name = p.name;
      ps.path = p.path;
      out.push_back(std::move(ps));
    }
  }

  return out;
}

std::vector<SessionSummary> ListToolSessions(const std::string& tool_filter, int limit_per_tool) {
  std::vector<SessionSummary> out;
  auto want = [&](const std::string& id) {
    return tool_filter.empty() || tool_filter == "all" || tool_filter == id;
  };

  // 1. Antigravity via ConversationService
  if (want("antigravity")) {
    auto ep = ResolveAntigravityEndpoint();
    if (!ep.ls_addr.empty() && !ep.csrf.empty()) {
      std::string cmd =
          "curl -sS --max-time 4 -X POST " +
          ShellQuote("http://" + ep.ls_addr + "/product.v1.ConversationService/ListConversations") +
          " -H 'Content-Type: application/json' -H 'Connect-Protocol-Version: 1'" +
          " -H " + ShellQuote("x-antigravity-csrf-token: " + ep.csrf) +
          " -d '{\"pageSize\": " + std::to_string(limit_per_tool) + "}'";
      auto r = RunCommand(cmd, "", 5000);
      if (r.exit_code == 0) {
        // Parse conversation objects simply by splitting on `"id":"`
        size_t pos = 0;
        int added = 0;
        while (added < limit_per_tool && (pos = r.stdout_text.find("{\"id\":\"", pos)) != std::string::npos) {
          size_t next = r.stdout_text.find("{\"id\":\"", pos + 7);
          std::string chunk = (next == std::string::npos)
                                  ? r.stdout_text.substr(pos)
                                  : r.stdout_text.substr(pos, next - pos);
          SessionSummary s;
          s.tool_id = "antigravity";
          s.session_id = ExtractJsonStringField(chunk, "id");
          s.title = ExtractJsonStringField(chunk, "title");
          if (s.title.empty()) s.title = ExtractJsonStringField(chunk, "summary");
          s.status = ExtractJsonStringField(chunk, "runState");
          s.updated_at = ExtractJsonStringField(chunk, "updateTime");
          s.project_path = ExtractJsonStringField(chunk, "projectId");
          if (!s.session_id.empty()) {
            out.push_back(std::move(s));
            ++added;
          }
          pos += 7;
        }
      }
    }
  }

  // 2. Codex via ~/.codex/session_index.jsonl (tail N) + cwd from session_meta
  if (want("codex")) {
    const char* py = R"(
import json, os, subprocess, sys
limit = int(sys.argv[1])
home = os.path.expanduser("~")
idx_path = os.path.join(home, ".codex/session_index.jsonl")
if not os.path.isfile(idx_path):
    raise SystemExit(0)
lines = [l.strip() for l in open(idx_path, errors="ignore") if l.strip()]
recent = []
for raw in reversed(lines[-limit:]):
    try:
        d = json.loads(raw)
        sid = d.get("id", "")
        if sid:
            recent.append((sid, d.get("thread_name", ""), d.get("updated_at", "")))
    except Exception:
        pass
if not recent:
    raise SystemExit(0)
need = {sid for sid, _, _ in recent}
cwd_map = {}
sess_root = os.path.join(home, ".codex/sessions")
if os.path.isdir(sess_root):
    for root, _, files in os.walk(sess_root):
        if not need:
            break
        for fn in files:
            if not (fn.endswith(".jsonl") or fn.endswith(".jsonl.zst")):
                continue
            matched = None
            for sid in list(need):
                if sid in fn:
                    matched = sid
                    break
            if not matched:
                continue
            fp = os.path.join(root, fn)
            first = ""
            try:
                if fn.endswith(".jsonl"):
                    with open(fp, errors="ignore") as f:
                        first = f.readline()
                else:
                    out = subprocess.check_output(["zstd", "-dc", fp], stderr=subprocess.DEVNULL, timeout=3)
                    nl = out.find(b"\n")
                    first = (out[:nl] if nl >= 0 else out).decode("utf-8", errors="ignore")
                if first:
                    meta = json.loads(first)
                    cwd = (meta.get("payload") or {}).get("cwd") or meta.get("cwd") or ""
                    if cwd:
                        cwd_map[matched] = cwd
            except Exception:
                pass
            need.discard(matched)
for sid, title, upd in recent:
    clean_t = (title or sid).replace("\t", " ").replace("\n", " ")
    cwd = cwd_map.get(sid, "").replace("\t", " ").replace("\n", " ")
    upd = (upd or "").replace("\t", " ").replace("\n", " ")
    print(f"{sid}\t{clean_t}\t{cwd}\t{upd}\tindexed")
)";
    auto r = RunCommand(
        std::string("python3 -c ") + ShellQuote(py) + " " + std::to_string(limit_per_tool), "", 5000);
    if (r.exit_code == 0) {
      std::istringstream iss(r.stdout_text);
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
          s.tool_id = "codex";
          s.session_id = cols[0];
          s.title = cols[1];
          s.project_path = cols[2];
          s.updated_at = cols[3];
          s.status = cols[4];
          out.push_back(std::move(s));
        }
      }
    }
  }

  // 3. DSH via desktop bridge /sessions (real titles + real cwd), fallback to session_projcache
  if (want("dsh")) {
    const char* py = R"(
import datetime, json, os, sys, urllib.request
limit = int(sys.argv[1])
home = os.path.expanduser("~")
rows = []

def fmt_ms(ms):
    try:
        v = float(ms)
        if v <= 0:
            return ""
        if v > 1e11:
            v /= 1000.0
        return datetime.datetime.fromtimestamp(v, tz=datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")
    except Exception:
        return ""

# Load archived/deleted session IDs and workspace path map from ~/.dsh/storages/workspace.json
archived_ids = set()
ws_cwd_by_sid = {}
ws_json = os.path.join(home, ".dsh/storages/workspace.json")
if os.path.isfile(ws_json):
    try:
        wd = json.load(open(ws_json))
        archived_ids = set((wd.get("global") or {}).get("archivedSessionIds") or [])
        for winfo in ((wd.get("tables") or {}).get("workspaces") or {}).values():
            wpath = (winfo or {}).get("path") or ""
            if wpath:
                for wsid in ((winfo or {}).get("sessionIds") or []):
                    ws_cwd_by_sid[wsid] = wpath
    except Exception:
        pass

# Primary: live DSH desktop bridge /sessions
bp = os.path.join(home, ".agent-pocket/dsh-bridge.json")
if os.path.isfile(bp):
    try:
        b = json.load(open(bp))
        port = b.get("port")
        tok = b.get("token", "")
        if port and tok:
            req = urllib.request.Request(
                f"http://127.0.0.1:{port}/sessions",
                headers={"x-agent-pocket-token": tok},
            )
            with urllib.request.urlopen(req, timeout=3) as resp:
                data = json.loads(resp.read())
            for it in (data.get("items") or []):
                if it.get("blank"):
                    continue
                sid = it.get("sessionId", "")
                if not sid or sid in archived_ids:
                    continue
                vals = (it.get("projections") or {}).get("values") or {}
                title = (vals.get("title") or "").strip()
                cwd = (vals.get("workingDirectory") or it.get("cwd") or ws_cwd_by_sid.get(sid) or "").strip()
                upd_ms = int(it.get("updatedAt") or 0)
                st = "RUN_STATE_RUNNING" if it.get("running") else "desktop_live"
                rows.append((upd_ms, sid, title or sid, cwd, fmt_ms(upd_ms), st))
    except Exception:
        pass

# Fallback: ~/.dsh/storages/session_projcache/sessions/<uuid>.json
if not rows:
    pc_dir = os.path.join(home, ".dsh/storages/session_projcache/sessions")
    if os.path.isdir(pc_dir):
        for fn in os.listdir(pc_dir):
            if not fn.endswith(".json"):
                continue
            fp = os.path.join(pc_dir, fn)
            try:
                d = json.load(open(fp))
                rec = d.get("record") or {}
                r = rec.get("rows") or {}
                meta = (r.get("sessionListMetadata") or {}).get("val") or {}
                if meta.get("blank"):
                    continue
                sid = "session-" + fn[:-5]
                if sid in archived_ids:
                    continue
                title = str((r.get("title") or {}).get("val") or "").strip()
                cwd = str((r.get("workingDirectory") or {}).get("val") or (rec.get("identity") or {}).get("cwd") or ws_cwd_by_sid.get(sid) or "").strip()
                upd_ms = int(meta.get("lastPromptAt") or (os.path.getmtime(fp) * 1000))
                rows.append((upd_ms, sid, title or sid, cwd, fmt_ms(upd_ms), "projcache_local"))
            except Exception:
                pass

rows.sort(key=lambda x: x[0], reverse=True)
for _, sid, title, cwd, upd, st in rows[:limit]:
    t = title.replace("\t", " ").replace("\n", " ")
    c = cwd.replace("\t", " ").replace("\n", " ")
    print(f"{sid}\t{t}\t{c}\t{upd}\t{st}")
)";
    auto r = RunCommand(
        std::string("python3 -c ") + ShellQuote(py) + " " + std::to_string(limit_per_tool), "", 5000);
    if (r.exit_code == 0 && !Trim(r.stdout_text).empty()) {
      std::istringstream iss(r.stdout_text);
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
          s.tool_id = "dsh";
          s.session_id = cols[0];
          s.title = cols[1];
          s.project_path = cols[2];
          s.updated_at = cols[3];
          s.status = cols[4];
          out.push_back(std::move(s));
        }
      }
    }
  }

  // 4. Grok Build via ~/.grok/agent-host-daemon/sessions/*/meta.json (fallback to ~/.cursor/projects)
  if (want("cursor")) {
    const char* py = R"(
import datetime, json, os, sys
limit = int(sys.argv[1])
home = os.path.expanduser("~")
rows = []

def fmt_ms(ms):
    try:
        v = float(ms)
        if v <= 0:
            return ""
        if v > 1e11:
            v /= 1000.0
        return datetime.datetime.fromtimestamp(v, tz=datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")
    except Exception:
        return ""

# Primary: Grok Build desktop sessions
sess_dir = os.path.join(home, ".grok/agent-host-daemon/sessions")
if os.path.isdir(sess_dir):
    for sid in os.listdir(sess_dir):
        mp = os.path.join(sess_dir, sid, "meta.json")
        if not os.path.isfile(mp):
            continue
        try:
            m = json.load(open(mp))
            if m.get("isArchived"):
                continue
            real_sid = m.get("sessionId") or sid
            title = (m.get("title") or "").strip()
            wps = m.get("workspacePaths") or []
            cwd = str(wps[0]).rstrip("/") if wps else ""
            upd_ms = int(m.get("updatedAtMs") or m.get("createdAtMs") or 0)
            rows.append((upd_ms, real_sid, title or real_sid, cwd, fmt_ms(upd_ms), "grok_build"))
        except Exception:
            pass

rows.sort(key=lambda x: x[0], reverse=True)
for _, sid, title, cwd, upd, st in rows[:limit]:
    t = title.replace("\t", " ").replace("\n", " ")
    c = cwd.replace("\t", " ").replace("\n", " ")
    print(f"{sid}\t{t}\t{c}\t{upd}\t{st}")
)";
    auto r = RunCommand(
        std::string("python3 -c ") + ShellQuote(py) + " " + std::to_string(limit_per_tool), "", 5000);
    size_t before = out.size();
    if (r.exit_code == 0 && !Trim(r.stdout_text).empty()) {
      std::istringstream iss(r.stdout_text);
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
          s.tool_id = "cursor";
          s.session_id = cols[0];
          s.title = cols[1];
          s.project_path = cols[2];
          s.updated_at = cols[3];
          s.status = cols[4];
          out.push_back(std::move(s));
        }
      }
    }
    // Legacy Cursor fallback if Grok Build has no sessions
    if (out.size() == before) {
      std::string cursor_projects = HomeDir() + "/.cursor/projects";
      if (PathExists(cursor_projects)) {
        struct Item {
          fs::file_time_type mtime;
          std::string project;
          std::string sid;
          std::string file_path;
        };
        std::vector<Item> items;
        std::error_code ec;
        for (const auto& proj : fs::directory_iterator(cursor_projects, ec)) {
          fs::path tr = proj.path() / "agent-transcripts";
          if (!fs::is_directory(tr, ec)) continue;
          for (const auto& sess : fs::directory_iterator(tr, ec)) {
            if (!sess.is_directory(ec)) continue;
            std::string sid = sess.path().filename().string();
            fs::path f = sess.path() / (sid + ".jsonl");
            if (fs::exists(f, ec)) {
              items.push_back({fs::last_write_time(f, ec), proj.path().filename().string(), sid,
                               f.string()});
            }
          }
        }
        std::sort(items.begin(), items.end(),
                  [](const Item& a, const Item& b) { return a.mtime > b.mtime; });
        for (int i = 0; i < std::min<int>(limit_per_tool, static_cast<int>(items.size())); ++i) {
          SessionSummary s;
          s.tool_id = "cursor";
          s.session_id = items[i].sid;
          s.project_path = items[i].project;
          s.title = items[i].sid;
          std::ifstream in(items[i].file_path);
          std::string first_line;
          if (std::getline(in, first_line)) {
            std::string q = ExtractTagInner(ExtractJsonStringField(first_line, "text"), "user_query");
            if (!q.empty()) {
              s.title = q.size() > 60 ? q.substr(0, 60) : q;
            }
          }
          s.status = "transcript_jsonl";
          out.push_back(std::move(s));
        }
      }
    }
  }

  if (tool_filter == "pocket") {
    std::string managed_dir = HomeDir() + "/.agent-pocket/managed";
    if (PathExists(managed_dir)) {
      struct Item {
        fs::file_time_type mtime;
        std::string sid;
        std::string path;
      };
      std::vector<Item> items;
      std::error_code ec;
      for (const auto& entry : fs::directory_iterator(managed_dir, ec)) {
        if (!entry.is_regular_file(ec)) continue;
        std::string fn = entry.path().filename().string();
        if (fn.size() <= 6 || fn.substr(fn.size() - 6) != ".jsonl") continue;
        items.push_back({fs::last_write_time(entry.path(), ec), fn.substr(0, fn.size() - 6),
                         entry.path().string()});
      }
      std::sort(items.begin(), items.end(),
                [](const Item& a, const Item& b) { return a.mtime > b.mtime; });
      for (int i = 0; i < std::min<int>(limit_per_tool, static_cast<int>(items.size())); ++i) {
        std::ifstream in(items[i].path);
        std::string first_line;
        std::getline(in, first_line);
        SessionSummary s;
        s.tool_id = "pocket";
        s.session_id = items[i].sid;
        s.project_path = ExtractJsonStringField(first_line, "cwd");
        std::string t = ExtractJsonStringField(first_line, "title");
        s.title = t.empty() ? items[i].sid : t;
        s.updated_at = ExtractJsonStringField(first_line, "updated_at");
        s.status = "managed_cli";
        out.push_back(std::move(s));
      }
    }
  }

  return out;
}

std::vector<SessionMessage> ReadToolSession(const std::string& tool_id,
                                            const std::string& session_id,
                                            int max_messages) {
  std::vector<SessionMessage> msgs;

  auto push_trimmed = [&](const std::string& role, const std::string& text) {
    std::string t = Trim(text);
    if (!t.empty()) msgs.push_back({role, t});
  };

  if (tool_id == "antigravity") {
    std::string brain_root = HomeDir() + "/.gemini/antigravity/brain";
    std::string path = brain_root + "/" + session_id + "/.system_generated/logs/transcript.jsonl";
    if (!PathExists(path)) {
      path = FindSessionFileByPrefix(brain_root, session_id, "transcript.jsonl");
    }
    std::ifstream in(path);
    std::string line;
    while (std::getline(in, line)) {
      if (line.find("\"type\":\"USER_INPUT\"") != std::string::npos) {
        std::string c = ExtractJsonStringField(line, "content");
        push_trimmed("user", ExtractTagInner(c, "USER_REQUEST"));
      } else if (line.find("\"type\":\"SYSTEM_MESSAGE\"") != std::string::npos) {
        std::string c = ExtractJsonStringField(line, "content");
        std::string inner = ExtractTagInner(c, "SYSTEM_MESSAGE");
        const std::string marker = "用户在手机端继续追问（请直接在当前会话回复并执行）：";
        size_t pos = inner.find(marker);
        if (pos != std::string::npos) {
          push_trimmed("user", inner.substr(pos + marker.size()));
        }
      } else if (line.find("\"type\":\"PLANNER_RESPONSE\"") != std::string::npos) {
        std::string c = ExtractJsonStringField(line, "content");
        push_trimmed("assistant", c);
      }
    }
  } else if (tool_id == "codex") {
    auto parse_codex_stream = [&](std::istream& in) {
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
      parse_codex_stream(in);
    } else {
      std::string zpath =
          FindSessionFileByPrefix(HomeDir() + "/.codex/sessions", session_id, ".jsonl.zst");
      if (!zpath.empty()) {
        auto r = RunCommand(ShellQuote(FindZstdBin()) + " -dc " + ShellQuote(zpath), "", 8000);
        std::istringstream iss(r.stdout_text);
        parse_codex_stream(iss);
      }
    }
  } else if (tool_id == "dsh") {
    std::string path =
        FindSessionFileByPrefix(HomeDir() + "/.dsh/sessions", session_id, "session.v4.jsonl.zstd");
    if (path.empty()) {
      path =
          FindSessionFileByPrefix(HomeDir() + "/.dsh/sessions", session_id, "session.v3.jsonl.zstd");
    }
    if (!path.empty()) {
      const char* py_dsh = R"(
import json, subprocess, sys
zstd_bin, path = sys.argv[1], sys.argv[2]
p = subprocess.run([zstd_bin, "-dc", path], capture_output=True, text=True)
if p.returncode != 0:
    raise SystemExit(0)
out = []
for line in p.stdout.splitlines():
    if '"user/message"' not in line and '"assistant/message"' not in line:
        continue
    try:
        d = json.loads(line)
    except Exception:
        continue
    t = d.get("type")
    if t == "user/message":
        data = d.get("data") or {}
        src = (data.get("source") or {}).get("kind")
        if src and src != "user":
            continue
        parts = [
            (b.get("text") or "").strip()
            for b in (data.get("content") or [])
            if isinstance(b, dict) and b.get("type") == "text"
        ]
        text = "\n".join(
            x for x in parts
            if x and not x.startswith("<system-reminder>")
            and not x.startswith("Time sampled while preparing turn")
        )
        if text:
            out.append("user\x1f" + text)
    elif t == "assistant/message":
        msg = (d.get("data") or {}).get("message") or {}
        parts = [
            (b.get("text") or "").strip()
            for b in (msg.get("content") or [])
            if isinstance(b, dict) and b.get("type") == "text"
        ]
        text = "\n".join(x for x in parts if x)
        if text:
            out.append("assistant\x1f" + text)
sys.stdout.write("\x1e".join(out))
)";
      auto r = RunCommand(
          std::string("python3 -c ") + ShellQuote(py_dsh) + " " +
              ShellQuote(FindZstdBin()) + " " + ShellQuote(path),
          "", 8000);
      if (r.exit_code == 0 && !r.stdout_text.empty()) {
        size_t start = 0;
        while (start <= r.stdout_text.size()) {
          size_t sep = r.stdout_text.find('\x1e', start);
          std::string rec = (sep == std::string::npos)
                                ? r.stdout_text.substr(start)
                                : r.stdout_text.substr(start, sep - start);
          size_t us = rec.find('\x1f');
          if (us != std::string::npos) {
            push_trimmed(rec.substr(0, us), rec.substr(us + 1));
          }
          if (sep == std::string::npos) break;
          start = sep + 1;
        }
      }
    }
  } else if (tool_id == "cursor") {
    std::string path = FindSessionFileByPrefix(
        HomeDir() + "/.grok/agent-host-daemon/projects", session_id, ".jsonl");
    if (path.empty()) {
      path = FindSessionFileByPrefix(HomeDir() + "/.cursor/projects", session_id, ".jsonl");
    }
    std::ifstream in(path);
    std::string line;
    while (std::getline(in, line)) {
      if (line.find("\"role\":\"user\"") != std::string::npos) {
        std::string t = ExtractJsonStringField(line, "text");
        push_trimmed("user", ExtractTagInner(t, "user_query"));
      } else if (line.find("\"role\":\"assistant\"") != std::string::npos) {
        std::string t = ExtractJsonStringField(line, "text");
        push_trimmed("assistant", t);
      }
    }
  } else if (tool_id == "pocket") {
    std::string path = HomeDir() + "/.agent-pocket/managed/" + session_id + ".jsonl";
    std::ifstream in(path);
    std::string line;
    while (std::getline(in, line)) {
      std::string role = ExtractJsonStringField(line, "role");
      if (role == "user" || role == "assistant") {
        push_trimmed(role, ExtractJsonStringField(line, "text"));
      }
    }
  }

  if (static_cast<int>(msgs.size()) > max_messages) {
    msgs.erase(msgs.begin(), msgs.end() - max_messages);
  }
  return msgs;
}

ActionResult CreateToolSession(const std::string& tool_id,
                               const std::string& cwd,
                               const std::string& prompt,
                               const std::string& title,
                               const std::string& project_id,
                               const ToolProgressFn& on_progress) {
  ActionResult res;
  res.tool_id = tool_id;

  if (tool_id == "antigravity") {
    res.mode = "desktop_live";
    auto ep = ResolveAntigravityEndpoint();
    if (ep.ls_addr.empty() || ep.csrf.empty()) {
      res.error_code = "TOOL_NOT_READY";
      res.error_message = "未检测到 Antigravity 本地服务端点";
      res.fix_hint = "请打开 Antigravity 桌面端并进入任意会话，连接器会自动同步端点";
      return res;
    }
    std::string resolved_pid = project_id;
    if (resolved_pid.empty() && !cwd.empty()) {
      for (const auto& p : ListToolProjects("antigravity")) {
        if (p.path == cwd || p.name == cwd || p.id == cwd) {
          resolved_pid = p.id;
          break;
        }
      }
    }
    std::string pid_field = resolved_pid.empty()
                                ? ""
                                : ("\"projectId\":\"" + JsonEscape(resolved_pid) + "\",");
    auto truncate_utf8 = [](const std::string& s, size_t max_bytes) -> std::string {
      if (s.size() <= max_bytes) return s;
      size_t n = max_bytes;
      while (n > 0 && (static_cast<unsigned char>(s[n]) & 0xC0) == 0x80) {
        --n;
      }
      return s.substr(0, n);
    };
    std::string safe_title = title.empty() ? truncate_utf8(prompt, 48) : title;
    std::string body = "{" + pid_field + "\"title\":\"" +
                       JsonEscape(safe_title) +
                       "\",\"model\":\"flash\",\"tags\":[\"agent-pocket\"],\"prompt\":[{\"text\":\"" +
                       JsonEscape(prompt) + "\"}]}";
    std::string cmd =
        "curl -sS --max-time 10 -X POST " +
        ShellQuote("http://" + ep.ls_addr + "/product.v1.ConversationService/CreateConversation") +
        " -H 'Content-Type: application/json' -H 'Connect-Protocol-Version: 1'" +
        " -H " + ShellQuote("x-antigravity-csrf-token: " + ep.csrf) +
        " -d " + ShellQuote(body);
    auto r = RunCommand(cmd, cwd, 12000);
    if (r.exit_code == 0) {
      res.session_id = ExtractJsonStringField(r.stdout_text, "id");
      if (!res.session_id.empty()) {
        // Activate Antigravity bridge hooks for this phone-initiated conversation.
        std::string sess_dir = HomeDir() + "/.agent-pocket/agy-bridge/sessions";
        std::error_code ec;
        fs::create_directories(sess_dir, ec);
        std::ofstream af(sess_dir + "/" + res.session_id + ".active");
        af << "1\n";
        res.ok = true;
        res.reply_text = "已在 Antigravity 创建会话并启动执行（桌面侧边栏实时可见）";
        return res;
      }
    }
    res.error_code = "CREATE_FAILED";
    res.error_message = Trim(r.stdout_text + " " + r.stderr_text);
    return res;
  }

  if (tool_id == "codex") {
    res.mode = "cli_native";
    std::string cmd_bin = FindCodexCommand();
    if (cmd_bin.empty()) {
      res.error_code = "TOOL_NOT_READY";
      res.error_message = "未找到 codex CLI";
      res.fix_hint = "执行: npm i -g @openai/codex";
      return res;
    }
    std::string model = DetectCodexModel();
    std::string cmd = cmd_bin + " exec --skip-git-repo-check --json -m " +
                      ShellQuote(model) + " " + ShellQuote(prompt);
    auto r = RunCommand(cmd, cwd, 60000);
    res.session_id = ExtractJsonStringField(r.stdout_text, "thread_id");
    std::string msg = ExtractJsonStringField(r.stdout_text, "text");
    if (r.exit_code == 0 && !res.session_id.empty()) {
      res.ok = true;
      res.reply_text = msg.empty() ? r.stdout_text : msg;
      return res;
    }
    res.error_code = "EXEC_FAILED";
    res.error_message = Trim(r.stdout_text + " " + r.stderr_text);
    return res;
  }

  if (tool_id == "dsh") {
    auto bridge = ProbeDshDesktopBridge();
    if (bridge.alive) {
      res.mode = "desktop_live";
      std::string body = "{\"cwd\":\"" + JsonEscape(cwd) + "\",\"prompt\":\"" +
                         JsonEscape(prompt) + "\"}";
      std::string cmd = "curl -sS --max-time 15 -X POST -H 'Content-Type: application/json' -H " +
                        ShellQuote("x-agent-pocket-token: " + bridge.token) + " -d " +
                        ShellQuote(body) + " " +
                        ShellQuote("http://127.0.0.1:" + std::to_string(bridge.port) + "/create");
      auto r = RunCommand(cmd, cwd, 16000);
      res.session_id = ExtractJsonStringField(r.stdout_text, "sessionId");
      if (r.exit_code == 0 && r.stdout_text.find("\"ok\":true") != std::string::npos &&
          !res.session_id.empty()) {
        res.ok = true;
        res.reply_text = "已通过 DSH 桌面桥接插件创建并启动会话（免 Key · 桌面侧边栏实时可见）";
        return res;
      }
      res.error_code = "BRIDGE_CREATE_FAILED";
      res.error_message = Trim(r.stdout_text + " " + r.stderr_text);
      return res;
    }
    res.mode = "cli_native";
    if (!IsExecutable(kDshCliPath)) {
      res.error_code = "TOOL_NOT_READY";
      res.error_message = "未找到 DSH CLI";
      return res;
    }
    std::string cmd = std::string(ShellQuote(kDshCliPath)) +
                      " headless --json --approval-policy never " + ShellQuote(prompt);
    auto r = RunCommand(cmd, cwd, 60000);
    res.session_id = ExtractJsonStringField(r.stdout_text, "sessionId");
    if (r.stdout_text.find("MISSING_CREDENTIAL") != std::string::npos ||
        r.stdout_text.find("ACCOUNT_SIGN_IN_REQUIRED") != std::string::npos) {
      res.error_code = "MISSING_CREDENTIAL";
      res.error_message = "DSH headless 缺少凭证（桌面账号态需走 DSH 插件）";
      res.fix_hint = "配置 export DEEPSEEK_API_KEY=... 或安装 DSH desktop 插件";
      return res;
    }
    if (r.exit_code == 0 && !res.session_id.empty()) {
      res.ok = true;
      res.reply_text = ExtractJsonStringField(r.stdout_text, "text");
      return res;
    }
    res.error_code = "EXEC_FAILED";
    res.error_message = Trim(r.stdout_text + " " + r.stderr_text);
    return res;
  }

  if (tool_id == "cursor") {
    res.mode = "summary_handoff";
    std::string agent_bin = FindCursorAgentBin();
    if (agent_bin.empty()) {
      res.error_code = "TOOL_NOT_READY";
      res.error_message = "Grok Build 命令行工具尚未安装，请先安装并授权";
      res.fix_hint = CursorInstallHint();
      return res;
    }
    if (!IsCursorLoggedIn(agent_bin)) {
      res.error_code = "AUTH_REQUIRED";
      res.error_message = "Grok Build 尚未授权登录，请先在电脑完成授权后再发消息";
      res.fix_hint = CursorLoginHint();
      return res;
    }
    std::string effective_cwd = ResolveCursorWorkspace(cwd);
    // Use stop_after_first_line=true so `agent create-chat` never hangs after printing UUID.
    auto cr = RunCommand(ShellQuote(agent_bin) + " create-chat", effective_cwd, 8000, true);
    std::string combined = cr.stdout_text + cr.stderr_text;
    if (IsCursorAuthError(combined)) {
      res.error_code = "AUTH_REQUIRED";
      res.error_message = "Grok Build 尚未授权登录，请先在电脑完成授权后再发消息";
      res.fix_hint = CursorLoginHint();
      return res;
    }
    res.session_id = Trim(cr.stdout_text);
    if (res.session_id.empty()) {
      res.error_code = "CREATE_FAILED";
      res.error_message = Trim(cr.stderr_text);
      return res;
    }
    return SendToolMessage("cursor", res.session_id, effective_cwd, prompt, "", on_progress);
  }

  if (tool_id == "pocket") {
    res.mode = "managed_cli";
    std::string cmd_bin = FindCodexCommand();
    if (cmd_bin.empty()) {
      res.error_code = "TOOL_NOT_READY";
      res.error_message = "未找到 codex CLI 作为托管线程执行后端";
      return res;
    }
    std::string model = DetectCodexModel();
    std::string cmd = cmd_bin + " exec --skip-git-repo-check --json -m " +
                      ShellQuote(model) + " " + ShellQuote(prompt);
    auto r = RunCommand(cmd, cwd, 90000);
    std::string tid = ExtractJsonStringField(r.stdout_text, "thread_id");
    std::string reply;
    {
      std::istringstream iss(r.stdout_text);
      std::string line;
      while (std::getline(iss, line)) {
        if (line.find("\"type\":\"agent_message\"") != std::string::npos ||
            line.find("\"type\":\"item.completed\"") != std::string::npos) {
          std::string t = ExtractJsonStringField(line, "text");
          if (!t.empty()) reply = t;
        }
      }
    }
    if (reply.empty()) reply = ExtractJsonStringField(r.stdout_text, "text");
    if (r.exit_code == 0 && !tid.empty()) {
      std::string sid = "pk_" + tid;
      std::string managed_dir = HomeDir() + "/.agent-pocket/managed";
      std::error_code ec;
      fs::create_directories(managed_dir, ec);
      auto truncate_utf8 = [](const std::string& s, size_t max_bytes) -> std::string {
        if (s.size() <= max_bytes) return s;
        size_t n = max_bytes;
        while (n > 0 && (static_cast<unsigned char>(s[n]) & 0xC0) == 0x80) --n;
        return s.substr(0, n);
      };
      std::string safe_title = title.empty() ? truncate_utf8(prompt, 42) : title;
      std::ofstream out(managed_dir + "/" + sid + ".jsonl");
      out << "{\"type\":\"meta\",\"backend\":\"codex\",\"backend_tid\":\"" << JsonEscape(tid)
          << "\",\"cwd\":\"" << JsonEscape(cwd) << "\",\"title\":\"" << JsonEscape(safe_title)
          << "\",\"updated_at\":\"刚刚\"}\n";
      out << "{\"role\":\"user\",\"text\":\"" << JsonEscape(prompt) << "\"}\n";
      out << "{\"role\":\"assistant\",\"text\":\"" << JsonEscape(reply) << "\"}\n";
      res.ok = true;
      res.session_id = sid;
      res.reply_text = reply.empty() ? "托管线程已执行完成" : reply;
      return res;
    }
    res.error_code = "MANAGED_CREATE_FAILED";
    res.error_message = Trim(r.stdout_text + " " + r.stderr_text);
    return res;
  }

  res.error_code = "UNSUPPORTED_TOOL";
  res.error_message = "不支持的工具: " + tool_id;
  return res;
}

ActionResult SendToolMessage(const std::string& tool_id,
                             const std::string& session_id,
                             const std::string& cwd,
                             const std::string& prompt,
                             const std::string& mode_override,
                             const ToolProgressFn& on_progress) {
  ActionResult res;
  res.tool_id = tool_id;
  res.session_id = session_id;

  if (tool_id == "codex") {
    std::string cmd_bin = FindCodexCommand();
    if (cmd_bin.empty()) {
      res.error_code = "TOOL_NOT_READY";
      res.error_message = "未找到 codex CLI";
      return res;
    }
    if (mode_override == "exec") {
      res.mode = "cli_native";
      std::string model = DetectCodexModel();
      std::string cmd = cmd_bin + " exec resume --skip-git-repo-check --json -m " +
                        ShellQuote(model) + " " + ShellQuote(session_id) + " " +
                        ShellQuote(prompt);
      auto r = RunCommand(cmd, cwd, 60000);
      std::string msg = ExtractJsonStringField(r.stdout_text, "text");
      if (r.exit_code == 0) {
        res.ok = true;
        res.reply_text = msg.empty() ? Trim(r.stdout_text) : msg;
        return res;
      }
      res.error_code = "RESUME_FAILED";
      res.error_message = Trim(r.stdout_text + " " + r.stderr_text);
      return res;
    }
    res.mode = "desktop_live";
    std::string cmd = cmd_bin + " queue --thread " + ShellQuote(session_id) +
                      " --message " + ShellQuote(prompt) + " --resume";
    auto r = RunCommand(cmd, cwd, 15000);
    if (r.exit_code == 0) {
      res.ok = true;
      res.reply_text = "已将消息加入 Codex 桌面端队列，等待回复中...";
      return res;
    }
    res.error_code = "QUEUE_FAILED";
    res.error_message = Trim(r.stdout_text + " " + r.stderr_text);
    return res;
  }

  if (tool_id == "dsh") {
    auto bridge = ProbeDshDesktopBridge();
    if (bridge.alive) {
      res.mode = "desktop_live";
      std::string body = "{\"sessionId\":\"" + JsonEscape(session_id) + "\",\"prompt\":\"" +
                         JsonEscape(prompt) + "\"}";
      std::string cmd = "curl -sS --max-time 15 -X POST -H 'Content-Type: application/json' -H " +
                        ShellQuote("x-agent-pocket-token: " + bridge.token) + " -d " +
                        ShellQuote(body) + " " +
                        ShellQuote("http://127.0.0.1:" + std::to_string(bridge.port) + "/prompt");
      auto r = RunCommand(cmd, cwd, 16000);
      if (r.exit_code == 0 && r.stdout_text.find("\"ok\":true") != std::string::npos) {
        res.ok = true;
        res.reply_text = "已通过 DSH 桌面桥接插件向会话发送消息（免 Key · 桌面实时可见）";
        return res;
      }
      res.error_code = "BRIDGE_PROMPT_FAILED";
      res.error_message = Trim(r.stdout_text + " " + r.stderr_text);
      return res;
    }
    res.mode = "cli_native";
    std::string cmd = std::string(ShellQuote(kDshCliPath)) +
                      " headless --json --approval-policy never --session-id " +
                      ShellQuote(session_id) + " " + ShellQuote(prompt);
    auto r = RunCommand(cmd, cwd, 60000);
    if (r.stdout_text.find("MISSING_CREDENTIAL") != std::string::npos) {
      res.error_code = "MISSING_CREDENTIAL";
      res.error_message = "DSH headless 缺少凭证";
      res.fix_hint = "配置 export DEEPSEEK_API_KEY=... 或安装 DSH desktop 插件";
      return res;
    }
    if (r.exit_code == 0) {
      res.ok = true;
      res.reply_text = ExtractJsonStringField(r.stdout_text, "text");
      return res;
    }
    res.error_code = "RESUME_FAILED";
    res.error_message = Trim(r.stdout_text + " " + r.stderr_text);
    return res;
  }

  if (tool_id == "cursor") {
    res.mode = "summary_handoff";
    std::string agent_bin = FindCursorAgentBin();
    if (agent_bin.empty()) {
      res.error_code = "TOOL_NOT_READY";
      res.error_message = "Grok Build 命令行工具尚未安装，请先安装并授权";
      res.fix_hint = CursorInstallHint();
      return res;
    }
    if (!IsCursorLoggedIn(agent_bin)) {
      res.error_code = "AUTH_REQUIRED";
      res.error_message = "Grok Build 尚未授权登录，请先在电脑完成授权后再发消息";
      res.fix_hint = CursorLoginHint();
      return res;
    }
    std::string effective_cwd = ResolveCursorWorkspace(cwd);
    // stream-json: one JSON event per line, so the phone sees progress during long agent turns
    // instead of waiting silently for the whole turn (which previously hit a 90s hard kill).
    std::string cmd = ShellQuote(agent_bin) + " -p --trust";
    if (!session_id.empty()) {
      cmd += " --resume " + ShellQuote(session_id);
    }
    if (!effective_cwd.empty()) {
      cmd += " --workspace " + ShellQuote(effective_cwd);
    }
    cmd += " --output-format stream-json " + ShellQuote(prompt);

    constexpr int kCursorTurnTimeoutMs = 30 * 60 * 1000;
    std::string accumulated;
    std::string result_text;
    std::string runtime_sid = session_id;
    bool result_is_error = false;
    bool got_result = false;
    auto on_line = [&](const std::string& line) {
      if (line.empty() || line[0] != '{') return;
      std::string type = ExtractJsonStringField(line, "type");
      std::string sid = ExtractJsonStringField(line, "session_id");
      if (!sid.empty()) runtime_sid = sid;
      if (type == "assistant") {
        std::string text = ExtractJsonStringField(line, "text");
        if (Trim(text).empty()) return;
        if (!accumulated.empty()) accumulated += "\n\n";
        accumulated += text;
        if (on_progress) on_progress(runtime_sid, accumulated);
      } else if (type == "result") {
        got_result = true;
        result_text = ExtractJsonStringField(line, "result");
        result_is_error = ExtractJsonBoolField(line, "is_error", false);
      }
    };
    auto r = RunCommand(cmd, effective_cwd, kCursorTurnTimeoutMs, false, on_line);
    res.session_id = runtime_sid;
    std::string combined = r.stdout_text + r.stderr_text;
    if (IsCursorAuthError(combined)) {
      res.error_code = "AUTH_REQUIRED";
      res.error_message = "Grok Build 尚未授权登录，请先在电脑完成授权后再发消息";
      res.fix_hint = CursorLoginHint();
      return res;
    }
    std::string reply = !accumulated.empty() ? accumulated : Trim(result_text);
    if (r.timed_out) {
      if (!reply.empty()) {
        res.ok = true;
        res.reply_text = reply + "\n\n（Grok Build 本轮执行超过 30 分钟，已中止，以上为已产出内容）";
        return res;
      }
      res.error_code = "TIMEOUT";
      res.error_message = "Grok Build 本轮执行超过 30 分钟仍未结束，已中止";
      res.fix_hint = "可在电脑端 Grok Build 中继续查看该会话";
      return res;
    }
    if (r.exit_code == 0 && !result_is_error) {
      res.ok = true;
      res.reply_text = reply.empty() ? "Grok Build 已执行完成（无文本回复）" : reply;
      return res;
    }
    res.error_code = "SEND_FAILED";
    std::string err = got_result && result_is_error ? Trim(result_text) : Trim(r.stderr_text);
    if (err.empty()) err = Trim(r.stdout_text);
    if (err.size() > 800) {
      size_t start = err.size() - 800;
      while (start < err.size() && (static_cast<unsigned char>(err[start]) & 0xC0) == 0x80) ++start;
      err = err.substr(start);
    }
    res.error_message = err.empty()
                            ? "Grok Build 进程异常退出（exit=" + std::to_string(r.exit_code) + "）"
                            : err;
    return res;
  }

  if (tool_id == "antigravity") {
    std::string bridge_root = HomeDir() + "/.agent-pocket/agy-bridge";
    std::string pending_q = bridge_root + "/pending/" + session_id + ".question.json";
    std::string inbox_dir = bridge_root + "/inbox";
    std::error_code ec;

    // 1. Live PreToolUse hook waiting for remote ask_question answer -> stay in SAME session!
    if (!session_id.empty() && PathExists(pending_q)) {
      fs::create_directories(inbox_dir, ec);
      std::string tmp = inbox_dir + "/" + session_id + ".answer.json.tmp";
      std::string dst = inbox_dir + "/" + session_id + ".answer.json";
      {
        std::ofstream out(tmp);
        out << "{\"answer\":\"" << JsonEscape(prompt) << "\"}";
      }
      fs::rename(tmp, dst, ec);
      res.ok = true;
      res.mode = "hook_live_question";
      res.session_id = session_id;
      res.reply_text = "已将你的选择直接注入原 Antigravity 会话继续执行";
      return res;
    }

    // 2. Native Antigravity Sidecar (agentapi send-message --as-user) -> stay in SAME session with NO timeout!
    if (!session_id.empty()) {
      std::string sess_dir = bridge_root + "/sessions";
      std::string active_path = sess_dir + "/" + session_id + ".active";
      fs::create_directories(sess_dir, ec);
      {
        std::ofstream af(active_path);
        af << "1\n";
      }
      std::string sidecar_err;
      auto st = SendViaAntigravitySidecar(session_id, prompt, &sidecar_err);
      if (st == SidecarSendStatus::kOk) {
        res.ok = true;
        res.mode = "sidecar_live";
        res.session_id = session_id;
        res.reply_text = "已将消息直接发回原 Antigravity 会话继续执行";
        return res;
      }
      fs::remove(active_path, ec);
      if (st == SidecarSendStatus::kFailed) {
        res.error_code = "SIDECAR_SEND_FAILED";
        res.error_message = sidecar_err.empty()
                                ? "向原 Antigravity 会话发送消息失败"
                                : ("向原 Antigravity 会话发送失败: " + sidecar_err);
        return res;
      }
    }

    // 3. Fallback when Sidecar is unavailable: handoff in the exact same projectId.
    std::string orig_project_id;
    auto ep = ResolveAntigravityEndpoint();
    if (!session_id.empty() && !ep.ls_addr.empty() && !ep.csrf.empty()) {
      std::string q =
          "curl -sS --max-time 3 -X POST " +
          ShellQuote("http://" + ep.ls_addr + "/product.v1.ConversationService/GetConversation") +
          " -H 'Content-Type: application/json' -H 'Connect-Protocol-Version: 1'" +
          " -H " + ShellQuote("x-antigravity-csrf-token: " + ep.csrf) +
          " -d " + ShellQuote("{\"conversationId\":\"" + JsonEscape(session_id) + "\"}");
      auto gr = RunCommand(q, "", 4000);
      orig_project_id = ExtractJsonStringField(gr.stdout_text, "projectId");
    }
    std::string tr_path = HomeDir() + "/.gemini/antigravity/brain/" + session_id +
                          "/.system_generated/logs/transcript.jsonl";
    std::string full_prompt =
        "这是来自手机端的上下文接力指令（接力自会话 " + session_id + "）。\n";
    if (PathExists(tr_path)) {
      full_prompt += "如需回顾上一段对话执行记录，请先读取: " + tr_path + "\n";
    }
    full_prompt += "用户最新决策/指令：\n" + prompt;
    std::string handoff_title = Trim(prompt);
    for (char& ch : handoff_title) {
      if (ch == '\n' || ch == '\r' || ch == '\t') ch = ' ';
    }
    if (handoff_title.size() > 48) {
      size_t n = 48;
      while (n > 0 && (static_cast<unsigned char>(handoff_title[n]) & 0xC0) == 0x80) --n;
      handoff_title = handoff_title.substr(0, n);
    }
    if (handoff_title.empty()) handoff_title = "接力续聊";
    return CreateToolSession("antigravity", cwd, full_prompt, handoff_title, orig_project_id);
  }

  if (tool_id == "pocket") {
    res.mode = "managed_cli";
    std::string cmd_bin = FindCodexCommand();
    if (cmd_bin.empty()) {
      res.error_code = "TOOL_NOT_READY";
      res.error_message = "未找到 codex CLI";
      return res;
    }
    std::string path = HomeDir() + "/.agent-pocket/managed/" + session_id + ".jsonl";
    std::string backend_tid;
    std::string stored_cwd = cwd;
    {
      std::ifstream in(path);
      std::string first_line;
      std::getline(in, first_line);
      backend_tid = ExtractJsonStringField(first_line, "backend_tid");
      std::string c = ExtractJsonStringField(first_line, "cwd");
      if (!c.empty()) stored_cwd = c;
    }
    if (backend_tid.empty()) {
      return CreateToolSession("pocket", stored_cwd, prompt);
    }
    std::string model = DetectCodexModel();
    std::string cmd = cmd_bin + " exec resume --skip-git-repo-check --json -m " +
                      ShellQuote(model) + " " + ShellQuote(backend_tid) + " " +
                      ShellQuote(prompt);
    auto r = RunCommand(cmd, stored_cwd, 90000);
    std::string reply;
    {
      std::istringstream iss(r.stdout_text);
      std::string line;
      while (std::getline(iss, line)) {
        if (line.find("\"type\":\"agent_message\"") != std::string::npos ||
            line.find("\"type\":\"item.completed\"") != std::string::npos) {
          std::string t = ExtractJsonStringField(line, "text");
          if (!t.empty()) reply = t;
        }
      }
    }
    if (reply.empty()) reply = ExtractJsonStringField(r.stdout_text, "text");
    if (r.exit_code == 0) {
      std::ofstream out(path, std::ios::app);
      out << "{\"role\":\"user\",\"text\":\"" << JsonEscape(prompt) << "\"}\n";
      out << "{\"role\":\"assistant\",\"text\":\"" << JsonEscape(reply) << "\"}\n";
      res.ok = true;
      res.session_id = session_id;
      res.reply_text = reply.empty() ? "托管线程已续跑完成" : reply;
      return res;
    }
    res.error_code = "MANAGED_RESUME_FAILED";
    res.error_message = Trim(r.stdout_text + " " + r.stderr_text);
    return res;
  }

  res.error_code = "UNSUPPORTED_TOOL";
  res.error_message = "不支持的工具: " + tool_id;
  return res;
}

namespace {

std::string TitleOverridePath(const std::string& tool_id, const std::string& session_id) {
  std::string key = tool_id + "_" + session_id;
  for (char& c : key) {
    if (!std::isalnum(static_cast<unsigned char>(c)) && c != '-' && c != '_') c = '_';
  }
  return HomeDir() + "/.agent-pocket/titles/" + key + ".txt";
}

}  // namespace

std::string GetCustomSessionTitle(const std::string& tool_id, const std::string& session_id) {
  std::string path = TitleOverridePath(tool_id, session_id);
  if (!PathExists(path)) return "";
  std::ifstream in(path);
  std::ostringstream ss;
  ss << in.rdbuf();
  return Trim(ss.str());
}

ActionResult UpdateToolSession(const std::string& tool_id,
                               const std::string& session_id,
                               const std::string& new_title,
                               bool archive_flag) {
  ActionResult res;
  res.tool_id = tool_id;
  res.session_id = session_id;

  if (session_id.empty()) {
    res.error_code = "INVALID_SESSION";
    res.error_message = "缺少 runtime_session_id";
    return res;
  }

  // Persist local title override for all 4 tools so renamed titles survive sync.
  if (!new_title.empty()) {
    std::error_code ec;
    fs::create_directories(HomeDir() + "/.agent-pocket/titles", ec);
    std::ofstream out(TitleOverridePath(tool_id, session_id));
    out << new_title;
  }

  if (tool_id == "antigravity") {
    auto ep = ResolveAntigravityEndpoint();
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
      std::string cmd =
          "curl -sS --max-time 6 -X POST " +
          ShellQuote("http://" + ep.ls_addr + "/product.v1.ConversationService/UpdateConversation") +
          " -H 'Content-Type: application/json' -H 'Connect-Protocol-Version: 1'" +
          " -H " + ShellQuote("x-antigravity-csrf-token: " + ep.csrf) +
          " -d " + ShellQuote(body);
      auto r = RunCommand(cmd, "", 7000);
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
  }

  res.ok = true;
  res.mode = "local_meta";
  res.reply_text = "已更新会话标题";
  return res;
}

ActionResult DeleteToolSession(const std::string& tool_id,
                               const std::string& session_id) {
  ActionResult res;
  res.tool_id = tool_id;
  res.session_id = session_id;

  if (session_id.empty()) {
    res.error_code = "INVALID_SESSION";
    res.error_message = "缺少 runtime_session_id";
    return res;
  }

  std::error_code ec;
  fs::remove(TitleOverridePath(tool_id, session_id), ec);
  fs::remove(HomeDir() + "/.agent-pocket/agy-bridge/sessions/" + session_id + ".active", ec);
  fs::remove(HomeDir() + "/.agent-pocket/agy-bridge/pending/" + session_id + ".idle", ec);
  fs::remove(HomeDir() + "/.agent-pocket/agy-bridge/pending/" + session_id + ".question.json", ec);

  if (tool_id == "antigravity") {
    auto ep = ResolveAntigravityEndpoint();
    if (ep.ls_addr.empty() || ep.csrf.empty()) {
      res.error_code = "TOOL_NOT_READY";
      res.error_message = "未检测到 Antigravity 服务连接";
      return res;
    }
    std::string body = "{\"conversationId\":\"" + JsonEscape(session_id) + "\"}";
    std::string cmd =
        "curl -sS --max-time 6 -X POST " +
        ShellQuote("http://" + ep.ls_addr + "/product.v1.ConversationService/DeleteConversation") +
        " -H 'Content-Type: application/json' -H 'Connect-Protocol-Version: 1'" +
        " -H " + ShellQuote("x-antigravity-csrf-token: " + ep.csrf) +
        " -d " + ShellQuote(body);
    auto r = RunCommand(cmd, "", 7000);
    if (r.exit_code == 0 && r.stdout_text.find("\"code\":") == std::string::npos) {
      res.ok = true;
      res.mode = "desktop_live";
      res.reply_text = "已删除 Antigravity 会话";
      return res;
    }
    res.error_code = "DELETE_FAILED";
    res.error_message = Trim(r.stdout_text + " " + r.stderr_text);
    return res;
  }

  std::string trash_dir = HomeDir() + "/.agent-pocket/trash/" + tool_id;
  fs::create_directories(trash_dir, ec);

  if (tool_id == "dsh") {
    std::string src = HomeDir() + "/.dsh/sessions/" + session_id;
    if (PathExists(src)) {
      fs::rename(src, trash_dir + "/" + session_id, ec);
    }
    res.ok = true;
    res.mode = "soft_delete";
    res.reply_text = "已移入回收站 (~/.agent-pocket/trash/dsh)";
    return res;
  }

  if (tool_id == "codex") {
    std::string p = FindSessionFileByPrefix(HomeDir() + "/.codex/sessions", session_id, ".jsonl");
    if (p.empty()) {
      p = FindSessionFileByPrefix(HomeDir() + "/.codex/sessions", session_id, ".jsonl.zst");
    }
    if (!p.empty()) {
      fs::rename(p, trash_dir + "/" + fs::path(p).filename().string(), ec);
    }
    res.ok = true;
    res.mode = "soft_delete";
    res.reply_text = "已移入回收站 (~/.agent-pocket/trash/codex)";
    return res;
  }

  if (tool_id == "cursor") {
    std::string p = FindSessionFileByPrefix(HomeDir() + "/.cursor/projects", session_id, ".jsonl");
    if (!p.empty()) {
      fs::rename(p, trash_dir + "/" + fs::path(p).filename().string(), ec);
    }
    res.ok = true;
    res.mode = "soft_delete";
    res.reply_text = "已移入回收站 (~/.agent-pocket/trash/cursor)";
    return res;
  }

  if (tool_id == "pocket") {
    std::string p = HomeDir() + "/.agent-pocket/managed/" + session_id + ".jsonl";
    if (PathExists(p)) {
      fs::rename(p, trash_dir + "/" + session_id + ".jsonl", ec);
    }
    res.ok = true;
    res.mode = "soft_delete";
    res.reply_text = "已移入回收站 (~/.agent-pocket/trash/pocket)";
    return res;
  }

  res.error_code = "UNSUPPORTED_TOOL";
  res.error_message = "不支持的工具: " + tool_id;
  return res;
}

std::string BuildGitDiffJson(const std::string& cwd) {
  if (cwd.empty() || !PathExists(cwd)) return "{\"has_changes\":false}";
  auto inside = RunCommand("git rev-parse --is-inside-work-tree", cwd, 2000);
  if (inside.exit_code != 0 || Trim(inside.stdout_text) != "true") {
    return "{\"has_changes\":false}";
  }
  auto st = RunCommand("git status --porcelain", cwd, 3000);
  std::string porcelain = Trim(st.stdout_text);
  if (porcelain.empty()) {
    return "{\"has_changes\":false}";
  }
  int changed = 0;
  std::istringstream iss(porcelain);
  std::string line;
  while (std::getline(iss, line)) {
    if (!Trim(line).empty()) ++changed;
  }
  auto br = RunCommand("git rev-parse --abbrev-ref HEAD", cwd, 2000);
  std::string branch = Trim(br.stdout_text);
  auto diff = RunCommand("git diff --stat", cwd, 3000);
  std::string stat = Trim(diff.stdout_text);
  if (stat.empty()) stat = porcelain;
  if (stat.size() > 600) stat = stat.substr(0, 600) + "\n...";
  return "{\"has_changes\":true,\"branch\":\"" + JsonEscape(branch) +
         "\",\"changed_files\":" + std::to_string(changed) +
         ",\"stat\":\"" + JsonEscape(stat) + "\"}";
}

bool IsAntigravityConversationRunning(const std::string& session_id) {
  if (session_id.empty()) return false;
  auto ep = ResolveAntigravityEndpoint();
  if (ep.ls_addr.empty() || ep.csrf.empty()) return false;
  std::string q =
      "curl -sS --max-time 3 -X POST " +
      ShellQuote("http://" + ep.ls_addr + "/product.v1.ConversationService/GetConversation") +
      " -H 'Content-Type: application/json' -H 'Connect-Protocol-Version: 1'" +
      " -H " + ShellQuote("x-antigravity-csrf-token: " + ep.csrf) +
      " -d " + ShellQuote("{\"conversationId\":\"" + JsonEscape(session_id) + "\"}");
  auto st = RunCommand(q, "", 4000);
  return st.stdout_text.find("RUN_STATE_RUNNING") != std::string::npos;
}

}  // namespace agent_pocket
