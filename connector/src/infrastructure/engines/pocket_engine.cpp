#include "infrastructure/engines/pocket_engine.hpp"

#include "application/engine_registry.hpp"
#include "infrastructure/engines/codex_engine.hpp"
#include "infrastructure/os/engine_helpers.hpp"
#include "infrastructure/storage/json_sqlite_helpers.hpp"
#include "infrastructure/storage/jsonl_mirror_store.hpp"
#include "shell_util.hpp"

#include <algorithm>
#include <filesystem>
#include <fstream>
#include <set>
#include <sstream>

namespace fs = std::filesystem;

namespace agent_pocket {

ToolCheckResult PocketEngine::Check() {
  ToolCheckResult r;
  r.id = Id();
  r.display_name = DisplayName();
  r.mode = "managed_cli";
  r.session_count = CountFilesMatching(HomeDir() + "/.agent-pocket/managed", ".jsonl", 2);
  if (!CodexEngine::FindCodexCommand().empty() && PathExists(HomeDir() + "/.codex/auth.json")) {
    r.state = ToolState::kReady;
    r.detail = "Agent-Pocket 自管持久线程（脱离 IDE 窗口 · 随时无限轮原会话续聊）";
  } else {
    r.state = ToolState::kNeedsSetup;
    r.detail = "需要本机 Codex CLI 登录态作为无头执行后端";
    r.fix_hint = "登录一次 Codex 桌面端或 CLI 即可自动复用";
  }
  return r;
}

ActionResult PocketEngine::LaunchDesktopApp() {
  ActionResult res;
  res.tool_id = Id();
  res.error_code = "UNSUPPORTED_TOOL";
  res.error_message = "托管线程无需启动桌面端软件";
  return res;
}

std::vector<ProjectSummary> PocketEngine::ListProjects() {
  std::vector<ProjectSummary> out;
  std::set<std::string> seen_paths;
  for (const auto& p : EngineRegistry::Instance().ListProjects("all")) {
    if (p.path.empty() || !PathExists(p.path) || seen_paths.count(p.path)) continue;
    seen_paths.insert(p.path);
    out.push_back({Id(), p.path, p.name, p.path});
  }
  return out;
}

std::vector<SessionSummary> PocketEngine::ListSessions(int limit) {
  std::vector<SessionSummary> out;
  std::string managed_dir = HomeDir() + "/.agent-pocket/managed";
  if (!PathExists(managed_dir)) return out;
  struct Item { fs::file_time_type mtime; std::string sid, path; };
  std::vector<Item> items;
  std::error_code ec;
  for (const auto& entry : fs::directory_iterator(managed_dir, ec)) {
    if (!entry.is_regular_file(ec)) continue;
    std::string fn = entry.path().filename().string();
    if (fn.size() <= 6 || fn.substr(fn.size() - 6) != ".jsonl") continue;
    items.push_back({fs::last_write_time(entry.path(), ec), fn.substr(0, fn.size() - 6),
                     entry.path().string()});
  }
  std::sort(items.begin(), items.end(), [](const Item& a, const Item& b) { return a.mtime > b.mtime; });
  for (int i = 0; i < std::min<int>(limit, static_cast<int>(items.size())); ++i) {
    std::ifstream in(items[i].path);
    std::string first_line;
    std::getline(in, first_line);
    SessionSummary s;
    s.tool_id = Id();
    s.session_id = items[i].sid;
    s.project_path = ExtractJsonStringField(first_line, "cwd");
    std::string t = ExtractJsonStringField(first_line, "title");
    s.title = t.empty() ? items[i].sid : t;
    s.updated_at = ExtractJsonStringField(first_line, "updated_at");
    s.status = "managed_cli";
    out.push_back(std::move(s));
  }
  return out;
}

std::vector<SessionMessage> PocketEngine::ReadSession(const std::string& session_id,
                                                      int max_messages) {
  std::vector<SessionMessage> msgs;
  std::ifstream in(HomeDir() + "/.agent-pocket/managed/" + session_id + ".jsonl");
  std::string line;
  while (std::getline(in, line)) {
    std::string role = ExtractJsonStringField(line, "role");
    if (role == "user" || role == "assistant") {
      std::string text = Trim(ExtractJsonStringField(line, "text"));
      if (!text.empty()) msgs.push_back({role, text});
    }
  }
  if (static_cast<int>(msgs.size()) > max_messages) {
    msgs.erase(msgs.begin(), msgs.end() - max_messages);
  }
  return msgs;
}

ActionResult PocketEngine::CreateSession(const std::string& cwd,
                                         const std::string& prompt,
                                         const std::string& title,
                                         const std::string& /*project_id*/,
                                         const ToolProgressFn& /*on_progress*/,
                                         const SessionOptions& options) {
  ActionResult res;
  res.tool_id = Id();
  res.mode = "managed_cli";
  std::string cmd_bin = CodexEngine::FindCodexCommand();
  if (cmd_bin.empty()) {
    res.error_code = "TOOL_NOT_READY";
    res.error_message = "未找到 codex CLI 作为托管线程执行后端";
    return res;
  }
  std::string model_flag = CodexEngine::BuildModelFlag(options.model);
  auto run_exec = [&](const std::string& mflag) {
    return RunCommand(cmd_bin + " exec --skip-git-repo-check --json" + mflag + " " +
                          ShellQuote(prompt),
                      cwd, 90000);
  };
  auto r = run_exec(model_flag);
  if (r.exit_code != 0 && model_flag.empty() &&
      CodexEngine::IsModelUnsupportedError(r.stdout_text, r.stderr_text)) {
    auto accessible = CodexEngine::DetectAccessibleModels();
    if (!accessible.empty()) {
      r = run_exec(" -m " + ShellQuote(accessible.front()));
    }
  }
  std::string tid = ExtractJsonStringField(r.stdout_text, "thread_id");
  std::string reply;
  std::istringstream iss(r.stdout_text);
  std::string line;
  while (std::getline(iss, line)) {
    if (line.find("\"type\":\"agent_message\"") != std::string::npos ||
        line.find("\"type\":\"item.completed\"") != std::string::npos) {
      std::string t = ExtractJsonStringField(line, "text");
      if (!t.empty()) reply = t;
    }
  }
  if (reply.empty()) reply = ExtractJsonStringField(r.stdout_text, "text");
  if (r.exit_code == 0 && !tid.empty()) {
    std::string sid = "pk_" + tid;
    std::string managed_dir = HomeDir() + "/.agent-pocket/managed";
    std::error_code ec;
    fs::create_directories(managed_dir, ec);
    std::string safe_title = title.empty() ? JsonlMirrorStore::TruncateUtf8Safe(prompt, 42) : title;
    std::ofstream out(managed_dir + "/" + sid + ".jsonl");
    std::string now_iso = FormatEpochIsoUtc(static_cast<double>(JsonlMirrorStore::NowMs()));
    out << "{\"type\":\"meta\",\"backend\":\"codex\",\"backend_tid\":\"" << JsonEscape(tid)
        << "\",\"cwd\":\"" << JsonEscape(cwd) << "\",\"title\":\"" << JsonEscape(safe_title)
        << "\",\"updated_at\":\"" << JsonEscape(now_iso) << "\"}\n";
    out << "{\"role\":\"user\",\"text\":\"" << JsonEscape(prompt) << "\"}\n";
    out << "{\"role\":\"assistant\",\"text\":\"" << JsonEscape(reply) << "\"}\n";
    res.ok = true;
    res.session_id = sid;
    res.reply_text = reply.empty() ? "托管线程已执行完成" : reply;
    return res;
  }
  res.error_code = "MANAGED_CREATE_FAILED";
  res.error_message = CodexEngine::FormatCodexError(r.stdout_text, r.stderr_text);
  return res;
}

ActionResult PocketEngine::SendMessage(const std::string& session_id,
                                       const std::string& cwd,
                                       const std::string& prompt,
                                       const std::string& /*mode_override*/,
                                       const ToolProgressFn& /*on_progress*/,
                                       const SessionOptions& options) {
  ActionResult res;
  res.tool_id = Id();
  res.session_id = session_id;
  res.mode = "managed_cli";
  std::string cmd_bin = CodexEngine::FindCodexCommand();
  if (cmd_bin.empty()) {
    res.error_code = "TOOL_NOT_READY";
    res.error_message = "未找到 codex CLI";
    return res;
  }
  std::string path = HomeDir() + "/.agent-pocket/managed/" + session_id + ".jsonl";
  std::string backend_tid, stored_cwd = cwd;
  {
    std::ifstream in(path);
    std::string first_line;
    std::getline(in, first_line);
    backend_tid = ExtractJsonStringField(first_line, "backend_tid");
    std::string c = ExtractJsonStringField(first_line, "cwd");
    if (!c.empty()) stored_cwd = c;
  }
  if (backend_tid.empty()) return CreateSession(stored_cwd, prompt, "", "", nullptr, options);
  std::string model_flag = CodexEngine::BuildModelFlag(options.model);
  auto run_resume = [&](const std::string& mflag) {
    return RunCommand(cmd_bin + " exec resume --skip-git-repo-check --json" + mflag + " " +
                          ShellQuote(backend_tid) + " " + ShellQuote(prompt),
                      stored_cwd, 90000);
  };
  auto r = run_resume(model_flag);
  if (r.exit_code != 0 && model_flag.empty() &&
      CodexEngine::IsModelUnsupportedError(r.stdout_text, r.stderr_text)) {
    auto accessible = CodexEngine::DetectAccessibleModels();
    if (!accessible.empty()) {
      r = run_resume(" -m " + ShellQuote(accessible.front()));
    }
  }
  std::string reply;
  std::istringstream iss(r.stdout_text);
  std::string line;
  while (std::getline(iss, line)) {
    if (line.find("\"type\":\"agent_message\"") != std::string::npos ||
        line.find("\"type\":\"item.completed\"") != std::string::npos) {
      std::string t = ExtractJsonStringField(line, "text");
      if (!t.empty()) reply = t;
    }
  }
  if (reply.empty()) reply = ExtractJsonStringField(r.stdout_text, "text");
  if (r.exit_code == 0) {
    std::ofstream out(path, std::ios::app);
    out << "{\"role\":\"user\",\"text\":\"" << JsonEscape(prompt) << "\"}\n";
    out << "{\"role\":\"assistant\",\"text\":\"" << JsonEscape(reply) << "\"}\n";
    res.ok = true;
    res.reply_text = reply.empty() ? "托管线程已续跑完成" : reply;
    return res;
  }
  res.error_code = "MANAGED_RESUME_FAILED";
  res.error_message = CodexEngine::FormatCodexError(r.stdout_text, r.stderr_text);
  return res;
}

ActionResult PocketEngine::DeleteSession(const std::string& session_id) {
  ActionResult res;
  res.tool_id = Id();
  res.session_id = session_id;
  std::string trash_dir = HomeDir() + "/.agent-pocket/trash/pocket";
  std::error_code ec;
  fs::create_directories(trash_dir, ec);
  std::string p = HomeDir() + "/.agent-pocket/managed/" + session_id + ".jsonl";
  if (PathExists(p)) fs::rename(p, trash_dir + "/" + session_id + ".jsonl", ec);
  res.ok = true;
  res.mode = "soft_delete";
  res.reply_text = "已移入回收站 (~/.agent-pocket/trash/pocket)";
  return res;
}

}  // namespace agent_pocket
