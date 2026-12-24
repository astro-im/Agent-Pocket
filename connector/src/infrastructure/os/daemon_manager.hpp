#pragma once

#include <atomic>
#include <string>
#include <vector>

namespace agent_pocket {

struct DaemonStatus {
  bool running = false;
  int pid = 0;
  std::string manager;  // "launchd" | "systemd" | "background" | ""
  bool autostart_configured = false;
  std::string pid_path;
  std::string log_path;
};

struct DaemonStartOptions {
  std::string state_dir;
  std::string self_exe;
  std::vector<std::string> extra_up_args;
  bool enable_autostart = true;
  bool force_autostart = false;
  bool restart_if_running = false;
};

std::string ResolveSelfExecutablePath(const char* argv0);

class ConnectorInstanceLock {
 public:
  ConnectorInstanceLock() = default;
  ~ConnectorInstanceLock();
  ConnectorInstanceLock(const ConnectorInstanceLock&) = delete;
  ConnectorInstanceLock& operator=(const ConnectorInstanceLock&) = delete;

  // Acquires an exclusive OS-level lock on <state_dir>/connector.lock.
  // Retries briefly to avoid transient overlap during restart/update handoff.
  // Returns false if another live connector instance already holds the lock.
  bool Acquire(const std::string& state_dir, int* holder_pid = nullptr);
  void Release();
  bool IsHeld() const;

 private:
#ifdef _WIN32
  void* handle_ = nullptr;
#else
  int fd_ = -1;
#endif
};

// Terminates any stray `agent-pocket up` processes other than the current process.
int CleanupStrayConnectorProcesses();

void WriteDaemonPidFile(const std::string& state_dir);
void RemoveDaemonPidFileIfSelf(const std::string& state_dir);

DaemonStatus QueryDaemonStatus(const std::string& state_dir);

int StartConnectorDaemon(const DaemonStartOptions& opts);
int StopConnectorDaemon(const std::string& state_dir,
                        bool quiet = false,
                        bool disable_autostart = false);
int PrintConnectorLogs(const std::string& state_dir,
                       int tail_lines,
                       bool follow,
                       const std::atomic<bool>& stop_requested);

void RemoveAutoStartRegistration();
void ScheduleSelfUninstall(const std::string& state_dir);

}  // namespace agent_pocket
