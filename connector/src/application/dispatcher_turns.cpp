#include "dispatcher.hpp"

#include "application/attachment_resolver.hpp"
#include "application/dispatcher_payloads.hpp"
#include "application/turn_approval_watcher.hpp"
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

    std::thread([this, ev, client_sid, tool, cwd, project_id, prompt, title, options, emit]() {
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
      if (is_streaming_cli) {
        // Long-running stream-json CLI turns: ack immediately, then stream accumulated text.
        emit("task.ack",
             "{\"ok\":true,\"session_id\":\"" + JsonEscape(client_sid) +
                 "\",\"tool\":\"" + JsonEscape(tool) +
                 "\",\"mode\":\"summary_handoff\",\"status\":\"running\","
                 "\"runtime_session_id\":\"\"}",
             true, false);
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
                   "\",\"markdown\":\"" + JsonEscape(md) + "\"}",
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

      if (!is_streaming_cli) {  // streaming CLI tools already acked before the synchronous run
        emit("task.ack",
             "{\"ok\":true,\"session_id\":\"" + JsonEscape(client_sid) +
                 "\",\"tool\":\"" + JsonEscape(res.tool_id) +
                 "\",\"mode\":\"" + JsonEscape(res.mode) +
                 "\",\"status\":\"running\",\"runtime_session_id\":\"" +
                 JsonEscape(res.session_id) + "\"}",
             true, false);
      }

      // For async desktop_live tools (Antigravity & DSH bridge), poll & stream real assistant reply.
      if (tool == "antigravity" || (tool == "dsh" && res.mode == "desktop_live")) {
        std::string last_text;
        std::string last_question_sig;
        std::string last_approval_sig;
        int stable_ticks = 0;
        int approval_wait_ticks = 0;
        for (int tick = 0; tick < 80; ++tick) {
          std::this_thread::sleep_for(std::chrono::milliseconds(1500));

          bool still_running = false;
          if (tool == "antigravity") {
            MarkPhoneActivity("antigravity", res.session_id);
            still_running = IsAntigravityConversationRunning(res.session_id);
          }

          auto pending_a = DetectPendingToolApproval(tool, res.session_id);
          if (pending_a.found) {
            RememberPendingApproval(tool, res.session_id, client_sid, pending_a.data_json);
            if (pending_a.data_json != last_approval_sig) {
              last_approval_sig = pending_a.data_json;
              emit("approval.request",
                   "{\"session_id\":\"" + JsonEscape(client_sid) +
                       "\",\"tool\":\"" + JsonEscape(tool) +
                       "\",\"runtime_session_id\":\"" + JsonEscape(res.session_id) +
                       "\",\"can_reply_remotely\":" +
                       (pending_a.can_reply_remotely ? "true" : "false") +
                       ",\"data\":" + pending_a.data_json + "}",
                   true, true);
            }
            stable_ticks = 0;
            if (approval_wait_ticks < 120) {
              ++approval_wait_ticks;
              --tick;
            }
            continue;
          }
          last_approval_sig.clear();
          {
            std::string prev_csid, prev_a;
            if (ConsumeClearedApproval(tool, res.session_id, &prev_csid, &prev_a)) {
              emit("approval.resolved",
                   "{\"session_id\":\"" + JsonEscape(client_sid) +
                       "\",\"tool\":\"" + JsonEscape(tool) +
                       "\",\"runtime_session_id\":\"" + JsonEscape(res.session_id) +
                       "\",\"approval_id\":\"" +
                       JsonEscape(ExtractJsonStringField(prev_a, "approval_id")) +
                       "\",\"decision\":\"handled_on_desktop\",\"running\":" +
                       (still_running ? "true" : "false") + "}",
                   true, false);
            }
          }

          auto pending_q = DetectPendingToolQuestion(tool, res.session_id);
          if (pending_q.found) {
            RememberPendingQuestion(tool, res.session_id, client_sid, pending_q.data_json);
            if (pending_q.data_json != last_question_sig) {
              last_question_sig = pending_q.data_json;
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

          auto msgs = ReadToolSession(tool, res.session_id, 6);
          std::string latest_assistant;
          for (auto it = msgs.rbegin(); it != msgs.rend(); ++it) {
            if (it->role == "assistant" && !it->text.empty()) {
              latest_assistant = it->text;
              break;
            }
          }

          if (!latest_assistant.empty() && latest_assistant != last_text) {
            last_text = latest_assistant;
            stable_ticks = 0;
            // Only emit stream.delta while still running; if already idle, break and emit stream.final once.
            if (tool == "antigravity" && !still_running) {
              break;
            }
            emit("stream.delta",
                 "{\"session_id\":\"" + JsonEscape(client_sid) +
                     "\",\"tool\":\"" + JsonEscape(tool) +
                     "\",\"runtime_session_id\":\"" + JsonEscape(res.session_id) +
                     "\",\"markdown\":\"" + JsonEscape(last_text) + "\"}",
                 false, false);
          } else if (!last_text.empty()) {
            ++stable_ticks;
          }

          if (tool == "antigravity") {
            if (!still_running && !last_text.empty()) break;
            if (!still_running && tick >= 2) break;
          } else {
            // DSH desktop bridge: finish once assistant text stabilizes for ~3s
            if (!last_text.empty() && stable_ticks >= 2) break;
          }
        }

        std::string final_md = last_text.empty()
                                   ? "任务已在桌面端启动，暂未读取到最终文本（可在桌面端查看实时过程）"
                                   : last_text;
        emit("stream.final",
             "{\"session_id\":\"" + JsonEscape(client_sid) +
                 "\",\"tool\":\"" + JsonEscape(tool) +
                 "\",\"runtime_session_id\":\"" + JsonEscape(res.session_id) +
                 "\",\"markdown\":\"" + JsonEscape(final_md) + "\"}",
             true, true);
        return;
      }

      emit("stream.final",
           "{\"session_id\":\"" + JsonEscape(client_sid) +
               "\",\"tool\":\"" + JsonEscape(res.tool_id) +
               "\",\"runtime_session_id\":\"" + JsonEscape(res.session_id) +
               "\",\"markdown\":\"" + JsonEscape(res.reply_text) + "\"}",
           true, true);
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
      // Snapshot previous messages before sending so we detect the new turn's reply.
      std::string prev_assistant;
      size_t prev_assistant_count = 0;
      size_t prev_user_count = 0;
      std::string prev_question_sig;
      if (tool == "dsh" || tool == "antigravity" || tool == "codex") {
        auto before = ReadToolSession(tool, sid, 10000);
        for (const auto& m : before) {
          if (m.role == "assistant") {
            ++prev_assistant_count;
            prev_assistant = m.text;
          } else if (m.role == "user") {
            ++prev_user_count;
          }
        }
        if (tool == "antigravity" || tool == "codex") {
          auto before_q = DetectPendingToolQuestion(tool, sid);
          if (before_q.found) prev_question_sig = before_q.data_json;
        }
      }

      ToolProgressFn on_progress = nullptr;
      const bool is_streaming_cli = IsStreamingCliTool(tool);
      if (is_streaming_cli) {
        // stream-json CLI turns run synchronously and can take minutes:
        // ack right away so the phone knows the PC accepted it, then stream progress.
        emit("task.ack",
             "{\"ok\":true,\"session_id\":\"" + JsonEscape(client_sid) +
                 "\",\"tool\":\"" + JsonEscape(tool) +
                 "\",\"mode\":\"summary_handoff\",\"status\":\"running\","
                 "\"runtime_session_id\":\"" + JsonEscape(sid) + "\"}",
             true, false);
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
                   "\",\"markdown\":\"" + JsonEscape(md) + "\"}",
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

      if (!is_streaming_cli) {
        emit("task.ack",
             "{\"ok\":true,\"session_id\":\"" + JsonEscape(client_sid) +
                 "\",\"tool\":\"" + JsonEscape(res.tool_id) +
                 "\",\"mode\":\"" + JsonEscape(res.mode) +
                 "\",\"status\":\"running\",\"runtime_session_id\":\"" +
                 JsonEscape(res.session_id) + "\"}",
             true, false);
      }

      if (tool == "antigravity") {
        std::string last_text;
        std::string last_question_sig =
            (res.session_id == sid) ? prev_question_sig : std::string();
        bool emitted_new_question = false;
        std::string last_approval_sig;
        int approval_wait_ticks = 0;
        bool is_in_session = (res.mode == "hook_live_question" || res.mode == "sidecar_live");
        for (int tick = 0; tick < 80; ++tick) {
          std::this_thread::sleep_for(std::chrono::milliseconds(1500));
          MarkPhoneActivity("antigravity", res.session_id);
          bool still_running = IsAntigravityConversationRunning(res.session_id);

          auto pending_a = DetectPendingToolApproval("antigravity", res.session_id);
          if (pending_a.found) {
            RememberPendingApproval("antigravity", res.session_id, client_sid, pending_a.data_json);
            if (pending_a.data_json != last_approval_sig) {
              last_approval_sig = pending_a.data_json;
              emit("approval.request",
                   "{\"session_id\":\"" + JsonEscape(client_sid) +
                       "\",\"tool\":\"antigravity\",\"runtime_session_id\":\"" +
                       JsonEscape(res.session_id) +
                       "\",\"can_reply_remotely\":" +
                       (pending_a.can_reply_remotely ? "true" : "false") +
                       ",\"data\":" + pending_a.data_json + "}",
                   true, true);
            }
            if (approval_wait_ticks < 120) {
              ++approval_wait_ticks;
              --tick;
            }
            continue;
          }
          last_approval_sig.clear();
          {
            std::string prev_csid, prev_a;
            if (ConsumeClearedApproval("antigravity", res.session_id, &prev_csid, &prev_a)) {
              emit("approval.resolved",
                   "{\"session_id\":\"" + JsonEscape(client_sid) +
                       "\",\"tool\":\"antigravity\",\"runtime_session_id\":\"" +
                       JsonEscape(res.session_id) + "\",\"approval_id\":\"" +
                       JsonEscape(ExtractJsonStringField(prev_a, "approval_id")) +
                       "\",\"decision\":\"handled_on_desktop\",\"running\":" +
                       (still_running ? "true" : "false") + "}",
                   true, false);
            }
          }

          auto pending_q = DetectPendingToolQuestion("antigravity", res.session_id);
          if (pending_q.found) {
            RememberPendingQuestion("antigravity", res.session_id, client_sid, pending_q.data_json);
            if (pending_q.data_json != last_question_sig) {
              last_question_sig = pending_q.data_json;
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

          auto msgs = ReadToolSession("antigravity", res.session_id, 10000);
          std::string latest_assistant;
          size_t cur_assistant_count = 0;
          for (const auto& m : msgs) {
            if (m.role == "assistant" && !m.text.empty()) {
              ++cur_assistant_count;
              latest_assistant = m.text;
            }
          }
          bool is_new_reply = !latest_assistant.empty() &&
                              (!is_in_session ||
                               cur_assistant_count > prev_assistant_count ||
                               latest_assistant != prev_assistant);
          if (is_new_reply && latest_assistant != last_text) {
            last_text = latest_assistant;
            if (still_running) {
              emit("stream.delta",
                   "{\"session_id\":\"" + JsonEscape(client_sid) +
                       "\",\"tool\":\"antigravity\",\"runtime_session_id\":\"" +
                       JsonEscape(res.session_id) + "\",\"markdown\":\"" +
                       JsonEscape(last_text) + "\"}",
                   false, false);
            }
          }
          if (!still_running && !last_text.empty()) break;
          if (emitted_new_question && tick >= 1) break;
        }
        if (!last_text.empty() || !emitted_new_question) {
          std::string final_md =
              last_text.empty()
                  ? "Antigravity 已在原会话启动执行，请稍后刷新查看进度"
                  : last_text;
          emit("stream.final",
               "{\"session_id\":\"" + JsonEscape(client_sid) +
                   "\",\"tool\":\"antigravity\",\"runtime_session_id\":\"" +
                   JsonEscape(res.session_id) + "\",\"markdown\":\"" +
                   JsonEscape(final_md) + "\"}",
               true, true);
        }
        return;
      }

      if (tool == "dsh" && res.mode == "desktop_live") {
        std::string last_text;
        int stable_ticks = 0;
        for (int tick = 0; tick < 80; ++tick) {
          std::this_thread::sleep_for(std::chrono::milliseconds(1500));
          auto msgs = ReadToolSession("dsh", res.session_id, 10000);
          std::string latest;
          size_t cur_assistant_count = 0;
          for (const auto& m : msgs) {
            if (m.role == "assistant" && !m.text.empty()) {
              ++cur_assistant_count;
              latest = m.text;
            }
          }
          bool has_new_reply = !latest.empty() &&
                               (cur_assistant_count > prev_assistant_count ||
                                latest != prev_assistant);
          if (has_new_reply) {
            if (latest != last_text) {
              last_text = latest;
              stable_ticks = 0;
              emit("stream.delta",
                   "{\"session_id\":\"" + JsonEscape(client_sid) +
                       "\",\"tool\":\"dsh\",\"runtime_session_id\":\"" +
                       JsonEscape(res.session_id) + "\",\"markdown\":\"" +
                       JsonEscape(last_text) + "\"}",
                   false, false);
            } else {
              ++stable_ticks;
              if (stable_ticks >= 2) break;
            }
          }
        }
        emit("stream.final",
             "{\"session_id\":\"" + JsonEscape(client_sid) +
                 "\",\"tool\":\"dsh\",\"runtime_session_id\":\"" +
                 JsonEscape(res.session_id) + "\",\"markdown\":\"" +
                 JsonEscape(last_text.empty() ? "DSH 桌面端已接收续聊指令" : last_text) + "\"}",
             true, true);
        return;
      }

      if (tool == "codex" && res.mode == "desktop_live") {
        std::string last_text;
        bool desktop_picked_up = false;
        for (int tick = 0; tick < 80; ++tick) {
          std::this_thread::sleep_for(std::chrono::milliseconds(1500));
          auto msgs = ReadToolSession("codex", res.session_id, 10000);
          std::string latest;
          size_t cur_assistant_count = 0;
          size_t cur_user_count = 0;
          for (const auto& m : msgs) {
            if (m.role == "assistant") {
              ++cur_assistant_count;
              if (!m.text.empty()) latest = m.text;
            } else if (m.role == "user") {
              ++cur_user_count;
            }
          }
          if (cur_user_count > prev_user_count) {
            desktop_picked_up = true;
          }
          if (!latest.empty() &&
              (cur_assistant_count > prev_assistant_count || latest != prev_assistant)) {
            last_text = latest;
            break;
          }
          if (!desktop_picked_up && tick >= 13) {
            break;
          }
        }
        std::string final_md = last_text;
        if (final_md.empty()) {
          final_md = desktop_picked_up
                         ? "Codex 桌面端正在处理中，请稍后点击右上角刷新查看完整回复。"
                         : "消息已加入 Codex 队列，但桌面端暂未开始处理（请确认 Codex 桌面端已打开，或稍后点击右上角刷新）。";
        }
        emit("stream.final",
             "{\"session_id\":\"" + JsonEscape(client_sid) +
                 "\",\"tool\":\"codex\",\"runtime_session_id\":\"" +
                 JsonEscape(res.session_id) + "\",\"markdown\":\"" +
                 JsonEscape(final_md) + "\"}",
             true, true);
        return;
      }

      emit("stream.final",
           "{\"session_id\":\"" + JsonEscape(client_sid) +
               "\",\"tool\":\"" + JsonEscape(res.tool_id) +
               "\",\"runtime_session_id\":\"" + JsonEscape(res.session_id) +
               "\",\"markdown\":\"" + JsonEscape(res.reply_text) + "\"}",
           true, true);
    }).detach();
    return true;
  }

  return false;
}

}  // namespace agent_pocket
