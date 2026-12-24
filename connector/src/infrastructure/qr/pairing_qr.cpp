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

std::string BuildPairingHtmlPage(const PairingCode& pair, const std::string& svg) {
  std::string code = ToUpperAscii(pair.Formatted());
  std::ostringstream html;
  html << "<!DOCTYPE html><html lang=\"zh-CN\"><head><meta charset=\"UTF-8\">"
       << "<meta name=\"viewport\" content=\"width=device-width,initial-scale=1\">"
       << "<title>语兜 Agent-Pocket · 扫码连接电脑</title>"
       << "<style>"
       << "body{margin:0;min-height:100vh;display:flex;align-items:center;justify-content:center;"
       << "background:#0B0D12;color:#F3F4F6;font-family:-apple-system,BlinkMacSystemFont,'Segoe UI',sans-serif;}"
       << ".card{background:#151923;border:1px solid #262C3A;border-radius:22px;padding:30px 28px;"
       << "max-width:360px;width:90%;text-align:center;box-shadow:0 20px 50px rgba(0,0,0,.45);}"
       << "h1{margin:0 0 6px;font-size:20px;font-weight:700;}"
       << ".sub{margin:0 0 20px;font-size:13px;color:#9CA3AF;line-height:1.5;}"
       << ".qr{display:inline-block;padding:12px;background:#FFF;border-radius:18px;box-shadow:0 8px 24px rgba(0,0,0,.25);}"
       << ".qr svg{display:block;width:228px;height:228px;}"
       << ".code-box{margin-top:18px;padding:11px 14px;background:#0F1219;border:1px solid #2A3142;"
       << "border-radius:12px;display:flex;align-items:center;justify-content:space-between;gap:10px;}"
       << ".code{font-family:Menlo,Consolas,monospace;font-size:15px;font-weight:700;letter-spacing:.6px;color:#E5E7EB;}"
       << "button{background:#3B82F6;color:#FFF;border:0;border-radius:8px;padding:6px 12px;"
       << "font-size:12.5px;font-weight:600;cursor:pointer;}"
       << "button:active{transform:scale(.97);}"
       << ".foot{margin-top:14px;font-size:12px;color:#6B7280;}"
       << "</style></head><body><div class=\"card\">"
       << "<h1>扫码连接这台电脑</h1>"
       << "<p class=\"sub\">打开手机或 iPad 上的「语兜」App，点击「扫码连接」对准下方二维码即可自动绑定。</p>"
       << "<div class=\"qr\">" << svg << "</div>"
       << "<div class=\"code-box\"><span class=\"code\" id=\"pc\">" << JsonEscape(code) << "</span>"
       << "<button onclick=\"copyCode(this)\">复制</button></div>"
       << "<div class=\"foot\">一次性配对码 10 分钟内有效 · 连续输错 3 次自动换新</div>"
       << "</div><script>"
       << "function copyCode(btn){var s=document.getElementById('pc').textContent;"
       << "var ok=function(){btn.textContent='已复制';setTimeout(function(){btn.textContent='复制'},1500)};"
       << "var fb=function(){var t=document.createElement('textarea');t.value=s;t.style.position='fixed';"
       << "t.style.opacity='0';document.body.appendChild(t);t.select();try{if(document.execCommand('copy'))ok()}catch(e){}"
       << "document.body.removeChild(t)};"
       << "if(navigator.clipboard&&window.isSecureContext){navigator.clipboard.writeText(s).then(ok).catch(fb)}else{fb()}}"
       << "</script></body></html>\n";
  return html.str();
}

}  // namespace

std::string BuildPairingQrUri(const PairingCode& pair) {
  return "AGENTPOCKET://PAIR/" + ToUpperAscii(pair.Formatted());
}

std::string RenderPairingQrTerminal(const PairingCode& pair, const std::string& indent) {
  auto qr = EncodeQrCode(BuildPairingQrUri(pair));
  return RenderQrTerminalUtf8(qr, indent, 2);
}

std::string RenderPairingQrSvg(const PairingCode& pair) {
  auto qr = EncodeQrCode(BuildPairingQrUri(pair));
  return RenderQrSvg(qr, 8, 3);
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

  std::string svg = RenderPairingQrSvg(pair);
  if (!svg.empty()) {
    WriteAtomicRestricted(state_dir + "/pair-qr.html", BuildPairingHtmlPage(pair, svg));
  }
}

void RemovePairingQrFiles(const std::string& state_dir) {
  if (state_dir.empty()) return;
  std::error_code ec;
  fs::remove(state_dir + "/pairing.json", ec);
  fs::remove(state_dir + "/pair-qr.html", ec);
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
