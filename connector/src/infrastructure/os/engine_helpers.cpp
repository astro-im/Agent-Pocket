#include "infrastructure/os/engine_helpers.hpp"

#include "shell_util.hpp"

#include <algorithm>
#include <cctype>
#include <chrono>
#include <cstdlib>
#include <filesystem>
#include <fstream>
#include <mutex>
#include <sstream>
#ifdef _WIN32
#include <windows.h>
#else
#include <unistd.h>
#endif

namespace fs = std::filesystem;

namespace agent_pocket {

std::string ExtractTagInner(const std::string& s, const std::string& tag) {
  std::string open = "<" + tag + ">";
  std::string close = "</" + tag + ">";
  size_t b = s.find(open);
  if (b == std::string::npos) return Trim(s);
  b += open.size();
  size_t e = s.find(close, b);
  if (e == std::string::npos) return Trim(s.substr(b));
  return Trim(s.substr(b, e - b));
}

std::string FindZstdBin() {
#ifndef _WIN32
  for (const char* p : {"/opt/homebrew/bin/zstd", "/usr/local/bin/zstd", "/usr/bin/zstd"}) {
    if (IsExecutable(p)) return p;
  }
#endif
  return "zstd";
}

std::string FindSessionFileByPrefix(const std::string& root,
                                    const std::string& session_prefix,
                                    const std::string& suffix) {
  if (!PathExists(root) || session_prefix.empty()) return "";
  std::error_code ec;
  for (const auto& entry : fs::recursive_directory_iterator(
           root, fs::directory_options::skip_permission_denied, ec)) {
    if (!entry.is_regular_file(ec)) continue;
    std::string p = entry.path().string();
    if (p.find(session_prefix) != std::string::npos && p.size() >= suffix.size() &&
        p.compare(p.size() - suffix.size(), suffix.size(), suffix) == 0) {
      return p;
    }
  }
  return "";
}

int CountFilesMatching(const std::string& root, const std::string& suffix, int max_depth) {
  if (!PathExists(root)) return 0;
  int count = 0;
  std::error_code ec;
  fs::recursive_directory_iterator it(root, fs::directory_options::skip_permission_denied, ec);
  fs::recursive_directory_iterator end;
  while (it != end && !ec) {
    if (it.depth() > max_depth) {
      it.disable_recursion_pending();
    } else if (it->is_regular_file(ec)) {
      std::string name = it->path().filename().string();
      if (name.size() >= suffix.size() &&
          name.compare(name.size() - suffix.size(), suffix.size(), suffix) == 0) {
        ++count;
      }
    }
    it.increment(ec);
  }
  return count;
}

int CountLines(const std::string& path) {
  std::ifstream in(path);
  if (!in.is_open()) return 0;
  int n = 0;
  std::string line;
  while (std::getline(in, line)) {
    if (!line.empty()) ++n;
  }
  return n;
}

std::string CachedProcessTableSnapshot(int ttl_ms) {
  static std::mutex mu;
  static std::string cached;
  static std::chrono::steady_clock::time_point last_at{};
  auto now = std::chrono::steady_clock::now();
  {
    std::lock_guard<std::mutex> lk(mu);
    if (!cached.empty() &&
        std::chrono::duration_cast<std::chrono::milliseconds>(now - last_at).count() < ttl_ms) {
      return cached;
    }
  }
#ifdef _WIN32
  auto r = RunCommand("tasklist /FO CSV /NH 2>NUL", "", 3000);
#else
  auto r = RunCommand("ps -axo command 2>/dev/null", "", 2000);
#endif
  if (r.exit_code != 0) return "";
  std::lock_guard<std::mutex> lk(mu);
  cached = r.stdout_text;
  last_at = std::chrono::steady_clock::now();
  return cached;
}

int64_t FileMtimeSignature(const std::string& path) {
  std::error_code ec;
  if (!fs::exists(path, ec)) return -1;
  auto wt = fs::last_write_time(path, ec);
  if (ec) return -1;
  auto sz = fs::is_regular_file(path, ec) ? static_cast<int64_t>(fs::file_size(path, ec)) : 0;
  auto ticks = static_cast<int64_t>(wt.time_since_epoch().count());
  return ticks ^ (sz * 1315423911LL);
}

void RotateLogFileIfNeeded(const std::string& path, size_t max_bytes) {
  std::error_code ec;
  if (!fs::is_regular_file(path, ec)) return;
  auto sz = fs::file_size(path, ec);
  if (ec || sz <= max_bytes) return;
  // Save a single backup snapshot and truncate in-place so launchd's O_APPEND FD keeps working.
  fs::copy_file(path, path + ".1", fs::copy_options::overwrite_existing, ec);
#ifndef _WIN32
  ::truncate(path.c_str(), 0);
#else
  std::ofstream out(path, std::ios::trunc);
#endif
}

bool HasWindowsProcess(const std::vector<std::string>& exes) {
#ifdef _WIN32
  std::string lower = CachedProcessTableSnapshot();
  if (lower.empty()) return false;
  std::transform(lower.begin(), lower.end(), lower.begin(),
                 [](unsigned char c) { return static_cast<char>(std::tolower(c)); });
  for (const auto& exe : exes) {
    std::string needle = "\"" + exe + "\"";
    std::transform(needle.begin(), needle.end(), needle.begin(),
                   [](unsigned char c) { return static_cast<char>(std::tolower(c)); });
    if (lower.find(needle) != std::string::npos) return true;
  }
#else
  (void)exes;
#endif
  return false;
}

bool PgrepMatch(const std::string& pattern, bool case_insensitive) {
#ifndef _WIN32
  std::string table = CachedProcessTableSnapshot();
  if (table.empty()) return false;
  std::string hay = table;
  std::string pat = pattern;
  if (case_insensitive) {
    std::transform(hay.begin(), hay.end(), hay.begin(),
                   [](unsigned char c) { return static_cast<char>(std::tolower(c)); });
    std::transform(pat.begin(), pat.end(), pat.begin(),
                   [](unsigned char c) { return static_cast<char>(std::tolower(c)); });
  }
  size_t pos = 0;
  while (pos <= pat.size()) {
    size_t bar = pat.find('|', pos);
    std::string tok = (bar == std::string::npos) ? pat.substr(pos) : pat.substr(pos, bar - pos);
    if (!tok.empty() && hay.find(tok) != std::string::npos) return true;
    if (bar == std::string::npos) break;
    pos = bar + 1;
  }
  return false;
#else
  (void)pattern;
  (void)case_insensitive;
  return false;
#endif
}

ActionResult LaunchDesktopByPlatform(const std::string& tool_id,
                                     bool already_running,
                                     const std::vector<std::string>& win_exes,
                                     const std::vector<std::string>& mac_apps,
                                     const std::vector<std::string>& linux_bins) {
  ActionResult res;
  res.tool_id = tool_id;
  if (already_running) {
    res.ok = true;
    res.reply_text = "软件已在电脑端运行";
    return res;
  }
#ifdef _WIN32
  (void)mac_apps;
  (void)linux_bins;
  std::string exe;
  for (const auto& c : win_exes) {
    if (!c.empty() && PathExists(c)) {
      exe = c;
      break;
    }
  }
  if (exe.empty()) {
    res.error_code = "APP_NOT_INSTALLED";
    res.error_message = "未在电脑上找到该桌面端程序";
    return res;
  }
  if (std::system(("start \"\" " + ShellQuote(exe)).c_str()) != 0) {
    res.error_code = "LAUNCH_FAILED";
    res.error_message = "拉起桌面端程序失败";
    return res;
  }
  res.ok = true;
  res.reply_text = "已在电脑端启动软件，正在等待服务就绪…";
  return res;
#elif defined(__APPLE__)
  (void)win_exes;
  (void)linux_bins;
  std::string target_app;
  for (const auto& name : mac_apps) {
    if (PathExists("/Applications/" + name + ".app") ||
        PathExists(HomeDir() + "/Applications/" + name + ".app")) {
      target_app = name;
      break;
    }
  }
  if (target_app.empty()) {
    res.error_code = "APP_NOT_INSTALLED";
    res.error_message = "未在 /Applications 中找到该桌面端应用";
    return res;
  }
  auto r = RunCommand("open -a " + ShellQuote(target_app) + " >/dev/null 2>&1", "", 5000);
  if (r.exit_code != 0) {
    res.error_code = "LAUNCH_FAILED";
    res.error_message = "无法打开 " + target_app + "（请检查本机应用权限）";
    return res;
  }
  res.ok = true;
  res.reply_text = "已在电脑端启动 " + target_app + "，正在等待服务就绪…";
  return res;
#else
  (void)win_exes;
  (void)mac_apps;
  std::string found;
  for (const auto& b : linux_bins) {
    auto which_r = RunCommand("command -v " + ShellQuote(b) + " 2>/dev/null", "", 2000);
    if (which_r.exit_code == 0 && !Trim(which_r.stdout_text).empty()) {
      found = Trim(which_r.stdout_text);
      break;
    }
  }
  if (found.empty()) {
    res.error_code = "APP_NOT_INSTALLED";
    res.error_message = "未在电脑上找到该桌面端程序";
    return res;
  }
  std::string detached = "nohup " + ShellQuote(found) + " >/dev/null 2>&1 < /dev/null &";
  std::system(detached.c_str());
  res.ok = true;
  res.reply_text = "已在电脑端启动软件，正在等待服务就绪…";
  return res;
#endif
}

std::string TitleOverridePath(const std::string& tool_id, const std::string& session_id) {
  std::string key = tool_id + "_" + session_id;
  for (char& c : key) {
    if (!std::isalnum(static_cast<unsigned char>(c)) && c != '-' && c != '_') c = '_';
  }
  return HomeDir() + "/.agent-pocket/titles/" + key + ".txt";
}

std::string LoadCustomSessionTitle(const std::string& tool_id, const std::string& session_id) {
  std::string path = TitleOverridePath(tool_id, session_id);
  if (!PathExists(path)) return "";
  std::ifstream in(path);
  std::ostringstream ss;
  ss << in.rdbuf();
  return Trim(ss.str());
}

void SaveCustomSessionTitle(const std::string& tool_id,
                            const std::string& session_id,
                            const std::string& new_title) {
  if (session_id.empty() || new_title.empty()) return;
  std::error_code ec;
  fs::create_directories(HomeDir() + "/.agent-pocket/titles", ec);
  std::ofstream out(TitleOverridePath(tool_id, session_id));
  out << new_title;
}

void RemoveCustomSessionTitle(const std::string& tool_id, const std::string& session_id) {
  std::error_code ec;
  fs::remove(TitleOverridePath(tool_id, session_id), ec);
}

std::string BuildGitDiffJsonImpl(const std::string& cwd) {
  if (cwd.empty() || !PathExists(cwd)) return "{\"has_changes\":false}";
  auto inside = RunCommand("git rev-parse --is-inside-work-tree", cwd, 2000);
  if (inside.exit_code != 0 || Trim(inside.stdout_text) != "true") {
    return "{\"has_changes\":false}";
  }
  auto st = RunCommand("git status --porcelain", cwd, 3000);
  std::string porcelain = Trim(st.stdout_text);
  if (porcelain.empty()) return "{\"has_changes\":false}";
  int changed = 0;
  std::istringstream iss(porcelain);
  std::string line;
  while (std::getline(iss, line)) {
    if (!Trim(line).empty()) ++changed;
  }
  auto br = RunCommand("git rev-parse --abbrev-ref HEAD", cwd, 2000);
  std::string branch = Trim(br.stdout_text);
  auto diff = RunCommand("git diff --stat", cwd, 3000);
  std::string stat = Trim(diff.stdout_text);
  if (stat.empty()) stat = porcelain;
  if (stat.size() > 600) stat = stat.substr(0, 600) + "\n...";
  return "{\"has_changes\":true,\"branch\":\"" + JsonEscape(branch) +
         "\",\"changed_files\":" + std::to_string(changed) +
         ",\"stat\":\"" + JsonEscape(stat) + "\"}";
}

void EnableUtf8Console() {
#ifdef _WIN32
  SetConsoleOutputCP(CP_UTF8);
  SetConsoleCP(CP_UTF8);
#endif
}

bool OpenLocalFileInBrowser(const std::string& path) {
  if (path.empty() || !PathExists(path)) return false;
#ifdef __APPLE__
  return RunCommand("open " + ShellQuote(path) + " >/dev/null 2>&1", "", 4000).exit_code == 0;
#elif defined(_WIN32)
  return RunCommand("cmd /c start \"\" " + ShellQuote(path) + " >NUL 2>&1", "", 4000).exit_code == 0;
#else
  return RunCommand("xdg-open " + ShellQuote(path) + " >/dev/null 2>&1", "", 4000).exit_code == 0;
#endif
}

}  // namespace agent_pocket
