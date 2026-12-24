#include "relay_client.hpp"

#include "im_sdk/client.h"
#include "im_sdk/file.h"

#include <chrono>
#include <condition_variable>
#include <filesystem>
#include <memory>
#include <mutex>
#include <string>

namespace fs = std::filesystem;

namespace agent_pocket {

namespace {

struct MediaDownloadState {
  std::mutex mu;
  std::condition_variable cv;
  bool done = false;
  int code = -1;
  std::string message;
};

void OnPrivateMediaDownloadCallback(uint64_t /*req_id*/,
                                    int code,
                                    const char* message,
                                    const uint8_t* payload,
                                    uint32_t /*payload_len*/,
                                    void* user_data) {
  std::string msg_copy = message ? std::string(message) : std::string();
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
    state->done = true;
  }
  state->cv.notify_all();
}

}  // namespace

bool RelayClient::DownloadPrivateMedia(const std::string& peer,
                                       const std::string& conversation_id,
                                       const std::string& sender_id,
                                       const std::string& client_msg_id,
                                       bool thumbnail,
                                       const std::string& destination_path,
                                       int64_t timeout_ms,
                                       std::string* err) {
  if (!client_) {
    if (err) *err = "RelayClient not initialized";
    return false;
  }
  if (peer.empty() || conversation_id.empty() || sender_id.empty() ||
      client_msg_id.empty() || destination_path.empty()) {
    if (err) {
      *err = "missing required private media parameters (peer/conversation_id/sender_id/client_msg_id/destination_path)";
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
      effective_timeout_ms, &OnPrivateMediaDownloadCallback, ctx);

  if (op_id == 0) {
    // Validation errors complete inline with op_id == 0 and invoke callback synchronously.
    std::lock_guard<std::mutex> lk(state->mu);
    if (!state->done) {
      delete ctx;
      if (err) *err = "im_sdk_file_download_private returned 0";
      return false;
    }
    if (state->code != 0) {
      if (err) {
        *err = "download_private failed (code=" + std::to_string(state->code) + "): " +
               state->message;
      }
      return false;
    }
  } else {
    std::unique_lock<std::mutex> lk(state->mu);
    const auto wait_dur = std::chrono::milliseconds(effective_timeout_ms + 5000);
    if (!state->cv.wait_for(lk, wait_dur, [&]() { return state->done; })) {
      lk.unlock();
      im_sdk_client_cancel(client_, op_id);
      if (err) *err = "im_sdk_file_download_private timed out";
      return false;
    }
    if (state->code != 0) {
      if (err) {
        *err = "download_private failed (code=" + std::to_string(state->code) + "): " +
               state->message;
      }
      return false;
    }
  }

  if (!fs::is_regular_file(dest, ec)) {
    if (err) *err = "download_private succeeded but file not found on disk: " + destination_path;
    return false;
  }
  return true;
}

}  // namespace agent_pocket
