#!/usr/bin/env python3
"""Persist Antigravity local LanguageServer endpoint for external agent-pocket processes."""
import json
import os
import sys
import time
from pathlib import Path

ENDPOINT_FILE = Path.home() / ".agent-pocket" / "agy-bridge" / "endpoint.json"


def sync_endpoint() -> None:
    ls_addr = (os.environ.get("ANTIGRAVITY_LS_ADDRESS") or "").strip()
    csrf = (os.environ.get("ANTIGRAVITY_CSRF_TOKEN") or "").strip()
    if not ls_addr or not csrf:
        return

    try:
        if ENDPOINT_FILE.exists():
            old = json.loads(ENDPOINT_FILE.read_text(encoding="utf-8"))
            if old.get("ls_address") == ls_addr and old.get("csrf_token") == csrf:
                return
    except Exception:
        pass

    try:
        ENDPOINT_FILE.parent.mkdir(parents=True, exist_ok=True)
        payload = {
            "ls_address": ls_addr,
            "csrf_token": csrf,
            "pid": os.getpid(),
            "updated_at": int(time.time() * 1000),
        }
        tmp = ENDPOINT_FILE.with_suffix(".json.tmp")
        tmp.write_text(json.dumps(payload, ensure_ascii=False), encoding="utf-8")
        try:
            os.chmod(tmp, 0o600)
        except Exception:
            pass
        os.replace(tmp, ENDPOINT_FILE)
    except Exception:
        pass


def main() -> int:
    # Drain stdin cleanly so the parent never sees EPIPE.
    try:
        sys.stdin.read()
    except Exception:
        pass
    sync_endpoint()
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
