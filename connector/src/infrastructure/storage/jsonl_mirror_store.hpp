#pragma once

#include "tools.hpp"

#include <cstdint>
#include <string>
#include <utility>
#include <vector>

namespace agent_pocket {

struct MirrorMeta {
  bool found = false;
  std::string cli_sid;
  std::string cwd;
  std::string title;
  bool is_handoff = false;
};

// Infrastructure repository for local phone-turn mirror transcripts and soft-delete trash.
class JsonlMirrorStore {
 public:
  static int64_t NowMs();
  static std::string TruncateUtf8Safe(const std::string& s, size_t max_bytes);
  static std::string MirrorDir(const std::string& tool_id);
  static std::string TrashDir(const std::string& tool_id);
  static std::string SanitizeKey(const std::string& sid);

  static MirrorMeta ReadMeta(const std::string& tool_id, const std::string& session_id);
  static void AppendTurn(const std::string& tool_id,
                         const std::string& session_id,
                         const std::string& cli_sid,
                         const std::string& cwd,
                         const std::string& title,
                         bool is_handoff,
                         const std::string& user_text,
                         const std::string& assistant_text);
  static ActionResult SoftDelete(const std::string& tool_id, const std::string& session_id);

  // Persistent pending-delete queue for desktop-RPC engines when the desktop app is offline.
  static void EnqueuePendingDelete(const std::string& tool_id, const std::string& session_id);
  static std::vector<std::string> ListPendingDeletes(const std::string& tool_id);
  static void RemovePendingDelete(const std::string& tool_id, const std::string& session_id);

  // Shared TSV / stream-json parsing helpers for engine adapters.
  static std::vector<ProjectSummary> ParseProjectTsv(const std::string& tool_id,
                                                     const std::string& stdout_text);
  static std::vector<SessionSummary> ParseSessionTsv(const std::string& tool_id,
                                                     const std::string& stdout_text);
  static std::vector<SessionMessage> ParseMessageJsonLines(const std::string& stdout_text,
                                                           int max_messages);
  static std::string ExtractStreamJsonAssistantText(const std::string& line);
  static std::string NormalizeWorkspacePath(const std::string& cwd);
  static bool EnsureWorkspaceDir(const std::string& cwd,
                                 std::string* out_effective_cwd,
                                 std::string* out_error = nullptr);
  static std::string ResolveWorkspaceDir(const std::string& cwd);
  static std::vector<std::pair<std::string, int64_t>> ListMirroredWorkspaces(
      const std::string& tool_id);
};

}  // namespace agent_pocket
