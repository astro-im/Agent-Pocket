#pragma once

#include "tools.hpp"

#include <nlohmann/json.hpp>

#include <map>
#include <string>
#include <utility>
#include <vector>

namespace agent_pocket::agy_projects {

struct ProjectLookup {
  std::map<std::string, std::pair<std::string, std::string>> pid_info;
  std::map<std::string, std::pair<std::string, std::string>> conv_info;
};

struct EnsureProjectResult {
  bool ok = false;
  bool created = false;
  std::string project_id;
  std::string project_name;
  std::string project_path;
  std::string error_code;
  std::string error_message;
  std::string fix_hint;
};

std::string UrlDecodePath(const std::string& in);
std::string PathToFileUri(const std::string& abs_path);
std::string FileUriToPath(const std::string& uri);
std::string NormalizeDirectoryPath(const std::string& raw_path);
bool SameDirectoryPath(const std::string& a, const std::string& b);
std::string ExtractFirstResourceFolderUri(const nlohmann::json& doc);

// Read-only disk fallback used only when Antigravity's LanguageServerService is offline.
std::vector<ProjectSummary> LoadConfiguredProjects(const std::string& tool_id = "antigravity");
ProjectLookup LoadProjectLookup();

}  // namespace agent_pocket::agy_projects
