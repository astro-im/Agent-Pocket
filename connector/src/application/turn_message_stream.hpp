#pragma once

#include "tools.hpp"

#include <functional>
#include <string>
#include <vector>

namespace agent_pocket {

// Tracks assistant messages produced during a single turn (or desktop poll)
// so Connector automatically splits multi-message replies and emits each
// message in chronological order instead of overwriting with only the last one.
class TurnMessageTracker {
 public:
  using EmitSeqFn = std::function<void(size_t seq, const std::string& markdown)>;

  struct ProgressOutcome {
    bool had_change = false;
    bool has_any_reply = false;
  };

  static std::vector<std::string> ExtractAssistantMessages(
      const std::vector<SessionMessage>& msgs) {
    std::vector<std::string> out;
    for (const auto& m : msgs) {
      if (m.role == "assistant" && !m.text.empty()) {
        out.push_back(m.text);
      }
    }
    return out;
  }

  // Returns all assistant messages after the last user message (i.e. the latest
  // desktop turn), along with the 0-based assistant sequence index of the first one.
  static std::vector<std::string> ExtractLatestTurnAssistants(
      const std::vector<SessionMessage>& msgs,
      size_t* out_start_seq = nullptr) {
    size_t last_user_idx = std::string::npos;
    for (size_t i = 0; i < msgs.size(); ++i) {
      if (msgs[i].role == "user") last_user_idx = i;
    }
    size_t assistant_seq = 0;
    size_t start_seq = 0;
    bool captured_start = false;
    std::vector<std::string> out;
    for (size_t i = 0; i < msgs.size(); ++i) {
      if (msgs[i].role != "assistant" || msgs[i].text.empty()) continue;
      if (last_user_idx == std::string::npos || i > last_user_idx) {
        if (!captured_start) {
          start_seq = assistant_seq;
          captured_start = true;
        }
        out.push_back(msgs[i].text);
      }
      ++assistant_seq;
    }
    if (out_start_seq) *out_start_seq = captured_start ? start_seq : assistant_seq;
    return out;
  }

  // Computes the ordered list of (message_seq, markdown) pairs to emit as
  // `session.notify` for a desktop-initiated update, updating watermark maps.
  static std::vector<std::pair<size_t, std::string>> CollectDesktopNotifyMessages(
      const std::vector<SessionMessage>& msgs,
      bool has_watermark,
      size_t prev_count,
      const std::string& prev_reply_sig,
      size_t* out_new_count,
      std::string* out_new_sig,
      size_t max_burst = 12) {
    std::vector<std::pair<size_t, std::string>> to_emit;
    auto all_assistants = ExtractAssistantMessages(msgs);
    if (all_assistants.empty()) return to_emit;

    const std::string& tail = all_assistants.back();
    std::string reply_sig =
        std::to_string(std::hash<std::string>{}(tail)) + ":" + std::to_string(tail.size());
    if (has_watermark) {
      if (all_assistants.size() > prev_count) {
        size_t start_idx = (all_assistants.size() - prev_count > max_burst)
                               ? (all_assistants.size() - max_burst)
                               : prev_count;
        for (size_t idx = start_idx; idx < all_assistants.size(); ++idx) {
          to_emit.emplace_back(idx, all_assistants[idx]);
        }
      } else if (reply_sig != prev_reply_sig) {
        if (all_assistants.size() < prev_count) {
          size_t start_seq = 0;
          auto turn_msgs = ExtractLatestTurnAssistants(msgs, &start_seq);
          size_t offset = (turn_msgs.size() > max_burst) ? (turn_msgs.size() - max_burst) : 0;
          for (size_t i = offset; i < turn_msgs.size(); ++i) {
            to_emit.emplace_back(start_seq + i, turn_msgs[i]);
          }
        } else {
          to_emit.emplace_back(all_assistants.size() - 1, tail);
        }
      }
    } else if (reply_sig != prev_reply_sig) {
      size_t start_seq = 0;
      auto turn_msgs = ExtractLatestTurnAssistants(msgs, &start_seq);
      size_t offset = (turn_msgs.size() > max_burst) ? (turn_msgs.size() - max_burst) : 0;
      for (size_t i = offset; i < turn_msgs.size(); ++i) {
        to_emit.emplace_back(start_seq + i, turn_msgs[i]);
      }
    }

    if (!to_emit.empty()) {
      if (out_new_count) *out_new_count = all_assistants.size();
      if (out_new_sig) *out_new_sig = reply_sig;
    }
    return to_emit;
  }

  void CaptureBaseline(const std::vector<SessionMessage>& before_msgs) {
    auto assistants = ExtractAssistantMessages(before_msgs);
    baseline_count_ = assistants.size();
    next_seq_ = baseline_count_;
    baseline_last_text_ = assistants.empty() ? std::string() : assistants.back();
    total_seen_count_ = baseline_count_;
    last_seen_text_ = baseline_last_text_;
  }

  ProgressOutcome SyncProgress(const std::vector<SessionMessage>& cur_msgs,
                               bool still_running,
                               const EmitSeqFn& emit_delta,
                               const EmitSeqFn& emit_message) {
    ProgressOutcome outcome;
    auto cur = ExtractAssistantMessages(cur_msgs);
    UpdateSeen(cur);
    AdjustInPlaceLastMutation(cur);

    if (cur.size() <= next_seq_) {
      outcome.has_any_reply = has_any_reply_;
      return outcome;
    }

    // 1. Every message strictly before the tail is finalized — emit each in order.
    while (next_seq_ + 1 < cur.size()) {
      if (emit_message) emit_message(next_seq_, cur[next_seq_]);
      ++next_seq_;
      has_delta_ = false;
      last_delta_text_.clear();
      has_any_reply_ = true;
      outcome.had_change = true;
    }

    // 2. Tail message at next_seq_ == cur.size() - 1.
    const std::string& tail = cur.back();
    if (!has_delta_ || last_delta_seq_ != next_seq_ || last_delta_text_ != tail) {
      has_any_reply_ = true;
      outcome.had_change = true;
      last_delta_seq_ = next_seq_;
      last_delta_text_ = tail;
      has_delta_ = true;
      if (still_running && emit_delta) {
        emit_delta(next_seq_, tail);
      }
    }

    outcome.has_any_reply = has_any_reply_;
    return outcome;
  }

  void EmitFinal(const std::vector<SessionMessage>& cur_msgs,
                 const std::string& fallback_text,
                 const EmitSeqFn& emit_message,
                 const EmitSeqFn& emit_final) {
    auto cur = ExtractAssistantMessages(cur_msgs);
    UpdateSeen(cur);
    AdjustInPlaceLastMutation(cur);

    if (cur.size() > next_seq_) {
      while (next_seq_ + 1 < cur.size()) {
        if (emit_message) emit_message(next_seq_, cur[next_seq_]);
        ++next_seq_;
        has_any_reply_ = true;
      }
      if (emit_final) emit_final(next_seq_, cur.back());
      ++next_seq_;
      has_any_reply_ = true;
      return;
    }

    if (has_delta_ && !last_delta_text_.empty()) {
      if (emit_final) emit_final(last_delta_seq_, last_delta_text_);
      return;
    }

    if (!fallback_text.empty() && emit_final) {
      emit_final(next_seq_, fallback_text);
    }
  }

  bool HasAnyReply() const { return has_any_reply_; }
  size_t TotalAssistantCount() const { return total_seen_count_; }
  const std::string& LastAssistantText() const { return last_seen_text_; }

 private:
  void UpdateSeen(const std::vector<std::string>& cur) {
    if (!cur.empty()) {
      total_seen_count_ = cur.size();
      last_seen_text_ = cur.back();
    }
  }

  void AdjustInPlaceLastMutation(const std::vector<std::string>& cur) {
    if (next_seq_ == baseline_count_ && baseline_count_ > 0 &&
        cur.size() == baseline_count_ && cur.back() != baseline_last_text_) {
      next_seq_ = baseline_count_ - 1;
    }
  }

  size_t baseline_count_ = 0;
  size_t next_seq_ = 0;
  std::string baseline_last_text_;
  std::string last_delta_text_;
  size_t last_delta_seq_ = 0;
  bool has_delta_ = false;
  bool has_any_reply_ = false;
  size_t total_seen_count_ = 0;
  std::string last_seen_text_;
};

}  // namespace agent_pocket
