#pragma once

#include "relay_client.hpp"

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

class ConnectorDispatcher {
 public:
  using SendFn = std::function<bool(const OutgoingEnvelope&)>;
  using ShutdownFn = std::function<void(bool uninstall)>;
  using RestartFn = std::function<void()>;

  ConnectorDispatcher(std::string state_dir,
                      PairingCode initial_pairing,
                      SendFn send_fn,
                      ShutdownFn on_revoke_shutdown = nullptr,
                      RestartFn on_restart_requested = nullptr);

  // Handles one incoming CUSTOM JSON event from im_net_sdk (live or pulled).
  // Returns true if accepted & routed, false if dropped (unauthorized / duplicate / invalid).
  bool HandleIncoming(const IncomingCustomEvent& ev);

  // Polls desktop tool sessions and pushes session.notify / question.request when desktop-initiated
  // tasks finish or pause on ask_question. Safe to call periodically from a background thread.
  void PollDesktopActivity();

  bool IsPaired() const { return !owner_user_id_.empty(); }
  bool IsRevoked() const { return revoked_; }
  const std::string& OwnerUserId() const { return owner_user_id_; }
  const PairingCode& ActivePairingCode() const { return pairing_; }

 private:
  void MarkPhoneActivity(const std::string& tool, const std::string& sid);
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

  std::string state_dir_;
  std::string owner_file_;
  std::string owner_user_id_;
  std::string owner_pub_key_;
  PairingCode pairing_;
  bool revoked_ = false;
  std::unordered_set<std::string> seen_cmd_ids_;
  SendFn send_fn_;
  ShutdownFn on_revoke_shutdown_;
  RestartFn on_restart_requested_;

  // Desktop activity watcher state
  std::mutex watch_mu_;
  bool watcher_initialized_ = false;
  std::unordered_map<std::string, std::string> watch_updated_;
  std::unordered_map<std::string, std::string> watch_status_;
  std::unordered_map<std::string, std::string> watch_last_reply_;
  std::unordered_map<std::string, std::string> watch_last_question_;
  std::unordered_map<std::string, std::string> watch_last_approval_;
  std::unordered_set<std::string> watch_pending_new_;
  std::unordered_map<std::string, int64_t> phone_recent_sec_;
  std::string watch_tools_sig_;
  int watch_poll_count_ = 0;
  std::unordered_map<std::string, uint64_t> login_watch_gen_;
};

}  // namespace agent_pocket
