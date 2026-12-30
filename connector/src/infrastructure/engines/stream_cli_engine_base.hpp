#pragma once

#include "domain/agent_engine.hpp"

#include <string>

namespace agent_pocket {

// Template Method base class for stream-json CLI / Buddy engines (WorkBuddy, Qwen, Cursor, Claude...).
// Encapsulates: auth pre-check, stream-json line parsing, 30-min timeout guard, desktop history
// context handoff, local JSONL mirror persistence, and soft delete.
class StreamCliEngineBase : public IAgentEngine {
 public:
  bool SupportsStreamingCli() const override { return true; }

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

 protected:
  struct StreamEventSlice {
    std::string session_id;
    std::string assistant_text;
    std::string result_text;
    bool has_result = false;
    bool result_is_error = false;
  };

  // Hooks implemented by each concrete CLI / Buddy engine.
  virtual std::string ExecutionMode() const { return "summary_handoff"; }
  virtual bool ParseStreamJsonLine(const std::string& /*line*/,
                                   StreamEventSlice* /*out*/) const {
    return false;
  }
  virtual bool IsCliAvailable() const = 0;
  virtual bool IsCliLoggedIn() const = 0;
  virtual std::string CliMissingMessage() const = 0;
  virtual std::string AuthRequiredMessage() const = 0;
  virtual std::string InstallHint() const = 0;
  virtual std::string LoginHint() const = 0;
  virtual std::string BuildTurnCommand(const std::string& resume_sid,
                                       const std::string& effective_cwd,
                                       const std::string& prompt,
                                       const SessionOptions& options) const = 0;
  virtual bool IsAuthErrorOutput(const std::string& combined_output) const = 0;

  // Handoff & pre-turn recovery policy hooks.
  virtual void PrepareBeforeTurn() const {}
  virtual bool PrepareRetryAfterTurnFailure(const std::string& /*error_text*/) const {
    return false;
  }
  virtual bool RequiresFirstTurnHandoff(const std::string& /*session_id*/) const { return false; }
  virtual bool RetryWithHandoffOnResumeFailure() const { return false; }
  virtual std::string HandoffContextHeader() const {
    return "[接续 " + DisplayName() + " 桌面会话历史上下文]";
  }

 private:
  struct TurnRunOutput {
    bool ok = false;
    bool auth_error = false;
    bool timed_out = false;
    std::string cli_sid;
    std::string reply_text;
    std::string error_text;
    int exit_code = -1;
  };

  TurnRunOutput RunStreamTurn(const std::string& logical_session_id,
                              const std::string& resume_sid,
                              const std::string& effective_cwd,
                              const std::string& actual_prompt,
                              const SessionOptions& options,
                              const ToolProgressFn& on_progress) const;

  std::string BuildHandoffPrompt(const std::string& session_id, const std::string& prompt);
};

}  // namespace agent_pocket
