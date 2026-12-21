#!/usr/bin/env python3
import json
import os
import sys
import time
from pathlib import Path

try:
    from sync_endpoint import sync_endpoint
except Exception:
    sync_endpoint = None

BRIDGE_DIR = Path.home() / ".agent-pocket" / "agy-bridge"
SESSIONS_DIR = BRIDGE_DIR / "sessions"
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

    cid = str(payload.get("conversationId") or "").strip()
    if not cid:
        return 0

    active_file = SESSIONS_DIR / f"{cid}.active"
    if not active_file.exists():
        # Not an Agent-Pocket managed phone session: let Antigravity stop normally.
        return 0

    reason = str(payload.get("terminationReason") or "")
    if reason in ("USER_CANCELED", "ERROR"):
        try:
            active_file.unlink()
        except Exception:
            pass
        return 0

    PENDING_DIR.mkdir(parents=True, exist_ok=True)
    INBOX_DIR.mkdir(parents=True, exist_ok=True)

    idle_file = PENDING_DIR / f"{cid}.idle"
    followup_file = INBOX_DIR / f"{cid}.followup.json"

    tmp_file = PENDING_DIR / f"{cid}.idle.tmp"
    tmp_file.write_text(
        json.dumps({"conversationId": cid, "pid": os.getpid(), "ts": int(time.time() * 1000)}),
        encoding="utf-8",
    )
    os.replace(tmp_file, idle_file)

    deadline = time.time() + 160.0
    followup = ""
    while time.time() < deadline:
        if followup_file.exists():
            try:
                doc = json.loads(followup_file.read_text(encoding="utf-8"))
                followup = str(doc.get("prompt") or "").strip()
            except Exception:
                followup = ""
            try:
                followup_file.unlink()
            except Exception:
                pass
            break
        if not active_file.exists():
            break
        time.sleep(0.25)

    try:
        if idle_file.exists():
            idle_file.unlink()
    except Exception:
        pass

    if followup:
        out = {
            "decision": "continue",
            "reason": f"用户在手机端继续追问（请直接在当前会话回复并执行）：\n{followup}",
        }
        sys.stdout.write(json.dumps(out, ensure_ascii=False))
        sys.stdout.flush()
        return 0

    # Active window expired without follow-up: clean up active marker so session settles cleanly.
    try:
        if active_file.exists():
            active_file.unlink()
    except Exception:
        pass
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
