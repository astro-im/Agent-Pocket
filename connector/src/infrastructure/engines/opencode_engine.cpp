#include "infrastructure/engines/opencode_engine.hpp"

#include "infrastructure/engines/opencode_store.hpp"
#include "infrastructure/os/engine_helpers.hpp"
#include "infrastructure/storage/json_sqlite_helpers.hpp"
#include "shell_util.hpp"

#include <algorithm>
#include <cctype>
#include <chrono>
#include <cstdlib>
#include <filesystem>
#include <fstream>
#include <mutex>
#include <sstream>

namespace fs = std::filesystem;

namespace agent_pocket {

namespace {

std::string FindOpenCodeCliBin() {
  std::string home = HomeDir();
#ifdef _WIN32
  std::string local_app = GetEnvString("LOCALAPPDATA");
  std::string app_data = GetEnvString("APPDATA");
  std::vector<std::string> candidates;
  if (!home.empty()) candidates.push_back(home + "\\.opencode\\bin\\opencode.exe");
  if (!local_app.empty()) {
    candidates.push_back(local_app + "\\opencode\\bin\\opencode.exe");
    candidates.push_back(local_app + "\\Programs\\OpenCode\\opencode-cli.exe");
    candidates.push_back(local_app + "\\Programs\\OpenCode\\opencode.exe");
  }
  if (!app_data.empty()) candidates.push_back(app_data + "\\npm\\opencode.cmd");
  for (const auto& c : candidates) {
    if (IsExecutable(c)) return c;
  }
  for (const char* name : {"opencode.exe", "opencode.cmd"}) {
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
  std::vector<std::string> candidates = {
      home + "/.opencode/bin/opencode",
      "/opt/homebrew/bin/opencode",
      "/usr/local/bin/opencode",
      home + "/.local/bin/opencode",
#ifdef __APPLE__
      "/Applications/OpenCode.app/Contents/MacOS/opencode-cli",
      "/Applications/OpenCode.app/Contents/Resources/bin/opencode",
      home + "/Applications/OpenCode.app/Contents/MacOS/opencode-cli",
      home + "/Applications/OpenCode.app/Contents/Resources/bin/opencode",
#endif
  };
  for (const auto& c : candidates) {
    if (IsExecutable(c)) return c;
  }
  auto r = RunCommand("which opencode 2>/dev/null", "", 2000);
  std::string p = Trim(r.stdout_text);
  return (!p.empty() && IsExecutable(p)) ? p : "";
#endif
}

bool IsDesktopInstalled() {
#ifdef _WIN32
  std::string local_app = GetEnvString("LOCALAPPDATA");
  std::string prog = GetEnvString("PROGRAMFILES");
  return (!local_app.empty() &&
          (PathExists(local_app + "\\Programs\\OpenCode\\OpenCode.exe") ||
           PathExists(local_app + "\\Programs\\opencode-desktop\\OpenCode.exe"))) ||
         (!prog.empty() && PathExists(prog + "\\OpenCode\\OpenCode.exe"));
#elif defined(__APPLE__)
  return PathExists("/Applications/OpenCode.app") ||
         PathExists(HomeDir() + "/Applications/OpenCode.app");
#else
  return IsExecutable("/usr/bin/opencode-desktop") ||
         IsExecutable("/opt/OpenCode/opencode-desktop");
#endif
}

bool HasOpenCodeEnvApiKey() {
  for (const char* k : {"OPENCODE_API_KEY", "ANTHROPIC_API_KEY", "OPENAI_API_KEY",
                        "GEMINI_API_KEY", "GOOGLE_GENERATIVE_AI_API_KEY", "DEEPSEEK_API_KEY",
                        "OPENROUTER_API_KEY", "XAI_API_KEY"}) {
    if (!GetEnvString(k).empty()) return true;
  }
  return false;
}

std::vector<std::string> LoadCachedModels(const std::string& cli_bin) {
  static std::mutex models_mu;
  static std::vector<std::string> cached_models;
  std::lock_guard<std::mutex> lk(models_mu);
  if (!cached_models.empty()) return cached_models;
  cached_models.push_back("Auto");
  if (!cli_bin.empty()) {
    auto mr = RunCommand(ShellQuote(cli_bin) + " models 2>/dev/null", "", 4000);
    std::istringstream iss(mr.stdout_text);
    std::string line;
    while (std::getline(iss, line) && cached_models.size() < 80) {
      std::string t = Trim(line);
      if (t.empty() || t.find(' ') != std::string::npos || t.find('/') == std::string::npos) {
        continue;
      }
      cached_models.push_back(t);
    }
  }
  if (cached_models.size() <= 1) {
    for (const char* m : {"opencode/claude-sonnet-4-6", "opencode/gpt-5.3-codex",
                          "opencode/deepseek-v4.1-flash", "opencode/gemini-3.8-flash"}) {
      cached_models.emplace_back(m);
    }
  }
  return cached_models;
}

}  // namespace

std::string OpenCodeEngine::FormatOpenCodeModelJson(const std::string& raw_model_json) {
  return agent_pocket::FormatOpenCodeModelJson(raw_model_json);
}

bool OpenCodeEngine::ParseOpenCodeJsonEvent(const std::string& line,
                                            std::string* out_sid,
                                            std::string* out_text,
                                            bool* out_has_error,
                                            std::string* out_error_msg) {
  if (line.empty() || line.front() != '{') return false;
  nlohmann::json d;
  if (!ParseJsonText(line, &d) || !d.is_object()) return false;
  std::string sid = JsonString(d, "sessionID", JsonString(d, "session_id"));
  if (out_sid && !sid.empty()) *out_sid = sid;
  std::string type = JsonString(d, "type");
  if (type == "text") {
    std::string txt;
    if (d.contains("part") && d["part"].is_object()) {
      txt = JsonString(d["part"], "text");
    }
    if (txt.empty()) txt = JsonString(d, "text");
    if (out_text) *out_text = std::move(txt);
    return true;
  }
  if (type == "error") {
    if (out_has_error) *out_has_error = true;
    std::string msg;
    if (d.contains("error") && d["error"].is_object()) {
      const auto& err = d["error"];
      if (err.contains("data") && err["data"].is_object()) {
        msg = JsonString(err["data"], "message");
      }
      if (msg.empty()) msg = JsonString(err, "message", JsonString(err, "name"));
    }
    if (msg.empty()) msg = JsonString(d, "error", JsonString(d, "message"));
    if (out_error_msg) *out_error_msg = std::move(msg);
    return true;
  }
  return !sid.empty() || type == "step_start" || type == "step_finish" || type == "tool_use";
}

bool OpenCodeEngine::ParseStreamJsonLine(const std::string& line, StreamEventSlice* out) const {
  if (!out) return false;
  bool matched = ParseOpenCodeJsonEvent(line, &out->session_id, &out->assistant_text,
                                        &out->result_is_error, &out->result_text);
  out->has_result = out->result_is_error;
  return matched;
}

bool OpenCodeEngine::IsDesktopAppRunning() {
#ifdef _WIN32
  return IsDesktopInstalled() && HasWindowsProcess({"opencode-desktop.exe", "opencode.exe"});
#elif defined(__APPLE__)
  std::string table = CachedProcessTableSnapshot();
  if (table.empty()) return false;
  std::istringstream iss(table);
  std::string line;
  while (std::getline(iss, line)) {
    if (line.find("OpenCode.app/Contents/MacOS/") != std::string::npos &&
        line.find("--type=") == std::string::npos &&
        line.find("opencode-cli") == std::string::npos &&
        line.find("serve --service") == std::string::npos) {
      return true;
    }
  }
  return false;
#else
  return PgrepMatch("opencode-desktop", true);
#endif
}

bool OpenCodeEngine::IsCliAvailable() const { return !FindOpenCodeCliBin().empty(); }

bool OpenCodeEngine::IsCliLoggedIn() const {
  if (HasOpenCodeEnvApiKey() || HasStoredOpenCodeCredentials()) return true;
  std::string cli_bin = FindOpenCodeCliBin();
  if (cli_bin.empty()) return false;
  static std::mutex auth_mu;
  static bool cached_ok = false;
  static std::chrono::steady_clock::time_point last_check{};
  auto now = std::chrono::steady_clock::now();
  {
    std::lock_guard<std::mutex> lk(auth_mu);
    if (std::chrono::duration_cast<std::chrono::seconds>(now - last_check).count() < 30) {
      return cached_ok;
    }
  }
  auto r = RunCommand(ShellQuote(cli_bin) + " auth list 2>&1", "", 3500);
  std::string lower = r.stdout_text + r.stderr_text;
  std::transform(lower.begin(), lower.end(), lower.begin(),
                 [](unsigned char c) { return static_cast<char>(std::tolower(c)); });
  bool ok = r.exit_code == 0 &&
            (lower.find("stored") != std::string::npos || lower.find("active") != std::string::npos) &&
            lower.find("no credentials") == std::string::npos;
  std::lock_guard<std::mutex> lk(auth_mu);
  cached_ok = ok;
  last_check = std::chrono::steady_clock::now();
  return ok;
}

std::string OpenCodeEngine::InstallHint() const {
#ifdef _WIN32
  return "在电脑终端执行 npm i -g opencode-ai，或前往 https://opencode.ai 下载安装";
#else
  return "在电脑终端执行 curl -fsSL https://opencode.ai/install | bash（或 brew install opencode）";
#endif
}

std::string OpenCodeEngine::LoginHint() const {
  std::string cli_bin = FindOpenCodeCliBin();
  if (cli_bin.empty()) return InstallHint();
  return "在电脑终端执行一次: " + ShellQuote(cli_bin) + " auth login 完成登录或配置模型凭证";
}

std::string OpenCodeEngine::BuildTurnCommand(const std::string& resume_sid,
                                             const std::string& /*effective_cwd*/,
                                             const std::string& prompt,
                                             const SessionOptions& options) const {
  std::string cmd = ShellQuote(FindOpenCodeCliBin()) + " run --format json --auto";
  if (options.permission_mode == "plan") cmd += " --agent plan";
  if (!options.model.empty() && options.model != "Auto" && options.model != "auto") {
    cmd += " --model " + ShellQuote(options.model);
  }
  if (!resume_sid.empty() && resume_sid.rfind("ses_", 0) == 0) {
    cmd += " --session " + ShellQuote(resume_sid);
  }
  for (const auto& img : options.image_paths) {
    if (!img.empty() && PathExists(img)) cmd += " --file " + ShellQuote(img);
  }
  cmd += " -- " + ShellQuote(prompt);
  return cmd;
}

bool OpenCodeEngine::IsAuthErrorOutput(const std::string& text) const {
  std::string lower = text;
  std::transform(lower.begin(), lower.end(), lower.begin(),
                 [](unsigned char c) { return static_cast<char>(std::tolower(c)); });
  return lower.find("opencode auth login") != std::string::npos ||
         lower.find("providerautherror") != std::string::npos ||
         lower.find("no api key") != std::string::npos ||
         lower.find("invalid api key") != std::string::npos ||
         lower.find("authentication_failed") != std::string::npos ||
         lower.find("not logged in") != std::string::npos;
}

ToolCheckResult OpenCodeEngine::Check() {
  ToolCheckResult r;
  r.id = Id();
  r.display_name = DisplayName();
  r.mode = ExecutionMode();
  r.app_running = IsDesktopAppRunning();
  r.default_model = "Auto";
  r.permission_modes = {"auto", "plan"};
  r.default_permission_mode = "auto";
  r.supports_session_config = true;
  r.supports_model_switch_in_session = true;

  bool app_installed = IsDesktopInstalled();
  std::string cli_bin = FindOpenCodeCliBin();
  r.session_count = CountActiveOpenCodeSessions(FindOpenCodeDbPath());

  if (!app_installed && cli_bin.empty()) {
    r.state = ToolState::kNotInstalled;
    r.detail = "未检测到 OpenCode CLI 或桌面端";
    r.fix_hint = InstallHint();
    return r;
  }
  if (cli_bin.empty()) {
    r.state = ToolState::kNeedsSetup;
    r.detail = "已发现 OpenCode 桌面端，但未找到 opencode 命令行工具";
    r.fix_hint = InstallHint();
    return r;
  }
  r.models = LoadCachedModels(cli_bin);
  if (IsCliLoggedIn()) {
    r.state = ToolState::kReady;
    r.detail = r.app_running
                   ? "OpenCode 桌面端与 CLI 均在线（支持流式执行、多模型切换与原生会话同步）"
                   : "OpenCode CLI 已就绪（无头模式可随时新建与续聊；与本机 TUI / 服务共享会话）";
    return r;
  }
  r.state = ToolState::kNeedsSetup;
  r.detail = "已检测到 OpenCode CLI，尚未登录账号或配置模型凭证";
  r.fix_hint = LoginHint();
  return r;
}

ActionResult OpenCodeEngine::LaunchDesktopApp() {
  std::string local_app = GetEnvString("LOCALAPPDATA");
  return LaunchDesktopByPlatform(
      Id(), IsDesktopAppRunning(),
      {local_app + "\\Programs\\OpenCode\\OpenCode.exe",
       local_app + "\\Programs\\opencode-desktop\\OpenCode.exe"},
      {"OpenCode"}, {"opencode-desktop"});
}

ActionResult OpenCodeEngine::TriggerLogin() {
  ActionResult res;
  res.tool_id = Id();
  std::string cli_bin = FindOpenCodeCliBin();
  if (cli_bin.empty()) {
    res.error_code = "CLI_NOT_INSTALLED";
    res.error_message = "电脑尚未安装 OpenCode CLI，请先安装后再发起授权";
    res.fix_hint = InstallHint();
    return res;
  }
  if (IsCliLoggedIn()) {
    res.ok = true;
    res.reply_text = "OpenCode 已完成凭证授权，正在刷新状态…";
    return res;
  }
#ifdef _WIN32
  if (std::system(("start \"OpenCode Login\" cmd /k \"" + ShellQuote(cli_bin) + " auth login\"").c_str()) != 0) {
    res.error_code = "LOGIN_LAUNCH_FAILED";
    res.error_message = "无法在电脑端拉起 OpenCode 授权终端，请手动执行授权命令";
    res.fix_hint = LoginHint();
    return res;
  }
#elif defined(__APPLE__)
  std::string dir = HomeDir() + "/.agent-pocket";
  std::error_code ec;
  fs::create_directories(dir, ec);
  std::string script = dir + "/opencode-login.command";
  {
    std::ofstream out(script);
    out << "#!/usr/bin/env bash\n"
        << "echo '=== OpenCode 登录与模型凭证引导 ==='\n"
        << "echo '请按提示选择提供商并完成浏览器授权或粘贴 API Key：'\n"
        << "echo ''\n"
        << ShellQuote(cli_bin) << " auth login\n";
  }
  RunCommand("chmod +x " + ShellQuote(script), "", 2000);
  if (RunCommand("open " + ShellQuote(script), "", 4000).exit_code != 0) {
    res.error_code = "LOGIN_LAUNCH_FAILED";
    res.error_message = "无法在电脑端打开终端授权窗口，请复制命令手动执行";
    res.fix_hint = LoginHint();
    return res;
  }
#else
  res.error_code = "LOGIN_LAUNCH_FAILED";
  res.error_message = "请在电脑终端运行 opencode auth login 完成授权";
  res.fix_hint = LoginHint();
  return res;
#endif
  res.ok = true;
  res.reply_text = "已在电脑端打开 OpenCode 授权终端，请按提示完成登录，完成后手机端会自动刷新";
  return res;
}

std::vector<ProjectSummary> OpenCodeEngine::ListProjects() {
  return ListOpenCodeProjects(Id());
}

std::vector<SessionSummary> OpenCodeEngine::ListSessions(int limit) {
  return ListOpenCodeSessions(Id(), limit);
}

std::vector<SessionMessage> OpenCodeEngine::ReadSession(const std::string& session_id,
                                                        int max_messages) {
  return ReadOpenCodeSessionMessages(Id(), session_id, max_messages);
}

std::string OpenCodeEngine::DetectSessionModel(const std::string& session_id) {
  return DetectOpenCodeSessionModel(session_id);
}

bool OpenCodeEngine::IsSessionRunning(const std::string& session_id) {
  return IsOpenCodeSessionBusy(session_id);
}

}  // namespace agent_pocket
