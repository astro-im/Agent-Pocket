#pragma once

#include "infrastructure/engines/stream_cli_engine_base.hpp"

#include <string>
#include <vector>

namespace agent_pocket {

class WorkBuddyEngine final : public StreamCliEngineBase {
 public:
  std::string Id() const override { return "workbuddy"; }
  std::string DisplayName() const override { return "WorkBuddy"; }

  ToolCheckResult Check() override;
  bool IsDesktopAppRunning() override;
  ActionResult LaunchDesktopApp() override;
  ActionResult TriggerLogin() override;

  std::vector<ProjectSummary> ListProjects() override;
  std::vector<SessionSummary> ListSessions(int limit) override;
  std::vector<SessionMessage> ReadSession(const std::string& session_id, int max_messages) override;

 protected:
  bool IsCliAvailable() const override;
  bool IsCliLoggedIn() const override;
  std::string CliMissingMessage() const override { return "未检测到 WorkBuddy 命令行执行引擎"; }
  std::string AuthRequiredMessage() const override {
    return "WorkBuddy 命令行尚未授权登录，请先在电脑完成一次 /login 授权";
  }
  std::string InstallHint() const override;
  std::string LoginHint() const override;
  std::string BuildTurnCommand(const std::string& resume_sid,
                               const std::string& effective_cwd,
                               const std::string& prompt,
                               const SessionOptions& options) const override;
  bool IsAuthErrorOutput(const std::string& combined_output) const override;
  bool RetryWithHandoffOnResumeFailure() const override { return true; }
};

}  // namespace agent_pocket
