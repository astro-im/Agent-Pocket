#include "infrastructure/os/autostart_service.hpp"

#include "shell_util.hpp"

#include <cstddef>
#include <cstdlib>
#include <filesystem>
#include <fstream>

namespace fs = std::filesystem;

namespace agent_pocket {

std::string AutoStartConfigPath() {
#ifdef __APPLE__
  return HomeDir() + "/Library/LaunchAgents/com.agentpocket.connector.plist";
#elif defined(_WIN32)
  std::string appdata = GetEnvString("APPDATA");
  if (appdata.empty()) return "";
  return appdata + "\\Microsoft\\Windows\\Start Menu\\Programs\\Startup\\Agent-Pocket.vbs";
#else
  return HomeDir() + "/.config/systemd/user/agent-pocket.service";
#endif
}

bool IsStandardInstallExecutable(const std::string& exe_path) {
  if (exe_path.empty()) return false;
#ifdef _WIN32
  std::string lower = exe_path;
  for (char& c : lower) {
    if (c >= 'A' && c <= 'Z') c = static_cast<char>(c - 'A' + 'a');
  }
  return lower.find("agentpocket\\bin\\agent-pocket") != std::string::npos;
#else
  std::string local_bin = HomeDir() + "/.local/bin/agent-pocket";
  return exe_path == local_bin ||
         exe_path.rfind("/usr/local/bin/", 0) == 0 ||
         exe_path.rfind("/opt/homebrew/bin/", 0) == 0;
#endif
}

bool InstallAndStartSystemService(const std::string& self_exe,
                                  const std::string& log_path,
                                  std::string* out_mode) {
  std::error_code ec;
#ifdef __APPLE__
  std::string agents_dir = HomeDir() + "/Library/LaunchAgents";
  std::string plist_path = agents_dir + "/com.agentpocket.connector.plist";
  fs::create_directories(agents_dir, ec);
  std::string env_path =
      HomeDir() + "/.local/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin";
  std::string cur_path = GetEnvString("PATH");
  if (!cur_path.empty()) env_path += ":" + cur_path;

  RunCommand("launchctl bootout \"gui/$(id -u)/com.agentpocket.connector\" >/dev/null 2>&1 || "
             "launchctl unload " + ShellQuote(plist_path) + " >/dev/null 2>&1 || true",
             "", 3000);
  {
    std::ofstream out(plist_path);
    if (!out.is_open()) return false;
    out << "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n"
        << "<!DOCTYPE plist PUBLIC \"-//Apple//DTD PLIST 1.0//EN\" "
           "\"http://www.apple.com/DTDs/PropertyList-1.0.dtd\">\n"
        << "<plist version=\"1.0\"><dict>\n"
        << "  <key>Label</key><string>com.agentpocket.connector</string>\n"
        << "  <key>ProgramArguments</key><array>\n"
        << "    <string>" << self_exe << "</string>\n"
        << "    <string>up</string>\n"
        << "  </array>\n"
        << "  <key>EnvironmentVariables</key><dict>\n"
        << "    <key>PATH</key><string>" << env_path << "</string>\n"
        << "    <key>HOME</key><string>" << HomeDir() << "</string>\n";
    for (const char* k : {"HTTP_PROXY", "HTTPS_PROXY", "ALL_PROXY", "http_proxy", "https_proxy",
                          "all_proxy", "NO_PROXY", "no_proxy"}) {
      std::string v = GetEnvString(k);
      if (!v.empty()) {
        out << "    <key>" << k << "</key><string>" << v << "</string>\n";
      }
    }
    out << "  </dict>\n"
        << "  <key>RunAtLoad</key><true/>\n"
        << "  <key>KeepAlive</key><dict><key>SuccessfulExit</key><false/></dict>\n"
        << "  <key>ThrottleInterval</key><integer>5</integer>\n"
        << "  <key>StandardOutPath</key><string>" << log_path << "</string>\n"
        << "  <key>StandardErrorPath</key><string>" << log_path << "</string>\n"
        << "</dict></plist>\n";
  }
  auto r = RunCommand(
      "uid=$(id -u); "
      "launchctl enable \"gui/${uid}/com.agentpocket.connector\" >/dev/null 2>&1 || true; "
      "if launchctl bootstrap \"gui/${uid}\" " + ShellQuote(plist_path) + " >/dev/null 2>&1; then "
      "  true; "
      "else "
      "  launchctl load -w " + ShellQuote(plist_path) + " >/dev/null 2>&1 || true; "
      "  launchctl kickstart -k \"gui/${uid}/com.agentpocket.connector\" >/dev/null 2>&1 || true; "
      "fi",
      "", 4000);
  if (r.exit_code == 0) {
    if (out_mode) *out_mode = "launchd";
    return true;
  }
  return false;
#elif defined(_WIN32)
  std::string vbs_path = AutoStartConfigPath();
  if (!vbs_path.empty()) {
    fs::create_directories(fs::path(vbs_path).parent_path(), ec);
    std::string escaped = self_exe;
    size_t pos = 0;
    while ((pos = escaped.find('"', pos)) != std::string::npos) {
      escaped.replace(pos, 1, "\"\"");
      pos += 2;
    }
    std::ofstream vbs(vbs_path);
    if (vbs.is_open()) {
      vbs << "Set WshShell = CreateObject(\"WScript.Shell\")\r\n"
          << "WshShell.Run \"\"\"" << escaped << "\"\" up\", 0, False\r\n";
    }
  }
  (void)log_path;
  (void)out_mode;
  return false;
#else
  if (RunCommand("command -v systemctl >/dev/null 2>&1 && "
                 "systemctl --user show-environment >/dev/null 2>&1",
                 "", 2000).exit_code != 0) {
    return false;
  }
  std::string unit_dir = HomeDir() + "/.config/systemd/user";
  std::string unit_path = unit_dir + "/agent-pocket.service";
  fs::create_directories(unit_dir, ec);
  std::string env_path = HomeDir() + "/.local/bin:/usr/local/bin:/usr/bin:/bin";
  std::string cur_path = GetEnvString("PATH");
  if (!cur_path.empty()) env_path += ":" + cur_path;
  {
    std::ofstream out(unit_path);
    if (!out.is_open()) return false;
    out << "[Unit]\nDescription=Agent-Pocket Connector\nAfter=network-online.target\n\n"
        << "[Service]\nType=simple\nExecStart=" << self_exe << " up\n"
        << "Restart=on-failure\nRestartSec=5\n"
        << "Environment=PATH=" << env_path << "\n"
        << "StandardOutput=append:" << log_path << "\n"
        << "StandardError=append:" << log_path << "\n\n"
        << "[Install]\nWantedBy=default.target\n";
  }
  auto r = RunCommand(
      "systemctl --user daemon-reload >/dev/null 2>&1 && "
      "systemctl --user enable agent-pocket.service >/dev/null 2>&1 && "
      "systemctl --user restart agent-pocket.service >/dev/null 2>&1",
      "", 5000);
  if (r.exit_code == 0) {
    if (out_mode) *out_mode = "systemd";
    return true;
  }
  return false;
#endif
}

void StopSystemServiceIfPresent() {
#ifdef __APPLE__
  std::string plist = AutoStartConfigPath();
  if (PathExists(plist)) {
    RunCommand("launchctl bootout \"gui/$(id -u)/com.agentpocket.connector\" >/dev/null 2>&1 || "
               "launchctl unload " + ShellQuote(plist) + " >/dev/null 2>&1 || true",
               "", 3000);
  }
#elif !defined(_WIN32)
  std::string svc = AutoStartConfigPath();
  if (PathExists(svc)) {
    RunCommand("systemctl --user stop agent-pocket.service >/dev/null 2>&1 || true", "", 3000);
  }
#endif
}

void RemoveAutoStartRegistration() {
  std::error_code ec;
#ifdef __APPLE__
  std::string plist = AutoStartConfigPath();
  if (PathExists(plist)) {
    StopSystemServiceIfPresent();
    fs::remove(plist, ec);
  }
#elif defined(_WIN32)
  std::string vbs = AutoStartConfigPath();
  if (!vbs.empty()) fs::remove(vbs, ec);
#else
  std::string svc = AutoStartConfigPath();
  if (PathExists(svc)) {
    RunCommand("systemctl --user disable --now agent-pocket.service >/dev/null 2>&1 || true",
               "", 3000);
    fs::remove(svc, ec);
  }
#endif
}

void ScheduleSelfUninstall(const std::string& state_dir) {
  std::error_code ec;
  RemoveAutoStartRegistration();

  std::string agy_plugin = HomeDir() + "/.gemini/config/plugins/agent-pocket-bridge";
  if (PathExists(agy_plugin)) {
    fs::remove_all(agy_plugin, ec);
  }
#ifdef __APPLE__
  std::string dsh_bin =
      "/Applications/DeepSeek Harness.app/Contents/Resources/runtime/cli/bin/dsh";
  if (IsExecutable(dsh_bin)) {
    RunCommand(ShellQuote(dsh_bin) +
                   " plugin --profile desktop remove @agent-pocket/dsh-bridge >/dev/null 2>&1 || true",
               "", 4000);
  }
#elif defined(_WIN32)
  RunCommand("dsh plugin --profile desktop remove @agent-pocket/dsh-bridge >nul 2>&1", "", 4000);
#else
  RunCommand("command -v dsh >/dev/null 2>&1 && "
             "dsh plugin --profile desktop remove @agent-pocket/dsh-bridge >/dev/null 2>&1 || true",
             "", 4000);
#endif

#ifdef _WIN32
  std::string local_app = GetEnvString("LOCALAPPDATA");
  std::string install_root = local_app.empty() ? "" : (local_app + "\\AgentPocket");
  std::string cleanup = "timeout /t 2 /nobreak >nul";
  if (!install_root.empty()) cleanup += " & rmdir /s /q " + ShellQuote(install_root);
  if (!state_dir.empty()) cleanup += " & rmdir /s /q " + ShellQuote(state_dir);
  std::string detached = "start \"\" /b cmd /c \"" + cleanup + "\"";
  std::system(detached.c_str());
#else
  std::string install_dir = HomeDir() + "/.local/bin";
  std::string cleanup =
      "sleep 2; rm -rf " +
      ShellQuote(install_dir + "/agent-pocket") + " " +
      ShellQuote(install_dir + "/libim_net_sdk.dylib") + " " +
      ShellQuote(install_dir + "/libim_net_sdk.so") + " " +
      ShellQuote(state_dir);
  std::string detached = "nohup /bin/sh -c " + ShellQuote(cleanup) + " >/dev/null 2>&1 &";
  std::system(detached.c_str());
#endif
}

}  // namespace agent_pocket
