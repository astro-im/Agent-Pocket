#pragma once

#include <atomic>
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
  std::string conversation_id;
};

struct FriendRequestEvent {
  int64_t request_id = 0;
  std::string requester_id;
  std::string message;
  int32_t status = 0;  // 0 PENDING, 1 ACCEPTED, 2 REJECTED, 3 EXPIRED, 4 CANCELLED
};

class RelayClient {
 public:
  using CustomMessageHandler = std::function<void(const IncomingCustomEvent&)>;
  using FriendRequestHandler = std::function<void(const FriendRequestEvent&)>;
  using ReconnectHandler = std::function<void()>;

  RelayClient() = default;
  ~RelayClient();

  RelayClient(const RelayClient&) = delete;
  RelayClient& operator=(const RelayClient&) = delete;

  // Queries compiled im_net_sdk semver string (no init required).
  static std::string SdkVersion();

  // Generates a local pairing code ({endpoint-id}-{6-char-code}, 10 min TTL).
  static PairingCode GeneratePairingCode(const std::string& endpoint_short_id = "");

  // Initializes im_net_sdk client, storage dir, nav source, custom & friend-request listeners.
  bool Initialize(const RelayConfig& cfg,
                  CustomMessageHandler on_custom,
                  std::string* err,
                  FriendRequestHandler on_friend_req = nullptr);

  // Connects to Astro IM, auto-registers or signs in the computer endpoint account,
  // and enforces friend_need_verify=1 + who_can_message=FRIENDS.
  bool ConnectAndAuthenticate(const std::string& state_dir,
                              std::string* out_endpoint_uid,
                              std::string* err);

  // Connects to Astro IM and signs in using existing endpoint.json credentials only
  // (never registers a new account). Intended for cleanup/uninstall flows.
  bool ConnectAndSignInExisting(const std::string& state_dir,
                                int64_t timeout_ms,
                                std::string* out_endpoint_uid,
                                std::string* err);

  // Deactivates (unregisters) the currently logged-in machine account via
  // im_sdk_user_deactivate_account.
  bool DeactivateAccount(const std::string& reason,
                         int64_t timeout_ms,
                         std::string* err = nullptr);

  // Sends a CUSTOM=9 JSON envelope with explicit need_persist & need_push headers.
  bool SendCustom(const std::string& to_uid,
                  const std::string& envelope_json,
                  bool need_persist,
                  bool need_push,
                  std::string* err);

  // Cursor-based forward pull via im_sdk_message_pull_messages (no 200-seq truncation).
  bool PullAfterSeq(const std::string& peer_uid, int64_t last_conv_seq, int32_t limit = 200);

  // Downloads a chat media attachment to destination_path.
  // Supports both ordinary chat attachments (via im_sdk_file_download_chat_attachment
  // when client_msg_id carries a chat_att_v1 reference) and legacy private E2EE media.
  bool DownloadPrivateMedia(const std::string& peer,
                            const std::string& conversation_id,
                            const std::string& sender_id,
                            const std::string& client_msg_id,
                            bool thumbnail,
                            const std::string& destination_path,
                            int64_t timeout_ms,
                            std::string* err);

  // Downloads an ordinary chat attachment via im_sdk_file_download_chat_attachment
  // (refreshes signed GET URL from CHAT/history on HTTP 403) and writes it to destination_path.
  bool DownloadChatAttachment(const std::string& conversation_id,
                              const std::string& server_msg_id,
                              int64_t conversation_seq,
                              const std::string& role,
                              const std::string& file_url,
                              const std::string& destination_path,
                              int64_t timeout_ms,
                              std::string* err);

  // Friend-request pairing & contact lifecycle primitives.
  void PullPendingFriendRequests();
  bool SendFriendRequest(const std::string& target_uid,
                         const std::string& message,
                         std::string* err = nullptr);
  bool AcceptFriendRequest(int64_t request_id, std::string* err = nullptr);
  bool RejectFriendRequest(int64_t request_id,
                           const std::string& reason,
                           std::string* err = nullptr);
  void RemoveContact(const std::string& target_uid, bool wait_sync = false);

  void SetReconnectHandler(ReconnectHandler on_reconnected) {
    on_reconnected_ = std::move(on_reconnected);
  }

  bool IsConnected() const { return conn_online_.load(); }

  void Shutdown();

 private:
  static void OnConnectionWatch(const void* snapshot, void* user_data);

  im_sdk_client* client_ = nullptr;
  im_sdk_listen* custom_listen_ = nullptr;
  im_sdk_listen* friend_req_listen_ = nullptr;
  im_sdk_listen* conn_watch_listen_ = nullptr;
  std::atomic<bool> conn_online_{false};
  bool conn_had_online_ = false;
  bool conn_was_disconnected_ = false;
  CustomMessageHandler on_custom_;
  FriendRequestHandler on_friend_req_;
  ReconnectHandler on_reconnected_;
};

}  // namespace agent_pocket
