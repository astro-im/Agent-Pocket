#pragma once

#include "relay_client.hpp"
#include "tools.hpp"

#include <cstdint>
#include <functional>
#include <string>
#include <vector>

namespace agent_pocket {

// Port for downloading an incoming private-chat attachment to a local path.
using MediaDownloadFn = std::function<bool(const std::string& peer,
                                           const std::string& conversation_id,
                                           const std::string& sender_id,
                                           const std::string& client_msg_id,
                                           bool thumbnail,
                                           const std::string& destination_path,
                                           int64_t timeout_ms,
                                           std::string* err)>;

struct AttachmentSpec {
  std::string kind;             // "image" | "video" | "file"
  std::string client_msg_id;
  std::string sender_id;
  std::string conversation_id;
  std::string peer;
  std::string name;
  std::string mime;
  int64_t size = 0;
  int64_t width = 0;
  int64_t height = 0;
  int64_t duration_ms = 0;
  // Ordinary chat attachment fields (FILE/prepareUpload + CONTACT/send FILE_MESSAGE).
  std::string file_url;
  std::string server_msg_id;
  int64_t conversation_seq = 0;
  std::string media_role;       // default "fileUrl"

  bool HasChatAttachmentRef() const {
    return !file_url.empty() && !server_msg_id.empty() && conversation_seq > 0;
  }
};

struct ChatAttachmentDownloadRef {
  std::string server_msg_id;
  int64_t conversation_seq = 0;
  std::string media_role;
  std::string file_url;
};

// Encodes/decodes a chat_att_v1 token carried over MediaDownloadFn::client_msg_id.
std::string EncodeChatAttachmentRef(const ChatAttachmentDownloadRef& ref);
bool DecodeChatAttachmentRef(const std::string& token, ChatAttachmentDownloadRef* out);

struct ResolvedAttachment {
  AttachmentSpec spec;
  std::string local_path;
  bool ok = false;
  std::string error;
};

struct AttachmentResolveResult {
  bool has_attachments = false;
  std::vector<ResolvedAttachment> items;
  std::vector<std::string> local_paths;
  std::vector<std::string> image_paths;
  int succeeded = 0;
  int failed = 0;
  std::string first_error;
};

// Parses optional `attachments[]` from an incoming CUSTOM JSON payload.
std::vector<AttachmentSpec> ParseAttachmentsJson(const std::string& custom_data_json);

// Sanitizes a user-supplied filename to prevent path traversal and invalid path chars.
std::string SanitizeAttachmentFilename(const std::string& raw_name,
                                       const std::string& mime,
                                       const std::string& kind);

// Resolves & downloads all attachments into `<state_dir>/attachments/` (defaults to
// `~/.agent-pocket/attachments/`).
AttachmentResolveResult ResolveIncomingAttachments(const std::string& state_dir,
                                                   const std::string& self_endpoint_uid,
                                                   const IncomingCustomEvent& ev,
                                                   const MediaDownloadFn& download_fn,
                                                   int64_t timeout_ms = 120000);

// Formats the effective user prompt with downloaded local attachment paths.
// Supplies a default prompt when user sent attachments with an empty text prompt.
std::string FormatPromptWithAttachments(const std::string& prompt,
                                        const AttachmentResolveResult& resolved);

// High-level turn helper: resolves attachments if present, updates prompt & options.image_paths.
// Returns false only when attachments were present and ALL downloads failed.
bool PrepareTurnPromptWithAttachments(const std::string& state_dir,
                                      const std::string& self_endpoint_uid,
                                      const IncomingCustomEvent& ev,
                                      const MediaDownloadFn& download_fn,
                                      std::string* prompt_io,
                                      SessionOptions* options_io,
                                      std::string* error_message_out,
                                      std::string* fix_hint_out);

// Offline self-test exercising attachment parsing, filename sanitization, prompt formatting,
// and offline error handling.
bool RunAttachmentResolverSelfTest(std::string* err_out);

}  // namespace agent_pocket
