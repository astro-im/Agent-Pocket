#include "dispatcher.hpp"

#include "application/dispatcher_payloads.hpp"
#include "infrastructure/qr/pairing_qr.hpp"
#include "shell_util.hpp"
#include "tools.hpp"

#include <algorithm>
#include <chrono>
#include <filesystem>
#include <fstream>
#include <iostream>
#include <map>
#include <memory>
#include <sstream>
#include <thread>

namespace fs = std::filesystem;

namespace agent_pocket {

using namespace dispatcher_detail;

ConnectorDispatcher::ConnectorDispatcher(std::string state_dir,
                                         PairingCode initial_pairing,
                                         SendFn send_fn,
                                         ShutdownFn on_revoke_shutdown,
                                         RestartFn on_restart_requested,
                                         FriendActions friend_actions,
                                         MediaDownloadFn media_download_fn)
    : state_dir_(std::move(state_dir)),
      owner_file_(state_dir_ + "/owner.json"),
      self_endpoint_uid_(initial_pairing.endpoint_short_id),
      pairing_(std::move(initial_pairing)),
      send_fn_(std::move(send_fn)),
      on_revoke_shutdown_(std::move(on_revoke_shutdown)),
      on_restart_requested_(std::move(on_restart_requested)),
      friend_actions_(std::move(friend_actions)),
      media_download_fn_(std::move(media_download_fn)) {
  std::error_code ec;
  fs::create_directories(state_dir_, ec);
  RestrictPermissions(state_dir_, true);
  LoadOwnerState();
  if (IsPaired()) {
    RemovePairingQrFiles(state_dir_);
  } else {
    WritePairingQrFiles(state_dir_, pairing_);
  }
}

void ConnectorDispatcher::LoadOwnerState() {
  std::ifstream in(owner_file_);
  if (!in.is_open()) return;
  std::stringstream buf;
  buf << in.rdbuf();
  std::string json = buf.str();
  owner_user_id_ = ExtractJsonStringField(json, "owner_user_id");
  owner_pub_key_ = ExtractJsonStringField(json, "owner_pub_key");
}

void ConnectorDispatcher::SaveOwnerState() const {
  std::ofstream out(owner_file_);
  out << "{\n"
      << "  \"owner_user_id\": \"" << JsonEscape(owner_user_id_) << "\",\n"
      << "  \"owner_pub_key\": \"" << JsonEscape(owner_pub_key_) << "\"\n"
      << "}\n";
  RestrictPermissions(owner_file_, false);
}

void ConnectorDispatcher::ClearOwnerState() {
  owner_user_id_.clear();
  owner_pub_key_.clear();
  std::error_code ec;
  fs::remove(owner_file_, ec);
}

void ConnectorDispatcher::SendReply(const std::string& to_uid,
                                    const std::string& kind,
                                    const std::string& payload_json,
                                    bool need_persist,
                                    bool need_push) {
  if (!send_fn_) return;
  std::ostringstream os;
  os << "{\"v\":1,\"kind\":\"" << JsonEscape(kind) << "\","
     << "\"ts\":" << NowMs() << ","
     << "\"payload\":" << payload_json << "}";
  send_fn_({to_uid, os.str(), need_persist, need_push});
}

bool ConnectorDispatcher::RememberPendingApprovalLocked(const std::string& tool,
                                                        const std::string& sid,
                                                        const std::string& client_sid,
                                                        const std::string& data_json) {
  if (tool.empty() || sid.empty() || data_json.empty()) return false;
  std::string k = tool + ":" + sid;
  if (!client_sid.empty()) watch_client_sid_[k] = client_sid;
  if (watch_last_approval_[k] == data_json) return false;
  watch_last_approval_[k] = data_json;
  return true;
}

bool ConnectorDispatcher::RememberPendingApproval(const std::string& tool,
                                                  const std::string& sid,
                                                  const std::string& client_sid,
                                                  const std::string& data_json) {
  std::lock_guard<std::mutex> lk(watch_mu_);
  return RememberPendingApprovalLocked(tool, sid, client_sid, data_json);
}

bool ConnectorDispatcher::ConsumeClearedApprovalLocked(const std::string& tool,
                                                       const std::string& sid,
                                                       std::string* out_client_sid,
                                                       std::string* out_data_json) {
  if (tool.empty() || sid.empty()) return false;
  std::string k = tool + ":" + sid;
  auto it = watch_last_approval_.find(k);
  if (it == watch_last_approval_.end() || it->second.empty()) return false;
  if (out_data_json) *out_data_json = it->second;
  watch_last_approval_.erase(it);
  if (out_client_sid) {
    auto cit = watch_client_sid_.find(k);
    *out_client_sid =
        (cit != watch_client_sid_.end() && !cit->second.empty()) ? cit->second : ("r_" + tool + "_" + sid);
  }
  return true;
}

bool ConnectorDispatcher::ConsumeClearedApproval(const std::string& tool,
                                                 const std::string& sid,
                                                 std::string* out_client_sid,
                                                 std::string* out_data_json) {
  std::lock_guard<std::mutex> lk(watch_mu_);
  return ConsumeClearedApprovalLocked(tool, sid, out_client_sid, out_data_json);
}

bool ConnectorDispatcher::RememberPendingQuestionLocked(const std::string& tool,
                                                        const std::string& sid,
                                                        const std::string& client_sid,
                                                        const std::string& data_json) {
  if (tool.empty() || sid.empty() || data_json.empty()) return false;
  std::string k = tool + ":" + sid;
  if (!client_sid.empty()) watch_client_sid_[k] = client_sid;
  if (watch_last_question_[k] == data_json) return false;
  watch_last_question_[k] = data_json;
  return true;
}

bool ConnectorDispatcher::RememberPendingQuestion(const std::string& tool,
                                                  const std::string& sid,
                                                  const std::string& client_sid,
                                                  const std::string& data_json) {
  std::lock_guard<std::mutex> lk(watch_mu_);
  return RememberPendingQuestionLocked(tool, sid, client_sid, data_json);
}

bool ConnectorDispatcher::ConsumeClearedQuestionLocked(const std::string& tool,
                                                       const std::string& sid,
                                                       std::string* out_client_sid,
                                                       std::string* out_data_json) {
  if (tool.empty() || sid.empty()) return false;
  std::string k = tool + ":" + sid;
  auto it = watch_last_question_.find(k);
  if (it == watch_last_question_.end() || it->second.empty()) return false;
  if (out_data_json) *out_data_json = it->second;
  watch_last_question_.erase(it);
  if (out_client_sid) {
    auto cit = watch_client_sid_.find(k);
    *out_client_sid =
        (cit != watch_client_sid_.end() && !cit->second.empty()) ? cit->second : ("r_" + tool + "_" + sid);
  }
  return true;
}

bool ConnectorDispatcher::ConsumeClearedQuestion(const std::string& tool,
                                                 const std::string& sid,
                                                 std::string* out_client_sid,
                                                 std::string* out_data_json) {
  std::lock_guard<std::mutex> lk(watch_mu_);
  return ConsumeClearedQuestionLocked(tool, sid, out_client_sid, out_data_json);
}

ConnectorDispatcher::PairVerifyStatus ConnectorDispatcher::VerifyPairingCode(
    const std::string& requester_id,
    const std::string& raw_code,
    PairingCode* out_rotated_pair) {
  std::string code = Trim(raw_code);
  for (char& c : code) {
    if (c >= 'a' && c <= 'z') c = static_cast<char>(c - 'a' + 'A');
  }

  std::lock_guard<std::mutex> plk(pair_mu_);
  if (!owner_user_id_.empty()) {
    return owner_user_id_ == requester_id ? PairVerifyStatus::kSameOwner
                                          : PairVerifyStatus::kAlreadyOtherOwner;
  }
  if (NowSec() > pairing_.expires_at_sec || code.empty() || code != pairing_.one_time_code) {
    ++pairing_.failed_attempts;
    if (pairing_.failed_attempts >= 3 || NowSec() > pairing_.expires_at_sec) {
      pairing_ = RelayClient::GeneratePairingCode(pairing_.endpoint_short_id);
      WritePairingQrFiles(state_dir_, pairing_);
      if (out_rotated_pair) *out_rotated_pair = pairing_;
      return PairVerifyStatus::kRotated;
    }
    return PairVerifyStatus::kInvalid;
  }
  owner_user_id_ = requester_id;
  owner_pub_key_ = "im_friend_verified";
  SaveOwnerState();
  RemovePairingQrFiles(state_dir_);
  return PairVerifyStatus::kAccepted;
}

bool ConnectorDispatcher::HandleFriendRequest(const FriendRequestEvent& req) {
  if (revoked_.load()) return false;
  if (req.status != 0 || req.request_id <= 0 || req.requester_id.empty()) return false;
  if (!self_endpoint_uid_.empty() && req.requester_id == self_endpoint_uid_) return false;

  if (seen_friend_req_ids_.count(req.request_id) > 0) return false;
  if (seen_friend_req_ids_.size() > 1024) seen_friend_req_ids_.clear();
  seen_friend_req_ids_.insert(req.request_id);

  PairingCode rotated_pair;
  PairVerifyStatus st = VerifyPairingCode(req.requester_id, req.message, &rotated_pair);
  if (st == PairVerifyStatus::kAlreadyOtherOwner) {
    if (friend_actions_.reject) friend_actions_.reject(req.request_id, "ALREADY_PAIRED");
    return false;
  }
  if (st == PairVerifyStatus::kInvalid || st == PairVerifyStatus::kRotated) {
    bool rotated = (st == PairVerifyStatus::kRotated);
    if (rotated) {
      std::cout << "\n  [安全换码] 配对码已失效并自动换新: " << rotated_pair.Formatted() << "\n"
                << RenderPairingQrTerminal(rotated_pair, "    ") << std::flush;
    }
    if (friend_actions_.reject) {
      friend_actions_.reject(req.request_id, rotated ? "PAIR_CODE_ROTATED" : "PAIR_CODE_INVALID");
    }
    return false;
  }

  if (friend_actions_.accept && !friend_actions_.accept(req.request_id)) {
    if (st == PairVerifyStatus::kAccepted) {
      std::lock_guard<std::mutex> plk(pair_mu_);
      ClearOwnerState();
      WritePairingQrFiles(state_dir_, pairing_);
    }
    return false;
  }

  std::cout << "\n  ✓ 好友配对验证通过，已绑定主人账号: " << req.requester_id << "\n" << std::flush;
  // Send a tiny, instant pair.ack first so the mobile sheet closes immediately
  // without waiting for a full tool/session scan or risking single-packet size limits.
  SendReply(req.requester_id, "pair.ack",
            "{\"host\":\"" + JsonEscape(HostName()) + "\"," + BuildVersionFieldsJson() + "}",
            true, true);
  return true;
}

bool ConnectorDispatcher::HandlePairVerify(const IncomingCustomEvent& ev) {
  std::string code = ExtractJsonStringField(ev.custom_data, "code");
  PairingCode rotated_pair;
  PairVerifyStatus st = VerifyPairingCode(ev.sender_user_id, code, &rotated_pair);
  if (st == PairVerifyStatus::kAlreadyOtherOwner) {
    SendReply(ev.sender_user_id, "error",
              "{\"code\":\"ALREADY_PAIRED\",\"message\":\"该电脑已绑定其他账号\","
              "\"fix_hint\":\"请在电脑终端执行 agent-pocket unpair && agent-pocket restart 后重新连接\"}",
              true, true);
    return false;
  }
  if (st == PairVerifyStatus::kInvalid || st == PairVerifyStatus::kRotated) {
    bool rotated = (st == PairVerifyStatus::kRotated);
    if (rotated) {
      std::cout << "\n  [安全换码] 配对码已失效并自动换新: " << rotated_pair.Formatted() << "\n"
                << RenderPairingQrTerminal(rotated_pair, "    ") << std::flush;
    }
    SendReply(ev.sender_user_id, "error",
              std::string("{\"code\":\"") + (rotated ? "PAIR_CODE_ROTATED" : "PAIR_CODE_INVALID") +
                  "\",\"message\":\"" +
                  (rotated ? "配对码错误或已过期，电脑端已自动换新码" : "配对码错误或已过期") + "\"}",
              true, true);
    return false;
  }

  std::cout << "\n  ✓ 好友直连配对验证通过，已绑定主人账号: " << ev.sender_user_id << "\n" << std::flush;
  SendReply(ev.sender_user_id, "pair.ack",
            "{\"host\":\"" + JsonEscape(HostName()) + "\"," + BuildVersionFieldsJson() + "}",
            true, true);
  return true;
}

bool ConnectorDispatcher::HandleIncoming(const IncomingCustomEvent& ev) {
  if (revoked_.load()) return false;
  if (ev.sender_user_id.empty() || ev.custom_data.empty()) return false;
  // Ignore local SDK echoes of messages sent by this computer endpoint itself.
  if (!self_endpoint_uid_.empty() && ev.sender_user_id == self_endpoint_uid_) {
    return false;
  }

  std::string kind = ExtractJsonStringField(ev.custom_data, "kind");
  std::string cmd_id = ExtractJsonStringField(ev.custom_data, "id");
  if (kind.empty() || kind == "error") return false;

  // Idempotency deduplication by command id
  if (!cmd_id.empty()) {
    if (seen_cmd_ids_.count(cmd_id) > 0) return false;
    if (seen_cmd_ids_.size() > 4096) seen_cmd_ids_.clear();
    seen_cmd_ids_.insert(cmd_id);
  }

  // Allow direct code verification when peers are already IM friends
  // (e.g. after one-sided contact removal / unpair where IM auto-restores friendship
  // without pushing a pending FriendRequest).
  if (kind == "pair.verify") {
    return HandlePairVerify(ev);
  }

  // Strict owner gate for every operational command
  std::string cur_owner = OwnerUserId();
  if (cur_owner.empty() || ev.sender_user_id != cur_owner) {
    if (!ev.sender_user_id.empty()) {
      SendReply(ev.sender_user_id, "error",
                "{\"code\":\"UNAUTHORIZED_OWNER\",\"message\":\"当前账号未绑定此电脑\","
                "\"fix_hint\":\"请在电脑终端执行 agent-pocket unpair && agent-pocket restart 重新配对\"}",
                true, true);
    }
    return false;
  }

  if (kind == "pair.revoke") {
    bool uninstall = ExtractJsonBoolField(ev.custom_data, "uninstall", false);
    {
      std::lock_guard<std::mutex> plk(pair_mu_);
      ClearOwnerState();
      RemovePairingQrFiles(state_dir_);
      revoked_.store(true);
    }
    SendReply(cur_owner, "pair.revoked",
              std::string("{\"stopped\":true,\"uninstalled\":") + (uninstall ? "true" : "false") + "}",
              true, false);
    if (friend_actions_.remove) friend_actions_.remove(cur_owner);
    if (on_revoke_shutdown_) on_revoke_shutdown_(uninstall);
    return true;
  }

  if (kind == "node.sync") {
    HandleNodeSync(cur_owner, ev);
    return true;
  }

  if (HandleTurnCommand(kind, ev)) return true;
  if (HandleSessionCommand(kind, ev)) return true;
  if (HandleLifecycleCommand(kind, ev)) return true;
  return false;
}

namespace {
std::string ComputeDigestHex(const std::string& s) {
  uint64_t h = 14695981039346656037ULL;
  for (unsigned char c : s) {
    h ^= static_cast<uint64_t>(c);
    h *= 1099511628211ULL;
  }
  char buf[17];
  std::snprintf(buf, sizeof(buf), "%016llx", static_cast<unsigned long long>(h));
  return std::string(buf);
}
}  // namespace

void ConnectorDispatcher::RefreshNodeSnapshotCache(
    bool include_tools,
    bool include_projects_sessions,
    const std::vector<ToolCheckResult>* precomputed_tools) {
  std::string meta_body =
      "\"host\":\"" + JsonEscape(HostName()) + "\"," + BuildVersionFieldsJson();
  std::string meta_sig = ComputeDigestHex(meta_body);

  std::string tools_json;
  std::string tools_sig;
  if (include_tools) {
    tools_json = precomputed_tools ? BuildToolsJsonFrom(*precomputed_tools) : BuildToolsJson();
    tools_sig = ComputeDigestHex(tools_json);
  }

  std::string projects_json;
  std::string projects_sig;
  std::string sessions_json;
  std::string sessions_sig;
  if (include_projects_sessions) {
    auto projects = ListToolProjects("all");
    projects_json = BuildProjectsJson(projects);
    projects_sig = ComputeDigestHex(projects_json);
    sessions_json = BuildSessionsJson(projects);
    sessions_sig = ComputeDigestHex(sessions_json);
  }

  const int64_t now_ms = std::chrono::duration_cast<std::chrono::milliseconds>(
                             std::chrono::steady_clock::now().time_since_epoch())
                             .count();
  std::lock_guard<std::mutex> slk(sync_mu_);
  node_cache_.meta_body = std::move(meta_body);
  node_cache_.meta_sig = std::move(meta_sig);
  if (include_tools) {
    node_cache_.tools_json = std::move(tools_json);
    node_cache_.tools_sig = std::move(tools_sig);
  }
  if (include_projects_sessions) {
    node_cache_.projects_json = std::move(projects_json);
    node_cache_.projects_sig = std::move(projects_sig);
    node_cache_.sessions_json = std::move(sessions_json);
    node_cache_.sessions_sig = std::move(sessions_sig);
  }
  node_cache_.updated_ms = now_ms;
  if (!node_cache_.tools_json.empty() && !node_cache_.projects_json.empty()) {
    node_cache_.initialized = true;
  }
}

void ConnectorDispatcher::PushNodeToolsUpdate(const std::string& to_uid,
                                              const std::vector<ToolCheckResult>& cur_tools,
                                              bool need_persist) {
  RefreshNodeSnapshotCache(/*include_tools=*/true, /*include_projects_sessions=*/false, &cur_tools);
  std::string tools_json;
  std::string tools_sig;
  {
    std::lock_guard<std::mutex> slk(sync_mu_);
    tools_json = node_cache_.tools_json;
    tools_sig = node_cache_.tools_sig;
  }
  SendReply(to_uid, "node.tools",
            "{\"sig\":\"" + tools_sig + "\",\"tools\":" + tools_json + "}",
            need_persist, true);
}

void ConnectorDispatcher::PushNodeProjectsSessionsIfChanged(const std::string& to_uid,
                                                            bool need_persist) {
  std::string prev_projects_sig;
  std::string prev_sessions_sig;
  {
    std::lock_guard<std::mutex> slk(sync_mu_);
    prev_projects_sig = node_cache_.projects_sig;
    prev_sessions_sig = node_cache_.sessions_sig;
  }
  RefreshNodeSnapshotCache(/*include_tools=*/false, /*include_projects_sessions=*/true);
  std::string projects_json;
  std::string projects_sig;
  std::string sessions_json;
  std::string sessions_sig;
  {
    std::lock_guard<std::mutex> slk(sync_mu_);
    projects_json = node_cache_.projects_json;
    projects_sig = node_cache_.projects_sig;
    sessions_json = node_cache_.sessions_json;
    sessions_sig = node_cache_.sessions_sig;
  }
  if (projects_sig != prev_projects_sig) {
    SendReply(to_uid, "node.projects",
              "{\"sig\":\"" + projects_sig + "\",\"projects\":" + projects_json + "}",
              need_persist, true);
  }
  if (sessions_sig != prev_sessions_sig) {
    SendReply(to_uid, "node.sessions",
              "{\"sig\":\"" + sessions_sig + "\",\"sessions\":" + sessions_json + "}",
              need_persist, true);
  }
}

void ConnectorDispatcher::PushAllNodeTopics(const std::string& to_uid, bool need_persist) {
  NodeSnapshotCache snap;
  {
    std::lock_guard<std::mutex> slk(sync_mu_);
    snap = node_cache_;
  }
  if (!snap.initialized) {
    RefreshNodeSnapshotCache(true, true);
    std::lock_guard<std::mutex> slk(sync_mu_);
    snap = node_cache_;
  }
  SendReply(to_uid, "node.meta",
            "{\"sig\":\"" + snap.meta_sig + "\"," + snap.meta_body + "}",
            need_persist, true);
  SendReply(to_uid, "node.tools",
            "{\"sig\":\"" + snap.tools_sig + "\",\"tools\":" + snap.tools_json + "}",
            need_persist, true);
  SendReply(to_uid, "node.projects",
            "{\"sig\":\"" + snap.projects_sig + "\",\"projects\":" + snap.projects_json + "}",
            need_persist, true);
  SendReply(to_uid, "node.sessions",
            "{\"sig\":\"" + snap.sessions_sig + "\",\"sessions\":" + snap.sessions_json + "}",
            need_persist, true);
}

void ConnectorDispatcher::OnRelayReconnected() {
  if (revoked_.load()) return;
  std::string cur_owner = OwnerUserId();
  if (cur_owner.empty()) return;
  NodeSnapshotCache snap;
  {
    std::lock_guard<std::mutex> slk(sync_mu_);
    snap = node_cache_;
  }
  if (snap.meta_body.empty()) {
    snap.meta_body = "\"host\":\"" + JsonEscape(HostName()) + "\"," + BuildVersionFieldsJson();
    snap.meta_sig = ComputeDigestHex(snap.meta_body);
  }
  std::cout << "[PC relay] reconnected -> pushing node.meta to " << cur_owner << "\n"
            << std::flush;
  SendReply(cur_owner, "node.meta",
            "{\"sig\":\"" + snap.meta_sig + "\"," + snap.meta_body + ",\"unchanged\":true}",
            false, true);
}

void ConnectorDispatcher::HandleNodeSync(const std::string& cur_owner,
                                         const IncomingCustomEvent& ev) {
  const auto t0 = std::chrono::steady_clock::now();
  const bool force = ExtractJsonBoolField(ev.custom_data, "force", false);
  const std::string req_meta_sig = ExtractJsonStringField(ev.custom_data, "meta_sig");
  const std::string req_tools_sig = ExtractJsonStringField(ev.custom_data, "tools_sig");
  const std::string req_projects_sig = ExtractJsonStringField(ev.custom_data, "projects_sig");
  const std::string req_sessions_sig = ExtractJsonStringField(ev.custom_data, "sessions_sig");

  bool need_refresh = false;
  {
    std::lock_guard<std::mutex> slk(sync_mu_);
    const int64_t now_ms = std::chrono::duration_cast<std::chrono::milliseconds>(
                               t0.time_since_epoch())
                               .count();
    need_refresh = !node_cache_.initialized ||
                   (force && (now_ms - node_cache_.updated_ms) >= 2000);
  }
  int64_t scan_ms = 0;
  if (need_refresh) {
    RefreshNodeSnapshotCache(true, true);
    scan_ms = std::chrono::duration_cast<std::chrono::milliseconds>(
                  std::chrono::steady_clock::now() - t0)
                  .count();
  }

  NodeSnapshotCache snap;
  {
    std::lock_guard<std::mutex> slk(sync_mu_);
    snap = node_cache_;
  }

  const bool send_meta = force || req_meta_sig.empty() || req_meta_sig != snap.meta_sig;
  const bool send_tools = force || req_tools_sig.empty() || req_tools_sig != snap.tools_sig;
  const bool send_projects =
      force || req_projects_sig.empty() || req_projects_sig != snap.projects_sig;
  const bool send_sessions =
      force || req_sessions_sig.empty() || req_sessions_sig != snap.sessions_sig;
  const bool any_diff = send_meta || send_tools || send_projects || send_sessions;

  std::string sent_topics;
  if (send_meta || !any_diff) {
    SendReply(cur_owner, "node.meta",
              "{\"sig\":\"" + snap.meta_sig + "\"," + snap.meta_body +
                  ",\"unchanged\":" + (any_diff ? "false" : "true") + "}",
              false, false);
    sent_topics += (any_diff ? "meta" : "meta(unchanged)");
  }
  if (send_tools) {
    SendReply(cur_owner, "node.tools",
              "{\"sig\":\"" + snap.tools_sig + "\",\"tools\":" + snap.tools_json + "}",
              false, false);
    if (!sent_topics.empty()) sent_topics += ",";
    sent_topics += "tools";
  }
  if (send_projects) {
    SendReply(cur_owner, "node.projects",
              "{\"sig\":\"" + snap.projects_sig + "\",\"projects\":" + snap.projects_json + "}",
              false, false);
    if (!sent_topics.empty()) sent_topics += ",";
    sent_topics += "projects";
  }
  if (send_sessions) {
    SendReply(cur_owner, "node.sessions",
              "{\"sig\":\"" + snap.sessions_sig + "\",\"sessions\":" + snap.sessions_json + "}",
              false, false);
    if (!sent_topics.empty()) sent_topics += ",";
    sent_topics += "sessions";
  }
  std::cout << "[PC perf] node.sync force=" << (force ? 1 : 0)
            << " scan=" << scan_ms << "ms sent=[" << sent_topics << "]\n"
            << std::flush;
}

}  // namespace agent_pocket
