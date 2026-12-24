#include "application/engine_registry.hpp"

#include <algorithm>

namespace agent_pocket {

namespace {

std::string NormalizeComparePath(std::string p) {
  while (!p.empty() && (p.front() == ' ' || p.front() == '\t')) p.erase(p.begin());
  while (!p.empty() && (p.back() == ' ' || p.back() == '\t')) p.pop_back();
  while (p.size() > 1 && (p.back() == '/' || p.back() == '\\')) p.pop_back();
  return p;
}

}  // namespace

std::vector<SessionSummary> IAgentEngine::ListSessionsForProject(const std::string& project_path,
                                                                 int limit) {
  std::string target = NormalizeComparePath(project_path);
  if (target.empty() || limit <= 0) return {};
  auto all = ListSessions(std::max(limit * 4, 200));
  std::vector<SessionSummary> out;
  for (auto& s : all) {
    if (NormalizeComparePath(s.project_path) == target) {
      out.push_back(std::move(s));
      if (static_cast<int>(out.size()) >= limit) break;
    }
  }
  return out;
}

EngineRegistry& EngineRegistry::Instance() {
  static EngineRegistry inst;
  return inst;
}

void EngineRegistry::Register(std::unique_ptr<IAgentEngine> engine) {
  if (!engine) return;
  for (auto& existing : engines_) {
    if (existing->Id() == engine->Id()) {
      existing = std::move(engine);
      return;
    }
  }
  engines_.push_back(std::move(engine));
}

IAgentEngine* EngineRegistry::Find(const std::string& tool_id) const {
  for (const auto& engine : engines_) {
    if (engine->Id() == tool_id) return engine.get();
  }
  return nullptr;
}

std::vector<ToolCheckResult> EngineRegistry::RunDoctorAll() const {
  std::vector<ToolCheckResult> out;
  out.reserve(engines_.size());
  for (const auto& engine : engines_) {
    if (!engine->IncludeInDoctor()) continue;
    out.push_back(engine->Check());
  }
  return out;
}

std::vector<ProjectSummary> EngineRegistry::ListProjects(const std::string& tool_filter) const {
  std::vector<ProjectSummary> out;
  for (const auto& engine : engines_) {
    if (tool_filter.empty() || tool_filter == "all") {
      if (!engine->IncludeInDoctor()) continue;
    } else if (tool_filter != engine->Id()) {
      continue;
    }
    auto items = engine->ListProjects();
    out.insert(out.end(), std::make_move_iterator(items.begin()),
               std::make_move_iterator(items.end()));
  }
  return out;
}

std::vector<SessionSummary> EngineRegistry::ListSessions(const std::string& tool_filter,
                                                         int limit_per_tool) const {
  std::vector<SessionSummary> out;
  for (const auto& engine : engines_) {
    if (tool_filter.empty() || tool_filter == "all") {
      if (!engine->IncludeInDoctor()) continue;
    } else if (tool_filter != engine->Id()) {
      continue;
    }
    auto items = engine->ListSessions(limit_per_tool);
    out.insert(out.end(), std::make_move_iterator(items.begin()),
               std::make_move_iterator(items.end()));
  }
  return out;
}

std::vector<SessionSummary> EngineRegistry::ListSessionsForProject(const std::string& tool_filter,
                                                                   const std::string& project_path,
                                                                   int limit_per_tool) const {
  std::vector<SessionSummary> out;
  for (const auto& engine : engines_) {
    if (tool_filter.empty() || tool_filter == "all") {
      if (!engine->IncludeInDoctor()) continue;
    } else if (tool_filter != engine->Id()) {
      continue;
    }
    auto items = engine->ListSessionsForProject(project_path, limit_per_tool);
    out.insert(out.end(), std::make_move_iterator(items.begin()),
               std::make_move_iterator(items.end()));
  }
  return out;
}

}  // namespace agent_pocket
