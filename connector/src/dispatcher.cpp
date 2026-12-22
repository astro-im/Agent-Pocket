#include "dispatcher.hpp"

#include "application/dispatcher_payloads.hpp"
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
      pairing_(std::move(initial_pairing)),
      send_fn_(std::move(send_fn)),
      on_revoke_shutdown_(std::move(on_revoke_shutdown)),
      on_restart_requested_(std::move(on_restart_requested)) {
  std::error_code ec;
  fs::create_directories(state_dir_, ec);
  RestrictPermissions(state_dir_, true);
  LoadOwnerState();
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

bool ConnectorDispatcher::HandleIncoming(const IncomingCustomEvent& ev) {
  if (revoked_) return false;
  if (ev.sender_user_id.empty() || ev.custom_data.empty()) return false;
  // Ignore local SDK echoes of messages sent by this computer endpoint itself.
  if (!pairing_.endpoint_short_id.empty() && ev.sender_user_id == pairing_.endpoint_short_id) {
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

  // Pairing handshake (only allowed while unpaired)
  if (kind == "pair.hello") {
    if (IsPaired()) {
      SendReply(ev.sender_user_id, "error",
                "{\"code\":\"ALREADY_PAIRED\",\"message\":\"该电脑已绑定其他主人\"}",
                true, false);
      return false;
    }
    std::string code = ExtractJsonStringField(ev.custom_data, "code");
    if (NowSec() > pairing_.expires_at_sec || code != pairing_.one_time_code) {
      ++pairing_.failed_attempts;
      bool rotated = false;
      if (pairing_.failed_attempts >= 3 || NowSec() > pairing_.expires_at_sec) {
        pairing_ = RelayClient::GeneratePairingCode(pairing_.endpoint_short_id);
        rotated = true;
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

  if (kind == "pair.confirm") {
    if (IsPaired()) return false;
    std::string code = ExtractJsonStringField(ev.custom_data, "code");
    if (NowSec() > pairing_.expires_at_sec || code != pairing_.one_time_code) {
      SendReply(ev.sender_user_id, "error",
                "{\"code\":\"PAIR_CODE_INVALID\"}", true, false);
      return false;
    }
    owner_user_id_ = ev.sender_user_id;
    owner_pub_key_ = ExtractJsonStringField(ev.custom_data, "owner_pub");
    SaveOwnerState();
    auto projects = ListToolProjects("all");
    SendReply(owner_user_id_, "pair.ack",
              "{\"host\":\"" + JsonEscape(HostName()) + "\"," + BuildVersionFieldsJson() +
                  ",\"tools\":" + BuildToolsJson() +
                  ",\"projects\":" + BuildProjectsJson(projects) +
                  ",\"sessions\":" + BuildSessionsJson(projects) + "}",
              true, false);
    return true;
  }

  // Strict owner gate for every operational command
  if (!IsPaired() || ev.sender_user_id != owner_user_id_) {
    if (!ev.sender_user_id.empty()) {
      SendReply(ev.sender_user_id, "error",
                "{\"code\":\"UNAUTHORIZED_OWNER\",\"message\":\"当前账号未绑定此电脑\","
                "\"fix_hint\":\"请在电脑终端执行 agent-pocket unpair && agent-pocket up 重新配对\"}",
                true, true);
    }
    return false;
  }

  if (kind == "pair.revoke") {
    bool uninstall = ExtractJsonBoolField(ev.custom_data, "uninstall", false);
    std::string prev_owner = owner_user_id_;
    ClearOwnerState();
    revoked_ = true;
    SendReply(prev_owner, "pair.revoked",
              std::string("{\"stopped\":true,\"uninstalled\":") + (uninstall ? "true" : "false") + "}",
              true, false);
    if (on_revoke_shutdown_) on_revoke_shutdown_(uninstall);
    return true;
  }

  if (kind == "node.sync") {
    auto projects = ListToolProjects("all");
    SendReply(owner_user_id_, "node.sync",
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
