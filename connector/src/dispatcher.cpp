#include "dispatcher.hpp"

#include "shell_util.hpp"
#include "tools.hpp"

#include <sys/stat.h>
#include <unistd.h>

#include <chrono>
#include <filesystem>
#include <fstream>
#include <sstream>

namespace fs = std::filesystem;

namespace agent_pocket {

namespace {

int64_t NowSec() {
  return std::chrono::duration_cast<std::chrono::seconds>(
             std::chrono::system_clock::now().time_since_epoch())
      .count();
}

int64_t NowMs() {
  return std::chrono::duration_cast<std::chrono::milliseconds>(
             std::chrono::system_clock::now().time_since_epoch())
      .count();
}

std::string HostName() {
  char buf[256] = {0};
  if (::gethostname(buf, sizeof(buf) - 1) == 0 && buf[0] != '\0') {
    return std::string(buf);
  }
  return "Mac";
}

std::string BuildToolsJson() {
  auto results = RunFourToolDoctor();
  std::ostringstream os;
  os << "[";
  for (size_t i = 0; i < results.size(); ++i) {
    if (i > 0) os << ",";
    const auto& t = results[i];
    const char* st = (t.state == ToolState::kReady) ? "ready"
                     : (t.state == ToolState::kNeedsSetup ? "needs_setup" : "not_installed");
    os << "{\"id\":\"" << JsonEscape(t.id) << "\","
       << "\"name\":\"" << JsonEscape(t.display_name) << "\","
       << "\"state\":\"" << st << "\","
       << "\"mode\":\"" << JsonEscape(t.mode) << "\","
       << "\"session_count\":" << t.session_count << ","
       << "\"detail\":\"" << JsonEscape(t.detail) << "\","
       << "\"fix_hint\":\"" << JsonEscape(t.fix_hint) << "\"}";
  }
  os << "]";
  return os.str();
}

std::string BuildProjectsJson() {
  auto projects = ListToolProjects("all");
  std::ostringstream os;
  os << "[";
  for (size_t i = 0; i < projects.size(); ++i) {
    if (i > 0) os << ",";
    const auto& p = projects[i];
    os << "{\"tool_id\":\"" << JsonEscape(p.tool_id) << "\","
       << "\"id\":\"" << JsonEscape(p.id) << "\","
       << "\"name\":\"" << JsonEscape(p.name) << "\","
       << "\"path\":\"" << JsonEscape(p.path) << "\"}";
  }
  os << "]";
  return os.str();
}

}  // namespace

ConnectorDispatcher::ConnectorDispatcher(std::string state_dir,
                                         PairingCode initial_pairing,
                                         SendFn send_fn,
                                         ShutdownFn on_revoke_shutdown)
    : state_dir_(std::move(state_dir)),
      owner_file_(state_dir_ + "/owner.json"),
      pairing_(std::move(initial_pairing)),
      send_fn_(std::move(send_fn)),
      on_revoke_shutdown_(std::move(on_revoke_shutdown)) {
  std::error_code ec;
  fs::create_directories(state_dir_, ec);
  ::chmod(state_dir_.c_str(), 0700);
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
  ::chmod(owner_file_.c_str(), 0600);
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

  std::string kind = ExtractJsonStringField(ev.custom_data, "kind");
  std::string cmd_id = ExtractJsonStringField(ev.custom_data, "id");
  if (kind.empty()) return false;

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
    SendReply(owner_user_id_, "pair.ack",
              "{\"host\":\"" + JsonEscape(HostName()) + "\",\"tools\":" + BuildToolsJson() +
                  ",\"projects\":" + BuildProjectsJson() + "}",
              true, false);
    return true;
  }

  // Strict owner gate for every operational command
  if (!IsPaired() || ev.sender_user_id != owner_user_id_) {
    return false;
  }

  if (kind == "pair.revoke") {
    std::string prev_owner = owner_user_id_;
    ClearOwnerState();
    revoked_ = true;
    SendReply(prev_owner, "pair.revoked", "{\"stopped\":true}", true, false);
    if (on_revoke_shutdown_) on_revoke_shutdown_();
    return true;
  }

  if (kind == "node.sync") {
    SendReply(owner_user_id_, "node.sync",
              "{\"host\":\"" + JsonEscape(HostName()) + "\",\"tools\":" + BuildToolsJson() +
                  ",\"projects\":" + BuildProjectsJson() + "}",
              true, false);
    return true;
  }

  if (kind == "session.create") {
    std::string tool = ExtractJsonStringField(ev.custom_data, "tool");
    std::string cwd = ExtractJsonStringField(ev.custom_data, "cwd");
    std::string project_id = ExtractJsonStringField(ev.custom_data, "project_id");
    std::string prompt = ExtractJsonStringField(ev.custom_data, "prompt");
    std::string title = ExtractJsonStringField(ev.custom_data, "title");
    auto res = CreateToolSession(tool, cwd, prompt, title, project_id);
    if (res.ok) {
      SendReply(owner_user_id_, "task.ack",
                "{\"ok\":true,\"tool\":\"" + JsonEscape(res.tool_id) +
                "\",\"mode\":\"" + JsonEscape(res.mode) +
                "\",\"runtime_session_id\":\"" + JsonEscape(res.session_id) + "\"}",
                true, false);
      SendReply(owner_user_id_, "stream.final",
                "{\"tool\":\"" + JsonEscape(res.tool_id) +
                "\",\"runtime_session_id\":\"" + JsonEscape(res.session_id) +
                "\",\"markdown\":\"" + JsonEscape(res.reply_text) + "\"}",
                true, true);
    } else {
      SendReply(owner_user_id_, "error",
                "{\"code\":\"" + JsonEscape(res.error_code) +
                "\",\"message\":\"" + JsonEscape(res.error_message) +
                "\",\"fix_hint\":\"" + JsonEscape(res.fix_hint) + "\"}",
                true, true);
    }
    return true;
  }

  if (kind == "task.submit") {
    std::string tool = ExtractJsonStringField(ev.custom_data, "tool");
    std::string sid = ExtractJsonStringField(ev.custom_data, "runtime_session_id");
    std::string cwd = ExtractJsonStringField(ev.custom_data, "cwd");
    std::string prompt = ExtractJsonStringField(ev.custom_data, "prompt");
    std::string mode = ExtractJsonStringField(ev.custom_data, "mode");
    auto res = SendToolMessage(tool, sid, cwd, prompt, mode);
    if (res.ok) {
      SendReply(owner_user_id_, "stream.final",
                "{\"tool\":\"" + JsonEscape(res.tool_id) +
                "\",\"runtime_session_id\":\"" + JsonEscape(res.session_id) +
                "\",\"markdown\":\"" + JsonEscape(res.reply_text) + "\"}",
                true, true);
    } else {
      SendReply(owner_user_id_, "error",
                "{\"code\":\"" + JsonEscape(res.error_code) +
                "\",\"message\":\"" + JsonEscape(res.error_message) +
                "\",\"fix_hint\":\"" + JsonEscape(res.fix_hint) + "\"}",
                true, true);
    }
    return true;
  }

  if (kind == "session.read") {
    std::string tool = ExtractJsonStringField(ev.custom_data, "tool");
    std::string sid = ExtractJsonStringField(ev.custom_data, "runtime_session_id");
    auto msgs = ReadToolSession(tool, sid, 8);
    std::ostringstream os;
    os << "{\"tool\":\"" << JsonEscape(tool) << "\",\"runtime_session_id\":\""
       << JsonEscape(sid) << "\",\"messages\":[";
    for (size_t i = 0; i < msgs.size(); ++i) {
      if (i > 0) os << ",";
      os << "{\"role\":\"" << JsonEscape(msgs[i].role) << "\",\"text\":\""
         << JsonEscape(msgs[i].text) << "\"}";
    }
    os << "]}";
    SendReply(owner_user_id_, "session.history", os.str(), true, false);
    return true;
  }

  if (kind == "cli.exec") {
    std::string cwd = ExtractJsonStringField(ev.custom_data, "cwd");
    std::string cmd = ExtractJsonStringField(ev.custom_data, "cmd");
    if (cmd.empty()) {
      SendReply(owner_user_id_, "error", "{\"code\":\"EMPTY_CMD\"}", true, false);
      return false;
    }
    auto r = RunCommand(cmd, cwd, 30000);
    std::string combined = Trim(r.stdout_text + (r.stderr_text.empty() ? "" : "\n" + r.stderr_text));
    SendReply(owner_user_id_, "cli.event",
              "{\"status\":\"finished\",\"exit_code\":" + std::to_string(r.exit_code) +
              ",\"timed_out\":" + (r.timed_out ? "true" : "false") +
              ",\"output\":\"" + JsonEscape(combined) + "\"}",
              true, false);
    return true;
  }

  return false;
}

}  // namespace agent_pocket
