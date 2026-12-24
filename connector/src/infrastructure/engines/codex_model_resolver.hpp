#pragma once

#include "shell_util.hpp"

#include <functional>
#include <istream>
#include <string>
#include <vector>

namespace agent_pocket {

struct CodexModelFallbackResult {
  ExecResult exec;
  std::string used_model;
  bool fell_back = false;
  int attempts = 0;
};

class CodexModelResolver {
 public:
  static bool IsAutoModel(const std::string& model);
  static std::string BuildModelFlag(const std::string& model);
  static std::string BuildImageFlags(const std::vector<std::string>& image_paths);

  // Reads ~/.codex/auth.json (and OPENAI_API_KEY fallback) to identify "chatgpt" or "apikey".
  static std::string ReadAuthMode(const std::string& codex_dir);

  // Reads top-level `model = "..."` from ~/.codex/config.toml.
  static std::string ReadConfigModel(const std::string& codex_dir);

  // Strictly parses ~/.codex/models_cache.json `models` array:
  // - filters visibility == "list" (ignores hidden/internal models)
  // - for auth_mode == "apikey", also requires supported_in_api != false
  // - sorts ascending by `priority` and deduplicates
  static std::vector<std::string> ParseAccessibleModelsJson(
      const std::string& json_content,
      const std::string& auth_mode = "");

  static std::vector<std::string> LoadAccessibleModels(const std::string& codex_dir);

  // Builds an ordered, deduplicated list of model candidates ("" means omit -m flag).
  // Automatically bypasses requested or config.toml models that are not in the account's
  // accessible model catalog.
  static std::vector<std::string> BuildCandidateSequence(
      const std::string& requested_model,
      const std::string& config_model,
      const std::vector<std::string>& accessible_models);

  static bool IsModelUnsupportedError(const std::string& stdout_text,
                                      const std::string& stderr_text);

  static std::string FormatCodexError(const std::string& stdout_text,
                                      const std::string& stderr_text,
                                      const std::vector<std::string>& accessible_models = {});

  // Extracts the last agent_message / item.completed text from `codex exec --json` stdout.
  static std::string ExtractExecReply(const std::string& stdout_text);

  // Scans a rollout JSONL stream for turn_context / thread_settings_applied model names.
  static std::string ExtractSessionModelFromStream(std::istream& in, int max_lines = 40);

  // Detects older Codex CLIs that do not support the `codex queue` subcommand.
  static bool IsQueueSubcommandUnsupported(const std::string& stdout_text,
                                           const std::string& stderr_text);

  // Detects `codex queue --resume` exiting 0 with a warning that no daemon could
  // resume the thread (leaving the message stranded in queue_1.sqlite).
  static bool IsQueueResumeUnavailable(const std::string& stdout_text,
                                       const std::string& stderr_text);

  // Detects `codex exec resume` failing because another live Codex server holds
  // the thread writer lock (`thread-store conflict`).
  static bool IsThreadStoreConflict(const std::string& stdout_text,
                                    const std::string& stderr_text);

  // Probes whether a shared local `codex app-server daemon` is actively listening
  // on `<codex_dir>/app-server-control/app-server-control.sock`.
  static bool IsLocalDaemonRunning(const std::string& codex_dir);

  // Probes whether another process currently holds an exclusive writer lock on
  // `<codex_dir>/thread-writer-locks/<session_id>.lock` (i.e. thread is loaded
  // in Codex Desktop or a running app-server). Never creates the lock file.
  static bool IsThreadWriterLocked(const std::string& codex_dir,
                                   const std::string& session_id);

  // Pure routing policy deciding whether `SendMessage` should prefer `codex queue`
  // over direct `codex exec resume`.
  static bool ShouldPreferDesktopQueue(bool daemon_running,
                                       bool thread_locked,
                                       const std::string& requested_model,
                                       const std::string& permission_mode);

  // Runs `runner(model_flag)` with pre-flight account-model validation and automatic
  // fallback cascade on model_not_found / model_not_in_accessible_catalog errors.
  // Re-reads models_cache.json after an unsupported-model failure in case Codex refreshed it.
  static CodexModelFallbackResult RunWithFallback(
      const std::string& codex_dir,
      const std::string& requested_model,
      const std::function<ExecResult(const std::string& model_flag)>& runner,
      int max_attempts = 4);
};

}  // namespace agent_pocket
