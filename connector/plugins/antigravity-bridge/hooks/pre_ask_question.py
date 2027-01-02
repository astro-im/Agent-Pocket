#!/usr/bin/env python3
"""Antigravity PreToolUse hook for remote ask_question replies on mobile."""
import json
import os
import signal
import sys
import time
from pathlib import Path

HOOKS_DIR = Path(__file__).resolve().parent
if str(HOOKS_DIR) not in sys.path:
    sys.path.insert(0, str(HOOKS_DIR))

from pre_tool_approval import (  # noqa: E402
    _connector_heartbeat_state,
    _is_session_remotely_managed,
    resolve_managed_conversation,
)

try:
    from sync_endpoint import sync_endpoint
except Exception:
    sync_endpoint = None

BRIDGE_DIR = Path.home() / ".agent-pocket" / "agy-bridge"
PENDING_DIR = BRIDGE_DIR / "pending"
INBOX_DIR = BRIDGE_DIR / "inbox"
HOOK_LOG_FILE = BRIDGE_DIR / "hooks.log"
HOOK_LOG_MAX_BYTES = 262_144


def _log_hook(event: str, **fields) -> None:
    try:
        BRIDGE_DIR.mkdir(parents=True, exist_ok=True)
        if HOOK_LOG_FILE.exists() and HOOK_LOG_FILE.stat().st_size > HOOK_LOG_MAX_BYTES:
            HOOK_LOG_FILE.write_text("", encoding="utf-8")
        ts = time.strftime("%Y-%m-%d %H:%M:%S", time.localtime())
        detail = " ".join(f"{k}={v}" for k, v in fields.items())
        with HOOK_LOG_FILE.open("a", encoding="utf-8") as f:
            f.write(f"[{ts}] pre_ask_question {event} {detail}\n".rstrip() + "\n")
    except Exception:
        pass


def _extract_questions(payload: dict) -> list:
    tool_call = payload.get("toolCall") or {}
    args = tool_call.get("args")
    if not args:
        args = payload.get("toolInput")
    if isinstance(args, str):
        try:
            args = json.loads(args)
        except Exception:
            args = {}
    if not isinstance(args, dict):
        args = {}

    raw_qs = args.get("questions", [])
    if isinstance(raw_qs, str):
        try:
            qs = json.loads(raw_qs)
        except Exception:
            qs = []
    elif isinstance(raw_qs, list):
        qs = raw_qs
    else:
        qs = []
    return qs if isinstance(qs, list) else []


def main() -> int:
    if sync_endpoint is not None:
        sync_endpoint()
    raw = sys.stdin.read()
    if not raw.strip():
        return 0
    try:
        payload = json.loads(raw)
    except Exception:
        _log_hook("skip_invalid_json")
        return 0

    target_cid, is_subagent, watch_only = resolve_managed_conversation(payload)
    if not target_cid:
        hb_exists, hb_fresh = _connector_heartbeat_state()
        _log_hook(
            "skip_unmanaged",
            cid=str(payload.get("conversationId") or ""),
            root_cid=str(payload.get("rootConversationId") or ""),
            hb_exists=hb_exists,
            hb_fresh=hb_fresh,
        )
        return 0

    qs = _extract_questions(payload)
    if not qs:
        _log_hook(
            "skip_empty_questions",
            cid=target_cid,
            keys=",".join(sorted(str(k) for k in payload.keys())),
        )
        return 0

    PENDING_DIR.mkdir(parents=True, exist_ok=True)
    INBOX_DIR.mkdir(parents=True, exist_ok=True)

    pending_file = PENDING_DIR / f"{target_cid}.question.json"
    inbox_file = INBOX_DIR / f"{target_cid}.answer.json"
    try:
        if inbox_file.exists():
            inbox_file.unlink()
    except Exception:
        pass

    tmp_file = PENDING_DIR / f"{target_cid}.question.json.tmp"
    doc = {
        "conversationId": target_cid,
        "step": payload.get("stepIdx", 0),
        "questions": qs,
        "ts": int(time.time() * 1000),
    }
    tmp_file.write_text(json.dumps(doc, ensure_ascii=False), encoding="utf-8")
    os.replace(tmp_file, pending_file)
    _log_hook(
        "intercept_wait",
        cid=target_cid,
        count=len(qs),
        is_subagent=is_subagent,
        watch_only=watch_only,
    )

    def _cleanup_pending() -> None:
        try:
            if pending_file.exists():
                pending_file.unlink()
        except Exception:
            pass

    def _handle_term(signum, frame) -> None:
        _log_hook("exit_signal", cid=target_cid, sig=signum)
        _cleanup_pending()
        raise SystemExit(0)

    for sig_name in ("SIGTERM", "SIGINT"):
        sig = getattr(signal, sig_name, None)
        if sig is not None:
            try:
                signal.signal(sig, _handle_term)
            except Exception:
                pass

    deadline = time.time() + 580.0
    answer = ""
    exit_reason = "timeout"
    try:
        while time.time() < deadline:
            if inbox_file.exists():
                try:
                    ans_doc = json.loads(inbox_file.read_text(encoding="utf-8"))
                    answer = str(ans_doc.get("answer") or ans_doc.get("prompt") or "").strip()
                except Exception:
                    answer = ""
                try:
                    inbox_file.unlink()
                except Exception:
                    pass
                exit_reason = "answered" if answer else "empty_answer"
                break
            still_managed, _ = _is_session_remotely_managed(target_cid)
            if not still_managed:
                hb_exists, hb_fresh = _connector_heartbeat_state()
                exit_reason = f"unmanaged(hb_exists={hb_exists},hb_fresh={hb_fresh})"
                break
            time.sleep(0.25)
    finally:
        _cleanup_pending()

    _log_hook("exit", cid=target_cid, reason=exit_reason)

    if answer:
        out = {
            "decision": "deny",
            "reason": f"用户在手机端已直接选择：{answer}。请直接按此选择继续执行后续步骤，无需再次调用 ask_question。",
        }
        sys.stdout.write(json.dumps(out, ensure_ascii=False))
        sys.stdout.flush()
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
