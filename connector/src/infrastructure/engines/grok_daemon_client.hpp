#pragma once

#include "domain/agent_engine.hpp"

#include <string>
#include <vector>

namespace agent_pocket {

enum class GrokDaemonStatus {
  kUnavailable,
  kUnauthenticated,
  kReady,
};

struct GrokDaemonProbeResult {
  GrokDaemonStatus status = GrokDaemonStatus::kUnavailable;
  std::string socket_path;
  std::vector<std::string> models;
  std::string error_detail;
};

// Finds the active Grok Build / Cursor 3.x agent-host-daemon Unix socket, if any.
std::string FindGrokDaemonSocket();

// Probes the running agent-host-daemon via AgentHostService/ListModels.
GrokDaemonProbeResult ProbeGrokDaemon();

// Lists live sessions directly from agent-host-daemon.
std::vector<SessionSummary> ListGrokDaemonSessions(const std::string& socket_path, int limit);

// Creates a new session visible immediately in Grok Build desktop UI.
bool CreateGrokDaemonSession(const std::string& socket_path,
                             const std::string& cwd,
                             std::string* out_session_id,
                             std::string* out_error,
                             bool* out_is_auth_error);

// Sends a message into an existing Grok Build desktop session and streams the reply live.
ActionResult SendGrokDaemonMessage(const std::string& socket_path,
                                   const std::string& session_id,
                                   const std::string& prompt,
                                   const std::string& model,
                                   const ToolProgressFn& on_progress);

// Deletes a session directly from Grok Build desktop daemon.
bool DeleteGrokDaemonSession(const std::string& socket_path,
                             const std::string& session_id,
                             std::string* out_error);

}  // namespace agent_pocket
