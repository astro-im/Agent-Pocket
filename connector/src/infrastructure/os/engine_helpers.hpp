#pragma once

#include "tools.hpp"

#include <cstddef>
#include <cstdint>
#include <string>
#include <vector>

namespace agent_pocket {

// Shared OS, filesystem, title-override, and git-diff utilities for infrastructure adapters.
std::string ExtractTagInner(const std::string& s, const std::string& tag);
std::string FindZstdBin();
std::string FindSessionFileByPrefix(const std::string& root,
                                    const std::string& session_prefix,
                                    const std::string& suffix);
int CountFilesMatching(const std::string& root, const std::string& suffix, int max_depth = 5);
int CountLines(const std::string& path);

bool HasWindowsProcess(const std::vector<std::string>& exes);
bool PgrepMatch(const std::string& pattern, bool case_insensitive = false);
std::string CachedProcessTableSnapshot(int ttl_ms = 2500);
int64_t FileMtimeSignature(const std::string& path);
void RotateLogFileIfNeeded(const std::string& path, size_t max_bytes = 5 * 1024 * 1024);

ActionResult LaunchDesktopByPlatform(const std::string& tool_id,
                                     bool already_running,
                                     const std::vector<std::string>& win_exes,
                                     const std::vector<std::string>& mac_apps,
                                     const std::vector<std::string>& linux_bins);

std::string TitleOverridePath(const std::string& tool_id, const std::string& session_id);
std::string LoadCustomSessionTitle(const std::string& tool_id, const std::string& session_id);
void SaveCustomSessionTitle(const std::string& tool_id,
                            const std::string& session_id,
                            const std::string& new_title);
void RemoveCustomSessionTitle(const std::string& tool_id, const std::string& session_id);

std::string BuildGitDiffJsonImpl(const std::string& cwd);
void EnableUtf8Console();
bool OpenLocalFileInBrowser(const std::string& path);

}  // namespace agent_pocket
