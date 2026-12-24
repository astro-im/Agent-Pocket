#pragma once

#include "domain/agent_engine.hpp"
#include "infrastructure/os/engine_helpers.hpp"
#include "infrastructure/storage/json_sqlite_helpers.hpp"
#include "infrastructure/storage/jsonl_mirror_store.hpp"
#include "shell_util.hpp"

#include <cstdint>
#include <filesystem>
#include <map>
#include <set>
#include <sstream>
#include <string>

namespace agent_pocket::dsh_detail {

struct DshBridgeEndpoint {
  bool alive = false;
  int port = 0;
  std::string token;
};

struct DshProjcacheInfo {
  std::string cwd;
  int64_t turn_seq = 0;
};

inline bool IsExistingDirectory(const std::string& path) {
  if (path.empty()) return false;
  std::error_code ec;
  return std::filesystem::is_directory(std::filesystem::path(path), ec);
}

inline std::string NormalizeDshSessionId(const std::string& raw) {
  std::string sid = Trim(raw);
  const std::string dup = "session-session-";
  while (sid.rfind(dup, 0) == 0) {
    sid.erase(0, 8);
  }
  return sid;
}

inline DshBridgeEndpoint LoadDshBridgeConfig() {
  DshBridgeEndpoint ep;
  nlohmann::json bp;
  if (!LoadJsonFile(HomeDir() + "/.agent-pocket/dsh-bridge.json", &bp) || !bp.is_object()) {
    return ep;
  }
  ep.port = static_cast<int>(JsonInt64(bp, "port", 0));
  ep.token = JsonString(bp, "token");
  return ep;
}

inline DshBridgeEndpoint ProbeDshDesktopBridge() {
  DshBridgeEndpoint ep = LoadDshBridgeConfig();
  if (ep.port <= 0 || ep.token.empty()) return ep;
  std::string cmd = "curl -sS --max-time 2 -H " +
                    ShellQuote("x-agent-pocket-token: " + ep.token) + " " +
                    ShellQuote("http://127.0.0.1:" + std::to_string(ep.port) + "/health");
  auto r = RunCommand(cmd, "", 2500);
  if (r.exit_code == 0 && r.stdout_text.find("\"ok\":true") != std::string::npos) ep.alive = true;
  return ep;
}

inline ExecResult DshBridgePost(const DshBridgeEndpoint& bridge,
                                const char* path,
                                const std::string& body) {
  std::string cmd = "curl -sS --max-time 15 -X POST -H " +
                    ShellQuote("Content-Type: application/json") + " -H " +
                    ShellQuote("x-agent-pocket-token: " + bridge.token) + " -d " +
                    ShellQuote(body) + " " +
                    ShellQuote("http://127.0.0.1:" + std::to_string(bridge.port) + path);
  return RunCommand(cmd, "", 16000);
}

inline void ApplyDshBridgeError(const ExecResult& r,
                                const char* fallback_code,
                                ActionResult* res) {
  nlohmann::json doc;
  if (ParseJsonText(r.stdout_text, &doc) && doc.is_object()) {
    std::string code = Trim(JsonString(doc, "code"));
    std::string msg = Trim(JsonString(doc, "error"));
    std::string hint = Trim(JsonString(doc, "fixHint"));
    res->error_code = code.empty() ? fallback_code : code;
    res->error_message = msg.empty() ? Trim(r.stdout_text + " " + r.stderr_text) : msg;
    if (!hint.empty()) res->fix_hint = hint;
    return;
  }
  res->error_code = fallback_code;
  res->error_message = Trim(r.stdout_text + " " + r.stderr_text);
}

inline std::set<std::string> LoadDeletedDshSessionIds() {
  std::set<std::string> out;
  std::error_code ec;
  std::filesystem::path trash_dir(JsonlMirrorStore::TrashDir("dsh"));
  if (!std::filesystem::is_directory(trash_dir, ec)) return out;
  for (const auto& entry : std::filesystem::directory_iterator(trash_dir, ec)) {
    std::string fn = entry.path().filename().string();
    std::string stem = fn;
    if (fn.size() > 8 && fn.compare(fn.size() - 8, 8, ".deleted") == 0) {
      stem = fn.substr(0, fn.size() - 8);
    } else if (fn.size() > 6 && fn.compare(fn.size() - 6, 6, ".jsonl") == 0) {
      stem = fn.substr(0, fn.size() - 6);
    }
    stem = NormalizeDshSessionId(stem);
    if (!stem.empty()) out.insert(std::move(stem));
  }
  return out;
}

inline std::string ExtractDshModelFromSelection(const nlohmann::json& sel) {
  if (!sel.is_object()) return "";
  if (sel.contains("lastUsed") && sel["lastUsed"].is_object()) {
    std::string m = SanitizeInlineText(JsonString(sel["lastUsed"], "model"));
    if (!m.empty()) return m;
  }
  if (sel.contains("pending") && sel["pending"].is_object()) {
    std::string m = SanitizeInlineText(JsonString(sel["pending"], "model"));
    if (!m.empty()) return m;
  }
  return "";
}

inline void LoadDshWorkspaceMeta(std::set<std::string>* archived_ids,
                                 std::map<std::string, std::string>* ws_cwd_by_sid) {
  nlohmann::json wd;
  if (!LoadJsonFile(HomeDir() + "/.dsh/storages/workspace.json", &wd) || !wd.is_object()) return;
  if (archived_ids && wd.contains("global") && wd["global"].is_object() &&
      wd["global"].contains("archivedSessionIds") &&
      wd["global"]["archivedSessionIds"].is_array()) {
    for (const auto& x : wd["global"]["archivedSessionIds"]) {
      if (x.is_string()) archived_ids->insert(x.get<std::string>());
    }
  }
  if (!ws_cwd_by_sid || !wd.contains("tables") || !wd["tables"].is_object() ||
      !wd["tables"].contains("workspaces") || !wd["tables"]["workspaces"].is_object()) {
    return;
  }
  for (const auto& [_, winfo] : wd["tables"]["workspaces"].items()) {
    if (!winfo.is_object()) continue;
    std::string wpath = JsonString(winfo, "path");
    if (wpath.empty() || !winfo.contains("sessionIds") || !winfo["sessionIds"].is_array()) continue;
    for (const auto& wsid : winfo["sessionIds"]) {
      if (wsid.is_string()) {
        (*ws_cwd_by_sid)[NormalizeDshSessionId(wsid.get<std::string>())] = wpath;
      }
    }
  }
}

inline DshProjcacheInfo ReadDshProjcacheInfo(const std::string& norm_sid) {
  DshProjcacheInfo info;
  nlohmann::json doc;
  std::string p = HomeDir() + "/.dsh/storages/session_projcache/sessions/" + norm_sid + ".json";
  if (!LoadJsonFile(p, &doc) || !doc.is_object() ||
      !doc.contains("record") || !doc["record"].is_object()) {
    return info;
  }
  const auto& rec = doc["record"];
  if (rec.contains("rows") && rec["rows"].is_object()) {
    const auto& rows = rec["rows"];
    if (rows.contains("workingDirectory") && rows["workingDirectory"].is_object()) {
      info.cwd = Trim(JsonString(rows["workingDirectory"], "val"));
    }
    if (rows.contains("turnBoundary") && rows["turnBoundary"].is_object()) {
      info.turn_seq = JsonInt64(rows["turnBoundary"], "seq", 0);
    }
  }
  if (info.cwd.empty() && rec.contains("identity") && rec["identity"].is_object()) {
    info.cwd = Trim(JsonString(rec["identity"], "cwd"));
  }
  return info;
}

inline std::string ResolveDshSessionWorkingDir(const std::string& norm_sid,
                                               const std::string& fallback_cwd) {
  auto pc = ReadDshProjcacheInfo(norm_sid);
  if (!pc.cwd.empty()) return pc.cwd;
  std::map<std::string, std::string> ws_cwd_by_sid;
  LoadDshWorkspaceMeta(nullptr, &ws_cwd_by_sid);
  auto it = ws_cwd_by_sid.find(norm_sid);
  if (it != ws_cwd_by_sid.end() && !it->second.empty()) return Trim(it->second);
  return Trim(fallback_cwd);
}

inline std::string ReadDshRecentTurnError(const std::string& norm_sid,
                                          int64_t min_seq,
                                          int64_t min_time_ms) {
  std::string path =
      FindSessionFileByPrefix(HomeDir() + "/.dsh/sessions", norm_sid, "session.v4.jsonl.zstd");
  if (path.empty()) {
    path = FindSessionFileByPrefix(HomeDir() + "/.dsh/sessions", norm_sid, "session.v3.jsonl.zstd");
  }
  if (path.empty()) return "";
  auto r = RunCommand(ShellQuote(FindZstdBin()) + " -dc " + ShellQuote(path), "", 5000);
  if (r.exit_code != 0) return "";
  std::istringstream iss(r.stdout_text);
  std::string line, latest_err;
  int64_t latest_seq = -1;
  while (std::getline(iss, line)) {
    if (line.find("\"turn/end\"") == std::string::npos) continue;
    nlohmann::json d;
    if (!ParseJsonText(line, &d) || !d.is_object() || JsonString(d, "type") != "turn/end") {
      continue;
    }
    int64_t seq = JsonInt64(d, "seq", 0);
    int64_t ts = JsonInt64(d, "time", 0);
    if ((min_seq > 0 && seq <= min_seq) || (ts > 0 && ts < min_time_ms) || seq < latest_seq) {
      continue;
    }
    latest_seq = seq;
    latest_err.clear();
    if (!d.contains("data") || !d["data"].is_object()) continue;
    const auto& data = d["data"];
    if (!data.contains("reason") || !data["reason"].is_object()) continue;
    if (JsonString(data["reason"], "kind") != "error") continue;
    if (data["reason"].contains("error") && data["reason"]["error"].is_object()) {
      latest_err = Trim(JsonString(data["reason"]["error"], "message"));
    }
    if (latest_err.empty()) latest_err = "UNKNOWN";
  }
  return latest_err;
}

}  // namespace agent_pocket::dsh_detail
