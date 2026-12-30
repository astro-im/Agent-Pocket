#include "infrastructure/engines/stream_cli_engine_base.hpp"

#include "infrastructure/storage/jsonl_mirror_store.hpp"
#include "shell_util.hpp"

#include <sstream>

namespace agent_pocket {

ActionResult StreamCliEngineBase::CreateSession(const std::string& cwd,
                                                const std::string& prompt,
                                                const std::string& title,
                                                const std::string& /*project_id*/,
                                                const ToolProgressFn& on_progress,
                                                const SessionOptions& options) {
  std::string effective_cwd;
  std::string dir_err;
  if (!JsonlMirrorStore::EnsureWorkspaceDir(cwd, &effective_cwd, &dir_err)) {
    ActionResult err_res;
    err_res.tool_id = Id();
    err_res.mode = ExecutionMode();
    err_res.error_code = "WORKDIR_CREATE_FAILED";
    err_res.error_message = dir_err;
    err_res.fix_hint = "请检查目录路径与读写权限，或通过「浏览」选择有效目录后重试";
    return err_res;
  }
  ActionResult sr = SendMessage("", effective_cwd, prompt, "", on_progress, options);
  if (sr.ok && !sr.session_id.empty() && !title.empty()) {
    JsonlMirrorStore::AppendTurn(Id(), sr.session_id, sr.session_id, effective_cwd, title,
                                 false, "", "");
  }
  return sr;
}

ActionResult StreamCliEngineBase::SendMessage(const std::string& session_id,
                                              const std::string& cwd,
                                              const std::string& prompt,
                                              const std::string& /*mode_override*/,
                                              const ToolProgressFn& on_progress,
                                              const SessionOptions& options) {
  ActionResult res;
  res.tool_id = Id();
  res.session_id = session_id;
  res.mode = ExecutionMode();

  if (!IsCliAvailable()) {
    res.error_code = "TOOL_NOT_READY";
    res.error_message = CliMissingMessage();
    res.fix_hint = InstallHint();
    return res;
  }
  if (!IsCliLoggedIn()) {
    res.error_code = "AUTH_REQUIRED";
    res.error_message = AuthRequiredMessage();
    res.fix_hint = LoginHint();
    return res;
  }

  std::string effective_cwd = JsonlMirrorStore::ResolveWorkspaceDir(cwd);
  MirrorMeta meta = JsonlMirrorStore::ReadMeta(Id(), session_id);
  if (cwd.empty() && !meta.cwd.empty() && PathExists(meta.cwd)) {
    effective_cwd = meta.cwd;
  }

  bool is_handoff = meta.is_handoff;
  std::string resume_sid;
  std::string actual_prompt = prompt;
  if (!meta.cli_sid.empty()) {
    resume_sid = meta.cli_sid;
  } else if (!session_id.empty()) {
    if (RequiresFirstTurnHandoff(session_id)) {
      is_handoff = true;
      actual_prompt = BuildHandoffPrompt(session_id, prompt);
    } else {
      resume_sid = session_id;
    }
  }

  PrepareBeforeTurn();
  TurnRunOutput out =
      RunStreamTurn(session_id, resume_sid, effective_cwd, actual_prompt, options, on_progress);
  if (!out.ok && !out.auth_error && !out.timed_out && !session_id.empty() &&
      meta.cli_sid.empty() && !is_handoff && RetryWithHandoffOnResumeFailure()) {
    is_handoff = true;
    actual_prompt = BuildHandoffPrompt(session_id, prompt);
    out = RunStreamTurn(session_id, "", effective_cwd, actual_prompt, options, on_progress);
  }
  if (!out.ok && !out.auth_error && !out.timed_out &&
      PrepareRetryAfterTurnFailure(out.error_text)) {
    out = RunStreamTurn(session_id, is_handoff ? "" : resume_sid, effective_cwd, actual_prompt,
                        options, on_progress);
  }

  if (out.auth_error) {
    res.error_code = "AUTH_REQUIRED";
    res.error_message = AuthRequiredMessage();
    res.fix_hint = LoginHint();
    return res;
  }

  std::string logical_sid = session_id.empty() ? out.cli_sid : session_id;
  std::string mirror_title =
      !meta.title.empty()
          ? meta.title
          : (session_id.empty() ? JsonlMirrorStore::TruncateUtf8Safe(prompt, 48) : std::string());
  res.session_id = logical_sid;
  if (out.timed_out) {
    if (!out.reply_text.empty()) {
      res.ok = true;
      res.reply_text =
          out.reply_text + "\n\n（" + DisplayName() + " 本轮执行超过 30 分钟，已中止，以上为已产出内容）";
      JsonlMirrorStore::AppendTurn(Id(), logical_sid, out.cli_sid, effective_cwd, mirror_title,
                                   is_handoff, prompt, res.reply_text);
      return res;
    }
    res.error_code = "TIMEOUT";
    res.error_message = DisplayName() + " 本轮执行超过 30 分钟仍未结束，已中止";
    return res;
  }

  if (out.ok && !logical_sid.empty()) {
    res.ok = true;
    res.reply_text =
        out.reply_text.empty() ? (DisplayName() + " 已执行完成（无文本回复）") : out.reply_text;
    JsonlMirrorStore::AppendTurn(Id(), logical_sid, out.cli_sid, effective_cwd, mirror_title,
                                 is_handoff, prompt, res.reply_text);
    return res;
  }

  res.error_code = "SEND_FAILED";
  std::string err = JsonlMirrorStore::TruncateUtf8Safe(out.error_text, 800);
  res.error_message =
      err.empty() ? (DisplayName() + " 进程异常退出（exit=" + std::to_string(out.exit_code) + "）") : err;
  return res;
}

ActionResult StreamCliEngineBase::DeleteSession(const std::string& session_id) {
  return JsonlMirrorStore::SoftDelete(Id(), session_id);
}

std::string StreamCliEngineBase::BuildHandoffPrompt(const std::string& session_id,
                                                    const std::string& prompt) {
  auto history = ReadSession(session_id, 8);
  if (history.empty()) return prompt;
  std::ostringstream ctx;
  ctx << HandoffContextHeader() << "\n";
  for (const auto& m : history) {
    ctx << (m.role == "user" ? "用户: " : "助手: ")
        << JsonlMirrorStore::TruncateUtf8Safe(m.text, 1200) << "\n";
  }
  ctx << "\n[用户来自手机的新指令]\n" << prompt;
  return ctx.str();
}

StreamCliEngineBase::TurnRunOutput StreamCliEngineBase::RunStreamTurn(
    const std::string& logical_session_id,
    const std::string& resume_sid,
    const std::string& effective_cwd,
    const std::string& actual_prompt,
    const SessionOptions& options,
    const ToolProgressFn& on_progress) const {
  TurnRunOutput out;
  std::string cmd = BuildTurnCommand(resume_sid, effective_cwd, actual_prompt, options);
  constexpr int kTurnTimeoutMs = 30 * 60 * 1000;

  std::string accumulated;
  std::string result_text;
  std::string runtime_sid = resume_sid;
  bool result_is_error = false;
  bool got_result = false;

  auto on_line = [&](const std::string& line) {
    if (line.empty() || line[0] != '{') return;
    StreamEventSlice custom;
    if (ParseStreamJsonLine(line, &custom)) {
      if (!custom.session_id.empty()) runtime_sid = custom.session_id;
      if (!Trim(custom.assistant_text).empty()) {
        if (!accumulated.empty()) accumulated += "\n\n";
        accumulated += custom.assistant_text;
        std::string report_sid = logical_session_id.empty() ? runtime_sid : logical_session_id;
        if (on_progress) on_progress(report_sid, accumulated);
      }
      if (custom.has_result) {
        got_result = true;
        result_is_error = custom.result_is_error;
        if (!custom.result_text.empty()) result_text = custom.result_text;
      }
      return;
    }
    std::string type = ExtractJsonStringField(line, "type");
    std::string sid = ExtractJsonStringField(line, "session_id");
    if (!sid.empty()) runtime_sid = sid;
    if (type == "assistant") {
      std::string text = JsonlMirrorStore::ExtractStreamJsonAssistantText(line);
      if (Trim(text).empty()) return;
      if (!accumulated.empty()) accumulated += "\n\n";
      accumulated += text;
      std::string report_sid = logical_session_id.empty() ? runtime_sid : logical_session_id;
      if (on_progress) on_progress(report_sid, accumulated);
    } else if (type == "result") {
      got_result = true;
      result_text = ExtractJsonStringField(line, "result");
      if (result_text.empty()) result_text = ExtractJsonStringField(line, "error");
      if (result_text.empty()) result_text = ExtractJsonStringField(line, "errors");
      if (result_text.empty()) {
        size_t epos = line.find("\"errors\"");
        if (epos != std::string::npos) {
          size_t lb = line.find('[', epos);
          size_t q1 = (lb != std::string::npos) ? line.find('"', lb + 1) : std::string::npos;
          size_t q2 = (q1 != std::string::npos) ? line.find('"', q1 + 1) : std::string::npos;
          if (q1 != std::string::npos && q2 != std::string::npos && q2 > q1 + 1) {
            result_text = line.substr(q1 + 1, q2 - q1 - 1);
          }
        }
      }
      result_is_error = ExtractJsonBoolField(line, "is_error", false);
    }
  };

  auto r = RunCommand(cmd, effective_cwd, kTurnTimeoutMs, false, on_line);
  out.exit_code = r.exit_code;
  out.timed_out = r.timed_out;
  out.cli_sid = runtime_sid;
  out.auth_error = IsAuthErrorOutput(r.stdout_text + r.stderr_text);
  out.reply_text = !accumulated.empty() ? accumulated : Trim(result_text);
  if (r.exit_code == 0 && !result_is_error && !out.auth_error) {
    out.ok = true;
    return out;
  }
  std::string err = got_result && result_is_error ? Trim(result_text) : Trim(r.stderr_text);
  if (err.empty()) err = Trim(r.stdout_text);
  out.error_text = err;
  return out;
}

}  // namespace agent_pocket
