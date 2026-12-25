#pragma once

#include "shell_util.hpp"
#include "tools.hpp"

#include <algorithm>
#include <atomic>
#include <cctype>
#include <chrono>
#include <cstdint>
#include <cstdlib>
#include <functional>
#include <string>
#include <thread>

namespace agent_pocket {

inline int64_t ApprovalNowEpochMs() {
  using namespace std::chrono;
  return duration_cast<milliseconds>(system_clock::now().time_since_epoch()).count();
}

inline int64_t ExtractJsonInt64Field(const std::string& json, const std::string& key) {
  std::string needle = "\"" + key + "\"";
  size_t pos = json.find(needle);
  if (pos == std::string::npos) return 0;
  size_t colon = json.find(':', pos + needle.size());
  if (colon == std::string::npos) return 0;
  size_t p = colon + 1;
  while (p < json.size() && (json[p] == ' ' || json[p] == '\t')) ++p;
  if (p >= json.size() || (!std::isdigit(static_cast<unsigned char>(json[p])) && json[p] != '-')) {
    return 0;
  }
  return std::strtoll(json.c_str() + p, nullptr, 10);
}

inline bool IsNativeOrHeuristicApproval(const PendingInteraction& p) {
  if (!p.can_reply_remotely) return true;
  std::string aid = Trim(ExtractJsonStringField(p.data_json, "approval_id"));
  if (aid.rfind("agy_native_", 0) == 0 || aid.rfind("dsh-file-", 0) == 0) return true;
  std::string src = Trim(ExtractJsonStringField(p.data_json, "source"));
  return src == "antigravity_native";
}

inline bool IsSessionAutoPermission(const std::string& tool_id, const std::string& session_id) {
  if (tool_id.empty() || session_id.empty()) return false;
  return Trim(GetToolSessionOptions(tool_id, session_id).permission_mode) == "auto";
}

inline std::string ApprovalResolvedDecision(const std::string& tool_id,
                                            const std::string& session_id) {
  return IsSessionAutoPermission(tool_id, session_id) ? "auto_handled" : "handled_on_desktop";
}

// Validates that a detected approval is genuinely actionable, unexpired, non-empty,
// and not a transient/auto-mode fallback artifact.
inline bool IsValidPendingApproval(const std::string& tool_id,
                                   const std::string& session_id,
                                   const PendingInteraction& p) {
  if (!p.found || Trim(p.data_json).empty()) return false;
  std::string aid = Trim(ExtractJsonStringField(p.data_json, "approval_id"));
  if (aid.empty()) return false;

  int64_t exp = ExtractJsonInt64Field(p.data_json, "expires_at_ms");
  if (exp > 0 && ApprovalNowEpochMs() >= exp) return false;

  bool has_content = !Trim(ExtractJsonStringField(p.data_json, "action_title")).empty() ||
                     !Trim(ExtractJsonStringField(p.data_json, "command")).empty() ||
                     !Trim(ExtractJsonStringField(p.data_json, "reason")).empty() ||
                     !Trim(ExtractJsonStringField(p.data_json, "tool_name")).empty() ||
                     !Trim(ExtractJsonStringField(p.data_json, "detail")).empty();
  if (!has_content) return false;

  std::string risk = Trim(ExtractJsonStringField(p.data_json, "risk"));
  for (char& c : risk) c = static_cast<char>(std::tolower(static_cast<unsigned char>(c)));
  if (IsSessionAutoPermission(tool_id, session_id) && risk != "high" &&
      IsNativeOrHeuristicApproval(p)) {
    return false;
  }
  return true;
}

// Re-checks a newly detected pending approval after a short debounce so transient
// auto-approved tool calls are never pushed to mobile as phantom notifications.
inline PendingInteraction ConfirmPendingToolApproval(const std::string& tool_id,
                                                     const std::string& session_id,
                                                     const PendingInteraction& initial,
                                                     int recheck_ms = 400,
                                                     const std::atomic<bool>* stopped = nullptr) {
  if (!IsValidPendingApproval(tool_id, session_id, initial)) return {};
  std::string init_id = Trim(ExtractJsonStringField(initial.data_json, "approval_id"));
  int wait_ms = recheck_ms;
  if (IsNativeOrHeuristicApproval(initial) || IsSessionAutoPermission(tool_id, session_id)) {
    wait_ms = std::max(wait_ms, 1000);
  }
  int slept = 0;
  while (slept < wait_ms) {
    if (stopped && stopped->load()) return {};
    int step = std::min(100, wait_ms - slept);
    std::this_thread::sleep_for(std::chrono::milliseconds(step));
    slept += step;
  }
  if (stopped && stopped->load()) return {};
  auto recheck = DetectPendingToolApproval(tool_id, session_id);
  if (!IsValidPendingApproval(tool_id, session_id, recheck)) return {};
  if (Trim(ExtractJsonStringField(recheck.data_json, "approval_id")) != init_id) return {};
  if (IsNativeOrHeuristicApproval(recheck) && !IsToolSessionRunning(tool_id, session_id)) {
    return {};
  }
  return recheck;
}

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
    EmitResolvedIfTracked(false);
  }

 private:
  void EmitResolvedIfTracked(bool running) {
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
                "\",\"decision\":\"" +
                JsonEscape(ApprovalResolvedDecision(tool_id_, runtime_session_id_)) +
                "\",\"running\":" + (running ? "true" : "false") + "}",
            true, false);
    }
  }

  void RunLoop() {
    std::string last_approval_sig;
    while (!stopped_.load()) {
      for (int i = 0; i < 15 && !stopped_.load(); ++i) {
        std::this_thread::sleep_for(std::chrono::milliseconds(100));
      }
      if (stopped_.load()) break;
      if (mark_active_) mark_active_(tool_id_, runtime_session_id_);

      auto pending = DetectPendingToolApproval(tool_id_, runtime_session_id_);
      if (IsValidPendingApproval(tool_id_, runtime_session_id_, pending)) {
        if (pending.data_json != last_approval_sig) {
          auto confirmed = ConfirmPendingToolApproval(tool_id_, runtime_session_id_, pending, 400,
                                                      &stopped_);
          if (!confirmed.found) continue;
          pending = std::move(confirmed);
          if (remember_) {
            remember_(tool_id_, runtime_session_id_, client_session_id_, pending.data_json);
          }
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
        EmitResolvedIfTracked(true);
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

struct TurnApprovalPollState {
  std::string last_approval_sig;
  std::string candidate_id;
  int candidate_ticks = 0;
  int wait_ticks = 0;
};

// Polls one iteration of pending approval for an async desktop-live turn
// (Antigravity / DSH). Emits `approval.request` on new confirmed requests and
// `approval.resolved` once cleared on desktop. Returns true while blocked on
// an approval so the caller pauses progress/timeout counters.
inline bool PollTurnApprovalStep(
    const std::string& tool_id,
    const std::string& runtime_session_id,
    const std::string& client_session_id,
    bool still_running,
    TurnApprovalPollState* state,
    const ScopedTurnApprovalWatcher::RememberFn& remember,
    const ScopedTurnApprovalWatcher::ConsumeClearedFn& consume_cleared,
    const ScopedTurnApprovalWatcher::EmitFn& emit) {
  auto pending_a = DetectPendingToolApproval(tool_id, runtime_session_id);
  if (IsValidPendingApproval(tool_id, runtime_session_id, pending_a)) {
    std::string aid = Trim(ExtractJsonStringField(pending_a.data_json, "approval_id"));
    if (pending_a.data_json != state->last_approval_sig) {
      bool require_two_ticks = IsNativeOrHeuristicApproval(pending_a) ||
                               IsSessionAutoPermission(tool_id, runtime_session_id);
      if (require_two_ticks) {
        if (!still_running) {
          state->candidate_id.clear();
          state->candidate_ticks = 0;
          return false;
        }
        if (state->candidate_id != aid) {
          state->candidate_id = aid;
          state->candidate_ticks = 1;
          return false;
        }
        ++state->candidate_ticks;
        if (state->candidate_ticks < 2) return false;
      } else {
        auto confirmed = ConfirmPendingToolApproval(tool_id, runtime_session_id, pending_a, 350);
        if (!confirmed.found) {
          state->candidate_id.clear();
          state->candidate_ticks = 0;
          return false;
        }
        pending_a = std::move(confirmed);
      }

      if (remember) remember(tool_id, runtime_session_id, client_session_id, pending_a.data_json);
      state->last_approval_sig = pending_a.data_json;
      state->candidate_id = aid;
      if (emit) {
        emit("approval.request",
             "{\"session_id\":\"" + JsonEscape(client_session_id) +
                 "\",\"tool\":\"" + JsonEscape(tool_id) +
                 "\",\"runtime_session_id\":\"" + JsonEscape(runtime_session_id) +
                 "\",\"can_reply_remotely\":" +
                 (pending_a.can_reply_remotely ? "true" : "false") +
                 ",\"data\":" + pending_a.data_json + "}",
             true, true);
      }
    }
    return true;
  }
  state->last_approval_sig.clear();
  state->candidate_id.clear();
  state->candidate_ticks = 0;
  std::string prev_csid, prev_a;
  if (consume_cleared &&
      consume_cleared(tool_id, runtime_session_id, &prev_csid, &prev_a) &&
      emit) {
    emit("approval.resolved",
         "{\"session_id\":\"" + JsonEscape(client_session_id) +
             "\",\"tool\":\"" + JsonEscape(tool_id) +
             "\",\"runtime_session_id\":\"" + JsonEscape(runtime_session_id) +
             "\",\"approval_id\":\"" +
             JsonEscape(ExtractJsonStringField(prev_a, "approval_id")) +
             "\",\"decision\":\"" +
             JsonEscape(ApprovalResolvedDecision(tool_id, runtime_session_id)) +
             "\",\"running\":" + (still_running ? "true" : "false") + "}",
         true, false);
  }
  return false;
}

}  // namespace agent_pocket
