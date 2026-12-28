#pragma once

#include <functional>
#include <string>
#include <vector>

namespace agent_pocket {

struct ExecResult {
  int exit_code = -1;
  bool timed_out = false;
  std::string stdout_text;
  std::string stderr_text;
};

// Runs a command via /bin/sh -c (POSIX) or cmd.exe /C (Windows) with a hard timeout (ms).
// If stop_after_first_line is true, kills the child immediately after reading
// the first non-empty stdout line (prevents CLIs like `agent create-chat` from hanging).
// If on_stdout_line is set, it is invoked (on the calling thread) for every complete
// stdout line as soon as it arrives (used for streaming CLIs such as `agent --output-format stream-json`).
ExecResult RunCommand(const std::string& command,
                      const std::string& cwd = "",
                      int timeout_ms = 10000,
                      bool stop_after_first_line = false,
                      const std::function<void(const std::string&)>& on_stdout_line = nullptr);

std::string HomeDir();
std::string GetEnvString(const char* name);
std::string GetHostName();
void RestrictPermissions(const std::string& path, bool is_dir);
bool PathExists(const std::string& path);
bool IsExecutable(const std::string& path);
std::string Trim(const std::string& s);
std::string JsonEscape(const std::string& s);
std::string ShellQuote(const std::string& s);

// Returns a shell env prefix (e.g. `http_proxy='...' HTTPS_PROXY='...' NO_PROXY='...' `)
// populated from macOS `scutil --proxy` when running under launchd without proxy env vars.
// Cached briefly; returns empty string on non-macOS or when proxy env vars are already set.
std::string SystemProxyEnvPrefix();

// Lightweight helper to extract a top-level or nested JSON string value for a key.
std::string ExtractJsonStringField(const std::string& json, const std::string& key);

// Lightweight helper to extract a JSON boolean value for a key.
bool ExtractJsonBoolField(const std::string& json, const std::string& key, bool default_val = false);

}  // namespace agent_pocket
