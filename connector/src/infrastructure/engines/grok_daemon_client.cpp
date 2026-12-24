#include "infrastructure/engines/grok_daemon_client.hpp"

#include "infrastructure/os/engine_helpers.hpp"
#include "infrastructure/storage/json_sqlite_helpers.hpp"
#include "shell_util.hpp"

#include <algorithm>
#include <atomic>
#include <cctype>
#include <chrono>
#include <condition_variable>
#include <cstdint>
#include <filesystem>
#include <mutex>
#include <thread>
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
                                   const ToolProgressFn& on_progress) {
  ActionResult res;
  res.tool_id = "cursor";
  res.session_id = session_id;
  res.mode = "desktop_live";
#ifdef _WIN32
  (void)socket_path;
  (void)prompt;
  (void)model;
  (void)on_progress;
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
      send_turn_id = JsonString(d, "turnId");
    }
    send_done = true;
    cv_send.notify_all();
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

}  // namespace agent_pocket
