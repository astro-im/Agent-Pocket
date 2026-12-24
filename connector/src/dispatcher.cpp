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
                                         RestartFn on_restart_requested)
    : state_dir_(std::move(state_dir)),
      owner_file_(state_dir_ + "/owner.json"),
      self_endpoint_uid_(initial_pairing.endpoint_short_id),
      pairing_(std::move(initial_pairing)),
      send_fn_(std::move(send_fn)),
      on_revoke_shutdown_(std::move(on_revoke_shutdown)),
      on_restart_requested_(std::move(on_restart_requested)) {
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

bool ConnectorDispatcher::HandlePairingHandshake(const std::string& kind,
                                                 const IncomingCustomEvent& ev) {
  if (kind == "pair.hello") {
    if (IsPaired()) {
      SendReply(ev.sender_user_id, "error",
                "{\"code\":\"ALREADY_PAIRED\",\"message\":\"该电脑已绑定其他主人\"}",
                true, false);
      return false;
    }
    std::string code = ExtractJsonStringField(ev.custom_data, "code");
    bool invalid = false;
    bool rotated = false;
    PairingCode rotated_pair;
    {
      std::lock_guard<std::mutex> plk(pair_mu_);
      if (NowSec() > pairing_.expires_at_sec || code != pairing_.one_time_code) {
        invalid = true;
        ++pairing_.failed_attempts;
        if (pairing_.failed_attempts >= 3 || NowSec() > pairing_.expires_at_sec) {
          pairing_ = RelayClient::GeneratePairingCode(pairing_.endpoint_short_id);
          WritePairingQrFiles(state_dir_, pairing_);
          rotated = true;
          rotated_pair = pairing_;
        }
      }
    }
    if (invalid) {
      if (rotated) {
        std::cout << "\n  [安全换码] 配对码已失效并自动换新: " << rotated_pair.Formatted() << "\n"
                  << RenderPairingQrTerminal(rotated_pair, "    ") << std::flush;
      }
      SendReply(ev.sender_user_id, "error",
                std::string("{\"code\":\"PAIR_CODE_INVALID\",\"rotated\":") +
                    (rotated ? "true" : "false") + "}",
                true, false);
      return false;
    }
    SendReply(ev.sender_user_id, "pair.meta",
              "{\"host\":\"" + JsonEscape(HostName()) + "\",\"os\":\"macos\","
              "\"sdk_version\":\"" + JsonEscape(RelayClient::SdkVersion()) + "\"}",
              true, false);
    return true;
  }

  // kind == "pair.confirm"
  std::string code = ExtractJsonStringField(ev.custom_data, "code");
  std::string pub = ExtractJsonStringField(ev.custom_data, "owner_pub");
  bool already_paired = false;
  bool code_invalid = false;
  {
    std::lock_guard<std::mutex> plk(pair_mu_);
    if (!owner_user_id_.empty()) {
      already_paired = true;
    } else if (NowSec() > pairing_.expires_at_sec || code != pairing_.one_time_code) {
      code_invalid = true;
    } else {
      owner_user_id_ = ev.sender_user_id;
      owner_pub_key_ = pub;
      SaveOwnerState();
      RemovePairingQrFiles(state_dir_);
    }
  }
  if (already_paired) return false;
  if (code_invalid) {
    SendReply(ev.sender_user_id, "error", "{\"code\":\"PAIR_CODE_INVALID\"}", true, false);
    return false;
  }
  auto projects = ListToolProjects("all");
  SendReply(ev.sender_user_id, "pair.ack",
            "{\"host\":\"" + JsonEscape(HostName()) + "\"," + BuildVersionFieldsJson() +
                ",\"tools\":" + BuildToolsJson() +
                ",\"projects\":" + BuildProjectsJson(projects) +
                ",\"sessions\":" + BuildSessionsJson(projects) + "}",
            true, false);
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

  if (kind == "pair.hello" || kind == "pair.confirm") {
    return HandlePairingHandshake(kind, ev);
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
    if (on_revoke_shutdown_) on_revoke_shutdown_(uninstall);
    return true;
  }

  if (kind == "node.sync") {
    auto projects = ListToolProjects("all");
    SendReply(cur_owner, "node.sync",
              "{\"host\":\"" + JsonEscape(HostName()) + "\"," + BuildVersionFieldsJson() +
                  ",\"tools\":" + BuildToolsJson() +
                  ",\"projects\":" + BuildProjectsJson(projects) +
                  ",\"sessions\":" + BuildSessionsJson(projects) + "}",
              true, false);
    return true;
  }

  if (HandleTurnCommand(kind, ev)) return true;
  if (HandleSessionCommand(kind, ev)) return true;
  if (HandleLifecycleCommand(kind, ev)) return true;
  return false;
}

}  // namespace agent_pocket
