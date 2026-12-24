#pragma once

#include "tools.hpp"

#include <cstdint>
#include <string>
#include <vector>

namespace agent_pocket::dispatcher_detail {

int64_t NowSec();
int64_t NowMs();
std::string HostOs();
std::string PathSep();
std::string HostName();
std::string BuildVersionFieldsJson();
std::string BuildToolsJsonFrom(const std::vector<ToolCheckResult>& results);
std::string BuildToolsJson();
std::string BuildToolsSig(const std::vector<ToolCheckResult>& results);
std::string BuildProjectsJson(const std::vector<ProjectSummary>& projects);
std::string BuildSessionsJson(const std::vector<ProjectSummary>& projects);
std::string BuildProjectSessionsJson(const std::vector<ProjectSummary>& projects,
                                     const std::string& project_path,
                                     const std::string& tool_filter = "all");
bool IsTemporarySessionTitle(const std::string& title);

}  // namespace agent_pocket::dispatcher_detail
