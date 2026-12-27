#include "infrastructure/engines/antigravity_project_rpc.hpp"

#include "infrastructure/storage/json_sqlite_helpers.hpp"
#include "shell_util.hpp"

#include <filesystem>

namespace fs = std::filesystem;

namespace agent_pocket::agy_projects {

namespace {

bool CallLsRpc(const std::string& ls_addr,
               const std::string& csrf,
               const std::string& method,
               const nlohmann::json& req,
               nlohmann::json* out_resp,
               std::string* out_err = nullptr,
               int max_time_sec = 6) {
  if (ls_addr.empty() || csrf.empty()) {
    if (out_err) *out_err = "missing Antigravity endpoint or csrf token";
    return false;
  }
  const std::string body = req.dump();
  const std::string cmd =
      "curl -sS --max-time " + std::to_string(max_time_sec) + " -X POST " +
      ShellQuote("http://" + ls_addr + "/exa.language_server_pb.LanguageServerService/" + method) +
      " -H " + ShellQuote("Content-Type: application/json") +
      " -H " + ShellQuote("Connect-Protocol-Version: 1") +
      " -H " + ShellQuote("x-codeium-csrf-token: " + csrf) +
      " -H " + ShellQuote("x-antigravity-csrf-token: " + csrf) +
      " -d " + ShellQuote(body);
  ExecResult r = RunCommand(cmd, "", (max_time_sec + 2) * 1000);
  if (r.exit_code != 0) {
    if (out_err) *out_err = Trim(r.stderr_text.empty() ? r.stdout_text : r.stderr_text);
    return false;
  }
  nlohmann::json parsed;
  std::string trimmed = Trim(r.stdout_text);
  if (trimmed.empty()) {
    parsed = nlohmann::json::object();
  } else if (!ParseJsonText(trimmed, &parsed) || !parsed.is_object()) {
    if (out_err) *out_err = "invalid JSON from " + method + ": " + trimmed;
    return false;
  }
  if (parsed.contains("code") && parsed["code"].is_string()) {
    std::string msg = JsonString(parsed, "message");
    if (out_err) *out_err = msg.empty() ? JsonString(parsed, "code") : msg;
    return false;
  }
  if (out_resp) *out_resp = std::move(parsed);
  return true;
}

bool HasVisibleProjectFlag(const nlohmann::json& doc) {
  if (!doc.is_object()) return false;
  if (doc.contains("sidecar") && doc["sidecar"].is_object()) return false;
  if (JsonBool(doc, "isWorkspaceOnly", false)) return false;
  return true;
}

void FillArchivedError(EnsureProjectResult* out_res, const std::string& name) {
  out_res->ok = false;
  out_res->error_code = "PROJECT_ARCHIVED";
  out_res->error_message = name.empty()
                               ? "该项目在 Antigravity 桌面端已归档，无法直接新建会话"
                               : ("项目「" + name + "」在 Antigravity 桌面端已归档，无法直接新建会话");
  out_res->fix_hint = "请先在电脑端 Antigravity 取消归档该项目后再试";
}

bool TryResolveRequestedProjectId(const std::string& ls_addr,
                                  const std::string& csrf,
                                  const std::string& requested_pid,
                                  const std::string& raw_cwd,
                                  EnsureProjectResult* out_res) {
  nlohmann::json resp;
  if (!CallLsRpc(ls_addr, csrf, "ReadProject", {{"id", requested_pid}}, &resp, nullptr, 5) ||
      !resp.contains("project") || !resp["project"].is_object() ||
      JsonBool(resp, "notFoundOnDisk", false)) {
    return false;
  }
  const auto& proj = resp["project"];
  std::string path = FileUriToPath(ExtractFirstResourceFolderUri(proj));
  if (path.empty()) path = NormalizeDirectoryPath(raw_cwd);
  std::string name = Trim(JsonString(proj, "name"));
  if (name.empty()) name = BasenameOfPath(path);
  if (JsonBool(proj, "archived", false)) {
    FillArchivedError(out_res, name);
    return true;
  }
  std::string pid = Trim(JsonString(proj, "id"));
  if (pid.empty()) pid = requested_pid;
  out_res->ok = true;
  out_res->created = false;
  out_res->project_id = pid;
  out_res->project_name = SanitizeInlineText(name);
  out_res->project_path = SanitizeInlineText(path);
  return true;
}

}  // namespace

std::vector<nlohmann::json> FetchLiveProjectDocs(const std::string& ls_addr,
                                                 const std::string& csrf,
                                                 bool* out_rpc_ok) {
  if (out_rpc_ok) *out_rpc_ok = false;
  nlohmann::json list_resp;
  if (!CallLsRpc(ls_addr, csrf, "ListProjects", nlohmann::json::object(), &list_resp, nullptr, 5)) {
    return {};
  }
  if (out_rpc_ok) *out_rpc_ok = true;
  nlohmann::json ids = nlohmann::json::array();
  if (list_resp.contains("projectIds") && list_resp["projectIds"].is_array()) {
    for (const auto& item : list_resp["projectIds"]) {
      if (!item.is_string()) continue;
      std::string id = Trim(item.get<std::string>());
      if (!id.empty() && id != "outside-of-project") ids.push_back(id);
    }
  }
  if (ids.empty()) return {};
  nlohmann::json read_resp;
  if (!CallLsRpc(ls_addr, csrf, "ReadProjects", {{"ids", ids}}, &read_resp, nullptr, 6)) {
    return {};
  }
  std::vector<nlohmann::json> out;
  if (read_resp.contains("projects") && read_resp["projects"].is_array()) {
    for (const auto& p : read_resp["projects"]) {
      if (p.is_object()) out.push_back(p);
    }
  }
  return out;
}

std::vector<ProjectSummary> ListLiveProjects(const std::string& ls_addr,
                                             const std::string& csrf,
                                             const std::string& tool_id,
                                             bool* out_rpc_ok) {
  auto docs = FetchLiveProjectDocs(ls_addr, csrf, out_rpc_ok);
  std::vector<ProjectSummary> out;
  for (const auto& doc : docs) {
    if (!HasVisibleProjectFlag(doc) || JsonBool(doc, "archived", false)) continue;
    std::string path = FileUriToPath(ExtractFirstResourceFolderUri(doc));
    if (path.empty()) continue;
    std::string id = Trim(JsonString(doc, "id"));
    if (id.empty()) continue;
    std::string name = Trim(JsonString(doc, "name"));
    if (name.empty()) name = BasenameOfPath(path);
    if (name.empty()) name = id.substr(0, 8);
    ProjectSummary ps;
    ps.tool_id = tool_id;
    ps.id = std::move(id);
    ps.name = SanitizeInlineText(name);
    ps.path = SanitizeInlineText(path);
    out.push_back(std::move(ps));
  }
  return out;
}

EnsureProjectResult ResolveExistingLiveProject(const std::string& ls_addr,
                                               const std::string& csrf,
                                               const std::string& requested_project_id,
                                               const std::string& raw_cwd) {
  EnsureProjectResult res;
  std::string req_pid = Trim(requested_project_id);
  if (!req_pid.empty() && req_pid != "outside-of-project") {
    if (TryResolveRequestedProjectId(ls_addr, csrf, req_pid, raw_cwd, &res)) {
      return res;
    }
    if (Trim(raw_cwd).empty()) {
      res.error_code = "PROJECT_NOT_FOUND";
      res.error_message = "未在 Antigravity 中找到该项目（" + req_pid + "）";
      res.fix_hint = "请刷新项目列表或选择有效的本地项目目录后重试";
      return res;
    }
  }

  std::string target = NormalizeDirectoryPath(raw_cwd);
  if (target.empty() || target == "/" || target == "\\" || !fs::path(target).is_absolute()) {
    res.error_code = "INVALID_WORKDIR";
    res.error_message = "项目目录路径无效，请在 Antigravity 中选择已注册的项目目录";
    res.fix_hint = "请选择或输入有效的本地绝对目录路径";
    return res;
  }

  bool rpc_ok = false;
  auto docs = FetchLiveProjectDocs(ls_addr, csrf, &rpc_ok);
  if (!rpc_ok) {
    res.error_code = "TOOL_NOT_READY";
    res.error_message = "Antigravity 项目服务未响应，无法校验项目";
    res.fix_hint = "请确认电脑端 Antigravity 桌面端正常运行后重试";
    return res;
  }

  for (const auto& doc : docs) {
    if (!HasVisibleProjectFlag(doc)) continue;
    std::string p = FileUriToPath(ExtractFirstResourceFolderUri(doc));
    if (!SameDirectoryPath(p, target)) continue;
    std::string nm = Trim(JsonString(doc, "name"));
    if (JsonBool(doc, "archived", false)) {
      FillArchivedError(&res, nm);
      return res;
    }
    std::string pid = Trim(JsonString(doc, "id"));
    res.ok = true;
    res.created = false;
    res.project_id = pid;
    res.project_name = SanitizeInlineText(nm.empty() ? BasenameOfPath(target) : nm);
    res.project_path = target;
    return res;
  }

  res.error_code = "PROJECT_CREATE_FORBIDDEN";
  res.error_message =
      "Antigravity 安全策略限制外部进程新建项目（仅电脑端 Antigravity 窗口可创建完整项目）: " +
      target;
  res.fix_hint =
      "请先在电脑端 Antigravity 左侧 Projects 点击 + 添加该目录（添加后手机端下拉刷新即可在「复用工区」中选择），或改用其他支持远程建项目的 AI 工具";
  return res;
}

}  // namespace agent_pocket::agy_projects
