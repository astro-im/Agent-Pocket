#pragma once

#include "tools.hpp"

#include <string>

namespace agent_pocket::dsh_detail {

// Checks whether the currently running DSH desktop bridge supports remote approvals.
bool IsDshBridgeApprovalSupported();

// Queries DSH desktop bridge to check whether a session is actively running.
bool IsDshSessionRunning(const std::string& norm_sid);

// Detects a pending approval for a DSH session via the live desktop bridge
// (with a short-TTL batch cache across sessions) and falls back to scanning the
// local session jsonl.zstd archive when the bridge is unavailable or outdated.
PendingInteraction DetectDshPendingApproval(const std::string& norm_sid, bool desktop_running);

// Submits a remote approval decision ('allow_once' / 'allow_session' / 'deny' / 'abort')
// to the DSH desktop bridge so the waiting turn resumes or rejects immediately.
ActionResult SubmitDshApprovalDecision(const std::string& norm_sid,
                                       const std::string& approval_id,
                                       const std::string& decision,
                                       const std::string& reason);

// Clears the short-lived pending approval cache (called after submitting a decision).
void InvalidateDshApprovalCache();

}  // namespace agent_pocket::dsh_detail
