#pragma once

#include "tools.hpp"

#include <string>
#include <vector>

namespace agent_pocket {

// Pure domain port for any local AI engine (IDE, CLI, Buddy, or ACP daemon).
// Concrete adapters live in infrastructure/engines/ and register in EngineRegistry.
class IAgentEngine {
 public:
  virtual ~IAgentEngine() = default;

  virtual std::string Id() const = 0;
  virtual std::string DisplayName() const = 0;
  virtual bool IncludeInDoctor() const { return true; }
  virtual bool SupportsStreamingCli() const { return false; }
  virtual bool SupportsInteractivePrompts() const { return false; }
  virtual bool SupportsRemoteApproval() const { return false; }

  // Lifecycle & 4-state health check (must stay fast, <= 4s).
  virtual ToolCheckResult Check() = 0;
  virtual bool IsDesktopAppRunning() = 0;
  virtual ActionResult LaunchDesktopApp() = 0;
  virtual ActionResult TriggerLogin() {
    ActionResult res;
    res.tool_id = Id();
    res.error_code = "UNSUPPORTED_TOOL";
    res.error_message = "该工具暂不支持一键发起授权: " + Id();
    return res;
  }

  // Discovery & read-only history.
  virtual std::vector<ProjectSummary> ListProjects() = 0;
  virtual std::vector<SessionSummary> ListSessions(int limit) = 0;
  virtual std::vector<SessionSummary> ListSessionsForProject(const std::string& project_path,
                                                             int limit);
  virtual std::vector<SessionMessage> ReadSession(const std::string& session_id,
                                                  int max_messages) = 0;
  virtual std::string DetectSessionModel(const std::string& /*session_id*/) { return ""; }

  // Session write operations.
  virtual ActionResult CreateSession(const std::string& cwd,
                                     const std::string& prompt,
                                     const std::string& title,
                                     const std::string& project_id,
                                     const ToolProgressFn& on_progress,
                                     const SessionOptions& options = {}) = 0;
  virtual ActionResult SendMessage(const std::string& session_id,
                                   const std::string& cwd,
                                   const std::string& prompt,
                                   const std::string& mode_override,
                                   const ToolProgressFn& on_progress,
                                   const SessionOptions& options = {}) = 0;
  virtual ActionResult ApplySessionOptions(const std::string& session_id,
                                           const SessionOptions& /*options*/) {
    ActionResult res;
    res.ok = true;
    res.tool_id = Id();
    res.session_id = session_id;
    res.mode = "persisted";
    res.reply_text = "已更新会话配置，将在下一条消息生效";
    return res;
  }
  virtual ActionResult UpdateSession(const std::string& session_id,
                                     const std::string& /*new_title*/,
                                     bool /*archive_flag*/) {
    ActionResult res;
    res.ok = true;
    res.tool_id = Id();
    res.session_id = session_id;
    res.mode = "local_meta";
    res.reply_text = "已更新会话标题";
    return res;
  }
  virtual ActionResult DeleteSession(const std::string& session_id) = 0;

  // Optional live-session / interactive hooks.
  virtual void NotifyMobileSessionViewed(const std::string& /*session_id*/) {}
  virtual bool IsSessionRunning(const std::string& /*session_id*/) { return false; }
  virtual PendingInteraction DetectPendingQuestion(const std::string& /*session_id*/) { return {}; }
  virtual PendingInteraction DetectPendingApproval(const std::string& /*session_id*/) { return {}; }
  virtual ActionResult SubmitApprovalDecision(const std::string& /*session_id*/,
                                              const std::string& /*approval_id*/,
                                              const std::string& /*decision*/,
                                              const std::string& /*reason*/) {
    ActionResult res;
    res.tool_id = Id();
    res.error_code = "UNSUPPORTED_TOOL";
    res.error_message = "该工具暂不支持远程审批: " + Id();
    return res;
  }
};

}  // namespace agent_pocket
