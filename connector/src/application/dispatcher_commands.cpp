#include "dispatcher.hpp"

#include "application/dispatcher_payloads.hpp"
#include "application/turn_approval_watcher.hpp"
#include "infrastructure/os/image_preview_util.hpp"
#include "infrastructure/storage/jsonl_mirror_store.hpp"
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

namespace {

std::string UrlDecodePath(const std::string& in) {
  std::string out;
  out.reserve(in.size());
  for (size_t i = 0; i < in.size(); ++i) {
    if (in[i] == '%' && i + 2 < in.size()) {
      auto hex = [](char c) -> int {
        if (c >= '0' && c <= '9') return c - '0';
        if (c >= 'a' && c <= 'f') return c - 'a' + 10;
        if (c >= 'A' && c <= 'F') return c - 'A' + 10;
        return -1;
      };
      int hi = hex(in[i + 1]);
      int lo = hex(in[i + 2]);
      if (hi >= 0 && lo >= 0) {
        out.push_back(static_cast<char>((hi << 4) | lo));
        i += 2;
        continue;
      }
    }
    out.push_back(in[i]);
  }
  return out;
}

fs::path ResolveRequestedFilePath(std::string raw_path, const std::string& cwd) {
  raw_path = Trim(raw_path);
  if (raw_path.rfind("file://", 0) == 0) raw_path = raw_path.substr(7);
  size_t hash_pos = raw_path.find('#');
  if (hash_pos != std::string::npos) raw_path = raw_path.substr(0, hash_pos);
  raw_path = UrlDecodePath(raw_path);
  std::string home = HomeDir();
  if (raw_path.rfind("~/", 0) == 0 || raw_path.rfind("~\\", 0) == 0) {
    return fs::path(home) / raw_path.substr(2);
  }
  fs::path p(raw_path);
  if (p.is_relative() && !cwd.empty()) {
    return fs::path(cwd) / p;
  }
  return p;
}

std::string BuildFsReadPayload(const std::string& req_id,
                               const std::string& raw_path,
                               const std::string& cwd) {
  std::error_code ec;
  fs::path target = ResolveRequestedFilePath(raw_path, cwd);
  fs::path canonical = fs::weakly_canonical(target, ec);
  if (!ec && !canonical.empty()) target = canonical;

  if (raw_path.empty() || !fs::exists(target, ec)) {
    return "{\"req_id\":\"" + JsonEscape(req_id) + "\",\"ok\":false,\"path\":\"" +
           JsonEscape(target.string()) + "\",\"error\":\"文件不存在或已被移动\"}";
  }
  if (!fs::is_regular_file(target, ec)) {
    return "{\"req_id\":\"" + JsonEscape(req_id) + "\",\"ok\":false,\"path\":\"" +
           JsonEscape(target.string()) + "\",\"error\":\"目标路径不是普通文件\"}";
  }
  auto size_bytes = fs::file_size(target, ec);

  if (!DetectImageMimeType(target).empty()) {
    auto img = BuildImagePreviewData(target, ec ? 0 : size_bytes);
    if (img.ok) {
      std::ostringstream os;
      os << "{\"req_id\":\"" << JsonEscape(req_id) << "\",\"ok\":true,\"path\":\""
         << JsonEscape(target.string()) << "\",\"name\":\"" << JsonEscape(target.filename().string())
         << "\",\"size_bytes\":" << (ec ? 0 : size_bytes)
         << ",\"truncated\":false,\"is_binary\":true"
         << ",\"mime\":\"" << JsonEscape(img.mime) << "\""
         << ",\"preview_compressed\":" << (img.compressed ? "true" : "false")
         << ",\"content_base64\":\"" << img.base64 << "\""
         << ",\"content\":\"\"}";
      return os.str();
    }
  }

  std::ifstream in(target, std::ios::binary);
  if (!in.is_open()) {
    return "{\"req_id\":\"" + JsonEscape(req_id) + "\",\"ok\":false,\"path\":\"" +
           JsonEscape(target.string()) + "\",\"error\":\"无法读取文件（权限不足）\"}";
  }
  constexpr size_t kMaxBytes = 40 * 1024;
  std::string buf(kMaxBytes, '\0');
  in.read(buf.data(), static_cast<std::streamsize>(kMaxBytes));
  std::streamsize got = in.gcount();
  buf.resize(got > 0 ? static_cast<size_t>(got) : 0);
  bool truncated = !ec && size_bytes > buf.size();

  size_t probe_len = std::min<size_t>(buf.size(), 1024);
  bool is_binary = buf.substr(0, probe_len).find('\0') != std::string::npos;
  std::string content = is_binary ? "" : JsonlMirrorStore::TruncateUtf8Safe(buf, kMaxBytes);

  std::ostringstream os;
  os << "{\"req_id\":\"" << JsonEscape(req_id) << "\",\"ok\":true,\"path\":\""
     << JsonEscape(target.string()) << "\",\"name\":\"" << JsonEscape(target.filename().string())
     << "\",\"size_bytes\":" << (ec ? buf.size() : size_bytes)
     << ",\"truncated\":" << (truncated ? "true" : "false")
     << ",\"is_binary\":" << (is_binary ? "true" : "false")
     << ",\"content\":\"" << JsonEscape(content) << "\"}";
  return os.str();
}

}  // namespace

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
        if (IsNativeOrHeuristicApproval(raw_a) || IsSessionAutoPermission(tool, sid)) {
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
        RememberPendingQuestion(tool, sid, client_sid, pending_q.data_json);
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
