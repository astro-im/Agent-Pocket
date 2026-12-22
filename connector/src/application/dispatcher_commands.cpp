#include "dispatcher.hpp"

#include "application/dispatcher_payloads.hpp"
#include "shell_util.hpp"
#include "tools.hpp"

#include <algorithm>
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

bool ConnectorDispatcher::HandleSessionCommand(const std::string& kind,
                                               const IncomingCustomEvent& ev) {
  if (kind == "session.read") {
    std::string client_sid = ExtractJsonStringField(ev.custom_data, "session_id");
    std::string tool = ExtractJsonStringField(ev.custom_data, "tool");
    std::string sid = ExtractJsonStringField(ev.custom_data, "runtime_session_id");
    auto msgs = ReadToolSession(tool, sid, 30);
    PendingInteraction pending_a;
    PendingInteraction pending_q;
    if (!sid.empty()) {
      pending_a = DetectPendingToolApproval(tool, sid);
      pending_q = DetectPendingToolQuestion(tool, sid);
    }
    std::ostringstream os;
    os << "{\"session_id\":\"" << JsonEscape(client_sid)
       << "\",\"tool\":\"" << JsonEscape(tool)
       << "\",\"runtime_session_id\":\"" << JsonEscape(sid)
       << "\",\"has_pending_approval\":" << (pending_a.found ? "true" : "false")
       << ",\"has_pending_question\":" << (pending_q.found ? "true" : "false")
       << ",\"messages\":[";
    for (size_t i = 0; i < msgs.size(); ++i) {
      if (i > 0) os << ",";
      os << "{\"role\":\"" << JsonEscape(msgs[i].role) << "\",\"text\":\""
         << JsonEscape(msgs[i].text) << "\"}";
    }
    os << "]}";
    SendReply(owner_user_id_, "session.history", os.str(), true, true);

    if (!sid.empty()) {
      if (pending_a.found) {
        SendReply(owner_user_id_, "approval.request",
                  "{\"session_id\":\"" + JsonEscape(client_sid) +
                      "\",\"tool\":\"" + JsonEscape(tool) +
                      "\",\"runtime_session_id\":\"" + JsonEscape(sid) +
                      "\",\"can_reply_remotely\":" +
                      (pending_a.can_reply_remotely ? "true" : "false") +
                      ",\"data\":" + pending_a.data_json + "}",
                  true, true);
      }

      if (pending_q.found) {
        SendReply(owner_user_id_, "question.request",
                  "{\"session_id\":\"" + JsonEscape(client_sid) +
                      "\",\"tool\":\"" + JsonEscape(tool) +
                      "\",\"runtime_session_id\":\"" + JsonEscape(sid) +
                      "\",\"can_reply_remotely\":" +
                      (pending_q.can_reply_remotely ? "true" : "false") +
                      ",\"data\":" + pending_q.data_json + "}",
                  true, true);
      }
    }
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
    SendReply(owner_user_id_, "approval.ack",
              "{\"session_id\":\"" + JsonEscape(client_sid) +
                  "\",\"tool\":\"" + JsonEscape(tool) +
                  "\",\"runtime_session_id\":\"" + JsonEscape(sid) +
                  "\",\"approval_id\":\"" + JsonEscape(approval_id) +
                  "\",\"decision\":\"" + JsonEscape(decision) +
                  "\",\"ok\":" + (res.ok ? "true" : "false") +
                  ",\"mode\":\"" + JsonEscape(res.mode) +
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
                  "\",\"runtime_session_id\":\"" + JsonEscape(sid) + "\"}",
              true, true);
    return true;
  }

  if (kind == "fs.list" || kind == "fs.mkdir") {
    std::string req_id = ExtractJsonStringField(ev.custom_data, "id");
    std::string req_path = ExtractJsonStringField(ev.custom_data, "path");
    std::string home = HomeDir();
    std::error_code ec;

    if (kind == "fs.mkdir" && !req_path.empty()) {
      fs::create_directories(fs::path(req_path), ec);
    }

    fs::path target;
    bool list_win_roots = false;
#ifdef _WIN32
    if (req_path == "__roots__") {
      list_win_roots = true;
    }
#endif
    if (!list_win_roots) {
      if (req_path.empty()) {
        fs::path ws = fs::path(home) / "workspace";
        target = fs::is_directory(ws, ec) ? ws : fs::path(home);
      } else if (req_path == "~") {
        target = fs::path(home);
      } else if (req_path.rfind("~/", 0) == 0 || req_path.rfind("~\\", 0) == 0) {
        target = fs::path(home) / req_path.substr(2);
      } else {
        target = fs::path(req_path);
      }
      if (!fs::is_directory(target, ec)) {
        target = fs::path(home);
      }
      target = fs::weakly_canonical(target, ec);
    }

    struct DirItem {
      std::string name;
      std::string path;
    };
    std::vector<DirItem> dirs;
    std::string cur_path;
    std::string parent_path;

    if (list_win_roots) {
      cur_path = "__roots__";
      parent_path = "";
#ifdef _WIN32
      for (char c = 'C'; c <= 'Z'; ++c) {
        std::string drv = std::string(1, c) + ":\\";
        if (fs::exists(fs::path(drv), ec)) {
          dirs.push_back({drv, drv});
        }
      }
#endif
    } else {
      cur_path = target.string();
      fs::path par = target.parent_path();
      if (!par.empty() && par != target) {
        parent_path = par.string();
      } else {
#ifdef _WIN32
        parent_path = "__roots__";
#else
        parent_path = "";
#endif
      }
      for (const auto& entry : fs::directory_iterator(
               target, fs::directory_options::skip_permission_denied, ec)) {
        if (!entry.is_directory(ec)) continue;
        std::string name = entry.path().filename().string();
        if (name.empty() || name[0] == '.') continue;
        dirs.push_back({name, entry.path().string()});
      }
      std::sort(dirs.begin(), dirs.end(),
                [](const DirItem& a, const DirItem& b) { return a.name < b.name; });
      if (dirs.size() > 80) dirs.resize(80);
    }

    std::ostringstream os;
    os << "{\"req_id\":\"" << JsonEscape(req_id)
       << "\",\"os\":\"" << HostOs()
       << "\",\"sep\":\"" << JsonEscape(PathSep())
       << "\",\"home\":\"" << JsonEscape(home)
       << "\",\"path\":\"" << JsonEscape(cur_path)
       << "\",\"parent\":\"" << JsonEscape(parent_path)
       << "\",\"dirs\":[";
    for (size_t i = 0; i < dirs.size(); ++i) {
      if (i > 0) os << ",";
      os << "{\"name\":\"" << JsonEscape(dirs[i].name)
         << "\",\"path\":\"" << JsonEscape(dirs[i].path) << "\"}";
    }
    os << "]}";
    SendReply(owner_user_id_, "fs.entries", os.str(), false, true);
    return true;
  }

  return false;
}

}  // namespace agent_pocket
