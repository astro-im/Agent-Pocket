#include "infrastructure/engines/codex_engine.hpp"

#include "infrastructure/engines/codex_model_resolver.hpp"
#include "infrastructure/os/engine_helpers.hpp"
#include "infrastructure/storage/jsonl_mirror_store.hpp"
#include "shell_util.hpp"

#include <filesystem>
#include <fstream>
#include <sstream>

namespace fs = std::filesystem;

namespace agent_pocket {

std::string CodexEngine::FindCodexCommand() {
  auto r = RunCommand("which codex 2>/dev/null", "", 2000);
  std::string p = Trim(r.stdout_text);
  if (!p.empty() && IsExecutable(p)) return ShellQuote(p);
  auto npx = RunCommand("which npx 2>/dev/null", "", 2000);
  if (!Trim(npx.stdout_text).empty()) return "npx -y @openai/codex";
  return "";
}

std::vector<std::string> CodexEngine::DetectAccessibleModels() {
  return CodexModelResolver::LoadAccessibleModels(HomeDir() + "/.codex");
}

std::string CodexEngine::DetectCodexModel() {
  auto models = DetectAccessibleModels();
  if (!models.empty()) return models.front();
  return CodexModelResolver::ReadConfigModel(HomeDir() + "/.codex");
}

std::string CodexEngine::BuildModelFlag(const std::string& requested_model) {
  return CodexModelResolver::BuildModelFlag(requested_model);
}

bool CodexEngine::IsModelUnsupportedError(const std::string& stdout_text,
                                          const std::string& stderr_text) {
  return CodexModelResolver::IsModelUnsupportedError(stdout_text, stderr_text);
}

std::string CodexEngine::FormatCodexError(const std::string& stdout_text,
                                          const std::string& stderr_text) {
  return CodexModelResolver::FormatCodexError(stdout_text, stderr_text, DetectAccessibleModels());
}

bool CodexEngine::IsDesktopAppRunning() {
#ifdef _WIN32
  return HasWindowsProcess({"Codex.exe", "ChatGPT.exe"});
#elif defined(__APPLE__)
  return PgrepMatch("(Codex|ChatGPT)\\.app/Contents/MacOS/(Codex|ChatGPT)");
#else
  return PgrepMatch("codex-desktop|chatgpt", true);
#endif
}

ToolCheckResult CodexEngine::Check() {
  ToolCheckResult r;
  r.id = Id();
  r.display_name = DisplayName();
  r.mode = "desktop_live";

#ifdef _WIN32
  std::string local_app = GetEnvString("LOCALAPPDATA");
  bool app_installed = !local_app.empty() &&
      (PathExists(local_app + "\\Programs\\Codex\\Codex.exe") ||
       PathExists(local_app + "\\Programs\\ChatGPT\\ChatGPT.exe"));
#elif defined(__APPLE__)
  bool app_installed = PathExists("/Applications/Codex.app") ||
                       PathExists(HomeDir() + "/Applications/Codex.app") ||
                       PathExists("/Applications/ChatGPT.app") ||
                       PathExists(HomeDir() + "/Applications/ChatGPT.app");
#else
  bool app_installed = false;
#endif
  r.app_running = IsDesktopAppRunning();
  r.default_model = "auto";
  r.models = {"auto"};
  auto accessible_models = DetectAccessibleModels();
  if (!accessible_models.empty()) {
    for (const auto& m : accessible_models) {
      if (m != "auto") r.models.push_back(m);
    }
  } else {
    std::string cfg_model = CodexModelResolver::ReadConfigModel(HomeDir() + "/.codex");
    if (!cfg_model.empty() && !CodexModelResolver::IsAutoModel(cfg_model)) {
      r.models.push_back(cfg_model);
    }
  }
  r.permission_modes = {"auto", "plan"};
  r.default_permission_mode = "auto";
  r.supports_session_config = true;
  r.supports_model_switch_in_session = true;

  std::string codex_dir = HomeDir() + "/.codex";
  bool has_dir = PathExists(codex_dir);
  bool has_auth = PathExists(codex_dir + "/auth.json");
  r.session_count = CountLines(codex_dir + "/session_index.jsonl");
  if (r.session_count == 0) {
    r.session_count = CountFilesMatching(codex_dir + "/sessions", ".jsonl", 4);
  }
  std::string codex_cmd = FindCodexCommand();

  if (!has_dir && codex_cmd.empty() && !app_installed) {
    r.state = ToolState::kNotInstalled;
    r.detail = "未检测到 ~/.codex 或 codex CLI";
    r.fix_hint = "执行: npm i -g @openai/codex && codex login";
    return r;
  }
  if (has_auth && !codex_cmd.empty()) {
    if (app_installed && !r.app_running) {
      r.state = ToolState::kNotRunning;
      r.detail = "Codex 桌面端未启动（已登录，打开桌面端后即可实时处理队列任务）";
      r.fix_hint = "在电脑上打开 Codex 桌面端，或直接点击一键启动";
      return r;
    }
    r.state = ToolState::kReady;
    r.detail = r.app_running
                   ? "Codex 桌面端在线（支持 codex queue 桌面入队与 exec resume）"
                   : "已复用 ~/.codex/auth.json（支持 codex queue 桌面入队与 exec resume）";
    return r;
  }
  r.state = ToolState::kNeedsSetup;
  if (!has_auth) {
    r.detail = "缺少 ~/.codex/auth.json 登录态";
    r.fix_hint = "执行: codex login";
  } else {
    r.detail = "已有历史会话与登录态，但缺少 codex CLI";
    r.fix_hint = "执行: npm i -g @openai/codex";
  }
  return r;
}

ActionResult CodexEngine::LaunchDesktopApp() {
  std::string local_app = GetEnvString("LOCALAPPDATA");
  return LaunchDesktopByPlatform(
      Id(), IsDesktopAppRunning(),
      {local_app + "\\Programs\\Codex\\Codex.exe", local_app + "\\Programs\\ChatGPT\\ChatGPT.exe"},
      {"Codex", "ChatGPT"}, {"codex-desktop", "chatgpt"});
}

std::vector<ProjectSummary> CodexEngine::ListProjects() {
  const char* py = R"PY(
import json, os
p = os.path.expanduser("~/.codex/.codex-global-state.json")
if not os.path.exists(p): raise SystemExit(0)
projs = json.load(open(p)).get("local-projects", {})
for pid, info in list(projs.items())[:100]:
    roots = info.get("rootPaths") or []
    wpath = roots[0] if roots else ""
    wname = info.get("name") or os.path.basename(wpath) or pid[:8]
    if wpath: print(f"{pid}\t{wname}\t{wpath}")
)PY";
  auto r = RunCommand(std::string("python3 -c ") + ShellQuote(py), "", 3000);
  return r.exit_code == 0 ? JsonlMirrorStore::ParseProjectTsv(Id(), r.stdout_text)
                          : std::vector<ProjectSummary>{};
}

std::vector<SessionSummary> CodexEngine::ListSessions(int limit) {
  const char* py = R"PY(
import json, os, subprocess, sys
limit = int(sys.argv[1])
home = os.path.expanduser("~")
idx_path = os.path.join(home, ".codex/session_index.jsonl")
if not os.path.isfile(idx_path): raise SystemExit(0)
lines = [l.strip() for l in open(idx_path, errors="ignore") if l.strip()]
recent = []
for raw in reversed(lines[-limit:]):
    try:
        d = json.loads(raw)
        if d.get("id"): recent.append((d["id"], d.get("thread_name", ""), d.get("updated_at", "")))
    except Exception:
        pass
if not recent: raise SystemExit(0)
need = {sid for sid, _, _ in recent}
cwd_map = {}
sess_root = os.path.join(home, ".codex/sessions")
if os.path.isdir(sess_root):
    for root, _, files in os.walk(sess_root):
        if not need: break
        for fn in files:
            if not (fn.endswith(".jsonl") or fn.endswith(".jsonl.zst")): continue
            matched = next((sid for sid in list(need) if sid in fn), None)
            if not matched: continue
            fp = os.path.join(root, fn)
            first = ""
            try:
                if fn.endswith(".jsonl"):
                    with open(fp, errors="ignore") as f: first = f.readline()
                else:
                    out = subprocess.check_output(["zstd", "-dc", fp], stderr=subprocess.DEVNULL, timeout=3)
                    nl = out.find(b"\n")
                    first = (out[:nl] if nl >= 0 else out).decode("utf-8", errors="ignore")
                if first:
                    meta = json.loads(first)
                    cwd = (meta.get("payload") or {}).get("cwd") or meta.get("cwd") or ""
                    if cwd: cwd_map[matched] = cwd
            except Exception:
                pass
            need.discard(matched)
for sid, title, upd in recent:
    t = (title or sid).replace("\t", " ").replace("\n", " ")
    c = cwd_map.get(sid, "").replace("\t", " ").replace("\n", " ")
    u = (upd or "").replace("\t", " ").replace("\n", " ")
    print(f"{sid}\t{t}\t{c}\t{u}\tindexed")
)PY";
  auto r = RunCommand(std::string("python3 -c ") + ShellQuote(py) + " " + std::to_string(limit), "", 5000);
  return r.exit_code == 0 ? JsonlMirrorStore::ParseSessionTsv(Id(), r.stdout_text)
                          : std::vector<SessionSummary>{};
}

std::vector<SessionMessage> CodexEngine::ReadSession(const std::string& session_id, int max_messages) {
  std::vector<SessionMessage> msgs;
  auto push_trimmed = [&](const std::string& role, const std::string& text) {
    std::string t = Trim(text);
    if (!t.empty()) msgs.push_back({role, t});
  };
  auto parse_stream = [&](std::istream& in) {
    std::string line;
    while (std::getline(in, line)) {
      if (line.find("\"type\":\"task_complete\"") != std::string::npos) {
        push_trimmed("assistant", ExtractJsonStringField(line, "last_agent_message"));
      } else if (line.find("\"role\":\"user\"") != std::string::npos &&
                 line.find("\"input_text\"") != std::string::npos) {
        std::string t = ExtractJsonStringField(line, "text");
        if (t.find("<environment_context>") == std::string::npos &&
            t.find("# AGENTS.md instructions") == std::string::npos) {
          push_trimmed("user", t);
        }
      }
    }
  };
  std::string path = FindSessionFileByPrefix(HomeDir() + "/.codex/sessions", session_id, ".jsonl");
  if (!path.empty()) {
    std::ifstream in(path);
    parse_stream(in);
  } else {
    std::string zpath = FindSessionFileByPrefix(HomeDir() + "/.codex/sessions", session_id, ".jsonl.zst");
    if (!zpath.empty()) {
      auto r = RunCommand(ShellQuote(FindZstdBin()) + " -dc " + ShellQuote(zpath), "", 8000);
      std::istringstream iss(r.stdout_text);
      parse_stream(iss);
    }
  }
  if (static_cast<int>(msgs.size()) > max_messages) {
    msgs.erase(msgs.begin(), msgs.end() - max_messages);
  }
  return msgs;
}

ActionResult CodexEngine::CreateSession(const std::string& cwd,
                                        const std::string& prompt,
                                        const std::string& /*title*/,
                                        const std::string& /*project_id*/,
                                        const ToolProgressFn& /*on_progress*/,
                                        const SessionOptions& options) {
  ActionResult res;
  res.tool_id = Id();
  res.mode = "cli_native";
  std::string cmd_bin = FindCodexCommand();
  if (cmd_bin.empty()) {
    res.error_code = "TOOL_NOT_READY";
    res.error_message = "未找到 codex CLI";
    res.fix_hint = "执行: npm i -g @openai/codex";
    return res;
  }
  std::string perm_flag = (options.permission_mode == "plan") ? " -s read-only" : "";
  auto run_exec = [&](const std::string& mflag) {
    std::string cmd = cmd_bin + " exec --skip-git-repo-check --json" + perm_flag + mflag + " " +
                      ShellQuote(prompt);
    return RunCommand(cmd, cwd, 60000);
  };
  auto fb = CodexModelResolver::RunWithFallback(HomeDir() + "/.codex", options.model, run_exec);
  const auto& r = fb.exec;
  res.session_id = ExtractJsonStringField(r.stdout_text, "thread_id");
  std::string msg = ExtractJsonStringField(r.stdout_text, "text");
  if (r.exit_code == 0 && !res.session_id.empty()) {
    res.ok = true;
    res.reply_text = msg.empty() ? r.stdout_text : msg;
    return res;
  }
  res.error_code = "EXEC_FAILED";
  res.error_message = FormatCodexError(r.stdout_text, r.stderr_text);
  return res;
}

ActionResult CodexEngine::SendMessage(const std::string& session_id,
                                      const std::string& cwd,
                                      const std::string& prompt,
                                      const std::string& mode_override,
                                      const ToolProgressFn& /*on_progress*/,
                                      const SessionOptions& options) {
  ActionResult res;
  res.tool_id = Id();
  res.session_id = session_id;
  std::string cmd_bin = FindCodexCommand();
  if (cmd_bin.empty()) {
    res.error_code = "TOOL_NOT_READY";
    res.error_message = "未找到 codex CLI";
    return res;
  }
  if (mode_override == "exec") {
    res.mode = "cli_native";
    std::string perm_flag = (options.permission_mode == "plan") ? " -s read-only" : "";
    auto run_resume = [&](const std::string& mflag) {
      std::string cmd = cmd_bin + " exec resume --skip-git-repo-check --json" + perm_flag + mflag +
                        " " + ShellQuote(session_id) + " " + ShellQuote(prompt);
      return RunCommand(cmd, cwd, 60000);
    };
    auto fb = CodexModelResolver::RunWithFallback(HomeDir() + "/.codex", options.model, run_resume);
    const auto& r = fb.exec;
    std::string msg = ExtractJsonStringField(r.stdout_text, "text");
    if (r.exit_code == 0) {
      res.ok = true;
      res.reply_text = msg.empty() ? Trim(r.stdout_text) : msg;
      return res;
    }
    res.error_code = "RESUME_FAILED";
    res.error_message = FormatCodexError(r.stdout_text, r.stderr_text);
    return res;
  }
  res.mode = "desktop_live";
  std::string cmd = cmd_bin + " queue --thread " + ShellQuote(session_id) +
                    " --message " + ShellQuote(prompt) + " --resume";
  auto r = RunCommand(cmd, cwd, 15000);
  if (r.exit_code == 0) {
    res.ok = true;
    res.reply_text = "已将消息加入 Codex 桌面端队列，等待回复中...";
    return res;
  }
  res.error_code = "QUEUE_FAILED";
  res.error_message = Trim(r.stdout_text + " " + r.stderr_text);
  return res;
}

ActionResult CodexEngine::DeleteSession(const std::string& session_id) {
  ActionResult res;
  res.tool_id = Id();
  res.session_id = session_id;
  std::string trash_dir = HomeDir() + "/.agent-pocket/trash/codex";
  std::error_code ec;
  fs::create_directories(trash_dir, ec);
  std::string p = FindSessionFileByPrefix(HomeDir() + "/.codex/sessions", session_id, ".jsonl");
  if (p.empty()) p = FindSessionFileByPrefix(HomeDir() + "/.codex/sessions", session_id, ".jsonl.zst");
  if (!p.empty()) fs::rename(p, trash_dir + "/" + fs::path(p).filename().string(), ec);
  res.ok = true;
  res.mode = "soft_delete";
  res.reply_text = "已移入回收站 (~/.agent-pocket/trash/codex)";
  return res;
}

PendingInteraction CodexEngine::DetectPendingQuestion(const std::string& session_id) {
  PendingInteraction out;
  std::string codex_dir = HomeDir() + "/.codex/sessions";
  if (session_id.empty() || !PathExists(codex_dir)) return out;
  const char* py_codex = R"PY(
import json, os, sys
root, sid = sys.argv[1], sys.argv[2]
matches = [os.path.join(dp, fn) for dp, _, fns in os.walk(root) for fn in fns if fn.endswith(".jsonl") and sid in fn]
if not matches: raise SystemExit(0)
matches.sort(key=lambda p: os.path.getmtime(p), reverse=True)
pending_call, answered_ids = None, set()
for line in open(matches[0], encoding="utf-8", errors="ignore"):
    try: d = json.loads(line)
    except Exception: continue
    if d.get("type") != "response_item": continue
    pl = d.get("payload") or {}
    if pl.get("type") == "function_call" and pl.get("name") in ("request_user_input", "request_user_input_async"):
        pending_call = pl
    elif pl.get("type") == "function_call_output" and pl.get("call_id"):
        answered_ids.add(pl["call_id"])
if not pending_call or (pending_call.get("call_id") in answered_ids): raise SystemExit(0)
raw_args = pending_call.get("arguments", "{}")
args = json.loads(raw_args) if isinstance(raw_args, str) else raw_args
norm_qs = []
for item in (args.get("questions") or []):
    if not isinstance(item, dict): continue
    qtext = item.get("question") or item.get("title") or item.get("header") or "请选择一项"
    opts = []
    for o in (item.get("options") or []):
        if isinstance(o, dict):
            label = str(o.get("label") or o.get("title") or o.get("value") or "").strip()
            desc = str(o.get("description") or "").strip()
            if label: opts.append(f"{label} — {desc}" if desc else label)
        elif isinstance(o, str) and o.strip():
            opts.append(o.strip())
    norm_qs.append({"question": str(qtext), "options": opts,
                    "is_multi_select": bool(item.get("is_multi_select") or item.get("multi_select") or False)})
if norm_qs:
    print(json.dumps({"call_id": pending_call.get("call_id") or "", "questions": norm_qs}, ensure_ascii=False))
)PY";
  auto qr = RunCommand(std::string("python3 -c ") + ShellQuote(py_codex) + " " +
                           ShellQuote(codex_dir) + " " + ShellQuote(session_id),
                       "", 3000);
  std::string qjson = Trim(qr.stdout_text);
  if (!qjson.empty()) {
    out.found = true;
    out.can_reply_remotely = true;
    out.data_json = qjson;
  }
  return out;
}

}  // namespace agent_pocket
