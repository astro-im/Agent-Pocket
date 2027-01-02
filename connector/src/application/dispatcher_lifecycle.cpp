#include "dispatcher.hpp"

#include "application/dispatcher_payloads.hpp"
#include "application/turn_approval_watcher.hpp"
#include "application/turn_message_stream.hpp"
#include "infrastructure/os/engine_helpers.hpp"
#include "infrastructure/qr/pairing_qr.hpp"
#include "shell_util.hpp"
#include "tools.hpp"

#include <algorithm>
#include <atomic>
#include <chrono>
#include <cstdio>
#include <ctime>
#include <filesystem>
#include <fstream>
#include <iostream>
#include <map>
#include <memory>
#include <mutex>
#include <sstream>
#include <thread>
#include <vector>

namespace fs = std::filesystem;

namespace agent_pocket {

using namespace dispatcher_detail;

namespace {

int64_t ParseIsoUtcSec(const std::string& iso) {
  int y = 0, mo = 0, d = 0, h = 0, mi = 0, s = 0;
  if (std::sscanf(iso.c_str(), "%d-%d-%dT%d:%d:%d", &y, &mo, &d, &h, &mi, &s) != 6) {
    return 0;
  }
  std::tm t{};
  t.tm_year = y - 1900;
  t.tm_mon = mo - 1;
  t.tm_mday = d;
  t.tm_hour = h;
  t.tm_min = mi;
  t.tm_sec = s;
#ifdef _WIN32
  time_t tt = _mkgmtime(&t);
#else
  time_t tt = timegm(&t);
#endif
  return tt > 0 ? static_cast<int64_t>(tt) : 0;
}

}  // namespace

bool ConnectorDispatcher::HandleLifecycleCommand(const std::string& kind,
                                                 const IncomingCustomEvent& ev) {
  if (kind == "connector.update") {
    static std::atomic<bool> update_in_progress{false};
    bool expected = false;
    if (!update_in_progress.compare_exchange_strong(expected, true)) {
      SendReply(owner_user_id_, "connector.updated",
                "{\"ok\":false,\"message\":\"桌面端正在执行更新，请稍候…\"}", true, false);
      return true;
    }
    std::string to_uid = owner_user_id_;
    auto send_fn = send_fn_;
    auto on_restart = on_restart_requested_;
    std::thread([to_uid, send_fn, on_restart]() {
      auto notify_phone = [&](bool ok, const std::string& msg) {
        if (!send_fn) return;
        std::ostringstream os;
        os << "{\"v\":1,\"kind\":\"connector.updated\",\"ts\":" << NowMs()
           << ",\"payload\":{\"ok\":" << (ok ? "true" : "false")
           << ",\"message\":\"" << JsonEscape(msg) << "\"}}";
        send_fn({to_uid, os.str(), true, true});
      };

#ifdef _WIN32
      // Windows locks the running agent-pocket.exe; spawn a detached updater that waits
      // for this process to exit, installs the latest release, and restarts agent-pocket up.
      notify_phone(true, "已触发远程更新，Windows 桌面端正在后台下载安装并自动重启（约 10~15 秒）…");
      std::this_thread::sleep_for(std::chrono::milliseconds(500));
      std::string ps_cmd =
          "Start-Sleep -Seconds 2; "
          "Get-Process -Name agent-pocket -ErrorAction SilentlyContinue | "
          "Stop-Process -Force -ErrorAction SilentlyContinue; "
          "Start-Sleep -Milliseconds 500; "
          "try { irm 'https://agent-pocket-9h6wm4-public-bj.oss-cn-beijing.aliyuncs.com/releases/install.ps1' -TimeoutSec 15 | iex } "
          "catch { irm 'https://github.com/astro-im/Agent-Pocket/releases/latest/download/install.ps1' | iex }";
      std::string detached =
          "start \"\" /b powershell -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -Command \"" +
          ps_cmd + "\"";
      std::system(detached.c_str());
      if (on_restart) {
        on_restart();
      } else {
        update_in_progress.store(false);
      }
      return;
#else
      std::string repo_dir = AGENT_POCKET_REPO_DIR;
      if (repo_dir.empty() || !PathExists(repo_dir + "/.git")) {
        repo_dir = HomeDir() + "/workspace/Agent-Pocket";
      }
      ExecResult r;
      if (PathExists(repo_dir + "/.git") && PathExists(repo_dir + "/connector/build")) {
        r = RunCommand(
            "git pull --ff-only && "
            "cmake -S connector -B connector/build && "
            "cmake --build connector/build --target agent-pocket -j && "
            "bash connector/scripts/install.sh --no-run",
            repo_dir, 90000);
      } else {
        r = RunCommand(
            "(curl -fsSL --retry 2 --connect-timeout 8 "
            "'https://agent-pocket-9h6wm4-public-bj.oss-cn-beijing.aliyuncs.com/releases/install.sh' "
            "|| curl -fsSL --retry 2 --connect-timeout 10 "
            "'https://github.com/astro-im/Agent-Pocket/releases/latest/download/install.sh') "
            "| bash -s -- --no-run",
            "", 90000);
      }

      if (r.exit_code != 0) {
        std::string err_detail = Trim(r.stderr_text.empty() ? r.stdout_text : r.stderr_text);
        if (err_detail.size() > 300) {
          err_detail = err_detail.substr(err_detail.size() - 300);
        }
        notify_phone(false, "更新失败：" + err_detail);
        update_in_progress.store(false);
        return;
      }

      notify_phone(true, "桌面端 Connector 与插件已更新完成，正在自动重启生效（约 3 秒）…");
      std::this_thread::sleep_for(std::chrono::milliseconds(500));

      bool managed_by_service = false;
#ifdef __APPLE__
      {
        const char* xpc = std::getenv("XPC_SERVICE_NAME");
        if (xpc && std::string(xpc) == "com.agentpocket.connector") {
          managed_by_service = true;
        }
      }
#else
      {
        const char* inv = std::getenv("INVOCATION_ID");
        if (inv && *inv != '\0') {
          managed_by_service = true;
        }
      }
#endif

      if (!managed_by_service) {
        std::string bin_path = HomeDir() + "/.local/bin/agent-pocket";
        std::string log_path = HomeDir() + "/.agent-pocket/connector.log";
        std::string restart_script;
#ifdef __APPLE__
        std::string plist = HomeDir() + "/Library/LaunchAgents/com.agentpocket.connector.plist";
        if (PathExists(plist)) {
          restart_script =
              "sleep 1; "
              "pkill -f 'agent-pocket up' >/dev/null 2>&1 || true; "
              "sleep 0.3; "
              "uid=$(id -u); "
              "launchctl kickstart -k \"gui/${uid}/com.agentpocket.connector\" >/dev/null 2>&1 || "
              "(launchctl bootout \"gui/${uid}\" " + ShellQuote(plist) + " >/dev/null 2>&1 || true; "
              "launchctl bootstrap \"gui/${uid}\" " + ShellQuote(plist) + " >/dev/null 2>&1 || "
              "launchctl load -w " + ShellQuote(plist) + " >/dev/null 2>&1 || "
              "nohup " + ShellQuote(bin_path) + " up >> " + ShellQuote(log_path) + " 2>&1 < /dev/null &)";
        } else {
          restart_script =
              "sleep 1; "
              "pkill -f 'agent-pocket up' >/dev/null 2>&1 || true; "
              "sleep 0.3; "
              "nohup " + ShellQuote(bin_path) + " up >> " + ShellQuote(log_path) + " 2>&1 < /dev/null &";
        }
#else
        std::string svc = HomeDir() + "/.config/systemd/user/agent-pocket.service";
        if (PathExists(svc)) {
          restart_script =
              "sleep 1; "
              "pkill -f 'agent-pocket up' >/dev/null 2>&1 || true; "
              "sleep 0.3; "
              "systemctl --user restart agent-pocket.service >/dev/null 2>&1 || "
              "nohup " + ShellQuote(bin_path) + " up >> " + ShellQuote(log_path) + " 2>&1 < /dev/null &";
        } else {
          restart_script =
              "sleep 1; "
              "pkill -f 'agent-pocket up' >/dev/null 2>&1 || true; "
              "sleep 0.3; "
              "nohup " + ShellQuote(bin_path) + " up >> " + ShellQuote(log_path) + " 2>&1 < /dev/null &";
        }
#endif
        std::string detached = "nohup /bin/sh -c " + ShellQuote(restart_script) + " >/dev/null 2>&1 < /dev/null &";
        std::system(detached.c_str());
      }

      if (on_restart) {
        on_restart();
      } else {
        update_in_progress.store(false);
      }
#endif
    }).detach();
    return true;
  }

  if (kind == "tool.launch") {
    std::string tool = ExtractJsonStringField(ev.custom_data, "tool");
    std::string to_uid = owner_user_id_;
    auto send_fn = send_fn_;
    std::thread([this, tool, to_uid, send_fn]() {
      auto res = LaunchDesktopTool(tool);
      if (send_fn) {
        std::ostringstream os;
        os << "{\"v\":1,\"kind\":\"tool.launched\",\"ts\":" << NowMs()
           << ",\"payload\":{\"ok\":" << (res.ok ? "true" : "false")
           << ",\"tool\":\"" << JsonEscape(tool) << "\""
           << ",\"message\":\"" << JsonEscape(res.ok ? res.reply_text : res.error_message) << "\""
           << ",\"code\":\"" << JsonEscape(res.error_code) << "\"}}";
        send_fn({to_uid, os.str(), true, true});
      }
      if (!res.ok) return;
      // Poll shortly after launch so the phone UI updates to ready as soon as the app comes up.
      for (int wait_sec : {3, 4}) {
        std::this_thread::sleep_for(std::chrono::seconds(wait_sec));
        if (revoked_) return;
        auto cur_tools = RunFourToolDoctor();
        std::string sig = BuildToolsSig(cur_tools);
        bool changed = false;
        {
          std::lock_guard<std::mutex> lk(watch_mu_);
          if (sig != watch_tools_sig_) {
            watch_tools_sig_ = sig;
            changed = true;
          }
        }
        if (changed) {
          PushNodeToolsUpdate(to_uid, cur_tools, /*need_persist=*/false);
        }
      }
    }).detach();
    return true;
  }

  if (kind == "tool.login") {
    std::string tool = ExtractJsonStringField(ev.custom_data, "tool");
    std::string to_uid = owner_user_id_;
    auto send_fn = send_fn_;
    uint64_t gen = 0;
    {
      std::lock_guard<std::mutex> lk(watch_mu_);
      gen = ++login_watch_gen_[tool];
    }
    std::thread([this, tool, to_uid, send_fn, gen]() {
      auto res = TriggerToolLogin(tool);
      if (send_fn) {
        std::ostringstream os;
        os << "{\"v\":1,\"kind\":\"tool.login_started\",\"ts\":" << NowMs()
           << ",\"payload\":{\"ok\":" << (res.ok ? "true" : "false")
           << ",\"tool\":\"" << JsonEscape(tool) << "\""
           << ",\"message\":\"" << JsonEscape(res.ok ? res.reply_text : res.error_message) << "\""
           << ",\"code\":\"" << JsonEscape(res.error_code) << "\"}}";
        send_fn({to_uid, os.str(), true, true});
      }
      if (!res.ok) return;
      // Poll up to ~120s (every 4s) so the phone UI automatically flips to ready
      // right after the user clicks Authorize in the desktop browser.
      for (int i = 0; i < 30; ++i) {
        std::this_thread::sleep_for(std::chrono::seconds(i == 0 ? 3 : 4));
        if (revoked_) return;
        {
          std::lock_guard<std::mutex> lk(watch_mu_);
          if (login_watch_gen_[tool] != gen) return;
        }
        auto cur_tools = RunFourToolDoctor();
        bool tool_ready = false;
        for (const auto& t : cur_tools) {
          if (t.id == tool && t.state == ToolState::kReady) {
            tool_ready = true;
            break;
          }
        }
        std::string sig = BuildToolsSig(cur_tools);
        bool changed = false;
        {
          std::lock_guard<std::mutex> lk(watch_mu_);
          if (sig != watch_tools_sig_) {
            watch_tools_sig_ = sig;
            changed = true;
          }
        }
        if (changed || tool_ready) {
          PushNodeToolsUpdate(to_uid, cur_tools, /*need_persist=*/false);
          if (tool_ready) return;
        }
      }
    }).detach();
    return true;
  }

  return false;

}

void ConnectorDispatcher::MarkPhoneActivity(const std::string& tool, const std::string& sid) {
  if (tool.empty() || sid.empty()) return;
  std::lock_guard<std::mutex> lk(watch_mu_);
  phone_recent_sec_[tool + ":" + sid] = NowSec();
}

void ConnectorDispatcher::SyncWatchAssistantWatermark(const std::string& tool,
                                                      const std::string& sid,
                                                      size_t assistant_count,
                                                      const std::string& last_text,
                                                      const std::string& client_sid,
                                                      bool release_phone_window) {
  if (tool.empty() || sid.empty()) return;
  std::lock_guard<std::mutex> lk(watch_mu_);
  std::string k = tool + ":" + sid;
  watch_assistant_count_[k] = assistant_count;
  if (!last_text.empty()) {
    watch_last_reply_[k] =
        std::to_string(std::hash<std::string>{}(last_text)) + ":" +
        std::to_string(last_text.size());
  } else if (assistant_count == 0) {
    watch_last_reply_.erase(k);
  }
  if (!client_sid.empty()) {
    watch_client_sid_[k] = client_sid;
  }
  if (release_phone_window) {
    phone_recent_sec_.erase(k);
    watch_needs_recheck_.insert(k);
  }
}

void ConnectorDispatcher::PollDesktopActivity() {
  if (revoked_.load()) return;
  std::string cur_owner;
  PairingCode refreshed;
  bool rotated = false;
  {
    std::lock_guard<std::mutex> plk(pair_mu_);
    cur_owner = owner_user_id_;
    if (cur_owner.empty() && !pairing_.endpoint_short_id.empty() &&
        NowSec() > pairing_.expires_at_sec) {
      pairing_ = RelayClient::GeneratePairingCode(pairing_.endpoint_short_id);
      WritePairingQrFiles(state_dir_, pairing_);
      refreshed = pairing_;
      rotated = true;
    }
  }
  if (cur_owner.empty()) {
    if (rotated) {
      std::cout << "\n  [自动续期] 原配对码已满 10 分钟，已生成新配对码: "
                << refreshed.Formatted() << "\n"
                << RenderPairingQrTerminal(refreshed, "    ") << std::flush;
    }
    return;
  }

  auto sessions = ListToolSessions("all", 10);

  std::lock_guard<std::mutex> lk(watch_mu_);
  if (!watcher_initialized_) {
    for (const auto& s : sessions) {
      std::string k = s.tool_id + ":" + s.session_id;
      watch_updated_[k] = s.updated_at;
      watch_status_[k] = s.status;
    }
    auto init_tools = RunFourToolDoctor();
    watch_tools_sig_ = BuildToolsSig(init_tools);
    watcher_initialized_ = true;
    // Populate 4-topic cache and push initial meta/tools/projects/sessions on startup.
    RefreshNodeSnapshotCache(true, true, &init_tools);
    PushAllNodeTopics(cur_owner, /*need_persist=*/false);
    return;
  }

  // Every ~40s (8 * 5s), check if any tool readiness or app running state changed.
  ++watch_poll_count_;
  if (watch_poll_count_ % 120 == 0) {
    RotateLogFileIfNeeded(HomeDir() + "/.agent-pocket/connector.log");
  }
  if (watch_poll_count_ % 8 == 0) {
    auto cur_tools = RunFourToolDoctor();
    std::string sig = BuildToolsSig(cur_tools);
    if (sig != watch_tools_sig_) {
      watch_tools_sig_ = sig;
      PushNodeToolsUpdate(cur_owner, cur_tools, /*need_persist=*/false);
    }
    PushNodeProjectsSessionsIfChanged(cur_owner, /*need_persist=*/false);
  }

  // Lazy-load projects with a 30s cache only if a session actually changed and needs notification.
  static std::vector<ProjectSummary> cached_projects;
  static int64_t cached_projects_sec = 0;
  bool projects_loaded = false;
  std::vector<ProjectSummary> projects;
  auto resolve_project = [&](const SessionSummary& s, std::string* out_name, std::string* out_path) {
    if (!projects_loaded) {
      int64_t now_s = NowSec();
      if (cached_projects.empty() || (now_s - cached_projects_sec) >= 30) {
        cached_projects = ListToolProjects("all");
        cached_projects_sec = now_s;
      }
      projects = cached_projects;
      projects_loaded = true;
    }
    *out_name = s.project_path;
    *out_path = s.project_path;
    for (const auto& p : projects) {
      if (p.tool_id == s.tool_id &&
          (p.id == s.project_path || p.path == s.project_path ||
           (!p.name.empty() && s.project_path.find(p.name) != std::string::npos))) {
        *out_name = p.name;
        if (!p.path.empty()) *out_path = p.path;
        break;
      }
    }
    if (*out_name == "outside-of-project") *out_name = "未归属项目";
  };

  std::unordered_set<std::string> current_keys;
  current_keys.reserve(sessions.size());
  for (const auto& s : sessions) {
    current_keys.insert(s.tool_id + ":" + s.session_id);
  }
  for (auto it = watch_pending_new_.begin(); it != watch_pending_new_.end();) {
    if (current_keys.find(*it) == current_keys.end()) {
      it = watch_pending_new_.erase(it);
    } else {
      ++it;
    }
  }
  for (auto it = watch_needs_recheck_.begin(); it != watch_needs_recheck_.end();) {
    if (current_keys.find(*it) == current_keys.end()) {
      it = watch_needs_recheck_.erase(it);
    } else {
      ++it;
    }
  }
  auto prune_map = [&](std::unordered_map<std::string, std::string>& m) {
    if (m.size() <= 256) return;
    for (auto it = m.begin(); it != m.end();) {
      if (current_keys.find(it->first) == current_keys.end()) {
        it = m.erase(it);
      } else {
        ++it;
      }
    }
  };
  prune_map(watch_updated_);
  prune_map(watch_status_);
  prune_map(watch_last_reply_);
  if (watch_assistant_count_.size() > 256) {
    for (auto it = watch_assistant_count_.begin(); it != watch_assistant_count_.end();) {
      if (current_keys.find(it->first) == current_keys.end()) {
        it = watch_assistant_count_.erase(it);
      } else {
        ++it;
      }
    }
  }
  prune_map(watch_last_approval_);
  prune_map(watch_candidate_approval_);
  prune_map(watch_last_question_);
  prune_map(watch_client_sid_);

  int64_t now = NowSec();
  if (phone_recent_sec_.size() > 64) {
    for (auto it = phone_recent_sec_.begin(); it != phone_recent_sec_.end();) {
      if (now - it->second > 120) {
        it = phone_recent_sec_.erase(it);
      } else {
        ++it;
      }
    }
  }
  for (const auto& s : sessions) {
    std::string k = s.tool_id + ":" + s.session_id;
    auto pit = phone_recent_sec_.find(k);
    bool phone_active = (pit != phone_recent_sec_.end() && (now - pit->second) < 20);

    bool is_new = (watch_updated_.find(k) == watch_updated_.end());
    bool was_pending = (watch_pending_new_.find(k) != watch_pending_new_.end());
    bool needs_recheck = (watch_needs_recheck_.find(k) != watch_needs_recheck_.end());
    bool updated_changed = (!is_new && watch_updated_[k] != s.updated_at);
    bool prev_running = (!is_new && watch_status_[k] == "RUN_STATE_RUNNING");
    bool now_running = (s.status == "RUN_STATE_RUNNING");
    bool started_running = (!is_new && !prev_running && now_running);
    bool finished_running = (prev_running && !now_running);

    watch_updated_[k] = s.updated_at;
    watch_status_[k] = s.status;

    bool tracked_a = (watch_last_approval_.find(k) != watch_last_approval_.end() &&
                      !watch_last_approval_[k].empty());
    bool tracked_q = (watch_last_question_.find(k) != watch_last_question_.end() &&
                      !watch_last_question_[k].empty());

    // Always reconcile tracked pending approvals/questions immediately when resolved on desktop,
    // even before s.updated_at ticks or while phone_active window is still warm.
    if (tracked_a) {
      auto cur_a = DetectPendingToolApproval(s.tool_id, s.session_id);
      if (!IsValidPendingApproval(s.tool_id, s.session_id, cur_a)) {
        watch_candidate_approval_.erase(k);
        std::string prev_csid, prev_a;
        if (ConsumeClearedApprovalLocked(s.tool_id, s.session_id, &prev_csid, &prev_a)) {
          SendReply(owner_user_id_, "approval.resolved",
                    "{\"session_id\":\"" + JsonEscape(prev_csid) +
                        "\",\"tool\":\"" + JsonEscape(s.tool_id) +
                        "\",\"runtime_session_id\":\"" + JsonEscape(s.session_id) +
                        "\",\"approval_id\":\"" +
                        JsonEscape(ExtractJsonStringField(prev_a, "approval_id")) +
                        "\",\"decision\":\"" +
                        JsonEscape(ApprovalResolvedDecision(s.tool_id, s.session_id)) +
                        "\",\"running\":" + (now_running ? "true" : "false") + "}",
                    true, false);
        }
      }
    }
    if (tracked_q) {
      auto cur_q = DetectPendingToolQuestion(s.tool_id, s.session_id);
      if (!cur_q.found) {
        std::string prev_csid, prev_q;
        if (ConsumeClearedQuestionLocked(s.tool_id, s.session_id, &prev_csid, &prev_q)) {
          std::string desktop_ans;
          for (const auto& m : ReadToolSession(s.tool_id, s.session_id, 4)) {
            if (m.role == "user" && m.text.rfind("A1:", 0) == 0) desktop_ans = m.text;
          }
          SendReply(owner_user_id_, "question.resolved",
                    "{\"session_id\":\"" + JsonEscape(prev_csid) +
                        "\",\"tool\":\"" + JsonEscape(s.tool_id) +
                        "\",\"runtime_session_id\":\"" + JsonEscape(s.session_id) +
                        "\",\"resolved_by\":\"desktop\",\"answer\":\"" +
                        JsonEscape(desktop_ans) + "\",\"running\":" +
                        (now_running ? "true" : "false") + "}",
                    true, false);
        }
      }
    }

    if (phone_active) {
      if ((updated_changed || started_running || finished_running) &&
          (watch_assistant_count_.count(k) > 0 || !watch_last_reply_[k].empty())) {
        watch_needs_recheck_.insert(k);
      }
      watch_pending_new_.erase(k);
      continue;
    }

    std::string custom_title = GetCustomSessionTitle(s.tool_id, s.session_id);
    std::string eff_title = custom_title.empty() ? s.title : custom_title;
    if (IsTemporarySessionTitle(eff_title)) {
      watch_pending_new_.erase(k);
      watch_needs_recheck_.erase(k);
      continue;
    }

    if (is_new) {
      // Debounce brand-new desktop sessions by one poll cycle (~4s) so short-lived
      // smoke-test / temporary sessions deleted right away are never pushed to the phone.
      watch_pending_new_.insert(k);
      continue;
    }

    if (was_pending && !updated_changed && !started_running && !finished_running &&
        !now_running) {
      int64_t upd_sec = ParseIsoUtcSec(s.updated_at);
      if (upd_sec > 0 && (now - upd_sec) > 300) {
        // Historical session discovered after tool startup or daemon/disk fallback switch:
        // record its watermark silently without spamming stale session.notify messages.
        watch_pending_new_.erase(k);
        auto init_msgs = ReadToolSession(s.tool_id, s.session_id, 10000);
        auto init_asst = TurnMessageTracker::ExtractAssistantMessages(init_msgs);
        watch_assistant_count_[k] = init_asst.size();
        if (!init_asst.empty()) {
          const std::string& tail = init_asst.back();
          watch_last_reply_[k] =
              std::to_string(std::hash<std::string>{}(tail)) + ":" + std::to_string(tail.size());
        }
        continue;
      }
    }

    bool has_state_change =
        was_pending || needs_recheck || updated_changed || started_running || finished_running;
    bool check_live_interaction = now_running && ToolSupportsInteractivePrompts(s.tool_id);
    if (!has_state_change && !check_live_interaction) continue;
    watch_pending_new_.erase(k);

    std::string proj_name, proj_path;
    resolve_project(s, &proj_name, &proj_path);
    auto cit = watch_client_sid_.find(k);
    std::string client_sid = (cit != watch_client_sid_.end() && !cit->second.empty())
                                 ? cit->second
                                 : ("r_" + s.tool_id + "_" + s.session_id);

    // 1. Check if a session paused on an approval request or user choice prompt
    if (ToolSupportsInteractivePrompts(s.tool_id)) {
      auto emit_interaction = [&](const char* kind_name, const PendingInteraction& pi) {
        SendReply(owner_user_id_, kind_name,
                  "{\"session_id\":\"" + JsonEscape(client_sid) + "\",\"tool\":\"" +
                      JsonEscape(s.tool_id) + "\",\"runtime_session_id\":\"" +
                      JsonEscape(s.session_id) + "\",\"title\":\"" + JsonEscape(eff_title) +
                      "\",\"project_name\":\"" + JsonEscape(proj_name) + "\",\"project_path\":\"" +
                      JsonEscape(proj_path) + "\",\"can_reply_remotely\":" +
                      (pi.can_reply_remotely ? "true" : "false") + ",\"data\":" + pi.data_json + "}",
                  true, true);
      };
      auto pending_a = DetectPendingToolApproval(s.tool_id, s.session_id);
      if (IsValidPendingApproval(s.tool_id, s.session_id, pending_a)) {
        std::string aid = Trim(ExtractJsonStringField(pending_a.data_json, "approval_id"));
        bool already_tracked =
            (watch_last_approval_.find(k) != watch_last_approval_.end() &&
             watch_last_approval_[k] == pending_a.data_json);
        bool blocked_on_approval = already_tracked;
        if (!already_tracked) {
          bool require_confirm_poll = IsNativeOrHeuristicApproval(pending_a);
          bool confirmed_ready = false;
          if (require_confirm_poll) {
            if (!now_running) {
              watch_candidate_approval_.erase(k);
            } else if (watch_candidate_approval_[k] != aid) {
              watch_candidate_approval_[k] = aid;
            } else {
              confirmed_ready = true;
            }
          } else {
            auto confirmed =
                ConfirmPendingToolApproval(s.tool_id, s.session_id, pending_a, 250);
            if (confirmed.found) {
              pending_a = std::move(confirmed);
              confirmed_ready = true;
            } else {
              watch_candidate_approval_.erase(k);
            }
          }
          if (confirmed_ready) {
            watch_candidate_approval_.erase(k);
            if (RememberPendingApprovalLocked(s.tool_id, s.session_id, client_sid,
                                              pending_a.data_json)) {
              emit_interaction("approval.request", pending_a);
            }
            blocked_on_approval = true;
          }
        }
        if (blocked_on_approval) continue;
      } else {
        watch_candidate_approval_.erase(k);
      }
      if (has_state_change || now_running) {
        auto pending_q = DetectPendingToolQuestion(s.tool_id, s.session_id);
        if (pending_q.found) {
          std::string q_sig =
              (pending_q.can_reply_remotely ? "1:" : "0:") + pending_q.data_json;
          if (RememberPendingQuestionLocked(s.tool_id, s.session_id, client_sid, q_sig)) {
            emit_interaction("question.request", pending_q);
          }
          continue;
        }
      }
    }

    if (!has_state_change) continue;
    watch_needs_recheck_.erase(k);

    // 2. Check for new assistant replies (emitted one-by-one in order) or run-state transition
    auto msgs = ReadToolSession(s.tool_id, s.session_id, 10000);
    auto cnt_it = watch_assistant_count_.find(k);
    size_t new_count = 0;
    std::string new_sig;
    auto to_emit = TurnMessageTracker::CollectDesktopNotifyMessages(
        msgs, cnt_it != watch_assistant_count_.end(),
        cnt_it != watch_assistant_count_.end() ? cnt_it->second : 0,
        watch_last_reply_[k], &new_count, &new_sig);
    if (!to_emit.empty()) {
      watch_assistant_count_[k] = new_count;
      watch_last_reply_[k] = new_sig;
    }

    bool notified = !to_emit.empty();
    for (size_t i = 0; i < to_emit.size(); ++i) {
      bool is_last = (i + 1 == to_emit.size());
      SendReply(owner_user_id_, "session.notify",
                "{\"session_id\":\"" + JsonEscape(client_sid) +
                    "\",\"tool_id\":\"" + JsonEscape(s.tool_id) +
                    "\",\"runtime_session_id\":\"" + JsonEscape(s.session_id) +
                    "\",\"title\":\"" + JsonEscape(eff_title) +
                    "\",\"project_name\":\"" + JsonEscape(proj_name) +
                    "\",\"project_path\":\"" + JsonEscape(proj_path) +
                    "\",\"updated_at\":\"" + JsonEscape(s.updated_at) +
                    "\",\"running\":" + (now_running ? "true" : "false") +
                    ",\"message_seq\":" + std::to_string(to_emit[i].first) +
                    ",\"silent\":" + (is_last ? "false" : "true") +
                    ",\"markdown\":\"" + JsonEscape(to_emit[i].second) + "\"}",
                true, is_last);
    }
    if (!notified && (started_running || finished_running)) {
      SendReply(owner_user_id_, "session.status",
                "{\"session_id\":\"" + JsonEscape(client_sid) +
                    "\",\"tool_id\":\"" + JsonEscape(s.tool_id) +
                    "\",\"runtime_session_id\":\"" + JsonEscape(s.session_id) +
                    "\",\"updated_at\":\"" + JsonEscape(s.updated_at) +
                    "\",\"running\":" + (now_running ? "true" : "false") + "}",
                false, false);
    }
  }
}

}  // namespace agent_pocket
