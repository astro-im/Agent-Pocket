#pragma once

#include <cstdint>
#include <filesystem>
#include <string>

namespace agent_pocket {

struct ImagePreviewData {
  bool ok = false;
  bool compressed = false;
  std::string mime;
  std::string base64;
};

// Detects an inline-previewable image MIME type from file extension, or "" if not an image.
std::string DetectImageMimeType(const std::filesystem::path& p);

// Reads an image file for inline remote preview, applying adaptive resizing on macOS
// when larger than 240 KB so the encoded payload fits safely over IM transport.
ImagePreviewData BuildImagePreviewData(const std::filesystem::path& target,
                                       uintmax_t file_size_bytes);

}  // namespace agent_pocket
