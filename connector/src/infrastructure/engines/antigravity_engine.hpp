#pragma once

#include "domain/agent_engine.hpp"

#include <string>
#include <vector>

namespace agent_pocket {

class AntigravityEngine final : public IAgentEngine {
 public:
  std::string Id() const override { return "antigravity"; }
  std::string DisplayName() const override { return "Antigravity"; }
  bool SupportsInteractivePrompts() const override { return true; }
  bool SupportsRemoteApproval() const override { return true; }

  ToolCheckResult Check() override;
  bool IsDesktopAppRunning() override;
  ActionResult LaunchDesktopApp() override;

  std::vector<ProjectSummary> ListProjects() override;
  std::vector<SessionSummary> ListSessions(int limit) override;
  std::vector<SessionSummary> ListSessionsForProject(const std::string& project_path,
                                                     int limit) override;
  std::vector<SessionMessage> ReadSession(const std::string& session_id, int max_messages) override;
  std::string DetectSessionModel(const std::string& session_id) override;

  ActionResult CreateSession(const std::string& cwd,
                             const std::string& prompt,
                             const std::string& title,
                             const std::string& project_id,
                             const ToolProgressFn& on_progress,
                             const SessionOptions& options = {}) override;
  ActionResult SendMessage(const std::string& session_id,
                           const std::string& cwd,
                           const std::string& prompt,
                           const std::string& mode_override,
                           const ToolProgressFn& on_progress,
                           const SessionOptions& options = {}) override;
  ActionResult ApplySessionOptions(const std::string& session_id,
                                   const SessionOptions& options) override;
  ActionResult UpdateSession(const std::string& session_id,
                             const std::string& new_title,
                             bool archive_flag) override;
  ActionResult DeleteSession(const std::string& session_id) override;

  void NotifyMobileSessionViewed(const std::string& session_id) override;
  bool IsSessionRunning(const std::string& session_id) override;
  PendingInteraction DetectPendingQuestion(const std::string& session_id) override;
  PendingInteraction DetectPendingApproval(const std::string& session_id) override;
  ActionResult SubmitApprovalDecision(const std::string& session_id,
                                      const std::string& approval_id,
                                      const std::string& decision,
                                      const std::string& reason) override;
};

}  // namespace agent_pocket
