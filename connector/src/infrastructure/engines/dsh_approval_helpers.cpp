#include "infrastructure/engines/dsh_approval_helpers.hpp"

#include "infrastructure/engines/dsh_session_helpers.hpp"
#include "infrastructure/os/engine_helpers.hpp"
#include "infrastructure/storage/json_sqlite_helpers.hpp"
#include "shell_util.hpp"

#include <algorithm>
#include <cctype>
#include <chrono>
#include <map>
#include <mutex>
#include <sstream>
#include <unordered_map>
#include <vector>

namespace agent_pocket::dsh_detail {

namespace {

struct PendingSnapshotCache {
  std::mutex mu;
  int64_t fetched_ms = 0;
  bool bridge_ok = false;
  bool supports_approval = false;
  std::map<std::string, PendingInteraction> by_sid;
};

PendingSnapshotCache& ApprovalCache() {
  static PendingSnapshotCache cache;
  return cache;
}

int64_t NowSteadyMs() {
  return std::chrono::duration_cast<std::chrono::milliseconds>(
             std::chrono::steady_clock::now().time_since_epoch())
      .count();
}

std::string LowerAscii(std::string s) {
  std::transform(s.begin(), s.end(), s.begin(),
                 [](unsigned char c) { return static_cast<char>(std::tolower(c)); });
  return s;
}

std::string ClassifyDshActionType(const std::string& tool_name) {
  std::string lo = LowerAscii(tool_name);
  if (lo == "bash" || lo == "pwsh" || lo == "terminal_send" ||
      lo.find("bash") != std::string::npos || lo.find("shell") != std::string::npos ||
      lo.find("terminal") != std::string::npos) {
    return "shell_command";
  }
  if (lo.find("edit") != std::string::npos || lo.find("write") != std::string::npos ||
      lo.find("fs") != std::string::npos || lo.find("file") != std::string::npos) {
    return "file_write";
  }
  return "tool_call";
}

std::string ClassifyDshActionTitle(const std::string& action_type,
                                   const std::string& tool_name,
                                   const std::string& sandbox_perms) {
  if (sandbox_perms == "danger-full-access") {
    if (action_type == "shell_command") return "执行终端命令（高权限）";
    if (action_type == "file_write") return "文件写入操作（高权限）";
    return "敏感操作授权（danger-full-access）";
  }
  if (action_type == "shell_command") return "执行终端命令";
  if (action_type == "file_write") return "文件操作授权";
  return tool_name.empty() ? "工具操作授权" : ("工具操作授权 · " + tool_name);
}

std::string ClassifyDshRisk(const std::string& sandbox_perms,
                            const std::string& reason,
                            const std::string& command) {
  if (sandbox_perms == "danger-full-access" ||
      reason.find("danger-full-access") != std::string::npos) {
    return "high";
  }
  std::string lo = LowerAscii(command);
  for (const char* kw : {"rm -rf", "sudo ", "git push --force", "git reset --hard",
                         "dd if=", "mkfs", "chmod 777"}) {
    if (lo.find(kw) != std::string::npos) return "high";
  }
  return "medium";
}

PendingInteraction BuildInteractionJson(const std::string& approval_id,
                                        const std::string& tool_name,
                                        const std::string& command,
                                        const std::string& cwd,
                                        const std::string& reason,
                                        const std::string& sandbox_perms,
                                        const std::string& detail,
                                        bool can_reply) {
  PendingInteraction out;
  if (approval_id.empty()) return out;
  std::string action_type = ClassifyDshActionType(tool_name);
  nlohmann::json data = {
      {"approval_id", approval_id},
      {"action_type", action_type},
      {"action_title", ClassifyDshActionTitle(action_type, tool_name, sandbox_perms)},
      {"command", command},
      {"cwd", cwd},
      {"risk", ClassifyDshRisk(sandbox_perms, reason, command)},
      {"reason", reason},
      {"detail", detail.empty() ? command : detail},
      {"options", nlohmann::json::array({{{"id", "allow_once"}, {"label", "允许一次"}},
                                         {{"id", "deny"}, {"label", "拒绝"}}})},
  };
  out.found = true;
  out.can_reply_remotely = can_reply;
  out.data_json = data.dump();
  return out;
}

std::string ExtractCommandFromToolArgsJson(const std::string& tool_name,
                                           const std::string& raw_args) {
  nlohmann::json args;
  if (!ParseJsonText(raw_args, &args) || !args.is_object()) return "";
  std::string lo = LowerAscii(tool_name);
  if (lo == "terminal_send") {
    std::string t = Trim(JsonString(args, "text"));
    if (!t.empty()) return t;
  }
  for (const char* key : {"command", "cmd", "script", "path", "file_path", "target_file", "url"}) {
    std::string v = Trim(JsonString(args, key));
    if (!v.empty()) return v;
  }
  return "";
}

bool RefreshPendingCache(bool* out_supports_approval,
                         std::map<std::string, PendingInteraction>* out_map) {
  auto& cache = ApprovalCache();
  {
    std::lock_guard<std::mutex> lk(cache.mu);
    int64_t now = NowSteadyMs();
    if (cache.fetched_ms > 0 && (now - cache.fetched_ms) < 1200) {
      *out_supports_approval = cache.supports_approval;
      *out_map = cache.by_sid;
      return cache.bridge_ok;
    }
  }

  DshBridgeEndpoint bp = LoadDshBridgeConfig();
  bool bridge_ok = false;
  bool supports_approval = false;
  std::map<std::string, PendingInteraction> fresh;

  if (bp.port > 0 && !bp.token.empty()) {
    auto r = RunCommand(
        "curl -sS --max-time 2 -H " + ShellQuote("x-agent-pocket-token: " + bp.token) + " " +
            ShellQuote("http://127.0.0.1:" + std::to_string(bp.port) + "/pending"),
        "", 2500);
    nlohmann::json doc;
    if (r.exit_code == 0 && ParseJsonText(r.stdout_text, &doc) && doc.is_object() &&
        JsonBool(doc, "ok", false)) {
      bridge_ok = true;
      supports_approval = JsonBool(doc, "supportsApproval", false);
      if (doc.contains("approvals") && doc["approvals"].is_array()) {
        for (const auto& it : doc["approvals"]) {
          if (!it.is_object()) continue;
          std::string sid = NormalizeDshSessionId(JsonString(it, "sessionId"));
          std::string aid = Trim(JsonString(it, "approvalId"));
          if (sid.empty() || aid.empty() || fresh.count(sid) > 0) continue;
          std::string reason = Trim(JsonString(it, "displayReason"));
          if (reason.empty()) reason = Trim(JsonString(it, "reason"));
          fresh[sid] = BuildInteractionJson(
              aid, Trim(JsonString(it, "toolName")), Trim(JsonString(it, "command")),
              Trim(JsonString(it, "cwd")), reason, Trim(JsonString(it, "sandboxPermissions")),
              Trim(JsonString(it, "detail")), true);
        }
      }
    }
  }

  {
    std::lock_guard<std::mutex> lk(cache.mu);
    cache.fetched_ms = NowSteadyMs();
    cache.bridge_ok = bridge_ok;
    cache.supports_approval = supports_approval;
    cache.by_sid = fresh;
  }
  *out_supports_approval = supports_approval;
  *out_map = std::move(fresh);
  return bridge_ok;
}

PendingInteraction DetectPendingApprovalFromSessionFile(const std::string& norm_sid) {
  std::string path =
      FindSessionFileByPrefix(HomeDir() + "/.dsh/sessions", norm_sid, "session.v4.jsonl.zstd");
  if (path.empty()) {
    path = FindSessionFileByPrefix(HomeDir() + "/.dsh/sessions", norm_sid, "session.v3.jsonl.zstd");
  }
  if (path.empty()) return {};
  auto r = RunCommand(ShellQuote(FindZstdBin()) + " -dc " + ShellQuote(path), "", 4000);
  if (r.exit_code != 0) return {};

  struct AskedRec {
    std::string id;
    std::string tool_name;
    std::string call_id;
    std::string reason;
  };
  bool turn_open = false;
  std::vector<AskedRec> active_asks;
  std::unordered_map<std::string, std::pair<std::string, std::string>> call_args;

  std::istringstream iss(r.stdout_text);
  std::string line;
  while (std::getline(iss, line)) {
    if (line.find("\"turn/start\"") == std::string::npos &&
        line.find("\"turn/end\"") == std::string::npos &&
        line.find("\"approval/asked\"") == std::string::npos &&
        line.find("\"approval/decided\"") == std::string::npos &&
        line.find("\"tool/call\"") == std::string::npos) {
      continue;
    }
    nlohmann::json d;
    if (!ParseJsonText(line, &d) || !d.is_object()) continue;
    std::string t = JsonString(d, "type");
    if (t == "turn/start") {
      turn_open = true;
      active_asks.clear();
    } else if (t == "turn/end") {
      turn_open = false;
      active_asks.clear();
    } else if (t == "tool/call" && d.contains("data") && d["data"].is_object()) {
      std::string cid = JsonString(d["data"], "callId");
      if (!cid.empty()) {
        call_args[cid] = {JsonString(d["data"], "name"), JsonString(d["data"], "arguments")};
      }
    } else if (t == "approval/asked" && turn_open && d.contains("data") && d["data"].is_object()) {
      std::string id = Trim(JsonString(d["data"], "id"));
      if (!id.empty()) {
        active_asks.push_back({std::move(id), Trim(JsonString(d["data"], "toolName")),
                               Trim(JsonString(d["data"], "callId")),
                               Trim(JsonString(d["data"], "reason"))});
      }
    } else if (t == "approval/decided" && d.contains("data") && d["data"].is_object()) {
      std::string dec_id = Trim(JsonString(d["data"], "id"));
      active_asks.erase(std::remove_if(active_asks.begin(), active_asks.end(),
                                       [&](const AskedRec& rec) { return rec.id == dec_id; }),
                        active_asks.end());
    }
  }
  if (!turn_open || active_asks.empty()) return {};
  const AskedRec& active_ask = active_asks.front();

  std::string cmd;
  std::string sandbox_perms;
  auto it = call_args.find(active_ask.call_id);
  if (it != call_args.end()) {
    cmd = ExtractCommandFromToolArgsJson(it->second.first, it->second.second);
    nlohmann::json args;
    if (ParseJsonText(it->second.second, &args) && args.is_object()) {
      sandbox_perms = Trim(JsonString(args, "sandbox_permissions"));
    }
  }
  const std::string legacy_hint =
      "当前运行的 DSH 桥接插件为旧版本，暂不支持远程审批；请在 DeepSeek Harness 桌面端处理后重启一次 DSH";
  std::string reason = active_ask.reason.empty()
                           ? legacy_hint
                           : (active_ask.reason + "（" + legacy_hint + "）");
  return BuildInteractionJson("dsh-file-" + active_ask.id, active_ask.tool_name, cmd,
                              ResolveDshSessionWorkingDir(norm_sid, ""), reason, sandbox_perms,
                              cmd, false);
}

}  // namespace

bool IsDshBridgeApprovalSupported() {
  DshBridgeEndpoint bp = LoadDshBridgeConfig();
  if (bp.port <= 0 || bp.token.empty()) return false;
  auto r = RunCommand(
      "curl -sS --max-time 2 -H " + ShellQuote("x-agent-pocket-token: " + bp.token) + " " +
          ShellQuote("http://127.0.0.1:" + std::to_string(bp.port) + "/health"),
      "", 2500);
  nlohmann::json doc;
  if (r.exit_code != 0 || !ParseJsonText(r.stdout_text, &doc) || !doc.is_object()) {
    return false;
  }
  return JsonBool(doc, "ok", false) && JsonBool(doc, "supportsApproval", false);
}

void InvalidateDshApprovalCache() {
  auto& cache = ApprovalCache();
  std::lock_guard<std::mutex> lk(cache.mu);
  cache.fetched_ms = 0;
  cache.by_sid.clear();
}

bool IsDshSessionRunning(const std::string& norm_sid) {
  if (norm_sid.empty()) return false;
  DshBridgeEndpoint bp = LoadDshBridgeConfig();
  if (bp.port <= 0 || bp.token.empty()) return false;
  auto r = RunCommand(
      "curl -sS --max-time 2 -H " + ShellQuote("x-agent-pocket-token: " + bp.token) + " " +
          ShellQuote("http://127.0.0.1:" + std::to_string(bp.port) + "/sessions"),
      "", 2500);
  nlohmann::json doc;
  if (r.exit_code != 0 || !ParseJsonText(r.stdout_text, &doc) || !doc.is_object() ||
      !doc.contains("items") || !doc["items"].is_array()) {
    return false;
  }
  for (const auto& it : doc["items"]) {
    if (!it.is_object()) continue;
    if (NormalizeDshSessionId(JsonString(it, "sessionId")) == norm_sid) {
      return JsonBool(it, "running", false);
    }
  }
  return false;
}

PendingInteraction DetectDshPendingApproval(const std::string& norm_sid, bool desktop_running) {
  if (norm_sid.empty()) return {};
  bool supports_approval = false;
  std::map<std::string, PendingInteraction> cached;
  bool bridge_ok = RefreshPendingCache(&supports_approval, &cached);
  auto it = cached.find(norm_sid);
  if (it != cached.end() && it->second.found) return it->second;
  if (bridge_ok && supports_approval) return {};
  return desktop_running ? DetectPendingApprovalFromSessionFile(norm_sid) : PendingInteraction{};
}

ActionResult SubmitDshApprovalDecision(const std::string& norm_sid,
                                       const std::string& approval_id,
                                       const std::string& decision,
                                       const std::string& reason) {
  ActionResult res;
  res.tool_id = "dsh";
  res.session_id = norm_sid;
  res.mode = "desktop_live";

  auto bridge = ProbeDshDesktopBridge();
  if (!bridge.alive) {
    res.error_code = "BRIDGE_UNAVAILABLE";
    res.error_message = "DeepSeek Harness 桌面桥接插件未在线，无法远程提交审批";
    res.fix_hint = "请确认 DeepSeek Harness 桌面端已打开，或在桌面端直接点击允许/拒绝";
    return res;
  }

  nlohmann::json body = {
      {"sessionId", norm_sid}, {"approvalId", approval_id},
      {"decision", decision},  {"reason", reason},
  };
  auto r = DshBridgePost(bridge, "/approval/decide", body.dump());
  nlohmann::json resp;
  if (r.exit_code == 0 && ParseJsonText(r.stdout_text, &resp) && resp.is_object()) {
    if (JsonBool(resp, "ok", false)) {
      InvalidateDshApprovalCache();
      res.ok = true;
      res.reply_text = "已将审批决定送达 DeepSeek Harness 桌面端";
      return res;
    }
    if (JsonString(resp, "error") == "not_found") {
      res.error_code = "BRIDGE_UPGRADE_REQUIRED";
      res.error_message =
          "当前运行的 DSH 桥接插件为旧版本，尚未加载远程审批接口；请先在桌面端处理当前审批并重启一次 DeepSeek Harness";
      res.fix_hint = "重启一次 DeepSeek Harness.app 即可加载新版桥接插件并启用手机端远程审批";
      return res;
    }
    if (approval_id.rfind("dsh-file-", 0) == 0 && JsonString(resp, "code") == "APPROVAL_NOT_FOUND") {
      res.error_code = "APPROVAL_EXPIRED";
      res.error_message = "该历史审批请求已随 DSH 重启失效或已在桌面端处理完成";
      return res;
    }
  }
  ApplyDshBridgeError(r, "APPROVAL_FAILED", &res);
  return res;
}

}  // namespace agent_pocket::dsh_detail
