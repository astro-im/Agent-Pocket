#include "infrastructure/os/remote_fs_service.hpp"

#include "infrastructure/os/image_preview_util.hpp"
#include "infrastructure/storage/jsonl_mirror_store.hpp"
#include "shell_util.hpp"

#include <algorithm>
#include <filesystem>
#include <fstream>
#include <sstream>
#include <vector>

namespace fs = std::filesystem;

namespace agent_pocket {

namespace {

struct DirItem {
  std::string name;
  std::string path;
};

std::string UrlDecodePath(const std::string& in) {
  std::string out;
  out.reserve(in.size());
  for (size_t i = 0; i < in.size(); ++i) {
    if (in[i] == '%' && i + 2 < in.size()) {
      auto hex = [](char c) -> int {
        if (c >= '0' && c <= '9') return c - '0';
        if (c >= 'a' && c <= 'f') return c - 'a' + 10;
        if (c >= 'A' && c <= 'F') return c - 'A' + 10;
        return -1;
      };
      int hi = hex(in[i + 1]);
      int lo = hex(in[i + 2]);
      if (hi >= 0 && lo >= 0) {
        out.push_back(static_cast<char>((hi << 4) | lo));
        i += 2;
        continue;
      }
    }
    out.push_back(in[i]);
  }
  return out;
}

fs::path ExpandUserPath(const std::string& raw, const std::string& home) {
  if (raw == "~") return fs::path(home);
  if (raw.rfind("~/", 0) == 0 || raw.rfind("~\\", 0) == 0) {
    return fs::path(home) / raw.substr(2);
  }
  return fs::path(raw);
}

fs::path DefaultBrowseDir(const std::string& home) {
  std::error_code ec;
  fs::path ws = fs::path(home) / "workspace";
  return fs::is_directory(ws, ec) ? ws : fs::path(home);
}

const char* LocalHostOs() {
#ifdef _WIN32
  return "windows";
#elif defined(__APPLE__)
  return "macos";
#else
  return "linux";
#endif
}

const char* LocalPathSep() {
#ifdef _WIN32
  return "\\";
#else
  return "/";
#endif
}

fs::path ResolveRequestedFilePath(std::string raw_path, const std::string& cwd) {
  raw_path = Trim(raw_path);
  if (raw_path.rfind("file://", 0) == 0) raw_path = raw_path.substr(7);
  size_t hash_pos = raw_path.find('#');
  if (hash_pos != std::string::npos) raw_path = raw_path.substr(0, hash_pos);
  raw_path = UrlDecodePath(raw_path);
  fs::path p = ExpandUserPath(raw_path, HomeDir());
  if (p.is_relative() && !cwd.empty()) {
    return fs::path(cwd) / p;
  }
  return p;
}

void CollectDirListing(const fs::path& target,
                       bool list_win_roots,
                       std::string* out_cur_path,
                       std::string* out_parent_path,
                       std::vector<DirItem>* out_dirs) {
  std::error_code ec;
  if (list_win_roots) {
    *out_cur_path = "__roots__";
    *out_parent_path = "";
#ifdef _WIN32
    for (char c = 'C'; c <= 'Z'; ++c) {
      std::string drv = std::string(1, c) + ":\\";
      if (fs::exists(fs::path(drv), ec)) {
        out_dirs->push_back({drv, drv});
      }
    }
#endif
    return;
  }

  *out_cur_path = target.string();
  fs::path par = target.parent_path();
  if (!par.empty() && par != target) {
    *out_parent_path = par.string();
  } else {
#ifdef _WIN32
    *out_parent_path = "__roots__";
#else
    *out_parent_path = "";
#endif
  }

  for (const auto& entry :
       fs::directory_iterator(target, fs::directory_options::skip_permission_denied, ec)) {
    if (!entry.is_directory(ec)) continue;
    std::string name = entry.path().filename().string();
    if (name.empty() || name[0] == '.') continue;
    out_dirs->push_back({name, entry.path().string()});
  }
  std::sort(out_dirs->begin(), out_dirs->end(),
            [](const DirItem& a, const DirItem& b) { return a.name < b.name; });
  if (out_dirs->size() > 80) out_dirs->resize(80);
}

}  // namespace

std::string BuildFsReadPayload(const std::string& req_id,
                               const std::string& raw_path,
                               const std::string& cwd) {
  std::error_code ec;
  fs::path target = ResolveRequestedFilePath(raw_path, cwd);
  fs::path canonical = fs::weakly_canonical(target, ec);
  if (!ec && !canonical.empty()) target = canonical;

  if (raw_path.empty() || !fs::exists(target, ec)) {
    return "{\"req_id\":\"" + JsonEscape(req_id) + "\",\"ok\":false,\"path\":\"" +
           JsonEscape(target.string()) + "\",\"error\":\"文件不存在或已被移动\"}";
  }
  if (!fs::is_regular_file(target, ec)) {
    return "{\"req_id\":\"" + JsonEscape(req_id) + "\",\"ok\":false,\"path\":\"" +
           JsonEscape(target.string()) + "\",\"error\":\"目标路径不是普通文件\"}";
  }
  auto size_bytes = fs::file_size(target, ec);

  if (!DetectImageMimeType(target).empty()) {
    auto img = BuildImagePreviewData(target, ec ? 0 : size_bytes);
    if (img.ok) {
      std::ostringstream os;
      os << "{\"req_id\":\"" << JsonEscape(req_id) << "\",\"ok\":true,\"path\":\""
         << JsonEscape(target.string()) << "\",\"name\":\""
         << JsonEscape(target.filename().string())
         << "\",\"size_bytes\":" << (ec ? 0 : size_bytes)
         << ",\"truncated\":false,\"is_binary\":true"
         << ",\"mime\":\"" << JsonEscape(img.mime) << "\""
         << ",\"preview_compressed\":" << (img.compressed ? "true" : "false")
         << ",\"content_base64\":\"" << img.base64 << "\""
         << ",\"content\":\"\"}";
      return os.str();
    }
  }

  std::ifstream in(target, std::ios::binary);
  if (!in.is_open()) {
    return "{\"req_id\":\"" + JsonEscape(req_id) + "\",\"ok\":false,\"path\":\"" +
           JsonEscape(target.string()) + "\",\"error\":\"无法读取文件（权限不足）\"}";
  }
  constexpr size_t kMaxBytes = 40 * 1024;
  std::string buf(kMaxBytes, '\0');
  in.read(buf.data(), static_cast<std::streamsize>(kMaxBytes));
  std::streamsize got = in.gcount();
  buf.resize(got > 0 ? static_cast<size_t>(got) : 0);
  bool truncated = !ec && size_bytes > buf.size();

  size_t probe_len = std::min<size_t>(buf.size(), 1024);
  bool is_binary = buf.substr(0, probe_len).find('\0') != std::string::npos;
  std::string content = is_binary ? "" : JsonlMirrorStore::TruncateUtf8Safe(buf, kMaxBytes);

  std::ostringstream os;
  os << "{\"req_id\":\"" << JsonEscape(req_id) << "\",\"ok\":true,\"path\":\""
     << JsonEscape(target.string()) << "\",\"name\":\""
     << JsonEscape(target.filename().string())
     << "\",\"size_bytes\":" << (ec ? buf.size() : size_bytes)
     << ",\"truncated\":" << (truncated ? "true" : "false")
     << ",\"is_binary\":" << (is_binary ? "true" : "false")
     << ",\"content\":\"" << JsonEscape(content) << "\"}";
  return os.str();
}

std::string BuildFsEntriesPayload(const std::string& req_id,
                                  const std::string& raw_path,
                                  bool create_dir) {
  const std::string req_path = Trim(raw_path);
  const std::string home = HomeDir();
  std::error_code ec;
  bool ok = true;
  std::string err_msg;
  fs::path target;
  bool list_win_roots = false;

#ifdef _WIN32
  if (!create_dir && req_path == "__roots__") {
    list_win_roots = true;
  }
#endif

  if (!list_win_roots) {
    if (create_dir) {
      if (req_path.empty() || req_path == "__roots__") {
        ok = false;
        err_msg = "文件夹路径不能为空";
        target = DefaultBrowseDir(home);
      } else {
        fs::path requested = ExpandUserPath(req_path, home);
        if (fs::exists(requested, ec) && !fs::is_directory(requested, ec)) {
          ok = false;
          err_msg = "无法创建文件夹：同名文件已存在";
        } else if (!fs::is_directory(requested, ec)) {
          fs::create_directories(requested, ec);
          if (ec || !fs::is_directory(requested, ec)) {
            ok = false;
            err_msg = "无法创建文件夹";
            if (ec && !ec.message().empty()) err_msg += " (" + ec.message() + ")";
          }
        }
        if (ok) {
          target = requested;
        } else {
          fs::path parent = requested.parent_path();
          target = (!parent.empty() && fs::is_directory(parent, ec)) ? parent
                                                                     : DefaultBrowseDir(home);
        }
      }
    } else {
      target = req_path.empty() ? DefaultBrowseDir(home) : ExpandUserPath(req_path, home);
      if (!fs::is_directory(target, ec)) {
        target = DefaultBrowseDir(home);
      }
    }
    fs::path canon = fs::weakly_canonical(target, ec);
    if (!ec && !canon.empty()) target = canon;
  }

  std::vector<DirItem> dirs;
  std::string cur_path;
  std::string parent_path;
  CollectDirListing(target, list_win_roots, &cur_path, &parent_path, &dirs);

  std::ostringstream os;
  os << "{\"req_id\":\"" << JsonEscape(req_id)
     << "\",\"ok\":" << (ok ? "true" : "false")
     << ",\"error\":\"" << JsonEscape(err_msg)
     << "\",\"os\":\"" << LocalHostOs()
     << "\",\"sep\":\"" << JsonEscape(LocalPathSep())
     << "\",\"home\":\"" << JsonEscape(home)
     << "\",\"path\":\"" << JsonEscape(cur_path)
     << "\",\"parent\":\"" << JsonEscape(parent_path)
     << "\",\"dirs\":[";
  for (size_t i = 0; i < dirs.size(); ++i) {
    if (i > 0) os << ",";
    os << "{\"name\":\"" << JsonEscape(dirs[i].name)
       << "\",\"path\":\"" << JsonEscape(dirs[i].path) << "\"}";
  }
  os << "]}";
  return os.str();
}

}  // namespace agent_pocket
