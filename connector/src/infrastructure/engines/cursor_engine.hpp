#pragma once

#include "domain/agent_engine.hpp"

#include <string>
#include <vector>

namespace agent_pocket {

class CursorEngine final : public IAgentEngine {
 public:
  std::string Id() const override { return "cursor"; }
  std::string DisplayName() const override { return "Grok Build"; }
  bool SupportsStreamingCli() const override { return true; }

  ToolCheckResult Check() override;
  bool IsDesktopAppRunning() override;
  ActionResult LaunchDesktopApp() override;
  ActionResult TriggerLogin() override;

  std::vector<ProjectSummary> ListProjects() override;
  std::vector<SessionSummary> ListSessions(int limit) override;
  std::vector<SessionMessage> ReadSession(const std::string& session_id, int max_messages) override;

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
  ActionResult DeleteSession(const std::string& session_id) override;
};

}  // namespace agent_pocket
