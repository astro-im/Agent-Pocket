#include "interfaces/selftest_command.hpp"

#include "application/attachment_resolver.hpp"
#include "application/turn_approval_watcher.hpp"
#include "dispatcher.hpp"
#include "infrastructure/engines/antigravity_approval_helpers.hpp"
#include "infrastructure/engines/antigravity_project_rpc.hpp"
#include "infrastructure/engines/grok_daemon_client.hpp"
#include "infrastructure/engines/opencode_engine.hpp"
#include "infrastructure/os/engine_helpers.hpp"
#include "infrastructure/os/remote_fs_service.hpp"
#include "infrastructure/qr/pairing_qr.hpp"
#include "infrastructure/qr/qr_encoder.hpp"
#include "infrastructure/storage/json_sqlite_helpers.hpp"
#include "infrastructure/storage/jsonl_mirror_store.hpp"
#include "relay_client.hpp"
#include "shell_util.hpp"

#include <filesystem>
#include <fstream>
#include <iostream>
#include <string>
#include <vector>

namespace fs = std::filesystem;

namespace agent_pocket {

int RunConnectorSelfTest() {
  std::error_code ec;
  fs::path base_tmp = fs::temp_directory_path(ec);
  std::string tmp_dir =
      (!ec && !base_tmp.empty()) ? (base_tmp / "agent-pocket-selftest").string()
                                 : std::string("/tmp/agent-pocket-selftest");
  fs::remove_all(tmp_dir, ec);

  std::vector<OutgoingEnvelope> sent;
  std::vector<int64_t> accepted_reqs;
  std::vector<std::string> rejected_reasons;
  std::vector<std::string> removed_friends;
  bool shutdown_called = false;
  bool uninstall_requested = false;
  auto initial_pair = RelayClient::GeneratePairingCode("104829");
  std::string orig_code = initial_pair.one_time_code;

  ConnectorDispatcher d(
      tmp_dir, initial_pair,
      [&](const OutgoingEnvelope& out) {
        sent.push_back(out);
        return true;
      },
      [&](bool uninstall) {
        shutdown_called = true;
        uninstall_requested = uninstall;
      },
      nullptr,
      FriendActions{
          [&](int64_t id) {
            accepted_reqs.push_back(id);
            return true;
          },
          [&](int64_t /*id*/, const std::string& reason) {
            rejected_reasons.push_back(reason);
            return true;
          },
          [&](const std::string& uid) { removed_friends.push_back(uid); },
      });

  auto fail = [&](const char* name) {
    std::cerr << "✗ selftest failed: " << name << "\n";
    fs::remove_all(tmp_dir, ec);
    return 1;
  };

  // 0. QR encoding & pairing artifact files lifecycle
  auto qr_mat = EncodeQrCode(BuildPairingQrUri(initial_pair));
  if (qr_mat.size != 25 || !qr_mat.At(0, 0) || qr_mat.At(1, 1) || !qr_mat.At(2, 2)) {
    return fail("QR Version-2 matrix encoding");
  }
  if (!fs::exists(tmp_dir + "/pairing.json", ec)) {
    return fail("pairing.json generated on startup");
  }

  // 0b. Attachment resolver & offline DownloadPrivateMedia safety
  if (std::string att_err; !RunAttachmentResolverSelfTest(&att_err)) return fail(att_err.c_str());

  // 0c. Workspace directory auto-create & non-directory rejection
  {
    std::string nested = tmp_dir + "/ws_nested/sub";
    std::string eff, dir_err;
    if (!JsonlMirrorStore::EnsureWorkspaceDir(nested, &eff, &dir_err) ||
        !fs::is_directory(eff, ec)) {
      return fail("EnsureWorkspaceDir auto-create nested dir");
    }
    std::string file_path = tmp_dir + "/pairing.json";
    if (JsonlMirrorStore::EnsureWorkspaceDir(file_path, &eff, &dir_err)) {
      return fail("EnsureWorkspaceDir must reject existing regular file");
    }
    std::string mkdir_ok = BuildFsEntriesPayload("req_ok", tmp_dir + "/mkdir_ok", true);
    if (mkdir_ok.find("\"ok\":true") == std::string::npos ||
        !fs::is_directory(tmp_dir + "/mkdir_ok", ec)) {
      return fail("BuildFsEntriesPayload mkdir success");
    }
    std::string mkdir_fail = BuildFsEntriesPayload("req_bad", file_path, true);
    fs::path expected_parent = fs::weakly_canonical(fs::path(tmp_dir), ec);
    if (mkdir_fail.find("\"ok\":false") == std::string::npos ||
        mkdir_fail.find("\"path\":\"" + JsonEscape(expected_parent.string()) + "\"") == std::string::npos) {
      return fail("BuildFsEntriesPayload mkdir failure preserves parent & reports error");
    }
    if (!agy_projects::SameDirectoryPath("/tmp/ws/demo/", "/tmp/ws/demo")) {
      return fail("agy_projects::SameDirectoryPath trailing slash normalization");
    }
    std::string uri = agy_projects::PathToFileUri("/tmp/my app/demo");
    if (uri != "file:///tmp/my%20app/demo" ||
        agy_projects::FileUriToPath(uri) != "/tmp/my app/demo") {
      return fail("agy_projects PathToFileUri / FileUriToPath round-trip");
    }
  }

  // 0d. RunCommand multi-quoted path & UTF-8 argument round-trip (regression for Windows cmd /S /C)
  {
    fs::path space_dir = fs::path(tmp_dir) / "dir with space";
    fs::create_directories(space_dir, ec);
#ifdef _WIN32
    fs::path script_path = space_dir / "echo_args.cmd";
    {
      std::ofstream ofs(script_path, std::ios::binary);
      ofs << "@echo off\r\nchcp 65001 >nul\r\necho %~1^|%~2^|%~3\r\n";
    }
    std::string cmd = ShellQuote(script_path.string()) + " " + ShellQuote("sid-123") + " " +
                      ShellQuote(space_dir.string()) + " " +
                      ShellQuote("重新写一版产品手册");
#else
    fs::path script_path = space_dir / "echo_args.sh";
    {
      std::ofstream ofs(script_path, std::ios::binary);
      ofs << "#!/bin/sh\nprintf '%s|%s|%s\\n' \"$1\" \"$2\" \"$3\"\n";
    }
    std::string cmd = "/bin/sh " + ShellQuote(script_path.string()) + " " + ShellQuote("sid-123") +
                      " " + ShellQuote(space_dir.string()) + " " +
                      ShellQuote("重新写一版产品手册");
#endif
    auto rr = RunCommand(cmd, space_dir.string(), 5000);
    if (rr.exit_code != 0 || rr.stdout_text.find("sid-123|") == std::string::npos ||
        rr.stdout_text.find("重新写一版产品手册") == std::string::npos) {
      return fail("RunCommand multi-quoted path & UTF-8 argument round-trip");
    }
  }

  // 0e. MergeGrokSessionMessages must not duplicate a turn when base_user_count > native size
  {
    const std::string sid = "selftest-grok-merge-dedup";
    ClearGrokTrackedSession(sid);
    uint64_t seq = BeginGrokTrackedTurn(sid, "重新写一版产品手册", 5);
    CompleteGrokTrackedTurn(sid, seq, "这是新版产品手册");
    std::vector<SessionMessage> native = {
        {"user", "重新写一版产品手册"},
        {"assistant", "这是新版产品手册"},
    };
    auto merged = MergeGrokSessionMessages(sid, "", native, 50);
    ClearGrokTrackedSession(sid);
    if (merged.size() != 2 || merged[0].role != "user" || merged[1].role != "assistant") {
      return fail("MergeGrokSessionMessages must not duplicate turn when base_user_count > native");
    }
  }

  // 0f. OpenCode NDJSON stream event & model JSON parsing
  {
    std::string sid, text, err_msg;
    bool has_err = false;
    if (!OpenCodeEngine::ParseOpenCodeJsonEvent(
            R"({"type":"text","sessionID":"ses_abc123","part":{"type":"text","text":"你好 OpenCode"}})",
            &sid, &text, &has_err, &err_msg) ||
        sid != "ses_abc123" || text != "你好 OpenCode" || has_err) {
      return fail("OpenCodeEngine::ParseOpenCodeJsonEvent text chunk");
    }
    sid.clear();
    text.clear();
    if (!OpenCodeEngine::ParseOpenCodeJsonEvent(
            R"({"type":"error","sessionID":"ses_abc123","error":{"name":"ProviderAuthError","data":{"message":"Invalid API key"}}})",
            &sid, &text, &has_err, &err_msg) ||
        !has_err || err_msg != "Invalid API key") {
      return fail("OpenCodeEngine::ParseOpenCodeJsonEvent error event");
    }
    if (OpenCodeEngine::FormatOpenCodeModelJson(R"({"id":"deepseek-v4.1-flash","providerID":"opencode"})") !=
        "opencode/deepseek-v4.1-flash") {
      return fail("OpenCodeEngine::FormatOpenCodeModelJson provider/id");
    }
  }

  // 0g. Antigravity review-card classification (loopback/network Python, BypassSandbox, MCP)
  {
    nlohmann::json py_net_args = {
        {"CommandLine",
         "\"python3 -c \\\"import urllib.request; urllib.request.urlopen('http://127.0.0.1:18820/health')\\\"\""},
        {"toolSummary", "\"send full-day 2026-12-30 4-page report to 袁少成\""},
        {"WaitMsBeforeAsync", "5000"},
    };
    auto m_net = agy_approval::ClassifyTranscriptToolCall("run_command", py_net_args);
    if (!m_net.sensitive || !m_net.auto_mode_review || m_net.risk != "high" ||
        m_net.action_title != "允许 send full-day 2026-12-30 4-page report to 袁少成?") {
      return fail("Antigravity loopback/network Python review classification");
    }

    nlohmann::json bypass_args = {
        {"CommandLine", "\"ls -la /var/db\""},
        {"BypassSandbox", "true"},
        {"toolSummary", "\"Inspect host directory outside sandbox\""},
    };
    auto m_bypass = agy_approval::ClassifyTranscriptToolCall("run_command", bypass_args);
    if (!m_bypass.sensitive || !m_bypass.auto_mode_review || m_bypass.risk != "high") {
      return fail("Antigravity BypassSandbox review classification");
    }

    nlohmann::json build_args = {{"CommandLine", "\"cmake --build build\""}};
    auto m_build = agy_approval::ClassifyTranscriptToolCall("run_command", build_args);
    if (!m_build.sensitive || m_build.auto_mode_review || m_build.risk != "medium") {
      return fail("Antigravity routine in-sandbox build stays medium non-auto-review");
    }

    nlohmann::json mcp_args = {{"ServerName", "\"slack\""}, {"ToolName", "\"post_message\""}};
    auto m_mcp = agy_approval::ClassifyTranscriptToolCall("call_mcp_tool", mcp_args);
    if (!m_mcp.sensitive || !m_mcp.auto_mode_review) {
      return fail("Antigravity mutating MCP tool marks auto_mode_review");
    }
  }

  // 1. 3 wrong friend-request pairing attempts must rotate code & reject with reason
  for (int i = 0; i < 3; ++i) {
    if (d.HandleFriendRequest({100 + i, "phone_1", "WRONG0", 0})) {
      return fail("wrong friend request unexpectedly accepted");
    }
  }
  if (d.ActivePairingCode().one_time_code == orig_code) return fail("3-strike code rotation");
  if (rejected_reasons.size() != 3 || rejected_reasons.back() != "PAIR_CODE_ROTATED") {
    return fail("friend request reject reasons");
  }
  PairingCode loaded_rotated;
  if (!TryLoadActivePairingCode(tmp_dir, &loaded_rotated) ||
      loaded_rotated.one_time_code != d.ActivePairingCode().one_time_code) {
    return fail("pairing.json updated on rotation");
  }

  // 2. Valid friend request accepts, locks owner_user_id, sends pair.ack & cleans QR files
  std::string valid_code = d.ActivePairingCode().one_time_code;
  if (!d.HandleFriendRequest({200, "phone_owner", valid_code, 0})) {
    return fail("valid friend request pairing");
  }
  if (!d.IsPaired() || d.OwnerUserId() != "phone_owner" || accepted_reqs.size() != 1) {
    return fail("owner lock & friend accept");
  }
  if (sent.empty() || sent.back().json.find("\"kind\":\"pair.ack\"") == std::string::npos) {
    return fail("pair.ack after friend accept");
  }
  if (fs::exists(tmp_dir + "/pairing.json", ec)) {
    return fail("pairing.json removed after accept");
  }
  // Another account's friend request after pairing must be rejected with ALREADY_PAIRED
  if (d.HandleFriendRequest({201, "phone_other", valid_code, 0}) ||
      rejected_reasons.back() != "ALREADY_PAIRED") {
    return fail("already-paired friend request rejection");
  }

  // 2b. Self-echoed outgoing messages must be ignored without replying
  size_t sent_before_echo = sent.size();
  if (d.HandleIncoming({"m11b", "104829", "phone_owner",
                        "{\"v\":1,\"kind\":\"pair.meta\",\"ts\":1}", "", 0, true, ""}) ||
      sent.size() != sent_before_echo) {
    return fail("self-echo suppression");
  }

  // 3. Stranger command must be dropped
  if (d.HandleIncoming({"m12", "stranger", "pc_1",
                        "{\"v\":1,\"kind\":\"node.sync\",\"id\":\"s1\"}", "", 12, true, ""})) {
    return fail("stranger rejection");
  }

  // 4. Owner node.sync + duplicate id dedup
  if (!d.HandleIncoming({"m13", "phone_owner", "pc_1",
                         "{\"v\":1,\"kind\":\"node.sync\",\"id\":\"sync_1\"}", "", 13, true, ""})) {
    return fail("owner node.sync");
  }
  if (d.HandleIncoming({"m14", "phone_owner", "pc_1",
                        "{\"v\":1,\"kind\":\"node.sync\",\"id\":\"sync_1\"}", "", 14, true, ""})) {
    return fail("client_msg_id dedup");
  }

  // 5. Owner cli.exec
  if (!d.HandleIncoming({"m15", "phone_owner", "pc_1",
                         "{\"v\":1,\"kind\":\"cli.exec\",\"id\":\"cli_1\",\"cwd\":\"/tmp\",\"cmd\":\"echo pocket_ok\"}",
                         "", 15, true, ""})) {
    return fail("cli.exec");
  }
  if (sent.empty() || sent.back().json.find("pocket_ok") == std::string::npos) {
    return fail("cli.exec output");
  }

  // 6. Owner pair.revoke (with uninstall:true) clears owner & invokes shutdown
  if (!d.HandleIncoming({"m16", "phone_owner", "pc_1",
                         "{\"v\":1,\"kind\":\"pair.revoke\",\"id\":\"rev_1\",\"uninstall\":true}", "", 16, true, ""})) {
    return fail("pair.revoke");
  }
  if (!d.IsRevoked() || d.IsPaired() || !shutdown_called || !uninstall_requested ||
      removed_friends.size() != 1 || removed_friends.front() != "phone_owner") {
    return fail("revoke shutdown/uninstall/remove_friend");
  }

  // 7. Direct CUSTOM pair.verify fallback (when peers are already IM friends)
  {
    std::string tmp_dir2 = tmp_dir + "_verify";
    fs::create_directories(tmp_dir2, ec);
    std::vector<OutgoingEnvelope> sent2;
    PairingCode p2 = RelayClient::GeneratePairingCode("204829");
    ConnectorDispatcher d2(tmp_dir2, p2, [&](const OutgoingEnvelope& env) {
      sent2.push_back(env);
      return true;
    });
    if (d2.HandleIncoming({"mv1", "phone_v", "pc_2",
                           "{\"v\":1,\"kind\":\"pair.verify\",\"id\":\"pv_bad\",\"code\":\"WRONG1\"}", "", 1, true, ""}) ||
        sent2.empty() || sent2.back().json.find("PAIR_CODE_INVALID") == std::string::npos) {
      return fail("pair.verify invalid code rejection");
    }
    if (!d2.HandleIncoming({"mv2", "phone_v", "pc_2",
                            "{\"v\":1,\"kind\":\"pair.verify\",\"id\":\"pv_ok\",\"code\":\"" +
                                p2.one_time_code + "\"}",
                            "", 2, true, ""}) ||
        !d2.IsPaired() || d2.OwnerUserId() != "phone_v" ||
        sent2.back().json.find("\"kind\":\"pair.ack\"") == std::string::npos) {
      return fail("pair.verify valid code lock & pair.ack");
    }
    if (d2.HandleIncoming({"mv3", "phone_other", "pc_2",
                           "{\"v\":1,\"kind\":\"pair.verify\",\"id\":\"pv_other\",\"code\":\"" +
                               p2.one_time_code + "\"}",
                           "", 3, true, ""}) ||
        sent2.back().json.find("ALREADY_PAIRED") == std::string::npos) {
      return fail("pair.verify already-paired rejection");
    }
    fs::remove_all(tmp_dir2, ec);
  }

  fs::remove_all(tmp_dir, ec);
  std::cout << "✓ selftest 全部通过（7/7：配对错3次换码 / 公钥锁主 / 陌生人拦截 / 幂等去重 / cli.exec / pair.revoke 停机 / pair.verify 好友直连配对），共发出 "
            << sent.size() << " 条协议回执。\n";
  return 0;
}

}  // namespace agent_pocket
