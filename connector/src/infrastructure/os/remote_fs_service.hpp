#pragma once

#include <string>

namespace agent_pocket {

// Builds the JSON payload for `fs.file` in response to `fs.read`.
std::string BuildFsReadPayload(const std::string& req_id,
                               const std::string& raw_path,
                               const std::string& cwd);

// Builds the JSON payload for `fs.entries` in response to `fs.list` or `fs.mkdir`.
// When `create_dir` is true, expands `~`, validates and creates the target folder,
// and reports `"ok": false, "error": "..."` on failure while keeping the listing
// at the valid parent directory rather than silently falling back to `$HOME`.
std::string BuildFsEntriesPayload(const std::string& req_id,
                                  const std::string& raw_path,
                                  bool create_dir);

}  // namespace agent_pocket
