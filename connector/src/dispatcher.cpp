#include "dispatcher.hpp"

#include "shell_util.hpp"
#include "tools.hpp"

#include <algorithm>
#include <chrono>
#include <filesystem>
#include <fstream>
#include <sstream>
#include <thread>

namespace fs = std::filesystem;

namespace agent_pocket {

namespace {

int64_t NowSec() {
  return std::chrono::duration_cast<std::chrono::seconds>(
             std::chrono::system_clock::now().time_since_epoch())
      .count();
}

int64_t NowMs() {
  return std::chrono::duration_cast<std::chrono::milliseconds>(
             std::chrono::system_clock::now().time_since_epoch())
      .count();
}

std::string HostOs() {
#ifdef _WIN32
  return "windows";
#elif defined(__APPLE__)
  return "macos";
#else
  return "linux";
#endif
}

std::string PathSep() {
#ifdef _WIN32
  return "\\";
#else
  return "/";
#endif
}

std::string HostName() {
  return GetHostName();
}

#ifndef AGENT_POCKET_VERSION
#define AGENT_POCKET_VERSION "0.2.0"
#endif
#ifndef AGENT_POCKET_GIT_SHA
#define AGENT_POCKET_GIT_SHA "dev"
#endif
#ifndef AGENT_POCKET_REPO_DIR
#define AGENT_POCKET_REPO_DIR ""
#endif

std::string BuildVersionFieldsJson() {
  static std::mutex mu;
  static int64_t last_check_sec = 0;
  static std::string cached_latest;

  std::string local_sha = AGENT_POCKET_GIT_SHA;
  std::string latest_sha;
  {
    std::lock_guard<std::mutex> lk(mu);
    int64_t now = NowSec();
    if (now - last_check_sec > 600 || cached_latest.empty()) {
      last_check_sec = now;
      auto r = RunCommand(
          "git ls-remote https://github.com/astro-im/Agent-Pocket.git HEAD 2>/dev/null",
          "", 4000);
      std::string out = Trim(r.stdout_text);
      if (out.size() >= 7) {
        cached_latest = out.substr(0, 7);
      }
    }
    latest_sha = cached_latest;
  }

  bool has_update = (!latest_sha.empty() && local_sha != "dev" && latest_sha != local_sha);
  return "\"os\":\"" + HostOs() +
         "\",\"connector_version\":\"" + std::string(AGENT_POCKET_VERSION) +
         "\",\"connector_commit\":\"" + JsonEscape(local_sha) +
         "\",\"latest_commit\":\"" + JsonEscape(latest_sha) +
         "\",\"update_available\":" + (has_update ? "true" : "false");
}

std::string BuildToolsJson() {
  auto results = RunFourToolDoctor();
  std::ostringstream os;
  os << "[";
  for (size_t i = 0; i < results.size(); ++i) {
    if (i > 0) os << ",";
    const auto& t = results[i];
    const char* st = (t.state == ToolState::kReady) ? "ready"
                     : (t.state == ToolState::kNeedsSetup ? "needs_setup" : "not_installed");
    os << "{\"id\":\"" << JsonEscape(t.id) << "\","
       << "\"name\":\"" << JsonEscape(t.display_name) << "\","
       << "\"state\":\"" << st << "\","
       << "\"mode\":\"" << JsonEscape(t.mode) << "\","
       << "\"session_count\":" << t.session_count << ","
       << "\"detail\":\"" << JsonEscape(t.detail) << "\","
       << "\"fix_hint\":\"" << JsonEscape(t.fix_hint) << "\"}";
  }
  os << "]";
  return os.str();
}

std::string BuildProjectsJson(const std::vector<ProjectSummary>& projects) {
  std::ostringstream os;
  os << "[";
  for (size_t i = 0; i < projects.size(); ++i) {
    if (i > 0) os << ",";
    const auto& p = projects[i];
    os << "{\"tool_id\":\"" << JsonEscape(p.tool_id) << "\","
       << "\"id\":\"" << JsonEscape(p.id) << "\","
       << "\"name\":\"" << JsonEscape(p.name) << "\","
       << "\"path\":\"" << JsonEscape(p.path) << "\"}";
  }
  os << "]";
  return os.str();
}

std::string BuildSessionsJson(const std::vector<ProjectSummary>& projects) {
  auto sessions = ListToolSessions("all", 6);
  std::ostringstream os;
  os << "[";
  for (size_t i = 0; i < sessions.size(); ++i) {
    if (i > 0) os << ",";
    const auto& s = sessions[i];
    std::string proj_name = s.project_path;
    std::string proj_path = s.project_path;
    for (const auto& p : projects) {
      if (p.tool_id == s.tool_id &&
          (p.id == s.project_path || p.path == s.project_path ||
           (!p.name.empty() && s.project_path.find(p.name) != std::string::npos))) {
        proj_name = p.name;
        if (!p.path.empty()) proj_path = p.path;
        break;
      }
    }
    if (proj_name == "outside-of-project") proj_name = "未归属项目";
    std::string custom_title = GetCustomSessionTitle(s.tool_id, s.session_id);
    std::string eff_title = custom_title.empty() ? s.title : custom_title;
    os << "{\"tool_id\":\"" << JsonEscape(s.tool_id) << "\","
       << "\"runtime_session_id\":\"" << JsonEscape(s.session_id) << "\","
       << "\"title\":\"" << JsonEscape(eff_title) << "\","
       << "\"project_name\":\"" << JsonEscape(proj_name) << "\","
       << "\"project_path\":\"" << JsonEscape(proj_path) << "\","
       << "\"updated_at\":\"" << JsonEscape(s.updated_at) << "\","
       << "\"status\":\"" << JsonEscape(s.status) << "\"}";
  }
  os << "]";
  return os.str();
}

}  // namespace

ConnectorDispatcher::ConnectorDispatcher(std::string state_dir,
                                         PairingCode initial_pairing,
                                         SendFn send_fn,
                                         ShutdownFn on_revoke_shutdown)
    : state_dir_(std::move(state_dir)),
      owner_file_(state_dir_ + "/owner.json"),
      pairing_(std::move(initial_pairing)),
      send_fn_(std::move(send_fn)),
      on_revoke_shutdown_(std::move(on_revoke_shutdown)) {
  std::error_code ec;
  fs::create_directories(state_dir_, ec);
  RestrictPermissions(state_dir_, true);
  LoadOwnerState();
}

void ConnectorDispatcher::LoadOwnerState() {
  std::ifstream in(owner_file_);
  if (!in.is_open()) return;
  std::stringstream buf;
  buf << in.rdbuf();
  std::string json = buf.str();
  owner_user_id_ = ExtractJsonStringField(json, "owner_user_id");
  owner_pub_key_ = ExtractJsonStringField(json, "owner_pub_key");
}

void ConnectorDispatcher::SaveOwnerState() const {
  std::ofstream out(owner_file_);
  out << "{\n"
      << "  \"owner_user_id\": \"" << JsonEscape(owner_user_id_) << "\",\n"
      << "  \"owner_pub_key\": \"" << JsonEscape(owner_pub_key_) << "\"\n"
      << "}\n";
  RestrictPermissions(owner_file_, false);
}

void ConnectorDispatcher::ClearOwnerState() {
  owner_user_id_.clear();
  owner_pub_key_.clear();
  std::error_code ec;
  fs::remove(owner_file_, ec);
}

void ConnectorDispatcher::SendReply(const std::string& to_uid,
                                    const std::string& kind,
                                    const std::string& payload_json,
                                    bool need_persist,
                                    bool need_push) {
  if (!send_fn_) return;
  std::ostringstream os;
  os << "{\"v\":1,\"kind\":\"" << JsonEscape(kind) << "\","
     << "\"ts\":" << NowMs() << ","
     << "\"payload\":" << payload_json << "}";
  send_fn_({to_uid, os.str(), need_persist, need_push});
}

bool ConnectorDispatcher::HandleIncoming(const IncomingCustomEvent& ev) {
  if (revoked_) return false;
  if (ev.sender_user_id.empty() || ev.custom_data.empty()) return false;
  // Ignore local SDK echoes of messages sent by this computer endpoint itself.
  if (!pairing_.endpoint_short_id.empty() && ev.sender_user_id == pairing_.endpoint_short_id) {
    return false;
  }

  std::string kind = ExtractJsonStringField(ev.custom_data, "kind");
  std::string cmd_id = ExtractJsonStringField(ev.custom_data, "id");
  if (kind.empty() || kind == "error") return false;

  // Idempotency deduplication by command id
  if (!cmd_id.empty()) {
    if (seen_cmd_ids_.count(cmd_id) > 0) return false;
    if (seen_cmd_ids_.size() > 4096) seen_cmd_ids_.clear();
    seen_cmd_ids_.insert(cmd_id);
  }

  // Pairing handshake (only allowed while unpaired)
  if (kind == "pair.hello") {
    if (IsPaired()) {
      SendReply(ev.sender_user_id, "error",
                "{\"code\":\"ALREADY_PAIRED\",\"message\":\"该电脑已绑定其他主人\"}",
                true, false);
      return false;
    }
    std::string code = ExtractJsonStringField(ev.custom_data, "code");
    if (NowSec() > pairing_.expires_at_sec || code != pairing_.one_time_code) {
      ++pairing_.failed_attempts;
      bool rotated = false;
      if (pairing_.failed_attempts >= 3 || NowSec() > pairing_.expires_at_sec) {
        pairing_ = RelayClient::GeneratePairingCode(pairing_.endpoint_short_id);
        rotated = true;
      }
      SendReply(ev.sender_user_id, "error",
                std::string("{\"code\":\"PAIR_CODE_INVALID\",\"rotated\":") +
                    (rotated ? "true" : "false") + "}",
                true, false);
      return false;
    }
    SendReply(ev.sender_user_id, "pair.meta",
              "{\"host\":\"" + JsonEscape(HostName()) + "\",\"os\":\"macos\","
              "\"sdk_version\":\"" + JsonEscape(RelayClient::SdkVersion()) + "\"}",
              true, false);
    return true;
  }

  if (kind == "pair.confirm") {
    if (IsPaired()) return false;
    std::string code = ExtractJsonStringField(ev.custom_data, "code");
    if (NowSec() > pairing_.expires_at_sec || code != pairing_.one_time_code) {
      SendReply(ev.sender_user_id, "error",
                "{\"code\":\"PAIR_CODE_INVALID\"}", true, false);
      return false;
    }
    owner_user_id_ = ev.sender_user_id;
    owner_pub_key_ = ExtractJsonStringField(ev.custom_data, "owner_pub");
    SaveOwnerState();
    auto projects = ListToolProjects("all");
    SendReply(owner_user_id_, "pair.ack",
              "{\"host\":\"" + JsonEscape(HostName()) + "\"," + BuildVersionFieldsJson() +
                  ",\"tools\":" + BuildToolsJson() +
                  ",\"projects\":" + BuildProjectsJson(projects) +
                  ",\"sessions\":" + BuildSessionsJson(projects) + "}",
              true, false);
    return true;
  }

  // Strict owner gate for every operational command
  if (!IsPaired() || ev.sender_user_id != owner_user_id_) {
    if (!ev.sender_user_id.empty()) {
      SendReply(ev.sender_user_id, "error",
                "{\"code\":\"UNAUTHORIZED_OWNER\",\"message\":\"当前账号未绑定此电脑\","
                "\"fix_hint\":\"请在电脑终端执行 agent-pocket unpair && agent-pocket up 重新配对\"}",
                true, true);
    }
    return false;
  }

  if (kind == "pair.revoke") {
    std::string prev_owner = owner_user_id_;
    ClearOwnerState();
    revoked_ = true;
    SendReply(prev_owner, "pair.revoked", "{\"stopped\":true}", true, false);
    if (on_revoke_shutdown_) on_revoke_shutdown_();
    return true;
  }

  if (kind == "node.sync") {
    auto projects = ListToolProjects("all");
    SendReply(owner_user_id_, "node.sync",
              "{\"host\":\"" + JsonEscape(HostName()) + "\"," + BuildVersionFieldsJson() +
                  ",\"tools\":" + BuildToolsJson() +
                  ",\"projects\":" + BuildProjectsJson(projects) +
                  ",\"sessions\":" + BuildSessionsJson(projects) + "}",
              true, false);
    return true;
  }

  if (kind == "session.create") {
    std::string client_sid = ExtractJsonStringField(ev.custom_data, "session_id");
    std::string tool = ExtractJsonStringField(ev.custom_data, "tool");
    std::string cwd = ExtractJsonStringField(ev.custom_data, "cwd");
    std::string project_id = ExtractJsonStringField(ev.custom_data, "project_id");
    std::string prompt = ExtractJsonStringField(ev.custom_data, "prompt");
    std::string title = ExtractJsonStringField(ev.custom_data, "title");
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

    std::thread([client_sid, tool, cwd, project_id, prompt, title, emit]() {
      auto res = CreateToolSession(tool, cwd, prompt, title, project_id);
      if (!res.ok) {
        emit("error",
             "{\"session_id\":\"" + JsonEscape(client_sid) +
                 "\",\"code\":\"" + JsonEscape(res.error_code) +
                 "\",\"message\":\"" + JsonEscape(res.error_message) +
                 "\",\"fix_hint\":\"" + JsonEscape(res.fix_hint) + "\"}",
             true, true);
        return;
      }

      emit("task.ack",
           "{\"ok\":true,\"session_id\":\"" + JsonEscape(client_sid) +
               "\",\"tool\":\"" + JsonEscape(res.tool_id) +
               "\",\"mode\":\"" + JsonEscape(res.mode) +
               "\",\"status\":\"running\",\"runtime_session_id\":\"" +
               JsonEscape(res.session_id) + "\"}",
           true, false);

      // For async desktop_live tools (Antigravity & DSH bridge), poll & stream real assistant reply.
      if (tool == "antigravity" || (tool == "dsh" && res.mode == "desktop_live")) {
        std::string last_text;
        std::string last_question_sig;
        int stable_ticks = 0;
        for (int tick = 0; tick < 80; ++tick) {
          std::this_thread::sleep_for(std::chrono::milliseconds(1500));

          bool still_running = false;
          if (tool == "antigravity") {
            std::string ls_addr = GetEnvString("ANTIGRAVITY_LS_ADDRESS");
            std::string csrf = GetEnvString("ANTIGRAVITY_CSRF_TOKEN");
            if (!ls_addr.empty() && !csrf.empty()) {
              std::string q =
                  "curl -sS --max-time 3 -X POST " +
                  ShellQuote("http://" + ls_addr + "/product.v1.ConversationService/GetConversation") +
                  " -H 'Content-Type: application/json' -H 'Connect-Protocol-Version: 1'" +
                  " -H " + ShellQuote("x-antigravity-csrf-token: " + csrf) +
                  " -d " + ShellQuote("{\"conversationId\":\"" + JsonEscape(res.session_id) + "\"}");
              auto st = RunCommand(q, "", 4000);
              still_running = (st.stdout_text.find("RUN_STATE_RUNNING") != std::string::npos);
            }

            // 1. Check live PreToolUse hook pending question first (supports remote in-session reply!)
            std::string hook_q = HomeDir() + "/.agent-pocket/agy-bridge/pending/" +
                                 res.session_id + ".question.json";
            if (PathExists(hook_q)) {
              std::ifstream qf(hook_q);
              std::ostringstream qss;
              qss << qf.rdbuf();
              std::string qjson = Trim(qss.str());
              if (!qjson.empty() && qjson != last_question_sig) {
                last_question_sig = qjson;
                emit("question.request",
                     "{\"session_id\":\"" + JsonEscape(client_sid) +
                         "\",\"tool\":\"antigravity\",\"runtime_session_id\":\"" +
                         JsonEscape(res.session_id) +
                         "\",\"can_reply_remotely\":true,\"data\":" + qjson + "}",
                     true, true);
              }
            }

            // If Stop hook is holding the active follow-up window, this turn is already complete!
            std::string hook_idle = HomeDir() + "/.agent-pocket/agy-bridge/pending/" +
                                    res.session_id + ".idle";
            if (PathExists(hook_idle)) {
              still_running = false;
            }

            // 2. Fallback: detect pending ask_question options on the latest transcript line
            std::string tr_path = HomeDir() + "/.gemini/antigravity/brain/" + res.session_id +
                                  "/.system_generated/logs/transcript.jsonl";
            if (last_question_sig.empty() && PathExists(tr_path)) {
              const char* py_q = R"(
import json, sys
p = sys.argv[1]
last = ""
with open(p) as f:
    for line in f:
        if line.strip():
            last = line
if not last:
    raise SystemExit(0)
d = json.loads(last)
for tc in d.get("tool_calls") or []:
    if tc.get("name") == "ask_question":
        raw = (tc.get("args") or {}).get("questions", "[]")
        qs = json.loads(raw) if isinstance(raw, str) else raw
        if qs:
            print(json.dumps({"step": d.get("step_index", 0), "questions": qs}, ensure_ascii=False))
            break
)";
              auto qr = RunCommand(
                  std::string("python3 -c ") + ShellQuote(py_q) + " " + ShellQuote(tr_path),
                  "", 3000);
              std::string qjson = Trim(qr.stdout_text);
              if (!qjson.empty() && qjson != last_question_sig) {
                last_question_sig = qjson;
                emit("question.request",
                     "{\"session_id\":\"" + JsonEscape(client_sid) +
                         "\",\"tool\":\"antigravity\",\"runtime_session_id\":\"" +
                         JsonEscape(res.session_id) +
                         "\",\"can_reply_remotely\":false,\"data\":" + qjson + "}",
                     true, true);
              }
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
                 "\",\"markdown\":\"" + JsonEscape(final_md) +
                 "\",\"git_diff\":" + BuildGitDiffJson(cwd) + "}",
             true, true);
        return;
      }

      emit("stream.final",
           "{\"session_id\":\"" + JsonEscape(client_sid) +
               "\",\"tool\":\"" + JsonEscape(res.tool_id) +
               "\",\"runtime_session_id\":\"" + JsonEscape(res.session_id) +
               "\",\"markdown\":\"" + JsonEscape(res.reply_text) +
               "\",\"git_diff\":" + BuildGitDiffJson(cwd) + "}",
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

    std::thread([client_sid, tool, sid, cwd, prompt, mode, emit]() {
      // Snapshot previous assistant message before sending so we detect the new turn's reply.
      std::string prev_assistant;
      if (tool == "dsh" || tool == "antigravity") {
        auto before = ReadToolSession(tool, sid, 6);
        for (auto it = before.rbegin(); it != before.rend(); ++it) {
          if (it->role == "assistant") {
            prev_assistant = it->text;
            break;
          }
        }
      }

      auto res = SendToolMessage(tool, sid, cwd, prompt, mode);
      if (!res.ok) {
        emit("error",
             "{\"session_id\":\"" + JsonEscape(client_sid) +
                 "\",\"code\":\"" + JsonEscape(res.error_code) +
                 "\",\"message\":\"" + JsonEscape(res.error_message) +
                 "\",\"fix_hint\":\"" + JsonEscape(res.fix_hint) + "\"}",
             true, true);
        return;
      }

      emit("task.ack",
           "{\"ok\":true,\"session_id\":\"" + JsonEscape(client_sid) +
               "\",\"tool\":\"" + JsonEscape(res.tool_id) +
               "\",\"mode\":\"" + JsonEscape(res.mode) +
               "\",\"status\":\"running\",\"runtime_session_id\":\"" +
               JsonEscape(res.session_id) + "\"}",
           true, false);

      if (tool == "antigravity") {
        std::string last_text;
        std::string last_question_sig;
        bool is_in_session = (res.mode == "hook_live_question" || res.mode == "hook_live_continue");
        for (int tick = 0; tick < 80; ++tick) {
          std::this_thread::sleep_for(std::chrono::milliseconds(1500));
          bool still_running = false;
          std::string ls_addr = GetEnvString("ANTIGRAVITY_LS_ADDRESS");
          std::string csrf = GetEnvString("ANTIGRAVITY_CSRF_TOKEN");
          if (!ls_addr.empty() && !csrf.empty()) {
            std::string q =
                "curl -sS --max-time 3 -X POST " +
                ShellQuote("http://" + ls_addr + "/product.v1.ConversationService/GetConversation") +
                " -H 'Content-Type: application/json' -H 'Connect-Protocol-Version: 1'" +
                " -H " + ShellQuote("x-antigravity-csrf-token: " + csrf) +
                " -d " + ShellQuote("{\"conversationId\":\"" + JsonEscape(res.session_id) + "\"}");
            auto gr = RunCommand(q, "", 4000);
            still_running = (gr.stdout_text.find("RUN_STATE_RUNNING") != std::string::npos);
          }

          std::string hook_q = HomeDir() + "/.agent-pocket/agy-bridge/pending/" +
                               res.session_id + ".question.json";
          if (PathExists(hook_q)) {
            std::ifstream qf(hook_q);
            std::ostringstream qss;
            qss << qf.rdbuf();
            std::string qjson = Trim(qss.str());
            if (!qjson.empty() && qjson != last_question_sig) {
              last_question_sig = qjson;
              emit("question.request",
                   "{\"session_id\":\"" + JsonEscape(client_sid) +
                       "\",\"tool\":\"antigravity\",\"runtime_session_id\":\"" +
                       JsonEscape(res.session_id) +
                       "\",\"can_reply_remotely\":true,\"data\":" + qjson + "}",
                   true, true);
            }
          }

          std::string hook_idle = HomeDir() + "/.agent-pocket/agy-bridge/pending/" +
                                  res.session_id + ".idle";
          if (PathExists(hook_idle)) {
            still_running = false;
          }

          std::string tr_path = HomeDir() + "/.gemini/antigravity/brain/" + res.session_id +
                                "/.system_generated/logs/transcript.jsonl";
          if (last_question_sig.empty() && PathExists(tr_path)) {
            const char* py_q = R"(
import json, sys
p = sys.argv[1]
last = ""
with open(p) as f:
    for line in f:
        if line.strip():
            last = line
if not last:
    raise SystemExit(0)
d = json.loads(last)
for tc in d.get("tool_calls") or []:
    if tc.get("name") == "ask_question":
        raw = (tc.get("args") or {}).get("questions", "[]")
        qs = json.loads(raw) if isinstance(raw, str) else raw
        if qs:
            print(json.dumps({"step": d.get("step_index", 0), "questions": qs}, ensure_ascii=False))
            break
)";
            auto qr = RunCommand(
                std::string("python3 -c ") + ShellQuote(py_q) + " " + ShellQuote(tr_path), "", 3000);
            std::string qjson = Trim(qr.stdout_text);
            if (!qjson.empty() && qjson != last_question_sig) {
              last_question_sig = qjson;
              emit("question.request",
                   "{\"session_id\":\"" + JsonEscape(client_sid) +
                       "\",\"tool\":\"antigravity\",\"runtime_session_id\":\"" +
                       JsonEscape(res.session_id) +
                       "\",\"can_reply_remotely\":false,\"data\":" + qjson + "}",
                   true, true);
            }
          }

          auto msgs = ReadToolSession("antigravity", res.session_id, 6);
          std::string latest_assistant;
          for (auto it = msgs.rbegin(); it != msgs.rend(); ++it) {
            if (it->role == "assistant" && !it->text.empty()) {
              latest_assistant = it->text;
              break;
            }
          }
          bool is_new_reply = !latest_assistant.empty() &&
                              (!is_in_session || latest_assistant != prev_assistant);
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
          if (!last_question_sig.empty() && tick >= 1) break;
        }
        if (!last_text.empty() || last_question_sig.empty()) {
          std::string final_md =
              last_text.empty() ? "Antigravity 已接力启动，请稍后刷新查看进度" : last_text;
          emit("stream.final",
               "{\"session_id\":\"" + JsonEscape(client_sid) +
                   "\",\"tool\":\"antigravity\",\"runtime_session_id\":\"" +
                   JsonEscape(res.session_id) + "\",\"markdown\":\"" +
                   JsonEscape(final_md) + "\",\"git_diff\":" + BuildGitDiffJson(cwd) + "}",
               true, true);
        }
        return;
      }

      if (tool == "dsh" && res.mode == "desktop_live") {
        std::string last_text;
        int stable_ticks = 0;
        for (int tick = 0; tick < 80; ++tick) {
          std::this_thread::sleep_for(std::chrono::milliseconds(1500));
          auto msgs = ReadToolSession("dsh", res.session_id, 6);
          std::string latest;
          for (auto it = msgs.rbegin(); it != msgs.rend(); ++it) {
            if (it->role == "assistant" && !it->text.empty()) {
              latest = it->text;
              break;
            }
          }
          if (!latest.empty() && latest != prev_assistant) {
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
                 JsonEscape(last_text.empty() ? "DSH 桌面端已接收续聊指令" : last_text) +
                 "\",\"git_diff\":" + BuildGitDiffJson(cwd) + "}",
             true, true);
        return;
      }

      emit("stream.final",
           "{\"session_id\":\"" + JsonEscape(client_sid) +
               "\",\"tool\":\"" + JsonEscape(res.tool_id) +
               "\",\"runtime_session_id\":\"" + JsonEscape(res.session_id) +
               "\",\"markdown\":\"" + JsonEscape(res.reply_text) +
               "\",\"git_diff\":" + BuildGitDiffJson(cwd) + "}",
           true, true);
    }).detach();
    return true;
  }

  if (kind == "session.read") {
    std::string client_sid = ExtractJsonStringField(ev.custom_data, "session_id");
    std::string tool = ExtractJsonStringField(ev.custom_data, "tool");
    std::string sid = ExtractJsonStringField(ev.custom_data, "runtime_session_id");
    auto msgs = ReadToolSession(tool, sid, 10);
    std::ostringstream os;
    os << "{\"session_id\":\"" << JsonEscape(client_sid)
       << "\",\"tool\":\"" << JsonEscape(tool)
       << "\",\"runtime_session_id\":\"" << JsonEscape(sid) << "\",\"messages\":[";
    for (size_t i = 0; i < msgs.size(); ++i) {
      if (i > 0) os << ",";
      os << "{\"role\":\"" << JsonEscape(msgs[i].role) << "\",\"text\":\""
         << JsonEscape(msgs[i].text) << "\"}";
    }
    os << "]}";
    SendReply(owner_user_id_, "session.history", os.str(), true, true);

    if (tool == "antigravity" && !sid.empty()) {
      std::string tr_path = HomeDir() + "/.gemini/antigravity/brain/" + sid +
                            "/.system_generated/logs/transcript.jsonl";
      if (PathExists(tr_path)) {
        const char* py_q = R"(
import json, sys
p = sys.argv[1]
last = ""
with open(p) as f:
    for line in f:
        if line.strip():
            last = line
if not last:
    raise SystemExit(0)
d = json.loads(last)
for tc in d.get("tool_calls") or []:
    if tc.get("name") == "ask_question":
        raw = (tc.get("args") or {}).get("questions", "[]")
        qs = json.loads(raw) if isinstance(raw, str) else raw
        if qs:
            print(json.dumps({"step": d.get("step_index", 0), "questions": qs}, ensure_ascii=False))
            break
)";
        auto qr = RunCommand(
            std::string("python3 -c ") + ShellQuote(py_q) + " " + ShellQuote(tr_path), "", 3000);
        std::string qjson = Trim(qr.stdout_text);
        if (!qjson.empty()) {
          SendReply(owner_user_id_, "question.request",
                    "{\"session_id\":\"" + JsonEscape(client_sid) +
                        "\",\"tool\":\"antigravity\",\"runtime_session_id\":\"" +
                        JsonEscape(sid) +
                        "\",\"can_reply_remotely\":false,\"data\":" + qjson + "}",
                    true, true);
        }
      }
    }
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

  if (kind == "connector.update") {
    std::string to_uid = owner_user_id_;
    auto send_fn = send_fn_;
    std::thread([to_uid, send_fn]() {
      std::string repo_dir = AGENT_POCKET_REPO_DIR;
      if (repo_dir.empty() || !PathExists(repo_dir + "/.git")) {
        repo_dir = HomeDir() + "/workspace/Agent-Pocket";
      }
      ExecResult r;
#ifdef _WIN32
      r = RunCommand(
          "powershell -NoProfile -ExecutionPolicy Bypass -Command "
          "\"irm https://raw.githubusercontent.com/astro-im/Agent-Pocket/main/connector/scripts/install.ps1 | iex\"",
          "", 60000);
#else
      if (PathExists(repo_dir + "/.git") && PathExists(repo_dir + "/connector/build")) {
        r = RunCommand(
            "git pull --ff-only && cmake --build connector/build --target agent-pocket -j 8 && "
            "cp connector/build/agent-pocket \"$HOME/.local/bin/agent-pocket\"",
            repo_dir, 45000);
      } else {
        r = RunCommand(
            "curl -fsSL https://raw.githubusercontent.com/astro-im/Agent-Pocket/main/connector/scripts/install.sh | bash -s -- --no-run",
            "", 60000);
      }
#endif
      std::string msg = r.exit_code == 0
                            ? "桌面端 Connector 与插件已更新完成，请重启终端中的 agent-pocket up 生效"
                            : ("更新失败：" + Trim(r.stderr_text.empty() ? r.stdout_text : r.stderr_text));
      if (send_fn) {
        std::ostringstream os;
        os << "{\"v\":1,\"kind\":\"connector.updated\",\"ts\":" << NowMs()
           << ",\"payload\":{\"ok\":" << (r.exit_code == 0 ? "true" : "false")
           << ",\"message\":\"" << JsonEscape(msg) << "\"}}";
        send_fn({to_uid, os.str(), true, true});
      }
    }).detach();
    return true;
  }

  return false;
}

void ConnectorDispatcher::MarkPhoneActivity(const std::string& tool, const std::string& sid) {
  if (tool.empty() || sid.empty()) return;
  std::lock_guard<std::mutex> lk(watch_mu_);
  phone_recent_sec_[tool + ":" + sid] = NowSec();
}

void ConnectorDispatcher::PollDesktopActivity() {
  if (!IsPaired() || revoked_) return;

  auto sessions = ListToolSessions("all", 5);

  std::lock_guard<std::mutex> lk(watch_mu_);
  if (!watcher_initialized_) {
    for (const auto& s : sessions) {
      std::string k = s.tool_id + ":" + s.session_id;
      watch_updated_[k] = s.updated_at;
      watch_status_[k] = s.status;
    }
    auto init_tools = RunFourToolDoctor();
    watch_tools_sig_.clear();
    for (const auto& t : init_tools) {
      watch_tools_sig_ += t.id + ":" + std::to_string(static_cast<int>(t.state)) + ";";
    }
    watcher_initialized_ = true;
    return;
  }

  // Every ~12s (3 * 4s), check if any tool readiness state changed (e.g. `agent login` completed).
  ++watch_poll_count_;
  if (watch_poll_count_ % 3 == 0) {
    auto cur_tools = RunFourToolDoctor();
    std::string sig;
    for (const auto& t : cur_tools) {
      sig += t.id + ":" + std::to_string(static_cast<int>(t.state)) + ";";
    }
    if (sig != watch_tools_sig_) {
      watch_tools_sig_ = sig;
      auto projects = ListToolProjects("all");
      SendReply(owner_user_id_, "node.sync",
                "{\"host\":\"" + JsonEscape(HostName()) + "\"," + BuildVersionFieldsJson() +
                    ",\"tools\":" + BuildToolsJson() +
                    ",\"projects\":" + BuildProjectsJson(projects) +
                    ",\"sessions\":" + BuildSessionsJson(projects) + "}",
                true, true);
    }
  }

  auto projects = ListToolProjects("all");
  auto resolve_project = [&](const SessionSummary& s, std::string* out_name, std::string* out_path) {
    *out_name = s.project_path;
    *out_path = s.project_path;
    for (const auto& p : projects) {
      if (p.tool_id == s.tool_id &&
          (p.id == s.project_path || p.path == s.project_path ||
           (!p.name.empty() && s.project_path.find(p.name) != std::string::npos))) {
        *out_name = p.name;
        if (!p.path.empty()) *out_path = p.path;
        break;
      }
    }
    if (*out_name == "outside-of-project") *out_name = "未归属项目";
  };

  int64_t now = NowSec();
  for (const auto& s : sessions) {
    std::string k = s.tool_id + ":" + s.session_id;
    auto pit = phone_recent_sec_.find(k);
    bool phone_active = (pit != phone_recent_sec_.end() && (now - pit->second) < 20);

    bool is_new = (watch_updated_.find(k) == watch_updated_.end());
    bool updated_changed = (!is_new && watch_updated_[k] != s.updated_at);
    bool finished_running = (!is_new && watch_status_[k] == "RUN_STATE_RUNNING" &&
                             s.status != "RUN_STATE_RUNNING");

    watch_updated_[k] = s.updated_at;
    watch_status_[k] = s.status;

    if (phone_active) continue;
    if (!is_new && !updated_changed && !finished_running) continue;

    // Also skip active phone-hook Antigravity sessions (already streamed by dispatcher).
    if (s.tool_id == "antigravity" &&
        PathExists(HomeDir() + "/.agent-pocket/agy-bridge/sessions/" + s.session_id + ".active")) {
      continue;
    }

    std::string proj_name, proj_path;
    resolve_project(s, &proj_name, &proj_path);
    std::string custom_title = GetCustomSessionTitle(s.tool_id, s.session_id);
    std::string eff_title = custom_title.empty() ? s.title : custom_title;
    std::string client_sid = "r_" + s.tool_id + "_" + s.session_id;

    // 1. Check if an Antigravity desktop session just paused on ask_question
    if (s.tool_id == "antigravity") {
      std::string tr_path = HomeDir() + "/.gemini/antigravity/brain/" + s.session_id +
                            "/.system_generated/logs/transcript.jsonl";
      if (PathExists(tr_path)) {
        const char* py_q = R"(
import json, sys
p = sys.argv[1]
last = ""
with open(p) as f:
    for line in f:
        if line.strip():
            last = line
if not last:
    raise SystemExit(0)
d = json.loads(last)
for tc in d.get("tool_calls") or []:
    if tc.get("name") == "ask_question":
        raw = (tc.get("args") or {}).get("questions", "[]")
        qs = json.loads(raw) if isinstance(raw, str) else raw
        if qs:
            print(json.dumps({"step": d.get("step_index", 0), "questions": qs}, ensure_ascii=False))
            break
)";
        auto qr = RunCommand(
            std::string("python3 -c ") + ShellQuote(py_q) + " " + ShellQuote(tr_path), "", 3000);
        std::string qjson = Trim(qr.stdout_text);
        if (!qjson.empty() && qjson != watch_last_question_[k]) {
          watch_last_question_[k] = qjson;
          SendReply(owner_user_id_, "question.request",
                    "{\"session_id\":\"" + JsonEscape(client_sid) +
                        "\",\"tool\":\"antigravity\",\"runtime_session_id\":\"" +
                        JsonEscape(s.session_id) +
                        "\",\"title\":\"" + JsonEscape(eff_title) +
                        "\",\"project_name\":\"" + JsonEscape(proj_name) +
                        "\",\"project_path\":\"" + JsonEscape(proj_path) +
                        "\",\"can_reply_remotely\":false,\"data\":" + qjson + "}",
                    true, true);
          continue;
        }
      }
    }

    // 2. Check for new assistant reply on desktop
    auto msgs = ReadToolSession(s.tool_id, s.session_id, 4);
    std::string latest_assistant;
    for (auto it = msgs.rbegin(); it != msgs.rend(); ++it) {
      if (it->role == "assistant" && !it->text.empty()) {
        latest_assistant = it->text;
        break;
      }
    }
    if (!latest_assistant.empty() && latest_assistant != watch_last_reply_[k]) {
      watch_last_reply_[k] = latest_assistant;
      SendReply(owner_user_id_, "session.notify",
                "{\"session_id\":\"" + JsonEscape(client_sid) +
                    "\",\"tool_id\":\"" + JsonEscape(s.tool_id) +
                    "\",\"runtime_session_id\":\"" + JsonEscape(s.session_id) +
                    "\",\"title\":\"" + JsonEscape(eff_title) +
                    "\",\"project_name\":\"" + JsonEscape(proj_name) +
                    "\",\"project_path\":\"" + JsonEscape(proj_path) +
                    "\",\"updated_at\":\"" + JsonEscape(s.updated_at) +
                    "\",\"markdown\":\"" + JsonEscape(latest_assistant) + "\"}",
                true, true);
    }
  }
}

}  // namespace agent_pocket
