#pragma once

#include <nlohmann/json.hpp>
#include <sqlite3.h>

#include <cstdint>
#include <functional>
#include <string>
#include <vector>

namespace agent_pocket {

// Safe JSON helpers built on nlohmann/json (no exceptions thrown to callers).
bool LoadJsonFile(const std::string& path, nlohmann::json* out);
bool ParseJsonText(const std::string& text, nlohmann::json* out);
std::string JsonString(const nlohmann::json& obj, const char* key, const std::string& fallback = "");
int64_t JsonInt64(const nlohmann::json& obj, const char* key, int64_t fallback = 0);
bool JsonBool(const nlohmann::json& obj, const char* key, bool fallback = false);

// Shared formatting/path helpers used across engines.
std::string FormatEpochIsoUtc(double ts);
int64_t FileMtimeMs(const std::string& path);
std::string StripTrailingSlash(std::string path);
std::string SanitizeInlineText(std::string s);
std::string BasenameOfPath(const std::string& path);
std::string GenerateUuidV4();

// Lightweight read-only RAII SQLite3 wrapper.
class SqliteReadOnlyDb {
 public:
  SqliteReadOnlyDb() = default;
  ~SqliteReadOnlyDb();
  SqliteReadOnlyDb(const SqliteReadOnlyDb&) = delete;
  SqliteReadOnlyDb& operator=(const SqliteReadOnlyDb&) = delete;

  bool Open(const std::string& path);
  void Close();
  bool IsOpen() const { return db_ != nullptr; }

  int64_t QueryInt64(const std::string& sql,
                     const std::vector<std::string>& params = {},
                     int64_t fallback = 0) const;

  bool ForEachRow(const std::string& sql,
                  const std::vector<std::string>& params,
                  const std::function<void(sqlite3_stmt*)>& on_row) const;

  static std::string ColText(sqlite3_stmt* stmt, int col);
  static int64_t ColInt64(sqlite3_stmt* stmt, int col);
  static double ColDouble(sqlite3_stmt* stmt, int col);

 private:
  sqlite3* db_ = nullptr;
};

}  // namespace agent_pocket
