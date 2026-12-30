#pragma once

#include "application/attachment_resolver.hpp"
#include "relay_client.hpp"
#include "tools.hpp"

#include <atomic>
#include <cstddef>
#include <cstdint>
#include <functional>
#include <mutex>
#include <string>
#include <unordered_map>
#include <unordered_set>

namespace agent_pocket {

struct OutgoingEnvelope {
  std::string to_uid;
  std::string json;
  bool need_persist = true;
  bool need_push = false;
};

struct FriendActions {
  std::function<bool(int64_t request_id)> accept;
  std::function<bool(int64_t request_id, const std::string& reason)> reject;
  std::function<void(const std::string& target_uid)> remove;
};

class ConnectorDispatcher {
 public:
  using SendFn = std::function<bool(const OutgoingEnvelope&)>;
  using ShutdownFn = std::function<void(bool uninstall)>;
  using RestartFn = std::function<void()>;

  ConnectorDispatcher(std::string state_dir,
                      PairingCode initial_pairing,
                      SendFn send_fn,
                      ShutdownFn on_revoke_shutdown = nullptr,
                      RestartFn on_restart_requested = nullptr,
                      FriendActions friend_actions = {},
                      MediaDownloadFn media_download_fn = nullptr);

  // Handles one incoming friend request carrying the 6-char pairing code.
  // Accepts & locks owner on match (then pushes pair.ack), or rejects with error code reason.
  bool HandleFriendRequest(const FriendRequestEvent& req);

  // Handles one incoming CUSTOM JSON event from im_net_sdk (live or pulled).
  // Returns true if accepted & routed, false if dropped (unauthorized / duplicate / invalid).
  bool HandleIncoming(const IncomingCustomEvent& ev);

  // Polls desktop tool sessions and pushes session.notify / question.request when desktop-initiated
  // tasks finish or pause on ask_question. Safe to call periodically from a background thread.
  void PollDesktopActivity();
  void OnRelayReconnected();

  bool IsPaired() const {
    std::lock_guard<std::mutex> lk(pair_mu_);
    return !owner_user_id_.empty();
  }
  bool IsRevoked() const { return revoked_.load(); }
  std::string OwnerUserId() const {
    std::lock_guard<std::mutex> lk(pair_mu_);
    return owner_user_id_;
  }
  PairingCode ActivePairingCode() const {
    std::lock_guard<std::mutex> lk(pair_mu_);
    return pairing_;
  }

 private:
  enum class PairVerifyStatus {
    kAccepted,
    kSameOwner,
    kAlreadyOtherOwner,
    kInvalid,
    kRotated,
  };

  PairVerifyStatus VerifyPairingCode(const std::string& requester_id,
                                     const std::string& raw_code,
                                     PairingCode* out_rotated_pair);
  bool HandlePairVerify(const IncomingCustomEvent& ev);
  void MarkPhoneActivity(const std::string& tool, const std::string& sid);
  void SyncWatchAssistantWatermark(const std::string& tool,
                                   const std::string& sid,
                                   size_t assistant_count,
                                   const std::string& last_text,
                                   const std::string& client_sid = "",
                                   bool release_phone_window = true);
  bool RememberPendingApprovalLocked(const std::string& tool,
                                     const std::string& sid,
                                     const std::string& client_sid,
                                     const std::string& data_json);
  bool RememberPendingApproval(const std::string& tool,
                               const std::string& sid,
                               const std::string& client_sid,
                               const std::string& data_json);
  bool ConsumeClearedApprovalLocked(const std::string& tool,
                                    const std::string& sid,
                                    std::string* out_client_sid,
                                    std::string* out_data_json);
  bool ConsumeClearedApproval(const std::string& tool,
                              const std::string& sid,
                              std::string* out_client_sid,
                              std::string* out_data_json);
  bool RememberPendingQuestionLocked(const std::string& tool,
                                     const std::string& sid,
                                     const std::string& client_sid,
                                     const std::string& data_json);
  bool RememberPendingQuestion(const std::string& tool,
                               const std::string& sid,
                               const std::string& client_sid,
                               const std::string& data_json);
  bool ConsumeClearedQuestionLocked(const std::string& tool,
                                    const std::string& sid,
                                    std::string* out_client_sid,
                                    std::string* out_data_json);
  bool ConsumeClearedQuestion(const std::string& tool,
                              const std::string& sid,
                              std::string* out_client_sid,
                              std::string* out_data_json);
  void LoadOwnerState();
  void SaveOwnerState() const;
  void ClearOwnerState();
  void SendReply(const std::string& to_uid,
                 const std::string& kind,
                 const std::string& payload_json,
                 bool need_persist,
                 bool need_push);
  bool HandleTurnCommand(const std::string& kind, const IncomingCustomEvent& ev);
  bool HandleSessionCommand(const std::string& kind, const IncomingCustomEvent& ev);
  bool HandleLifecycleCommand(const std::string& kind, const IncomingCustomEvent& ev);
  void RefreshNodeSnapshotCache(bool include_tools = true,
                                bool include_projects_sessions = true,
                                const std::vector<ToolCheckResult>* precomputed_tools = nullptr);
  void PushNodeToolsUpdate(const std::string& to_uid,
                           const std::vector<ToolCheckResult>& cur_tools,
                           bool need_persist);
  void PushNodeProjectsSessionsIfChanged(const std::string& to_uid, bool need_persist);
  void PushAllNodeTopics(const std::string& to_uid, bool need_persist);
  void HandleNodeSync(const std::string& cur_owner, const IncomingCustomEvent& ev);

  std::string state_dir_;
  std::string owner_file_;
  const std::string self_endpoint_uid_;
  mutable std::mutex pair_mu_;
  std::string owner_user_id_;
  std::string owner_pub_key_;
  PairingCode pairing_;
  std::atomic<bool> revoked_{false};
  std::unordered_set<std::string> seen_cmd_ids_;
  std::unordered_set<int64_t> seen_friend_req_ids_;
  SendFn send_fn_;
  ShutdownFn on_revoke_shutdown_;
  RestartFn on_restart_requested_;
  FriendActions friend_actions_;
  MediaDownloadFn media_download_fn_;

  // Cached 4-topic node snapshot (meta / tools / projects / sessions) with content digests
  struct NodeSnapshotCache {
    bool initialized = false;
    int64_t updated_ms = 0;
    std::string meta_body;
    std::string meta_sig;
    std::string tools_json;
    std::string tools_sig;
    std::string projects_json;
    std::string projects_sig;
    std::string sessions_json;
    std::string sessions_sig;
  };
  std::mutex sync_mu_;
  NodeSnapshotCache node_cache_;
  std::mutex watch_mu_;
  bool watcher_initialized_ = false;
  std::unordered_map<std::string, std::string> watch_updated_;
  std::unordered_map<std::string, std::string> watch_status_;
  std::unordered_map<std::string, std::string> watch_last_reply_;
  std::unordered_map<std::string, size_t> watch_assistant_count_;
  std::unordered_map<std::string, std::string> watch_last_question_;
  std::unordered_map<std::string, std::string> watch_last_approval_;
  std::unordered_map<std::string, std::string> watch_candidate_approval_;
  std::unordered_map<std::string, std::string> watch_client_sid_;
  std::unordered_set<std::string> watch_pending_new_;
  std::unordered_set<std::string> watch_needs_recheck_;
  std::unordered_map<std::string, int64_t> phone_recent_sec_;
  std::string watch_tools_sig_;
  int watch_poll_count_ = 0;
  std::mutex read_dedup_mu_;
  std::unordered_map<std::string, int64_t> last_session_read_ms_;
  std::unordered_map<std::string, uint64_t> login_watch_gen_;
};

}  // namespace agent_pocket
