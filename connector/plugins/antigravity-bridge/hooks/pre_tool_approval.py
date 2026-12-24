#!/usr/bin/env python3
"""Antigravity PreToolUse approval hook for Agent-Pocket managed sessions.

Only activates for conversations marked active by Agent-Pocket
(~/.agent-pocket/agy-bridge/sessions/<cid>.active). Desktop-only sessions pass
through immediately without interference.
"""
import json
import os
import re
import signal
import sys
import time
import uuid
from pathlib import Path
from typing import Optional

try:
    from sync_endpoint import sync_endpoint
except Exception:
    sync_endpoint = None

BRIDGE_DIR = Path.home() / ".agent-pocket" / "agy-bridge"
SESSIONS_DIR = BRIDGE_DIR / "sessions"
PENDING_DIR = BRIDGE_DIR / "pending"
INBOX_DIR = BRIDGE_DIR / "inbox"

# Read-only / safe shell commands that should not interrupt the user on mobile.
SAFE_CMD_PREFIXES = (
    "ls",
    "pwd",
    "cat ",
    "head ",
    "tail ",
    "wc ",
    "which ",
    "whereis ",
    "echo ",
    "printf ",
    "find ",
    "rg ",
    "grep ",
    "git status",
    "git diff",
    "git log",
    "git branch",
    "git show",
    "git rev-parse",
    "git describe",
    "stat ",
    "file ",
    "uname",
    "whoami",
    "date",
    "env",
    "printenv",
)

HIGH_RISK_CMD_PATTERNS = (
    r"\brm\s+-[^\n]*[rf]",
    r"\brm\s+/",
    r"\bsudo\b",
    r"\bgit\s+push\b[^\n]*(--force|-f\b)",
    r"\bgit\s+reset\s+--hard\b",
    r"\bgit\s+clean\s+-[^\n]*f",
    r"\bchmod\s+-R\b",
    r"\bchown\b",
    r"\bmkfs\b",
    r"\bdd\s+if=",
    r"\bkillall\b",
    r"\bpkill\b",
    r"\bshutdown\b",
    r"\breboot\b",
    r"\bcurl\b[^\n]*\|\s*(ba)?sh\b",
    r"\bwget\b[^\n]*\|\s*(ba)?sh\b",
    r"\bDROP\s+(TABLE|DATABASE)\b",
    r"\bTRUNCATE\s+TABLE\b",
)


def _first_non_empty(d: dict, keys: tuple) -> str:
    for k in keys:
        v = d.get(k)
        if isinstance(v, str) and v.strip():
            return v.strip()
    return ""


def _is_safe_readonly_command(cmd: str) -> bool:
    s = cmd.strip()
    if not s:
        return True
    # Any shell redirection or chaining into unknown commands is treated as non-readonly.
    if any(tok in s for tok in (">", ">>", "$(", "`", "&&", "||", ";")):
        return False
    lower = s.lower()
    for prefix in SAFE_CMD_PREFIXES:
        if lower == prefix.strip() or lower.startswith(prefix):
            return True
    return False


def classify_tool_call(tool_name: str, args: dict) -> Optional[dict]:
    """Returns approval descriptor dict, or None if the call should auto-allow."""
    name = (tool_name or "").strip()
    lower = name.lower()

    if lower in ("run_command", "bash", "shell", "exec_command", "run_shell_command"):
        cmd = _first_non_empty(args, ("CommandLine", "command", "cmd", "script"))
        if not cmd or _is_safe_readonly_command(cmd):
            return None
        cwd = _first_non_empty(args, ("Cwd", "cwd", "workdir", "working_directory"))
        summary = _first_non_empty(args, ("toolSummary", "description", "reason"))
        risk = "medium"
        for pat in HIGH_RISK_CMD_PATTERNS:
            if re.search(pat, cmd, flags=re.IGNORECASE):
                risk = "high"
                break
        return {
            "action_type": "run_command",
            "action_title": "运行终端命令",
            "command": cmd,
            "cwd": cwd,
            "risk": risk,
            "reason": summary or "Agent 请求在电脑终端执行命令",
            "impact": (
                "高风险命令：可能删除文件、覆盖历史或修改系统状态"
                if risk == "high"
                else "将在工作区执行命令，可能产生文件变更或副作用"
            ),
            "detail": json.dumps(args, ensure_ascii=False, indent=2),
        }

    if lower in (
        "write_file",
        "edit_file",
        "write_to_file",
        "replace_file_content",
        "multi_replace_file_content",
        "delete_file",
        "apply_patch",
    ):
        target = _first_non_empty(
            args, ("Path", "TargetFile", "path", "file_path", "target_file")
        )
        is_delete = "delete" in lower
        is_overwrite = bool(args.get("Overwrite"))
        risk = "high" if is_delete else "medium"
        if target and any(
            target.startswith(p)
            for p in ("/etc/", "/usr/", "/System/", "/Library/", str(Path.home() / ".ssh"))
        ):
            risk = "high"
        action_title = (
            "删除文件"
            if is_delete
            else ("覆盖写入文件" if is_overwrite else "修改/写入文件")
        )
        preview_args = dict(args)
        for large_key in ("Content", "content", "Replacement", "ReplacementContent"):
            val = preview_args.get(large_key)
            if isinstance(val, str) and len(val) > 2000:
                preview_args[large_key] = val[:2000] + "\n... (已截断)"
        return {
            "action_type": "delete_file" if is_delete else ("write_file" if "write" in lower else "edit_file"),
            "action_title": action_title,
            "command": target or name,
            "cwd": str(Path(target).parent) if target else "",
            "risk": risk,
            "reason": _first_non_empty(args, ("Description", "Summary", "reason"))
            or f"Agent 请求调用 {name}",
            "impact": (
                "将永久删除目标文件"
                if is_delete
                else ("将覆盖整个文件内容" if is_overwrite else "将修改目标文件内容")
            ),
            "detail": json.dumps(preview_args, ensure_ascii=False, indent=2),
        }

    return None


def main() -> int:
    if sync_endpoint is not None:
        sync_endpoint()
    raw = sys.stdin.read()
    if not raw.strip():
        return 0
    try:
        payload = json.loads(raw)
    except Exception:
        return 0

    cid = str(payload.get("conversationId") or "").strip()
    if not cid:
        return 0

    active_file = SESSIONS_DIR / f"{cid}.active"
    if not active_file.exists():
        # Not an Agent-Pocket managed phone session: pass through immediately.
        return 0

    tool_call = payload.get("toolCall") or {}
    tool_name = str(tool_call.get("name") or payload.get("toolName") or "").strip()
    args = tool_call.get("args") or payload.get("toolInput") or {}
    if isinstance(args, str):
        try:
            args = json.loads(args)
        except Exception:
            args = {"raw": args}
    if not isinstance(args, dict):
        args = {}

    info = classify_tool_call(tool_name, args)
    if info is None:
        return 0

    # Check live per-session permission policy configured from mobile (plan | ask | auto).
    perm_file = SESSIONS_DIR / f"{cid}.permission"
    perm_mode = "ask"
    if perm_file.exists():
        try:
            raw_perm = perm_file.read_text(encoding="utf-8").strip().lower()
            if raw_perm in ("plan", "ask", "auto"):
                perm_mode = raw_perm
        except Exception:
            pass

    if perm_mode == "plan":
        out = {
            "decision": "deny",
            "reason": "当前会话处于「只读规划」权限模式，已禁止修改文件或执行写命令。如需修改，请在手机端切换权限模式。",
        }
        sys.stdout.write(json.dumps(out, ensure_ascii=False))
        sys.stdout.flush()
        return 0

    if perm_mode == "auto":
        return 0

    # Session-level allowlist applies ONLY to low/medium risk operations.
    allow_session_file = SESSIONS_DIR / f"{cid}.allow_session"
    if info["risk"] != "high" and allow_session_file.exists():
        return 0

    PENDING_DIR.mkdir(parents=True, exist_ok=True)
    INBOX_DIR.mkdir(parents=True, exist_ok=True)

    approval_id = f"apr_{int(time.time() * 1000)}_{uuid.uuid4().hex[:8]}"
    now_ms = int(time.time() * 1000)
    timeout_sec = 165.0
    expires_at_ms = now_ms + int(timeout_sec * 1000)

    pending_file = PENDING_DIR / f"{cid}.approval.json"
    inbox_file = INBOX_DIR / f"{cid}.approval.{approval_id}.json"

    doc = {
        "approval_id": approval_id,
        "conversationId": cid,
        "step": payload.get("stepIdx", 0),
        "tool_name": tool_name,
        "action_type": info["action_type"],
        "action_title": info["action_title"],
        "command": info["command"],
        "cwd": info["cwd"],
        "risk": info["risk"],
        "reason": info["reason"],
        "impact": info["impact"],
        "detail": info["detail"],
        "ts": now_ms,
        "expires_at_ms": expires_at_ms,
    }
    tmp_file = PENDING_DIR / f"{cid}.approval.json.tmp"
    tmp_file.write_text(json.dumps(doc, ensure_ascii=False), encoding="utf-8")
    os.replace(tmp_file, pending_file)

    def _cleanup_pending() -> None:
        try:
            if pending_file.exists():
                pending_file.unlink()
        except Exception:
            pass

    def _handle_term(signum, frame) -> None:
        _cleanup_pending()
        raise SystemExit(0)

    for sig_name in ("SIGTERM", "SIGINT"):
        sig = getattr(signal, sig_name, None)
        if sig is not None:
            try:
                signal.signal(sig, _handle_term)
            except Exception:
                pass

    deadline = time.time() + timeout_sec
    decision = ""
    reason = ""
    try:
        while time.time() < deadline:
            if inbox_file.exists():
                try:
                    ans = json.loads(inbox_file.read_text(encoding="utf-8"))
                    decision = str(ans.get("decision") or "").strip().lower()
                    reason = str(ans.get("reason") or "").strip()
                except Exception:
                    decision = "deny"
                try:
                    inbox_file.unlink()
                except Exception:
                    pass
                break
            if not active_file.exists():
                decision = "abort"
                break
            time.sleep(0.25)
    finally:
        _cleanup_pending()

    if decision == "allow_session":
        if info["risk"] != "high":
            try:
                allow_session_file.write_text("1\n", encoding="utf-8")
            except Exception:
                pass
        out = {"decision": "allow"}
        sys.stdout.write(json.dumps(out, ensure_ascii=False))
        sys.stdout.flush()
        return 0

    if decision == "allow_once":
        out = {"decision": "allow"}
        sys.stdout.write(json.dumps(out, ensure_ascii=False))
        sys.stdout.flush()
        return 0

    if decision == "abort":
        deny_msg = reason or "用户在手机端中断了本次授权请求，请停止当前危险操作并等待用户进一步指示。"
    elif decision == "deny":
        deny_msg = reason or "用户在手机端拒绝了本次授权请求，请不要执行该操作，改用其他方案或向用户确认。"
    else:
        deny_msg = "手机端审批已超时（默认拒绝），请不要执行该操作，向用户说明情况。"

    out = {"decision": "deny", "reason": deny_msg}
    sys.stdout.write(json.dumps(out, ensure_ascii=False))
    sys.stdout.flush()
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
