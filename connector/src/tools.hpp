#pragma once

#include <cstddef>
#include <cstdint>
#include <functional>
#include <string>
#include <vector>

namespace agent_pocket {

enum class ToolState {
  kReady,
  kNeedsSetup,
  kNotRunning,
  kNotInstalled,
};

struct SessionOptions {
  std::string model;            // empty = engine default
  std::string permission_mode;  // empty | "plan" | "ask" | "auto"
  std::vector<std::string> image_paths;  // per-turn local image paths (never persisted)
};

struct ToolCheckResult {
  std::string id;            // "antigravity" | "codex" | "dsh" | "cursor" | "workbuddy" | "qwen" | "opencode"
  std::string display_name;
  ToolState state = ToolState::kNotInstalled;
  bool app_running = false;
  std::string mode;          // "desktop_live" | "cli_native" | "summary_handoff"
  int session_count = 0;
  std::string detail;
  std::string fix_hint;
  std::vector<std::string> models;
  std::string default_model;
  std::vector<std::string> permission_modes;
  std::string default_permission_mode;
  bool supports_session_config = false;
  bool supports_model_switch_in_session = false;
};

struct SessionSummary {
  std::string tool_id;
  std::string session_id;
  std::string title;
  std::string project_path;
  std::string updated_at;
  std::string status;
  std::string model;
};

struct ProjectSummary {
  std::string tool_id;
  std::string id;
  std::string name;
  std::string path;
};

struct SessionMessage {
  std::string role;  // "user" | "assistant"
  std::string text;
};

struct ActionResult {
  bool ok = false;
  std::string tool_id;
  std::string session_id;
  std::string mode;
  std::string reply_text;
  std::string error_code;
  std::string error_message;
  std::string fix_hint;
};

// Progress callback for long-running CLI turns (currently Grok Build / cursor `agent -p`).
// Called with the runtime session id and the accumulated assistant markdown so far.
using ToolProgressFn =
    std::function<void(const std::string& runtime_session_id, const std::string& markdown)>;

// Runs 4-tool onboarding doctor (Antigravity, Codex, DSH, Cursor).
std::vector<ToolCheckResult> RunFourToolDoctor();

// Lists real workspaces / projects configured across all 4 tools.
std::vector<ProjectSummary> ListToolProjects(const std::string& tool_filter = "all");

// Lists recent sessions across requested tool ("all" or specific tool_id).
std::vector<SessionSummary> ListToolSessions(const std::string& tool_filter = "all",
                                             int limit_per_tool = 5);

// Lists recent sessions belonging to a specific project path across requested tool(s).
std::vector<SessionSummary> ListToolSessionsForProject(const std::string& tool_filter,
                                                       const std::string& project_path,
                                                       int limit_per_tool = 60);

// Reads recent user/assistant messages from a session across any of the 4 tools.
std::vector<SessionMessage> ReadToolSession(const std::string& tool_id,
                                            const std::string& session_id,
                                            int max_messages = 6);

// Creates a new session in the target tool & sends initial prompt.
ActionResult CreateToolSession(const std::string& tool_id,
                               const std::string& cwd,
                               const std::string& prompt,
                               const std::string& title = "",
                               const std::string& project_id = "",
                               const ToolProgressFn& on_progress = nullptr,
                               const SessionOptions& options = {});

// Sends a follow-up message / resumes an existing session in the target tool.
// For codex: mode="queue" (default, desktop visible) or "exec" (immediate CLI reply).
ActionResult SendToolMessage(const std::string& tool_id,
                             const std::string& session_id,
                             const std::string& cwd,
                             const std::string& prompt,
                             const std::string& mode_override = "",
                             const ToolProgressFn& on_progress = nullptr,
                             const SessionOptions& options = {});

// Updates persisted/live session options (model and/or permission_mode) for an existing session.
ActionResult ConfigureToolSession(const std::string& tool_id,
                                  const std::string& session_id,
                                  const SessionOptions& options);

// Returns persisted session options (model & permission_mode) if any.
SessionOptions GetToolSessionOptions(const std::string& tool_id, const std::string& session_id);

// Returns effective model for a session (explicit session config override or engine-detected model).
std::string DetectToolSessionModel(const std::string& tool_id, const std::string& session_id);

// Updates a session's title or archived state (Antigravity native UpdateConversation + local title store).
ActionResult UpdateToolSession(const std::string& tool_id,
                               const std::string& session_id,
                               const std::string& new_title,
                               bool archive_flag = false);

// Deletes (Antigravity native DeleteConversation) or soft-deletes (DSH/Codex/Cursor -> trash) a session.
ActionResult DeleteToolSession(const std::string& tool_id,
                               const std::string& session_id);

// Returns persisted custom title override if any, or empty string.
std::string GetCustomSessionTitle(const std::string& tool_id, const std::string& session_id);

// Inspects cwd for uncommitted Git changes and returns a JSON object string (or "{}" if none/non-git).
std::string BuildGitDiffJson(const std::string& cwd);

// Returns true if an Antigravity conversation is currently in RUN_STATE_RUNNING.
bool IsAntigravityConversationRunning(const std::string& session_id);

// Returns true if a session for tool_id is currently actively running.
bool IsToolSessionRunning(const std::string& tool_id, const std::string& session_id);

// Returns true if the desktop application process for tool_id is currently running.
bool IsDesktopAppRunning(const std::string& tool_id);

// Launches the desktop application for tool_id on the host machine.
ActionResult LaunchDesktopTool(const std::string& tool_id);

// Triggers interactive CLI/browser login authorization for tool_id on the host machine.
ActionResult TriggerToolLogin(const std::string& tool_id);

// Returns true if tool_id uses synchronous stream-json CLI turns (ack early + stream.delta).
bool IsStreamingCliTool(const std::string& tool_id);

// Returns true if tool_id supports pending approvals or interactive user-choice prompts.
bool ToolSupportsInteractivePrompts(const std::string& tool_id);

// Returns true if tool_id supports detecting and resolving remote approval requests.
bool ToolSupportsRemoteApproval(const std::string& tool_id);

struct PendingInteraction {
  bool found = false;
  bool can_reply_remotely = false;
  std::string data_json;
};

// Detects pending user-choice prompts across Antigravity (live hook or transcript),
// Codex (rollout request_user_input / request_user_input_async), and DSH.
PendingInteraction DetectPendingToolQuestion(const std::string& tool_id,
                                             const std::string& session_id);

// Detects pending authorization/approval requests (Antigravity live PreToolUse hook).
PendingInteraction DetectPendingToolApproval(const std::string& tool_id,
                                             const std::string& session_id);

// Notifies an engine adapter that the paired mobile client opened/viewed a session,
// enabling live mobile approval handoff while the connector daemon is online.
void NotifyToolSessionViewed(const std::string& tool_id, const std::string& session_id);

// Refreshes the lightweight local bridge heartbeat file so desktop PreToolUse hooks
// know the connector daemon is alive even during transient relay reconnects.
void TouchBridgeHeartbeat();

// Delivers a user's approval decision (allow_once | allow_command | allow_session | skip | deny | abort)
// back to the waiting tool hook or session.
ActionResult SubmitToolApprovalDecision(const std::string& tool_id,
                                        const std::string& session_id,
                                        const std::string& approval_id,
                                        const std::string& decision,
                                        const std::string& reason = "");

}  // namespace agent_pocket
