#include "relay_client.hpp"

#include "application/attachment_resolver.hpp"
#include "im_sdk/client.h"
#include "im_sdk/file.h"
#include "shell_util.hpp"

#include <chrono>
#include <condition_variable>
#include <filesystem>
#include <fstream>
#include <memory>
#include <mutex>
#include <string>
#include <vector>

namespace fs = std::filesystem;

namespace agent_pocket {

namespace {

struct MediaDownloadState {
  std::mutex mu;
  std::condition_variable cv;
  bool done = false;
  int code = -1;
  std::string message;
  std::vector<uint8_t> bytes;
};

void OnMediaDownloadCallback(uint64_t /*req_id*/,
                             int code,
                             const char* message,
                             const uint8_t* payload,
                             uint32_t payload_len,
                             void* user_data) {
  std::string msg_copy = message ? std::string(message) : std::string();
  std::vector<uint8_t> payload_copy;
  if (payload && payload_len > 0) {
    payload_copy.assign(payload, payload + payload_len);
  }
  if (message) im_sdk_client_free_callback_buffer(const_cast<char*>(message));
  if (payload) im_sdk_client_free_callback_buffer(const_cast<uint8_t*>(payload));

  std::unique_ptr<std::shared_ptr<MediaDownloadState>> holder(
      static_cast<std::shared_ptr<MediaDownloadState>*>(user_data));
  if (!holder || !(*holder)) return;
  auto state = *holder;
  {
    std::lock_guard<std::mutex> lk(state->mu);
    state->code = code;
    state->message = std::move(msg_copy);
    state->bytes = std::move(payload_copy);
    state->done = true;
  }
  state->cv.notify_all();
}

bool WaitMediaDownloadOp(im_sdk_client* client,
                         uint64_t op_id,
                         const std::shared_ptr<MediaDownloadState>& state,
                         std::shared_ptr<MediaDownloadState>* raw_ctx,
                         int64_t effective_timeout_ms,
                         const char* op_label,
                         std::string* err) {
  if (op_id == 0) {
    std::lock_guard<std::mutex> lk(state->mu);
    if (!state->done) {
      delete raw_ctx;
      if (err) *err = std::string(op_label) + " returned 0";
      return false;
    }
    if (state->code != 0) {
      if (err) {
        *err = std::string(op_label) + " failed (code=" + std::to_string(state->code) + "): " +
               state->message;
      }
      return false;
    }
    return true;
  }

  std::unique_lock<std::mutex> lk(state->mu);
  const auto wait_dur = std::chrono::milliseconds(effective_timeout_ms + 5000);
  if (!state->cv.wait_for(lk, wait_dur, [&]() { return state->done; })) {
    lk.unlock();
    im_sdk_client_cancel(client, op_id);
    if (err) *err = std::string(op_label) + " timed out";
    return false;
  }
  if (state->code != 0) {
    if (err) {
      *err = std::string(op_label) + " failed (code=" + std::to_string(state->code) + "): " +
             state->message;
    }
    return false;
  }
  return true;
}

bool WriteBinaryFile(const fs::path& dest, const std::vector<uint8_t>& bytes, std::string* err) {
  std::error_code ec;
  if (dest.has_parent_path()) {
    fs::create_directories(dest.parent_path(), ec);
  }
  std::ofstream out(dest, std::ios::binary | std::ios::trunc);
  if (!out.is_open()) {
    if (err) *err = "failed to open destination file for writing: " + dest.string();
    return false;
  }
  if (!bytes.empty()) {
    out.write(reinterpret_cast<const char*>(bytes.data()),
              static_cast<std::streamsize>(bytes.size()));
  }
  out.close();
  if (!out) {
    if (err) *err = "failed to write downloaded attachment to disk: " + dest.string();
    return false;
  }
  RestrictPermissions(dest.string(), false);
  return true;
}

}  // namespace

bool RelayClient::DownloadChatAttachment(const std::string& conversation_id,
                                         const std::string& server_msg_id,
                                         int64_t conversation_seq,
                                         const std::string& role,
                                         const std::string& file_url,
                                         const std::string& destination_path,
                                         int64_t timeout_ms,
                                         std::string* err) {
  if (!client_) {
    if (err) *err = "RelayClient not initialized";
    return false;
  }
  if (conversation_id.empty() || server_msg_id.empty() || conversation_seq <= 0 ||
      file_url.empty() || destination_path.empty()) {
    if (err) {
      *err = "missing required chat attachment parameters "
             "(conversation_id/server_msg_id/conversation_seq/file_url/destination_path)";
    }
    return false;
  }

  const std::string effective_role = role.empty() ? "fileUrl" : role;
  const int64_t effective_timeout_ms = timeout_ms > 0 ? timeout_ms : 120000;
  auto state = std::make_shared<MediaDownloadState>();
  auto* ctx = new std::shared_ptr<MediaDownloadState>(state);

  uint64_t op_id = im_sdk_file_download_chat_attachment(
      client_, conversation_id.c_str(), nullptr, server_msg_id.c_str(),
      conversation_seq, effective_role.c_str(), file_url.c_str(),
      effective_timeout_ms, &OnMediaDownloadCallback, ctx);

  if (!WaitMediaDownloadOp(client_, op_id, state, ctx, effective_timeout_ms,
                           "download_chat_attachment", err)) {
    return false;
  }

  std::vector<uint8_t> bytes;
  {
    std::lock_guard<std::mutex> lk(state->mu);
    bytes = std::move(state->bytes);
  }
  if (bytes.empty()) {
    if (err) *err = "download_chat_attachment succeeded with empty payload";
    return false;
  }
  return WriteBinaryFile(fs::path(destination_path), bytes, err);
}

bool RelayClient::DownloadPrivateMedia(const std::string& peer,
                                       const std::string& conversation_id,
                                       const std::string& sender_id,
                                       const std::string& client_msg_id,
                                       bool thumbnail,
                                       const std::string& destination_path,
                                       int64_t timeout_ms,
                                       std::string* err) {
  ChatAttachmentDownloadRef chat_ref;
  if (DecodeChatAttachmentRef(client_msg_id, &chat_ref)) {
    return DownloadChatAttachment(conversation_id, chat_ref.server_msg_id,
                                  chat_ref.conversation_seq, chat_ref.media_role,
                                  chat_ref.file_url, destination_path, timeout_ms, err);
  }

  if (!client_) {
    if (err) *err = "RelayClient not initialized";
    return false;
  }
  if (peer.empty() || conversation_id.empty() || sender_id.empty() ||
      client_msg_id.empty() || destination_path.empty()) {
    if (err) {
      *err = "missing required private media parameters "
             "(peer/conversation_id/sender_id/client_msg_id/destination_path)";
    }
    return false;
  }

  std::error_code ec;
  fs::path dest(destination_path);
  if (dest.has_parent_path()) {
    fs::create_directories(dest.parent_path(), ec);
  }

  const int64_t effective_timeout_ms = timeout_ms > 0 ? timeout_ms : 120000;
  auto state = std::make_shared<MediaDownloadState>();
  auto* ctx = new std::shared_ptr<MediaDownloadState>(state);

  uint64_t op_id = im_sdk_file_download_private(
      client_, peer.c_str(), conversation_id.c_str(), sender_id.c_str(),
      client_msg_id.c_str(), thumbnail ? 1 : 0, destination_path.c_str(),
      effective_timeout_ms, &OnMediaDownloadCallback, ctx);

  if (!WaitMediaDownloadOp(client_, op_id, state, ctx, effective_timeout_ms,
                           "download_private", err)) {
    return false;
  }

  if (!fs::is_regular_file(dest, ec)) {
    if (err) *err = "download_private succeeded but file not found on disk: " + destination_path;
    return false;
  }
  return true;
}

}  // namespace agent_pocket
