#include "infrastructure/engines/dsh_engine.hpp"

#include "infrastructure/engines/dsh_approval_helpers.hpp"
#include "infrastructure/engines/dsh_session_helpers.hpp"
#include "infrastructure/os/engine_helpers.hpp"
#include "infrastructure/storage/json_sqlite_helpers.hpp"
#include "infrastructure/storage/jsonl_mirror_store.hpp"
#include "shell_util.hpp"

#include <algorithm>
#include <chrono>
#include <filesystem>
#include <map>
#include <set>
#include <sstream>
#include <thread>

namespace fs = std::filesystem;

namespace agent_pocket {

namespace {

using namespace dsh_detail;

constexpr const char* kDshCliPath =
    "/Applications/DeepSeek Harness.app/Contents/Resources/runtime/cli/bin/dsh";

struct DshSessionRow {
  int64_t upd_ms = 0;
  SessionSummary summary;
};

void FetchDshBridgeSessions(const std::string& tool_id,
                            const std::set<std::string>& archived_ids,
                            const std::set<std::string>& deleted_ids,
                            const std::map<std::string, std::string>& ws_cwd_by_sid,
                            std::vector<DshSessionRow>* rows) {
  auto bp = LoadDshBridgeConfig();
  if (bp.port <= 0 || bp.token.empty()) return;
  auto r = RunCommand(
      "curl -sS --max-time 3 -H " + ShellQuote("x-agent-pocket-token: " + bp.token) + " " +
          ShellQuote("http://127.0.0.1:" + std::to_string(bp.port) + "/sessions"),
      "", 4000);
  nlohmann::json data;
  if (r.exit_code != 0 || !ParseJsonText(r.stdout_text, &data) || !data.is_object() ||
      !data.contains("items") || !data["items"].is_array()) {
    return;
  }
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
    if (cwd.empty() && ws_cwd_by_sid.count(sid) > 0) cwd = SanitizeInlineText(ws_cwd_by_sid.at(sid));
    int64_t upd_ms = JsonInt64(it, "updatedAt", 0);
    SessionSummary ss;
    ss.tool_id = tool_id;
    ss.session_id = sid;
    ss.title = title.empty() ? sid : title;
    ss.project_path = cwd;
    ss.updated_at = FormatEpochIsoUtc(static_cast<double>(upd_ms));
    ss.status = JsonBool(it, "running") ? "RUN_STATE_RUNNING" : "desktop_live";
    ss.model = vals.contains("modelSelection") ? ExtractDshModelFromSelection(vals["modelSelection"]) : "";
    rows->push_back({upd_ms, std::move(ss)});
  }
}

void ScanDshProjcacheSessions(const std::string& tool_id,
                              const std::set<std::string>& archived_ids,
                              const std::set<std::string>& deleted_ids,
                              const std::map<std::string, std::string>& ws_cwd_by_sid,
                              std::vector<DshSessionRow>* rows) {
  std::error_code ec;
  fs::path pc_dir = fs::path(HomeDir()) / ".dsh" / "storages" / "session_projcache" / "sessions";
  if (!fs::is_directory(pc_dir, ec)) return;
  for (const auto& entry : fs::directory_iterator(pc_dir, ec)) {
    if (!entry.is_regular_file(ec)) continue;
    std::string fn = entry.path().filename().string();
    if (fn.size() <= 5 || fn.compare(fn.size() - 5, 5, ".json") != 0) continue;
    nlohmann::json doc;
    if (!LoadJsonFile(entry.path().string(), &doc) || !doc.is_object()) continue;
    const nlohmann::json rec =
        (doc.contains("record") && doc["record"].is_object()) ? doc["record"] : nlohmann::json::object();
    const nlohmann::json r =
        (rec.contains("rows") && rec["rows"].is_object()) ? rec["rows"] : nlohmann::json::object();
    nlohmann::json meta = (r.contains("sessionListMetadata") && r["sessionListMetadata"].is_object() &&
                           r["sessionListMetadata"].contains("val") &&
                           r["sessionListMetadata"]["val"].is_object())
                              ? r["sessionListMetadata"]["val"]
                              : nlohmann::json::object();
    if (JsonBool(meta, "blank")) continue;
    std::string sid = NormalizeDshSessionId(fn.substr(0, fn.size() - 5));
    if (sid.empty() || archived_ids.count(sid) > 0 || deleted_ids.count(sid) > 0) continue;
    std::string title = (r.contains("title") && r["title"].is_object())
                            ? SanitizeInlineText(JsonString(r["title"], "val")) : "";
    std::string cwd = (r.contains("workingDirectory") && r["workingDirectory"].is_object())
                          ? SanitizeInlineText(JsonString(r["workingDirectory"], "val")) : "";
    if (cwd.empty() && rec.contains("identity") && rec["identity"].is_object()) {
      cwd = SanitizeInlineText(JsonString(rec["identity"], "cwd"));
    }
    if (cwd.empty() && ws_cwd_by_sid.count(sid) > 0) cwd = SanitizeInlineText(ws_cwd_by_sid.at(sid));
    int64_t upd_ms = JsonInt64(meta, "lastPromptAt", FileMtimeMs(entry.path().string()));
    SessionSummary ss;
    ss.tool_id = tool_id;
    ss.session_id = sid;
    ss.title = title.empty() ? sid : title;
    ss.project_path = cwd;
    ss.updated_at = FormatEpochIsoUtc(static_cast<double>(upd_ms));
    ss.status = "projcache_local";
    ss.model = (r.contains("modelSelection") && r["modelSelection"].is_object() &&
                r["modelSelection"].contains("val"))
                   ? ExtractDshModelFromSelection(r["modelSelection"]["val"]) : "";
    rows->push_back({upd_ms, std::move(ss)});
  }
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
    r.permission_modes = {"auto", "ask", "plan"};
    r.default_permission_mode = "auto";
    r.supports_session_config = true;
    if (IsDshBridgeApprovalSupported()) {
      r.detail = "DSH 桌面桥接插件在线（免 Key 复用桌面账号 · 支持远程审批与侧边栏实时联动）";
    } else {
      r.detail = "DSH 桌面桥接插件在线（当前运行的为旧版插件，暂不支持远程审批）";
      r.fix_hint = "重启一次 DeepSeek Harness.app 即可加载新版桥接插件并启用手机端远程审批";
    }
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
    std::string bridge_dir = HomeDir() + "/.agent-pocket/plugins/dsh-bridge";
#ifdef AGENT_POCKET_REPO_DIR
    if (!PathExists(bridge_dir) &&
        PathExists(std::string(AGENT_POCKET_REPO_DIR) + "/connector/plugins/dsh-bridge")) {
      bridge_dir = std::string(AGENT_POCKET_REPO_DIR) + "/connector/plugins/dsh-bridge";
    }
#endif
    r.fix_hint = "执行: " + ShellQuote(kDshCliPath) + " plugin --profile desktop add " +
                 ShellQuote(bridge_dir);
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
  std::set<std::string> seen_paths;
  nlohmann::json d;
  if (LoadJsonFile(HomeDir() + "/.dsh/storages/workspace.json", &d) && d.is_object() &&
      d.contains("tables") && d["tables"].is_object() &&
      d["tables"].contains("workspaces") && d["tables"]["workspaces"].is_object()) {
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
      std::string wpath = JsonlMirrorStore::NormalizeWorkspacePath(JsonString(w, "path"));
      if (wpath.empty() || !IsExistingDirectory(wpath)) continue;
      seen_paths.insert(wpath);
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
  }

  std::set<std::string> archived_ids;
  std::set<std::string> deleted_ids = LoadDeletedDshSessionIds();
  std::map<std::string, std::string> ws_cwd_by_sid;
  LoadDshWorkspaceMeta(&archived_ids, &ws_cwd_by_sid);
  std::error_code ec;
  fs::path pc_dir = fs::path(HomeDir()) / ".dsh" / "storages" / "session_projcache" / "sessions";
  if (fs::is_directory(pc_dir, ec)) {
    for (const auto& entry : fs::directory_iterator(pc_dir, ec)) {
      if (!entry.is_regular_file(ec)) continue;
      std::string fn = entry.path().filename().string();
      if (fn.size() <= 5 || fn.compare(fn.size() - 5, 5, ".json") != 0) continue;
      nlohmann::json doc;
      if (!LoadJsonFile(entry.path().string(), &doc) || !doc.is_object()) continue;
      const nlohmann::json rec =
          (doc.contains("record") && doc["record"].is_object()) ? doc["record"] : nlohmann::json::object();
      const nlohmann::json r =
          (rec.contains("rows") && rec["rows"].is_object()) ? rec["rows"] : nlohmann::json::object();
      nlohmann::json meta = (r.contains("sessionListMetadata") && r["sessionListMetadata"].is_object() &&
                             r["sessionListMetadata"].contains("val") &&
                             r["sessionListMetadata"]["val"].is_object())
                                ? r["sessionListMetadata"]["val"]
                                : nlohmann::json::object();
      if (JsonBool(meta, "blank")) continue;
      std::string sid = NormalizeDshSessionId(fn.substr(0, fn.size() - 5));
      if (sid.empty() || archived_ids.count(sid) > 0 || deleted_ids.count(sid) > 0) continue;
      std::string cwd = (r.contains("workingDirectory") && r["workingDirectory"].is_object())
                            ? JsonString(r["workingDirectory"], "val") : "";
      if (cwd.empty() && rec.contains("identity") && rec["identity"].is_object()) {
        cwd = JsonString(rec["identity"], "cwd");
      }
      std::string wpath = JsonlMirrorStore::NormalizeWorkspacePath(cwd);
      if (wpath.empty() || wpath == "/" || wpath == "\\" || !IsExistingDirectory(wpath)) continue;
      if (!seen_paths.insert(wpath).second) continue;
      ProjectSummary ps;
      ps.tool_id = Id();
      ps.id = wpath;
      ps.name = SanitizeInlineText(BasenameOfPath(wpath));
      ps.path = SanitizeInlineText(wpath);
      out.push_back(std::move(ps));
    }
  }
  return out;
}

std::vector<SessionSummary> DshEngine::ListSessions(int limit) {
  std::set<std::string> archived_ids;
  std::set<std::string> deleted_ids = LoadDeletedDshSessionIds();
  std::map<std::string, std::string> ws_cwd_by_sid;
  LoadDshWorkspaceMeta(&archived_ids, &ws_cwd_by_sid);

  std::vector<DshSessionRow> rows;
  FetchDshBridgeSessions(Id(), archived_ids, deleted_ids, ws_cwd_by_sid, &rows);
  if (rows.empty()) {
    ScanDshProjcacheSessions(Id(), archived_ids, deleted_ids, ws_cwd_by_sid, &rows);
  }
  std::sort(rows.begin(), rows.end(),
            [](const DshSessionRow& a, const DshSessionRow& b) { return a.upd_ms > b.upd_ms; });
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
  std::string effective_cwd;
  std::string dir_err;
  if (!JsonlMirrorStore::EnsureWorkspaceDir(cwd, &effective_cwd, &dir_err)) {
    res.error_code = "WORKDIR_CREATE_FAILED";
    res.error_message = dir_err;
    res.fix_hint = "请检查目录路径与读写权限后重试";
    return res;
  }
  auto bridge = ProbeDshDesktopBridge();
  if (bridge.alive) {
    res.mode = "desktop_live";
    std::string body =
        "{\"cwd\":\"" + JsonEscape(effective_cwd) + "\",\"prompt\":\"" + JsonEscape(prompt) + "\"}";
    auto r = DshBridgePost(bridge, "/create", body);
    nlohmann::json resp;
    if (r.exit_code == 0 && ParseJsonText(r.stdout_text, &resp) && resp.is_object() &&
        JsonBool(resp, "ok", false)) {
      res.session_id = NormalizeDshSessionId(JsonString(resp, "sessionId"));
      if (!res.session_id.empty()) {
        res.ok = true;
        res.reply_text = "已通过 DSH 桌面桥接插件创建并启动会话（免 Key · 桌面侧边栏实时可见）";
        return res;
      }
    }
    ApplyDshBridgeError(r, "BRIDGE_CREATE_FAILED", &res);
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
                      effective_cwd, 60000);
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

  std::string session_cwd = ResolveDshSessionWorkingDir(norm_sid, cwd);
  if (!session_cwd.empty() && !IsExistingDirectory(session_cwd)) {
    res.error_code = "WORKDIR_NOT_FOUND";
    res.error_message = "该 DSH 会话绑定的工作目录已不存在（" + session_cwd + "），无法继续发送消息。";
    res.fix_hint = "请确认该目录是否已被删除或移动，或在有效项目目录下新建 DSH 会话后再发送。";
    return res;
  }

  auto bridge = ProbeDshDesktopBridge();
  if (bridge.alive) {
    res.mode = "desktop_live";
    int64_t before_seq = ReadDshProjcacheInfo(norm_sid).turn_seq;
    int64_t started_ms = JsonlMirrorStore::NowMs();
    std::string body = "{\"sessionId\":\"" + JsonEscape(norm_sid) + "\",\"prompt\":\"" +
                       JsonEscape(prompt) + "\"}";
    auto r = DshBridgePost(bridge, "/prompt", body);
    nlohmann::json resp;
    if (r.exit_code == 0 && ParseJsonText(r.stdout_text, &resp) && resp.is_object() &&
        JsonBool(resp, "ok", false)) {
      std::this_thread::sleep_for(std::chrono::milliseconds(350));
      std::string turn_err = ReadDshRecentTurnError(norm_sid, before_seq, started_ms - 1000);
      if (!turn_err.empty()) {
        if (turn_err.find("working-directory: directory does not exist") != std::string::npos ||
            turn_err.find("is also unavailable") != std::string::npos) {
          res.error_code = "WORKDIR_NOT_FOUND";
          res.error_message = "该 DSH 会话绑定的工作目录不可用：" + turn_err;
          res.fix_hint = "请确认目录是否存在，或在有效项目目录下新建 DSH 会话后再发送。";
        } else {
          res.error_code = "DSH_TURN_FAILED";
          res.error_message = "DSH 桌面端本轮运行失败：" + turn_err;
          res.fix_hint = "请在 DeepSeek Harness 桌面端查看该会话错误提示并清理排队消息。";
        }
        return res;
      }
      res.ok = true;
      res.reply_text = "已通过 DSH 桌面桥接插件向会话发送消息（免 Key · 桌面实时可见）";
      return res;
    }
    ApplyDshBridgeError(r, "BRIDGE_PROMPT_FAILED", &res);
    return res;
  }

  res.mode = "cli_native";
  std::string cli_cwd =
      JsonlMirrorStore::ResolveWorkspaceDir(session_cwd.empty() ? cwd : session_cwd);
  auto r = RunCommand(std::string(ShellQuote(kDshCliPath)) +
                          " headless --json --approval-policy never --session-id " +
                          ShellQuote(norm_sid) + " " + ShellQuote(prompt),
                      cli_cwd, 60000);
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

bool DshEngine::IsSessionRunning(const std::string& session_id) {
  return IsDshSessionRunning(NormalizeDshSessionId(session_id));
}

PendingInteraction DshEngine::DetectPendingApproval(const std::string& session_id) {
  return DetectDshPendingApproval(NormalizeDshSessionId(session_id), IsDesktopAppRunning());
}

ActionResult DshEngine::SubmitApprovalDecision(const std::string& session_id,
                                               const std::string& approval_id,
                                               const std::string& decision,
                                               const std::string& reason) {
  return SubmitDshApprovalDecision(NormalizeDshSessionId(session_id), approval_id, decision,
                                   reason);
}

}  // namespace agent_pocket
