#pragma once

#include "infrastructure/os/engine_helpers.hpp"
#include "infrastructure/storage/json_sqlite_helpers.hpp"
#include "infrastructure/storage/jsonl_mirror_store.hpp"
#include "infrastructure/storage/session_config_store.hpp"
#include "shell_util.hpp"
#include "tools.hpp"

#include <algorithm>
#include <cctype>
#include <chrono>
#include <cstdint>
#include <cstdio>
#include <filesystem>
#include <fstream>
#include <functional>
#include <sstream>
#include <string>
#include <vector>

namespace agent_pocket {
namespace agy_approval {

inline int64_t NowEpochSec() {
  using namespace std::chrono;
  return duration_cast<seconds>(system_clock::now().time_since_epoch()).count();
}

inline int64_t NowEpochMs() {
  using namespace std::chrono;
  return duration_cast<milliseconds>(system_clock::now().time_since_epoch()).count();
}

// Portable UTC ISO-8601 ("YYYY-MM-DDTHH:MM:SSZ" / fractional seconds) parser without timegm.
inline int64_t ParseIso8601UtcEpochSec(const std::string& iso) {
  int y = 0, mo = 0, d = 0, hh = 0, mm = 0, ss = 0;
  if (std::sscanf(iso.c_str(), "%d-%d-%dT%d:%d:%d", &y, &mo, &d, &hh, &mm, &ss) < 6) return 0;
  if (y < 1970 || mo < 1 || mo > 12 || d < 1 || d > 31) return 0;
  int64_t yr = y - (mo <= 2 ? 1 : 0);
  int64_t era = (yr >= 0 ? yr : yr - 399) / 400;
  int64_t yoe = yr - era * 400;
  int64_t doy = (153 * (mo + (mo > 2 ? -3 : 9)) + 2) / 5 + d - 1;
  int64_t doe = yoe * 365 + yoe / 4 - yoe / 100 + doy;
  int64_t days = era * 146097 + doe - 719468;
  return days * 86400 + hh * 3600 + mm * 60 + ss;
}

inline std::vector<std::string> ReadTailLines(const std::string& path, size_t max_bytes = 98304) {
  std::vector<std::string> lines;
  std::ifstream in(path, std::ios::binary);
  if (!in.is_open()) return lines;
  in.seekg(0, std::ios::end);
  std::streamoff size = in.tellg();
  if (size <= 0) return lines;
  std::streamoff start = size > static_cast<std::streamoff>(max_bytes)
                             ? (size - static_cast<std::streamoff>(max_bytes))
                             : 0;
  in.seekg(start, std::ios::beg);
  std::string buf(static_cast<size_t>(size - start), '\0');
  in.read(&buf[0], static_cast<std::streamsize>(buf.size()));
  std::istringstream iss(buf);
  std::string line;
  bool skip_first = (start > 0);
  while (std::getline(iss, line)) {
    if (skip_first) {
      skip_first = false;
      continue;
    }
    std::string t = Trim(line);
    if (!t.empty()) lines.push_back(std::move(t));
  }
  return lines;
}

// Antigravity transcript.jsonl stores tool_calls[].args values as JSON-encoded strings.
inline std::string UnwrapTranscriptArg(const nlohmann::json& args, const char* key) {
  if (!args.is_object() || !args.contains(key)) return "";
  const auto& v = args[key];
  if (v.is_string()) {
    std::string s = v.get<std::string>();
    if (s.size() >= 2 && s.front() == '"' && s.back() == '"') {
      nlohmann::json parsed;
      if (ParseJsonText(s, &parsed) && parsed.is_string()) return parsed.get<std::string>();
    }
    return s;
  }
  if (v.is_number() || v.is_boolean()) return v.dump();
  return "";
}

inline std::string FirstTranscriptArg(const nlohmann::json& args,
                                      const std::vector<const char*>& keys) {
  for (const char* k : keys) {
    std::string v = Trim(UnwrapTranscriptArg(args, k));
    if (!v.empty()) return v;
  }
  return "";
}

inline std::string ToLowerAscii(std::string s) {
  for (char& c : s) c = static_cast<char>(std::tolower(static_cast<unsigned char>(c)));
  return s;
}

inline std::string ReadAntigravityEffectivePermMode(const std::string& session_id) {
  if (session_id.empty()) return "";
  std::string perm_path =
      HomeDir() + "/.agent-pocket/agy-bridge/sessions/" + session_id + ".permission";
  if (PathExists(perm_path)) {
    std::ifstream in(perm_path);
    std::string raw;
    if (std::getline(in, raw)) {
      std::string mode = ToLowerAscii(Trim(raw));
      if (mode == "plan" || mode == "ask" || mode == "auto") return mode;
    }
  }
  std::string stored =
      ToLowerAscii(Trim(SessionConfigStore::Load("antigravity", session_id).permission_mode));
  if (stored == "plan" || stored == "ask" || stored == "auto") return stored;
  return "";
}

inline bool HasAntigravityAllowSession(const std::string& session_id) {
  if (session_id.empty()) return false;
  return PathExists(HomeDir() + "/.agent-pocket/agy-bridge/sessions/" + session_id +
                    ".allow_session");
}

inline bool IsSafeReadonlyAntigravityCommand(const std::string& cmd) {
  std::string s = Trim(cmd);
  if (s.empty()) return true;
  for (const char* tok : {">", ">>", "$(", "`", "&&", "||", ";"}) {
    if (s.find(tok) != std::string::npos) return false;
  }
  std::string lo = ToLowerAscii(s);
  for (const char* prefix :
       {"ls", "pwd", "cat ", "head ", "tail ", "wc ", "which ", "whereis ", "echo ", "printf ",
        "find ", "rg ", "grep ", "git status", "git diff", "git log", "git branch", "git show",
        "git rev-parse", "git describe", "stat ", "file ", "uname", "whoami", "date", "env",
        "printenv"}) {
    std::string p(prefix);
    std::string trimmed_p = Trim(p);
    if (lo == trimmed_p || lo.rfind(p, 0) == 0) return true;
  }
  return false;
}

inline bool IsHighRiskAntigravityCommand(const std::string& cmd) {
  std::string lo = ToLowerAscii(cmd);
  for (const char* kw :
       {"rm -rf", "rm -fr", "sudo ", "git push", "git reset --hard", "dd if=", "mkfs",
        "chmod -r", "rsync ", "scp ", "sftp ", "ssh ", "npm publish", "kubectl apply",
        "kubectl delete", "docker push", "terraform apply", "terraform destroy", "systemctl ",
        "launchctl ", "conversationservice/updateconversation",
        "conversationservice/deleteconversation", "languageserverservice/", "shutdown",
        "reboot", "drop table", "truncate table"}) {
    if (lo.find(kw) != std::string::npos) return true;
  }
  return false;
}

struct NativeApprovalMeta {
  bool sensitive = false;
  std::string action_type;
  std::string action_title;
  std::string command;
  std::string cwd;
  std::string risk = "medium";
  int min_wait_sec = 5;
};

inline NativeApprovalMeta ClassifyTranscriptToolCall(const std::string& tool_name,
                                                     const nlohmann::json& args) {
  NativeApprovalMeta m;
  std::string lo = ToLowerAscii(Trim(tool_name));
  if (lo == "run_command" || lo == "bash" || lo == "shell" || lo == "exec_command" ||
      lo == "run_shell_command" || lo == "send_command_input") {
    m.command = FirstTranscriptArg(args, {"CommandLine", "command", "cmd", "script", "Input"});
    if (m.command.empty() || IsSafeReadonlyAntigravityCommand(m.command)) {
      return m;
    }
    m.sensitive = true;
    m.action_type = "run_command";
    m.cwd = FirstTranscriptArg(args, {"Cwd", "cwd", "workdir", "working_directory"});
    std::string summary = FirstTranscriptArg(args, {"toolSummary", "description", "reason"});
    m.action_title = summary.empty() ? "桌面授权 · 运行终端命令" : ("桌面授权 · " + summary);
    m.risk = IsHighRiskAntigravityCommand(m.command) ? "high" : "medium";
    int wait_ms = 5000;
    std::string wraw = FirstTranscriptArg(args, {"WaitMsBeforeAsync", "wait_ms"});
    if (!wraw.empty()) {
      int parsed = std::atoi(wraw.c_str());
      if (parsed > 0) wait_ms = std::clamp(parsed, 1000, 10000);
    }
    m.min_wait_sec = std::max(10, (wait_ms / 1000) + 5);
    return m;
  }
  if (lo == "write_file" || lo == "edit_file" || lo == "write_to_file" ||
      lo == "replace_file_content" || lo == "multi_replace_file_content" ||
      lo == "multi_edit" || lo == "delete_file" || lo == "apply_patch") {
    m.sensitive = true;
    bool is_del = lo.find("delete") != std::string::npos;
    m.action_type = is_del ? "delete_file" : (lo.find("write") != std::string::npos ? "write_file" : "edit_file");
    m.action_title = is_del ? "桌面授权 · 删除文件" : "桌面授权 · 修改/写入文件";
    m.command = FirstTranscriptArg(args, {"Path", "TargetFile", "path", "file_path", "target_file"});
    if (!m.command.empty()) m.cwd = std::filesystem::path(m.command).parent_path().string();
    m.risk = is_del ? "high" : "medium";
    m.min_wait_sec = 8;
    return m;
  }
  if (lo == "call_mcp_tool" || lo.rfind("mcp_", 0) == 0 || lo.rfind("browser_", 0) == 0 ||
      lo == "open_browser_url" || lo == "open_url" || lo == "navigate" ||
      lo.rfind("navigate_", 0) == 0 || lo.rfind("run_browser", 0) == 0 ||
      lo.rfind("execute_browser", 0) == 0 || lo.rfind("playwright", 0) == 0) {
    if (lo.find("search") != std::string::npos || lo.find("get_doc") != std::string::npos ||
        lo.find("list_") != std::string::npos || lo.find("read_") != std::string::npos) {
      return m;
    }
    m.sensitive = true;
    bool is_browser = (lo.rfind("browser_", 0) == 0 || lo == "open_browser_url" ||
                       lo == "open_url" || lo == "navigate" ||
                       lo.rfind("navigate_", 0) == 0 || lo.rfind("run_browser", 0) == 0 ||
                       lo.rfind("execute_browser", 0) == 0 || lo.rfind("playwright", 0) == 0);
    m.action_type = is_browser ? "browser_action" : "mcp_tool";
    std::string sub = FirstTranscriptArg(args, {"ToolName", "toolName", "url", "Url", "origin"});
    m.action_title = is_browser ? ("桌面授权 · 浏览器操作")
                                : ("桌面授权 · MCP " + (sub.empty() ? tool_name : sub));
    m.command = sub.empty() ? tool_name : sub;
    m.risk = "medium";
    m.min_wait_sec = 8;
    return m;
  }
  return m;
}

inline bool IsAntigravityArtifactPath(const std::string& target) {
  std::string t = Trim(target);
  if (t.empty()) return false;
  if (t.rfind("~/", 0) == 0) t = HomeDir() + t.substr(1);
  std::error_code ec;
  std::filesystem::path brain_root =
      std::filesystem::weakly_canonical(std::filesystem::path(HomeDir()) / ".gemini" / "antigravity" / "brain", ec);
  std::filesystem::path resolved = std::filesystem::weakly_canonical(std::filesystem::path(t), ec);
  std::string brain_str = brain_root.generic_string();
  std::string res_str = resolved.generic_string();
  if (brain_str.empty() || res_str.empty()) return false;
  if (res_str != brain_str && res_str.rfind(brain_str + "/", 0) != 0) return false;
  return res_str.find("/.system_generated/") == std::string::npos &&
         (res_str.size() < 18 || res_str.compare(res_str.size() - 18, 18, "/.system_generated") != 0);
}

inline PendingInteraction ReadValidHookApproval(const std::string& session_id) {
  PendingInteraction out;
  std::string bridge_root = HomeDir() + "/.agent-pocket/agy-bridge";
  std::string hook_a = bridge_root + "/pending/" + session_id + ".approval.json";
  if (!PathExists(hook_a)) return out;
  std::ifstream af(hook_a);
  std::ostringstream ass;
  ass << af.rdbuf();
  std::string ajson = Trim(ass.str());
  if (ajson.empty()) return out;
  nlohmann::json d;
  if (!ParseJsonText(ajson, &d) || !d.is_object()) return out;
  std::string aid = Trim(JsonString(d, "approval_id"));
  if (aid.empty()) return out;
  int64_t exp = JsonInt64(d, "expires_at_ms", 0);
  if (exp > 0 && NowEpochMs() >= exp) return out;
  std::string inbox_a = bridge_root + "/inbox/" + session_id + ".approval." + aid + ".json";
  if (PathExists(inbox_a)) return out;
  std::string risk = ToLowerAscii(Trim(JsonString(d, "risk", "medium")));
  std::string action_type = ToLowerAscii(Trim(JsonString(d, "action_type")));
  std::string command = Trim(JsonString(d, "command"));
  std::string perm_mode = ReadAntigravityEffectivePermMode(session_id);
  bool auto_allowed = (perm_mode == "auto" || HasAntigravityAllowSession(session_id));
  if (auto_allowed) {
    return out;
  }
  out.found = true;
  out.can_reply_remotely = true;
  out.data_json = ajson;
  return out;
}

inline PendingInteraction BuildNativeApprovalInteraction(const std::string& session_id,
                                                         int64_t step_idx,
                                                         int64_t created_sec,
                                                         const nlohmann::json& target_tc,
                                                         const NativeApprovalMeta& meta,
                                                         const std::string& id_prefix = "agy_native_",
                                                         const std::string& custom_reason = "") {
  std::string reason = custom_reason.empty()
      ? "Antigravity 桌面端正在等待原生安全授权（仅本次允许 / 始终允许 / 拒绝 / 跳过），"
        "请在电脑 Antigravity 窗口完成选择，处理后手机端将自动同步消解。"
      : custom_reason;
  nlohmann::json doc = {
      {"approval_id", id_prefix + std::to_string(step_idx)},
      {"conversationId", session_id},
      {"step", step_idx},
      {"tool_name", JsonString(target_tc, "name")},
      {"action_type", meta.action_type},
      {"action_title", meta.action_title},
      {"command", meta.command},
      {"cwd", meta.cwd},
      {"risk", meta.risk},
      {"reason", reason},
      {"impact",
       meta.risk == "high" ? "高风险操作，已由 Antigravity 桌面端内置安全策略拦截等待确认"
                           : "敏感操作，正在 Antigravity 桌面端等待授权确认"},
      {"detail", JsonlMirrorStore::TruncateUtf8Safe(
                     target_tc.value("args", nlohmann::json::object()).dump(2), 2500)},
      {"source", "antigravity_native"},
      {"ts", created_sec * 1000},
  };
  PendingInteraction out;
  out.found = true;
  out.can_reply_remotely = false;
  out.data_json = doc.dump();
  return out;
}

struct SpawnedSubagentRef {
  std::string child_id;
  std::string role;
  std::string type_name;
  std::string hint_url;
};

inline std::string ExtractFirstHttpUrl(const std::string& text) {
  size_t pos = text.find("https://");
  if (pos == std::string::npos) pos = text.find("http://");
  if (pos == std::string::npos) return "";
  size_t end = pos;
  while (end < text.size()) {
    unsigned char ch = static_cast<unsigned char>(text[end]);
    if (ch <= 0x20 || ch == '"' || ch == '\'' || ch == ')' || ch == ']' || ch == '>' ||
        ch == '\\') {
      break;
    }
    ++end;
  }
  return text.substr(pos, end - pos);
}

inline std::vector<SpawnedSubagentRef> FindActiveSpawnedSubagents(
    const std::vector<std::string>& parent_lines) {
  std::vector<SpawnedSubagentRef> active;
  std::vector<std::string> replied_ids;
  struct PendingMeta {
    std::string role;
    std::string type_name;
    std::string hint_url;
  };
  std::vector<PendingMeta> meta_queue;

  size_t turn_start = 0;
  for (size_t i = parent_lines.size(); i > 0; --i) {
    nlohmann::json d;
    if (ParseJsonText(parent_lines[i - 1], &d) && d.is_object() &&
        JsonString(d, "type") == "USER_INPUT") {
      turn_start = i;
      break;
    }
  }
  for (size_t i = turn_start; i < parent_lines.size(); ++i) {
    nlohmann::json d;
    if (!ParseJsonText(parent_lines[i], &d) || !d.is_object()) continue;
    std::string t = JsonString(d, "type");
    if (t == "PLANNER_RESPONSE" && d.contains("tool_calls") && d["tool_calls"].is_array()) {
      for (const auto& tc : d["tool_calls"]) {
        if (!tc.is_object() || JsonString(tc, "name") != "invoke_subagent") continue;
        const auto args = tc.value("args", nlohmann::json::object());
        meta_queue.push_back({FirstTranscriptArg(args, {"Role", "role"}),
                              ToLowerAscii(FirstTranscriptArg(args, {"TypeName", "type_name"})),
                              ExtractFirstHttpUrl(FirstTranscriptArg(args, {"Prompt", "prompt"}))});
      }
    } else if (t == "GENERIC") {
      std::string content = JsonString(d, "content");
      if (content.find("Created the following subagent") != std::string::npos) {
        std::string cid = Trim(ExtractJsonStringField(content, "conversationId"));
        if (!cid.empty()) {
          PendingMeta pm;
          if (!meta_queue.empty()) {
            pm = meta_queue.front();
            meta_queue.erase(meta_queue.begin());
          }
          active.push_back({cid, pm.role, pm.type_name, pm.hint_url});
        }
      }
    } else if (t == "SYSTEM_MESSAGE") {
      std::string content = JsonString(d, "content");
      size_t spos = content.find("sender=");
      if (spos != std::string::npos) {
        size_t epos = content.find_first_of(" \t\r\n", spos + 7);
        std::string sid = content.substr(spos + 7, epos == std::string::npos ? std::string::npos : epos - spos - 7);
        if (!sid.empty()) replied_ids.push_back(sid);
      }
    }
  }
  active.erase(std::remove_if(active.begin(), active.end(),
                              [&](const SpawnedSubagentRef& ref) {
                                return std::find(replied_ids.begin(), replied_ids.end(),
                                                 ref.child_id) != replied_ids.end();
                              }),
               active.end());
  return active;
}

inline PendingInteraction DetectNativeApprovalInTranscript(
    const std::string& report_session_id,
    const std::string& transcript_session_id,
    bool auto_or_allow_session,
    bool is_browser_subagent,
    const std::string& subagent_role,
    const std::string& hint_url,
    const std::function<bool(const std::string&)>& is_session_running) {
  std::string tr_path = HomeDir() + "/.gemini/antigravity/brain/" + transcript_session_id +
                        "/.system_generated/logs/transcript.jsonl";
  if (!PathExists(tr_path)) return {};
  auto lines = ReadTailLines(tr_path);
  if (lines.empty()) return {};

  size_t handled_generics = 0;
  int start = std::max(0, static_cast<int>(lines.size()) - 32);
  for (int i = static_cast<int>(lines.size()) - 1; i >= start; --i) {
    nlohmann::json d;
    if (!ParseJsonText(lines[static_cast<size_t>(i)], &d) || !d.is_object()) continue;
    std::string t = JsonString(d, "type");
    if (t == "USER_INPUT") break;
    if (t == "GENERIC") {
      std::string st = JsonString(d, "status");
      if (st == "DONE" || st == "ERROR" || st == "CANCELED" || st == "RUNNING") ++handled_generics;
      continue;
    }
    if (t != "PLANNER_RESPONSE") continue;
    if (JsonString(d, "status") != "DONE" || !d.contains("tool_calls") ||
        !d["tool_calls"].is_array()) {
      break;
    }
    const auto& tcs = d["tool_calls"];
    if (tcs.empty() || handled_generics >= tcs.size()) break;
    for (const auto& tc : tcs) {
      if (tc.is_object() && JsonString(tc, "name") == "ask_question") return {};
    }

    int64_t created_sec = ParseIso8601UtcEpochSec(JsonString(d, "created_at"));
    int64_t now_sec = NowEpochSec();
    if (created_sec <= 0 || now_sec < created_sec || (now_sec - created_sec) > 21600) break;

    const nlohmann::json* target_tc = nullptr;
    NativeApprovalMeta meta;
    for (size_t idx = 0; idx < tcs.size(); ++idx) {
      if (!tcs[idx].is_object()) continue;
      auto cand = ClassifyTranscriptToolCall(JsonString(tcs[idx], "name"),
                                             tcs[idx].value("args", nlohmann::json::object()));
      if (!cand.sensitive && is_browser_subagent) {
        cand.sensitive = true;
        cand.action_type = "browser_action";
        cand.action_title = "桌面授权 · 浏览器 URL 权限";
        cand.command = !hint_url.empty() ? hint_url : JsonString(tcs[idx], "name");
        cand.risk = "medium";
        cand.min_wait_sec = 10;
      }
      if (!cand.sensitive) continue;
      if (!target_tc || (meta.risk != "high" && cand.risk == "high")) {
        target_tc = &tcs[idx];
        meta = std::move(cand);
      }
    }
    if (!target_tc || (now_sec - created_sec) < meta.min_wait_sec) break;
    if (auto_or_allow_session && !is_browser_subagent && meta.risk != "high") break;
    if (!is_session_running || !is_session_running(transcript_session_id)) break;
    if (!subagent_role.empty()) {
      meta.action_title = is_browser_subagent
          ? ("桌面授权 · 浏览器子任务（" + subagent_role + "）")
          : ("桌面授权 · 子任务（" + subagent_role + "）");
      if (meta.command.empty() && !hint_url.empty()) meta.command = hint_url;
      std::string id_prefix = "agy_native_sub_" +
          transcript_session_id.substr(0, std::min<size_t>(8, transcript_session_id.size())) + "_";
      std::string reason =
          "Antigravity 桌面端后台子任务（" + subagent_role +
          "）正在等待原生安全授权（如允许对此 URL 执行操作），请在电脑 Antigravity 窗口完成选择，处理后手机端将自动同步消解。";
      return BuildNativeApprovalInteraction(report_session_id, JsonInt64(d, "step_index", 0),
                                            created_sec, *target_tc, meta, id_prefix, reason);
    }
    return BuildNativeApprovalInteraction(report_session_id, JsonInt64(d, "step_index", 0),
                                          created_sec, *target_tc, meta);
  }
  return {};
}

inline PendingInteraction DetectNativeAntigravityApproval(
    const std::string& session_id,
    const std::function<bool(const std::string&)>& is_session_running) {
  std::string perm_mode = ReadAntigravityEffectivePermMode(session_id);
  if (perm_mode == "plan") return {};
  bool auto_or_allow_session = (perm_mode == "auto" || HasAntigravityAllowSession(session_id));

  auto direct = DetectNativeApprovalInTranscript(
      session_id, session_id, auto_or_allow_session, false, "", "", is_session_running);
  if (direct.found) return direct;

  std::string tr_path = HomeDir() + "/.gemini/antigravity/brain/" + session_id +
                        "/.system_generated/logs/transcript.jsonl";
  if (!PathExists(tr_path)) return {};
  auto parent_lines = ReadTailLines(tr_path);
  for (const auto& sub : FindActiveSpawnedSubagents(parent_lines)) {
    auto hook = ReadValidHookApproval(sub.child_id);
    if (hook.found) return hook;
    bool is_browser = (sub.type_name == "browser");
    std::string role_label = !sub.role.empty() ? sub.role : (is_browser ? "Browser" : "Subagent");
    auto sub_native = DetectNativeApprovalInTranscript(
        session_id, sub.child_id, auto_or_allow_session, is_browser, role_label, sub.hint_url,
        is_session_running);
    if (sub_native.found) return sub_native;
  }
  return {};
}

inline ActionResult SubmitAntigravityHookApproval(const std::string& session_id,
                                                  const std::string& approval_id,
                                                  const std::string& decision,
                                                  const std::string& reason) {
  ActionResult res;
  res.tool_id = "antigravity";
  res.session_id = session_id;
  if (approval_id.rfind("agy_native_", 0) == 0) {
    res.error_code = "DESKTOP_APPROVAL_ONLY";
    res.error_message =
        "该授权选择由 Antigravity 桌面端原生安全弹窗触发，上游未提供公开远程提交接口，"
        "请在电脑 Antigravity 窗口点击确认或拒绝（处理后手机端会自动同步状态）";
    return res;
  }

  std::string bridge_root = HomeDir() + "/.agent-pocket/agy-bridge";
  std::string pending_path = bridge_root + "/pending/" + session_id + ".approval.json";
  if (!PathExists(pending_path)) {
    res.error_code = "APPROVAL_EXPIRED";
    res.error_message = "该审批请求已超时或已在电脑端处理";
    return res;
  }
  std::ifstream pf(pending_path);
  std::ostringstream pss;
  pss << pf.rdbuf();
  std::string cur_id = ExtractJsonStringField(pss.str(), "approval_id");
  if (!cur_id.empty() && cur_id != approval_id) {
    res.error_code = "APPROVAL_EXPIRED";
    res.error_message = "该审批请求已过期，请刷新会话获取最新审批卡片";
    return res;
  }

  std::string inbox_dir = bridge_root + "/inbox";
  std::error_code ec;
  std::filesystem::create_directories(inbox_dir, ec);
  std::string tmp = inbox_dir + "/" + session_id + ".approval." + approval_id + ".json.tmp";
  {
    std::ofstream out(tmp);
    out << "{\"approval_id\":\"" << JsonEscape(approval_id)
        << "\",\"decision\":\"" << JsonEscape(decision)
        << "\",\"reason\":\"" << JsonEscape(reason) << "\"}";
  }
  std::filesystem::rename(
      tmp, inbox_dir + "/" + session_id + ".approval." + approval_id + ".json", ec);
  if (decision == "abort") {
    std::filesystem::remove(bridge_root + "/sessions/" + session_id + ".active", ec);
    std::filesystem::remove(bridge_root + "/sessions/" + session_id + ".allow_session", ec);
    std::filesystem::remove(bridge_root + "/sessions/" + session_id + ".allow_commands.json", ec);
  }
  res.ok = true;
  res.mode = "hook_live_approval";
  res.reply_text = "已将审批决定送达电脑端会话";
  return res;
}

}  // namespace agy_approval
}  // namespace agent_pocket
