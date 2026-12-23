#pragma once

#include "tools.hpp"

#include <string>

namespace agent_pocket {

// Persists per-session model and permission_mode overrides in ~/.agent-pocket/session_configs.tsv.
class SessionConfigStore {
 public:
  static SessionOptions Load(const std::string& tool_id, const std::string& session_id);
  static void Save(const std::string& tool_id,
                   const std::string& session_id,
                   const SessionOptions& options);
  static void Remove(const std::string& tool_id, const std::string& session_id);
};

}  // namespace agent_pocket
