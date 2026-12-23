#pragma once

#include "infrastructure/engines/stream_cli_engine_base.hpp"

#include <string>
#include <vector>

namespace agent_pocket {

class QwenEngine final : public StreamCliEngineBase {
 public:
  std::string Id() const override { return "qwen"; }
  std::string DisplayName() const override { return "千问 (QwenWork)"; }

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
  std::string CliMissingMessage() const override { return "未检测到千问命令行引擎（qoderclicn）"; }
  std::string AuthRequiredMessage() const override {
    return "千问命令行引擎尚未授权登录，请先在电脑完成授权后再发消息";
  }
  std::string InstallHint() const override;
  std::string LoginHint() const override;
  std::string BuildTurnCommand(const std::string& resume_sid,
                               const std::string& effective_cwd,
                               const std::string& prompt,
                               const SessionOptions& options) const override;
  void PrepareBeforeTurn() const override;
  bool PrepareRetryAfterTurnFailure(const std::string& error_text) const override;
  bool IsAuthErrorOutput(const std::string& combined_output) const override;
  bool RequiresFirstTurnHandoff(const std::string& session_id) const override;
};

}  // namespace agent_pocket
