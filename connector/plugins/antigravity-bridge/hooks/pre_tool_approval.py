#!/usr/bin/env python3
"""Antigravity PreToolUse remote approval hook for Agent-Pocket sessions.

Intercepts review-requiring tool calls for phone-active or phone-watched
conversations (including spawned subagents via rootConversationId), pushes rich
multi-option approval cards to Agent-Pocket, and emits official `auto_approve` /
`deny` PreToolUse decisions.
"""
import json
import os
import signal
import sys
import time
import uuid
from pathlib import Path
from typing import Optional, Tuple

HOOKS_DIR = Path(__file__).resolve().parent
if str(HOOKS_DIR) not in sys.path:
    sys.path.insert(0, str(HOOKS_DIR))

from tool_classifier import classify_tool_call, normalize_command_rule  # noqa: E402

try:
    from sync_endpoint import sync_endpoint
except Exception:
    sync_endpoint = None

BRIDGE_DIR = Path.home() / ".agent-pocket" / "agy-bridge"
SESSIONS_DIR = BRIDGE_DIR / "sessions"
PENDING_DIR = BRIDGE_DIR / "pending"
INBOX_DIR = BRIDGE_DIR / "inbox"
HEARTBEAT_FILE = BRIDGE_DIR / "connector_heartbeat"

HEARTBEAT_STALE_MS = 45_000
MOBILE_WATCH_TTL_MS = 900_000  # 15 minutes after user opens session on mobile


def _now_ms() -> int:
    return int(time.time() * 1000)


def _connector_heartbeat_state() -> Tuple[bool, bool]:
    """Returns (exists, is_fresh)."""
    if not HEARTBEAT_FILE.exists():
        return False, False
    try:
        ts_ms = int(HEARTBEAT_FILE.read_text(encoding="utf-8").strip().splitlines()[0])
        return True, (_now_ms() - ts_ms) <= HEARTBEAT_STALE_MS
    except Exception:
        return True, False


def _is_session_remotely_managed(cid: str) -> Tuple[bool, bool]:
    """Returns (managed, watch_only). watch_only=True means user only viewed on mobile."""
    if not cid:
        return False, False
    hb_exists, hb_fresh = _connector_heartbeat_state()
    if hb_exists and not hb_fresh:
        # Connector daemon is offline: never block desktop user on stale session markers.
        return False, False
    if (SESSIONS_DIR / f"{cid}.active").exists():
        return True, False
    watch_file = SESSIONS_DIR / f"{cid}.mobile_watching"
    if hb_fresh and watch_file.exists():
        try:
            ts_ms = int(watch_file.read_text(encoding="utf-8").strip().splitlines()[0])
            if (_now_ms() - ts_ms) <= MOBILE_WATCH_TTL_MS:
                return True, True
        except Exception:
            pass
    return False, False


def resolve_managed_conversation(payload: dict) -> Tuple[str, bool, bool]:
    """Returns (target_conversation_id, is_subagent, watch_only) or ('', False, False)."""
    cid = str(payload.get("conversationId") or "").strip()
    root_cid = str(payload.get("rootConversationId") or "").strip()
    managed, watch_only = _is_session_remotely_managed(cid)
    if managed:
        return cid, False, watch_only
    if root_cid and root_cid != cid:
        root_managed, root_watch_only = _is_session_remotely_managed(root_cid)
        if root_managed:
            return root_cid, True, root_watch_only
    return "", False, False


def _load_allowed_rules(path: Path) -> set:
    if not path.exists():
        return set()
    try:
        data = json.loads(path.read_text(encoding="utf-8"))
        if isinstance(data, list):
            return {str(x) for x in data if isinstance(x, str) and x}
    except Exception:
        pass
    return set()


def _save_allowed_rule(path: Path, rule: str) -> None:
    if not rule:
        return
    rules = _load_allowed_rules(path)
    if rule in rules:
        return
    rules.add(rule)
    try:
        path.parent.mkdir(parents=True, exist_ok=True)
        tmp = path.with_suffix(".json.tmp")
        tmp.write_text(json.dumps(sorted(rules), ensure_ascii=False), encoding="utf-8")
        os.replace(tmp, path)
    except Exception:
        pass


def _build_auto_approve_output(info: dict) -> dict:
    # Official PreToolUse decision "auto_approve" approves the tool call without a
    # duplicate desktop prompt while still respecting explicit user Deny rules.
    out: dict = {"decision": "auto_approve"}
    if info.get("action_type") == "run_command":
        cmd = str(info.get("command") or "").strip()
        if cmd and len(cmd) <= 512 and "\n" not in cmd and "\r" not in cmd and ")" not in cmd:
            out["permissionOverrides"] = [f"command({cmd})"]
    return out


def _emit_json(obj: dict) -> None:
    sys.stdout.write(json.dumps(obj, ensure_ascii=False))
    sys.stdout.flush()


def _read_perm_mode(cid: str) -> str:
    perm_file = SESSIONS_DIR / f"{cid}.permission"
    if perm_file.exists():
        try:
            raw_perm = perm_file.read_text(encoding="utf-8").strip().lower()
            if raw_perm in ("plan", "ask", "auto", "turbo"):
                return raw_perm
        except Exception:
            pass
    cfg_file = Path.home() / ".agent-pocket" / "session_configs.tsv"
    if cfg_file.exists():
        try:
            for line in cfg_file.read_text(encoding="utf-8").splitlines():
                parts = line.split("\t")
                if len(parts) >= 4 and parts[0] == "antigravity" and parts[1] == cid:
                    raw_perm = parts[3].strip().lower()
                    if raw_perm in ("plan", "ask", "auto", "turbo"):
                        return raw_perm
        except Exception:
            pass
    return "auto"


def _write_pending_approval(
    target_cid: str,
    payload: dict,
    tool_name: str,
    info: dict,
    is_subagent: bool,
) -> Tuple[Path, Path, float]:
    PENDING_DIR.mkdir(parents=True, exist_ok=True)
    INBOX_DIR.mkdir(parents=True, exist_ok=True)

    approval_id = f"apr_{_now_ms()}_{uuid.uuid4().hex[:8]}"
    now_ms = _now_ms()
    timeout_sec = 165.0
    pending_file = PENDING_DIR / f"{target_cid}.approval.json"
    inbox_file = INBOX_DIR / f"{target_cid}.approval.{approval_id}.json"

    title = info["action_title"]
    if is_subagent and not title.startswith("子任务 · "):
        title = f"子任务 · {title}"

    target_noun = info.get("target_noun") or "操作"
    cmd_preview = " ".join(str(info.get("command") or "").split())
    if len(cmd_preview) > 72:
        cmd_preview = cmd_preview[:69] + "..."
    allow_cmd_label = (
        f"是，并在此对话中始终允许“{cmd_preview}”"
        if cmd_preview
        else f"是，并在此对话中始终允许此{target_noun}"
    )

    doc = {
        "approval_id": approval_id,
        "conversationId": target_cid,
        "originConversationId": str(payload.get("conversationId") or target_cid),
        "step": payload.get("stepIdx", 0),
        "tool_name": tool_name,
        "action_type": info["action_type"],
        "action_title": title,
        "command": info["command"],
        "cwd": info["cwd"],
        "risk": info["risk"],
        "auto_mode_review": bool(info.get("requires_auto_review", False)),
        "reason": info["reason"],
        "impact": info["impact"],
        "detail": info["detail"],
        "options": [
            {"id": "allow_once", "label": "是，仅允许这一次"},
            {"id": "allow_command", "label": allow_cmd_label},
            {"id": "allow_session", "label": "是，并在此对话中自动允许常规操作"},
            {"id": "skip", "label": "跳过此操作"},
            {"id": "deny", "label": "否（告诉智能体接下来该做什么）"},
            {"id": "abort", "label": "中断当前任务"},
        ],
        "ts": now_ms,
        "expires_at_ms": now_ms + int(timeout_sec * 1000),
    }
    tmp_file = PENDING_DIR / f"{target_cid}.approval.json.tmp"
    tmp_file.write_text(json.dumps(doc, ensure_ascii=False), encoding="utf-8")
    os.replace(tmp_file, pending_file)
    return pending_file, inbox_file, timeout_sec


def _wait_for_mobile_decision(
    target_cid: str,
    payload: dict,
    tool_name: str,
    info: dict,
    is_subagent: bool,
    allow_session_file: Path,
) -> Tuple[str, str]:
    pending_file, inbox_file, timeout_sec = _write_pending_approval(
        target_cid, payload, tool_name, info, is_subagent
    )
    requires_auto_review = bool(info.get("requires_auto_review", False))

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
    decision, reason = "", ""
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
            cur_perm = _read_perm_mode(target_cid)
            if cur_perm == "turbo":
                decision = "allow_once"
                break
            if not requires_auto_review and (cur_perm == "auto" or allow_session_file.exists()):
                decision = "passthrough"
                break
            still_managed, _ = _is_session_remotely_managed(target_cid)
            if not still_managed:
                decision = "abort"
                break
            time.sleep(0.25)
    finally:
        _cleanup_pending()

    return decision, reason


def _record_hook_decision(target_cid: str, step_idx: int, decision: str) -> None:
    if not target_cid or step_idx <= 0:
        return
    try:
        SESSIONS_DIR.mkdir(parents=True, exist_ok=True)
        dst = SESSIONS_DIR / f"{target_cid}.last_hook_decision.json"
        tmp = dst.with_suffix(".json.tmp")
        tmp.write_text(
            json.dumps({"step": step_idx, "ts": _now_ms(), "decision": decision}, ensure_ascii=False),
            encoding="utf-8",
        )
        os.replace(tmp, dst)
    except Exception:
        pass


def _apply_mobile_decision(
    target_cid: str,
    step_idx: int,
    decision: str,
    reason: str,
    info: dict,
    cmd_rule: str,
    allow_session_file: Path,
    allow_cmds_file: Path,
) -> None:
    if decision == "passthrough":
        return

    _record_hook_decision(target_cid, step_idx, decision)

    if decision == "allow_once":
        _emit_json(_build_auto_approve_output(info))
        return

    if decision == "allow_command":
        _save_allowed_rule(allow_cmds_file, cmd_rule)
        _emit_json(_build_auto_approve_output(info))
        return

    if decision == "allow_session":
        _save_allowed_rule(allow_cmds_file, cmd_rule)
        if info["risk"] != "high":
            try:
                allow_session_file.parent.mkdir(parents=True, exist_ok=True)
                allow_session_file.write_text("1\n", encoding="utf-8")
            except Exception:
                pass
        _emit_json(_build_auto_approve_output(info))
        return

    if decision == "skip":
        extra = f"（补充说明：{reason}）" if reason else ""
        deny_msg = (
            f"用户在手机端选择跳过本次操作{extra}。"
            "请不要重试该命令或工具，直接跳过此步继续后续流程或向用户汇报当前结果。"
        )
    elif decision == "abort":
        for f in (
            SESSIONS_DIR / f"{target_cid}.active",
            SESSIONS_DIR / f"{target_cid}.mobile_watching",
            allow_session_file,
            allow_cmds_file,
        ):
            try:
                if f.exists():
                    f.unlink()
            except Exception:
                pass
        deny_msg = reason or "用户在手机端中断了本次授权请求，请停止当前操作并等待用户进一步指示。"
    elif decision == "deny":
        if reason:
            deny_msg = f"用户在手机端拒绝了本次操作，并指示接下来这样做：{reason}"
        else:
            deny_msg = "用户在手机端拒绝了本次授权请求，请不要执行该操作，改用其他方案或向用户确认。"
    else:
        deny_msg = "手机端审批已超时（默认拒绝），请不要执行该操作，向用户说明情况。"

    _emit_json({"decision": "deny", "reason": deny_msg})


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

    target_cid, is_subagent, watch_only = resolve_managed_conversation(payload)
    if not target_cid:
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

    ws_paths = payload.get("workspacePaths") if isinstance(payload.get("workspacePaths"), list) else []
    cwd = str(payload.get("cwd") or "").strip()
    info = classify_tool_call(tool_name, args, ws_paths, cwd)
    if info is None:
        return 0

    perm_mode = _read_perm_mode(target_cid)
    if perm_mode == "turbo":
        _emit_json(_build_auto_approve_output(info))
        return 0

    if perm_mode == "plan":
        _emit_json({
            "decision": "deny",
            "reason": "当前会话处于「只读规划」权限模式，已禁止修改文件或执行写命令。如需修改，请在手机端切换权限模式。",
        })
        return 0

    allow_session_file = SESSIONS_DIR / f"{target_cid}.allow_session"
    allow_cmds_file = SESSIONS_DIR / f"{target_cid}.allow_commands.json"
    cmd_rule = normalize_command_rule(info["action_type"], info["command"])
    if cmd_rule and cmd_rule in _load_allowed_rules(allow_cmds_file):
        _emit_json(_build_auto_approve_output(info))
        return 0

    # In auto / allow_session mode — or when the user only viewed a desktop session on mobile
    # without explicitly switching it to "ask" — routine in-sandbox operations pass straight
    # through, while sandbox-escaping / network / destructive / out-of-workspace / MCP / browser
    # actions that Antigravity gates for review are routed to mobile for remote approval.
    effective_auto = (perm_mode == "auto" or allow_session_file.exists() or (watch_only and perm_mode != "ask"))
    if effective_auto and not info.get("requires_auto_review", False):
        return 0

    step_idx = int(payload.get("stepIdx") or 0)
    decision, reason = _wait_for_mobile_decision(
        target_cid, payload, tool_name, info, is_subagent, allow_session_file
    )
    _apply_mobile_decision(
        target_cid, step_idx, decision, reason, info, cmd_rule, allow_session_file, allow_cmds_file
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
