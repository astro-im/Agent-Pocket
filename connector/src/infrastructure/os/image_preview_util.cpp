#include "infrastructure/os/image_preview_util.hpp"

#include "infrastructure/os/engine_helpers.hpp"
#include "shell_util.hpp"

#include <atomic>
#include <chrono>
#include <fstream>

namespace fs = std::filesystem;

namespace agent_pocket {

namespace {

std::string Base64EncodeBytes(const std::string& data) {
  static constexpr char kTable[] =
      "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
  std::string out;
  out.reserve(((data.size() + 2) / 3) * 4);
  size_t i = 0;
  while (i + 2 < data.size()) {
    uint32_t v = (static_cast<uint32_t>(static_cast<unsigned char>(data[i])) << 16) |
                 (static_cast<uint32_t>(static_cast<unsigned char>(data[i + 1])) << 8) |
                 static_cast<uint32_t>(static_cast<unsigned char>(data[i + 2]));
    out.push_back(kTable[(v >> 18) & 0x3F]);
    out.push_back(kTable[(v >> 12) & 0x3F]);
    out.push_back(kTable[(v >> 6) & 0x3F]);
    out.push_back(kTable[v & 0x3F]);
    i += 3;
  }
  if (i < data.size()) {
    uint32_t v = static_cast<uint32_t>(static_cast<unsigned char>(data[i])) << 16;
    if (i + 1 < data.size()) {
      v |= static_cast<uint32_t>(static_cast<unsigned char>(data[i + 1])) << 8;
    }
    out.push_back(kTable[(v >> 18) & 0x3F]);
    out.push_back(kTable[(v >> 12) & 0x3F]);
    out.push_back(i + 1 < data.size() ? kTable[(v >> 6) & 0x3F] : '=');
    out.push_back('=');
  }
  return out;
}

bool ReadFileExactBytes(const fs::path& p, size_t max_bytes, std::string* out) {
  std::ifstream in(p, std::ios::binary);
  if (!in.is_open()) return false;
  std::string buf(max_bytes, '\0');
  in.read(buf.data(), static_cast<std::streamsize>(max_bytes));
  std::streamsize got = in.gcount();
  buf.resize(got > 0 ? static_cast<size_t>(got) : 0);
  *out = std::move(buf);
  return !out->empty();
}

}  // namespace

std::string DetectImageMimeType(const fs::path& p) {
  std::string ext = p.extension().string();
  for (char& c : ext) {
    if (c >= 'A' && c <= 'Z') c = static_cast<char>(c - 'A' + 'a');
  }
  if (ext == ".png") return "image/png";
  if (ext == ".jpg" || ext == ".jpeg") return "image/jpeg";
  if (ext == ".webp") return "image/webp";
  if (ext == ".gif") return "image/gif";
  if (ext == ".bmp") return "image/bmp";
  return "";
}

ImagePreviewData BuildImagePreviewData(const fs::path& target,
                                       uintmax_t file_size_bytes) {
  ImagePreviewData res;
  std::string image_mime = DetectImageMimeType(target);
  if (image_mime.empty()) return res;

  constexpr size_t kMaxRawImageBytes = 240 * 1024;
  constexpr size_t kMaxPreviewImageBytes = 320 * 1024;
  std::string img_bytes;
  std::string out_mime = image_mime;
  bool compressed = false;

  std::error_code ec;
  if (file_size_bytes > 0 && file_size_bytes <= kMaxRawImageBytes) {
    ReadFileExactBytes(target, kMaxRawImageBytes, &img_bytes);
  } else if (fs::exists("/usr/bin/sips", ec)) {
    static std::atomic<uint64_t> tmp_seq{0};
    const auto now_ms = std::chrono::duration_cast<std::chrono::milliseconds>(
                            std::chrono::system_clock::now().time_since_epoch())
                            .count();
    const uint64_t seq = ++tmp_seq;
    fs::path tmp_jpg = fs::temp_directory_path(ec) /
                       ("ap_img_prev_" + std::to_string(now_ms) + "_" +
                        std::to_string(seq) + ".jpg");
    if (!ec) {
      static constexpr struct {
        int max_dim;
        int quality;
      } kSteps[] = {{1280, 72}, {960, 58}, {720, 48}, {560, 40}};
      for (const auto& step : kSteps) {
        std::error_code rm_prev_ec;
        fs::remove(tmp_jpg, rm_prev_ec);
        std::string cmd = "/usr/bin/sips -Z " + std::to_string(step.max_dim) +
                          " -s format jpeg -s formatOptions " +
                          std::to_string(step.quality) + " " +
                          ShellQuote(target.string()) + " --out " +
                          ShellQuote(tmp_jpg.string()) + " >/dev/null 2>&1";
        auto exec_res = RunCommand(cmd, "", 5000);
        if (exec_res.exit_code != 0) continue;
        std::error_code sz_ec;
        auto tmp_sz = fs::file_size(tmp_jpg, sz_ec);
        if (!sz_ec && tmp_sz > 0 && tmp_sz <= kMaxPreviewImageBytes &&
            ReadFileExactBytes(tmp_jpg, kMaxPreviewImageBytes, &img_bytes)) {
          compressed = true;
          out_mime = "image/jpeg";
          break;
        }
      }
      std::error_code rm_ec;
      fs::remove(tmp_jpg, rm_ec);
    }
  }

  if (img_bytes.empty()) return res;
  res.ok = true;
  res.compressed = compressed;
  res.mime = std::move(out_mime);
  res.base64 = Base64EncodeBytes(img_bytes);
  return res;
}

}  // namespace agent_pocket
