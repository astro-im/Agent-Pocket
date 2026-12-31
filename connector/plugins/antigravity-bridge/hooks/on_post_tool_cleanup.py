#!/usr/bin/env python3
"""Non-blocking PostToolUse hook: clears stale pending approval/question markers once a tool finishes on desktop."""
import json
import sys
from pathlib import Path

BRIDGE_DIR = Path.home() / ".agent-pocket" / "agy-bridge"
PENDING_DIR = BRIDGE_DIR / "pending"


def _clear_if_matching_step(path: Path, step_idx: int) -> None:
    if not path.exists():
        return
    try:
        doc = json.loads(path.read_text(encoding="utf-8"))
        pending_step = int(doc.get("step") or 0)
        if step_idx <= 0 or pending_step <= 0 or step_idx >= pending_step:
            path.unlink()
    except Exception:
        try:
            path.unlink()
        except Exception:
            pass


def main() -> int:
    raw = sys.stdin.read()
    if not raw.strip():
        return 0
    try:
        payload = json.loads(raw)
    except Exception:
        return 0

    cid = str(payload.get("conversationId") or "").strip()
    root_cid = str(payload.get("rootConversationId") or "").strip()
    cids = [x for x in (cid, root_cid) if x]
    if not cids:
        return 0
    try:
        step_idx = int(payload.get("stepIdx") or 0)
    except Exception:
        step_idx = 0

    tool_call = payload.get("toolCall") or {}
    tool_name = str(tool_call.get("name") or payload.get("toolName") or "").strip().lower()

    for target_cid in dict.fromkeys(cids):
        if tool_name == "ask_question":
            _clear_if_matching_step(PENDING_DIR / f"{target_cid}.question.json", step_idx)
        else:
            _clear_if_matching_step(PENDING_DIR / f"{target_cid}.approval.json", step_idx)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
