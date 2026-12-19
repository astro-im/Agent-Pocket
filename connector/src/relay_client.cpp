#include "relay_client.hpp"

#include "im_sdk/client.h"
#include "im_sdk/message.h"

#include <chrono>
#include <cstdio>
#include <iostream>
#include <random>

namespace agent_pocket {

namespace {

void OnSdkCustomMessage(const im_sdk_custom_message_event_t* ev, void* user_data) {
  if (!ev || !user_data) return;
  auto* handler = static_cast<RelayClient::CustomMessageHandler*>(user_data);
  IncomingCustomEvent msg;
  if (ev->message_id) msg.message_id = ev->message_id;
  if (ev->sender_user_id) msg.sender_user_id = ev->sender_user_id;
  if (ev->target_id) msg.target_id = ev->target_id;
  if (ev->custom_data) msg.custom_data = ev->custom_data;
  if (ev->ext) msg.ext = ev->ext;
  msg.server_seq = ev->server_seq;
  msg.is_persistent = (ev->is_persistent != 0);

  // Free SDK heap copies per im_sdk/message.h contract.
  if (ev->message_id) im_sdk_client_free_callback_buffer(const_cast<char*>(ev->message_id));
  if (ev->conversation_id) im_sdk_client_free_callback_buffer(const_cast<char*>(ev->conversation_id));
  if (ev->client_nonce) im_sdk_client_free_callback_buffer(const_cast<char*>(ev->client_nonce));
  if (ev->sender_user_id) im_sdk_client_free_callback_buffer(const_cast<char*>(ev->sender_user_id));
  if (ev->target_id) im_sdk_client_free_callback_buffer(const_cast<char*>(ev->target_id));
  if (ev->custom_data) im_sdk_client_free_callback_buffer(const_cast<char*>(ev->custom_data));
  if (ev->ext) im_sdk_client_free_callback_buffer(const_cast<char*>(ev->ext));

  if (*handler) {
    (*handler)(msg);
  }
}

void OnOperationCallback(uint64_t /*req_id*/,
                         int code,
                         const char* message,
                         const uint8_t* payload,
                         uint32_t /*payload_len*/,
                         void* /*user_data*/) {
  if (code != 0) {
    std::cerr << "[im_net_sdk] op failed code=" << code
              << " msg=" << (message ? message : "") << "\n";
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
                             std::string* err) {
  on_custom_ = std::move(on_custom);
  im_sdk_client_set_log_level(IM_LOG_LEVEL_WARN);

  if (!cfg.storage_dir.empty()) {
    if (im_sdk_client_set_storage_directory(cfg.storage_dir.c_str(), cfg.environment.c_str()) != 0) {
      if (err) *err = "im_sdk_client_set_storage_directory failed";
      return false;
    }
  }
  im_sdk_client_clear_nav_sources();
  if (im_sdk_client_add_nav_source(cfg.nav_type.c_str(), cfg.nav_host.c_str(), cfg.nav_port) != 0) {
    if (err) *err = "im_sdk_client_add_nav_source failed (check nav_type/host/port)";
    return false;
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
  im_sdk_header_entry_t headers[2] = {
      {"need_persist", need_persist ? "true" : "false"},
      {"need_push", need_push ? "true" : "false"},
  };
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

void RelayClient::Shutdown() {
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
