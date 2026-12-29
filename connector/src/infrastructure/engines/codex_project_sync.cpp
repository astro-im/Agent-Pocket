#include "infrastructure/engines/codex_project_sync.hpp"

#include "infrastructure/engines/codex_model_resolver.hpp"
#include "infrastructure/storage/json_sqlite_helpers.hpp"
#include "infrastructure/storage/jsonl_mirror_store.hpp"
#include "shell_util.hpp"

#include <algorithm>
#include <cctype>
#include <chrono>
#include <filesystem>
#include <functional>
#include <set>
#include <vector>

#ifdef _WIN32
#ifndef WIN32_LEAN_AND_MEAN
#define WIN32_LEAN_AND_MEAN
#endif
#ifndef NOMINMAX
#define NOMINMAX
#endif
#include <windows.h>
#else
#include <errno.h>
#include <fcntl.h>
#include <poll.h>
#include <signal.h>
#include <sys/wait.h>
#include <unistd.h>
#endif

namespace fs = std::filesystem;

namespace agent_pocket {

namespace {

using WritePipeFn = std::function<bool(const std::string&)>;
using ReadIdFn = std::function<bool(int target_id, nlohmann::json* out_resp)>;

std::string UnquoteSingleBinary(const std::string& codex_cmd) {
  std::string s = Trim(codex_cmd);
  if (s.empty() || s.rfind("npx ", 0) == 0) return "";
  std::string out;
  if (s.size() >= 2 && s.front() == '\'' && s.back() == '\'') {
    for (size_t i = 1; i + 1 < s.size(); ++i) {
      if (s.compare(i, 4, "'\\''") == 0) {
        out.push_back('\'');
        i += 3;
      } else {
        out.push_back(s[i]);
      }
    }
  } else if (s.size() >= 2 && s.front() == '"' && s.back() == '"') {
    for (size_t i = 1; i + 1 < s.size(); ++i) {
      if (s[i] == '\\' && i + 2 < s.size() && (s[i + 1] == '"' || s[i + 1] == '\\')) {
        out.push_back(s[++i]);
      } else {
        out.push_back(s[i]);
      }
    }
  } else {
    out = s;
  }
  return IsExecutable(out) ? out : "";
}

std::string FindExistingCodexSqliteProjectId(const std::string& codex_dir,
                                             const std::string& norm_cwd,
                                             const std::string& preferred_project_id) {
  SqliteReadOnlyDb db;
  if (!db.Open(codex_dir + "/state_5.sqlite")) return "";

  if (!preferred_project_id.empty()) {
    std::string found;
    db.ForEachRow("SELECT id FROM projects WHERE id = ? LIMIT 1", {preferred_project_id},
                  [&](sqlite3_stmt* stmt) { found = Trim(SqliteReadOnlyDb::ColText(stmt, 0)); });
    if (!found.empty()) return found;
  }

  const std::string target_key = NormalizeCodexPathKey(norm_cwd);
  std::string matched;
  db.ForEachRow(
      "SELECT p.id, pr.path FROM projects p "
      "JOIN project_roots pr ON pr.project_id = p.id "
      "ORDER BY p.position ASC, pr.position ASC",
      {}, [&](sqlite3_stmt* stmt) {
        if (!matched.empty()) return;
        std::string pid = Trim(SqliteReadOnlyDb::ColText(stmt, 0));
        std::string key = NormalizeCodexPathKey(SqliteReadOnlyDb::ColText(stmt, 1));
        if (!pid.empty() && !key.empty() && key == target_key) matched = pid;
      });
  return matched;
}

bool PopJsonLineMatchingId(std::string* buf, int target_id, nlohmann::json* out_resp) {
  while (true) {
    size_t nl = buf->find('\n');
    if (nl == std::string::npos) return false;
    std::string line = buf->substr(0, nl);
    buf->erase(0, nl + 1);
    if (!line.empty() && line.back() == '\r') line.pop_back();
    nlohmann::json d;
    if (ParseJsonText(line, &d) && d.is_object() &&
        JsonInt64(d, "id", -1) == static_cast<int64_t>(target_id)) {
      if (out_resp) *out_resp = std::move(d);
      return true;
    }
  }
}

bool ExecuteCodexProjectRpc(const std::string& norm_cwd,
                            const std::string& idem_key,
                            const std::string& proj_name,
                            const std::string& existing_pid,
                            const std::string& thread_id,
                            const WritePipeFn& write_fn,
                            const ReadIdFn& read_id_fn) {
  nlohmann::json resp;
  nlohmann::json init_msg = {
      {"jsonrpc", "2.0"}, {"id", 1}, {"method", "initialize"},
      {"params",
       {{"clientInfo", {{"name", "agent-pocket"}, {"title", "Agent-Pocket"}, {"version", "0.3.18"}}},
        {"capabilities", {{"experimentalApi", true}}}}},
  };
  if (!write_fn(init_msg.dump() + "\n") || !read_id_fn(1, &resp) || !resp.contains("result")) {
    return false;
  }
  if (!write_fn("{\"jsonrpc\":\"2.0\",\"method\":\"initialized\",\"params\":{}}\n")) {
    return false;
  }

  std::string target_pid = existing_pid;
  if (target_pid.empty()) {
    nlohmann::json create_msg = {
        {"jsonrpc", "2.0"}, {"id", 2}, {"method", "project/create"},
        {"params",
         {{"name", proj_name},
          {"roots", nlohmann::json::array({nlohmann::json{{"path", norm_cwd}}})},
          {"idempotencyKey", idem_key}}},
    };
    if (!write_fn(create_msg.dump() + "\n") || !read_id_fn(2, &resp)) return false;
    if (resp.contains("result") && resp["result"].is_object() &&
        resp["result"].contains("project") && resp["result"]["project"].is_object()) {
      target_pid = Trim(JsonString(resp["result"]["project"], "id"));
    }
  }
  if (target_pid.empty()) return false;
  if (thread_id.empty()) return true;

  nlohmann::json assign_msg = {
      {"jsonrpc", "2.0"}, {"id", 3}, {"method", "thread/metadata/update"},
      {"params", {{"threadId", thread_id}, {"projectId", target_pid}}},
  };
  return write_fn(assign_msg.dump() + "\n") && read_id_fn(3, &resp) && resp.contains("result");
}

#ifdef _WIN32

bool WriteWin32All(HANDLE h, const std::string& data) {
  size_t written = 0;
  while (written < data.size()) {
    DWORD chunk = static_cast<DWORD>(std::min<size_t>(data.size() - written, 65536));
    DWORD n = 0;
    if (!::WriteFile(h, data.data() + written, chunk, &n, nullptr) || n == 0) return false;
    written += static_cast<size_t>(n);
  }
  return true;
}

bool ReadWin32LineUntilId(HANDLE out_read,
                          HANDLE proc,
                          int target_id,
                          std::string* buf,
                          std::chrono::steady_clock::time_point deadline,
                          nlohmann::json* out_resp) {
  char chunk[2048];
  while (true) {
    if (PopJsonLineMatchingId(buf, target_id, out_resp)) return true;
    DWORD avail = 0;
    if (!::PeekNamedPipe(out_read, nullptr, 0, nullptr, &avail, nullptr)) return false;
    if (avail > 0) {
      DWORD to_read = std::min<DWORD>(avail, sizeof(chunk));
      DWORD n = 0;
      if (!::ReadFile(out_read, chunk, to_read, &n, nullptr) || n == 0) return false;
      buf->append(chunk, n);
      continue;
    }
    if (std::chrono::steady_clock::now() >= deadline) return false;
    if (::WaitForSingleObject(proc, 15) == WAIT_OBJECT_0) {
      if (!::PeekNamedPipe(out_read, nullptr, 0, nullptr, &avail, nullptr) || avail == 0) {
        return PopJsonLineMatchingId(buf, target_id, out_resp);
      }
    }
  }
}

bool IsExeBinary(const std::string& path) {
  if (path.size() < 4) return false;
  std::string ext = path.substr(path.size() - 4);
  std::transform(ext.begin(), ext.end(), ext.begin(),
                 [](unsigned char c) { return static_cast<char>(std::tolower(c)); });
  return ext == ".exe";
}

bool RunPlatformAppServerSession(const std::string& codex_bin,
                                 bool use_proxy,
                                 const std::string& norm_cwd,
                                 const std::string& idem_key,
                                 const std::string& proj_name,
                                 const std::string& existing_pid,
                                 const std::string& thread_id) {
  SECURITY_ATTRIBUTES sa{sizeof(sa), nullptr, TRUE};
  HANDLE in_read = nullptr, in_write = nullptr;
  HANDLE out_read = nullptr, out_write = nullptr;
  if (!::CreatePipe(&in_read, &in_write, &sa, 0)) return false;
  if (!::CreatePipe(&out_read, &out_write, &sa, 0)) {
    ::CloseHandle(in_read);
    ::CloseHandle(in_write);
    return false;
  }
  ::SetHandleInformation(in_write, HANDLE_FLAG_INHERIT, 0);
  ::SetHandleInformation(out_read, HANDLE_FLAG_INHERIT, 0);
  HANDLE nul_err = ::CreateFileA("NUL", GENERIC_WRITE, FILE_SHARE_READ | FILE_SHARE_WRITE, &sa,
                                 OPEN_EXISTING, FILE_ATTRIBUTE_NORMAL, nullptr);

  auto utf8_to_wide = [](const std::string& s) -> std::wstring {
    if (s.empty()) return std::wstring();
    int n = ::MultiByteToWideChar(CP_UTF8, 0, s.data(), static_cast<int>(s.size()), nullptr, 0);
    if (n <= 0) return std::wstring();
    std::wstring w(static_cast<size_t>(n), L'\0');
    ::MultiByteToWideChar(CP_UTF8, 0, s.data(), static_cast<int>(s.size()), &w[0], n);
    return w;
  };
  const std::string args = use_proxy ? " app-server proxy" : " app-server";
  const bool is_exe = IsExeBinary(codex_bin);
  std::string cmdline =
      is_exe ? ("\"" + codex_bin + "\"" + args)
             : ("cmd.exe /d /s /c \"\"" + codex_bin + "\"" + args + "\"");
  std::wstring cmdline_w = utf8_to_wide(cmdline);
  std::vector<wchar_t> cmd_buf(cmdline_w.begin(), cmdline_w.end());
  cmd_buf.push_back(L'\0');
  std::wstring app_w = is_exe ? utf8_to_wide(codex_bin) : std::wstring();

  STARTUPINFOW si{};
  si.cb = sizeof(si);
  si.dwFlags = STARTF_USESTDHANDLES | STARTF_USESHOWWINDOW;
  si.wShowWindow = SW_HIDE;
  si.hStdInput = in_read;
  si.hStdOutput = out_write;
  si.hStdError = (nul_err != INVALID_HANDLE_VALUE) ? nul_err : out_write;

  PROCESS_INFORMATION pi{};
  BOOL started = ::CreateProcessW(is_exe ? app_w.c_str() : nullptr, cmd_buf.data(), nullptr,
                                  nullptr, TRUE, CREATE_NO_WINDOW, nullptr, nullptr, &si, &pi);
  ::CloseHandle(in_read);
  ::CloseHandle(out_write);
  if (nul_err != INVALID_HANDLE_VALUE) ::CloseHandle(nul_err);
  if (!started) {
    ::CloseHandle(in_write);
    ::CloseHandle(out_read);
    return false;
  }

  auto deadline = std::chrono::steady_clock::now() + std::chrono::milliseconds(3500);
  std::string buf;
  bool ok = ExecuteCodexProjectRpc(
      norm_cwd, idem_key, proj_name, existing_pid, thread_id,
      [&](const std::string& msg) { return WriteWin32All(in_write, msg); },
      [&](int id, nlohmann::json* out) {
        return ReadWin32LineUntilId(out_read, pi.hProcess, id, &buf, deadline, out);
      });

  ::CloseHandle(in_write);
  ::CloseHandle(out_read);
  if (::WaitForSingleObject(pi.hProcess, 400) != WAIT_OBJECT_0) {
    ::TerminateProcess(pi.hProcess, 1);
    ::WaitForSingleObject(pi.hProcess, 500);
  }
  ::CloseHandle(pi.hThread);
  ::CloseHandle(pi.hProcess);
  return ok;
}

#else

bool WriteAllFd(int fd, const std::string& data) {
  size_t written = 0;
  while (written < data.size()) {
    ssize_t n = ::write(fd, data.data() + written, data.size() - written);
    if (n <= 0) {
      if (n < 0 && errno == EINTR) continue;
      return false;
    }
    written += static_cast<size_t>(n);
  }
  return true;
}

bool ReadLineUntilId(int fd,
                     int target_id,
                     std::string* buf,
                     std::chrono::steady_clock::time_point deadline,
                     nlohmann::json* out_resp) {
  char chunk[2048];
  while (true) {
    if (PopJsonLineMatchingId(buf, target_id, out_resp)) return true;
    auto now = std::chrono::steady_clock::now();
    if (now >= deadline) return false;
    int wait_ms = static_cast<int>(
        std::chrono::duration_cast<std::chrono::milliseconds>(deadline - now).count());
    pollfd pfd{fd, POLLIN, 0};
    int rc = ::poll(&pfd, 1, wait_ms > 0 ? wait_ms : 1);
    if (rc <= 0) {
      if (rc < 0 && errno == EINTR) continue;
      return false;
    }
    ssize_t got = ::read(fd, chunk, sizeof(chunk));
    if (got <= 0) return false;
    buf->append(chunk, static_cast<size_t>(got));
  }
}

bool RunPlatformAppServerSession(const std::string& codex_bin,
                                 bool use_proxy,
                                 const std::string& norm_cwd,
                                 const std::string& idem_key,
                                 const std::string& proj_name,
                                 const std::string& existing_pid,
                                 const std::string& thread_id) {
  int in_pipe[2] = {-1, -1};
  int out_pipe[2] = {-1, -1};
  if (::pipe(in_pipe) != 0 || ::pipe(out_pipe) != 0) {
    if (in_pipe[0] >= 0) { ::close(in_pipe[0]); ::close(in_pipe[1]); }
    return false;
  }
  pid_t pid = ::fork();
  if (pid < 0) {
    ::close(in_pipe[0]); ::close(in_pipe[1]);
    ::close(out_pipe[0]); ::close(out_pipe[1]);
    return false;
  }
  if (pid == 0) {
    ::dup2(in_pipe[0], STDIN_FILENO);
    ::dup2(out_pipe[1], STDOUT_FILENO);
    int devnull = ::open("/dev/null", O_WRONLY);
    if (devnull >= 0) { ::dup2(devnull, STDERR_FILENO); ::close(devnull); }
    ::close(in_pipe[0]); ::close(in_pipe[1]);
    ::close(out_pipe[0]); ::close(out_pipe[1]);
    if (use_proxy) {
      ::execl(codex_bin.c_str(), codex_bin.c_str(), "app-server", "proxy", static_cast<char*>(nullptr));
    } else {
      ::execl(codex_bin.c_str(), codex_bin.c_str(), "app-server", static_cast<char*>(nullptr));
    }
    _exit(127);
  }
  ::close(in_pipe[0]);
  ::close(out_pipe[1]);

  auto deadline = std::chrono::steady_clock::now() + std::chrono::milliseconds(3500);
  std::string buf;
  bool ok = ExecuteCodexProjectRpc(
      norm_cwd, idem_key, proj_name, existing_pid, thread_id,
      [&](const std::string& msg) { return WriteAllFd(in_pipe[1], msg); },
      [&](int id, nlohmann::json* out) {
        return ReadLineUntilId(out_pipe[0], id, &buf, deadline, out);
      });

  ::close(in_pipe[1]);
  ::close(out_pipe[0]);
  ::kill(pid, SIGTERM);
  int st = 0;
  ::waitpid(pid, &st, 0);
  return ok;
}

#endif

}  // namespace

std::string NormalizeCodexPathKey(const std::string& path) {
  std::string key = JsonlMirrorStore::NormalizeWorkspacePath(path);
#ifdef _WIN32
  std::replace(key.begin(), key.end(), '/', '\\');
  std::transform(key.begin(), key.end(), key.begin(),
                 [](unsigned char c) { return static_cast<char>(std::tolower(c)); });
#endif
  return key;
}

std::vector<ProjectSummary> LoadCodexSqliteProjects(const std::string& tool_id,
                                                    const std::string& codex_dir) {
  std::vector<ProjectSummary> out;
  std::set<std::string> seen_keys;
  SqliteReadOnlyDb db;
  if (!db.Open(codex_dir + "/state_5.sqlite")) return out;

  std::error_code ec;
  db.ForEachRow(
      "SELECT p.id, p.name, pr.path "
      "FROM projects p "
      "JOIN project_roots pr ON pr.project_id = p.id "
      "WHERE pr.position = 0 "
      "ORDER BY p.position ASC, p.updated_at_ms DESC "
      "LIMIT 100",
      {}, [&](sqlite3_stmt* stmt) {
        std::string pid = Trim(SqliteReadOnlyDb::ColText(stmt, 0));
        std::string wname = Trim(SqliteReadOnlyDb::ColText(stmt, 1));
        std::string wp = JsonlMirrorStore::NormalizeWorkspacePath(SqliteReadOnlyDb::ColText(stmt, 2));
        if (pid.empty() || wp.empty() || !fs::is_directory(fs::path(wp), ec)) return;
        if (!seen_keys.insert(NormalizeCodexPathKey(wp)).second) return;
        if (wname.empty()) wname = BasenameOfPath(wp);
        if (wname.empty()) wname = pid.substr(0, 8);
        ProjectSummary ps;
        ps.tool_id = tool_id;
        ps.id = std::move(pid);
        ps.name = SanitizeInlineText(wname);
        ps.path = SanitizeInlineText(wp);
        out.push_back(std::move(ps));
      });
  return out;
}

bool SyncCodexProjectForThread(const std::string& codex_cmd,
                               const std::string& codex_dir,
                               const std::string& cwd,
                               const std::string& thread_id,
                               const std::string& preferred_project_id) {
  std::string norm_cwd = JsonlMirrorStore::NormalizeWorkspacePath(cwd);
  if (norm_cwd.empty() || norm_cwd == "/" || norm_cwd == "\\") return false;
  std::string codex_bin = UnquoteSingleBinary(codex_cmd);
  if (codex_bin.empty()) return false;

  std::string existing_pid =
      FindExistingCodexSqliteProjectId(codex_dir, norm_cwd, Trim(preferred_project_id));
  std::string proj_name = BasenameOfPath(norm_cwd);
  if (proj_name.empty()) proj_name = norm_cwd;
  std::string idem_key = "agent-pocket:" + NormalizeCodexPathKey(norm_cwd);

  if (CodexModelResolver::IsLocalDaemonRunning(codex_dir) &&
      RunPlatformAppServerSession(codex_bin, true, norm_cwd, idem_key, proj_name, existing_pid,
                                  thread_id)) {
    return true;
  }
  return RunPlatformAppServerSession(codex_bin, false, norm_cwd, idem_key, proj_name, existing_pid,
                                     thread_id);
}

}  // namespace agent_pocket
