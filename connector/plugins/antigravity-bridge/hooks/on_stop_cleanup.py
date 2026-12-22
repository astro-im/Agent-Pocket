#!/usr/bin/env python3
"""Non-blocking Stop hook: clears phone-session .active marker when a turn finishes."""
import json
import sys
from pathlib import Path

BRIDGE_DIR = Path.home() / ".agent-pocket" / "agy-bridge"
SESSIONS_DIR = BRIDGE_DIR / "sessions"
PENDING_DIR = BRIDGE_DIR / "pending"


def main() -> int:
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

    for p in (
        SESSIONS_DIR / f"{cid}.active",
        SESSIONS_DIR / f"{cid}.allow_session",
        PENDING_DIR / f"{cid}.question.json",
        PENDING_DIR / f"{cid}.approval.json",
    ):
        try:
            if p.exists():
                p.unlink()
        except Exception:
            pass
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
