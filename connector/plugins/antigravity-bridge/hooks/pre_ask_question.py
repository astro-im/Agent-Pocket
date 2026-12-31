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

from pre_tool_approval import _is_session_remotely_managed, resolve_managed_conversation  # noqa: E402

try:
    from sync_endpoint import sync_endpoint
except Exception:
    sync_endpoint = None

BRIDGE_DIR = Path.home() / ".agent-pocket" / "agy-bridge"
PENDING_DIR = BRIDGE_DIR / "pending"
INBOX_DIR = BRIDGE_DIR / "inbox"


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

    target_cid, _, _ = resolve_managed_conversation(payload)
    if not target_cid:
        return 0

    tool_call = payload.get("toolCall") or {}
    args = tool_call.get("args") or {}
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

    if not qs:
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

    deadline = time.time() + 580.0
    answer = ""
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
                break
            still_managed, _ = _is_session_remotely_managed(target_cid)
            if not still_managed:
                break
            time.sleep(0.25)
    finally:
        _cleanup_pending()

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
