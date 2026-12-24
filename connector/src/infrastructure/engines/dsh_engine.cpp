#include "infrastructure/engines/dsh_engine.hpp"

#include "infrastructure/os/engine_helpers.hpp"
#include "infrastructure/storage/json_sqlite_helpers.hpp"
#include "infrastructure/storage/jsonl_mirror_store.hpp"
#include "shell_util.hpp"

#include <algorithm>
#include <cstdlib>
#include <filesystem>
#include <fstream>
#include <map>
#include <set>
#include <sstream>

namespace fs = std::filesystem;

namespace agent_pocket {

namespace {

constexpr const char* kDshCliPath =
    "/Applications/DeepSeek Harness.app/Contents/Resources/runtime/cli/bin/dsh";

struct DshBridgeEndpoint {
  bool alive = false;
  int port = 0;
  std::string token;
};

DshBridgeEndpoint ProbeDshDesktopBridge() {
  DshBridgeEndpoint ep;
  std::ifstream in(HomeDir() + "/.agent-pocket/dsh-bridge.json");
  if (!in.is_open()) return ep;
  std::stringstream buf;
  buf << in.rdbuf();
  std::string json = buf.str();
  ep.token = ExtractJsonStringField(json, "token");
  size_t ppos = json.find("\"port\"");
  if (ppos != std::string::npos) {
    size_t colon = json.find(':', ppos);
    if (colon != std::string::npos) ep.port = std::atoi(json.c_str() + colon + 1);
  }
  if (ep.port <= 0 || ep.token.empty()) return ep;
  std::string cmd = "curl -sS --max-time 2 -H " +
                    ShellQuote("x-agent-pocket-token: " + ep.token) + " " +
                    ShellQuote("http://127.0.0.1:" + std::to_string(ep.port) + "/health");
  auto r = RunCommand(cmd, "", 2500);
  if (r.exit_code == 0 && r.stdout_text.find("\"ok\":true") != std::string::npos) ep.alive = true;
  return ep;
}

std::string NormalizeDshSessionId(const std::string& raw) {
  std::string sid = Trim(raw);
  const std::string dup = "session-session-";
  while (sid.rfind(dup, 0) == 0) {
    sid.erase(0, 8);
  }
  return sid;
}

std::set<std::string> LoadDeletedDshSessionIds() {
  std::set<std::string> out;
  std::error_code ec;
  fs::path trash_dir(JsonlMirrorStore::TrashDir("dsh"));
  if (!fs::is_directory(trash_dir, ec)) return out;
  for (const auto& entry : fs::directory_iterator(trash_dir, ec)) {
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

std::string ExtractDshModelFromSelection(const nlohmann::json& sel) {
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

}  // namespace

bool DshEngine::IsDesktopAppRunning() {
#ifdef _WIN32
  return HasWindowsProcess({"DeepSeek Harness.exe", "dsh-desktop.exe"});
#elif defined(__APPLE__)
  return PgrepMatch("DeepSeek Harness\\.app/Contents/MacOS/DeepSeek Harness");
#else
  return PgrepMatch("deepseek-harness", true);
#endif
}

ToolCheckResult DshEngine::Check() {
  ToolCheckResult r;
  r.id = Id();
  r.display_name = DisplayName();
  r.mode = "cli_native";

  std::string dsh_dir = HomeDir() + "/.dsh";
  bool has_cli = IsExecutable(kDshCliPath);
  r.app_running = IsDesktopAppRunning();
  r.session_count = CountFilesMatching(dsh_dir + "/sessions", ".jsonl.zstd", 4);
  r.permission_modes = {"auto"};
  r.default_permission_mode = "auto";
  r.supports_session_config = false;

  if (!has_cli && !r.app_running) {
    r.state = ToolState::kNotInstalled;
    r.detail = "未检测到 DeepSeek Harness.app";
    r.fix_hint = "安装 DeepSeek Harness.app 后重新运行 agent-pocket doctor";
    return r;
  }

  bool has_api_key = !GetEnvString("DEEPSEEK_API_KEY").empty();
  bool has_desktop_cred = PathExists(dsh_dir + "/.credentials.yaml");
  bool plugin_installed =
      PathExists(dsh_dir + "/profiles/desktop/node_modules/@agent-pocket/dsh-bridge");
  auto bridge = ProbeDshDesktopBridge();

  if (bridge.alive) {
    r.state = ToolState::kReady;
    r.app_running = true;
    r.mode = "desktop_live";
    r.detail = "DSH 桌面桥接插件在线（免 Key 复用桌面账号 · 侧边栏实时联动）";
    return r;
  }
  if (has_cli && has_api_key) {
    r.state = ToolState::kReady;
    r.detail = "dsh headless --json 与 --session-id 已就绪（DEEPSEEK_API_KEY 已配置）";
    return r;
  }
  if (has_desktop_cred && plugin_installed) {
    r.mode = "desktop_live";
    if (!r.app_running) {
      r.state = ToolState::kNotRunning;
      r.detail = "DeepSeek Harness 桌面端未启动（桥接插件已就绪，打开即可实时联动）";
      r.fix_hint = "在电脑上打开 DeepSeek Harness，或直接点击一键启动";
    } else {
      r.state = ToolState::kNeedsSetup;
      r.detail = "DeepSeek Harness 已运行，但桌面桥接插件尚未生效";
      r.fix_hint = "重启一次 DeepSeek Harness 即可启用桌面桥接";
    }
    return r;
  }
  r.state = ToolState::kNeedsSetup;
  if (has_desktop_cred) {
    r.mode = "desktop_live";
    r.detail = "已登录 DSH 桌面账号（免配 API Key；装入 desktop 桥接插件并重启 DSH 即可联动）";
    r.fix_hint = "执行: \"/Applications/DeepSeek Harness.app/Contents/Resources/runtime/cli/bin/dsh\" plugin --profile desktop add /Users/dylan/workspace/Agent-Pocket/connector/plugins/dsh-bridge";
  } else {
    r.detail = "已发现 DSH，待登录账号";
    r.fix_hint = "打开 DeepSeek Harness.app 完成账号登录";
  }
  return r;
}

ActionResult DshEngine::LaunchDesktopApp() {
  std::string local_app = GetEnvString("LOCALAPPDATA");
  return LaunchDesktopByPlatform(
      Id(), IsDesktopAppRunning(),
      {local_app + "\\Programs\\DeepSeek Harness\\DeepSeek Harness.exe",
       local_app + "\\Programs\\deepseek-harness\\DeepSeek Harness.exe"},
      {"DeepSeek Harness"}, {"deepseek-harness", "dsh-desktop"});
}

std::vector<ProjectSummary> DshEngine::ListProjects() {
  std::vector<ProjectSummary> out;
  nlohmann::json d;
  if (!LoadJsonFile(HomeDir() + "/.dsh/storages/workspace.json", &d) || !d.is_object()) {
    return out;
  }
  if (!d.contains("tables") || !d["tables"].is_object() ||
      !d["tables"].contains("workspaces") || !d["tables"]["workspaces"].is_object()) {
    return out;
  }
  const auto& ws_map = d["tables"]["workspaces"];
  std::vector<std::string> order;
  if (d.contains("global") && d["global"].is_object() &&
      d["global"].contains("workspaceIds") && d["global"]["workspaceIds"].is_array()) {
    for (const auto& item : d["global"]["workspaceIds"]) {
      if (item.is_string()) order.push_back(item.get<std::string>());
    }
  }
  for (const auto& [wid, _] : ws_map.items()) order.push_back(wid);

  std::set<std::string> seen;
  for (const auto& wid : order) {
    if (!seen.insert(wid).second || !ws_map.contains(wid) || !ws_map[wid].is_object()) continue;
    const auto& w = ws_map[wid];
    std::string wpath = JsonString(w, "path");
    if (wpath.empty()) continue;
    std::string wname = JsonString(w, "title");
    if (wname.empty()) wname = JsonString(w, "name");
    if (wname.empty()) wname = BasenameOfPath(wpath);
    if (wname.empty()) wname = wid.substr(0, 8);
    ProjectSummary ps;
    ps.tool_id = Id();
    ps.id = wid;
    ps.name = SanitizeInlineText(wname);
    ps.path = SanitizeInlineText(wpath);
    out.push_back(std::move(ps));
  }
  return out;
}

std::vector<SessionSummary> DshEngine::ListSessions(int limit) {
  struct Row {
    int64_t upd_ms = 0;
    SessionSummary summary;
  };
  const std::string home = HomeDir();
  std::set<std::string> archived_ids;
  std::set<std::string> deleted_ids = LoadDeletedDshSessionIds();
  std::map<std::string, std::string> ws_cwd_by_sid;
  nlohmann::json wd;
  if (LoadJsonFile(home + "/.dsh/storages/workspace.json", &wd) && wd.is_object()) {
    if (wd.contains("global") && wd["global"].is_object() &&
        wd["global"].contains("archivedSessionIds") &&
        wd["global"]["archivedSessionIds"].is_array()) {
      for (const auto& x : wd["global"]["archivedSessionIds"]) {
        if (x.is_string()) archived_ids.insert(x.get<std::string>());
      }
    }
    if (wd.contains("tables") && wd["tables"].is_object() &&
        wd["tables"].contains("workspaces") && wd["tables"]["workspaces"].is_object()) {
      for (const auto& [_, winfo] : wd["tables"]["workspaces"].items()) {
        if (!winfo.is_object()) continue;
        std::string wpath = JsonString(winfo, "path");
        if (wpath.empty() || !winfo.contains("sessionIds") || !winfo["sessionIds"].is_array()) {
          continue;
        }
        for (const auto& wsid : winfo["sessionIds"]) {
          if (wsid.is_string()) ws_cwd_by_sid[wsid.get<std::string>()] = wpath;
        }
      }
    }
  }

  std::vector<Row> rows;
  nlohmann::json bp;
  if (LoadJsonFile(home + "/.agent-pocket/dsh-bridge.json", &bp) && bp.is_object()) {
    int port = static_cast<int>(JsonInt64(bp, "port", 0));
    std::string token = JsonString(bp, "token");
    if (port > 0 && !token.empty()) {
      auto r = RunCommand(
          "curl -sS --max-time 3 -H " + ShellQuote("x-agent-pocket-token: " + token) + " " +
              ShellQuote("http://127.0.0.1:" + std::to_string(port) + "/sessions"),
          "", 4000);
      nlohmann::json data;
      if (r.exit_code == 0 && ParseJsonText(r.stdout_text, &data) && data.is_object() &&
          data.contains("items") && data["items"].is_array()) {
        for (const auto& it : data["items"]) {
          if (!it.is_object() || JsonBool(it, "blank")) continue;
          std::string sid = NormalizeDshSessionId(JsonString(it, "sessionId"));
          if (sid.empty() || archived_ids.count(sid) > 0 || deleted_ids.count(sid) > 0) continue;
          nlohmann::json vals = nlohmann::json::object();
          if (it.contains("projections") && it["projections"].is_object() &&
              it["projections"].contains("values") && it["projections"]["values"].is_object()) {
            vals = it["projections"]["values"];
          }
          std::string title = SanitizeInlineText(JsonString(vals, "title"));
          std::string cwd = SanitizeInlineText(JsonString(vals, "workingDirectory"));
          if (cwd.empty()) cwd = SanitizeInlineText(JsonString(it, "cwd"));
          if (cwd.empty() && ws_cwd_by_sid.count(sid) > 0) cwd = SanitizeInlineText(ws_cwd_by_sid[sid]);
          std::string model = vals.contains("modelSelection")
                                  ? ExtractDshModelFromSelection(vals["modelSelection"])
                                  : "";
          int64_t upd_ms = JsonInt64(it, "updatedAt", 0);
          SessionSummary ss;
          ss.tool_id = Id();
          ss.session_id = sid;
          ss.title = title.empty() ? sid : title;
          ss.project_path = cwd;
          ss.updated_at = FormatEpochIsoUtc(static_cast<double>(upd_ms));
          ss.status = JsonBool(it, "running") ? "RUN_STATE_RUNNING" : "desktop_live";
          ss.model = model;
          rows.push_back({upd_ms, std::move(ss)});
        }
      }
    }
  }

  if (rows.empty()) {
    std::error_code ec;
    fs::path pc_dir = fs::path(home) / ".dsh" / "storages" / "session_projcache" / "sessions";
    if (fs::is_directory(pc_dir, ec)) {
      for (const auto& entry : fs::directory_iterator(pc_dir, ec)) {
        if (!entry.is_regular_file(ec)) continue;
        std::string fn = entry.path().filename().string();
        if (fn.size() <= 5 || fn.compare(fn.size() - 5, 5, ".json") != 0) continue;
        nlohmann::json doc;
        if (!LoadJsonFile(entry.path().string(), &doc) || !doc.is_object()) continue;
        const nlohmann::json rec =
            (doc.contains("record") && doc["record"].is_object()) ? doc["record"]
                                                                  : nlohmann::json::object();
        const nlohmann::json r =
            (rec.contains("rows") && rec["rows"].is_object()) ? rec["rows"]
                                                              : nlohmann::json::object();
        nlohmann::json meta = nlohmann::json::object();
        if (r.contains("sessionListMetadata") && r["sessionListMetadata"].is_object() &&
            r["sessionListMetadata"].contains("val") &&
            r["sessionListMetadata"]["val"].is_object()) {
          meta = r["sessionListMetadata"]["val"];
        }
        if (JsonBool(meta, "blank")) continue;
        std::string sid = NormalizeDshSessionId(fn.substr(0, fn.size() - 5));
        if (sid.empty() || archived_ids.count(sid) > 0 || deleted_ids.count(sid) > 0) continue;
        std::string title = (r.contains("title") && r["title"].is_object())
                                ? SanitizeInlineText(JsonString(r["title"], "val"))
                                : "";
        std::string cwd = (r.contains("workingDirectory") && r["workingDirectory"].is_object())
                              ? SanitizeInlineText(JsonString(r["workingDirectory"], "val"))
                              : "";
        if (cwd.empty() && rec.contains("identity") && rec["identity"].is_object()) {
          cwd = SanitizeInlineText(JsonString(rec["identity"], "cwd"));
        }
        if (cwd.empty() && ws_cwd_by_sid.count(sid) > 0) cwd = SanitizeInlineText(ws_cwd_by_sid[sid]);
        std::string model = (r.contains("modelSelection") && r["modelSelection"].is_object() &&
                             r["modelSelection"].contains("val"))
                                ? ExtractDshModelFromSelection(r["modelSelection"]["val"])
                                : "";
        int64_t upd_ms = JsonInt64(meta, "lastPromptAt", FileMtimeMs(entry.path().string()));
        SessionSummary ss;
        ss.tool_id = Id();
        ss.session_id = sid;
        ss.title = title.empty() ? sid : title;
        ss.project_path = cwd;
        ss.updated_at = FormatEpochIsoUtc(static_cast<double>(upd_ms));
        ss.status = "projcache_local";
        ss.model = model;
        rows.push_back({upd_ms, std::move(ss)});
      }
    }
  }

  std::sort(rows.begin(), rows.end(),
            [](const Row& a, const Row& b) { return a.upd_ms > b.upd_ms; });
  std::vector<SessionSummary> out;
  for (size_t i = 0; i < rows.size() && static_cast<int>(i) < limit; ++i) {
    out.push_back(std::move(rows[i].summary));
  }
  return out;
}

std::vector<SessionMessage> DshEngine::ReadSession(const std::string& session_id, int max_messages) {
  std::vector<SessionMessage> msgs;
  std::string norm_sid = NormalizeDshSessionId(session_id);
  std::string path = FindSessionFileByPrefix(HomeDir() + "/.dsh/sessions", norm_sid, "session.v4.jsonl.zstd");
  if (path.empty()) {
    path = FindSessionFileByPrefix(HomeDir() + "/.dsh/sessions", norm_sid, "session.v3.jsonl.zstd");
  }
  if (path.empty()) return msgs;

  auto r = RunCommand(ShellQuote(FindZstdBin()) + " -dc " + ShellQuote(path), "", 8000);
  if (r.exit_code != 0) return msgs;

  std::istringstream iss(r.stdout_text);
  std::string line;
  while (std::getline(iss, line)) {
    if (line.find("\"user/message\"") == std::string::npos &&
        line.find("\"assistant/message\"") == std::string::npos) {
      continue;
    }
    nlohmann::json d;
    if (!ParseJsonText(line, &d) || !d.is_object()) continue;
    std::string t = JsonString(d, "type");
    if (t == "user/message") {
      if (!d.contains("data") || !d["data"].is_object()) continue;
      const auto& data = d["data"];
      if (data.contains("source") && data["source"].is_object()) {
        std::string kind = JsonString(data["source"], "kind");
        if (!kind.empty() && kind != "user") continue;
      }
      std::string text;
      if (data.contains("content") && data["content"].is_array()) {
        for (const auto& b : data["content"]) {
          if (!b.is_object() || JsonString(b, "type") != "text") continue;
          std::string part = Trim(JsonString(b, "text"));
          if (part.empty() || part.rfind("<system-reminder>", 0) == 0 ||
              part.rfind("Time sampled while preparing turn", 0) == 0) {
            continue;
          }
          if (!text.empty()) text += "\n";
          text += part;
        }
      }
      if (!text.empty()) msgs.push_back({"user", std::move(text)});
    } else if (t == "assistant/message") {
      if (!d.contains("data") || !d["data"].is_object() ||
          !d["data"].contains("message") || !d["data"]["message"].is_object()) {
        continue;
      }
      const auto& msg = d["data"]["message"];
      std::string text;
      if (msg.contains("content") && msg["content"].is_array()) {
        for (const auto& b : msg["content"]) {
          if (!b.is_object() || JsonString(b, "type") != "text") continue;
          std::string part = Trim(JsonString(b, "text"));
          if (part.empty()) continue;
          if (!text.empty()) text += "\n";
          text += part;
        }
      }
      if (!text.empty()) msgs.push_back({"assistant", std::move(text)});
    }
  }
  if (static_cast<int>(msgs.size()) > max_messages) {
    msgs.erase(msgs.begin(), msgs.end() - max_messages);
  }
  return msgs;
}

std::string DshEngine::DetectSessionModel(const std::string& session_id) {
  std::string norm_sid = NormalizeDshSessionId(session_id);
  if (norm_sid.empty()) return "";
  nlohmann::json doc;
  std::string pc_path = HomeDir() + "/.dsh/storages/session_projcache/sessions/" + norm_sid + ".json";
  if (!LoadJsonFile(pc_path, &doc) || !doc.is_object()) return "";
  if (!doc.contains("record") || !doc["record"].is_object()) return "";
  const auto& rec = doc["record"];
  if (!rec.contains("rows") || !rec["rows"].is_object()) return "";
  const auto& rows = rec["rows"];
  if (!rows.contains("modelSelection") || !rows["modelSelection"].is_object() ||
      !rows["modelSelection"].contains("val")) {
    return "";
  }
  return ExtractDshModelFromSelection(rows["modelSelection"]["val"]);
}

ActionResult DshEngine::CreateSession(const std::string& cwd,
                                      const std::string& prompt,
                                      const std::string& /*title*/,
                                      const std::string& /*project_id*/,
                                      const ToolProgressFn& /*on_progress*/,
                                      const SessionOptions& /*options*/) {
  ActionResult res;
  res.tool_id = Id();
  auto bridge = ProbeDshDesktopBridge();
  if (bridge.alive) {
    res.mode = "desktop_live";
    std::string body = "{\"cwd\":\"" + JsonEscape(cwd) + "\",\"prompt\":\"" + JsonEscape(prompt) + "\"}";
    std::string cmd = "curl -sS --max-time 15 -X POST -H " +
                      ShellQuote("Content-Type: application/json") + " -H " +
                      ShellQuote("x-agent-pocket-token: " + bridge.token) + " -d " +
                      ShellQuote(body) + " " +
                      ShellQuote("http://127.0.0.1:" + std::to_string(bridge.port) + "/create");
    auto r = RunCommand(cmd, cwd, 16000);
    res.session_id = ExtractJsonStringField(r.stdout_text, "sessionId");
    if (r.exit_code == 0 && r.stdout_text.find("\"ok\":true") != std::string::npos && !res.session_id.empty()) {
      res.ok = true;
      res.reply_text = "已通过 DSH 桌面桥接插件创建并启动会话（免 Key · 桌面侧边栏实时可见）";
      return res;
    }
    res.error_code = "BRIDGE_CREATE_FAILED";
    res.error_message = Trim(r.stdout_text + " " + r.stderr_text);
    return res;
  }
  res.mode = "cli_native";
  if (!IsExecutable(kDshCliPath)) {
    res.error_code = "TOOL_NOT_READY";
    res.error_message = "未找到 DSH CLI";
    return res;
  }
  auto r = RunCommand(std::string(ShellQuote(kDshCliPath)) +
                          " headless --json --approval-policy never " + ShellQuote(prompt),
                      cwd, 60000);
  res.session_id = ExtractJsonStringField(r.stdout_text, "sessionId");
  if (r.stdout_text.find("MISSING_CREDENTIAL") != std::string::npos ||
      r.stdout_text.find("ACCOUNT_SIGN_IN_REQUIRED") != std::string::npos) {
    res.error_code = "MISSING_CREDENTIAL";
    res.error_message = "DSH headless 缺少凭证（桌面账号态需走 DSH 插件）";
    res.fix_hint = "配置 export DEEPSEEK_API_KEY=... 或安装 DSH desktop 插件";
    return res;
  }
  if (r.exit_code == 0 && !res.session_id.empty()) {
    res.ok = true;
    res.reply_text = ExtractJsonStringField(r.stdout_text, "text");
    return res;
  }
  res.error_code = "EXEC_FAILED";
  res.error_message = Trim(r.stdout_text + " " + r.stderr_text);
  return res;
}

ActionResult DshEngine::SendMessage(const std::string& session_id,
                                    const std::string& cwd,
                                    const std::string& prompt,
                                    const std::string& /*mode_override*/,
                                    const ToolProgressFn& /*on_progress*/,
                                    const SessionOptions& /*options*/) {
  std::string norm_sid = NormalizeDshSessionId(session_id);
  ActionResult res;
  res.tool_id = Id();
  res.session_id = norm_sid;
  auto bridge = ProbeDshDesktopBridge();
  if (bridge.alive) {
    res.mode = "desktop_live";
    std::string body = "{\"sessionId\":\"" + JsonEscape(norm_sid) + "\",\"prompt\":\"" +
                       JsonEscape(prompt) + "\"}";
    std::string cmd = "curl -sS --max-time 15 -X POST -H " +
                      ShellQuote("Content-Type: application/json") + " -H " +
                      ShellQuote("x-agent-pocket-token: " + bridge.token) + " -d " +
                      ShellQuote(body) + " " +
                      ShellQuote("http://127.0.0.1:" + std::to_string(bridge.port) + "/prompt");
    auto r = RunCommand(cmd, cwd, 16000);
    if (r.exit_code == 0 && r.stdout_text.find("\"ok\":true") != std::string::npos) {
      res.ok = true;
      res.reply_text = "已通过 DSH 桌面桥接插件向会话发送消息（免 Key · 桌面实时可见）";
      return res;
    }
    res.error_code = "BRIDGE_PROMPT_FAILED";
    res.error_message = Trim(r.stdout_text + " " + r.stderr_text);
    return res;
  }
  res.mode = "cli_native";
  auto r = RunCommand(std::string(ShellQuote(kDshCliPath)) +
                          " headless --json --approval-policy never --session-id " +
                          ShellQuote(norm_sid) + " " + ShellQuote(prompt),
                      cwd, 60000);
  if (r.stdout_text.find("MISSING_CREDENTIAL") != std::string::npos) {
    res.error_code = "MISSING_CREDENTIAL";
    res.error_message = "DSH headless 缺少凭证";
    res.fix_hint = "配置 export DEEPSEEK_API_KEY=... 或安装 DSH desktop 插件";
    return res;
  }
  if (r.exit_code == 0) {
    res.ok = true;
    res.reply_text = ExtractJsonStringField(r.stdout_text, "text");
    return res;
  }
  res.error_code = "RESUME_FAILED";
  res.error_message = Trim(r.stdout_text + " " + r.stderr_text);
  return res;
}

ActionResult DshEngine::DeleteSession(const std::string& session_id) {
  std::string norm_sid = NormalizeDshSessionId(session_id);
  ActionResult res = JsonlMirrorStore::SoftDelete(Id(), norm_sid);
  res.session_id = session_id;
  return res;
}

}  // namespace agent_pocket
