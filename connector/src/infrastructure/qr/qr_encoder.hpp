#pragma once

#include <cstddef>
#include <cstdint>
#include <string>
#include <vector>

namespace agent_pocket {

struct QrMatrix {
  int size = 0;
  std::vector<uint8_t> modules;  // 1 = dark, 0 = light (row-major: r * size + c)

  bool At(int r, int c) const {
    if (r < 0 || c < 0 || r >= size || c >= size) return false;
    return modules[static_cast<size_t>(r * size + c)] != 0;
  }
};

// Encodes text (up to ~100 bytes; automatic Alphanumeric or Byte mode, ECC Level M/L,
// ISO/IEC 18004 Versions 1..6) into a QR matrix. Returns size == 0 if input is empty or too long.
QrMatrix EncodeQrCode(const std::string& text);

// Renders a QR matrix as compact UTF-8 Unicode half-blocks (█, ▀, ▄, space) for terminals.
std::string RenderQrTerminalUtf8(const QrMatrix& qr,
                                 const std::string& indent = "    ",
                                 int quiet_zone = 2);

}  // namespace agent_pocket
