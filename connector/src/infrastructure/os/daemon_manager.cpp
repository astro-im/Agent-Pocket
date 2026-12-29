#include "infrastructure/os/daemon_manager.hpp"

#include "infrastructure/os/autostart_service.hpp"
#include "infrastructure/os/engine_helpers.hpp"
#include "infrastructure/qr/pairing_qr.hpp"
#include "shell_util.hpp"

#include <chrono>
#include <csignal>
#include <cstddef>
#include <cstdint>
#include <deque>
#include <filesystem>
#include <fstream>
#include <iostream>
#include <sstream>
#include <thread>

#ifdef _WIN32
#include <process.h>
#include <windows.h>
#else
#include <fcntl.h>
#include <sys/file.h>
#include <sys/stat.h>
#include <sys/types.h>
#include <unistd.h>
#ifdef __APPLE__
#include <mach-o/dyld.h>
#endif
#endif

namespace fs = std::filesystem;

namespace agent_pocket {

namespace {

int CurrentPid() {
#ifdef _WIN32
  return static_cast<int>(::_getpid());
#else
  return static_cast<int>(::getpid());
#endif
}

bool IsAgentPocketProcessAlive(int pid) {
  if (pid <= 0) return false;
#ifdef _WIN32
  HANDLE h = ::OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, FALSE, static_cast<DWORD>(pid));
  if (!h) return false;
  DWORD exit_code = 0;
  bool alive = (::GetExitCodeProcess(h, &exit_code) != 0 && exit_code == STILL_ACTIVE);
  if (alive) {
    char buf[MAX_PATH * 2] = {0};
    DWORD sz = static_cast<DWORD>(sizeof(buf) - 1);
    if (::QueryFullProcessImageNameA(h, 0, buf, &sz)) {
      std::string img(buf, sz);
      for (char& c : img) {
        if (c >= 'A' && c <= 'Z') c = static_cast<char>(c - 'A' + 'a');
      }
      if (img.find("agent-pocket") == std::string::npos) alive = false;
    }
  }
  ::CloseHandle(h);
  return alive;
#else
  if (::kill(static_cast<pid_t>(pid), 0) != 0) return false;
  auto r = RunCommand("ps -p " + std::to_string(pid) + " -o command=", "", 1500);
  return r.exit_code == 0 && r.stdout_text.find("agent-pocket") != std::string::npos;
#endif
}

int ReadPidFile(const std::string& pid_path) {
  std::ifstream in(pid_path);
  int pid = 0;
  return (in >> pid && pid > 0) ? pid : 0;
}

std::vector<int> FindAllRunningUpPids() {
  std::vector<int> pids;
#ifndef _WIN32
  auto r = RunCommand("pgrep -f 'agent-pocket up' 2>/dev/null || true", "", 1500);
  std::istringstream iss(r.stdout_text);
  int cand = 0;
  int self = CurrentPid();
  while (iss >> cand) {
    if (cand > 0 && cand != self && IsAgentPocketProcessAlive(cand)) {
      pids.push_back(cand);
    }
  }
#endif
  return pids;
}

int FindFallbackRunningUpPid() {
  auto pids = FindAllRunningUpPids();
  return pids.empty() ? 0 : pids.front();
}

int SpawnDetachedUpProcess(const std::string& self_exe,
                           const std::vector<std::string>& extra_args,
                           const std::string& log_path) {
#ifdef _WIN32
  auto utf8_to_wide = [](const std::string& s) -> std::wstring {
    if (s.empty()) return std::wstring();
    int n = ::MultiByteToWideChar(CP_UTF8, 0, s.data(), static_cast<int>(s.size()), nullptr, 0);
    if (n <= 0) return std::wstring();
    std::wstring w(static_cast<size_t>(n), L'\0');
    ::MultiByteToWideChar(CP_UTF8, 0, s.data(), static_cast<int>(s.size()), &w[0], n);
    return w;
  };
  SECURITY_ATTRIBUTES sa{sizeof(SECURITY_ATTRIBUTES), nullptr, TRUE};
  std::wstring log_w = utf8_to_wide(log_path);
  HANDLE log_h = ::CreateFileW(log_w.c_str(), FILE_APPEND_DATA,
                               FILE_SHARE_READ | FILE_SHARE_WRITE, &sa,
                               OPEN_ALWAYS, FILE_ATTRIBUTE_NORMAL, nullptr);
  if (log_h == INVALID_HANDLE_VALUE) return 0;
  HANDLE nul_h = ::CreateFileW(L"NUL", GENERIC_READ,
                               FILE_SHARE_READ | FILE_SHARE_WRITE, &sa,
                               OPEN_EXISTING, FILE_ATTRIBUTE_NORMAL, nullptr);
  std::string cmd_line = "\"" + self_exe + "\" up";
  for (const auto& a : extra_args) cmd_line += " \"" + a + "\"";
  STARTUPINFOW si{};
  si.cb = sizeof(si);
  si.dwFlags = STARTF_USESTDHANDLES;
  si.hStdInput = (nul_h != INVALID_HANDLE_VALUE) ? nul_h : nullptr;
  si.hStdOutput = log_h;
  si.hStdError = log_h;
  PROCESS_INFORMATION pi{};
  std::wstring cmd_w = utf8_to_wide(cmd_line);
  std::vector<wchar_t> mutable_cmd(cmd_w.begin(), cmd_w.end());
  mutable_cmd.push_back(L'\0');
  BOOL ok = ::CreateProcessW(nullptr, mutable_cmd.data(), nullptr, nullptr, TRUE,
                             CREATE_NO_WINDOW | DETACHED_PROCESS, nullptr, nullptr, &si, &pi);
  if (nul_h != INVALID_HANDLE_VALUE) ::CloseHandle(nul_h);
  ::CloseHandle(log_h);
  if (!ok) return 0;
  int pid = static_cast<int>(pi.dwProcessId);
  ::CloseHandle(pi.hThread);
  ::CloseHandle(pi.hProcess);
  return pid;
#else
  pid_t child = ::fork();
  if (child < 0) return 0;
  if (child > 0) return static_cast<int>(child);

  ::setsid();
  int devnull = ::open("/dev/null", O_RDONLY);
  if (devnull >= 0) {
    ::dup2(devnull, STDIN_FILENO);
    if (devnull > 2) ::close(devnull);
  }
  int log_fd = ::open(log_path.c_str(), O_WRONLY | O_CREAT | O_APPEND, 0600);
  if (log_fd >= 0) {
    ::dup2(log_fd, STDOUT_FILENO);
    ::dup2(log_fd, STDERR_FILENO);
    if (log_fd > 2) ::close(log_fd);
  }
  long max_fd = ::sysconf(_SC_OPEN_MAX);
  if (max_fd < 0 || max_fd > 4096) max_fd = 1024;
  for (int fd = 3; fd < static_cast<int>(max_fd); ++fd) ::close(fd);

  std::vector<std::string> args_storage = {self_exe, "up"};
  for (const auto& a : extra_args) args_storage.push_back(a);
  std::vector<char*> argv_ptrs;
  for (auto& s : args_storage) argv_ptrs.push_back(s.data());
  argv_ptrs.push_back(nullptr);
  ::execv(self_exe.c_str(), argv_ptrs.data());
  ::_exit(127);
#endif
}

std::string ReadLogFromOffset(const std::string& log_path, std::uintmax_t offset) {
  std::ifstream in(log_path, std::ios::binary);
  if (!in.is_open()) return "";
  in.seekg(0, std::ios::end);
  auto end_pos = in.tellg();
  if (end_pos <= 0) return "";
  std::uintmax_t total = static_cast<std::uintmax_t>(end_pos);
  in.seekg(static_cast<std::streamoff>(offset <= total ? offset : 0), std::ios::beg);
  std::ostringstream ss;
  ss << in.rdbuf();
  return ss.str();
}

void PrintCurrentBindingOrPairingSummary(const std::string& state_dir) {
  std::string owner_path = state_dir + "/owner.json";
  if (PathExists(owner_path)) {
    std::ifstream in(owner_path);
    std::ostringstream ss;
    ss << in.rdbuf();
    std::string owner_uid = ExtractJsonStringField(ss.str(), "owner_user_id");
    if (!owner_uid.empty()) {
      std::cout << "    绑定状态  ✓ 已绑定主人账号 " << owner_uid << "\n";
      return;
    }
  }
  PairingCode active_pair;
  if (TryLoadActivePairingCode(state_dir, &active_pair)) {
    std::cout << "    配对码    " << active_pair.Formatted() << "  （10 分钟内有效）\n\n"
              << RenderPairingQrTerminal(active_pair, "    ") << "\n";
  }
}

void TerminateConnectorPid(int pid) {
  if (pid <= 0 || pid == CurrentPid() || !IsAgentPocketProcessAlive(pid)) return;
#ifdef _WIN32
  HANDLE h = ::OpenProcess(PROCESS_TERMINATE | SYNCHRONIZE, FALSE, static_cast<DWORD>(pid));
  if (h) {
    ::TerminateProcess(h, 0);
    ::WaitForSingleObject(h, 3000);
    ::CloseHandle(h);
  }
#else
  ::kill(static_cast<pid_t>(pid), SIGTERM);
  for (int i = 0; i < 35; ++i) {
    if (!IsAgentPocketProcessAlive(pid)) return;
    std::this_thread::sleep_for(std::chrono::milliseconds(100));
  }
  if (IsAgentPocketProcessAlive(pid)) ::kill(static_cast<pid_t>(pid), SIGKILL);
#endif
}

}  // namespace

std::string ResolveSelfExecutablePath(const char* argv0) {
  std::error_code ec;
#ifdef __APPLE__
  uint32_t sz = 0;
  ::_NSGetExecutablePath(nullptr, &sz);
  if (sz > 0) {
    std::string buf(sz, '\0');
    if (::_NSGetExecutablePath(buf.data(), &sz) == 0) {
      fs::path p = fs::weakly_canonical(fs::path(buf.c_str()), ec);
      if (!ec && !p.empty()) return p.string();
    }
  }
#elif defined(_WIN32)
  char buf[MAX_PATH * 2] = {0};
  DWORD len = ::GetModuleFileNameA(nullptr, buf, static_cast<DWORD>(sizeof(buf) - 1));
  if (len > 0) return std::string(buf, len);
#else
  fs::path proc_exe = fs::read_symlink("/proc/self/exe", ec);
  if (!ec && !proc_exe.empty()) return proc_exe.string();
#endif
  if (argv0 && *argv0) {
    std::string raw(argv0);
    if (raw.find('/') != std::string::npos || raw.find('\\') != std::string::npos) {
      fs::path p = fs::weakly_canonical(fs::path(raw), ec);
      return (!ec && !p.empty()) ? p.string() : raw;
    }
  }
  return HomeDir() + "/.local/bin/agent-pocket";
}

ConnectorInstanceLock::~ConnectorInstanceLock() {
  Release();
}

bool ConnectorInstanceLock::IsHeld() const {
#ifdef _WIN32
  return handle_ != nullptr;
#else
  return fd_ >= 0;
#endif
}

void ConnectorInstanceLock::Release() {
#ifdef _WIN32
  if (handle_ != nullptr) {
    ::CloseHandle(static_cast<HANDLE>(handle_));
    handle_ = nullptr;
  }
#else
  if (fd_ >= 0) {
    ::flock(fd_, LOCK_UN);
    ::close(fd_);
    fd_ = -1;
  }
#endif
}

bool ConnectorInstanceLock::Acquire(const std::string& state_dir, int* holder_pid) {
  if (holder_pid) *holder_pid = 0;
  if (IsHeld()) return true;

  std::error_code ec;
  fs::create_directories(state_dir, ec);
  std::string lock_path = state_dir + "/connector.lock";

  // Retry briefly to ride out graceful shutdown during `restart` or `connector.update`.
  for (int attempt = 0; attempt < 10; ++attempt) {
#ifdef _WIN32
    HANDLE h = ::CreateFileA(lock_path.c_str(), GENERIC_READ | GENERIC_WRITE,
                             FILE_SHARE_READ, nullptr, OPEN_ALWAYS,
                             FILE_ATTRIBUTE_NORMAL, nullptr);
    if (h != INVALID_HANDLE_VALUE) {
      DWORD written = 0;
      std::string pid_str = std::to_string(CurrentPid()) + "\n";
      ::SetFilePointer(h, 0, nullptr, FILE_BEGIN);
      ::WriteFile(h, pid_str.data(), static_cast<DWORD>(pid_str.size()), &written, nullptr);
      ::SetEndOfFile(h);
      handle_ = h;
      return true;
    }
#else
    int fd = ::open(lock_path.c_str(), O_CREAT | O_RDWR, 0600);
    if (fd >= 0) {
      if (::flock(fd, LOCK_EX | LOCK_NB) == 0) {
        int flags = ::fcntl(fd, F_GETFD);
        if (flags >= 0) ::fcntl(fd, F_SETFD, flags | FD_CLOEXEC);
        if (::ftruncate(fd, 0) == 0) {
          std::string pid_str = std::to_string(CurrentPid()) + "\n";
          (void)::write(fd, pid_str.data(), pid_str.size());
        }
        fd_ = fd;
        return true;
      }
      ::close(fd);
    }
#endif
    if (attempt < 9) {
      std::this_thread::sleep_for(std::chrono::milliseconds(150));
    }
  }

  if (holder_pid) {
    int p = ReadPidFile(lock_path);
    if (p <= 0 || !IsAgentPocketProcessAlive(p)) {
      p = ReadPidFile(state_dir + "/connector.pid");
    }
    if (p <= 0 || !IsAgentPocketProcessAlive(p)) {
      p = FindFallbackRunningUpPid();
    }
    *holder_pid = p;
  }
  return false;
}

int CleanupStrayConnectorProcesses() {
  auto pids = FindAllRunningUpPids();
  int killed = 0;
  for (int pid : pids) {
    TerminateConnectorPid(pid);
    ++killed;
  }
  return killed;
}

void WriteDaemonPidFile(const std::string& state_dir) {
  std::error_code ec;
  fs::create_directories(state_dir, ec);
  std::string pid_path = state_dir + "/connector.pid";
  std::ofstream out(pid_path, std::ios::trunc);
  if (out.is_open()) out << CurrentPid() << "\n";
  RestrictPermissions(pid_path, false);
}

void RemoveDaemonPidFileIfSelf(const std::string& state_dir) {
  std::string pid_path = state_dir + "/connector.pid";
  if (ReadPidFile(pid_path) == CurrentPid()) {
    std::error_code ec;
    fs::remove(pid_path, ec);
  }
}

DaemonStatus QueryDaemonStatus(const std::string& state_dir) {
  DaemonStatus st;
  st.pid_path = state_dir + "/connector.pid";
  st.log_path = state_dir + "/connector.log";
  std::string autostart_path = AutoStartConfigPath();
  st.autostart_configured = !autostart_path.empty() && PathExists(autostart_path);

  int pid = ReadPidFile(st.pid_path);
  if (pid > 0 && IsAgentPocketProcessAlive(pid)) {
    st.running = true;
    st.pid = pid;
  } else {
    int fallback = FindFallbackRunningUpPid();
    if (fallback > 0) {
      st.running = true;
      st.pid = fallback;
    }
  }
  if (!st.running) return st;

#ifdef __APPLE__
  if (st.autostart_configured &&
      RunCommand("launchctl print \"gui/$(id -u)/com.agentpocket.connector\" >/dev/null 2>&1",
                 "", 1500).exit_code == 0) {
    st.manager = "launchd";
    return st;
  }
#elif !defined(_WIN32)
  if (st.autostart_configured &&
      Trim(RunCommand("systemctl --user is-active agent-pocket.service 2>/dev/null || true",
                      "", 1500).stdout_text) == "active") {
    st.manager = "systemd";
    return st;
  }
#endif
  st.manager = "background";
  return st;
}

int StartConnectorDaemon(const DaemonStartOptions& opts) {
  DaemonStatus cur = QueryDaemonStatus(opts.state_dir);
  if (cur.running && !opts.restart_if_running) {
    std::cout << "\n  ✓ Agent-Pocket 已在后台运行中 (PID " << cur.pid
              << " · " << cur.manager << ")\n";
    PrintCurrentBindingOrPairingSummary(opts.state_dir);
    std::cout << "    日志文件  " << cur.log_path << "\n"
              << "    提示      如需重启请运行 `agent-pocket restart`，停止请运行 `agent-pocket stop`\n\n";
    return 0;
  }
  if (cur.running && opts.restart_if_running) {
    StopConnectorDaemon(opts.state_dir, /*quiet=*/true, /*disable_autostart=*/false);
  }

  std::error_code ec;
  fs::create_directories(opts.state_dir + "/sdk_data", ec);
  RestrictPermissions(opts.state_dir, true);
  std::string log_path = opts.state_dir + "/connector.log";
  RotateLogFileIfNeeded(log_path);
  std::uintmax_t log_offset = fs::exists(log_path, ec) ? fs::file_size(log_path, ec) : 0;

  bool use_service = opts.enable_autostart && opts.extra_up_args.empty() &&
                     (opts.force_autostart || cur.autostart_configured ||
                      IsStandardInstallExecutable(opts.self_exe));
  std::string mode = "background";
  int spawned_pid = 0;
  if (!use_service || !InstallAndStartSystemService(opts.self_exe, log_path, &mode)) {
    spawned_pid = SpawnDetachedUpProcess(opts.self_exe, opts.extra_up_args, log_path);
    if (spawned_pid <= 0) {
      std::cerr << "✗ 无法拉起后台进程: " << opts.self_exe << "\n";
      return 1;
    }
  }

  std::string captured;
  for (int i = 0; i < 45; ++i) {
    std::this_thread::sleep_for(std::chrono::milliseconds(250));
    captured = ReadLogFromOffset(log_path, log_offset);
    if (captured.find("后台中转监听运行中") != std::string::npos ||
        captured.find("已绑定主人账号") != std::string::npos ||
        captured.find("尚未配置") != std::string::npos ||
        captured.find("失败:") != std::string::npos) {
      break;
    }
    if (spawned_pid > 0 && !IsAgentPocketProcessAlive(spawned_pid) && i >= 3) break;
  }

  if (!captured.empty()) {
    std::cout << captured << (captured.back() == '\n' ? "" : "\n");
  }

  DaemonStatus after = QueryDaemonStatus(opts.state_dir);
  if (after.running) {
    std::cout << "\n  ✓ Agent-Pocket 已在后台常驻运行 (PID " << after.pid
              << " · " << (after.manager.empty() ? mode : after.manager) << ")\n"
              << "    日志文件  " << log_path << "\n"
              << "    常用命令  agent-pocket status | agent-pocket qr | agent-pocket logs -f | agent-pocket stop\n\n";
    return 0;
  }
  if (captured.find("尚未配置") != std::string::npos) return 0;
  std::cerr << "\n  ✗ Agent-Pocket 后台进程未能保持运行，可执行 `agent-pocket logs` 查看原因。\n";
  return 1;
}

int StopConnectorDaemon(const std::string& state_dir, bool quiet, bool disable_autostart) {
  DaemonStatus before = QueryDaemonStatus(state_dir);
  if (disable_autostart) {
    RemoveAutoStartRegistration();
  } else {
    StopSystemServiceIfPresent();
  }
  if (before.pid > 0) TerminateConnectorPid(before.pid);
  for (int pid : FindAllRunningUpPids()) {
    TerminateConnectorPid(pid);
  }

  std::error_code ec;
  fs::remove(state_dir + "/connector.pid", ec);
  if (!quiet) {
    if (before.running) {
      std::cout << "✓ 已停止后台运行的 Agent-Pocket Connector (原 PID " << before.pid << ")。\n";
    } else {
      std::cout << "当前没有正在后台运行的 Agent-Pocket Connector。\n";
    }
  }
  return 0;
}

int PrintConnectorLogs(const std::string& state_dir,
                       int tail_lines,
                       bool follow,
                       const std::atomic<bool>& stop_requested) {
  std::string log_path = state_dir + "/connector.log";
  if (!PathExists(log_path)) {
    std::cout << "尚无日志文件（" << log_path << "）。请先运行 `agent-pocket start` 启动连接器。\n";
    return 0;
  }
  if (tail_lines <= 0) tail_lines = 50;
  std::deque<std::string> ring;
  std::uintmax_t read_offset = 0;
  {
    std::ifstream in(log_path, std::ios::binary);
    std::string line;
    while (std::getline(in, line)) {
      ring.push_back(line);
      if (static_cast<int>(ring.size()) > tail_lines) ring.pop_front();
    }
    in.clear();
    in.seekg(0, std::ios::end);
    auto pos = in.tellg();
    if (pos > 0) read_offset = static_cast<std::uintmax_t>(pos);
  }
  for (const auto& l : ring) std::cout << l << "\n";
  std::cout << std::flush;
  if (!follow) return 0;

  std::error_code ec;
  while (!stop_requested.load()) {
    std::this_thread::sleep_for(std::chrono::milliseconds(250));
    if (!fs::exists(log_path, ec)) continue;
    std::uintmax_t cur_sz = fs::file_size(log_path, ec);
    if (ec) continue;
    if (cur_sz < read_offset) read_offset = 0;
    if (cur_sz > read_offset) {
      std::string chunk = ReadLogFromOffset(log_path, read_offset);
      read_offset = cur_sz;
      if (!chunk.empty()) std::cout << chunk << std::flush;
    }
  }
  return 0;
}

}  // namespace agent_pocket
