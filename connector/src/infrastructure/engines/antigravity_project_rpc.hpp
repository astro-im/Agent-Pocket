#pragma once

#include "infrastructure/engines/antigravity_project_store.hpp"
#include "tools.hpp"

#include <nlohmann/json.hpp>

#include <string>
#include <vector>

namespace agent_pocket::agy_projects {

// Queries live project documents via LanguageServerService/{ListProjects,ReadProjects}.
std::vector<nlohmann::json> FetchLiveProjectDocs(const std::string& ls_addr,
                                                 const std::string& csrf,
                                                 bool* out_rpc_ok = nullptr);

// Lists visible native projects (excluding sidecar, isWorkspaceOnly, and archived).
std::vector<ProjectSummary> ListLiveProjects(const std::string& ls_addr,
                                             const std::string& csrf,
                                             const std::string& tool_id = "antigravity",
                                             bool* out_rpc_ok = nullptr);

// Resolves an already-registered Antigravity native project via sanctioned read-only RPCs
// (ReadProject / ListProjects / ReadProjects). Never writes raw JSON files behind Antigravity
// or creates orphan unregistered projectIds (CreateProject is restricted to the Hub UI).
EnsureProjectResult ResolveExistingLiveProject(const std::string& ls_addr,
                                               const std::string& csrf,
                                               const std::string& requested_project_id,
                                               const std::string& raw_cwd);

}  // namespace agent_pocket::agy_projects
