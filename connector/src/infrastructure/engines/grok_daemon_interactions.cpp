#include "infrastructure/engines/grok_daemon_interactions.hpp"

#include "infrastructure/storage/jsonl_mirror_store.hpp"

#include "infrastructure/os/engine_helpers.hpp"
#include "infrastructure/storage/json_sqlite_helpers.hpp"
#include "shell_util.hpp"

#include <algorithm>
#include <cctype>
#include <cstdint>
#include <filesystem>
#include <fstream>
#include <mutex>
#include <sstream>
#include <unordered_map>
#ifndef _WIN32
#include <signal.h>
#include <sys/wait.h>
#include <unistd.h>
#endif

namespace agent_pocket {

namespace {

std::string CacheKey(const std::string& sid, const std::string& iid) { return sid + ":" + iid; }

ExecResult GrokInteractionRpc(const std::string& socket_path,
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

std::string RiskForShell(const std::string& cmd) {
  std::string lo = cmd;
  std::transform(lo.begin(), lo.end(), lo.begin(),
                 [](unsigned char c) { return static_cast<char>(std::tolower(c)); });
  for (const char* kw : {"rm -rf", "sudo ", "git push --force", "git reset --hard",
                         "dd if=", "mkfs", "chmod 777"}) {
    if (lo.find(kw) != std::string::npos) return "high";
  }
  return "medium";
}

#ifndef _WIN32
bool ReadExactBytes(int fd, void* dst, size_t n) {
  char* out = static_cast<char*>(dst);
  size_t got = 0;
  while (got < n) {
    ssize_t r = ::read(fd, out + got, n - got);
    if (r <= 0) return false;
    got += static_cast<size_t>(r);
  }
  return true;
}

std::string FetchFirstInteractionFrame(const std::string& socket_path,
                                       const std::string& session_id) {
  int in_pipe[2] = {-1, -1};
  int out_pipe[2] = {-1, -1};
  if (::pipe(in_pipe) != 0 || ::pipe(out_pipe) != 0) {
    if (in_pipe[0] >= 0) { ::close(in_pipe[0]); ::close(in_pipe[1]); }
    return "";
  }
  pid_t pid = ::fork();
  if (pid < 0) {
    ::close(in_pipe[0]); ::close(in_pipe[1]);
    ::close(out_pipe[0]); ::close(out_pipe[1]);
    return "";
  }
  if (pid == 0) {
    ::dup2(in_pipe[0], STDIN_FILENO);
    ::dup2(out_pipe[1], STDOUT_FILENO);
    ::close(in_pipe[0]); ::close(in_pipe[1]);
    ::close(out_pipe[0]); ::close(out_pipe[1]);
    ::execlp("curl", "curl", "-sS", "-N", "--max-time", "2",
             "--unix-socket", socket_path.c_str(), "--http2-prior-knowledge",
             "-H", "Content-Type: application/connect+json", "--data-binary", "@-",
             "http://localhost/agent.v1.AgentHostService/WatchSessionInteractions",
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

  std::string payload;
  uint8_t frame_hdr[5];
  if (ReadExactBytes(out_pipe[0], frame_hdr, sizeof(frame_hdr))) {
    uint8_t flags = frame_hdr[0];
    uint32_t flen = (static_cast<uint32_t>(frame_hdr[1]) << 24) |
                    (static_cast<uint32_t>(frame_hdr[2]) << 16) |
                    (static_cast<uint32_t>(frame_hdr[3]) << 8) |
                    static_cast<uint32_t>(frame_hdr[4]);
    if (!(flags & 2) && flen > 0 && flen <= 4 * 1024 * 1024) {
      payload.resize(flen);
      if (!ReadExactBytes(out_pipe[0], payload.data(), flen)) payload.clear();
    }
  }
  ::close(out_pipe[0]);
  ::kill(pid, SIGTERM);
  int st = 0;
  ::waitpid(pid, &st, 0);
  return payload;
}
#endif

std::string SummarizeToolBlocks(const nlohmann::json& blocks) {
  std::vector<std::string> notes;
  if (!blocks.is_array()) return "";
  for (const auto& b : blocks) {
    if (!b.is_object() || JsonString(b, "type") != "tool_use") continue;
    std::string name = JsonString(b, "name");
    const nlohmann::json inp =
        (b.contains("input") && b["input"].is_object()) ? b["input"] : nlohmann::json::object();
    if (name == "Write" || name == "Edit" || name == "StrReplace" || name == "MultiEdit" ||
        name == "Delete" || name == "CreateFile") {
      std::string p = Trim(JsonString(inp, "path"));
      if (p.empty()) p = Trim(JsonString(inp, "file_path"));
      if (p.empty()) p = Trim(JsonString(inp, "target_file"));
      if (!p.empty()) notes.push_back("`" + name + "` `" + p + "`");
    } else if (name == "Shell" || name == "Bash" || name == "RunCommand") {
      std::string cmd = Trim(JsonString(inp, "command"));
      size_t nl = cmd.find('\n');
      if (nl != std::string::npos) cmd = cmd.substr(0, nl);
      if (cmd.size() > 80) cmd = JsonlMirrorStore::TruncateUtf8Safe(cmd, 80);
      if (!cmd.empty()) notes.push_back("`" + name + "` `" + cmd + "`");
    }
    if (notes.size() >= 4) break;
  }
  if (notes.empty()) return "";
  std::string out = "已执行操作：";
  for (size_t i = 0; i < notes.size(); ++i) {
    if (i > 0) out += " · ";
    out += notes[i];
  }
  return out;
}

}  // namespace

void GrokDaemonInteractionAdapter::RememberMeta(const std::string& sid,
                                                const std::string& iid,
                                                const std::string& kind,
                                                const std::string& allowlist_json) {
  std::lock_guard<std::mutex> lk(cache_mu_);
  if (interaction_cache_.size() > 256) interaction_cache_.clear();
  interaction_cache_[CacheKey(sid, iid)] = {kind, allowlist_json};
}

GrokDaemonInteractionAdapter::CachedInteractionMeta GrokDaemonInteractionAdapter::LookupMeta(
    const std::string& sid, const std::string& iid) {
  std::lock_guard<std::mutex> lk(cache_mu_);
  auto it = interaction_cache_.find(CacheKey(sid, iid));
  if (it != interaction_cache_.end()) return it->second;
  return {"exec", "[]"};
}

void GrokDaemonInteractionAdapter::ForgetMeta(const std::string& sid, const std::string& iid) {
  std::lock_guard<std::mutex> lk(cache_mu_);
  interaction_cache_.erase(CacheKey(sid, iid));
}

PendingInteraction GrokDaemonInteractionAdapter::DetectPendingApproval(
    const std::string& socket_path, const std::string& session_id) {
  PendingInteraction out;
#ifdef _WIN32
  (void)socket_path;
  (void)session_id;
  return out;
#else
  if (socket_path.empty() || session_id.empty()) return out;
  std::string payload = FetchFirstInteractionFrame(socket_path, session_id);
  nlohmann::json ev;
  if (payload.empty() || !ParseJsonText(payload, &ev) || !ev.is_object()) return out;

  const nlohmann::json* container = nullptr;
  if (ev.contains("snapshot") && ev["snapshot"].is_object()) container = &ev["snapshot"];
  else if (ev.contains("state") && ev["state"].is_object()) container = &ev["state"];
  if (!container || !container->contains("interactions") ||
      !(*container)["interactions"].is_array()) {
    return out;
  }

  for (const auto& it : (*container)["interactions"]) {
    if (!it.is_object()) continue;
    std::string iid = Trim(JsonString(it, "interactionId"));
    if (iid.empty()) continue;

    if (it.contains("execApproval") && it["execApproval"].is_object()) {
      const auto& exec_a = it["execApproval"];
      const nlohmann::json op = (exec_a.contains("operation") && exec_a["operation"].is_object())
                                    ? exec_a["operation"]
                                    : nlohmann::json::object();
      nlohmann::json offered =
          (exec_a.contains("offeredAllowlistEntries") && exec_a["offeredAllowlistEntries"].is_array())
              ? exec_a["offeredAllowlistEntries"]
              : nlohmann::json::array();

      std::string action_type = "tool_call";
      std::string action_title = "工具操作授权";
      std::string command, cwd, reason, detail;
      std::string risk = "medium";

      if (op.contains("shell") && op["shell"].is_object()) {
        const auto& sh = op["shell"];
        action_type = "shell_command";
        action_title = "执行终端命令";
        command = Trim(JsonString(sh, "command"));
        cwd = Trim(JsonString(sh, "workingDirectory"));
        std::string r_part = Trim(JsonString(sh, "reason"));
        std::string na_part;
        if (sh.contains("notAllowedCommands") && sh["notAllowedCommands"].is_array() &&
            !sh["notAllowedCommands"].empty()) {
          na_part = "不在允许列表中: ";
          size_t n = 0;
          for (const auto& x : sh["notAllowedCommands"]) {
            if (n >= 8) break;
            if (n++ > 0) na_part += ", ";
            na_part += x.is_string() ? x.get<std::string>() : x.dump();
          }
        }
        reason = (!r_part.empty() && !na_part.empty()) ? (r_part + " · " + na_part)
                                                       : (!r_part.empty() ? r_part : na_part);
        risk = RiskForShell(command);
        detail = command;
        if (offered.empty() && sh.contains("suggestedAllowlistEntries") &&
            sh["suggestedAllowlistEntries"].is_array()) {
          offered = sh["suggestedAllowlistEntries"];
        }
      } else if (op.contains("write") && op["write"].is_object()) {
        const auto& wr = op["write"];
        action_type = "file_write";
        action_title = JsonBool(wr, "isNewFile") ? "创建文件" : "编辑文件";
        command = Trim(JsonString(wr, "path"));
        reason = Trim(JsonString(wr, "reason"));
        std::string diff_str = Trim(JsonString(wr, "diffString"));
        std::string after = Trim(JsonString(wr, "after"));
        detail = !diff_str.empty() ? JsonlMirrorStore::TruncateUtf8Safe(diff_str, 4000)
                                   : (!after.empty() ? JsonlMirrorStore::TruncateUtf8Safe(after, 4000) : command);
      } else if (op.contains("delete") && op["delete"].is_object()) {
        action_type = "file_delete";
        action_title = "删除文件";
        command = Trim(JsonString(op["delete"], "path"));
        detail = command;
        risk = "high";
      } else if (op.contains("read") && op["read"].is_object()) {
        action_type = "file_read";
        action_title = "读取文件";
        command = Trim(JsonString(op["read"], "path"));
        reason = Trim(JsonString(op["read"], "reason"));
        detail = command;
        risk = "low";
      } else if (op.contains("mcp") && op["mcp"].is_object()) {
        const auto& mc = op["mcp"];
        action_type = "mcp_tool";
        std::string tname = Trim(JsonString(mc, "toolTitle", JsonString(mc, "toolName")));
        std::string sname = Trim(JsonString(mc, "name"));
        std::string tool_name = JsonString(mc, "toolName");
        action_title = tname.empty() ? "调用 MCP 工具" : ("调用 MCP · " + tname);
        command = sname.empty() ? tool_name : (tool_name.empty() ? sname : (sname + "." + tool_name));
        reason = Trim(JsonString(mc, "reason"));
        detail = JsonlMirrorStore::TruncateUtf8Safe(
            mc.contains("args") ? mc["args"].dump() : "{}", 2000);
        risk = JsonBool(mc, "destructiveHint") ? "high" : "medium";
        std::string allow_entry = JsonString(mc, "allowlistEntry");
        if (offered.empty() && !allow_entry.empty()) offered.push_back(allow_entry);
      }

      nlohmann::json data = {
          {"approval_id", iid},   {"action_type", action_type}, {"action_title", action_title},
          {"command", command},   {"cwd", cwd},                 {"risk", risk},
          {"reason", reason},     {"detail", detail},
      };
      RememberMeta(session_id, iid, "exec", offered.dump());
      out.found = true;
      out.can_reply_remotely = true;
      out.data_json = data.dump();
      return out;
    }

    if (it.contains("workspaceHookApproval") && it["workspaceHookApproval"].is_object()) {
      const auto& hook_a = it["workspaceHookApproval"];
      std::string cmd = Trim(JsonString(hook_a, "command"));
      nlohmann::json data = {
          {"approval_id", iid},
          {"action_type", "workspace_hook"},
          {"action_title", "执行工作区 Hook"},
          {"command", cmd},
          {"cwd", Trim(JsonString(hook_a, "configPath"))},
          {"risk", "medium"},
          {"reason", Trim(JsonString(hook_a, "step"))},
          {"detail", cmd},
      };
      RememberMeta(session_id, iid, "workspace_hook", "[]");
      out.found = true;
      out.can_reply_remotely = true;
      out.data_json = data.dump();
      return out;
    }
  }
  return out;
#endif
}

ActionResult GrokDaemonInteractionAdapter::SubmitApprovalDecision(
    const std::string& socket_path,
    const std::string& session_id,
    const std::string& approval_id,
    const std::string& decision,
    const std::string& reason) {
  ActionResult res;
  res.tool_id = "cursor";
  res.session_id = session_id;
  res.mode = "desktop_live";
  if (socket_path.empty()) {
    res.error_code = "DAEMON_UNAVAILABLE";
    res.error_message = "Grok Build 桌面端守护进程未运行，无法提交审批";
    return res;
  }

  auto meta = LookupMeta(session_id, approval_id);
  bool approved = (decision == "allow_once" || decision == "allow_session");
  nlohmann::json body = {{"sessionId", session_id}, {"interactionId", approval_id}};
  if (meta.kind == "workspace_hook") {
    body["workspaceHookApproval"] = {{"approved", approved}};
  } else {
    nlohmann::json ea = {{"approved", approved}, {"answeredByThePerson", true}};
    if (!approved) {
      std::string r_trim = Trim(reason);
      ea["reason"] = r_trim.empty() ? "用户在手机端拒绝" : r_trim;
    } else if (decision == "allow_session") {
      nlohmann::json entries;
      if (ParseJsonText(meta.allowlist_json, &entries) && entries.is_array()) {
        nlohmann::json clean = nlohmann::json::array();
        for (const auto& x : entries) {
          std::string s = Trim(x.is_string() ? x.get<std::string>() : x.dump());
          if (!s.empty()) clean.push_back(s);
        }
        if (!clean.empty()) ea["allowlistEntries"] = std::move(clean);
      }
    }
    body["execApproval"] = std::move(ea);
  }

  auto r = GrokInteractionRpc(socket_path, "RespondToInteraction", body, 6);
  nlohmann::json d;
  bool parsed = ParseJsonText(r.stdout_text, &d) && d.is_object();
  if (r.exit_code == 0 && (!parsed || JsonString(d, "code").empty())) {
    if (decision == "abort") {
      GrokInteractionRpc(socket_path, "InterruptTurn", {{"sessionId", session_id}}, 4);
    }
    ForgetMeta(session_id, approval_id);
    res.ok = true;
    res.reply_text = "已将审批决定送达 Grok Build 桌面端";
    return res;
  }
  res.error_code = "APPROVAL_FAILED";
  std::string err = parsed && !JsonString(d, "code").empty()
                        ? (JsonString(d, "code") + ": " + JsonString(d, "message"))
                        : Trim(r.stderr_text.empty() ? r.stdout_text : r.stderr_text);
  res.error_message = err.empty() ? "Grok Build 审批提交失败" : err;
  return res;
}

bool GrokDaemonInteractionAdapter::IsSessionRunning(const std::string& socket_path,
                                                    const std::string& session_id) {
  if (socket_path.empty() || session_id.empty()) return false;
  auto r = GrokInteractionRpc(socket_path, "ListSessions",
                              {{"limit", 30}, {"allWorkspaces", true}}, 3);
  nlohmann::json data;
  if (r.exit_code != 0 || !ParseJsonText(r.stdout_text, &data) || !data.is_object() ||
      !data.contains("sessions") || !data["sessions"].is_array()) {
    return false;
  }
  for (const auto& s : data["sessions"]) {
    if (!s.is_object()) continue;
    if (JsonString(s, "sessionId") == session_id) {
      return JsonString(s, "status").find("RUNNING") != std::string::npos;
    }
  }
  return false;
}

std::vector<SessionMessage> GrokDaemonInteractionAdapter::ReadTranscriptMessages(
    const std::string& path, int max_messages) {
  std::vector<SessionMessage> out;
  if (path.empty()) return out;
  std::ifstream in(path);
  if (!in.is_open()) return out;

  std::string line;
  while (std::getline(in, line)) {
    std::string trimmed = Trim(line);
    if (trimmed.empty() || trimmed.front() != '{') continue;
    nlohmann::json d;
    if (!ParseJsonText(trimmed, &d) || !d.is_object()) continue;
    std::string role = JsonString(d, "role");
    if (role != "user" && role != "assistant") continue;
    if (!d.contains("message") || !d["message"].is_object() || !d["message"].contains("content")) {
      continue;
    }
    const auto& content = d["message"]["content"];
    std::string text;
    nlohmann::json blocks = nlohmann::json::array();
    if (content.is_string()) {
      text = Trim(content.get<std::string>());
    } else if (content.is_array()) {
      blocks = content;
      for (const auto& b : content) {
        if (!b.is_object() || JsonString(b, "type") != "text") continue;
        std::string t = Trim(JsonString(b, "text"));
        if (t.empty()) continue;
        if (!text.empty()) text += "\n\n";
        text += t;
      }
    } else {
      continue;
    }
    if (role == "user") {
      text = ExtractTagInner(text, "user_query");
    } else if (text.empty()) {
      text = SummarizeToolBlocks(blocks);
    }
    if (text.empty()) continue;
    if (!out.empty() && out.back().role == "assistant" && role == "assistant") {
      if (out.back().text.find(text) == std::string::npos) {
        out.back().text += "\n\n" + text;
      }
    } else {
      out.push_back({std::move(role), std::move(text)});
    }
  }
  if (max_messages > 0 && static_cast<int>(out.size()) > max_messages) {
    out.erase(out.begin(), out.end() - max_messages);
  }
  return out;
}

IGrokInteractionAdapter& DefaultGrokInteractionAdapter() {
  static GrokDaemonInteractionAdapter instance;
  return instance;
}

std::vector<std::string> FindAllGrokTranscriptPaths(const std::string& session_id) {
  std::vector<std::string> out;
  if (session_id.empty()) return out;
  namespace fs = std::filesystem;
  const std::string home = HomeDir();
  const std::string exact_name = session_id + ".jsonl";
  struct Candidate {
    std::string path;
    bool exact = false;
    int64_t mt = 0;
    uintmax_t sz = 0;
  };
  std::vector<Candidate> cands;
  bool has_exact = false;
  std::error_code ec;
  for (const std::string& root :
       {home + "/.grok/agent-host-daemon/projects", home + "/.cursor/projects"}) {
    if (!fs::is_directory(root, ec)) continue;
    for (const auto& entry : fs::recursive_directory_iterator(
             root, fs::directory_options::skip_permission_denied, ec)) {
      if (!entry.is_regular_file(ec)) continue;
      if (entry.path().parent_path().filename().string() == "subagents") continue;
      std::string fn = entry.path().filename().string();
      bool exact = (fn == exact_name);
      bool prefix = !exact && fn.size() > 6 && fn.rfind(session_id, 0) == 0 &&
                    fn.compare(fn.size() - 6, 6, ".jsonl") == 0;
      if (!exact && !prefix) continue;
      if (exact) has_exact = true;
      std::string p = entry.path().string();
      int64_t mt = FileMtimeMs(p);
      uintmax_t sz = fs::file_size(entry.path(), ec);
      if (ec) sz = 0;
      cands.push_back({std::move(p), exact, mt, sz});
    }
  }
  if (has_exact) {
    cands.erase(std::remove_if(cands.begin(), cands.end(),
                               [](const Candidate& c) { return !c.exact; }),
                cands.end());
  }
  std::sort(cands.begin(), cands.end(), [](const Candidate& a, const Candidate& b) {
    if (a.mt != b.mt) return a.mt < b.mt;
    return a.sz < b.sz;
  });
  out.reserve(cands.size());
  for (auto& c : cands) out.push_back(std::move(c.path));
  return out;
}

std::string FindLatestGrokTranscriptPath(const std::string& session_id) {
  auto paths = FindAllGrokTranscriptPaths(session_id);
  return paths.empty() ? std::string() : paths.back();
}

}  // namespace agent_pocket
