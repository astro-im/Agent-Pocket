#include "dispatcher.hpp"

#include "application/dispatcher_payloads.hpp"
#include "application/turn_approval_watcher.hpp"
#include "infrastructure/os/remote_fs_service.hpp"
#include "shell_util.hpp"
#include "tools.hpp"

#include <chrono>
#include <iostream>
#include <sstream>

namespace agent_pocket {

using namespace dispatcher_detail;

bool ConnectorDispatcher::HandleSessionCommand(const std::string& kind,
                                               const IncomingCustomEvent& ev) {
  if (kind == "sessions.list") {
    std::string req_id = ExtractJsonStringField(ev.custom_data, "req_id");
    if (req_id.empty()) req_id = ExtractJsonStringField(ev.custom_data, "id");
    std::string project_path = ExtractJsonStringField(ev.custom_data, "project_path");
    std::string tool = ExtractJsonStringField(ev.custom_data, "tool");
    if (tool.empty()) tool = "all";
    auto projects = ListToolProjects("all");
    std::string sessions_json =
        project_path.empty()
            ? BuildSessionsJson(projects)
            : BuildProjectSessionsJson(projects, project_path, tool);
    SendReply(owner_user_id_, "sessions.list.ack",
              "{\"req_id\":\"" + JsonEscape(req_id) +
                  "\",\"project_path\":\"" + JsonEscape(project_path) +
                  "\",\"tool\":\"" + JsonEscape(tool) +
                  "\",\"sessions\":" + sessions_json + "}",
              true, false);
    return true;
  }

  if (kind == "session.read") {
    const auto t0 = std::chrono::steady_clock::now();
    std::string client_sid = ExtractJsonStringField(ev.custom_data, "session_id");
    std::string tool = ExtractJsonStringField(ev.custom_data, "tool");
    std::string sid = ExtractJsonStringField(ev.custom_data, "runtime_session_id");
    {
      const int64_t now_ms = std::chrono::duration_cast<std::chrono::milliseconds>(
                                 t0.time_since_epoch())
                                 .count();
      const std::string dedup_key = owner_user_id_ + "|" + client_sid + "|" + tool + "|" + sid;
      std::lock_guard<std::mutex> lk(read_dedup_mu_);
      auto it = last_session_read_ms_.find(dedup_key);
      if (it != last_session_read_ms_.end() && (now_ms - it->second) < 500) {
        std::cout << "[PC perf] session.read deduped tool=" << tool
                  << " sid=" << sid << " dt=" << (now_ms - it->second) << "ms\n"
                  << std::flush;
        return true;
      }
      if (last_session_read_ms_.size() > 256) {
        for (auto mit = last_session_read_ms_.begin(); mit != last_session_read_ms_.end();) {
          if (now_ms - mit->second > 5000) {
            mit = last_session_read_ms_.erase(mit);
          } else {
            ++mit;
          }
        }
      }
      last_session_read_ms_[dedup_key] = now_ms;
    }
    NotifyToolSessionViewed(tool, sid);
    auto msgs = ReadToolSession(tool, sid, 30);
    const auto t1 = std::chrono::steady_clock::now();
    PendingInteraction pending_a;
    PendingInteraction pending_q;
    bool running = false;
    std::string eff_model;
    SessionOptions opts;
    if (!sid.empty()) {
      auto raw_a = DetectPendingToolApproval(tool, sid);
      if (IsValidPendingApproval(tool, sid, raw_a)) {
        if (IsNativeOrHeuristicApproval(raw_a)) {
          pending_a = ConfirmPendingToolApproval(tool, sid, raw_a, 250);
        } else {
          pending_a = std::move(raw_a);
        }
      }
      pending_q = DetectPendingToolQuestion(tool, sid);
      running = !pending_a.found && !pending_q.found && IsToolSessionRunning(tool, sid);
      eff_model = DetectToolSessionModel(tool, sid);
      opts = GetToolSessionOptions(tool, sid);
    }
    std::ostringstream os;
    os << "{\"session_id\":\"" << JsonEscape(client_sid)
       << "\",\"tool\":\"" << JsonEscape(tool)
       << "\",\"runtime_session_id\":\"" << JsonEscape(sid)
       << "\",\"running\":" << (running ? "true" : "false")
       << ",\"has_pending_approval\":" << (pending_a.found ? "true" : "false")
       << ",\"has_pending_question\":" << (pending_q.found ? "true" : "false");
    if (!eff_model.empty()) {
      os << ",\"model\":\"" << JsonEscape(eff_model) << "\"";
    }
    if (!opts.permission_mode.empty()) {
      os << ",\"permission_mode\":\"" << JsonEscape(opts.permission_mode) << "\"";
    }
    os << ",\"messages\":[";
    for (size_t i = 0; i < msgs.size(); ++i) {
      if (i > 0) os << ",";
      os << "{\"role\":\"" << JsonEscape(msgs[i].role) << "\",\"text\":\""
         << JsonEscape(msgs[i].text) << "\"}";
    }
    os << "]}";
    const auto t2 = std::chrono::steady_clock::now();
    const auto read_ms =
        std::chrono::duration_cast<std::chrono::milliseconds>(t1 - t0).count();
    const auto meta_ms =
        std::chrono::duration_cast<std::chrono::milliseconds>(t2 - t1).count();
    const auto total_ms =
        std::chrono::duration_cast<std::chrono::milliseconds>(t2 - t0).count();
    std::cout << "[PC perf] session.read tool=" << tool
              << " msgs=" << msgs.size()
              << " read=" << read_ms << "ms meta=" << meta_ms
              << "ms total=" << total_ms << "ms\n"
              << std::flush;
    SendReply(owner_user_id_, "session.history", os.str(), true, true);

    if (!sid.empty()) {
      if (pending_a.found) {
        RememberPendingApproval(tool, sid, client_sid, pending_a.data_json);
        SendReply(owner_user_id_, "approval.request",
                  "{\"session_id\":\"" + JsonEscape(client_sid) +
                      "\",\"tool\":\"" + JsonEscape(tool) +
                      "\",\"runtime_session_id\":\"" + JsonEscape(sid) +
                      "\",\"can_reply_remotely\":" +
                      (pending_a.can_reply_remotely ? "true" : "false") +
                      ",\"data\":" + pending_a.data_json + "}",
                  true, true);
      } else {
        std::string prev_csid, prev_a;
        if (ConsumeClearedApproval(tool, sid, &prev_csid, &prev_a)) {
          std::string apr_id = ExtractJsonStringField(prev_a, "approval_id");
          SendReply(owner_user_id_, "approval.resolved",
                    "{\"session_id\":\"" + JsonEscape(client_sid.empty() ? prev_csid : client_sid) +
                        "\",\"tool\":\"" + JsonEscape(tool) +
                        "\",\"runtime_session_id\":\"" + JsonEscape(sid) +
                        "\",\"approval_id\":\"" + JsonEscape(apr_id) +
                        "\",\"decision\":\"" +
                        JsonEscape(ApprovalResolvedDecision(tool, sid)) +
                        "\",\"running\":" + (running ? "true" : "false") + "}",
                    true, false);
        }
      }

      if (pending_q.found) {
        std::string q_sig =
            (pending_q.can_reply_remotely ? "1:" : "0:") + pending_q.data_json;
        RememberPendingQuestion(tool, sid, client_sid, q_sig);
        SendReply(owner_user_id_, "question.request",
                  "{\"session_id\":\"" + JsonEscape(client_sid) +
                      "\",\"tool\":\"" + JsonEscape(tool) +
                      "\",\"runtime_session_id\":\"" + JsonEscape(sid) +
                      "\",\"can_reply_remotely\":" +
                      (pending_q.can_reply_remotely ? "true" : "false") +
                      ",\"data\":" + pending_q.data_json + "}",
                  true, true);
      } else {
        std::string prev_csid, prev_q;
        if (ConsumeClearedQuestion(tool, sid, &prev_csid, &prev_q)) {
          SendReply(owner_user_id_, "question.resolved",
                    "{\"session_id\":\"" + JsonEscape(client_sid.empty() ? prev_csid : client_sid) +
                        "\",\"tool\":\"" + JsonEscape(tool) +
                        "\",\"runtime_session_id\":\"" + JsonEscape(sid) +
                        "\",\"resolved_by\":\"desktop\",\"running\":" +
                        (running ? "true" : "false") + "}",
                    true, false);
        }
      }
    }
    return true;
  }

  if (kind == "session.config") {
    std::string client_sid = ExtractJsonStringField(ev.custom_data, "session_id");
    std::string tool = ExtractJsonStringField(ev.custom_data, "tool");
    if (tool.empty()) tool = ExtractJsonStringField(ev.custom_data, "tool_id");
    std::string sid = ExtractJsonStringField(ev.custom_data, "runtime_session_id");
    SessionOptions opts;
    opts.model = ExtractJsonStringField(ev.custom_data, "model");
    opts.permission_mode = ExtractJsonStringField(ev.custom_data, "permission_mode");
    auto res = ConfigureToolSession(tool, sid, opts);
    SessionOptions saved = GetToolSessionOptions(tool, sid);
    SendReply(owner_user_id_, "session.config.ack",
              "{\"session_id\":\"" + JsonEscape(client_sid) +
                  "\",\"tool\":\"" + JsonEscape(tool) +
                  "\",\"runtime_session_id\":\"" + JsonEscape(sid) +
                  "\",\"model\":\"" + JsonEscape(saved.model) +
                  "\",\"permission_mode\":\"" + JsonEscape(saved.permission_mode) +
                  "\",\"ok\":" + (res.ok ? "true" : "false") +
                  ",\"message\":\"" + JsonEscape(res.ok ? res.reply_text : res.error_message) +
                  "\"}",
              true, false);
    return true;
  }

  if (kind == "task.cancel" || kind == "task.stop" || kind == "session.abort") {
    std::string client_sid = ExtractJsonStringField(ev.custom_data, "session_id");
    std::string tool = ExtractJsonStringField(ev.custom_data, "tool");
    if (tool.empty()) tool = ExtractJsonStringField(ev.custom_data, "tool_id");
    std::string sid = ExtractJsonStringField(ev.custom_data, "runtime_session_id");

    // Best-effort: if this session is blocked on a remote approval hook, abort it immediately.
    if (!tool.empty() && !sid.empty()) {
      auto pending_a = DetectPendingToolApproval(tool, sid);
      if (pending_a.found && pending_a.can_reply_remotely) {
        std::string apr_id = ExtractJsonStringField(pending_a.data_json, "approval_id");
        if (!apr_id.empty()) {
          auto res = SubmitToolApprovalDecision(tool, sid, apr_id, "abort", "task.cancel");
          if (res.ok) {
            ConsumeClearedApproval(tool, sid, nullptr, nullptr);
            SendReply(owner_user_id_, "task.cancel.ack",
                      "{\"session_id\":\"" + JsonEscape(client_sid) +
                          "\",\"tool\":\"" + JsonEscape(tool) +
                          "\",\"runtime_session_id\":\"" + JsonEscape(sid) +
                          "\",\"ok\":true,\"mode\":\"approval_abort\","
                          "\"message\":\"已中止电脑端等待审批的任务\"}",
                      true, false);
            return true;
          }
        }
      }
    }

    SendReply(owner_user_id_, "task.cancel.ack",
              "{\"session_id\":\"" + JsonEscape(client_sid) +
                  "\",\"tool\":\"" + JsonEscape(tool) +
                  "\",\"runtime_session_id\":\"" + JsonEscape(sid) +
                  "\",\"ok\":false,\"code\":\"CANCEL_UNSUPPORTED\","
                  "\"message\":\"当前工具暂不支持远程取消正在执行的任务，如需中止请在电脑端手动停止\"}",
              true, false);
    return true;
  }

  if (kind == "approval.decision") {
    std::string client_sid = ExtractJsonStringField(ev.custom_data, "session_id");
    std::string tool = ExtractJsonStringField(ev.custom_data, "tool");
    std::string sid = ExtractJsonStringField(ev.custom_data, "runtime_session_id");
    std::string approval_id = ExtractJsonStringField(ev.custom_data, "approval_id");
    std::string decision = ExtractJsonStringField(ev.custom_data, "decision");
    std::string reason = ExtractJsonStringField(ev.custom_data, "reason");
    if (tool.empty()) tool = "antigravity";

    auto res = SubmitToolApprovalDecision(tool, sid, approval_id, decision, reason);
    if (res.ok) {
      ConsumeClearedApproval(tool, sid, nullptr, nullptr);
    }
    SendReply(owner_user_id_, "approval.ack",
              "{\"session_id\":\"" + JsonEscape(client_sid) +
                  "\",\"tool\":\"" + JsonEscape(tool) +
                  "\",\"runtime_session_id\":\"" + JsonEscape(sid) +
                  "\",\"approval_id\":\"" + JsonEscape(approval_id) +
                  "\",\"decision\":\"" + JsonEscape(decision) +
                  "\",\"ok\":" + (res.ok ? "true" : "false") +
                  ",\"code\":\"" + JsonEscape(res.ok ? "" : res.error_code) +
                  "\",\"mode\":\"" + JsonEscape(res.mode) +
                  "\",\"message\":\"" + JsonEscape(res.ok ? res.reply_text : res.error_message) +
                  "\"}",
              true, false);
    return true;
  }

  if (kind == "cli.exec") {
    std::string client_sid = ExtractJsonStringField(ev.custom_data, "session_id");
    std::string cwd = ExtractJsonStringField(ev.custom_data, "cwd");
    std::string cmd = ExtractJsonStringField(ev.custom_data, "cmd");
    if (cmd.empty()) {
      SendReply(owner_user_id_, "error",
                "{\"session_id\":\"" + JsonEscape(client_sid) + "\",\"code\":\"EMPTY_CMD\"}",
                true, false);
      return false;
    }
    auto r = RunCommand(cmd, cwd, 30000);
    std::string combined = Trim(r.stdout_text + (r.stderr_text.empty() ? "" : "\n" + r.stderr_text));
    SendReply(owner_user_id_, "cli.event",
              "{\"session_id\":\"" + JsonEscape(client_sid) +
              "\",\"status\":\"finished\",\"exit_code\":" + std::to_string(r.exit_code) +
              ",\"timed_out\":" + (r.timed_out ? "true" : "false") +
              ",\"output\":\"" + JsonEscape(combined) + "\"}",
              true, true);
    return true;
  }

  if (kind == "session.update") {
    std::string client_sid = ExtractJsonStringField(ev.custom_data, "session_id");
    std::string tool = ExtractJsonStringField(ev.custom_data, "tool");
    std::string sid = ExtractJsonStringField(ev.custom_data, "runtime_session_id");
    std::string new_title = ExtractJsonStringField(ev.custom_data, "title");
    bool archived = (ev.custom_data.find("\"archived\":true") != std::string::npos);
    auto res = UpdateToolSession(tool, sid, new_title, archived);
    if (!res.ok) {
      SendReply(owner_user_id_, "error",
                "{\"session_id\":\"" + JsonEscape(client_sid) +
                    "\",\"code\":\"" + JsonEscape(res.error_code) +
                    "\",\"message\":\"" + JsonEscape(res.error_message) + "\"}",
                true, true);
      return false;
    }
    SendReply(owner_user_id_, "session.updated",
              "{\"ok\":true,\"session_id\":\"" + JsonEscape(client_sid) +
                  "\",\"tool\":\"" + JsonEscape(tool) +
                  "\",\"runtime_session_id\":\"" + JsonEscape(sid) +
                  "\",\"title\":\"" + JsonEscape(new_title) +
                  "\",\"archived\":" + (archived ? "true" : "false") + "}",
              true, true);
    return true;
  }

  if (kind == "session.delete") {
    std::string client_sid = ExtractJsonStringField(ev.custom_data, "session_id");
    std::string tool = ExtractJsonStringField(ev.custom_data, "tool");
    std::string sid = ExtractJsonStringField(ev.custom_data, "runtime_session_id");
    auto res = DeleteToolSession(tool, sid);
    if (!res.ok) {
      SendReply(owner_user_id_, "error",
                "{\"session_id\":\"" + JsonEscape(client_sid) +
                    "\",\"code\":\"" + JsonEscape(res.error_code) +
                    "\",\"message\":\"" + JsonEscape(res.error_message) + "\"}",
                true, true);
      return false;
    }
    SendReply(owner_user_id_, "session.deleted",
              "{\"ok\":true,\"session_id\":\"" + JsonEscape(client_sid) +
                  "\",\"tool\":\"" + JsonEscape(tool) +
                  "\",\"runtime_session_id\":\"" + JsonEscape(sid) +
                  "\",\"mode\":\"" + JsonEscape(res.mode) + "\"}",
              true, true);
    return true;
  }

  if (kind == "fs.read") {
    std::string req_id = ExtractJsonStringField(ev.custom_data, "id");
    std::string req_path = ExtractJsonStringField(ev.custom_data, "path");
    std::string cwd = ExtractJsonStringField(ev.custom_data, "cwd");
    SendReply(owner_user_id_, "fs.file", BuildFsReadPayload(req_id, req_path, cwd), false, false);
    return true;
  }

  if (kind == "fs.list" || kind == "fs.mkdir") {
    std::string req_id = ExtractJsonStringField(ev.custom_data, "id");
    std::string req_path = ExtractJsonStringField(ev.custom_data, "path");
    SendReply(owner_user_id_, "fs.entries",
              BuildFsEntriesPayload(req_id, req_path, kind == "fs.mkdir"), false, true);
    return true;
  }

  return false;
}

}  // namespace agent_pocket
