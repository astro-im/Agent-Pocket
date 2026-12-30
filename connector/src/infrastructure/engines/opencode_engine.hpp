#pragma once

#include "infrastructure/engines/stream_cli_engine_base.hpp"

#include <string>
#include <vector>

namespace agent_pocket {

// Strategy adapter for OpenCode (opencode.ai CLI / TUI / background service / desktop app).
class OpenCodeEngine final : public StreamCliEngineBase {
 public:
  std::string Id() const override { return "opencode"; }
  std::string DisplayName() const override { return "OpenCode"; }

  ToolCheckResult Check() override;
  bool IsDesktopAppRunning() override;
  ActionResult LaunchDesktopApp() override;
  ActionResult TriggerLogin() override;

  std::vector<ProjectSummary> ListProjects() override;
  std::vector<SessionSummary> ListSessions(int limit) override;
  std::vector<SessionMessage> ReadSession(const std::string& session_id,
                                          int max_messages) override;
  std::string DetectSessionModel(const std::string& session_id) override;
  bool IsSessionRunning(const std::string& session_id) override;

  // Pure helpers exposed for deterministic offline selftests.
  static bool ParseOpenCodeJsonEvent(const std::string& line,
                                     std::string* out_sid,
                                     std::string* out_text,
                                     bool* out_has_error,
                                     std::string* out_error_msg);
  static std::string FormatOpenCodeModelJson(const std::string& raw_model_json);

 protected:
  std::string ExecutionMode() const override { return "cli_native"; }
  bool ParseStreamJsonLine(const std::string& line, StreamEventSlice* out) const override;
  bool IsCliAvailable() const override;
  bool IsCliLoggedIn() const override;
  std::string CliMissingMessage() const override {
    return "本机未找到 OpenCode CLI（opencode）";
  }
  std::string AuthRequiredMessage() const override {
    return "OpenCode 尚未登录或配置模型凭证";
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
