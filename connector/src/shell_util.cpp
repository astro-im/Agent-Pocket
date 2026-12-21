#include "shell_util.hpp"

#include <fcntl.h>
#include <poll.h>
#include <signal.h>
#include <sys/stat.h>
#include <sys/wait.h>
#include <unistd.h>

#include <chrono>
#include <cstdlib>
#include <cstring>
#include <sstream>

namespace agent_pocket {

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

bool PathExists(const std::string& path) {
  struct stat st {};
  return ::stat(path.c_str(), &st) == 0;
}

bool IsExecutable(const std::string& path) {
  return ::access(path.c_str(), X_OK) == 0;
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
  for (unsigned char c : s) {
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
  }
  return out.str();
}

std::string ShellQuote(const std::string& s) {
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
}

std::string ExtractJsonStringField(const std::string& json, const std::string& key) {
  std::string needle = "\"" + key + "\"";
  size_t pos = json.find(needle);
  if (pos == std::string::npos) return "";
  pos = json.find(':', pos + needle.size());
  if (pos == std::string::npos) return "";
  ++pos;
  while (pos < json.size() && (json[pos] == ' ' || json[pos] == '\t' || json[pos] == '\n' || json[pos] == '\r')) {
    ++pos;
  }
  if (pos >= json.size() || json[pos] != '"') return "";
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

ExecResult RunCommand(const std::string& command,
                      const std::string& cwd,
                      int timeout_ms,
                      bool stop_after_first_line) {
  ExecResult res;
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

}  // namespace agent_pocket
