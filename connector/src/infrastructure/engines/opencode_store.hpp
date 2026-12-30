#pragma once

#include "tools.hpp"

#include <string>
#include <vector>

namespace agent_pocket {

// Read-only SQLite / mirror repository helpers for OpenCode (~/.local/share/opencode/opencode.db).
std::string FindOpenCodeDbPath();
bool HasStoredOpenCodeCredentials();
int CountActiveOpenCodeSessions(const std::string& db_path);

std::vector<ProjectSummary> ListOpenCodeProjects(const std::string& tool_id);
std::vector<SessionSummary> ListOpenCodeSessions(const std::string& tool_id, int limit);
std::vector<SessionMessage> ReadOpenCodeSessionMessages(const std::string& tool_id,
                                                        const std::string& session_id,
                                                        int max_messages);
std::string DetectOpenCodeSessionModel(const std::string& session_id);
bool IsOpenCodeSessionBusy(const std::string& session_id);
std::string FormatOpenCodeModelJson(const std::string& raw_model_json);

}  // namespace agent_pocket
