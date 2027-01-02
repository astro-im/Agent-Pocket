#include "tools.hpp"

#include "application/engine_registry.hpp"
#include "infrastructure/engines/antigravity_approval_helpers.hpp"
#include "infrastructure/engines/antigravity_engine.hpp"
#include "infrastructure/engines/codex_engine.hpp"
#include "infrastructure/engines/cursor_engine.hpp"
#include "infrastructure/engines/dsh_engine.hpp"
#include "infrastructure/engines/opencode_engine.hpp"
#include "infrastructure/engines/pocket_engine.hpp"
#include "infrastructure/engines/qwen_engine.hpp"
#include "infrastructure/engines/workbuddy_engine.hpp"
#include "infrastructure/os/engine_helpers.hpp"
#include "infrastructure/storage/session_config_store.hpp"
#include "shell_util.hpp"

#include <cctype>
#include <filesystem>
#include <memory>
#include <mutex>

namespace fs = std::filesystem;

namespace agent_pocket {

namespace {

void EnsureEnginesRegistered() {
  static std::once_flag once;
  std::call_once(once, []() {
    auto& reg = EngineRegistry::Instance();
    reg.Register(std::make_unique<AntigravityEngine>());
    reg.Register(std::make_unique<CodexEngine>());
    reg.Register(std::make_unique<DshEngine>());
    reg.Register(std::make_unique<CursorEngine>());
    reg.Register(std::make_unique<WorkBuddyEngine>());
    reg.Register(std::make_unique<QwenEngine>());
    reg.Register(std::make_unique<OpenCodeEngine>());
    reg.Register(std::make_unique<PocketEngine>());
  });
}

ActionResult UnsupportedToolResult(const std::string& tool_id, const std::string& prefix) {
  ActionResult res;
  res.tool_id = tool_id;
  res.error_code = "UNSUPPORTED_TOOL";
  res.error_message = prefix + tool_id;
  return res;
}

}  // namespace

std::vector<ToolCheckResult> RunFourToolDoctor() {
  EnsureEnginesRegistered();
  return EngineRegistry::Instance().RunDoctorAll();
}

std::vector<ProjectSummary> ListToolProjects(const std::string& tool_filter) {
  EnsureEnginesRegistered();
  return EngineRegistry::Instance().ListProjects(tool_filter);
}

std::vector<SessionSummary> ListToolSessions(const std::string& tool_filter, int limit_per_tool) {
  EnsureEnginesRegistered();
  return EngineRegistry::Instance().ListSessions(tool_filter, limit_per_tool);
}

std::vector<SessionSummary> ListToolSessionsForProject(const std::string& tool_filter,
                                                       const std::string& project_path,
                                                       int limit_per_tool) {
  EnsureEnginesRegistered();
  return EngineRegistry::Instance().ListSessionsForProject(tool_filter, project_path,
                                                           limit_per_tool);
}

std::vector<SessionMessage> ReadToolSession(const std::string& tool_id,
                                            const std::string& session_id,
                                            int max_messages) {
  EnsureEnginesRegistered();
  auto* engine = EngineRegistry::Instance().Find(tool_id);
  return engine ? engine->ReadSession(session_id, max_messages) : std::vector<SessionMessage>{};
}

ActionResult CreateToolSession(const std::string& tool_id,
                               const std::string& cwd,
                               const std::string& prompt,
                               const std::string& title,
                               const std::string& project_id,
                               const ToolProgressFn& on_progress,
                               const SessionOptions& options) {
  EnsureEnginesRegistered();
  auto* engine = EngineRegistry::Instance().Find(tool_id);
  if (!engine) return UnsupportedToolResult(tool_id, "不支持的工具: ");
  auto res = engine->CreateSession(cwd, prompt, title, project_id, on_progress, options);
  if (res.ok && !res.session_id.empty() &&
      (!options.model.empty() || !options.permission_mode.empty())) {
    SessionConfigStore::Save(tool_id, res.session_id, options);
    engine->ApplySessionOptions(res.session_id, options);
  }
  return res;
}

ActionResult SendToolMessage(const std::string& tool_id,
                             const std::string& session_id,
                             const std::string& cwd,
                             const std::string& prompt,
                             const std::string& mode_override,
                             const ToolProgressFn& on_progress,
                             const SessionOptions& options) {
  EnsureEnginesRegistered();
  auto* engine = EngineRegistry::Instance().Find(tool_id);
  if (!engine) return UnsupportedToolResult(tool_id, "不支持的工具: ");
  SessionOptions effective = SessionConfigStore::Load(tool_id, session_id);
  if (!options.model.empty()) effective.model = options.model;
  if (!options.permission_mode.empty()) effective.permission_mode = options.permission_mode;
  if (!session_id.empty() && (!options.model.empty() || !options.permission_mode.empty())) {
    SessionConfigStore::Save(tool_id, session_id, effective);
  }
  effective.image_paths = options.image_paths;
  return engine->SendMessage(session_id, cwd, prompt, mode_override, on_progress, effective);
}

ActionResult ConfigureToolSession(const std::string& tool_id,
                                  const std::string& session_id,
                                  const SessionOptions& options) {
  ActionResult res;
  res.tool_id = tool_id;
  res.session_id = session_id;
  if (session_id.empty()) {
    res.error_code = "INVALID_SESSION";
    res.error_message = "缺少 runtime_session_id";
    return res;
  }
  SessionConfigStore::Save(tool_id, session_id, options);
  SessionOptions merged = SessionConfigStore::Load(tool_id, session_id);
  EnsureEnginesRegistered();
  auto* engine = EngineRegistry::Instance().Find(tool_id);
  return engine ? engine->ApplySessionOptions(session_id, merged)
                : UnsupportedToolResult(tool_id, "不支持的工具: ");
}

SessionOptions GetToolSessionOptions(const std::string& tool_id, const std::string& session_id) {
  return SessionConfigStore::Load(tool_id, session_id);
}

std::string DetectToolSessionModel(const std::string& tool_id, const std::string& session_id) {
  SessionOptions opts = SessionConfigStore::Load(tool_id, session_id);
  if (!opts.model.empty() && opts.model != "auto" && opts.model != "Auto") {
    return opts.model;
  }
  EnsureEnginesRegistered();
  auto* engine = EngineRegistry::Instance().Find(tool_id);
  std::string detected = (engine && !session_id.empty()) ? engine->DetectSessionModel(session_id)
                                                         : std::string();
  return !detected.empty() ? detected : opts.model;
}

std::string GetCustomSessionTitle(const std::string& tool_id, const std::string& session_id) {
  return LoadCustomSessionTitle(tool_id, session_id);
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
  SaveCustomSessionTitle(tool_id, session_id, new_title);
  EnsureEnginesRegistered();
  auto* engine = EngineRegistry::Instance().Find(tool_id);
  return engine ? engine->UpdateSession(session_id, new_title, archive_flag)
                : UnsupportedToolResult(tool_id, "不支持的工具: ");
}

ActionResult DeleteToolSession(const std::string& tool_id, const std::string& session_id) {
  ActionResult res;
  res.tool_id = tool_id;
  res.session_id = session_id;
  if (session_id.empty()) {
    res.error_code = "INVALID_SESSION";
    res.error_message = "缺少 runtime_session_id";
    return res;
  }
  RemoveCustomSessionTitle(tool_id, session_id);
  SessionConfigStore::Remove(tool_id, session_id);
  std::error_code ec;
  std::string bridge = HomeDir() + "/.agent-pocket/agy-bridge";
  fs::remove(bridge + "/sessions/" + session_id + ".active", ec);
  fs::remove(bridge + "/sessions/" + session_id + ".mobile_watching", ec);
  fs::remove(bridge + "/sessions/" + session_id + ".permission", ec);
  fs::remove(bridge + "/sessions/" + session_id + ".allow_session", ec);
  fs::remove(bridge + "/sessions/" + session_id + ".allow_commands.json", ec);
  fs::remove(bridge + "/pending/" + session_id + ".question.json", ec);
  fs::remove(bridge + "/pending/" + session_id + ".approval.json", ec);

  EnsureEnginesRegistered();
  auto* engine = EngineRegistry::Instance().Find(tool_id);
  return engine ? engine->DeleteSession(session_id)
                : UnsupportedToolResult(tool_id, "不支持的工具: ");
}

std::string BuildGitDiffJson(const std::string& cwd) { return BuildGitDiffJsonImpl(cwd); }

bool IsAntigravityConversationRunning(const std::string& session_id) {
  return IsToolSessionRunning("antigravity", session_id);
}

bool IsToolSessionRunning(const std::string& tool_id, const std::string& session_id) {
  EnsureEnginesRegistered();
  auto* engine = EngineRegistry::Instance().Find(tool_id);
  return engine && engine->IsSessionRunning(session_id);
}

PendingInteraction DetectPendingToolQuestion(const std::string& tool_id,
                                             const std::string& session_id) {
  EnsureEnginesRegistered();
  auto* engine = EngineRegistry::Instance().Find(tool_id);
  return engine ? engine->DetectPendingQuestion(session_id) : PendingInteraction{};
}

PendingInteraction DetectPendingToolApproval(const std::string& tool_id,
                                             const std::string& session_id) {
  EnsureEnginesRegistered();
  auto* engine = EngineRegistry::Instance().Find(tool_id);
  return engine ? engine->DetectPendingApproval(session_id) : PendingInteraction{};
}

void NotifyToolSessionViewed(const std::string& tool_id, const std::string& session_id) {
  if (tool_id.empty() || session_id.empty()) return;
  EnsureEnginesRegistered();
  if (auto* engine = EngineRegistry::Instance().Find(tool_id)) {
    engine->NotifyMobileSessionViewed(session_id);
  }
}

void TouchBridgeHeartbeat() {
  agy_approval::TouchConnectorHeartbeat();
}

ActionResult SubmitToolApprovalDecision(const std::string& tool_id,
                                        const std::string& session_id,
                                        const std::string& approval_id,
                                        const std::string& decision,
                                        const std::string& reason) {
  auto is_safe_id = [](const std::string& s) -> bool {
    if (s.empty() || s.size() > 160 || s.find("..") != std::string::npos) return false;
    for (unsigned char c : s) {
      if (!(std::isalnum(c) || c == '_' || c == '-' || c == '.' || c == ':')) return false;
    }
    return true;
  };
  if (!is_safe_id(session_id) || !is_safe_id(approval_id) || decision.empty()) {
    ActionResult res;
    res.tool_id = tool_id;
    res.session_id = session_id;
    res.error_code = "INVALID_APPROVAL";
    res.error_message = "非法或缺少 session_id / approval_id / decision";
    return res;
  }
  EnsureEnginesRegistered();
  auto* engine = EngineRegistry::Instance().Find(tool_id);
  if (engine) return engine->SubmitApprovalDecision(session_id, approval_id, decision, reason);
  ActionResult res;
  res.ok = true;
  res.tool_id = tool_id;
  res.session_id = session_id;
  res.mode = "recorded";
  res.reply_text = "已记录审批决定";
  return res;
}

bool IsDesktopAppRunning(const std::string& tool_id) {
  EnsureEnginesRegistered();
  auto* engine = EngineRegistry::Instance().Find(tool_id);
  return engine && engine->IsDesktopAppRunning();
}

ActionResult LaunchDesktopTool(const std::string& tool_id) {
  EnsureEnginesRegistered();
  auto* engine = EngineRegistry::Instance().Find(tool_id);
  return engine ? engine->LaunchDesktopApp()
                : UnsupportedToolResult(tool_id, "不支持启动未知工具: ");
}

ActionResult TriggerToolLogin(const std::string& tool_id) {
  EnsureEnginesRegistered();
  auto* engine = EngineRegistry::Instance().Find(tool_id);
  return engine ? engine->TriggerLogin()
                : UnsupportedToolResult(tool_id, "该工具暂不支持一键发起授权: ");
}

bool IsStreamingCliTool(const std::string& tool_id) {
  EnsureEnginesRegistered();
  auto* engine = EngineRegistry::Instance().Find(tool_id);
  return engine && engine->SupportsStreamingCli();
}

bool ToolSupportsInteractivePrompts(const std::string& tool_id) {
  EnsureEnginesRegistered();
  auto* engine = EngineRegistry::Instance().Find(tool_id);
  return engine && engine->SupportsInteractivePrompts();
}

bool ToolSupportsRemoteApproval(const std::string& tool_id) {
  EnsureEnginesRegistered();
  auto* engine = EngineRegistry::Instance().Find(tool_id);
  return engine && engine->SupportsRemoteApproval();
}

}  // namespace agent_pocket
