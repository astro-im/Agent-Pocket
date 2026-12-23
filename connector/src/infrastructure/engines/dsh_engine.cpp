#include "infrastructure/engines/dsh_engine.hpp"

#include "infrastructure/os/engine_helpers.hpp"
#include "infrastructure/storage/jsonl_mirror_store.hpp"
#include "shell_util.hpp"

#include <cstdlib>
#include <filesystem>
#include <fstream>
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
  const char* py = R"PY(
import json, os
p = os.path.expanduser("~/.dsh/storages/workspace.json")
if not os.path.exists(p): raise SystemExit(0)
d = json.load(open(p))
ws_map = d.get("tables", {}).get("workspaces", {})
order = d.get("global", {}).get("workspaceIds", list(ws_map.keys()))
seen = set()
for wid in list(order) + list(ws_map.keys()):
    if wid in seen or wid not in ws_map: continue
    seen.add(wid)
    w = ws_map[wid] or {}
    wpath = w.get("path") or ""
    wname = w.get("title") or w.get("name") or os.path.basename(wpath) or wid[:8]
    if wpath: print(f"{wid}\t{wname}\t{wpath}")
)PY";
  auto r = RunCommand(std::string("python3 -c ") + ShellQuote(py), "", 3000);
  return r.exit_code == 0 ? JsonlMirrorStore::ParseProjectTsv(Id(), r.stdout_text)
                          : std::vector<ProjectSummary>{};
}

std::vector<SessionSummary> DshEngine::ListSessions(int limit) {
  const char* py = R"PY(
import datetime, json, os, sys, urllib.request
limit = int(sys.argv[1])
home = os.path.expanduser("~")
rows = []
def fmt_ms(ms):
    try:
        v = float(ms)
        if v <= 0: return ""
        if v > 1e11: v /= 1000.0
        return datetime.datetime.fromtimestamp(v, tz=datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")
    except Exception:
        return ""
archived_ids, ws_cwd_by_sid = set(), {}
ws_json = os.path.join(home, ".dsh/storages/workspace.json")
if os.path.isfile(ws_json):
    try:
        wd = json.load(open(ws_json))
        archived_ids = set((wd.get("global") or {}).get("archivedSessionIds") or [])
        for winfo in ((wd.get("tables") or {}).get("workspaces") or {}).values():
            wpath = (winfo or {}).get("path") or ""
            if wpath:
                for wsid in ((winfo or {}).get("sessionIds") or []): ws_cwd_by_sid[wsid] = wpath
    except Exception:
        pass
bp = os.path.join(home, ".agent-pocket/dsh-bridge.json")
if os.path.isfile(bp):
    try:
        b = json.load(open(bp))
        if b.get("port") and b.get("token"):
            req = urllib.request.Request(f"http://127.0.0.1:{b['port']}/sessions",
                                         headers={"x-agent-pocket-token": b["token"]})
            with urllib.request.urlopen(req, timeout=3) as resp:
                data = json.loads(resp.read())
            for it in (data.get("items") or []):
                if it.get("blank"): continue
                sid = it.get("sessionId", "")
                if not sid or sid in archived_ids: continue
                vals = (it.get("projections") or {}).get("values") or {}
                title = (vals.get("title") or "").strip()
                cwd = (vals.get("workingDirectory") or it.get("cwd") or ws_cwd_by_sid.get(sid) or "").strip()
                upd_ms = int(it.get("updatedAt") or 0)
                st = "RUN_STATE_RUNNING" if it.get("running") else "desktop_live"
                rows.append((upd_ms, sid, title or sid, cwd, fmt_ms(upd_ms), st))
    except Exception:
        pass
if not rows:
    pc_dir = os.path.join(home, ".dsh/storages/session_projcache/sessions")
    if os.path.isdir(pc_dir):
        for fn in os.listdir(pc_dir):
            if not fn.endswith(".json"): continue
            fp = os.path.join(pc_dir, fn)
            try:
                rec = json.load(open(fp)).get("record") or {}
                r = rec.get("rows") or {}
                meta = (r.get("sessionListMetadata") or {}).get("val") or {}
                if meta.get("blank"): continue
                sid = "session-" + fn[:-5]
                if sid in archived_ids: continue
                title = str((r.get("title") or {}).get("val") or "").strip()
                cwd = str((r.get("workingDirectory") or {}).get("val") or (rec.get("identity") or {}).get("cwd") or ws_cwd_by_sid.get(sid) or "").strip()
                upd_ms = int(meta.get("lastPromptAt") or (os.path.getmtime(fp) * 1000))
                rows.append((upd_ms, sid, title or sid, cwd, fmt_ms(upd_ms), "projcache_local"))
            except Exception:
                pass
for _, sid, title, cwd, upd, st in sorted(rows, key=lambda x: x[0], reverse=True)[:limit]:
    print(f"{sid}\t{title.replace(chr(9), ' ').replace(chr(10), ' ')}\t{cwd.replace(chr(9), ' ').replace(chr(10), ' ')}\t{upd}\t{st}")
)PY";
  auto r = RunCommand(std::string("python3 -c ") + ShellQuote(py) + " " + std::to_string(limit), "", 5000);
  return r.exit_code == 0 ? JsonlMirrorStore::ParseSessionTsv(Id(), r.stdout_text)
                          : std::vector<SessionSummary>{};
}

std::vector<SessionMessage> DshEngine::ReadSession(const std::string& session_id, int max_messages) {
  std::vector<SessionMessage> msgs;
  std::string path = FindSessionFileByPrefix(HomeDir() + "/.dsh/sessions", session_id, "session.v4.jsonl.zstd");
  if (path.empty()) {
    path = FindSessionFileByPrefix(HomeDir() + "/.dsh/sessions", session_id, "session.v3.jsonl.zstd");
  }
  if (path.empty()) return msgs;

  const char* py_dsh = R"PY(
import json, subprocess, sys
zstd_bin, path = sys.argv[1], sys.argv[2]
p = subprocess.run([zstd_bin, "-dc", path], capture_output=True, text=True)
if p.returncode != 0: raise SystemExit(0)
for line in p.stdout.splitlines():
    if '"user/message"' not in line and '"assistant/message"' not in line: continue
    try: d = json.loads(line)
    except Exception: continue
    t = d.get("type")
    if t == "user/message":
        data = d.get("data") or {}
        src = (data.get("source") or {}).get("kind")
        if src and src != "user": continue
        parts = [(b.get("text") or "").strip() for b in (data.get("content") or [])
                 if isinstance(b, dict) and b.get("type") == "text"]
        text = "\n".join(x for x in parts if x and not x.startswith("<system-reminder>")
                         and not x.startswith("Time sampled while preparing turn"))
        if text: print(json.dumps({"role": "user", "text": text}, ensure_ascii=False))
    elif t == "assistant/message":
        msg = (d.get("data") or {}).get("message") or {}
        parts = [(b.get("text") or "").strip() for b in (msg.get("content") or [])
                 if isinstance(b, dict) and b.get("type") == "text"]
        text = "\n".join(x for x in parts if x)
        if text: print(json.dumps({"role": "assistant", "text": text}, ensure_ascii=False))
)PY";
  auto r = RunCommand(std::string("python3 -c ") + ShellQuote(py_dsh) + " " +
                          ShellQuote(FindZstdBin()) + " " + ShellQuote(path),
                      "", 8000);
  return r.exit_code == 0 ? JsonlMirrorStore::ParseMessageJsonLines(r.stdout_text, max_messages)
                          : msgs;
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
    std::string cmd = "curl -sS --max-time 15 -X POST -H 'Content-Type: application/json' -H " +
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
  ActionResult res;
  res.tool_id = Id();
  res.session_id = session_id;
  auto bridge = ProbeDshDesktopBridge();
  if (bridge.alive) {
    res.mode = "desktop_live";
    std::string body = "{\"sessionId\":\"" + JsonEscape(session_id) + "\",\"prompt\":\"" +
                       JsonEscape(prompt) + "\"}";
    std::string cmd = "curl -sS --max-time 15 -X POST -H 'Content-Type: application/json' -H " +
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
                          ShellQuote(session_id) + " " + ShellQuote(prompt),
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
  ActionResult res;
  res.tool_id = Id();
  res.session_id = session_id;
  std::string trash_dir = HomeDir() + "/.agent-pocket/trash/dsh";
  std::error_code ec;
  fs::create_directories(trash_dir, ec);
  std::string src = HomeDir() + "/.dsh/sessions/" + session_id;
  if (PathExists(src)) fs::rename(src, trash_dir + "/" + session_id, ec);
  res.ok = true;
  res.mode = "soft_delete";
  res.reply_text = "已移入回收站 (~/.agent-pocket/trash/dsh)";
  return res;
}

}  // namespace agent_pocket
