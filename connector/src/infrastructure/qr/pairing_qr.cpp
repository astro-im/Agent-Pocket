#include "infrastructure/qr/pairing_qr.hpp"

#include "infrastructure/qr/qr_encoder.hpp"
#include "shell_util.hpp"

#include <cctype>
#include <chrono>
#include <cstddef>
#include <cstdint>
#include <filesystem>
#include <fstream>
#include <sstream>

namespace fs = std::filesystem;

namespace agent_pocket {
namespace {

std::string ToUpperAscii(std::string s) {
  for (char& ch : s) {
    ch = static_cast<char>(std::toupper(static_cast<unsigned char>(ch)));
  }
  return s;
}

int64_t CurrentEpochSec() {
  return std::chrono::duration_cast<std::chrono::seconds>(
             std::chrono::system_clock::now().time_since_epoch())
      .count();
}

int64_t ExtractJsonInt64(const std::string& json, const std::string& key) {
  std::string pat = "\"" + key + "\"";
  size_t pos = json.find(pat);
  if (pos == std::string::npos) return 0;
  pos = json.find(':', pos + pat.size());
  if (pos == std::string::npos) return 0;
  ++pos;
  while (pos < json.size() && std::isspace(static_cast<unsigned char>(json[pos]))) ++pos;
  int64_t val = 0;
  bool any = false;
  while (pos < json.size() && std::isdigit(static_cast<unsigned char>(json[pos]))) {
    val = val * 10 + (json[pos] - '0');
    any = true;
    ++pos;
  }
  return any ? val : 0;
}

void WriteAtomicRestricted(const std::string& target_path, const std::string& content) {
  std::string tmp_path = target_path + ".tmp";
  {
    std::ofstream out(tmp_path, std::ios::binary | std::ios::trunc);
    if (!out.is_open()) return;
    out << content;
  }
  RestrictPermissions(tmp_path, false);
  std::error_code ec;
  fs::rename(tmp_path, target_path, ec);
  if (ec) {
    fs::remove(target_path, ec);
    fs::rename(tmp_path, target_path, ec);
  }
  RestrictPermissions(target_path, false);
}

}  // namespace

std::string BuildPairingQrUri(const PairingCode& pair) {
  return "AGENTPOCKET://PAIR/" + ToUpperAscii(pair.Formatted());
}

std::string RenderPairingQrTerminal(const PairingCode& pair, const std::string& indent) {
  auto qr = EncodeQrCode(BuildPairingQrUri(pair));
  return RenderQrTerminalUtf8(qr, indent, 2);
}

void WritePairingQrFiles(const std::string& state_dir, const PairingCode& pair) {
  if (state_dir.empty() || pair.endpoint_short_id.empty() || pair.one_time_code.empty()) return;
  std::error_code ec;
  fs::create_directories(state_dir, ec);

  std::string uri = BuildPairingQrUri(pair);
  std::ostringstream js;
  js << "{\n"
     << "  \"endpoint_short_id\": \"" << JsonEscape(pair.endpoint_short_id) << "\",\n"
     << "  \"one_time_code\": \"" << JsonEscape(pair.one_time_code) << "\",\n"
     << "  \"formatted\": \"" << JsonEscape(ToUpperAscii(pair.Formatted())) << "\",\n"
     << "  \"uri\": \"" << JsonEscape(uri) << "\",\n"
     << "  \"expires_at_sec\": " << pair.expires_at_sec << "\n"
     << "}\n";
  WriteAtomicRestricted(state_dir + "/pairing.json", js.str());

  auto qr = EncodeQrCode(uri);
  if (qr.size > 0) {
    const int quiet = 4;
    const int scale = 8;
    const int dim = (qr.size + quiet * 2) * scale;
    std::ostringstream svg;
    svg << "<svg xmlns=\"http://www.w3.org/2000/svg\" viewBox=\"0 0 " << dim << " " << dim
        << "\" width=\"" << dim << "\" height=\"" << dim << "\" shape-rendering=\"crispEdges\">\n"
        << "<rect width=\"100%\" height=\"100%\" fill=\"#ffffff\"/>\n"
        << "<path fill=\"#000000\" d=\"";
    for (int r = 0; r < qr.size; ++r) {
      for (int c = 0; c < qr.size; ++c) {
        if (qr.At(r, c)) {
          svg << "M" << ((c + quiet) * scale) << "," << ((r + quiet) * scale)
              << "h" << scale << "v" << scale << "h-" << scale << "z";
        }
      }
    }
    svg << "\"/>\n</svg>\n";
    WriteAtomicRestricted(state_dir + "/pairing_qr.svg", svg.str());
  }
}

void RemovePairingQrFiles(const std::string& state_dir) {
  if (state_dir.empty()) return;
  std::error_code ec;
  fs::remove(state_dir + "/pairing.json", ec);
  fs::remove(state_dir + "/pairing_qr.svg", ec);
}

bool TryLoadActivePairingCode(const std::string& state_dir, PairingCode* out_pair) {
  if (!out_pair || state_dir.empty()) return false;
  std::string path = state_dir + "/pairing.json";
  std::ifstream in(path);
  if (!in.is_open()) return false;
  std::ostringstream ss;
  ss << in.rdbuf();
  std::string json = ss.str();
  std::string uid = ExtractJsonStringField(json, "endpoint_short_id");
  std::string code = ExtractJsonStringField(json, "one_time_code");
  int64_t exp = ExtractJsonInt64(json, "expires_at_sec");
  if (uid.empty() || code.empty() || exp <= CurrentEpochSec()) return false;
  out_pair->endpoint_short_id = uid;
  out_pair->one_time_code = code;
  out_pair->expires_at_sec = exp;
  return true;
}

}  // namespace agent_pocket
