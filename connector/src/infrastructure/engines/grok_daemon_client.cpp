#include "infrastructure/engines/grok_daemon_client.hpp"

#include "infrastructure/os/engine_helpers.hpp"
#include "infrastructure/storage/json_sqlite_helpers.hpp"
#include "infrastructure/storage/jsonl_mirror_store.hpp"
#include "shell_util.hpp"

#include <algorithm>
#include <atomic>
#include <cctype>
#include <chrono>
#include <condition_variable>
#include <cstdint>
#include <filesystem>
#include <fstream>
#include <mutex>
#include <thread>
#include <unordered_map>
#ifndef _WIN32
#include <signal.h>
#include <sys/wait.h>
#include <unistd.h>
#endif

namespace fs = std::filesystem;

namespace agent_pocket {

namespace {

bool IsDaemonAuthErrorText(const std::string& text) {
  std::string lower = text;
  std::transform(lower.begin(), lower.end(), lower.begin(),
                 [](unsigned char c) { return static_cast<char>(std::tolower(c)); });
  return lower.find("unauthenticated") != std::string::npos ||
         lower.find("authentication required") != std::string::npos ||
         lower.find("not logged in") != std::string::npos ||
         lower.find("unauthorized") != std::string::npos ||
         lower.find("sign in") != std::string::npos;
}

ExecResult GrokUnaryRpc(const std::string& socket_path,
                        const std::string& method,
                        const nlohmann::json& body,
                        int max_time_sec) {
  std::string cmd =
      "curl -sS --max-time " + std::to_string(max_time_sec) +
      " --unix-socket " + ShellQuote(socket_path) +
      " --http2-prior-knowledge -H " + ShellQuote("Content-Type: application/json") +
      " -d " + ShellQuote(body.dump()) + " " +
      ShellQuote("http://localhost/agent.v1.AgentHostService/" + method);
  return RunCommand(cmd, "", (max_time_sec + 2) * 1000);
}

#ifndef _WIN32
bool ReadExactFd(int fd, void* dst, size_t n) {
  char* out = static_cast<char*>(dst);
  size_t got = 0;
  while (got < n) {
    ssize_t r = ::read(fd, out + got, n - got);
    if (r <= 0) return false;
    got += static_cast<size_t>(r);
  }
  return true;
}
#endif

}  // namespace

std::string FindGrokDaemonSocket() {
#ifdef _WIN32
  return "";
#else
  const std::string home = HomeDir();
  if (home.empty()) return "";
  const std::vector<std::string> candidates = {
      home + "/.grok/agent-host-daemon/daemon.sock",
      home + "/.molten-glass/daemon.sock",
      home + "/.cursor-agents/daemon.sock",
  };
  for (const auto& p : candidates) {
    std::error_code ec;
    if (fs::is_socket(p, ec)) return p;
  }
  return "";
#endif
}

GrokDaemonProbeResult ProbeGrokDaemon() {
  GrokDaemonProbeResult res;
  res.socket_path = FindGrokDaemonSocket();
  if (res.socket_path.empty()) return res;

  auto r = GrokUnaryRpc(res.socket_path, "ListModels", nlohmann::json::object(), 3);
  if (r.exit_code != 0) {
    res.error_detail = Trim(r.stderr_text.empty() ? r.stdout_text : r.stderr_text);
    return res;
  }
  nlohmann::json data;
  if (!ParseJsonText(r.stdout_text, &data) || !data.is_object()) {
    res.error_detail = "invalid json";
    return res;
  }
  if (data.contains("code") && !data.contains("models")) {
    res.error_detail = JsonString(data, "code") + ":" + JsonString(data, "message");
    res.status = IsDaemonAuthErrorText(res.error_detail)
                     ? GrokDaemonStatus::kUnauthenticated
                     : GrokDaemonStatus::kUnavailable;
    return res;
  }
  if (data.contains("models") && data["models"].is_array()) {
    for (const auto& m : data["models"]) {
      if (!m.is_object()) continue;
      std::string mid = Trim(JsonString(m, "modelId"));
      if (mid == "default") mid = "auto";
      if (!mid.empty() &&
          std::find(res.models.begin(), res.models.end(), mid) == res.models.end()) {
        res.models.push_back(mid);
      }
      if (res.models.size() >= 12) break;
    }
  }
  if (res.models.empty()) res.models = {"auto"};
  res.status = GrokDaemonStatus::kReady;
  return res;
}

std::vector<SessionSummary> ListGrokDaemonSessions(const std::string& socket_path, int limit) {
  if (socket_path.empty()) return {};
  auto r = GrokUnaryRpc(socket_path, "ListSessions",
                        {{"limit", limit}, {"allWorkspaces", true}}, 4);
  if (r.exit_code != 0) return {};
  nlohmann::json data;
  if (!ParseJsonText(r.stdout_text, &data) || !data.is_object() ||
      !data.contains("sessions") || !data["sessions"].is_array()) {
    return {};
  }
  std::vector<SessionSummary> out;
  for (const auto& s : data["sessions"]) {
    if (!s.is_object()) continue;
    std::string sid = Trim(JsonString(s, "sessionId"));
    if (sid.empty()) continue;
    SessionSummary ss;
    ss.tool_id = "cursor";
    ss.session_id = sid;
    std::string title = SanitizeInlineText(JsonString(s, "title"));
    ss.title = title.empty() ? sid : title;
    if (s.contains("workspace") && s["workspace"].is_object() &&
        s["workspace"].contains("workspacePaths") && s["workspace"]["workspacePaths"].is_array() &&
        !s["workspace"]["workspacePaths"].empty() &&
        s["workspace"]["workspacePaths"][0].is_string()) {
      ss.project_path = StripTrailingSlash(s["workspace"]["workspacePaths"][0].get<std::string>());
    }
    ss.updated_at = JsonString(s, "updatedAt", JsonString(s, "createdAt"));
    std::string st_raw = JsonString(s, "status");
    ss.status = (st_raw.find("RUNNING") != std::string::npos) ? "RUN_STATE_RUNNING" : "grok_desktop";
    out.push_back(std::move(ss));
    if (static_cast<int>(out.size()) >= limit) break;
  }
  return out;
}

bool CreateGrokDaemonSession(const std::string& socket_path,
                             const std::string& cwd,
                             std::string* out_session_id,
                             std::string* out_error,
                             bool* out_is_auth_error) {
  if (out_is_auth_error) *out_is_auth_error = false;
  if (socket_path.empty()) return false;
  std::string sid = GenerateUuidV4();
  nlohmann::json body = {{"sessionId", sid}};
  if (!cwd.empty()) {
    body["sessionOptions"] = {{"workspacePaths", nlohmann::json::array({cwd})}};
  }
  auto r = GrokUnaryRpc(socket_path, "CreateSession", body, 8);
  nlohmann::json data;
  bool parsed = ParseJsonText(r.stdout_text, &data) && data.is_object();
  if (r.exit_code == 0 && (!parsed || JsonString(data, "code").empty())) {
    if (out_session_id) *out_session_id = sid;
    return true;
  }
  std::string err = parsed && !JsonString(data, "code").empty()
                        ? (JsonString(data, "code") + ": " + JsonString(data, "message"))
                        : Trim(r.stderr_text.empty() ? r.stdout_text : r.stderr_text);
  if (out_error) *out_error = err;
  if (out_is_auth_error) *out_is_auth_error = IsDaemonAuthErrorText(err);
  return false;
}

ActionResult SendGrokDaemonMessage(const std::string& socket_path,
                                   const std::string& session_id,
                                   const std::string& prompt,
                                   const std::string& model,
                                   const ToolProgressFn& on_progress,
                                   const std::function<void()>& on_accepted) {
  ActionResult res;
  res.tool_id = "cursor";
  res.session_id = session_id;
  res.mode = "desktop_live";
#ifdef _WIN32
  (void)socket_path;
  (void)prompt;
  (void)model;
  (void)on_progress;
  (void)on_accepted;
  res.error_code = "UNSUPPORTED";
  res.error_message = "Windows 端不支持 Unix Socket 守护进程通信";
  return res;
#else
  int in_pipe[2] = {-1, -1};
  int out_pipe[2] = {-1, -1};
  if (::pipe(in_pipe) != 0 || ::pipe(out_pipe) != 0) {
    if (in_pipe[0] >= 0) { ::close(in_pipe[0]); ::close(in_pipe[1]); }
    res.error_code = "SEND_FAILED";
    res.error_message = "无法创建管道连接 Grok Build 守护进程";
    return res;
  }
  pid_t pid = ::fork();
  if (pid < 0) {
    ::close(in_pipe[0]); ::close(in_pipe[1]);
    ::close(out_pipe[0]); ::close(out_pipe[1]);
    res.error_code = "SEND_FAILED";
    res.error_message = "fork 失败";
    return res;
  }
  if (pid == 0) {
    ::dup2(in_pipe[0], STDIN_FILENO);
    ::dup2(out_pipe[1], STDOUT_FILENO);
    ::close(in_pipe[0]); ::close(in_pipe[1]);
    ::close(out_pipe[0]); ::close(out_pipe[1]);
    ::execlp("curl", "curl", "-sS", "-N", "--max-time", "1800",
             "--unix-socket", socket_path.c_str(), "--http2-prior-knowledge",
             "-H", "Content-Type: application/connect+json", "--data-binary", "@-",
             "http://localhost/agent.v1.AgentHostService/AttachSession",
             static_cast<char*>(nullptr));
    _exit(127);
  }
  ::close(in_pipe[0]);
  ::close(out_pipe[1]);

  std::string req_bytes = nlohmann::json({{"sessionId", session_id}}).dump();
  uint32_t len = static_cast<uint32_t>(req_bytes.size());
  uint8_t hdr[5] = {
      0,
      static_cast<uint8_t>((len >> 24) & 0xFF),
      static_cast<uint8_t>((len >> 16) & 0xFF),
      static_cast<uint8_t>((len >> 8) & 0xFF),
      static_cast<uint8_t>(len & 0xFF),
  };
  (void)::write(in_pipe[1], hdr, sizeof(hdr));
  (void)::write(in_pipe[1], req_bytes.data(), req_bytes.size());
  ::close(in_pipe[1]);

  std::mutex mu;
  std::condition_variable cv_attached;
  std::condition_variable cv_send;
  bool attached_ready = false;
  bool send_done = false;
  bool send_ok = false;
  std::string send_turn_id;
  std::string send_err;

  std::thread sender([&]() {
    {
      std::unique_lock<std::mutex> lk(mu);
      cv_attached.wait_for(lk, std::chrono::seconds(1), [&]() { return attached_ready; });
    }
    nlohmann::json body = {{"sessionId", session_id}, {"text", prompt}};
    if (!model.empty() && model != "auto") body["modelId"] = model;
    auto r = GrokUnaryRpc(socket_path, "SendMessage", body, 15);
    nlohmann::json d;
    bool parsed = ParseJsonText(r.stdout_text, &d) && d.is_object();
    bool accepted_now = false;
    {
      std::lock_guard<std::mutex> lk(mu);
      if (r.exit_code != 0) {
        send_err = Trim(r.stderr_text.empty() ? r.stdout_text : r.stderr_text);
        ::kill(pid, SIGTERM);
      } else if (!parsed) {
        send_err = "invalid json from SendMessage";
        ::kill(pid, SIGTERM);
      } else if (!JsonString(d, "code").empty()) {
        send_err = JsonString(d, "code") + ": " + JsonString(d, "message");
        ::kill(pid, SIGTERM);
      } else {
        send_ok = true;
        accepted_now = true;
        send_turn_id = JsonString(d, "turnId");
      }
      send_done = true;
      cv_send.notify_all();
    }
    if (accepted_now && on_accepted) on_accepted();
  });

  std::string accumulated;
  bool turn_active = false;
  std::string err_msg;
  uint8_t frame_hdr[5];
  while (ReadExactFd(out_pipe[0], frame_hdr, sizeof(frame_hdr))) {
    uint8_t flags = frame_hdr[0];
    uint32_t flen = (static_cast<uint32_t>(frame_hdr[1]) << 24) |
                    (static_cast<uint32_t>(frame_hdr[2]) << 16) |
                    (static_cast<uint32_t>(frame_hdr[3]) << 8) |
                    static_cast<uint32_t>(frame_hdr[4]);
    if (flen > 16 * 1024 * 1024) break;
    std::string payload(flen, '\0');
    if (flen > 0 && !ReadExactFd(out_pipe[0], payload.data(), flen)) break;
    if (flags & 2) {
      nlohmann::json end_obj;
      if (ParseJsonText(payload, &end_obj) && end_obj.is_object() && end_obj.contains("error")) {
        const auto& e = end_obj["error"];
        err_msg = e.is_object() ? JsonString(e, "message", e.dump()) : e.dump();
      }
      break;
    }
    nlohmann::json ev;
    if (!ParseJsonText(payload, &ev) || !ev.is_object()) continue;
    {
      std::lock_guard<std::mutex> lk(mu);
      if (!attached_ready) {
        attached_ready = true;
        cv_attached.notify_all();
      }
    }
    if (ev.contains("turnStarted") && ev["turnStarted"].is_object()) {
      std::unique_lock<std::mutex> lk(mu);
      cv_send.wait_for(lk, std::chrono::seconds(2), [&]() { return send_done; });
      std::string tid = JsonString(ev["turnStarted"], "turnId");
      if (send_ok && (send_turn_id.empty() || tid.empty() || tid == send_turn_id)) {
        turn_active = true;
      }
    }
    if (turn_active && ev.contains("interactionUpdate") && ev["interactionUpdate"].is_object()) {
      const auto& iu = ev["interactionUpdate"];
      if (iu.contains("textDelta") && iu["textDelta"].is_object()) {
        std::string txt = JsonString(iu["textDelta"], "text");
        if (!txt.empty()) {
          accumulated += txt;
          if (on_progress) on_progress(session_id, accumulated);
        }
      }
      if (iu.contains("turnEnded") || iu.contains("turnCompleted")) break;
      if (iu.contains("turnFailed") || iu.contains("error")) {
        err_msg = iu.contains("turnFailed") ? iu["turnFailed"].dump() : iu["error"].dump();
        break;
      }
    }
    if (turn_active && ev.contains("turnSettled") && ev["turnSettled"].is_object()) {
      std::string stid = JsonString(ev["turnSettled"], "turnId");
      if (send_turn_id.empty() || stid.empty() || stid == send_turn_id) {
        std::string outcome = JsonString(ev["turnSettled"], "outcome");
        if (outcome.find("FAIL") != std::string::npos ||
            outcome.find("ERROR") != std::string::npos) {
          err_msg = ev["turnSettled"].dump();
        }
        break;
      }
    }
  }

  ::close(out_pipe[0]);
  ::kill(pid, SIGTERM);
  int st = 0;
  ::waitpid(pid, &st, 0);
  if (sender.joinable()) sender.join();

  if (send_done && !send_ok) {
    if (IsDaemonAuthErrorText(send_err)) {
      res.error_code = "AUTH_REQUIRED";
      res.error_message = "Grok Build 桌面端尚未登录授权，请先在电脑 Grok Build 完成登录";
      return res;
    }
    res.error_code = "SEND_FAILED";
    res.error_message = send_err.empty() ? "Grok Build 桌面端发送失败" : send_err;
    return res;
  }
  if (!err_msg.empty() && accumulated.empty()) {
    res.error_code = "SEND_FAILED";
    res.error_message = err_msg;
    return res;
  }
  res.ok = true;
  res.reply_text = accumulated.empty() ? "Grok Build 已执行完成（可在桌面端查看详情）" : accumulated;
  return res;
#endif
}

bool DeleteGrokDaemonSession(const std::string& socket_path,
                             const std::string& session_id,
                             std::string* out_error) {
  if (socket_path.empty() || session_id.empty()) return false;
  auto r = GrokUnaryRpc(socket_path, "DeleteSession", {{"sessionId", session_id}}, 6);
  nlohmann::json d;
  bool parsed = ParseJsonText(r.stdout_text, &d) && d.is_object();
  if (r.exit_code == 0 && (!parsed || JsonString(d, "code").empty())) return true;
  if (out_error) {
    *out_error = parsed && !JsonString(d, "code").empty()
                     ? (JsonString(d, "code") + ": " + JsonString(d, "message"))
                     : Trim(r.stdout_text.empty() ? r.stderr_text : r.stdout_text);
  }
  return false;
}

namespace {

struct TrackedTurn {
  uint64_t seq = 0;
  std::string user_text;
  std::string assistant_text;
  size_t base_user_count = 0;
  bool completed = false;
  int64_t started_at_ms = 0;
  int64_t updated_at_ms = 0;
};

struct TrackedTurnStore {
  std::mutex mu;
  uint64_t next_seq = 1;
  std::unordered_map<std::string, std::vector<TrackedTurn>> by_sid;
};

TrackedTurnStore& TurnStore() {
  static TrackedTurnStore store;
  return store;
}

void UpdateTrackedTurn(const std::string& session_id, uint64_t turn_seq,
                       const std::string& assistant_text, bool mark_completed) {
  if (session_id.empty() || turn_seq == 0) return;
  auto& st = TurnStore();
  std::lock_guard<std::mutex> lk(st.mu);
  auto it = st.by_sid.find(session_id);
  if (it == st.by_sid.end()) return;
  for (auto& t : it->second) {
    if (t.seq != turn_seq) continue;
    std::string trimmed = Trim(assistant_text);
    if (!mark_completed || !trimmed.empty()) t.assistant_text = std::move(trimmed);
    if (mark_completed) t.completed = true;
    t.updated_at_ms = JsonlMirrorStore::NowMs();
    break;
  }
}

void AppendMirrorFallback(const std::string& session_id, int64_t native_mtime_ms,
                          int64_t cutoff_ts_ms, const std::vector<SessionMessage>& native_msgs,
                          std::vector<SessionMessage>* out) {
  std::ifstream in(JsonlMirrorStore::MirrorDir("cursor") + "/" +
                   JsonlMirrorStore::SanitizeKey(session_id) + ".jsonl");
  if (!in.is_open()) return;
  bool last_user_missing = false;
  std::string line;
  while (std::getline(in, line)) {
    nlohmann::json d;
    if (!ParseJsonText(line, &d) || !d.is_object() || JsonString(d, "type") == "meta") continue;
    std::string role = JsonString(d, "role");
    std::string txt = Trim(JsonString(d, "text"));
    int64_t ts = JsonInt64(d, "ts", 0);
    if ((role != "user" && role != "assistant") || txt.empty()) continue;
    if (cutoff_ts_ms > 0 && ts >= cutoff_ts_ms) continue;
    if (!native_msgs.empty() && native_mtime_ms > 0 && ts <= native_mtime_ms) continue;
    if (role == "user") {
      bool in_tail = false;
      size_t start = native_msgs.size() > 20 ? native_msgs.size() - 20 : 0;
      for (size_t i = start; i < native_msgs.size(); ++i) {
        if (native_msgs[i].role == "user" && Trim(native_msgs[i].text) == txt) in_tail = true;
      }
      last_user_missing = !in_tail;
      if (in_tail) continue;
    } else if (!last_user_missing && (native_msgs.empty() || native_msgs.back().role != "user")) {
      continue;
    }
    if (!out->empty() && out->back().role == role &&
        (Trim(out->back().text) == txt ||
         (role == "assistant" && out->back().text.find(txt) != std::string::npos))) {
      continue;
    }
    out->push_back({std::move(role), std::move(txt)});
  }
}

}  // namespace

uint64_t BeginGrokTrackedTurn(const std::string& session_id, const std::string& user_text,
                              size_t base_user_count) {
  if (session_id.empty()) return 0;
  auto& st = TurnStore();
  std::lock_guard<std::mutex> lk(st.mu);
  if (st.by_sid.size() > 64) st.by_sid.clear();
  uint64_t seq = st.next_seq++;
  int64_t now = JsonlMirrorStore::NowMs();
  st.by_sid[session_id].push_back({seq, Trim(user_text), "", base_user_count, false, now, now});
  return seq;
}

void UpdateGrokTrackedTurnAssistant(const std::string& session_id, uint64_t turn_seq,
                                    const std::string& assistant_text) {
  UpdateTrackedTurn(session_id, turn_seq, assistant_text, false);
}

void CompleteGrokTrackedTurn(const std::string& session_id, uint64_t turn_seq,
                             const std::string& assistant_text) {
  UpdateTrackedTurn(session_id, turn_seq, assistant_text, true);
}

void CancelGrokTrackedTurn(const std::string& session_id, uint64_t turn_seq) {
  if (session_id.empty() || turn_seq == 0) return;
  auto& st = TurnStore();
  std::lock_guard<std::mutex> lk(st.mu);
  auto it = st.by_sid.find(session_id);
  if (it == st.by_sid.end()) return;
  auto& vec = it->second;
  vec.erase(std::remove_if(vec.begin(), vec.end(),
                           [&](const TrackedTurn& t) { return t.seq == turn_seq; }),
            vec.end());
  if (vec.empty()) st.by_sid.erase(it);
}

void ClearGrokTrackedSession(const std::string& session_id) {
  if (session_id.empty()) return;
  auto& st = TurnStore();
  std::lock_guard<std::mutex> lk(st.mu);
  st.by_sid.erase(session_id);
}

bool HasActiveGrokTrackedTurn(const std::string& session_id) {
  if (session_id.empty()) return false;
  auto& st = TurnStore();
  std::lock_guard<std::mutex> lk(st.mu);
  auto it = st.by_sid.find(session_id);
  if (it == st.by_sid.end()) return false;
  for (const auto& t : it->second) {
    if (!t.completed) return true;
  }
  return false;
}

std::vector<SessionMessage> MergeGrokSessionMessages(const std::string& session_id,
                                                     const std::string& native_path,
                                                     std::vector<SessionMessage> native_msgs,
                                                     int max_messages) {
  std::vector<size_t> user_pos;
  for (size_t i = 0; i < native_msgs.size(); ++i) {
    if (native_msgs[i].role == "user") user_pos.push_back(i);
  }
  auto& st = TurnStore();
  int64_t cutoff_ts_ms = 0;
  {
    std::lock_guard<std::mutex> lk(st.mu);
    auto it = st.by_sid.find(session_id);
    if (it != st.by_sid.end() && !it->second.empty()) cutoff_ts_ms = it->second.front().started_at_ms;
  }
  std::vector<SessionMessage> out = native_msgs;
  AppendMirrorFallback(session_id, native_path.empty() ? 0 : FileMtimeMs(native_path),
                       cutoff_ts_ms, native_msgs, &out);
  {
    std::lock_guard<std::mutex> lk(st.mu);
    auto it = st.by_sid.find(session_id);
    if (it != st.by_sid.end()) {
      size_t cursor = 0;
      int64_t now_ms = JsonlMirrorStore::NowMs();
      std::vector<TrackedTurn> remaining;
      for (auto& t : it->second) {
        size_t matched = user_pos.size();
        for (size_t u = std::max(t.base_user_count, cursor); u < user_pos.size(); ++u) {
          if (Trim(native_msgs[user_pos[u]].text) == t.user_text) { matched = u; break; }
        }
        if (matched == user_pos.size() && t.base_user_count > cursor) {
          for (size_t u = cursor; u < user_pos.size(); ++u) {
            if (Trim(native_msgs[user_pos[u]].text) == t.user_text) { matched = u; break; }
          }
        }
        if (matched < user_pos.size()) {
          cursor = matched + 1;
          size_t end_i = (matched + 1 < user_pos.size()) ? user_pos[matched + 1] : native_msgs.size();
          bool has_asst = false;
          for (size_t i = user_pos[matched] + 1; i < end_i; ++i) {
            if (native_msgs[i].role == "assistant") { has_asst = true; break; }
          }
          if (!has_asst && !t.assistant_text.empty()) {
            if (out.empty() || out.back().role != "assistant" ||
                Trim(out.back().text) != t.assistant_text) {
              out.push_back({"assistant", t.assistant_text});
            }
          }
          if (!(t.completed && has_asst)) remaining.push_back(std::move(t));
        } else {
          bool tail_has_user = false;
          bool tail_has_asst = false;
          for (size_t i = out.size(); i > 0; --i) {
            if (out[i - 1].role == "user") {
              if (Trim(out[i - 1].text) == t.user_text) {
                tail_has_user = true;
                for (size_t j = i; j < out.size(); ++j) {
                  if (out[j].role == "assistant" && !Trim(out[j].text).empty()) {
                    tail_has_asst = true;
                    break;
                  }
                }
              }
              break;
            }
          }
          if (!tail_has_user && !t.user_text.empty()) out.push_back({"user", t.user_text});
          if (!tail_has_asst && !t.assistant_text.empty()) {
            out.push_back({"assistant", t.assistant_text});
          }
          if (!t.completed || (now_ms - t.updated_at_ms) < 30 * 60 * 1000) {
            remaining.push_back(std::move(t));
          }
        }
      }
      if (remaining.empty()) st.by_sid.erase(it);
      else it->second = std::move(remaining);
    }
  }
  if (max_messages > 0 && static_cast<int>(out.size()) > max_messages) {
    out.erase(out.begin(), out.end() - max_messages);
  }
  return out;
}

}  // namespace agent_pocket
