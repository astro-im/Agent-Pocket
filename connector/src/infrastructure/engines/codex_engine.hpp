#pragma once

#include "domain/agent_engine.hpp"

#include <string>
#include <vector>

namespace agent_pocket {

class CodexEngine final : public IAgentEngine {
 public:
  std::string Id() const override { return "codex"; }
  std::string DisplayName() const override { return "GPT (Codex)"; }
  bool SupportsInteractivePrompts() const override { return true; }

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
  ActionResult DeleteSession(const std::string& session_id) override;
  PendingInteraction DetectPendingQuestion(const std::string& session_id) override;

  static std::string FindCodexCommand();
  static std::vector<std::string> DetectAccessibleModels();
  static std::string DetectCodexModel();
  static std::string BuildModelFlag(const std::string& requested_model);
  static bool IsModelUnsupportedError(const std::string& stdout_text,
                                      const std::string& stderr_text);
  static std::string FormatCodexError(const std::string& stdout_text,
                                      const std::string& stderr_text);
};

}  // namespace agent_pocket
