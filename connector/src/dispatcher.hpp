#pragma once

#include "relay_client.hpp"

#include <functional>
#include <string>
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
  using ShutdownFn = std::function<void()>;

  ConnectorDispatcher(std::string state_dir,
                      PairingCode initial_pairing,
                      SendFn send_fn,
                      ShutdownFn on_revoke_shutdown = nullptr);

  // Handles one incoming CUSTOM JSON event from im_net_sdk (live or pulled).
  // Returns true if accepted & routed, false if dropped (unauthorized / duplicate / invalid).
  bool HandleIncoming(const IncomingCustomEvent& ev);

  bool IsPaired() const { return !owner_user_id_.empty(); }
  bool IsRevoked() const { return revoked_; }
  const std::string& OwnerUserId() const { return owner_user_id_; }
  const PairingCode& ActivePairingCode() const { return pairing_; }

 private:
  void LoadOwnerState();
  void SaveOwnerState() const;
  void ClearOwnerState();
  void SendReply(const std::string& to_uid,
                 const std::string& kind,
                 const std::string& payload_json,
                 bool need_persist,
                 bool need_push);

  std::string state_dir_;
  std::string owner_file_;
  std::string owner_user_id_;
  std::string owner_pub_key_;
  PairingCode pairing_;
  bool revoked_ = false;
  std::unordered_set<std::string> seen_cmd_ids_;
  SendFn send_fn_;
  ShutdownFn on_revoke_shutdown_;
};

}  // namespace agent_pocket
