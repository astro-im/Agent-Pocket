#include "relay_client.hpp"

#include "im_sdk/client.h"
#include "im_sdk/contact.h"
#include "im_sdk/message.h"
#include "im_sdk/user.h"
#include "shell_util.hpp"

#include <chrono>
#include <cstdio>
#include <fstream>
#include <future>
#include <iostream>
#include <random>
#include <sstream>

namespace agent_pocket {

namespace {

struct OpOutcome {
  int code = -1;
  std::string message;
};

struct SessionOutcome {
  int code = -1;
  std::string message;
  std::string user_id;
  std::string access_token;
  std::string refresh_token;
};

void OnSyncOpCallback(uint64_t /*req_id*/,
                      int code,
                      const char* message,
                      const uint8_t* payload,
                      uint32_t /*payload_len*/,
                      void* user_data) {
  auto* prom = static_cast<std::promise<OpOutcome>*>(user_data);
  OpOutcome out;
  out.code = code;
  if (message) out.message = message;
  if (message) im_sdk_client_free_callback_buffer(const_cast<char*>(message));
  if (payload) im_sdk_client_free_callback_buffer(const_cast<uint8_t*>(payload));
  if (prom) prom->set_value(std::move(out));
}

void OnSyncSessionCallback(uint64_t /*op_id*/,
                           int code,
                           const char* message,
                           const char* user_id,
                           const char* access_token,
                           const char* refresh_token,
                           int64_t /*expires_at*/,
                           int64_t /*refresh_expires_at*/,
                           void* user_data) {
  auto* prom = static_cast<std::promise<SessionOutcome>*>(user_data);
  SessionOutcome out;
  out.code = code;
  if (message) out.message = message;
  if (user_id) out.user_id = user_id;
  if (access_token) out.access_token = access_token;
  if (refresh_token) out.refresh_token = refresh_token;
  if (message) im_sdk_client_free_callback_buffer(const_cast<char*>(message));
  if (user_id) im_sdk_client_free_callback_buffer(const_cast<char*>(user_id));
  if (access_token) im_sdk_client_free_callback_buffer(const_cast<char*>(access_token));
  if (refresh_token) im_sdk_client_free_callback_buffer(const_cast<char*>(refresh_token));
  if (prom) prom->set_value(std::move(out));
}

void OnSyncSettingsCallback(uint64_t /*req_id*/,
                            int code,
                            const char* message,
                            const im_sdk_user_settings_t* /*settings*/,
                            void* user_data) {
  auto* prom = static_cast<std::promise<OpOutcome>*>(user_data);
  OpOutcome out;
  out.code = code;
  if (message) out.message = message;
  if (message) im_sdk_client_free_callback_buffer(const_cast<char*>(message));
  if (prom) prom->set_value(std::move(out));
}

std::string RandomAlphaNum(size_t len) {
  static constexpr char kChars[] = "abcdefghijklmnopqrstuvwxyz0123456789";
  std::random_device rd;
  std::mt19937 gen(rd());
  std::uniform_int_distribution<size_t> dist(0, sizeof(kChars) - 2);
  std::string out;
  out.reserve(len);
  for (size_t i = 0; i < len; ++i) out.push_back(kChars[dist(gen)]);
  return out;
}

std::string NodeOsTag() {
#ifdef __APPLE__
  return "mac";
#elif defined(_WIN32)
  return "win";
#else
  return "lin";
#endif
}

std::string HostNickname() {
  std::string h = GetHostName();
  return h.empty() ? "PC-AgentPocket" : ("PC-" + h);
}

void OnSdkCustomMessage(const im_sdk_custom_message_event_t* ev, void* user_data) {
  if (!ev || !user_data) return;
  auto* handler = static_cast<RelayClient::CustomMessageHandler*>(user_data);
  IncomingCustomEvent msg;
  if (ev->message_id) msg.message_id = ev->message_id;
  if (ev->conversation_id) msg.conversation_id = ev->conversation_id;
  if (ev->sender_user_id) msg.sender_user_id = ev->sender_user_id;
  if (ev->target_id) msg.target_id = ev->target_id;
  if (ev->custom_data) msg.custom_data = ev->custom_data;
  if (ev->ext) msg.ext = ev->ext;
  msg.server_seq = ev->server_seq;
  msg.is_persistent = (ev->is_persistent != 0);

  if (ev->message_id) im_sdk_client_free_callback_buffer(const_cast<char*>(ev->message_id));
  if (ev->conversation_id) im_sdk_client_free_callback_buffer(const_cast<char*>(ev->conversation_id));
  if (ev->client_nonce) im_sdk_client_free_callback_buffer(const_cast<char*>(ev->client_nonce));
  if (ev->sender_user_id) im_sdk_client_free_callback_buffer(const_cast<char*>(ev->sender_user_id));
  if (ev->target_id) im_sdk_client_free_callback_buffer(const_cast<char*>(ev->target_id));
  if (ev->custom_data) im_sdk_client_free_callback_buffer(const_cast<char*>(ev->custom_data));
  if (ev->ext) im_sdk_client_free_callback_buffer(const_cast<char*>(ev->ext));

  if (*handler) (*handler)(msg);
}

void DispatchFriendRequestRows(const im_sdk_friend_request_t* requests,
                               uint32_t count,
                               RelayClient::FriendRequestHandler* handler) {
  if (!requests) return;
  for (uint32_t i = 0; i < count; ++i) {
    const auto& r = requests[i];
    FriendRequestEvent ev;
    ev.request_id = r.request_id;
    if (r.requester_id) ev.requester_id = r.requester_id;
    if (r.message) ev.message = r.message;
    ev.status = r.status;

    if (r.requester_id) im_sdk_client_free_callback_buffer(const_cast<char*>(r.requester_id));
    if (r.requester_name) im_sdk_client_free_callback_buffer(const_cast<char*>(r.requester_name));
    if (r.requester_avatar) im_sdk_client_free_callback_buffer(const_cast<char*>(r.requester_avatar));
    if (r.message) im_sdk_client_free_callback_buffer(const_cast<char*>(r.message));
    if (r.reason) im_sdk_client_free_callback_buffer(const_cast<char*>(r.reason));

    if (handler && *handler) (*handler)(ev);
  }
}

void OnFriendRequestPush(const im_sdk_friend_request_t* requests,
                         uint32_t count,
                         int32_t /*total_count*/,
                         void* user_data) {
  auto* handler = static_cast<RelayClient::FriendRequestHandler*>(user_data);
  DispatchFriendRequestRows(requests, count, handler);
}

void OnFriendRequestList(uint64_t /*request_id*/,
                         int code,
                         const char* message,
                         const im_sdk_friend_request_t* requests,
                         uint32_t count,
                         int32_t /*total_count*/,
                         void* user_data) {
  if (message) im_sdk_client_free_callback_buffer(const_cast<char*>(message));
  auto* handler = static_cast<RelayClient::FriendRequestHandler*>(user_data);
  DispatchFriendRequestRows(requests, count, code == 0 ? handler : nullptr);
}

void OnOperationCallback(uint64_t req_id,
                         int code,
                         const char* message,
                         const uint8_t* payload,
                         uint32_t /*payload_len*/,
                         void* /*user_data*/) {
  if (code != 0) {
    std::cerr << "[im_net_sdk] send_custom failed req=" << req_id << " code=" << code
              << " msg=" << (message ? message : "") << "\n" << std::flush;
  }
  if (message) im_sdk_client_free_callback_buffer(const_cast<char*>(message));
  if (payload) im_sdk_client_free_callback_buffer(const_cast<uint8_t*>(payload));
}

void OnPullCallback(uint64_t /*req_id*/,
                    int code,
                    const char* message,
                    const im_sdk_chat_message_event_t* messages,
                    uint32_t message_count,
                    const im_sdk_conv_pull_state_t* states,
                    uint32_t state_count,
                    void* user_data) {
  auto* handler = static_cast<RelayClient::CustomMessageHandler*>(user_data);
  if (code == 0 && messages && handler && *handler) {
    for (uint32_t i = 0; i < message_count; ++i) {
      const auto& m = messages[i];
      if (m.content && m.content_len > 0) {
        char* custom_data = nullptr;
        char* ext = nullptr;
        if (im_sdk_message_decode_custom(m.content, m.content_len, &custom_data, &ext) == 0) {
          IncomingCustomEvent ev;
          if (m.message_id) ev.message_id = m.message_id;
          if (m.conversation_id) ev.conversation_id = m.conversation_id;
          if (m.sender_user_id) ev.sender_user_id = m.sender_user_id;
          if (m.target_id) ev.target_id = m.target_id;
          if (custom_data) ev.custom_data = custom_data;
          if (ext) ev.ext = ext;
          ev.server_seq = m.server_seq;
          ev.is_persistent = true;
          (*handler)(ev);
        }
        if (custom_data) im_sdk_client_free_callback_buffer(custom_data);
        if (ext) im_sdk_client_free_callback_buffer(ext);
      }
    }
  }
  if (message) im_sdk_client_free_callback_buffer(const_cast<char*>(message));
  if (messages) {
    for (uint32_t i = 0; i < message_count; ++i) {
      const auto& m = messages[i];
      if (m.message_id) im_sdk_client_free_callback_buffer(const_cast<char*>(m.message_id));
      if (m.conversation_id) im_sdk_client_free_callback_buffer(const_cast<char*>(m.conversation_id));
      if (m.sender_user_id) im_sdk_client_free_callback_buffer(const_cast<char*>(m.sender_user_id));
      if (m.target_id) im_sdk_client_free_callback_buffer(const_cast<char*>(m.target_id));
      if (m.content) im_sdk_client_free_callback_buffer(const_cast<uint8_t*>(m.content));
    }
    im_sdk_client_free_callback_buffer(const_cast<im_sdk_chat_message_event_t*>(messages));
  }
  if (states) {
    for (uint32_t i = 0; i < state_count; ++i) {
      if (states[i].target_id) im_sdk_client_free_callback_buffer(const_cast<char*>(states[i].target_id));
      if (states[i].conversation_id) im_sdk_client_free_callback_buffer(const_cast<char*>(states[i].conversation_id));
    }
    im_sdk_client_free_callback_buffer(const_cast<im_sdk_conv_pull_state_t*>(states));
  }
}

}  // namespace

RelayClient::~RelayClient() {
  Shutdown();
}

std::string RelayClient::SdkVersion() {
  char buf[32] = {0};
  if (im_sdk_client_version(buf, sizeof(buf)) == 0) {
    return std::string(buf);
  }
  return "unknown";
}

PairingCode RelayClient::GeneratePairingCode(const std::string& endpoint_short_id) {
  static constexpr char kAlphabet[] = "ABCDEFGHJKLMNPQRSTUVWXYZ23456789";
  std::random_device rd;
  std::mt19937 gen(rd());
  std::uniform_int_distribution<size_t> char_dist(0, sizeof(kAlphabet) - 2);
  std::uniform_int_distribution<int> id_dist(100000, 999999);

  PairingCode p;
  p.endpoint_short_id =
      endpoint_short_id.empty() ? std::to_string(id_dist(gen)) : endpoint_short_id;
  p.one_time_code.reserve(6);
  for (int i = 0; i < 6; ++i) {
    p.one_time_code.push_back(kAlphabet[char_dist(gen)]);
  }
  auto now = std::chrono::system_clock::now();
  p.expires_at_sec =
      std::chrono::duration_cast<std::chrono::seconds>(now.time_since_epoch()).count() + 600;
  return p;
}

bool RelayClient::Initialize(const RelayConfig& cfg,
                             CustomMessageHandler on_custom,
                             std::string* err,
                             FriendRequestHandler on_friend_req) {
  on_custom_ = std::move(on_custom);
  on_friend_req_ = std::move(on_friend_req);
  im_sdk_client_set_log_level(IM_LOG_LEVEL_WARN);

  if (!cfg.storage_dir.empty()) {
    if (im_sdk_client_set_storage_directory(cfg.storage_dir.c_str(), cfg.environment.c_str()) != 0) {
      if (err) *err = "im_sdk_client_set_storage_directory failed";
      return false;
    }
  }
  im_sdk_client_clear_nav_sources();
  {
    int added = 0;
    size_t start = 0;
    while (start <= cfg.nav_host.size()) {
      size_t comma = cfg.nav_host.find(',', start);
      std::string item = comma == std::string::npos
                             ? cfg.nav_host.substr(start)
                             : cfg.nav_host.substr(start, comma - start);
      while (!item.empty() && (item.front() == ' ' || item.front() == '\t')) item.erase(item.begin());
      while (!item.empty() && (item.back() == ' ' || item.back() == '\t')) item.pop_back();
      if (!item.empty()) {
        int port_or_prio = (cfg.nav_type == "http") ? added : cfg.nav_port;
        if (im_sdk_client_add_nav_source(cfg.nav_type.c_str(), item.c_str(), port_or_prio) != 0) {
          if (err) *err = "im_sdk_client_add_nav_source failed: " + item;
          return false;
        }
        ++added;
      }
      if (comma == std::string::npos) break;
      start = comma + 1;
    }
    if (added == 0) {
      if (err) *err = "im_sdk_client_add_nav_source failed (empty nav_host)";
      return false;
    }
  }
  if (im_sdk_client_init(cfg.app_id.c_str(), cfg.client_secret.c_str()) != 0) {
    if (err) *err = "im_sdk_client_init failed";
    return false;
  }
  client_ = im_sdk_client_create();
  if (!client_) {
    if (err) *err = "im_sdk_client_create returned null";
    return false;
  }
  if (im_sdk_message_listen_custom_messages(client_, &OnSdkCustomMessage, &on_custom_, &custom_listen_) != 0) {
    if (err) *err = "im_sdk_message_listen_custom_messages failed";
    return false;
  }
  if (on_friend_req_) {
    if (im_sdk_contact_listen_contact_friend_requests(
            client_, &OnFriendRequestPush, &on_friend_req_, &friend_req_listen_) != 0) {
      if (err) *err = "im_sdk_contact_listen_contact_friend_requests failed";
      return false;
    }
  }
  im_sdk_client_watch_connection(
      client_,
      reinterpret_cast<im_sdk_connection_watch_callback_t>(&RelayClient::OnConnectionWatch),
      this,
      &conn_watch_listen_);
  return true;
}

void RelayClient::OnConnectionWatch(const void* raw_snapshot, void* user_data) {
  auto* self = static_cast<RelayClient*>(user_data);
  const auto* snap = static_cast<const im_sdk_connection_snapshot_t*>(raw_snapshot);
  if (!self || !snap) return;
  // SdkAvailability: 0=offline, 1=connecting, 2=online, 3=reconnecting, 4=degraded, 5=suspended
  const bool is_online =
      (snap->availability == 2 || snap->availability == 4) && snap->reconnect_active == 0;
  self->conn_online_.store(is_online);
  if (is_online) {
    if (self->conn_had_online_ && self->conn_was_disconnected_) {
      self->conn_was_disconnected_ = false;
      if (self->on_reconnected_) {
        self->on_reconnected_();
      }
    }
    self->conn_had_online_ = true;
  } else if (self->conn_had_online_) {
    self->conn_was_disconnected_ = true;
  }
}

bool RelayClient::ConnectAndAuthenticate(const std::string& state_dir,
                                         std::string* out_endpoint_uid,
                                         std::string* err) {
  if (!client_) {
    if (err) *err = "RelayClient not initialized";
    return false;
  }

  // 1. Connect to Astro IM gateway via nav
  {
    std::promise<OpOutcome> prom;
    auto fut = prom.get_future();
    uint64_t req_id = im_sdk_client_connect(client_, 15000, &OnSyncOpCallback, &prom);
    if (req_id == 0) {
      if (err) *err = "im_sdk_client_connect returned 0";
      return false;
    }
    if (fut.wait_for(std::chrono::seconds(20)) != std::future_status::ready) {
      if (err) *err = "im_sdk_client_connect timed out";
      return false;
    }
    auto res = fut.get();
    if (res.code != 0) {
      if (err) *err = "connect failed (code=" + std::to_string(res.code) + "): " + res.message;
      return false;
    }
  }

  // 2. Load or generate local computer endpoint credentials
  std::string ep_file = state_dir + "/endpoint.json";
  std::string account_id;
  std::string password;
  if (PathExists(ep_file)) {
    std::ifstream in(ep_file);
    std::stringstream buf;
    buf << in.rdbuf();
    std::string j = buf.str();
    account_id = ExtractJsonStringField(j, "account_id");
    password = ExtractJsonStringField(j, "password");
  }
  bool newly_generated = false;
  if (account_id.empty() || password.empty()) {
    account_id = "ap_node_" + NodeOsTag() + "_" + RandomAlphaNum(10);
    password = "Ap!" + RandomAlphaNum(16);
    newly_generated = true;
  }

  auto try_sign_in = [&]() -> SessionOutcome {
    std::promise<SessionOutcome> prom;
    auto fut = prom.get_future();
    uint64_t id = im_sdk_user_sign_in(client_, account_id.c_str(), password.c_str(), 15000,
                                      &OnSyncSessionCallback, &prom);
    if (id == 0) return {-1, "im_sdk_user_sign_in returned 0", "", "", ""};
    if (fut.wait_for(std::chrono::seconds(20)) != std::future_status::ready) {
      return {-2, "im_sdk_user_sign_in timed out", "", "", ""};
    }
    return fut.get();
  };

  SessionOutcome sess;
  if (newly_generated) {
    // Register first, then sign in
    std::promise<OpOutcome> rprom;
    auto rfut = rprom.get_future();
    std::string nick = HostNickname();
    uint64_t rid = im_sdk_user_create_user(client_, account_id.c_str(), password.c_str(),
                                           nick.c_str(), "", "", 15000, &OnSyncOpCallback, &rprom);
    if (rid == 0) {
      if (err) *err = "im_sdk_user_create_user returned 0";
      return false;
    }
    if (rfut.wait_for(std::chrono::seconds(20)) != std::future_status::ready) {
      if (err) *err = "im_sdk_user_create_user timed out";
      return false;
    }
    auto rres = rfut.get();
    if (rres.code != 0) {
      if (err) *err = "create_user failed (code=" + std::to_string(rres.code) + "): " + rres.message;
      return false;
    }
    sess = try_sign_in();
  } else {
    sess = try_sign_in();
    if (sess.code != 0) {
      // Account might have been wiped on server; try creating it once
      std::promise<OpOutcome> rprom;
      auto rfut = rprom.get_future();
      std::string nick = HostNickname();
      im_sdk_user_create_user(client_, account_id.c_str(), password.c_str(),
                              nick.c_str(), "", "", 15000, &OnSyncOpCallback, &rprom);
      if (rfut.wait_for(std::chrono::seconds(20)) == std::future_status::ready &&
          rfut.get().code == 0) {
        sess = try_sign_in();
      }
    }
  }

  if (sess.code != 0 || sess.user_id.empty()) {
    if (err) *err = "sign_in failed (code=" + std::to_string(sess.code) + "): " + sess.message;
    return false;
  }

  // Persist credentials & resolved endpoint user_id (0600)
  {
    std::ofstream out(ep_file);
    out << "{\n"
        << "  \"account_id\": \"" << JsonEscape(account_id) << "\",\n"
        << "  \"password\": \"" << JsonEscape(password) << "\",\n"
        << "  \"user_id\": \"" << JsonEscape(sess.user_id) << "\"\n"
        << "}\n";
    RestrictPermissions(ep_file, false);
  }

  // 3. Enforce friend_need_verify=1 + who_can_message=FRIENDS so pairing happens via
  // verified friend requests carrying the 6-char pairing code.
  {
    std::promise<OpOutcome> sprom;
    auto sfut = sprom.get_future();
    im_sdk_user_settings_patch_t patch{};
    patch.struct_size = sizeof(patch);
    patch.has_allow_add_by_id = 1;
    patch.allow_add_by_id = 1;
    patch.has_friend_need_verify = 1;
    patch.friend_need_verify = 1;
    patch.has_who_can_message = 1;
    patch.who_can_message = IM_WHO_CAN_MESSAGE_FRIENDS;
    uint64_t sid = im_sdk_user_update_settings(client_, &patch, 10000, &OnSyncSettingsCallback, &sprom);
    if (sid != 0 && sfut.wait_for(std::chrono::seconds(12)) == std::future_status::ready) {
      auto sres = sfut.get();
      if (sres.code != 0) {
        std::cerr << "  ⚠ 好友验证隐私设置返回 code=" << sres.code
                  << " (" << sres.message << ")\n";
      }
    }
  }

  conn_online_.store(true);
  if (out_endpoint_uid) *out_endpoint_uid = sess.user_id;
  return true;
}

bool RelayClient::ConnectAndSignInExisting(const std::string& state_dir,
                                           int64_t timeout_ms,
                                           std::string* out_endpoint_uid,
                                           std::string* err) {
  if (!client_) {
    if (err) *err = "RelayClient not initialized";
    return false;
  }
  if (timeout_ms <= 0) timeout_ms = 5000;
  std::string ep_file = state_dir + "/endpoint.json";
  if (!PathExists(ep_file)) {
    if (err) *err = "endpoint.json not found";
    return false;
  }
  std::ifstream in(ep_file);
  std::stringstream buf;
  buf << in.rdbuf();
  std::string j = buf.str();
  std::string account_id = ExtractJsonStringField(j, "account_id");
  std::string password = ExtractJsonStringField(j, "password");
  if (account_id.empty() || password.empty()) {
    if (err) *err = "endpoint.json missing credentials";
    return false;
  }

  {
    std::promise<OpOutcome> prom;
    auto fut = prom.get_future();
    uint64_t req_id = im_sdk_client_connect(client_, timeout_ms, &OnSyncOpCallback, &prom);
    if (req_id == 0) {
      if (err) *err = "im_sdk_client_connect returned 0";
      return false;
    }
    if (fut.wait_for(std::chrono::milliseconds(timeout_ms + 2000)) != std::future_status::ready) {
      if (err) *err = "im_sdk_client_connect timed out";
      return false;
    }
    auto res = fut.get();
    if (res.code != 0) {
      if (err) *err = "connect failed (code=" + std::to_string(res.code) + "): " + res.message;
      return false;
    }
  }

  {
    std::promise<SessionOutcome> prom;
    auto fut = prom.get_future();
    uint64_t id = im_sdk_user_sign_in(client_, account_id.c_str(), password.c_str(), timeout_ms,
                                      &OnSyncSessionCallback, &prom);
    if (id == 0) {
      if (err) *err = "im_sdk_user_sign_in returned 0";
      return false;
    }
    if (fut.wait_for(std::chrono::milliseconds(timeout_ms + 2000)) != std::future_status::ready) {
      if (err) *err = "im_sdk_user_sign_in timed out";
      return false;
    }
    auto sess = fut.get();
    if (sess.code != 0 || sess.user_id.empty()) {
      if (err) *err = "sign_in failed (code=" + std::to_string(sess.code) + "): " + sess.message;
      return false;
    }
    if (out_endpoint_uid) *out_endpoint_uid = sess.user_id;
  }
  return true;
}

bool RelayClient::DeactivateAccount(const std::string& reason,
                                    int64_t timeout_ms,
                                    std::string* err) {
  if (!client_) {
    if (err) *err = "RelayClient not initialized";
    return false;
  }
  if (timeout_ms <= 0) timeout_ms = 5000;
  std::promise<OpOutcome> prom;
  auto fut = prom.get_future();
  const char* reason_cstr = reason.empty() ? nullptr : reason.c_str();
  uint64_t id = im_sdk_user_deactivate_account(client_, reason_cstr, timeout_ms,
                                               &OnSyncOpCallback, &prom);
  if (id == 0) {
    if (err) *err = "im_sdk_user_deactivate_account returned 0";
    return false;
  }
  if (fut.wait_for(std::chrono::milliseconds(timeout_ms + 2000)) != std::future_status::ready) {
    if (err) *err = "im_sdk_user_deactivate_account timed out";
    return false;
  }
  auto res = fut.get();
  if (res.code != 0) {
    if (err) *err = "deactivate_account failed (code=" + std::to_string(res.code) + "): " + res.message;
    return false;
  }
  return true;
}

bool RelayClient::SendCustom(const std::string& to_uid,
                             const std::string& envelope_json,
                             bool need_persist,
                             bool need_push,
                             std::string* err) {
  if (!client_) {
    if (err) *err = "RelayClient not initialized";
    return false;
  }
  // Note: in Astro IM, need_push="false" suppresses online MQTT push to the recipient too.
  // Always keep need_push="true" for live bidirectional relay delivery.
  im_sdk_header_entry_t headers[2] = {
      {"need_persist", need_persist ? "true" : "false"},
      {"need_push", "true"},
  };
  if (envelope_json.size() > 40000) {
    std::cerr << "[im_net_sdk] send_custom large payload bytes=" << envelope_json.size()
              << " to=" << to_uid << "\n" << std::flush;
  }
  uint64_t req_id = im_sdk_message_send_custom(
      client_, to_uid.c_str(), 1 /* SINGLE */, "", envelope_json.c_str(), "",
      headers, 2, 10000, &OnOperationCallback, nullptr);
  if (req_id == 0) {
    if (err) *err = "im_sdk_message_send_custom returned 0";
    return false;
  }
  return true;
}

bool RelayClient::PullAfterSeq(const std::string& peer_uid, int64_t last_conv_seq, int32_t limit) {
  if (!client_) return false;
  im_sdk_conv_pull_spec_t spec{};
  spec.conv_type = 1;
  spec.target_id = peer_uid.c_str();
  spec.conversation_id = "";
  spec.last_conv_seq = last_conv_seq;
  uint64_t req_id = im_sdk_message_pull_messages(
      client_, &spec, 1, limit, 10000, &OnPullCallback, &on_custom_);
  return req_id != 0;
}

void RelayClient::PullPendingFriendRequests() {
  if (!client_ || !on_friend_req_) return;
  im_sdk_contact_list_friend_requests(
      client_, 0 /* PENDING */, 1, 20, 10000, &OnFriendRequestList, &on_friend_req_);
}

bool RelayClient::SendFriendRequest(const std::string& target_uid,
                                    const std::string& message,
                                    std::string* err) {
  if (!client_ || target_uid.empty()) {
    if (err) *err = "RelayClient not initialized or empty target_uid";
    return false;
  }
  std::promise<OpOutcome> prom;
  auto fut = prom.get_future();
  uint64_t id = im_sdk_contact_add_contact(
      client_, target_uid.c_str(), 0 /* kAddByUserId */, target_uid.c_str(),
      message.c_str(), 10000, &OnSyncOpCallback, &prom);
  if (id == 0) {
    if (err) *err = "im_sdk_contact_add_contact returned 0";
    return false;
  }
  if (fut.wait_for(std::chrono::seconds(12)) != std::future_status::ready) {
    if (err) *err = "im_sdk_contact_add_contact timed out";
    return false;
  }
  auto res = fut.get();
  if (res.code != 0) {
    if (err) *err = "add_contact failed (code=" + std::to_string(res.code) + "): " + res.message;
    return false;
  }
  return true;
}

bool RelayClient::AcceptFriendRequest(int64_t request_id, std::string* err) {
  if (!client_ || request_id <= 0) return false;
  std::promise<OpOutcome> prom;
  auto fut = prom.get_future();
  uint64_t id = im_sdk_contact_accept_friend_request(
      client_, request_id, 10000, &OnSyncOpCallback, &prom);
  if (id == 0) {
    if (err) *err = "im_sdk_contact_accept_friend_request returned 0";
    return false;
  }
  if (fut.wait_for(std::chrono::seconds(12)) != std::future_status::ready) {
    if (err) *err = "im_sdk_contact_accept_friend_request timed out";
    return false;
  }
  auto res = fut.get();
  if (res.code != 0) {
    if (err) *err = "accept_friend_request failed (code=" + std::to_string(res.code) + "): " + res.message;
    return false;
  }
  return true;
}

bool RelayClient::RejectFriendRequest(int64_t request_id,
                                      const std::string& reason,
                                      std::string* err) {
  if (!client_ || request_id <= 0) return false;
  std::promise<OpOutcome> prom;
  auto fut = prom.get_future();
  uint64_t id = im_sdk_contact_reject_friend_request(
      client_, request_id, reason.c_str(), 10000, &OnSyncOpCallback, &prom);
  if (id == 0) {
    if (err) *err = "im_sdk_contact_reject_friend_request returned 0";
    return false;
  }
  if (fut.wait_for(std::chrono::seconds(12)) != std::future_status::ready) {
    if (err) *err = "im_sdk_contact_reject_friend_request timed out";
    return false;
  }
  auto res = fut.get();
  if (res.code != 0) {
    if (err) *err = "reject_friend_request failed (code=" + std::to_string(res.code) + "): " + res.message;
    return false;
  }
  return true;
}

void RelayClient::RemoveContact(const std::string& target_uid, bool wait_sync) {
  if (!client_ || target_uid.empty()) return;
  // Server ContactWorkerActor#handleRemoveContact parses ContactProtos.Contact
  // from message.content() (field 1 = string contact_user_id).
  std::vector<uint8_t> body;
  body.reserve(2 + target_uid.size());
  body.push_back(0x0a);  // (1 << 3) | 2 (length-delimited)
  size_t len = target_uid.size();
  while (len >= 0x80) {
    body.push_back(static_cast<uint8_t>((len & 0x7f) | 0x80));
    len >>= 7;
  }
  body.push_back(static_cast<uint8_t>(len & 0x7f));
  body.insert(body.end(), target_uid.begin(), target_uid.end());

  if (!wait_sync) {
    im_sdk_client_request_to(
        client_, "CONTACT", "remove", target_uid.c_str(),
        body.data(), body.size(), 10000, &OnOperationCallback, nullptr);
    return;
  }
  std::promise<OpOutcome> prom;
  auto fut = prom.get_future();
  uint64_t id = im_sdk_client_request_to(
      client_, "CONTACT", "remove", target_uid.c_str(),
      body.data(), body.size(), 4000, &OnSyncOpCallback, &prom);
  if (id != 0) {
    fut.wait_for(std::chrono::seconds(6));
  }
}

void RelayClient::Shutdown() {
  conn_online_.store(false);
  if (conn_watch_listen_) {
    im_sdk_client_unlisten(client_, conn_watch_listen_);
    conn_watch_listen_ = nullptr;
  }
  if (friend_req_listen_) {
    im_sdk_client_unlisten(client_, friend_req_listen_);
    friend_req_listen_ = nullptr;
  }
  if (custom_listen_) {
    im_sdk_client_unlisten(client_, custom_listen_);
    custom_listen_ = nullptr;
  }
  if (client_) {
    im_sdk_client_shutdown(client_);
    im_sdk_client_destroy(client_);
    client_ = nullptr;
  }
}

}  // namespace agent_pocket
