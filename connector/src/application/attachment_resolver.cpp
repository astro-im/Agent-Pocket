#include "application/attachment_resolver.hpp"

#include "infrastructure/storage/json_sqlite_helpers.hpp"
#include "shell_util.hpp"

#include <algorithm>
#include <cctype>
#include <chrono>
#include <filesystem>
#include <fstream>
#include <sstream>

namespace fs = std::filesystem;

namespace agent_pocket {

namespace {

std::string ToLowerAscii(std::string s) {
  for (char& c : s) {
    c = static_cast<char>(std::tolower(static_cast<unsigned char>(c)));
  }
  return s;
}

std::string InferKind(const std::string& raw_kind, const std::string& mime) {
  std::string k = ToLowerAscii(Trim(raw_kind));
  if (k == "image" || k == "video" || k == "file") return k;
  std::string m = ToLowerAscii(Trim(mime));
  if (m.rfind("image/", 0) == 0) return "image";
  if (m.rfind("video/", 0) == 0) return "video";
  return "file";
}

std::string DefaultExtFor(const std::string& mime, const std::string& kind) {
  std::string m = ToLowerAscii(Trim(mime));
  if (m == "image/jpeg" || m == "image/jpg") return ".jpg";
  if (m == "image/png") return ".png";
  if (m == "image/webp") return ".webp";
  if (m == "image/gif") return ".gif";
  if (m == "image/heic" || m == "image/heif") return ".heic";
  if (m == "video/mp4") return ".mp4";
  if (m == "video/quicktime") return ".mov";
  if (m == "video/webm") return ".webm";
  if (m == "application/pdf") return ".pdf";
  if (kind == "image") return ".jpg";
  if (kind == "video") return ".mp4";
  return ".bin";
}

std::string SanitizeToken(const std::string& raw, size_t max_len) {
  std::string out;
  out.reserve(std::min(raw.size(), max_len));
  for (unsigned char c : raw) {
    if (out.size() >= max_len) break;
    if (std::isalnum(c) || c == '-' || c == '_') out.push_back(static_cast<char>(c));
  }
  return out;
}

std::string BuildSafeDestPath(const std::string& dir,
                              const AttachmentSpec& spec,
                              size_t index) {
  auto now_ms = std::chrono::duration_cast<std::chrono::milliseconds>(
                    std::chrono::system_clock::now().time_since_epoch())
                    .count();
  std::string safe_name = SanitizeAttachmentFilename(spec.name, spec.mime, spec.kind);
  std::string msg_tag = SanitizeToken(
      spec.client_msg_id.empty() ? spec.server_msg_id : spec.client_msg_id, 24);
  if (msg_tag.empty()) msg_tag = "att";
  std::string filename =
      std::to_string(now_ms) + "_" + msg_tag + "_" + std::to_string(index) + "_" + safe_name;

  fs::path base_dir = fs::path(dir).lexically_normal();
  fs::path candidate = (base_dir / filename).lexically_normal();
  if (candidate.parent_path() != base_dir) {
    candidate = base_dir / (std::to_string(now_ms) + "_" + std::to_string(index) +
                            DefaultExtFor(spec.mime, spec.kind));
  }
  return candidate.string();
}

std::string KindLabelZh(const std::string& kind) {
  if (kind == "image") return "图片";
  if (kind == "video") return "视频";
  return "文件";
}

constexpr const char* kChatAttRefPrefix = "chat_att_v1:";

}  // namespace

std::string EncodeChatAttachmentRef(const ChatAttachmentDownloadRef& ref) {
  nlohmann::json j = {
      {"server_msg_id", ref.server_msg_id},
      {"conversation_seq", ref.conversation_seq},
      {"media_role", ref.media_role.empty() ? "fileUrl" : ref.media_role},
      {"file_url", ref.file_url},
  };
  return std::string(kChatAttRefPrefix) + j.dump();
}

bool DecodeChatAttachmentRef(const std::string& token, ChatAttachmentDownloadRef* out) {
  const std::string prefix(kChatAttRefPrefix);
  if (token.rfind(prefix, 0) != 0) return false;
  nlohmann::json j;
  if (!ParseJsonText(token.substr(prefix.size()), &j) || !j.is_object()) return false;
  ChatAttachmentDownloadRef parsed;
  parsed.server_msg_id = Trim(JsonString(j, "server_msg_id"));
  parsed.conversation_seq = JsonInt64(j, "conversation_seq", 0);
  parsed.media_role = Trim(JsonString(j, "media_role"));
  if (parsed.media_role.empty()) parsed.media_role = "fileUrl";
  parsed.file_url = Trim(JsonString(j, "file_url"));
  if (parsed.server_msg_id.empty() || parsed.conversation_seq <= 0 || parsed.file_url.empty()) {
    return false;
  }
  if (out) *out = std::move(parsed);
  return true;
}

std::vector<AttachmentSpec> ParseAttachmentsJson(const std::string& custom_data_json) {
  std::vector<AttachmentSpec> out;
  nlohmann::json root;
  if (!ParseJsonText(custom_data_json, &root) || !root.is_object()) return out;

  const nlohmann::json* arr = nullptr;
  if (root.contains("attachments") && root["attachments"].is_array()) {
    arr = &root["attachments"];
  } else if (root.contains("payload") && root["payload"].is_object() &&
             root["payload"].contains("attachments") &&
             root["payload"]["attachments"].is_array()) {
    arr = &root["payload"]["attachments"];
  }
  if (!arr) return out;

  for (const auto& item : *arr) {
    if (!item.is_object()) continue;
    AttachmentSpec spec;
    spec.mime = JsonString(item, "mime");
    if (spec.mime.empty()) spec.mime = JsonString(item, "mime_type");
    spec.kind = InferKind(JsonString(item, "kind"), spec.mime);
    spec.client_msg_id = Trim(JsonString(item, "client_msg_id"));
    spec.sender_id = Trim(JsonString(item, "sender_id"));
    spec.conversation_id = Trim(JsonString(item, "conversation_id"));
    spec.peer = Trim(JsonString(item, "peer"));
    spec.name = Trim(JsonString(item, "name"));
    if (spec.name.empty()) spec.name = Trim(JsonString(item, "display_name"));
    spec.size = JsonInt64(item, "size", 0);
    spec.width = JsonInt64(item, "width", 0);
    spec.height = JsonInt64(item, "height", 0);
    spec.duration_ms = JsonInt64(item, "duration_ms", 0);
    spec.file_url = Trim(JsonString(item, "file_url"));
    spec.server_msg_id = Trim(JsonString(item, "server_msg_id"));
    spec.conversation_seq = JsonInt64(item, "conversation_seq", 0);
    spec.media_role = Trim(JsonString(item, "media_role"));
    if (spec.media_role.empty() && !spec.file_url.empty()) spec.media_role = "fileUrl";
    out.push_back(std::move(spec));
  }
  return out;
}

std::string SanitizeAttachmentFilename(const std::string& raw_name,
                                       const std::string& mime,
                                       const std::string& kind) {
  // Strip any Unix or Windows directory prefix first.
  size_t slash = raw_name.find_last_of("/\\");
  std::string leaf = (slash == std::string::npos) ? raw_name : raw_name.substr(slash + 1);

  std::string clean;
  clean.reserve(leaf.size());
  for (unsigned char c : leaf) {
    if (c < 0x20 || c == 0x7f) continue;
    if (c == '/' || c == '\\' || c == ':' || c == '*' || c == '?' ||
        c == '"' || c == '<' || c == '>' || c == '|') {
      clean.push_back('_');
      continue;
    }
    clean.push_back(static_cast<char>(c));
  }

  // Collapse repeated dots and strip leading/trailing dots/spaces.
  while (clean.find("..") != std::string::npos) {
    clean.replace(clean.find(".."), 2, "_");
  }
  clean = Trim(clean);
  while (!clean.empty() && (clean.front() == '.' || clean.front() == '_')) {
    clean.erase(clean.begin());
  }
  while (!clean.empty() && clean.back() == '.') {
    clean.pop_back();
  }

  std::string ext;
  std::string stem = clean;
  size_t dot = clean.rfind('.');
  if (dot != std::string::npos && dot > 0 && dot + 1 < clean.size() &&
      clean.size() - dot <= 10) {
    ext = clean.substr(dot);
    stem = clean.substr(0, dot);
  }
  if (stem.empty()) {
    stem = (kind == "image") ? "image" : (kind == "video" ? "video" : "attachment");
  }
  if (stem.size() > 80) {
    size_t cut = 80;
    while (cut > 0 && (static_cast<unsigned char>(stem[cut]) & 0xC0) == 0x80) --cut;
    stem.resize(cut);
  }
  if (ext.empty()) ext = DefaultExtFor(mime, kind);
  return stem + ext;
}

AttachmentResolveResult ResolveIncomingAttachments(const std::string& state_dir,
                                                   const std::string& self_endpoint_uid,
                                                   const IncomingCustomEvent& ev,
                                                   const MediaDownloadFn& download_fn,
                                                   int64_t timeout_ms) {
  AttachmentResolveResult res;
  auto specs = ParseAttachmentsJson(ev.custom_data);
  if (specs.empty()) return res;
  res.has_attachments = true;

  std::string base = state_dir.empty() ? (HomeDir() + "/.agent-pocket") : state_dir;
  std::string att_dir = base + "/attachments";
  std::error_code ec;
  fs::create_directories(att_dir, ec);
  RestrictPermissions(att_dir, true);

  for (size_t i = 0; i < specs.size(); ++i) {
    ResolvedAttachment item;
    item.spec = specs[i];
    std::string sender = item.spec.sender_id.empty() ? ev.sender_user_id : item.spec.sender_id;
    std::string peer = item.spec.peer;
    if (peer.empty() || (!self_endpoint_uid.empty() && peer == self_endpoint_uid)) {
      peer = !ev.sender_user_id.empty() ? ev.sender_user_id : sender;
    }
    std::string conv_id =
        item.spec.conversation_id.empty() ? ev.conversation_id : item.spec.conversation_id;

    const bool has_chat_ref = item.spec.HasChatAttachmentRef();
    if (!has_chat_ref && item.spec.client_msg_id.empty()) {
      item.error = "附件缺少下载标识（file_url/server_msg_id 或 client_msg_id）";
    } else if (!download_fn) {
      item.error = "当前连接器未启用多媒体下载通道";
    } else if (conv_id.empty()) {
      item.error = "附件缺少 conversation_id（请确认 App 端已透传会话 ID）";
    } else {
      item.local_path = BuildSafeDestPath(att_dir, item.spec, i);
      std::string dl_key = item.spec.client_msg_id;
      if (has_chat_ref) {
        dl_key = EncodeChatAttachmentRef(ChatAttachmentDownloadRef{
            item.spec.server_msg_id,
            item.spec.conversation_seq,
            item.spec.media_role.empty() ? "fileUrl" : item.spec.media_role,
            item.spec.file_url,
        });
      }
      std::string dl_err;
      item.ok = download_fn(peer, conv_id, sender, dl_key, false,
                            item.local_path, timeout_ms, &dl_err);
      if (!item.ok) item.error = dl_err.empty() ? "下载附件失败" : dl_err;
    }

    if (item.ok) {
      ++res.succeeded;
      res.local_paths.push_back(item.local_path);
      if (item.spec.kind == "image") res.image_paths.push_back(item.local_path);
    } else {
      ++res.failed;
      if (res.first_error.empty()) res.first_error = item.error;
    }
    res.items.push_back(std::move(item));
  }
  return res;
}

std::string FormatPromptWithAttachments(const std::string& prompt,
                                        const AttachmentResolveResult& resolved) {
  if (!resolved.has_attachments || resolved.succeeded == 0) return prompt;
  std::string base = Trim(prompt);
  if (base.empty()) base = "请查看我发送的附件";

  std::ostringstream os;
  os << base << "\n\n[附件]";
  for (const auto& item : resolved.items) {
    if (!item.ok || item.local_path.empty()) continue;
    std::string display = item.spec.name.empty()
                              ? fs::path(item.local_path).filename().string()
                              : SanitizeAttachmentFilename(item.spec.name, item.spec.mime, item.spec.kind);
    os << "\n- " << KindLabelZh(item.spec.kind) << " (" << display << "): " << item.local_path;
  }
  return os.str();
}

bool PrepareTurnPromptWithAttachments(const std::string& state_dir,
                                      const std::string& self_endpoint_uid,
                                      const IncomingCustomEvent& ev,
                                      const MediaDownloadFn& download_fn,
                                      std::string* prompt_io,
                                      SessionOptions* options_io,
                                      std::string* error_message_out,
                                      std::string* fix_hint_out) {
  if (!prompt_io) return true;
  auto resolved = ResolveIncomingAttachments(state_dir, self_endpoint_uid, ev, download_fn);
  if (!resolved.has_attachments) return true;

  if (resolved.succeeded == 0) {
    if (error_message_out) {
      *error_message_out = "附件下载失败（共 " + std::to_string(resolved.failed) + " 个）：" +
                           (resolved.first_error.empty() ? "未知错误" : resolved.first_error);
    }
    if (fix_hint_out) {
      *fix_hint_out = "请检查手机与电脑网络连接后重试发送，如持续失败请升级电脑端与 App 至最新版本";
    }
    return false;
  }

  *prompt_io = FormatPromptWithAttachments(*prompt_io, resolved);
  if (options_io && !resolved.image_paths.empty()) {
    options_io->image_paths.insert(options_io->image_paths.end(),
                                   resolved.image_paths.begin(),
                                   resolved.image_paths.end());
  }
  return true;
}

bool RunAttachmentResolverSelfTest(std::string* err_out) {
  // 1. Path traversal sanitization
  std::string safe = SanitizeAttachmentFilename("../../etc/passwd", "image/png", "image");
  if (safe.find("..") != std::string::npos || safe.find('/') != std::string::npos ||
      safe.find('\\') != std::string::npos || safe != "passwd.png") {
    if (err_out) *err_out = "filename sanitization failed: " + safe;
    return false;
  }

  // 2. Uninitialized RelayClient media downloads must fail safely without crashing
  RelayClient uninit;
  std::string dl_err;
  if (uninit.DownloadPrivateMedia("u1", "c1", "u1", "m1", false, "/tmp/unused.jpg", 1000, &dl_err) ||
      dl_err.empty()) {
    if (err_out) *err_out = "uninitialized DownloadPrivateMedia check failed";
    return false;
  }
  dl_err.clear();
  if (uninit.DownloadChatAttachment("c1", "srv_1", 12, "fileUrl", "https://example.com/a.png",
                                    "/tmp/unused.png", 1000, &dl_err) ||
      dl_err.empty()) {
    if (err_out) *err_out = "uninitialized DownloadChatAttachment check failed";
    return false;
  }

  // 3. Parse + mock download + empty prompt fallback + image_paths population
  std::string tmp_state = "/tmp/agent-pocket-selftest-att";
  std::error_code ec;
  fs::remove_all(tmp_state, ec);
  IncomingCustomEvent ev;
  ev.sender_user_id = "phone_owner";
  ev.conversation_id = "conv_fallback";
  ev.custom_data =
      R"({"v":1,"kind":"task.submit","attachments":[{"kind":"image","client_msg_id":"cm_1","name":"../shot.png","mime":"image/png","peer":"104829"}]})";

  std::string captured_peer, captured_conv, captured_sender;
  std::string prompt;
  SessionOptions opts;
  std::string emsg, hint;
  bool ok = PrepareTurnPromptWithAttachments(
      tmp_state, "104829", ev,
      [&](const std::string& peer, const std::string& conv, const std::string& sender,
          const std::string& /*mid*/, bool /*thumb*/, const std::string& dest,
          int64_t /*timeout*/, std::string* /*e*/) {
        captured_peer = peer;
        captured_conv = conv;
        captured_sender = sender;
        std::ofstream f(dest);
        f << "png";
        return true;
      },
      &prompt, &opts, &emsg, &hint);
  fs::remove_all(tmp_state, ec);
  if (!ok || captured_peer != "phone_owner" || captured_conv != "conv_fallback" ||
      captured_sender != "phone_owner" || prompt.find("请查看我发送的附件") == std::string::npos ||
      prompt.find("[附件]") == std::string::npos || opts.image_paths.size() != 1) {
    if (err_out) *err_out = "mock attachment resolve failed";
    return false;
  }

  // 4. All downloads failed -> must return false with clear Chinese error
  std::string fail_prompt;
  SessionOptions fail_opts;
  bool fail_ok = PrepareTurnPromptWithAttachments(
      tmp_state, "104829", ev, nullptr, &fail_prompt, &fail_opts, &emsg, &hint);
  fs::remove_all(tmp_state, ec);
  if (fail_ok || emsg.find("附件下载失败") == std::string::npos) {
    if (err_out) *err_out = "attachment failure path check failed";
    return false;
  }

  // 5. Ordinary chat attachment (file_url + server_msg_id + conversation_seq) roundtrip
  IncomingCustomEvent chat_ev;
  chat_ev.sender_user_id = "phone_owner";
  chat_ev.conversation_id = "conv_oss_1";
  chat_ev.custom_data =
      R"({"v":1,"kind":"task.submit","attachments":[{"kind":"image","client_msg_id":"pm_9","name":"pic.png","mime":"image/png","file_url":"https://oss.example.com/a.png","server_msg_id":"srv_42","conversation_seq":7,"media_role":"fileUrl"}]})";
  std::string captured_dl_key;
  std::string chat_prompt;
  SessionOptions chat_opts;
  bool chat_ok = PrepareTurnPromptWithAttachments(
      tmp_state, "104829", chat_ev,
      [&](const std::string& /*peer*/, const std::string& /*conv*/, const std::string& /*sender*/,
          const std::string& dl_key, bool /*thumb*/, const std::string& dest,
          int64_t /*timeout*/, std::string* /*e*/) {
        captured_dl_key = dl_key;
        std::ofstream f(dest);
        f << "png";
        return true;
      },
      &chat_prompt, &chat_opts, &emsg, &hint);
  fs::remove_all(tmp_state, ec);
  ChatAttachmentDownloadRef decoded;
  if (!chat_ok || !DecodeChatAttachmentRef(captured_dl_key, &decoded) ||
      decoded.server_msg_id != "srv_42" || decoded.conversation_seq != 7 ||
      decoded.media_role != "fileUrl" || decoded.file_url != "https://oss.example.com/a.png") {
    if (err_out) *err_out = "chat attachment ref roundtrip check failed";
    return false;
  }
  return true;
}

}  // namespace agent_pocket
