#pragma once

#include "domain/agent_engine.hpp"

#include <memory>
#include <string>
#include <vector>

namespace agent_pocket {

// Application-layer Strategy Registry for IAgentEngine implementations.
// Zero platform macros and zero concrete engine coupling.
class EngineRegistry {
 public:
  static EngineRegistry& Instance();

  void Register(std::unique_ptr<IAgentEngine> engine);
  IAgentEngine* Find(const std::string& tool_id) const;
  const std::vector<std::unique_ptr<IAgentEngine>>& All() const { return engines_; }

  std::vector<ToolCheckResult> RunDoctorAll() const;
  std::vector<ProjectSummary> ListProjects(const std::string& tool_filter) const;
  std::vector<SessionSummary> ListSessions(const std::string& tool_filter, int limit_per_tool) const;
  std::vector<SessionSummary> ListSessionsForProject(const std::string& tool_filter,
                                                     const std::string& project_path,
                                                     int limit_per_tool) const;

 private:
  EngineRegistry() = default;
  std::vector<std::unique_ptr<IAgentEngine>> engines_;
};

}  // namespace agent_pocket
