#pragma once

#include "tools.hpp"

#include <mutex>
#include <string>
#include <unordered_map>
#include <vector>

namespace agent_pocket {

// Infrastructure port for Grok Build desktop daemon interactive approvals,
// live running-state queries, and structured `.jsonl` transcript parsing.
class IGrokInteractionAdapter {
 public:
  virtual ~IGrokInteractionAdapter() = default;

  virtual PendingInteraction DetectPendingApproval(const std::string& socket_path,
                                                   const std::string& session_id) = 0;

  virtual ActionResult SubmitApprovalDecision(const std::string& socket_path,
                                              const std::string& session_id,
                                              const std::string& approval_id,
                                              const std::string& decision,
                                              const std::string& reason) = 0;

  virtual bool IsSessionRunning(const std::string& socket_path,
                                const std::string& session_id) = 0;

  virtual std::vector<SessionMessage> ReadTranscriptMessages(const std::string& path,
                                                             int max_messages) = 0;
};

// Concrete adapter speaking ConnectRPC over Grok Build's local Unix socket (`daemon.sock`).
class GrokDaemonInteractionAdapter final : public IGrokInteractionAdapter {
 public:
  PendingInteraction DetectPendingApproval(const std::string& socket_path,
                                           const std::string& session_id) override;

  ActionResult SubmitApprovalDecision(const std::string& socket_path,
                                      const std::string& session_id,
                                      const std::string& approval_id,
                                      const std::string& decision,
                                      const std::string& reason) override;

  bool IsSessionRunning(const std::string& socket_path,
                        const std::string& session_id) override;

  std::vector<SessionMessage> ReadTranscriptMessages(const std::string& path,
                                                     int max_messages) override;

 private:
  struct CachedInteractionMeta {
    std::string kind;  // "exec" or "workspace_hook"
    std::string allowlist_json;
  };

  void RememberMeta(const std::string& sid,
                    const std::string& iid,
                    const std::string& kind,
                    const std::string& allowlist_json);
  CachedInteractionMeta LookupMeta(const std::string& sid, const std::string& iid);
  void ForgetMeta(const std::string& sid, const std::string& iid);

  std::mutex cache_mu_;
  std::unordered_map<std::string, CachedInteractionMeta> interaction_cache_;
};

// Returns the process-wide default Grok Build interaction adapter.
IGrokInteractionAdapter& DefaultGrokInteractionAdapter();

// Finds all native `.jsonl` transcripts for `session_id` across Grok Build and
// Cursor project directories (ignoring subagent transcripts), ordered oldest-first.
std::vector<std::string> FindAllGrokTranscriptPaths(const std::string& session_id);

// Finds the most recently modified native `.jsonl` transcript for `session_id`
// across Grok Build and Cursor project directories, ignoring subagent transcripts.
std::string FindLatestGrokTranscriptPath(const std::string& session_id);

}  // namespace agent_pocket
