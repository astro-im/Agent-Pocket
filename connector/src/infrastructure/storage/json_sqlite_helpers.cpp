#include "infrastructure/storage/json_sqlite_helpers.hpp"

#include "shell_util.hpp"

#include <chrono>
#include <cstdio>
#include <ctime>
#include <filesystem>
#include <fstream>
#include <memory>
#include <mutex>
#include <random>
#include <unordered_map>

namespace fs = std::filesystem;

namespace agent_pocket {

namespace {

struct CachedJsonEntry {
  int64_t mtime_ns = 0;
  uintmax_t file_size = 0;
  int64_t last_access_seq = 0;
  std::shared_ptr<const nlohmann::json> doc;
};

constexpr size_t kMaxJsonCacheEntries = 1024;
constexpr uintmax_t kMaxCacheableJsonBytes = 4ULL * 1024ULL * 1024ULL;

}  // namespace

bool LoadJsonFile(const std::string& path, nlohmann::json* out) {
  if (!out || path.empty()) return false;

  std::error_code ec;
  fs::path fp(path);
  auto fsize = fs::file_size(fp, ec);
  auto ftime = ec ? fs::file_time_type{} : fs::last_write_time(fp, ec);
  const bool can_cache = !ec && fsize <= kMaxCacheableJsonBytes;
  const int64_t mtime_ns =
      can_cache ? static_cast<int64_t>(ftime.time_since_epoch().count()) : 0;

  static std::mutex cache_mu;
  static std::unordered_map<std::string, CachedJsonEntry> cache;
  static int64_t access_seq = 0;

  if (can_cache) {
    std::lock_guard<std::mutex> lk(cache_mu);
    auto it = cache.find(path);
    if (it != cache.end() && it->second.mtime_ns == mtime_ns &&
        it->second.file_size == fsize && it->second.doc) {
      it->second.last_access_seq = ++access_seq;
      *out = *it->second.doc;
      return true;
    }
  }

  std::ifstream in(path, std::ios::binary);
  if (!in.is_open()) return false;
  try {
    auto parsed = std::make_shared<nlohmann::json>(
        nlohmann::json::parse(in, nullptr, /*allow_exceptions=*/true));
    if (can_cache) {
      std::lock_guard<std::mutex> lk(cache_mu);
      if (cache.size() >= kMaxJsonCacheEntries) {
        auto oldest = cache.begin();
        for (auto it = cache.begin(); it != cache.end(); ++it) {
          if (it->second.last_access_seq < oldest->second.last_access_seq) {
            oldest = it;
          }
        }
        if (oldest != cache.end()) cache.erase(oldest);
      }
      cache[path] = CachedJsonEntry{mtime_ns, fsize, ++access_seq, parsed};
    }
    *out = *parsed;
    return true;
  } catch (...) {
    return false;
  }
}

bool ParseJsonText(const std::string& text, nlohmann::json* out) {
  if (!out || text.empty()) return false;
  try {
    *out = nlohmann::json::parse(text, nullptr, /*allow_exceptions=*/true);
    return true;
  } catch (...) {
    return false;
  }
}

std::string JsonString(const nlohmann::json& obj, const char* key, const std::string& fallback) {
  if (!obj.is_object() || !key) return fallback;
  auto it = obj.find(key);
  if (it == obj.end() || it->is_null()) return fallback;
  if (it->is_string()) return it->get<std::string>();
  if (it->is_number_integer()) return std::to_string(it->get<int64_t>());
  if (it->is_number_unsigned()) return std::to_string(it->get<uint64_t>());
  if (it->is_number_float()) return std::to_string(it->get<double>());
  if (it->is_boolean()) return it->get<bool>() ? "true" : "false";
  return fallback;
}

int64_t JsonInt64(const nlohmann::json& obj, const char* key, int64_t fallback) {
  if (!obj.is_object() || !key) return fallback;
  auto it = obj.find(key);
  if (it == obj.end() || it->is_null()) return fallback;
  if (it->is_number_integer()) return it->get<int64_t>();
  if (it->is_number_unsigned()) return static_cast<int64_t>(it->get<uint64_t>());
  if (it->is_number_float()) return static_cast<int64_t>(it->get<double>());
  if (it->is_string()) {
    try {
      return static_cast<int64_t>(std::stod(it->get<std::string>()));
    } catch (...) {
      return fallback;
    }
  }
  return fallback;
}

bool JsonBool(const nlohmann::json& obj, const char* key, bool fallback) {
  if (!obj.is_object() || !key) return fallback;
  auto it = obj.find(key);
  if (it == obj.end() || it->is_null()) return fallback;
  if (it->is_boolean()) return it->get<bool>();
  if (it->is_number_integer()) return it->get<int64_t>() != 0;
  return fallback;
}

std::string FormatEpochIsoUtc(double ts) {
  if (ts <= 0) return "";
  if (ts > 1e11) ts /= 1000.0;
  std::time_t sec = static_cast<std::time_t>(ts);
  std::tm utc{};
#ifdef _WIN32
  if (::gmtime_s(&utc, &sec) != 0) return "";
#else
  if (::gmtime_r(&sec, &utc) == nullptr) return "";
#endif
  char buf[32] = {0};
  if (std::strftime(buf, sizeof(buf), "%Y-%m-%dT%H:%M:%SZ", &utc) == 0) return "";
  return std::string(buf);
}

int64_t FileMtimeMs(const std::string& path) {
  std::error_code ec;
  auto ftime = fs::last_write_time(fs::path(path), ec);
  if (ec) return 0;
  auto sctp = std::chrono::time_point_cast<std::chrono::milliseconds>(
      ftime - fs::file_time_type::clock::now() + std::chrono::system_clock::now());
  return static_cast<int64_t>(sctp.time_since_epoch().count());
}

std::string StripTrailingSlash(std::string path) {
  while (path.size() > 1 && (path.back() == '/' || path.back() == '\\')) {
    if (path.size() == 3 && path[1] == ':') break;  // keep Windows drive root like C:\.
    path.pop_back();
  }
  return path;
}

std::string SanitizeInlineText(std::string s) {
  for (char& c : s) {
    if (c == '\t' || c == '\n' || c == '\r') c = ' ';
  }
  return Trim(s);
}

std::string BasenameOfPath(const std::string& path) {
  std::string clean = StripTrailingSlash(path);
  size_t pos = clean.find_last_of("/\\");
  if (pos == std::string::npos) return clean;
  std::string base = clean.substr(pos + 1);
  return base.empty() ? clean : base;
}

std::string GenerateUuidV4() {
  static thread_local std::mt19937_64 rng(std::random_device{}());
  std::uniform_int_distribution<uint64_t> dist;
  uint64_t a = dist(rng);
  uint64_t b = dist(rng);
  a = (a & 0xFFFFFFFFFFFF0FFFULL) | 0x0000000000004000ULL;
  b = (b & 0x3FFFFFFFFFFFFFFFULL) | 0x8000000000000000ULL;
  char buf[37];
  std::snprintf(buf, sizeof(buf), "%08x-%04x-%04x-%04x-%012llx",
                static_cast<unsigned>(a >> 32),
                static_cast<unsigned>((a >> 16) & 0xFFFF),
                static_cast<unsigned>(a & 0xFFFF),
                static_cast<unsigned>(b >> 48),
                static_cast<unsigned long long>(b & 0xFFFFFFFFFFFFULL));
  return std::string(buf);
}

SqliteReadOnlyDb::~SqliteReadOnlyDb() { Close(); }

namespace {

std::string MakeImmutableSqliteUri(const std::string& path) {
  std::string uri = "file:";
  uri.reserve(path.size() + 32);
  for (unsigned char c : path) {
    if (c == '%') {
      uri += "%25";
    } else if (c == '?') {
      uri += "%3f";
    } else if (c == '#') {
      uri += "%23";
    } else {
      uri.push_back(static_cast<char>(c));
    }
  }
  uri += "?mode=ro&immutable=1";
  return uri;
}

bool CanPrepareReadOnly(sqlite3* db) {
  sqlite3_stmt* stmt = nullptr;
  int rc = ::sqlite3_prepare_v2(db, "SELECT 1 FROM sqlite_master LIMIT 1", -1, &stmt, nullptr);
  if (stmt) ::sqlite3_finalize(stmt);
  return rc == SQLITE_OK;
}

}  // namespace

bool SqliteReadOnlyDb::Open(const std::string& path) {
  Close();
  if (path.empty() || !PathExists(path)) return false;
  int rc = ::sqlite3_open_v2(path.c_str(), &db_, SQLITE_OPEN_READONLY, nullptr);
  if (rc == SQLITE_OK) {
    ::sqlite3_busy_timeout(db_, 1500);
    if (CanPrepareReadOnly(db_)) return true;
    Close();
  } else {
    Close();
  }
  // Cleanly checkpointed WAL-mode DBs may return SQLITE_CANTOPEN in strict read-only
  // mode when no -wal/-shm sidecars exist. Reopen with immutable=1 only in that case
  // so live WAL databases keep seeing uncheckpointed writes.
  if (!PathExists(path + "-wal")) {
    const std::string uri = MakeImmutableSqliteUri(path);
    if (::sqlite3_open_v2(uri.c_str(), &db_, SQLITE_OPEN_READONLY | SQLITE_OPEN_URI, nullptr) ==
        SQLITE_OK) {
      ::sqlite3_busy_timeout(db_, 1500);
      if (CanPrepareReadOnly(db_)) return true;
    }
    Close();
  }
  return false;
}

void SqliteReadOnlyDb::Close() {
  if (db_) {
    ::sqlite3_close(db_);
    db_ = nullptr;
  }
}

int64_t SqliteReadOnlyDb::QueryInt64(const std::string& sql,
                                     const std::vector<std::string>& params,
                                     int64_t fallback) const {
  if (!db_) return fallback;
  sqlite3_stmt* stmt = nullptr;
  if (::sqlite3_prepare_v2(db_, sql.c_str(), -1, &stmt, nullptr) != SQLITE_OK) {
    return fallback;
  }
  for (size_t i = 0; i < params.size(); ++i) {
    ::sqlite3_bind_text(stmt, static_cast<int>(i + 1), params[i].c_str(),
                        static_cast<int>(params[i].size()), SQLITE_TRANSIENT);
  }
  int64_t out = fallback;
  if (::sqlite3_step(stmt) == SQLITE_ROW) {
    out = ::sqlite3_column_int64(stmt, 0);
  }
  ::sqlite3_finalize(stmt);
  return out;
}

bool SqliteReadOnlyDb::ForEachRow(const std::string& sql,
                                  const std::vector<std::string>& params,
                                  const std::function<void(sqlite3_stmt*)>& on_row) const {
  if (!db_) return false;
  sqlite3_stmt* stmt = nullptr;
  if (::sqlite3_prepare_v2(db_, sql.c_str(), -1, &stmt, nullptr) != SQLITE_OK) {
    return false;
  }
  for (size_t i = 0; i < params.size(); ++i) {
    ::sqlite3_bind_text(stmt, static_cast<int>(i + 1), params[i].c_str(),
                        static_cast<int>(params[i].size()), SQLITE_TRANSIENT);
  }
  int rc = SQLITE_OK;
  while ((rc = ::sqlite3_step(stmt)) == SQLITE_ROW) {
    if (on_row) on_row(stmt);
  }
  ::sqlite3_finalize(stmt);
  return rc == SQLITE_DONE;
}

std::string SqliteReadOnlyDb::ColText(sqlite3_stmt* stmt, int col) {
  const unsigned char* txt = ::sqlite3_column_text(stmt, col);
  int bytes = ::sqlite3_column_bytes(stmt, col);
  if (!txt || bytes <= 0) return "";
  return std::string(reinterpret_cast<const char*>(txt), static_cast<size_t>(bytes));
}

int64_t SqliteReadOnlyDb::ColInt64(sqlite3_stmt* stmt, int col) {
  return ::sqlite3_column_int64(stmt, col);
}

double SqliteReadOnlyDb::ColDouble(sqlite3_stmt* stmt, int col) {
  return ::sqlite3_column_double(stmt, col);
}

}  // namespace agent_pocket
