#include "infrastructure/qr/qr_encoder.hpp"

#include <algorithm>
#include <array>
#include <cstddef>
#include <cstdint>
#include <cstdlib>
#include <limits>
#include <sstream>

namespace agent_pocket {
namespace {

struct VersionSpec {
  int version;
  int total_data_cw;
  int ecc_per_block;
  int num_blocks;
  int align_coord;  // 0 for V1, otherwise second alignment coordinate [6, align_coord]
};

// ISO/IEC 18004 ECC Level M table for Versions 1..6
constexpr VersionSpec kSpecsM[] = {
    {1, 16, 10, 1, 0},  {2, 28, 16, 1, 18}, {3, 44, 26, 1, 22},
    {4, 64, 18, 2, 26}, {5, 86, 24, 2, 30}, {6, 108, 16, 4, 34},
};

int AlphaValue(char ch) {
  if (ch >= '0' && ch <= '9') return ch - '0';
  if (ch >= 'A' && ch <= 'Z') return 10 + (ch - 'A');
  static constexpr char kExtra[] = " $%*+-./:";
  for (int i = 0; i < 9; ++i) {
    if (kExtra[i] == ch) return 36 + i;
  }
  return -1;
}

bool IsAlphanumeric(const std::string& s) {
  for (char c : s) {
    if (AlphaValue(c) < 0) return false;
  }
  return true;
}

void AppendBits(std::vector<uint8_t>& bits, uint32_t val, int len) {
  for (int i = len - 1; i >= 0; --i) {
    bits.push_back(static_cast<uint8_t>((val >> i) & 1U));
  }
}

uint8_t GfMul(uint8_t x, uint8_t y) {
  uint8_t z = 0;
  for (int i = 7; i >= 0; --i) {
    z = static_cast<uint8_t>((z << 1) ^ ((z >> 7) * 0x1DU));
    z ^= static_cast<uint8_t>(((y >> i) & 1U) * x);
  }
  return z;
}

std::vector<uint8_t> ReedSolomonDivisor(int degree) {
  std::vector<uint8_t> res(static_cast<size_t>(degree), 0);
  res.back() = 1;
  uint8_t root = 1;
  for (int i = 0; i < degree; ++i) {
    for (int j = 0; j < degree; ++j) {
      res[static_cast<size_t>(j)] = GfMul(res[static_cast<size_t>(j)], root);
      if (j + 1 < degree) res[static_cast<size_t>(j)] ^= res[static_cast<size_t>(j + 1)];
    }
    root = GfMul(root, 0x02U);
  }
  return res;
}

std::vector<uint8_t> ReedSolomonRemainder(const std::vector<uint8_t>& data,
                                          const std::vector<uint8_t>& div) {
  std::vector<uint8_t> rem(div.size(), 0);
  for (uint8_t b : data) {
    uint8_t factor = b ^ rem.front();
    rem.erase(rem.begin());
    rem.push_back(0);
    for (size_t i = 0; i < div.size(); ++i) {
      rem[i] ^= GfMul(div[i], factor);
    }
  }
  return rem;
}

struct GridBuilder {
  int size;
  std::vector<uint8_t> mod;
  std::vector<uint8_t> is_func;

  explicit GridBuilder(int s)
      : size(s),
        mod(static_cast<size_t>(s * s), 0),
        is_func(static_cast<size_t>(s * s), 0) {}

  void SetFunc(int r, int c, bool dark) {
    if (r < 0 || c < 0 || r >= size || c >= size) return;
    size_t idx = static_cast<size_t>(r * size + c);
    mod[idx] = dark ? 1 : 0;
    is_func[idx] = 1;
  }

  void DrawFinder(int cr, int cc) {
    for (int dy = -4; dy <= 4; ++dy) {
      for (int dx = -4; dx <= 4; ++dx) {
        int dist = std::max(std::abs(dx), std::abs(dy));
        SetFunc(cr + dy, cc + dx, dist != 2 && dist != 4);
      }
    }
  }

  void DrawAlignment(int cr, int cc) {
    for (int dy = -2; dy <= 2; ++dy) {
      for (int dx = -2; dx <= 2; ++dx) {
        SetFunc(cr + dy, cc + dx, std::max(std::abs(dx), std::abs(dy)) != 1);
      }
    }
  }

  void DrawFormatBits(int mask) {
    // ECC Level M indicator = 0b00
    int data = (0 << 3) | mask;
    int rem = data;
    for (int i = 0; i < 10; ++i) rem = (rem << 1) ^ ((rem >> 9) * 0x537);
    int bits = ((data << 10) | rem) ^ 0x5412;

    for (int i = 0; i <= 5; ++i) SetFunc(i, 8, ((bits >> i) & 1) != 0);
    SetFunc(7, 8, ((bits >> 6) & 1) != 0);
    SetFunc(8, 8, ((bits >> 7) & 1) != 0);
    SetFunc(8, 7, ((bits >> 8) & 1) != 0);
    for (int i = 9; i < 15; ++i) SetFunc(8, 14 - i, ((bits >> i) & 1) != 0);

    for (int i = 0; i < 8; ++i) SetFunc(8, size - 1 - i, ((bits >> i) & 1) != 0);
    for (int i = 8; i < 15; ++i) SetFunc(size - 15 + i, 8, ((bits >> i) & 1) != 0);
    SetFunc(size - 8, 8, true);
  }
};

bool MaskBit(int mask, int r, int c) {
  switch (mask) {
    case 0: return (r + c) % 2 == 0;
    case 1: return r % 2 == 0;
    case 2: return c % 3 == 0;
    case 3: return (r + c) % 3 == 0;
    case 4: return (r / 2 + c / 3) % 2 == 0;
    case 5: return (r * c) % 2 + (r * c) % 3 == 0;
    case 6: return ((r * c) % 2 + (r * c) % 3) % 2 == 0;
    default: return ((r + c) % 2 + (r * c) % 3) % 2 == 0;
  }
}

int FinderPenaltyHistory(const std::array<int, 7>& h, int sz) {
  int n = h[1];
  if (n <= 0) return 0;
  bool core = h[1] == n && h[2] == n && h[3] == 3 * n && h[4] == n && h[5] == n;
  int count = (core && h[0] >= 4 * n && h[6] >= n ? 1 : 0) +
              (core && h[6] >= 4 * n && h[0] >= n ? 1 : 0);
  (void)sz;
  return count * 40;
}

int ScorePenalty(const GridBuilder& g) {
  int penalty = 0;
  int s = g.size;
  for (int pass = 0; pass < 2; ++pass) {
    for (int i = 0; i < s; ++i) {
      std::array<int, 7> hist = {s, 0, 0, 0, 0, 0, 0};
      bool run_color = false;
      int run_len = 0;
      for (int j = 0; j < s; ++j) {
        bool dark = g.mod[static_cast<size_t>(pass == 0 ? i * s + j : j * s + i)] != 0;
        if (j == 0 || dark != run_color) {
          if (j > 0) {
            for (int k = 6; k > 0; --k) hist[static_cast<size_t>(k)] = hist[static_cast<size_t>(k - 1)];
            hist[0] = run_len;
            penalty += FinderPenaltyHistory(hist, s);
          }
          run_color = dark;
          run_len = 1;
        } else {
          ++run_len;
          if (run_len == 5) penalty += 3;
          else if (run_len > 5) ++penalty;
        }
      }
      if (run_color) {
        for (int k = 6; k > 0; --k) hist[static_cast<size_t>(k)] = hist[static_cast<size_t>(k - 1)];
        hist[0] = run_len;
        run_len = 0;
      }
      run_len += s;
      for (int k = 6; k > 0; --k) hist[static_cast<size_t>(k)] = hist[static_cast<size_t>(k - 1)];
      hist[0] = run_len;
      penalty += FinderPenaltyHistory(hist, s);
    }
  }
  for (int r = 0; r + 1 < s; ++r) {
    for (int c = 0; c + 1 < s; ++c) {
      uint8_t v = g.mod[static_cast<size_t>(r * s + c)];
      if (v == g.mod[static_cast<size_t>(r * s + c + 1)] &&
          v == g.mod[static_cast<size_t>((r + 1) * s + c)] &&
          v == g.mod[static_cast<size_t>((r + 1) * s + c + 1)]) {
        penalty += 3;
      }
    }
  }
  int dark_cnt = 0;
  for (uint8_t m : g.mod) dark_cnt += (m != 0 ? 1 : 0);
  int total = s * s;
  int k = std::max(0, (std::abs(dark_cnt * 20 - total * 10) + total - 1) / total - 1);
  return penalty + k * 10;
}

std::vector<uint8_t> EncodeDataCodewords(const std::string& text, const VersionSpec** out_spec) {
  *out_spec = nullptr;
  if (text.empty() || text.size() > 150) return {};
  std::vector<uint8_t> bits;
  if (IsAlphanumeric(text)) {
    AppendBits(bits, 0x2U, 4);
    AppendBits(bits, static_cast<uint32_t>(text.size()), 9);
    size_t i = 0;
    for (; i + 1 < text.size(); i += 2) {
      uint32_t v = static_cast<uint32_t>(AlphaValue(text[i]) * 45 + AlphaValue(text[i + 1]));
      AppendBits(bits, v, 11);
    }
    if (i < text.size()) AppendBits(bits, static_cast<uint32_t>(AlphaValue(text[i])), 6);
  } else {
    AppendBits(bits, 0x4U, 4);
    AppendBits(bits, static_cast<uint32_t>(text.size()), 8);
    for (unsigned char b : text) AppendBits(bits, b, 8);
  }
  const VersionSpec* spec = nullptr;
  for (const auto& cand : kSpecsM) {
    if (static_cast<int>(bits.size()) <= cand.total_data_cw * 8) {
      spec = &cand;
      break;
    }
  }
  if (!spec) return {};
  size_t cap_bits = static_cast<size_t>(spec->total_data_cw * 8);
  AppendBits(bits, 0, static_cast<int>(std::min<size_t>(4, cap_bits - bits.size())));
  while (bits.size() % 8 != 0) bits.push_back(0);
  std::vector<uint8_t> bytes;
  bytes.reserve(static_cast<size_t>(spec->total_data_cw));
  for (size_t i = 0; i < bits.size(); i += 8) {
    uint8_t b = 0;
    for (size_t j = 0; j < 8; ++j) b = static_cast<uint8_t>((b << 1) | bits[i + j]);
    bytes.push_back(b);
  }
  for (uint8_t pad = 0xECU; static_cast<int>(bytes.size()) < spec->total_data_cw;
       pad ^= (0xECU ^ 0x11U)) {
    bytes.push_back(pad);
  }
  *out_spec = spec;
  return bytes;
}

std::vector<uint8_t> InterleaveReedSolomon(const std::vector<uint8_t>& data_bytes,
                                           const VersionSpec& spec) {
  auto rs_div = ReedSolomonDivisor(spec.ecc_per_block);
  int block_len = spec.total_data_cw / spec.num_blocks;
  std::vector<std::vector<uint8_t>> d_blocks(static_cast<size_t>(spec.num_blocks));
  std::vector<std::vector<uint8_t>> e_blocks(static_cast<size_t>(spec.num_blocks));
  for (int b = 0; b < spec.num_blocks; ++b) {
    auto beg = data_bytes.begin() + b * block_len;
    d_blocks[static_cast<size_t>(b)].assign(beg, beg + block_len);
    e_blocks[static_cast<size_t>(b)] = ReedSolomonRemainder(d_blocks[static_cast<size_t>(b)], rs_div);
  }
  std::vector<uint8_t> all_cw;
  for (int i = 0; i < block_len; ++i) {
    for (int b = 0; b < spec.num_blocks; ++b) all_cw.push_back(d_blocks[static_cast<size_t>(b)][static_cast<size_t>(i)]);
  }
  for (int i = 0; i < spec.ecc_per_block; ++i) {
    for (int b = 0; b < spec.num_blocks; ++b) all_cw.push_back(e_blocks[static_cast<size_t>(b)][static_cast<size_t>(i)]);
  }
  return all_cw;
}

GridBuilder BuildBaseGrid(const VersionSpec& spec, const std::vector<uint8_t>& all_cw) {
  int sz = 17 + 4 * spec.version;
  GridBuilder base(sz);
  for (int i = 0; i < sz; ++i) {
    base.SetFunc(6, i, i % 2 == 0);
    base.SetFunc(i, 6, i % 2 == 0);
  }
  base.DrawFinder(3, 3);
  base.DrawFinder(3, sz - 4);
  base.DrawFinder(sz - 4, 3);
  if (spec.align_coord > 0) base.DrawAlignment(spec.align_coord, spec.align_coord);
  base.DrawFormatBits(0);

  size_t bit_idx = 0;
  size_t total_bits = all_cw.size() * 8;
  for (int right = sz - 1; right >= 1; right -= 2) {
    if (right == 6) right = 5;
    for (int vert = 0; vert < sz; ++vert) {
      for (int j = 0; j < 2; ++j) {
        int c = right - j;
        int r = (((right + 1) & 2) == 0) ? (sz - 1 - vert) : vert;
        size_t idx = static_cast<size_t>(r * sz + c);
        if (!base.is_func[idx] && bit_idx < total_bits) {
          base.mod[idx] = (all_cw[bit_idx >> 3] >> (7 - (bit_idx & 7))) & 1U;
          ++bit_idx;
        }
      }
    }
  }
  return base;
}

}  // namespace

QrMatrix EncodeQrCode(const std::string& text) {
  const VersionSpec* spec = nullptr;
  auto data_bytes = EncodeDataCodewords(text, &spec);
  if (!spec || data_bytes.empty()) return {};
  auto all_cw = InterleaveReedSolomon(data_bytes, *spec);
  GridBuilder base = BuildBaseGrid(*spec, all_cw);
  int sz = base.size;

  int best_penalty = std::numeric_limits<int>::max();
  QrMatrix best;
  for (int mask = 0; mask < 8; ++mask) {
    GridBuilder cand = base;
    for (int r = 0; r < sz; ++r) {
      for (int c = 0; c < sz; ++c) {
        size_t idx = static_cast<size_t>(r * sz + c);
        if (!cand.is_func[idx] && MaskBit(mask, r, c)) cand.mod[idx] ^= 1U;
      }
    }
    cand.DrawFormatBits(mask);
    int p = ScorePenalty(cand);
    if (p < best_penalty) {
      best_penalty = p;
      best.size = sz;
      best.modules = std::move(cand.mod);
    }
  }
  return best;
}

std::string RenderQrTerminalUtf8(const QrMatrix& qr,
                                 const std::string& indent,
                                 int quiet_zone) {
  if (qr.size <= 0) return "";
  std::ostringstream out;
  int min_c = -quiet_zone;
  int max_c = qr.size + quiet_zone;
  // Use foreground block (█) for light plate/quiet-zone and space for dark modules so
  // dark-theme terminals render a standard black-on-white QR code, while light-theme
  // terminals maintain full quiet-zone contrast around the outer finder rings.
  for (int r = min_c; r < max_c; r += 2) {
    out << indent;
    for (int c = min_c; c < max_c; ++c) {
      bool top_light = !qr.At(r, c);
      bool bot_light = (r + 1 < max_c) ? !qr.At(r + 1, c) : false;
      if (top_light && bot_light) {
        out << "\xE2\x96\x88";  // █ (both halves light plate)
      } else if (top_light && !bot_light) {
        out << "\xE2\x96\x80";  // ▀ (top light, bottom dark)
      } else if (!top_light && bot_light) {
        out << "\xE2\x96\x84";  // ▄ (top dark, bottom light)
      } else {
        out << ' ';             // both halves dark
      }
    }
    out << '\n';
  }
  return out.str();
}

std::string RenderQrSvg(const QrMatrix& qr, int module_px, int quiet_zone) {
  if (qr.size <= 0) return "";
  int total = (qr.size + quiet_zone * 2) * module_px;
  std::ostringstream svg;
  svg << "<svg xmlns=\"http://www.w3.org/2000/svg\" viewBox=\"0 0 " << total << ' ' << total
      << "\" width=\"" << total << "\" height=\"" << total
      << "\" shape-rendering=\"crispEdges\">"
      << "<rect width=\"100%\" height=\"100%\" fill=\"#FFFFFF\" rx=\"" << (module_px * 2) << "\"/>"
      << "<path fill=\"#0F1117\" d=\"";
  for (int r = 0; r < qr.size; ++r) {
    for (int c = 0; c < qr.size; ++c) {
      if (!qr.At(r, c)) continue;
      int x = (c + quiet_zone) * module_px;
      int y = (r + quiet_zone) * module_px;
      svg << 'M' << x << ',' << y << 'h' << module_px << 'v' << module_px << "h-" << module_px << 'z';
    }
  }
  svg << "\"/></svg>";
  return svg.str();
}

}  // namespace agent_pocket
