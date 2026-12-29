#include "shell_util.hpp"

#ifdef _WIN32
#ifndef WIN32_LEAN_AND_MEAN
#define WIN32_LEAN_AND_MEAN
#endif
#ifndef NOMINMAX
#define NOMINMAX
#endif
#include <windows.h>
#else
#include <fcntl.h>
#include <poll.h>
#include <signal.h>
#include <sys/stat.h>
#include <sys/wait.h>
#include <unistd.h>
#endif

#include <chrono>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <filesystem>
#include <mutex>
#include <sstream>
#include <thread>

namespace fs = std::filesystem;

namespace agent_pocket {

namespace {
#ifdef _WIN32
std::wstring Utf8ToWide(const std::string& s) {
  if (s.empty()) return std::wstring();
  int needed = ::MultiByteToWideChar(CP_UTF8, 0, s.data(), static_cast<int>(s.size()), nullptr, 0);
  if (needed <= 0) return std::wstring();
  std::wstring out(static_cast<size_t>(needed), L'\0');
  ::MultiByteToWideChar(CP_UTF8, 0, s.data(), static_cast<int>(s.size()), &out[0], needed);
  return out;
}

std::string WideToUtf8(const std::wstring& w) {
  if (w.empty()) return std::string();
  int needed = ::WideCharToMultiByte(CP_UTF8, 0, w.data(), static_cast<int>(w.size()), nullptr, 0,
                                     nullptr, nullptr);
  if (needed <= 0) return std::string();
  std::string out(static_cast<size_t>(needed), '\0');
  ::WideCharToMultiByte(CP_UTF8, 0, w.data(), static_cast<int>(w.size()), &out[0], needed, nullptr,
                        nullptr);
  return out;
}

bool IsValidUtf8(const std::string& s) {
  bool has_non_ascii = false;
  for (unsigned char c : s) {
    if (c >= 0x80) {
      has_non_ascii = true;
      break;
    }
  }
  if (!has_non_ascii) return true;
  return ::MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, s.data(),
                               static_cast<int>(s.size()), nullptr, 0) > 0;
}

std::string NormalizeWindowsLineToUtf8(const std::string& raw) {
  if (raw.empty() || IsValidUtf8(raw)) return raw;
  int wlen = ::MultiByteToWideChar(CP_OEMCP, MB_ERR_INVALID_CHARS, raw.data(),
                                   static_cast<int>(raw.size()), nullptr, 0);
  UINT cp = CP_OEMCP;
  if (wlen <= 0) {
    cp = CP_ACP;
    wlen = ::MultiByteToWideChar(CP_ACP, 0, raw.data(), static_cast<int>(raw.size()), nullptr, 0);
  }
  if (wlen <= 0) return raw;
  std::wstring wide(static_cast<size_t>(wlen), L'\0');
  ::MultiByteToWideChar(cp, 0, raw.data(), static_cast<int>(raw.size()), &wide[0], wlen);
  std::string utf8 = WideToUtf8(wide);
  return utf8.empty() ? raw : utf8;
}

std::string NormalizeWindowsOutputToUtf8(const std::string& raw) {
  if (raw.empty() || IsValidUtf8(raw)) return raw;
  std::string out;
  out.reserve(raw.size());
  size_t pos = 0;
  while (pos < raw.size()) {
    size_t nl = raw.find('\n', pos);
    if (nl == std::string::npos) {
      out += NormalizeWindowsLineToUtf8(raw.substr(pos));
      break;
    }
    out += NormalizeWindowsLineToUtf8(raw.substr(pos, nl - pos));
    out.push_back('\n');
    pos = nl + 1;
  }
  return out;
}
#endif

// Emits every complete line in `buf` starting at `*consumed` to `cb`, advancing `*consumed`.
void EmitCompleteLines(const std::string& buf,
                       size_t* consumed,
                       const std::function<void(const std::string&)>& cb) {
  if (!cb) return;
  for (;;) {
    size_t nl = buf.find('\n', *consumed);
    if (nl == std::string::npos) return;
    std::string line = buf.substr(*consumed, nl - *consumed);
    *consumed = nl + 1;
    if (!line.empty() && line.back() == '\r') line.pop_back();
#ifdef _WIN32
    line = NormalizeWindowsLineToUtf8(line);
#endif
    if (!line.empty()) cb(line);
  }
}
}  // namespace

std::string HomeDir() {
#ifdef _WIN32
  const char* profile = std::getenv("USERPROFILE");
  if (profile && profile[0] != '\0') return std::string(profile);
  const char* drive = std::getenv("HOMEDRIVE");
  const char* hpath = std::getenv("HOMEPATH");
  if (drive && hpath) return std::string(drive) + std::string(hpath);
#endif
  const char* home = std::getenv("HOME");
  return home ? std::string(home) : std::string();
}

std::string GetEnvString(const char* name) {
  const char* v = std::getenv(name);
  return v ? std::string(v) : std::string();
}

std::string GetHostName() {
#ifdef _WIN32
  const char* env_name = std::getenv("COMPUTERNAME");
  if (env_name && env_name[0] != '\0') return std::string(env_name);
  char buf[MAX_COMPUTERNAME_LENGTH + 1] = {0};
  DWORD sz = MAX_COMPUTERNAME_LENGTH + 1;
  if (::GetComputerNameA(buf, &sz) && buf[0] != '\0') {
    return std::string(buf, sz);
  }
  return "Windows-PC";
#else
  char buf[256] = {0};
  if (::gethostname(buf, sizeof(buf) - 1) == 0 && buf[0] != '\0') {
    return std::string(buf);
  }
  return "Mac";
#endif
}

void RestrictPermissions(const std::string& path, bool is_dir) {
#ifdef _WIN32
  (void)path;
  (void)is_dir;
#else
  ::chmod(path.c_str(), is_dir ? 0700 : 0600);
#endif
}

bool PathExists(const std::string& path) {
  if (path.empty()) return false;
  std::error_code ec;
  return fs::exists(fs::path(path), ec);
}

bool IsExecutable(const std::string& path) {
  if (path.empty()) return false;
#ifdef _WIN32
  std::error_code ec;
  return fs::is_regular_file(fs::path(path), ec);
#else
  return ::access(path.c_str(), X_OK) == 0;
#endif
}

std::string Trim(const std::string& s) {
  const char* ws = " \t\r\n";
  size_t b = s.find_first_not_of(ws);
  if (b == std::string::npos) return "";
  size_t e = s.find_last_not_of(ws);
  return s.substr(b, e - b + 1);
}

std::string JsonEscape(const std::string& s) {
  std::ostringstream out;
  const size_t n = s.size();
  for (size_t i = 0; i < n; ) {
    unsigned char c = static_cast<unsigned char>(s[i]);
    if (c < 0x80) {
      switch (c) {
        case '\"': out << "\\\""; break;
        case '\\': out << "\\\\"; break;
        case '\b': out << "\\b"; break;
        case '\f': out << "\\f"; break;
        case '\n': out << "\\n"; break;
        case '\r': out << "\\r"; break;
        case '\t': out << "\\t"; break;
        default:
          if (c < 0x20) {
            char buf[8];
            std::snprintf(buf, sizeof(buf), "\\u%04x", c);
            out << buf;
          } else {
            out << static_cast<char>(c);
          }
      }
      ++i;
      continue;
    }
    // Validate UTF-8 multi-byte sequence so Protobuf/Dart UTF-8 decoders never reject our JSON.
    size_t seq_len = 0;
    uint32_t cp = 0;
    if ((c & 0xE0) == 0xC0 && i + 1 < n) {
      unsigned char c1 = static_cast<unsigned char>(s[i + 1]);
      if ((c1 & 0xC0) == 0x80) {
        cp = ((c & 0x1F) << 6) | (c1 & 0x3F);
        if (cp >= 0x80) seq_len = 2;
      }
    } else if ((c & 0xF0) == 0xE0 && i + 2 < n) {
      unsigned char c1 = static_cast<unsigned char>(s[i + 1]);
      unsigned char c2 = static_cast<unsigned char>(s[i + 2]);
      if ((c1 & 0xC0) == 0x80 && (c2 & 0xC0) == 0x80) {
        cp = ((c & 0x0F) << 12) | ((c1 & 0x3F) << 6) | (c2 & 0x3F);
        if (cp >= 0x800 && !(cp >= 0xD800 && cp <= 0xDFFF)) seq_len = 3;
      }
    } else if ((c & 0xF8) == 0xF0 && i + 3 < n) {
      unsigned char c1 = static_cast<unsigned char>(s[i + 1]);
      unsigned char c2 = static_cast<unsigned char>(s[i + 2]);
      unsigned char c3 = static_cast<unsigned char>(s[i + 3]);
      if ((c1 & 0xC0) == 0x80 && (c2 & 0xC0) == 0x80 && (c3 & 0xC0) == 0x80) {
        cp = ((c & 0x07) << 18) | ((c1 & 0x3F) << 12) | ((c2 & 0x3F) << 6) | (c3 & 0x3F);
        if (cp >= 0x10000 && cp <= 0x10FFFF) seq_len = 4;
      }
    }
    if (seq_len > 0) {
      out.write(s.data() + i, static_cast<std::streamsize>(seq_len));
      i += seq_len;
    } else {
      out << "\xEF\xBF\xBD";
      ++i;
    }
  }
  return out.str();
}

std::string ShellQuote(const std::string& s) {
#ifdef _WIN32
  std::string out = "\"";
  size_t backslashes = 0;
  for (size_t i = 0; i < s.size(); ++i) {
    char c = s[i];
    if (c == '\r' || c == '\n') {
      if (backslashes > 0) {
        out.append(backslashes, '\\');
        backslashes = 0;
      }
      if (c == '\r' && i + 1 < s.size() && s[i + 1] == '\n') ++i;
      out.push_back(' ');
    } else if (c == '\\') {
      ++backslashes;
    } else if (c == '"') {
      out.append(backslashes * 2 + 1, '\\');
      out.push_back('"');
      backslashes = 0;
    } else {
      if (backslashes > 0) {
        out.append(backslashes, '\\');
        backslashes = 0;
      }
      out.push_back(c);
    }
  }
  if (backslashes > 0) {
    out.append(backslashes * 2, '\\');
  }
  out.push_back('"');
  return out;
#else
  std::string out = "'";
  for (char c : s) {
    if (c == '\'') {
      out += "'\\''";
    } else {
      out += c;
    }
  }
  out += "'";
  return out;
#endif
}

std::string SystemProxyEnvPrefix() {
#ifdef __APPLE__
  if (!GetEnvString("HTTP_PROXY").empty() || !GetEnvString("http_proxy").empty() ||
      !GetEnvString("HTTPS_PROXY").empty() || !GetEnvString("https_proxy").empty() ||
      !GetEnvString("ALL_PROXY").empty() || !GetEnvString("all_proxy").empty()) {
    return "";
  }
  static std::mutex mu;
  static std::chrono::steady_clock::time_point last_check{};
  static std::string cached;
  std::lock_guard<std::mutex> lk(mu);
  auto now = std::chrono::steady_clock::now();
  if (last_check.time_since_epoch().count() > 0 &&
      std::chrono::duration_cast<std::chrono::seconds>(now - last_check).count() < 30) {
    return cached;
  }
  last_check = now;
  cached.clear();
  FILE* fp = ::popen("/usr/sbin/scutil --proxy 2>/dev/null", "r");
  if (!fp) return cached;
  std::string out;
  char buf[512];
  while (size_t n = std::fread(buf, 1, sizeof(buf), fp)) {
    out.append(buf, n);
  }
  ::pclose(fp);

  auto read_val = [&](const std::string& key) -> std::string {
    std::istringstream iss(out);
    std::string line;
    while (std::getline(iss, line)) {
      std::string t = Trim(line);
      if (t.rfind(key + " ", 0) == 0 || t.rfind(key + ":", 0) == 0) {
        size_t colon = t.find(':');
        if (colon != std::string::npos) return Trim(t.substr(colon + 1));
      }
    }
    return "";
  };

  std::string http_url;
  if (read_val("HTTPEnable") == "1") {
    std::string h = read_val("HTTPProxy"), p = read_val("HTTPPort");
    if (!h.empty() && !p.empty()) http_url = "http://" + h + ":" + p;
  }
  std::string https_url;
  if (read_val("HTTPSEnable") == "1") {
    std::string h = read_val("HTTPSProxy"), p = read_val("HTTPSPort");
    if (!h.empty() && !p.empty()) https_url = "http://" + h + ":" + p;
  }
  std::string socks_url;
  if (read_val("SOCKSEnable") == "1") {
    std::string h = read_val("SOCKSProxy"), p = read_val("SOCKSPort");
    if (!h.empty() && !p.empty()) socks_url = "socks5://" + h + ":" + p;
  }
  if (http_url.empty() && !https_url.empty()) http_url = https_url;
  if (https_url.empty() && !http_url.empty()) https_url = http_url;

  std::ostringstream env;
  if (!http_url.empty()) {
    env << "http_proxy=" << ShellQuote(http_url) << " HTTP_PROXY=" << ShellQuote(http_url) << " ";
  }
  if (!https_url.empty()) {
    env << "https_proxy=" << ShellQuote(https_url) << " HTTPS_PROXY=" << ShellQuote(https_url)
        << " ";
  }
  if (!socks_url.empty()) {
    env << "all_proxy=" << ShellQuote(socks_url) << " ALL_PROXY=" << ShellQuote(socks_url) << " ";
  }
  cached = env.str();
  if (!cached.empty()) {
    cached += "NO_PROXY='127.0.0.1,localhost,::1,*.local' no_proxy='127.0.0.1,localhost,::1,*.local' ";
  }
  return cached;
#else
  return "";
#endif
}

namespace {
size_t FindJsonKeyValueStart(const std::string& json, const std::string& key) {
  std::string needle = "\"" + key + "\"";
  size_t search_from = 0;
  while (search_from < json.size()) {
    size_t pos = json.find(needle, search_from);
    if (pos == std::string::npos) return std::string::npos;
    size_t bs = 0;
    for (size_t k = pos; k > 0 && json[k - 1] == '\\'; --k) ++bs;
    if ((bs % 2) != 0) {
      search_from = pos + 1;
      continue;
    }
    size_t after = pos + needle.size();
    while (after < json.size() &&
           (json[after] == ' ' || json[after] == '\t' || json[after] == '\n' || json[after] == '\r')) {
      ++after;
    }
    if (after < json.size() && json[after] == ':') {
      ++after;
      while (after < json.size() &&
             (json[after] == ' ' || json[after] == '\t' || json[after] == '\n' || json[after] == '\r')) {
        ++after;
      }
      return after;
    }
    search_from = pos + needle.size();
  }
  return std::string::npos;
}
}  // namespace

std::string ExtractJsonStringField(const std::string& json, const std::string& key) {
  size_t pos = FindJsonKeyValueStart(json, key);
  if (pos == std::string::npos || pos >= json.size() || json[pos] != '"') return "";
  ++pos;
  std::string value;
  while (pos < json.size()) {
    char c = json[pos++];
    if (c == '\\' && pos < json.size()) {
      char esc = json[pos++];
      switch (esc) {
        case '"': value.push_back('"'); break;
        case '\\': value.push_back('\\'); break;
        case 'n': value.push_back('\n'); break;
        case 'r': value.push_back('\r'); break;
        case 't': value.push_back('\t'); break;
        default: value.push_back(esc); break;
      }
    } else if (c == '"') {
      break;
    } else {
      value.push_back(c);
    }
  }
  return value;
}

bool ExtractJsonBoolField(const std::string& json, const std::string& key, bool default_val) {
  size_t pos = FindJsonKeyValueStart(json, key);
  if (pos == std::string::npos || pos >= json.size()) return default_val;
  if (json.compare(pos, 4, "true") == 0) return true;
  if (json.compare(pos, 5, "false") == 0) return false;
  return default_val;
}

#ifdef _WIN32

ExecResult RunCommand(const std::string& command,
                      const std::string& cwd,
                      int timeout_ms,
                      bool stop_after_first_line,
                      const std::function<void(const std::string&)>& on_stdout_line) {
  ExecResult res;
  size_t line_consumed = 0;
  SECURITY_ATTRIBUTES sa{};
  sa.nLength = sizeof(sa);
  sa.bInheritHandle = TRUE;

  HANDLE out_read = nullptr, out_write = nullptr;
  HANDLE err_read = nullptr, err_write = nullptr;
  if (!::CreatePipe(&out_read, &out_write, &sa, 0)) return res;
  if (!::CreatePipe(&err_read, &err_write, &sa, 0)) {
    ::CloseHandle(out_read);
    ::CloseHandle(out_write);
    return res;
  }
  ::SetHandleInformation(out_read, HANDLE_FLAG_INHERIT, 0);
  ::SetHandleInformation(err_read, HANDLE_FLAG_INHERIT, 0);

  HANDLE nul_in = ::CreateFileW(L"NUL", GENERIC_READ, FILE_SHARE_READ | FILE_SHARE_WRITE, &sa,
                                OPEN_EXISTING, FILE_ATTRIBUTE_NORMAL, nullptr);

  STARTUPINFOW si{};
  si.cb = sizeof(si);
  si.dwFlags = STARTF_USESTDHANDLES | STARTF_USESHOWWINDOW;
  si.wShowWindow = SW_HIDE;
  si.hStdOutput = out_write;
  si.hStdError = err_write;
  si.hStdInput = (nul_in != INVALID_HANDLE_VALUE) ? nul_in : ::GetStdHandle(STD_INPUT_HANDLE);

  PROCESS_INFORMATION pi{};
  // Wrap with /d /s /c "..." so cmd.exe strips ONLY the outer quotes and preserves
  // every quoted executable path / argument inside `command` (fixes multi-quote stripping).
  std::wstring cmdline_w = Utf8ToWide("cmd.exe /d /s /c \"" + command + "\"");
  std::vector<wchar_t> cmd_buf(cmdline_w.begin(), cmdline_w.end());
  cmd_buf.push_back(L'\0');

  std::wstring cwd_w = cwd.empty() ? std::wstring() : Utf8ToWide(cwd);
  const wchar_t* cwd_ptr = cwd_w.empty() ? nullptr : cwd_w.c_str();
  BOOL ok = ::CreateProcessW(
      nullptr, cmd_buf.data(), nullptr, nullptr, TRUE,
      CREATE_NO_WINDOW, nullptr, cwd_ptr, &si, &pi);

  ::CloseHandle(out_write);
  ::CloseHandle(err_write);
  if (nul_in != INVALID_HANDLE_VALUE) ::CloseHandle(nul_in);

  if (!ok) {
    ::CloseHandle(out_read);
    ::CloseHandle(err_read);
    return res;
  }

  auto deadline = std::chrono::steady_clock::now() + std::chrono::milliseconds(timeout_ms);
  bool killed_early = false;
  char buf[4096];

  auto drain_pipe = [&](HANDLE h, std::string& dst) {
    DWORD avail = 0;
    while (::PeekNamedPipe(h, nullptr, 0, nullptr, &avail, nullptr) && avail > 0) {
      DWORD to_read = avail < sizeof(buf) ? avail : static_cast<DWORD>(sizeof(buf));
      DWORD n = 0;
      if (!::ReadFile(h, buf, to_read, &n, nullptr) || n == 0) break;
      dst.append(buf, n);
    }
  };

  for (;;) {
    drain_pipe(out_read, res.stdout_text);
    drain_pipe(err_read, res.stderr_text);
    EmitCompleteLines(res.stdout_text, &line_consumed, on_stdout_line);

    if (stop_after_first_line && res.stdout_text.find('\n') != std::string::npos) {
      killed_early = true;
      ::TerminateProcess(pi.hProcess, 0);
      break;
    }

    DWORD wait_rc = ::WaitForSingleObject(pi.hProcess, 25);
    if (wait_rc == WAIT_OBJECT_0) {
      drain_pipe(out_read, res.stdout_text);
      drain_pipe(err_read, res.stderr_text);
      EmitCompleteLines(res.stdout_text, &line_consumed, on_stdout_line);
      break;
    }

    if (std::chrono::steady_clock::now() >= deadline) {
      res.timed_out = true;
      ::TerminateProcess(pi.hProcess, 1);
      break;
    }
  }

  ::WaitForSingleObject(pi.hProcess, 1000);
  DWORD exit_code = 1;
  if (::GetExitCodeProcess(pi.hProcess, &exit_code)) {
    res.exit_code = killed_early ? 0 : static_cast<int>(exit_code);
  }

  ::CloseHandle(out_read);
  ::CloseHandle(err_read);
  ::CloseHandle(pi.hThread);
  ::CloseHandle(pi.hProcess);
  res.stdout_text = NormalizeWindowsOutputToUtf8(res.stdout_text);
  res.stderr_text = NormalizeWindowsOutputToUtf8(res.stderr_text);
  return res;
}

#else

ExecResult RunCommand(const std::string& command,
                      const std::string& cwd,
                      int timeout_ms,
                      bool stop_after_first_line,
                      const std::function<void(const std::string&)>& on_stdout_line) {
  ExecResult res;
  size_t line_consumed = 0;
  int out_pipe[2] = {-1, -1};
  int err_pipe[2] = {-1, -1};
  if (::pipe(out_pipe) != 0) return res;
  if (::pipe(err_pipe) != 0) {
    ::close(out_pipe[0]);
    ::close(out_pipe[1]);
    return res;
  }

  pid_t pid = ::fork();
  if (pid < 0) {
    ::close(out_pipe[0]); ::close(out_pipe[1]);
    ::close(err_pipe[0]); ::close(err_pipe[1]);
    return res;
  }

  if (pid == 0) {
    ::setpgid(0, 0);
    ::close(out_pipe[0]);
    ::close(err_pipe[0]);
    ::dup2(out_pipe[1], STDOUT_FILENO);
    ::dup2(err_pipe[1], STDERR_FILENO);
    ::close(out_pipe[1]);
    ::close(err_pipe[1]);
    int devnull = ::open("/dev/null", O_RDONLY);
    if (devnull >= 0) {
      ::dup2(devnull, STDIN_FILENO);
      ::close(devnull);
    }
    if (!cwd.empty()) {
      (void)::chdir(cwd.c_str());
    }
    ::execl("/bin/sh", "sh", "-c", command.c_str(), static_cast<char*>(nullptr));
    _exit(127);
  }

  ::close(out_pipe[1]);
  ::close(err_pipe[1]);
  ::fcntl(out_pipe[0], F_SETFL, O_NONBLOCK);
  ::fcntl(err_pipe[0], F_SETFL, O_NONBLOCK);

  auto deadline = std::chrono::steady_clock::now() + std::chrono::milliseconds(timeout_ms);
  bool out_open = true;
  bool err_open = true;
  bool killed_early = false;
  char buf[4096];

  while (out_open || err_open) {
    auto now = std::chrono::steady_clock::now();
    int remaining = static_cast<int>(
        std::chrono::duration_cast<std::chrono::milliseconds>(deadline - now).count());
    if (remaining <= 0) {
      res.timed_out = true;
      ::kill(-pid, SIGKILL);
      break;
    }

    struct pollfd fds[2];
    int nfds = 0;
    int out_idx = -1;
    int err_idx = -1;
    if (out_open) {
      out_idx = nfds;
      fds[nfds++] = {out_pipe[0], POLLIN, 0};
    }
    if (err_open) {
      err_idx = nfds;
      fds[nfds++] = {err_pipe[0], POLLIN, 0};
    }

    int ready = ::poll(fds, nfds, remaining > 200 ? 200 : remaining);
    if (ready > 0) {
      if (out_idx >= 0 && (fds[out_idx].revents & (POLLIN | POLLHUP))) {
        ssize_t n = ::read(out_pipe[0], buf, sizeof(buf));
        if (n > 0) {
          res.stdout_text.append(buf, static_cast<size_t>(n));
          EmitCompleteLines(res.stdout_text, &line_consumed, on_stdout_line);
          if (stop_after_first_line && res.stdout_text.find('\n') != std::string::npos) {
            killed_early = true;
            ::kill(-pid, SIGTERM);
            break;
          }
        } else if (n == 0) {
          out_open = false;
        }
      }
      if (err_idx >= 0 && (fds[err_idx].revents & (POLLIN | POLLHUP))) {
        ssize_t n = ::read(err_pipe[0], buf, sizeof(buf));
        if (n > 0) {
          res.stderr_text.append(buf, static_cast<size_t>(n));
        } else if (n == 0) {
          err_open = false;
        }
      }
    }
  }

  ::close(out_pipe[0]);
  ::close(err_pipe[0]);

  int status = 0;
  if (::waitpid(pid, &status, 0) > 0) {
    if (killed_early) {
      res.exit_code = 0;
    } else if (WIFEXITED(status)) {
      res.exit_code = WEXITSTATUS(status);
    } else if (WIFSIGNALED(status)) {
      res.exit_code = 128 + WTERMSIG(status);
    }
  }
  return res;
}

#endif

}  // namespace agent_pocket
