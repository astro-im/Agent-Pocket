#pragma once

#include "shell_util.hpp"
#include "tools.hpp"

#include <atomic>
#include <chrono>
#include <functional>
#include <string>
#include <thread>

namespace agent_pocket {

// RAII background approval watcher for synchronous streaming turns whose engine
// declares `SupportsRemoteApproval()`. Emits `approval.request` when the engine
// pauses on a pending approval and `approval.resolved` once handled on desktop.
class ScopedTurnApprovalWatcher {
 public:
  using EmitFn = std::function<void(const std::string& kind,
                                    const std::string& payload,
                                    bool need_persist,
                                    bool need_push)>;
  using MarkActiveFn = std::function<void(const std::string& tool, const std::string& rsid)>;
  using RememberFn = std::function<void(const std::string& tool,
                                        const std::string& rsid,
                                        const std::string& csid,
                                        const std::string& data_json)>;
  using ConsumeClearedFn = std::function<bool(const std::string& tool,
                                              const std::string& rsid,
                                              std::string* out_csid,
                                              std::string* out_data_json)>;

  ScopedTurnApprovalWatcher(std::string tool_id,
                            std::string runtime_session_id,
                            std::string client_session_id,
                            MarkActiveFn mark_active,
                            RememberFn remember,
                            ConsumeClearedFn consume_cleared,
                            EmitFn emit)
      : tool_id_(std::move(tool_id)),
        runtime_session_id_(std::move(runtime_session_id)),
        client_session_id_(std::move(client_session_id)),
        mark_active_(std::move(mark_active)),
        remember_(std::move(remember)),
        consume_cleared_(std::move(consume_cleared)),
        emit_(std::move(emit)) {
    if (!runtime_session_id_.empty() && ToolSupportsRemoteApproval(tool_id_)) {
      worker_ = std::thread([this]() { RunLoop(); });
    }
  }

  ~ScopedTurnApprovalWatcher() { Stop(); }

  ScopedTurnApprovalWatcher(const ScopedTurnApprovalWatcher&) = delete;
  ScopedTurnApprovalWatcher& operator=(const ScopedTurnApprovalWatcher&) = delete;

  void Stop() {
    stopped_.store(true);
    if (worker_.joinable()) worker_.join();
  }

 private:
  void RunLoop() {
    std::string last_approval_sig;
    while (!stopped_.load()) {
      for (int i = 0; i < 15 && !stopped_.load(); ++i) {
        std::this_thread::sleep_for(std::chrono::milliseconds(100));
      }
      if (stopped_.load()) break;
      if (mark_active_) mark_active_(tool_id_, runtime_session_id_);

      auto pending = DetectPendingToolApproval(tool_id_, runtime_session_id_);
      if (pending.found) {
        if (remember_) remember_(tool_id_, runtime_session_id_, client_session_id_, pending.data_json);
        if (pending.data_json != last_approval_sig) {
          last_approval_sig = pending.data_json;
          if (emit_) {
            emit_("approval.request",
                  "{\"session_id\":\"" + JsonEscape(client_session_id_) +
                      "\",\"tool\":\"" + JsonEscape(tool_id_) +
                      "\",\"runtime_session_id\":\"" + JsonEscape(runtime_session_id_) +
                      "\",\"can_reply_remotely\":" +
                      (pending.can_reply_remotely ? "true" : "false") +
                      ",\"data\":" + pending.data_json + "}",
                  true, true);
          }
        }
      } else if (!last_approval_sig.empty()) {
        last_approval_sig.clear();
        std::string prev_csid, prev_a;
        if (consume_cleared_ &&
            consume_cleared_(tool_id_, runtime_session_id_, &prev_csid, &prev_a) &&
            emit_) {
          emit_("approval.resolved",
                "{\"session_id\":\"" + JsonEscape(client_session_id_) +
                    "\",\"tool\":\"" + JsonEscape(tool_id_) +
                    "\",\"runtime_session_id\":\"" + JsonEscape(runtime_session_id_) +
                    "\",\"approval_id\":\"" +
                    JsonEscape(ExtractJsonStringField(prev_a, "approval_id")) +
                    "\",\"decision\":\"handled_on_desktop\",\"running\":true}",
                true, false);
        }
      }
    }
  }

  std::string tool_id_;
  std::string runtime_session_id_;
  std::string client_session_id_;
  MarkActiveFn mark_active_;
  RememberFn remember_;
  ConsumeClearedFn consume_cleared_;
  EmitFn emit_;
  std::atomic<bool> stopped_{false};
  std::thread worker_;
};

}  // namespace agent_pocket
