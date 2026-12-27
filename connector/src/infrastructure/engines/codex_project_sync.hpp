#pragma once

#include "tools.hpp"

#include <string>
#include <vector>

namespace agent_pocket {

// Returns a normalized comparison key for Codex project paths (case/slash-folded on Windows).
std::string NormalizeCodexPathKey(const std::string& path);

// Reads projects + primary root paths from Codex's SQLite store (state_5.sqlite).
std::vector<ProjectSummary> LoadCodexSqliteProjects(const std::string& tool_id,
                                                    const std::string& codex_dir);

// Ensures `cwd` is registered as a Codex project via official `codex app-server` JSON-RPC
// (`project/create`) and attaches `thread_id` to it (`thread/metadata/update`).
// Best-effort and bounded to ~4s; returns true if project assignment succeeded.
bool SyncCodexProjectForThread(const std::string& codex_cmd,
                               const std::string& codex_dir,
                               const std::string& cwd,
                               const std::string& thread_id,
                               const std::string& preferred_project_id = "");

}  // namespace agent_pocket
