#pragma once

#include <functional>
#include <string>
#include <vector>

namespace agent_pocket {

enum class ToolState {
  kReady,
  kNeedsSetup,
  kNotInstalled,
};

struct ToolCheckResult {
  std::string id;            // "antigravity" | "codex" | "dsh" | "cursor"
  std::string display_name;
  ToolState state = ToolState::kNotInstalled;
  std::string mode;          // "desktop_live" | "cli_native" | "summary_handoff"
  int session_count = 0;
  std::string detail;
  std::string fix_hint;
};

struct SessionSummary {
  std::string tool_id;
  std::string session_id;
  std::string title;
  std::string project_path;
  std::string updated_at;
  std::string status;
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
                               const ToolProgressFn& on_progress = nullptr);

// Sends a follow-up message / resumes an existing session in the target tool.
// For codex: mode="queue" (default, desktop visible) or "exec" (immediate CLI reply).
ActionResult SendToolMessage(const std::string& tool_id,
                             const std::string& session_id,
                             const std::string& cwd,
                             const std::string& prompt,
                             const std::string& mode_override = "",
                             const ToolProgressFn& on_progress = nullptr);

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

}  // namespace agent_pocket
