#include "dispatcher.hpp"

#include "shell_util.hpp"
#include "tools.hpp"

#include <algorithm>
#include <atomic>
#include <cctype>
#include <chrono>
#include <cstdlib>
#include <filesystem>
#include <fstream>
#include <map>
#include <memory>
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
  auto raw_sessions = ListToolSessions("all", 60);

  // Interleave sessions across tools (round-robin) so every tool gets fair coverage
  // even when we enforce a safe single-message payload budget for the IM relay.
  std::map<std::string, std::vector<SessionSummary>> by_tool;
  std::vector<std::string> tool_order;
  for (auto& s : raw_sessions) {
    if (by_tool.find(s.tool_id) == by_tool.end()) {
      tool_order.push_back(s.tool_id);
    }
    by_tool[s.tool_id].push_back(std::move(s));
  }
  std::vector<SessionSummary> sessions;
  sessions.reserve(raw_sessions.size());
  size_t round = 0;
  while (true) {
    bool pushed = false;
    for (const auto& tid : tool_order) {
      auto& vec = by_tool[tid];
      if (round < vec.size()) {
        sessions.push_back(std::move(vec[round]));
        pushed = true;
      }
    }
    if (!pushed) break;
    ++round;
  }

  // Keep total sessions JSON safely under 48 KB so the full node.sync envelope fits cleanly.
  constexpr size_t kMaxSessionsJsonBytes = 48 * 1024;
  std::string out = "[";
  size_t emitted = 0;
  for (size_t i = 0; i < sessions.size(); ++i) {
    const auto& s = sessions[i];
    std::string proj_name;
    std::string proj_path = s.project_path;
    bool matched = false;
    // 1. Exact match by project id or path within same tool
    for (const auto& p : projects) {
      if (p.tool_id == s.tool_id && !s.project_path.empty() &&
          (p.id == s.project_path || p.path == s.project_path)) {
        proj_name = p.name;
        if (!p.path.empty()) proj_path = p.path;
        matched = true;
        break;
      }
    }
    // 2. Exact match by real filesystem path across any tool
    if (!matched && !s.project_path.empty() &&
        (s.project_path[0] == '/' || s.project_path.find('\\') != std::string::npos)) {
      for (const auto& p : projects) {
        if (!p.path.empty() && p.path == s.project_path) {
          proj_name = p.name;
          matched = true;
          break;
        }
      }
      if (!matched) {
        std::string trimmed = s.project_path;
        while (trimmed.size() > 1 && (trimmed.back() == '/' || trimmed.back() == '\\')) {
          trimmed.pop_back();
        }
        std::string base = fs::path(trimmed).filename().string();
        proj_name = base.empty() ? trimmed : base;
        proj_path = trimmed;
        matched = true;
      }
    }
    if (!matched) {
      if (s.project_path == "outside-of-project") {
        proj_name = "未归属项目";
        proj_path.clear();
      } else if (s.tool_id == "antigravity" && s.project_path.size() == 36 &&
                 s.project_path[8] == '-' && s.project_path[13] == '-') {
        // Avoid leaking raw Antigravity projectId UUID when workspace URI is unavailable
        proj_name.clear();
        proj_path.clear();
      } else {
        proj_name = s.project_path;
      }
    }
    std::string custom_title = GetCustomSessionTitle(s.tool_id, s.session_id);
    std::string eff_title = custom_title.empty() ? s.title : custom_title;
    std::ostringstream item;
    if (emitted > 0) item << ",";
    item << "{\"tool_id\":\"" << JsonEscape(s.tool_id) << "\","
         << "\"runtime_session_id\":\"" << JsonEscape(s.session_id) << "\","
         << "\"title\":\"" << JsonEscape(eff_title) << "\","
         << "\"project_name\":\"" << JsonEscape(proj_name) << "\","
         << "\"project_path\":\"" << JsonEscape(proj_path) << "\","
         << "\"updated_at\":\"" << JsonEscape(s.updated_at) << "\","
         << "\"status\":\"" << JsonEscape(s.status) << "\"}";
    std::string chunk = item.str();
    if (out.size() + chunk.size() + 1 > kMaxSessionsJsonBytes) {
      break;
    }
    out += chunk;
    ++emitted;
  }
  out += "]";
  return out;
}

bool IsTemporarySessionTitle(const std::string& title) {
  std::string t = Trim(title);
  if (t.size() < 6) return false;
  std::string prefix = t.substr(0, 6);
  for (char& ch : prefix) {
    ch = static_cast<char>(std::tolower(static_cast<unsigned char>(ch)));
  }
  return prefix == "[temp]";
}

}  // namespace

ConnectorDispatcher::ConnectorDispatcher(std::string state_dir,
                                         PairingCode initial_pairing,
                                         SendFn send_fn,
                                         ShutdownFn on_revoke_shutdown,
                                         RestartFn on_restart_requested)
    : state_dir_(std::move(state_dir)),
      owner_file_(state_dir_ + "/owner.json"),
      pairing_(std::move(initial_pairing)),
      send_fn_(std::move(send_fn)),
      on_revoke_shutdown_(std::move(on_revoke_shutdown)),
      on_restart_requested_(std::move(on_restart_requested)) {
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
    bool uninstall = ExtractJsonBoolField(ev.custom_data, "uninstall", false);
    std::string prev_owner = owner_user_id_;
    ClearOwnerState();
    revoked_ = true;
    SendReply(prev_owner, "pair.revoked",
              std::string("{\"stopped\":true,\"uninstalled\":") + (uninstall ? "true" : "false") + "}",
              true, false);
    if (on_revoke_shutdown_) on_revoke_shutdown_(uninstall);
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

    std::thread([this, client_sid, tool, cwd, project_id, prompt, title, emit]() {
      ToolProgressFn on_progress = nullptr;
      if (tool == "cursor") {
        // Grok Build turns can take minutes: ack immediately, then stream accumulated text.
        emit("task.ack",
             "{\"ok\":true,\"session_id\":\"" + JsonEscape(client_sid) +
                 "\",\"tool\":\"cursor\",\"mode\":\"summary_handoff\",\"status\":\"running\","
                 "\"runtime_session_id\":\"\"}",
             true, false);
        auto last_emit = std::make_shared<std::chrono::steady_clock::time_point>();
        on_progress = [emit, client_sid, last_emit](const std::string& rsid, const std::string& md) {
          auto now = std::chrono::steady_clock::now();
          if (now - *last_emit < std::chrono::milliseconds(800)) return;
          *last_emit = now;
          emit("stream.delta",
               "{\"session_id\":\"" + JsonEscape(client_sid) +
                   "\",\"tool\":\"cursor\",\"runtime_session_id\":\"" + JsonEscape(rsid) +
                   "\",\"markdown\":\"" + JsonEscape(md) + "\"}",
               false, false);
        };
      }
      auto res = CreateToolSession(tool, cwd, prompt, title, project_id, on_progress);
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

      if (tool != "cursor") {  // cursor already acked before the (long) synchronous run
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
        int stable_ticks = 0;
        for (int tick = 0; tick < 80; ++tick) {
          std::this_thread::sleep_for(std::chrono::milliseconds(1500));

          bool still_running = false;
          if (tool == "antigravity") {
            MarkPhoneActivity("antigravity", res.session_id);
            still_running = IsAntigravityConversationRunning(res.session_id);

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

    std::thread([this, client_sid, tool, sid, cwd, prompt, mode, emit]() {
      // Snapshot previous messages before sending so we detect the new turn's reply.
      std::string prev_assistant;
      size_t prev_assistant_count = 0;
      size_t prev_user_count = 0;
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
      }

      ToolProgressFn on_progress = nullptr;
      if (tool == "cursor") {
        // Grok Build (`agent -p`) runs the whole turn synchronously and can take minutes:
        // ack right away so the phone knows the PC accepted it, then stream progress.
        emit("task.ack",
             "{\"ok\":true,\"session_id\":\"" + JsonEscape(client_sid) +
                 "\",\"tool\":\"cursor\",\"mode\":\"summary_handoff\",\"status\":\"running\","
                 "\"runtime_session_id\":\"" + JsonEscape(sid) + "\"}",
             true, false);
        auto last_emit = std::make_shared<std::chrono::steady_clock::time_point>();
        on_progress = [emit, client_sid, last_emit](const std::string& rsid, const std::string& md) {
          auto now = std::chrono::steady_clock::now();
          if (now - *last_emit < std::chrono::milliseconds(800)) return;
          *last_emit = now;
          emit("stream.delta",
               "{\"session_id\":\"" + JsonEscape(client_sid) +
                   "\",\"tool\":\"cursor\",\"runtime_session_id\":\"" + JsonEscape(rsid) +
                   "\",\"markdown\":\"" + JsonEscape(md) + "\"}",
               false, false);
        };
      }

      auto res = SendToolMessage(tool, sid, cwd, prompt, mode, on_progress);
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

      if (tool != "cursor") {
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
        std::string last_question_sig;
        bool is_in_session = (res.mode == "hook_live_question" || res.mode == "sidecar_live");
        for (int tick = 0; tick < 80; ++tick) {
          std::this_thread::sleep_for(std::chrono::milliseconds(1500));
          MarkPhoneActivity("antigravity", res.session_id);
          bool still_running = IsAntigravityConversationRunning(res.session_id);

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
          if (!last_question_sig.empty() && tick >= 1) break;
        }
        if (!last_text.empty() || last_question_sig.empty()) {
          std::string final_md =
              last_text.empty()
                  ? (is_in_session ? "Antigravity 已在原会话启动执行，请稍后刷新查看进度"
                                   : "Antigravity 已接力启动，请稍后刷新查看进度")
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

  if (kind == "session.read") {
    std::string client_sid = ExtractJsonStringField(ev.custom_data, "session_id");
    std::string tool = ExtractJsonStringField(ev.custom_data, "tool");
    std::string sid = ExtractJsonStringField(ev.custom_data, "runtime_session_id");
    auto msgs = ReadToolSession(tool, sid, 30);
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
    static std::atomic<bool> update_in_progress{false};
    bool expected = false;
    if (!update_in_progress.compare_exchange_strong(expected, true)) {
      SendReply(owner_user_id_, "connector.updated",
                "{\"ok\":false,\"message\":\"桌面端正在执行更新，请稍候…\"}", true, false);
      return true;
    }
    std::string to_uid = owner_user_id_;
    auto send_fn = send_fn_;
    auto on_restart = on_restart_requested_;
    std::thread([to_uid, send_fn, on_restart]() {
      auto notify_phone = [&](bool ok, const std::string& msg) {
        if (!send_fn) return;
        std::ostringstream os;
        os << "{\"v\":1,\"kind\":\"connector.updated\",\"ts\":" << NowMs()
           << ",\"payload\":{\"ok\":" << (ok ? "true" : "false")
           << ",\"message\":\"" << JsonEscape(msg) << "\"}}";
        send_fn({to_uid, os.str(), true, true});
      };

#ifdef _WIN32
      // Windows locks the running agent-pocket.exe; spawn a detached updater that waits
      // for this process to exit, installs the latest release, and restarts agent-pocket up.
      notify_phone(true, "已触发远程更新，Windows 桌面端正在后台下载安装并自动重启（约 10~15 秒）…");
      std::this_thread::sleep_for(std::chrono::milliseconds(500));
      std::string ps_cmd =
          "Start-Sleep -Seconds 2; "
          "Get-Process -Name agent-pocket -ErrorAction SilentlyContinue | "
          "Stop-Process -Force -ErrorAction SilentlyContinue; "
          "Start-Sleep -Milliseconds 500; "
          "irm https://github.com/astro-im/Agent-Pocket/releases/latest/download/install.ps1 | iex";
      std::string detached =
          "start \"\" /b powershell -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -Command \"" +
          ps_cmd + "\"";
      std::system(detached.c_str());
      if (on_restart) {
        on_restart();
      } else {
        update_in_progress.store(false);
      }
      return;
#else
      std::string repo_dir = AGENT_POCKET_REPO_DIR;
      if (repo_dir.empty() || !PathExists(repo_dir + "/.git")) {
        repo_dir = HomeDir() + "/workspace/Agent-Pocket";
      }
      ExecResult r;
      if (PathExists(repo_dir + "/.git") && PathExists(repo_dir + "/connector/build")) {
        r = RunCommand(
            "git pull --ff-only && "
            "cmake -S connector -B connector/build && "
            "cmake --build connector/build --target agent-pocket -j && "
            "bash connector/scripts/install.sh --no-run",
            repo_dir, 90000);
      } else {
        r = RunCommand(
            "curl -fsSL --retry 3 https://github.com/astro-im/Agent-Pocket/releases/latest/download/install.sh "
            "| bash -s -- --no-run",
            "", 90000);
      }

      if (r.exit_code != 0) {
        std::string err_detail = Trim(r.stderr_text.empty() ? r.stdout_text : r.stderr_text);
        if (err_detail.size() > 300) {
          err_detail = err_detail.substr(err_detail.size() - 300);
        }
        notify_phone(false, "更新失败：" + err_detail);
        update_in_progress.store(false);
        return;
      }

      notify_phone(true, "桌面端 Connector 与插件已更新完成，正在自动重启生效（约 3 秒）…");
      std::this_thread::sleep_for(std::chrono::milliseconds(500));

      std::string bin_path = HomeDir() + "/.local/bin/agent-pocket";
      std::string log_path = HomeDir() + "/.agent-pocket/connector.log";
      std::string restart_script;
#ifdef __APPLE__
      std::string plist = HomeDir() + "/Library/LaunchAgents/com.agentpocket.connector.plist";
      if (PathExists(plist)) {
        restart_script =
            "sleep 1; "
            "pkill -f 'agent-pocket up' >/dev/null 2>&1 || true; "
            "sleep 0.3; "
            "uid=$(id -u); "
            "launchctl kickstart -k \"gui/${uid}/com.agentpocket.connector\" >/dev/null 2>&1 || "
            "(launchctl bootout \"gui/${uid}\" " + ShellQuote(plist) + " >/dev/null 2>&1 || true; "
            "launchctl bootstrap \"gui/${uid}\" " + ShellQuote(plist) + " >/dev/null 2>&1 || "
            "launchctl load -w " + ShellQuote(plist) + " >/dev/null 2>&1 || "
            "nohup " + ShellQuote(bin_path) + " up >> " + ShellQuote(log_path) + " 2>&1 < /dev/null &)";
      } else {
        restart_script =
            "sleep 1; "
            "pkill -f 'agent-pocket up' >/dev/null 2>&1 || true; "
            "sleep 0.3; "
            "nohup " + ShellQuote(bin_path) + " up >> " + ShellQuote(log_path) + " 2>&1 < /dev/null &";
      }
#else
      std::string svc = HomeDir() + "/.config/systemd/user/agent-pocket.service";
      if (PathExists(svc)) {
        restart_script =
            "sleep 1; "
            "pkill -f 'agent-pocket up' >/dev/null 2>&1 || true; "
            "sleep 0.3; "
            "systemctl --user restart agent-pocket.service >/dev/null 2>&1 || "
            "nohup " + ShellQuote(bin_path) + " up >> " + ShellQuote(log_path) + " 2>&1 < /dev/null &";
      } else {
        restart_script =
            "sleep 1; "
            "pkill -f 'agent-pocket up' >/dev/null 2>&1 || true; "
            "sleep 0.3; "
            "nohup " + ShellQuote(bin_path) + " up >> " + ShellQuote(log_path) + " 2>&1 < /dev/null &";
      }
#endif
      std::string detached = "nohup /bin/sh -c " + ShellQuote(restart_script) + " >/dev/null 2>&1 < /dev/null &";
      std::system(detached.c_str());

      if (on_restart) {
        on_restart();
      } else {
        update_in_progress.store(false);
      }
#endif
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

  std::unordered_set<std::string> current_keys;
  current_keys.reserve(sessions.size());
  for (const auto& s : sessions) {
    current_keys.insert(s.tool_id + ":" + s.session_id);
  }
  for (auto it = watch_pending_new_.begin(); it != watch_pending_new_.end();) {
    if (current_keys.find(*it) == current_keys.end()) {
      it = watch_pending_new_.erase(it);
    } else {
      ++it;
    }
  }

  int64_t now = NowSec();
  for (const auto& s : sessions) {
    std::string k = s.tool_id + ":" + s.session_id;
    auto pit = phone_recent_sec_.find(k);
    bool phone_active = (pit != phone_recent_sec_.end() && (now - pit->second) < 20);

    bool is_new = (watch_updated_.find(k) == watch_updated_.end());
    bool was_pending = (watch_pending_new_.find(k) != watch_pending_new_.end());
    bool updated_changed = (!is_new && watch_updated_[k] != s.updated_at);
    bool finished_running = (!is_new && watch_status_[k] == "RUN_STATE_RUNNING" &&
                             s.status != "RUN_STATE_RUNNING");

    watch_updated_[k] = s.updated_at;
    watch_status_[k] = s.status;

    if (phone_active) {
      watch_pending_new_.erase(k);
      continue;
    }

    std::string custom_title = GetCustomSessionTitle(s.tool_id, s.session_id);
    std::string eff_title = custom_title.empty() ? s.title : custom_title;
    if (IsTemporarySessionTitle(eff_title)) {
      watch_pending_new_.erase(k);
      continue;
    }

    if (is_new) {
      // Debounce brand-new desktop sessions by one poll cycle (~4s) so short-lived
      // smoke-test / temporary sessions deleted right away are never pushed to the phone.
      watch_pending_new_.insert(k);
      continue;
    }

    if (!was_pending && !updated_changed && !finished_running) continue;
    watch_pending_new_.erase(k);

    std::string proj_name, proj_path;
    resolve_project(s, &proj_name, &proj_path);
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
