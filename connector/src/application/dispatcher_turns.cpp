#include "dispatcher.hpp"

#include "application/attachment_resolver.hpp"
#include "application/dispatcher_payloads.hpp"
#include "application/turn_approval_watcher.hpp"
#include "application/turn_message_stream.hpp"
#include "shell_util.hpp"
#include "tools.hpp"

#include <algorithm>
#include <atomic>
#include <chrono>
#include <filesystem>
#include <fstream>
#include <iostream>
#include <map>
#include <memory>
#include <sstream>
#include <thread>

namespace fs = std::filesystem;

namespace agent_pocket {

using namespace dispatcher_detail;

namespace {

constexpr size_t kMaxRelayMarkdownBytes = 28 * 1024;

std::string CapRelayMarkdown(const std::string& md) {
  if (md.size() <= kMaxRelayMarkdownBytes) return md;
  size_t cut = kMaxRelayMarkdownBytes;
  while (cut > 0 && (static_cast<unsigned char>(md[cut]) & 0xC0) == 0x80) {
    --cut;
  }
  return md.substr(0, cut) + "\n\n…（回复过长已截断，完整内容请在电脑端查看）";
}

}  // namespace

bool ConnectorDispatcher::HandleTurnCommand(const std::string& kind,
                                            const IncomingCustomEvent& ev) {
  if (kind == "session.create") {
    std::string client_sid = ExtractJsonStringField(ev.custom_data, "session_id");
    std::string tool = ExtractJsonStringField(ev.custom_data, "tool");
    std::string cwd = ExtractJsonStringField(ev.custom_data, "cwd");
    std::string project_id = ExtractJsonStringField(ev.custom_data, "project_id");
    std::string prompt = ExtractJsonStringField(ev.custom_data, "prompt");
    std::string title = ExtractJsonStringField(ev.custom_data, "title");
    SessionOptions options;
    options.model = ExtractJsonStringField(ev.custom_data, "model");
    options.permission_mode = ExtractJsonStringField(ev.custom_data, "permission_mode");
    std::string to_uid = owner_user_id_;
    auto send_fn = send_fn_;

    auto emit = [to_uid, send_fn](const std::string& reply_kind,
                                  const std::string& payload,
                                  bool need_persist,
                                  bool need_push) {
      if (!send_fn) return;
      std::ostringstream os;
      os << "{\"v\":1,\"kind\":\"" << JsonEscape(reply_kind) << "\",\"ts\":" << NowMs()
         << ",\"payload\":" << payload << "}";
      send_fn({to_uid, os.str(), need_persist, need_push});
    };

    std::thread([this, ev, to_uid, client_sid, tool, cwd, project_id, prompt, title, options, emit]() {
      std::string effective_prompt = prompt;
      SessionOptions effective_options = options;
      std::string att_err, att_hint;
      if (!PrepareTurnPromptWithAttachments(state_dir_, self_endpoint_uid_, ev, media_download_fn_,
                                            &effective_prompt, &effective_options,
                                            &att_err, &att_hint)) {
        emit("error",
             "{\"session_id\":\"" + JsonEscape(client_sid) +
                 "\",\"code\":\"ATTACHMENT_DOWNLOAD_FAILED\",\"message\":\"" +
                 JsonEscape(att_err) + "\",\"fix_hint\":\"" + JsonEscape(att_hint) + "\"}",
             true, true);
        return;
      }
      ToolProgressFn on_progress = nullptr;
      const bool is_streaming_cli = IsStreamingCliTool(tool);
      const bool early_ack = is_streaming_cli || tool == "codex";
      if (early_ack) {
        // Long-running CLI turns (streaming CLI & Codex exec) can take minutes:
        // ack immediately so the phone marks the message as read right away.
        emit("task.ack",
             "{\"ok\":true,\"session_id\":\"" + JsonEscape(client_sid) +
                 "\",\"tool\":\"" + JsonEscape(tool) +
                 "\",\"mode\":\"" +
                 std::string(is_streaming_cli ? "summary_handoff" : "cli_native") +
                 "\",\"status\":\"running\",\"runtime_session_id\":\"\"}",
             true, false);
      }
      if (is_streaming_cli) {
        auto last_emit = std::make_shared<std::chrono::steady_clock::time_point>();
        on_progress = [emit, client_sid, tool, last_emit](const std::string& rsid,
                                                          const std::string& md) {
          auto now = std::chrono::steady_clock::now();
          if (now - *last_emit < std::chrono::milliseconds(800)) return;
          *last_emit = now;
          emit("stream.delta",
               "{\"session_id\":\"" + JsonEscape(client_sid) +
                   "\",\"tool\":\"" + JsonEscape(tool) +
                   "\",\"runtime_session_id\":\"" + JsonEscape(rsid) +
                   "\",\"markdown\":\"" + JsonEscape(CapRelayMarkdown(md)) + "\"}",
               false, false);
        };
      }
      auto res = CreateToolSession(tool, cwd, effective_prompt, title, project_id,
                                   on_progress, effective_options);
      if (!res.ok) {
        emit("error",
             "{\"session_id\":\"" + JsonEscape(client_sid) +
                 "\",\"code\":\"" + JsonEscape(res.error_code) +
                 "\",\"message\":\"" + JsonEscape(res.error_message) +
                 "\",\"fix_hint\":\"" + JsonEscape(res.fix_hint) + "\"}",
             true, true);
        return;
      }

      MarkPhoneActivity(tool, res.session_id);

      if (!early_ack) {  // early-acked CLI tools already sent task.ack before the synchronous run
        emit("task.ack",
             "{\"ok\":true,\"session_id\":\"" + JsonEscape(client_sid) +
                 "\",\"tool\":\"" + JsonEscape(res.tool_id) +
                 "\",\"mode\":\"" + JsonEscape(res.mode) +
                 "\",\"status\":\"running\",\"runtime_session_id\":\"" +
                 JsonEscape(res.session_id) + "\"}",
             true, false);
      }

      if (!cwd.empty()) {
        std::thread([this, to_uid]() {
          if (revoked_.load()) return;
          PushNodeProjectsSessionsIfChanged(to_uid, /*need_persist=*/false);
        }).detach();
      }

      // For async desktop_live tools (Antigravity & DSH bridge), poll & stream real assistant replies.
      if (tool == "antigravity" || (tool == "dsh" && res.mode == "desktop_live")) {
        TurnMessageTracker tracker;
        std::vector<SessionMessage> last_msgs;
        std::string last_question_sig;
        TurnApprovalPollState approval_state;
        int stable_ticks = 0;
        auto remember_a = [this](const std::string& t, const std::string& r, const std::string& c,
                                 const std::string& d) { RememberPendingApproval(t, r, c, d); };
        auto consume_a = [this](const std::string& t, const std::string& r, std::string* oc,
                                std::string* od) { return ConsumeClearedApproval(t, r, oc, od); };
        auto build_stream_payload = [&](size_t seq, const std::string& md) {
          return "{\"session_id\":\"" + JsonEscape(client_sid) +
                 "\",\"tool\":\"" + JsonEscape(tool) +
                 "\",\"runtime_session_id\":\"" + JsonEscape(res.session_id) +
                 "\",\"message_seq\":" + std::to_string(seq) +
                 ",\"markdown\":\"" + JsonEscape(md) + "\"}";
        };
        auto emit_delta = [&](size_t seq, const std::string& md) {
          emit("stream.delta", build_stream_payload(seq, md), false, false);
        };
        auto emit_message = [&](size_t seq, const std::string& md) {
          emit("stream.message", build_stream_payload(seq, md), true, false);
        };
        auto emit_final = [&](size_t seq, const std::string& md) {
          emit("stream.final", build_stream_payload(seq, md), true, true);
        };
        for (int tick = 0; tick < 80; ++tick) {
          std::this_thread::sleep_for(std::chrono::milliseconds(1500));

          MarkPhoneActivity(tool, res.session_id);
          bool still_running = IsToolSessionRunning(tool, res.session_id);

          if (PollTurnApprovalStep(tool, res.session_id, client_sid, still_running, &approval_state,
                                   remember_a, consume_a, emit)) {
            stable_ticks = 0;
            if (approval_state.wait_ticks < 120) {
              ++approval_state.wait_ticks;
              --tick;
            }
            continue;
          }

          auto pending_q = DetectPendingToolQuestion(tool, res.session_id);
          if (pending_q.found) {
            std::string q_sig =
                (pending_q.can_reply_remotely ? "1:" : "0:") + pending_q.data_json;
            RememberPendingQuestion(tool, res.session_id, client_sid, q_sig);
            if (q_sig != last_question_sig) {
              last_question_sig = q_sig;
              emit("question.request",
                   "{\"session_id\":\"" + JsonEscape(client_sid) +
                       "\",\"tool\":\"" + JsonEscape(tool) +
                       "\",\"runtime_session_id\":\"" + JsonEscape(res.session_id) +
                       "\",\"can_reply_remotely\":" +
                       (pending_q.can_reply_remotely ? "true" : "false") +
                       ",\"data\":" + pending_q.data_json + "}",
                   true, true);
            }
          } else {
            last_question_sig.clear();
            std::string prev_csid, prev_q;
            if (ConsumeClearedQuestion(tool, res.session_id, &prev_csid, &prev_q)) {
              emit("question.resolved",
                   "{\"session_id\":\"" + JsonEscape(client_sid) +
                       "\",\"tool\":\"" + JsonEscape(tool) +
                       "\",\"runtime_session_id\":\"" + JsonEscape(res.session_id) +
                       "\",\"resolved_by\":\"desktop\",\"running\":" +
                       (still_running ? "true" : "false") + "}",
                   true, false);
            }
          }

          auto cur_msgs = ReadToolSession(tool, res.session_id, 10000);
          if (!cur_msgs.empty()) last_msgs = std::move(cur_msgs);
          auto step = tracker.SyncProgress(last_msgs, still_running, emit_delta, emit_message);
          if (step.had_change) {
            stable_ticks = 0;
            if (tool == "antigravity" && !still_running) break;
          } else if (step.has_any_reply) {
            ++stable_ticks;
          }

          if (tool == "antigravity") {
            if (!still_running && tracker.HasAnyReply()) break;
            if (!still_running && tick >= 2) break;
          } else {
            if (!still_running && tracker.HasAnyReply() && stable_ticks >= 1) break;
            if (!still_running && tick >= 4 && tracker.HasAnyReply()) break;
          }
        }

        {
          std::string prev_csid, prev_a;
          if (ConsumeClearedApproval(tool, res.session_id, &prev_csid, &prev_a)) {
            emit("approval.resolved",
                 "{\"session_id\":\"" + JsonEscape(client_sid) +
                     "\",\"tool\":\"" + JsonEscape(tool) +
                     "\",\"runtime_session_id\":\"" + JsonEscape(res.session_id) +
                     "\",\"approval_id\":\"" +
                     JsonEscape(ExtractJsonStringField(prev_a, "approval_id")) +
                     "\",\"decision\":\"" +
                     JsonEscape(ApprovalResolvedDecision(tool, res.session_id)) +
                     "\",\"running\":false}",
                 true, false);
          }
        }
        tracker.EmitFinal(
            last_msgs,
            "任务已在桌面端启动，暂未读取到最终文本（可在桌面端查看实时过程）",
            emit_message, emit_final);
        SyncWatchAssistantWatermark(tool, res.session_id, tracker.TotalAssistantCount(),
                                    tracker.LastAssistantText(), client_sid);
        return;
      }

      emit("stream.final",
           "{\"session_id\":\"" + JsonEscape(client_sid) +
               "\",\"tool\":\"" + JsonEscape(res.tool_id) +
               "\",\"runtime_session_id\":\"" + JsonEscape(res.session_id) +
               "\",\"markdown\":\"" + JsonEscape(CapRelayMarkdown(res.reply_text)) + "\"}",
           true, true);
      if (!res.session_id.empty()) {
        auto synced_msgs = ReadToolSession(res.tool_id, res.session_id, 10000);
        auto assistants = TurnMessageTracker::ExtractAssistantMessages(synced_msgs);
        SyncWatchAssistantWatermark(
            res.tool_id, res.session_id, assistants.size(),
            assistants.empty() ? res.reply_text : assistants.back(), client_sid);
      }
    }).detach();
    return true;
  }

  if (kind == "task.submit") {
    std::string client_sid = ExtractJsonStringField(ev.custom_data, "session_id");
    std::string tool = ExtractJsonStringField(ev.custom_data, "tool");
    std::string sid = ExtractJsonStringField(ev.custom_data, "runtime_session_id");
    std::string cwd = ExtractJsonStringField(ev.custom_data, "cwd");
    std::string prompt = ExtractJsonStringField(ev.custom_data, "prompt");
    std::string mode = ExtractJsonStringField(ev.custom_data, "mode");
    SessionOptions options;
    options.model = ExtractJsonStringField(ev.custom_data, "model");
    options.permission_mode = ExtractJsonStringField(ev.custom_data, "permission_mode");
    std::string to_uid = owner_user_id_;
    auto send_fn = send_fn_;
    MarkPhoneActivity(tool, sid);

    auto emit = [to_uid, send_fn](const std::string& reply_kind,
                                  const std::string& payload,
                                  bool need_persist,
                                  bool need_push) {
      if (!send_fn) return;
      std::ostringstream os;
      os << "{\"v\":1,\"kind\":\"" << JsonEscape(reply_kind) << "\",\"ts\":" << NowMs()
         << ",\"payload\":" << payload << "}";
      send_fn({to_uid, os.str(), need_persist, need_push});
    };

    std::thread([this, ev, client_sid, tool, sid, cwd, prompt, mode, options, emit]() {
      std::string effective_prompt = prompt;
      SessionOptions effective_options = options;
      std::string att_err, att_hint;
      if (!PrepareTurnPromptWithAttachments(state_dir_, self_endpoint_uid_, ev, media_download_fn_,
                                            &effective_prompt, &effective_options,
                                            &att_err, &att_hint)) {
        emit("error",
             "{\"session_id\":\"" + JsonEscape(client_sid) +
                 "\",\"code\":\"ATTACHMENT_DOWNLOAD_FAILED\",\"message\":\"" +
                 JsonEscape(att_err) + "\",\"fix_hint\":\"" + JsonEscape(att_hint) + "\"}",
             true, true);
        return;
      }
      // Snapshot previous messages before sending so we detect all new messages in this turn.
      std::vector<SessionMessage> before_msgs;
      size_t prev_user_count = 0;
      std::string prev_question_sig;
      if (tool == "dsh" || tool == "antigravity" || tool == "codex") {
        before_msgs = ReadToolSession(tool, sid, 10000);
        for (const auto& m : before_msgs) {
          if (m.role == "user") {
            ++prev_user_count;
          }
        }
        if (tool == "antigravity" || tool == "codex") {
          auto before_q = DetectPendingToolQuestion(tool, sid);
          if (before_q.found) {
            prev_question_sig =
                (before_q.can_reply_remotely ? "1:" : "0:") + before_q.data_json;
          }
        }
      }

      ToolProgressFn on_progress = nullptr;
      const bool is_streaming_cli = IsStreamingCliTool(tool);
      const bool early_ack = is_streaming_cli || tool == "codex";
      if (early_ack) {
        // Long-running CLI turns (streaming CLI & Codex exec) can take minutes:
        // ack right away so the phone knows the PC accepted it.
        emit("task.ack",
             "{\"ok\":true,\"session_id\":\"" + JsonEscape(client_sid) +
                 "\",\"tool\":\"" + JsonEscape(tool) +
                 "\",\"mode\":\"" +
                 std::string(is_streaming_cli ? "summary_handoff" : "cli_native") +
                 "\",\"status\":\"running\",\"runtime_session_id\":\"" + JsonEscape(sid) + "\"}",
             true, false);
      }
      if (is_streaming_cli) {
        auto last_emit = std::make_shared<std::chrono::steady_clock::time_point>();
        on_progress = [emit, client_sid, tool, last_emit](const std::string& rsid,
                                                          const std::string& md) {
          auto now = std::chrono::steady_clock::now();
          if (now - *last_emit < std::chrono::milliseconds(800)) return;
          *last_emit = now;
          emit("stream.delta",
               "{\"session_id\":\"" + JsonEscape(client_sid) +
                   "\",\"tool\":\"" + JsonEscape(tool) +
                   "\",\"runtime_session_id\":\"" + JsonEscape(rsid) +
                   "\",\"markdown\":\"" + JsonEscape(CapRelayMarkdown(md)) + "\"}",
               false, false);
        };
      }

      std::unique_ptr<ScopedTurnApprovalWatcher> approval_watcher;
      if (is_streaming_cli && !sid.empty()) {
        approval_watcher = std::make_unique<ScopedTurnApprovalWatcher>(
            tool, sid, client_sid,
            [this](const std::string& t, const std::string& r) { MarkPhoneActivity(t, r); },
            [this](const std::string& t, const std::string& r, const std::string& c,
                   const std::string& data) { RememberPendingApproval(t, r, c, data); },
            [this](const std::string& t, const std::string& r, std::string* out_c,
                   std::string* out_data) { return ConsumeClearedApproval(t, r, out_c, out_data); },
            emit);
      }

      auto res = SendToolMessage(tool, sid, cwd, effective_prompt, mode, on_progress,
                                 effective_options);
      if (approval_watcher) approval_watcher->Stop();
      if (!res.ok) {
        emit("error",
             "{\"session_id\":\"" + JsonEscape(client_sid) +
                 "\",\"code\":\"" + JsonEscape(res.error_code) +
                 "\",\"message\":\"" + JsonEscape(res.error_message) +
                 "\",\"fix_hint\":\"" + JsonEscape(res.fix_hint) + "\"}",
             true, true);
        return;
      }

      MarkPhoneActivity(tool, res.session_id);

      if (!early_ack) {
        emit("task.ack",
             "{\"ok\":true,\"session_id\":\"" + JsonEscape(client_sid) +
                 "\",\"tool\":\"" + JsonEscape(res.tool_id) +
                 "\",\"mode\":\"" + JsonEscape(res.mode) +
                 "\",\"status\":\"running\",\"runtime_session_id\":\"" +
                 JsonEscape(res.session_id) + "\"}",
             true, false);
      }

      auto build_turn_payload = [&](const std::string& t_id, size_t seq, const std::string& md) {
        return "{\"session_id\":\"" + JsonEscape(client_sid) +
               "\",\"tool\":\"" + JsonEscape(t_id) +
               "\",\"runtime_session_id\":\"" + JsonEscape(res.session_id) +
               "\",\"message_seq\":" + std::to_string(seq) +
               ",\"markdown\":\"" + JsonEscape(CapRelayMarkdown(md)) + "\"}";
      };

      if (tool == "antigravity") {
        TurnMessageTracker tracker;
        bool is_in_session = (res.mode == "hook_live_question" || res.mode == "sidecar_live");
        if (is_in_session && res.session_id == sid) {
          tracker.CaptureBaseline(before_msgs);
        }
        std::vector<SessionMessage> last_msgs;
        std::string last_question_sig =
            (res.session_id == sid) ? prev_question_sig : std::string();
        bool emitted_new_question = false;
        TurnApprovalPollState approval_state;
        auto remember_a = [this](const std::string& t, const std::string& r, const std::string& c,
                                 const std::string& d) { RememberPendingApproval(t, r, c, d); };
        auto consume_a = [this](const std::string& t, const std::string& r, std::string* oc,
                                std::string* od) { return ConsumeClearedApproval(t, r, oc, od); };
        auto emit_delta = [&](size_t seq, const std::string& md) {
          emit("stream.delta", build_turn_payload("antigravity", seq, md), false, false);
        };
        auto emit_message = [&](size_t seq, const std::string& md) {
          emit("stream.message", build_turn_payload("antigravity", seq, md), true, false);
        };
        auto emit_final = [&](size_t seq, const std::string& md) {
          emit("stream.final", build_turn_payload("antigravity", seq, md), true, true);
        };
        for (int tick = 0; tick < 80; ++tick) {
          std::this_thread::sleep_for(std::chrono::milliseconds(1500));
          MarkPhoneActivity("antigravity", res.session_id);
          bool still_running = IsAntigravityConversationRunning(res.session_id);

          if (PollTurnApprovalStep("antigravity", res.session_id, client_sid, still_running,
                                   &approval_state, remember_a, consume_a, emit)) {
            if (approval_state.wait_ticks < 120) {
              ++approval_state.wait_ticks;
              --tick;
            }
            continue;
          }

          auto pending_q = DetectPendingToolQuestion("antigravity", res.session_id);
          if (pending_q.found) {
            std::string q_sig =
                (pending_q.can_reply_remotely ? "1:" : "0:") + pending_q.data_json;
            RememberPendingQuestion("antigravity", res.session_id, client_sid, q_sig);
            if (q_sig != last_question_sig) {
              last_question_sig = q_sig;
              emitted_new_question = true;
              emit("question.request",
                   "{\"session_id\":\"" + JsonEscape(client_sid) +
                       "\",\"tool\":\"antigravity\",\"runtime_session_id\":\"" +
                       JsonEscape(res.session_id) +
                       "\",\"can_reply_remotely\":" +
                       (pending_q.can_reply_remotely ? "true" : "false") +
                       ",\"data\":" + pending_q.data_json + "}",
                   true, true);
            }
          } else if (!emitted_new_question) {
            std::string prev_csid, prev_q;
            if (ConsumeClearedQuestion("antigravity", res.session_id, &prev_csid, &prev_q)) {
              emit("question.resolved",
                   "{\"session_id\":\"" + JsonEscape(client_sid) +
                       "\",\"tool\":\"antigravity\",\"runtime_session_id\":\"" +
                       JsonEscape(res.session_id) +
                       "\",\"resolved_by\":\"desktop\",\"running\":" +
                       (still_running ? "true" : "false") + "}",
                   true, false);
            }
          }

          auto cur_msgs = ReadToolSession("antigravity", res.session_id, 10000);
          if (!cur_msgs.empty()) last_msgs = std::move(cur_msgs);
          tracker.SyncProgress(last_msgs, still_running, emit_delta, emit_message);
          if (!still_running && tracker.HasAnyReply()) break;
          if (emitted_new_question && tick >= 1) break;
        }
        {
          std::string prev_csid, prev_a;
          if (ConsumeClearedApproval("antigravity", res.session_id, &prev_csid, &prev_a)) {
            emit("approval.resolved",
                 "{\"session_id\":\"" + JsonEscape(client_sid) +
                     "\",\"tool\":\"antigravity\",\"runtime_session_id\":\"" +
                     JsonEscape(res.session_id) + "\",\"approval_id\":\"" +
                     JsonEscape(ExtractJsonStringField(prev_a, "approval_id")) +
                     "\",\"decision\":\"" +
                     JsonEscape(ApprovalResolvedDecision("antigravity", res.session_id)) +
                     "\",\"running\":false}",
                 true, false);
          }
        }
        if (tracker.HasAnyReply() || !emitted_new_question) {
          tracker.EmitFinal(
              last_msgs,
              "Antigravity 已在原会话启动执行，请稍后刷新查看进度",
              emit_message, emit_final);
        }
        SyncWatchAssistantWatermark("antigravity", res.session_id, tracker.TotalAssistantCount(),
                                    tracker.LastAssistantText(), client_sid);
        return;
      }

      if (tool == "dsh" && res.mode == "desktop_live") {
        TurnMessageTracker tracker;
        if (res.session_id == sid) {
          tracker.CaptureBaseline(before_msgs);
        }
        std::vector<SessionMessage> last_msgs;
        int stable_ticks = 0;
        TurnApprovalPollState approval_state;
        auto remember_a = [this](const std::string& t, const std::string& r, const std::string& c,
                                 const std::string& d) { RememberPendingApproval(t, r, c, d); };
        auto consume_a = [this](const std::string& t, const std::string& r, std::string* oc,
                                std::string* od) { return ConsumeClearedApproval(t, r, oc, od); };
        auto emit_delta = [&](size_t seq, const std::string& md) {
          emit("stream.delta", build_turn_payload("dsh", seq, md), false, false);
        };
        auto emit_message = [&](size_t seq, const std::string& md) {
          emit("stream.message", build_turn_payload("dsh", seq, md), true, false);
        };
        auto emit_final = [&](size_t seq, const std::string& md) {
          emit("stream.final", build_turn_payload("dsh", seq, md), true, true);
        };
        for (int tick = 0; tick < 80; ++tick) {
          std::this_thread::sleep_for(std::chrono::milliseconds(1500));
          MarkPhoneActivity("dsh", res.session_id);
          bool still_running = IsToolSessionRunning("dsh", res.session_id);

          if (PollTurnApprovalStep("dsh", res.session_id, client_sid, still_running,
                                   &approval_state, remember_a, consume_a, emit)) {
            stable_ticks = 0;
            if (approval_state.wait_ticks < 120) {
              ++approval_state.wait_ticks;
              --tick;
            }
            continue;
          }

          auto cur_msgs = ReadToolSession("dsh", res.session_id, 10000);
          if (!cur_msgs.empty()) last_msgs = std::move(cur_msgs);
          auto step = tracker.SyncProgress(last_msgs, still_running, emit_delta, emit_message);
          if (step.had_change) {
            stable_ticks = 0;
            if (!still_running) break;
          } else if (step.has_any_reply) {
            ++stable_ticks;
            if (!still_running && stable_ticks >= 1) break;
          } else if (!still_running && tick >= 4) {
            break;
          }
        }
        {
          std::string prev_csid, prev_a;
          if (ConsumeClearedApproval("dsh", res.session_id, &prev_csid, &prev_a)) {
            emit("approval.resolved",
                 "{\"session_id\":\"" + JsonEscape(client_sid) +
                     "\",\"tool\":\"dsh\",\"runtime_session_id\":\"" +
                     JsonEscape(res.session_id) + "\",\"approval_id\":\"" +
                     JsonEscape(ExtractJsonStringField(prev_a, "approval_id")) +
                     "\",\"decision\":\"" +
                     JsonEscape(ApprovalResolvedDecision("dsh", res.session_id)) +
                     "\",\"running\":false}",
                 true, false);
          }
        }
        tracker.EmitFinal(last_msgs, "DSH 桌面端已接收续聊指令", emit_message, emit_final);
        SyncWatchAssistantWatermark("dsh", res.session_id, tracker.TotalAssistantCount(),
                                    tracker.LastAssistantText(), client_sid);
        return;
      }

      if (tool == "codex" && res.mode == "desktop_live") {
        TurnMessageTracker tracker;
        if (res.session_id == sid) {
          tracker.CaptureBaseline(before_msgs);
        }
        std::vector<SessionMessage> last_msgs;
        bool desktop_picked_up = false;
        auto emit_message = [&](size_t seq, const std::string& md) {
          emit("stream.message", build_turn_payload("codex", seq, md), true, false);
        };
        auto emit_final = [&](size_t seq, const std::string& md) {
          emit("stream.final", build_turn_payload("codex", seq, md), true, true);
        };
        for (int tick = 0; tick < 80; ++tick) {
          std::this_thread::sleep_for(std::chrono::milliseconds(1500));
          auto cur_msgs = ReadToolSession("codex", res.session_id, 10000);
          if (!cur_msgs.empty()) last_msgs = std::move(cur_msgs);
          size_t cur_user_count = 0;
          for (const auto& m : last_msgs) {
            if (m.role == "user") ++cur_user_count;
          }
          if (cur_user_count > prev_user_count) {
            desktop_picked_up = true;
          }
          auto step = tracker.SyncProgress(last_msgs, false, nullptr, emit_message);
          if (step.has_any_reply) {
            break;
          }
          if (!desktop_picked_up && tick >= 13) {
            break;
          }
        }
        std::string fallback_md =
            desktop_picked_up
                ? "Codex 桌面端正在处理中，请稍后点击右上角刷新查看完整回复。"
                : "消息已加入 Codex 队列，但桌面端暂未开始处理（请确认 Codex 桌面端已打开，或稍后点击右上角刷新）。";
        tracker.EmitFinal(last_msgs, fallback_md, emit_message, emit_final);
        SyncWatchAssistantWatermark("codex", res.session_id, tracker.TotalAssistantCount(),
                                    tracker.LastAssistantText(), client_sid);
        return;
      }

      emit("stream.final",
           "{\"session_id\":\"" + JsonEscape(client_sid) +
               "\",\"tool\":\"" + JsonEscape(res.tool_id) +
               "\",\"runtime_session_id\":\"" + JsonEscape(res.session_id) +
               "\",\"markdown\":\"" + JsonEscape(CapRelayMarkdown(res.reply_text)) + "\"}",
           true, true);
      if (!res.session_id.empty()) {
        auto synced_msgs = ReadToolSession(res.tool_id, res.session_id, 10000);
        auto assistants = TurnMessageTracker::ExtractAssistantMessages(synced_msgs);
        SyncWatchAssistantWatermark(
            res.tool_id, res.session_id, assistants.size(),
            assistants.empty() ? res.reply_text : assistants.back(), client_sid);
      }
    }).detach();
    return true;
  }

  return false;
}

}  // namespace agent_pocket
