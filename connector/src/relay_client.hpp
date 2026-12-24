#pragma once

#include <cstdint>
#include <functional>
#include <string>

struct im_sdk_client;
struct im_sdk_listen;

namespace agent_pocket {

struct RelayConfig {
  std::string storage_dir;
  std::string environment = "prod";
  std::string app_id;
  std::string client_secret;
  std::string nav_host;
  int nav_port = 0;
  std::string nav_type = "http";  // "http" or "tcp"
};

struct PairingCode {
  std::string endpoint_short_id;
  std::string one_time_code;
  int failed_attempts = 0;
  int64_t expires_at_sec = 0;

  std::string Formatted() const { return endpoint_short_id + "-" + one_time_code; }
};

struct IncomingCustomEvent {
  std::string message_id;
  std::string sender_user_id;
  std::string target_id;
  std::string custom_data;
  std::string ext;
  int64_t server_seq = 0;
  bool is_persistent = true;
};

class RelayClient {
 public:
  using CustomMessageHandler = std::function<void(const IncomingCustomEvent&)>;

  RelayClient() = default;
  ~RelayClient();

  RelayClient(const RelayClient&) = delete;
  RelayClient& operator=(const RelayClient&) = delete;

  // Queries compiled im_net_sdk semver string (no init required).
  static std::string SdkVersion();

  // Generates a local pairing code ({endpoint-id}-{6-char-code}, 10 min TTL).
  static PairingCode GeneratePairingCode(const std::string& endpoint_short_id = "");

  // Initializes im_net_sdk client, storage dir, nav source, and custom listener.
  bool Initialize(const RelayConfig& cfg, CustomMessageHandler on_custom, std::string* err);

  // Connects to Astro IM, auto-registers or signs in the computer endpoint account,
  // and opens who_can_message=EVERYONE so phones can pair by uid without friend requests.
  bool ConnectAndAuthenticate(const std::string& state_dir,
                              std::string* out_endpoint_uid,
                              std::string* err);

  // Sends a CUSTOM=9 JSON envelope with explicit need_persist & need_push headers.
  bool SendCustom(const std::string& to_uid,
                  const std::string& envelope_json,
                  bool need_persist,
                  bool need_push,
                  std::string* err);

  // Cursor-based forward pull via im_sdk_message_pull_messages (no 200-seq truncation).
  bool PullAfterSeq(const std::string& peer_uid, int64_t last_conv_seq, int32_t limit = 200);

  // Best-effort auto-add paired owner as IM contact so real-time SDK presence works.
  void EnsureFriend(const std::string& target_uid);

  void Shutdown();

 private:
  im_sdk_client* client_ = nullptr;
  im_sdk_listen* custom_listen_ = nullptr;
  CustomMessageHandler on_custom_;
};

}  // namespace agent_pocket
