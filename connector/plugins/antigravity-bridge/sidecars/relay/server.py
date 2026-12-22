#!/usr/bin/env python3
"""Antigravity Sidecar for Agent-Pocket: native in-session message delivery via agentapi."""
import json
import os
import secrets
import shutil
import signal
import subprocess
import sys
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

BRIDGE_DIR = Path.home() / ".agent-pocket" / "agy-bridge"
SIDECAR_STATE_FILE = BRIDGE_DIR / "sidecar.json"
ENDPOINT_FILE = BRIDGE_DIR / "endpoint.json"
TOKEN = secrets.token_hex(24)


def atomic_write_json(path: Path, payload: dict) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    tmp = path.with_suffix(path.suffix + ".tmp")
    tmp.write_text(json.dumps(payload, ensure_ascii=False), encoding="utf-8")
    try:
        os.chmod(tmp, 0o600)
    except Exception:
        pass
    os.replace(tmp, path)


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
        atomic_write_json(
            ENDPOINT_FILE,
            {
                "ls_address": ls_addr,
                "csrf_token": csrf,
                "pid": os.getpid(),
                "updated_at": int(time.time() * 1000),
            },
        )
    except Exception:
        pass


def resolve_agentapi() -> str:
    found = shutil.which("agentapi")
    if found:
        return found
    for name in ("agentapi", "agentapi.exe"):
        fallback = Path.home() / ".gemini" / "antigravity" / "bin" / name
        if fallback.is_file() and os.access(fallback, os.X_OK):
            return str(fallback)
    return ""


class DaemonThreadingHTTPServer(ThreadingHTTPServer):
    daemon_threads = True
    allow_reuse_address = True


class RelayHandler(BaseHTTPRequestHandler):
    def log_message(self, fmt: str, *args) -> None:
        # Keep sidecar logs quiet unless an error occurs.
        pass

    def _send_json(self, status: int, body: dict) -> None:
        raw = json.dumps(body, ensure_ascii=False).encode("utf-8")
        self.send_response(status)
        self.send_header("Content-Type", "application/json; charset=utf-8")
        self.send_header("Content-Length", str(len(raw)))
        self.end_headers()
        self.wfile.write(raw)

    def _authorized(self) -> bool:
        got = (self.headers.get("x-agent-pocket-token") or "").strip()
        return secrets.compare_digest(got, TOKEN)

    def do_GET(self) -> None:
        if not self._authorized():
            self._send_json(401, {"ok": False, "error": "unauthorized"})
            return
        if self.path == "/health":
            sync_endpoint()
            self._send_json(
                200,
                {
                    "ok": True,
                    "pid": os.getpid(),
                    "agentapi": resolve_agentapi(),
                },
            )
            return
        self._send_json(404, {"ok": False, "error": "not_found"})

    def do_POST(self) -> None:
        if not self._authorized():
            self._send_json(401, {"ok": False, "error": "unauthorized"})
            return
        if self.path != "/send":
            self._send_json(404, {"ok": False, "error": "not_found"})
            return

        try:
            length = int(self.headers.get("Content-Length") or "0")
        except ValueError:
            length = 0
        if length <= 0 or length > 2 * 1024 * 1024:
            self._send_json(400, {"ok": False, "error": "invalid_content_length"})
            return

        try:
            data = json.loads(self.rfile.read(length).decode("utf-8"))
        except Exception as e:
            self._send_json(400, {"ok": False, "error": f"invalid_json: {e}"})
            return

        cid = str(data.get("conversation_id") or "").strip()
        prompt = str(data.get("prompt") or "")
        model = str(data.get("model") or "").strip()
        if not cid or not prompt.strip():
            self._send_json(400, {"ok": False, "error": "missing_conversation_id_or_prompt"})
            return

        agentapi = resolve_agentapi()
        if not agentapi:
            self._send_json(500, {"ok": False, "error": "agentapi_not_found"})
            return

        cmd = [agentapi, "send-message", "--as-user"]
        if model:
            cmd.append(f"--model={model}")
        cmd.extend([cid, prompt])

        try:
            proc = subprocess.run(cmd, capture_output=True, text=True, timeout=25)
        except Exception as e:
            self._send_json(500, {"ok": False, "error": f"exec_failed: {e}"})
            return

        if proc.returncode == 0:
            self._send_json(
                200,
                {
                    "ok": True,
                    "conversation_id": cid,
                    "stdout": proc.stdout.strip(),
                },
            )
        else:
            err = (proc.stderr or proc.stdout or f"exit_code={proc.returncode}").strip()
            self._send_json(
                502,
                {
                    "ok": False,
                    "conversation_id": cid,
                    "returncode": proc.returncode,
                    "error": err,
                },
            )


def cleanup_sidecar_state() -> None:
    try:
        if SIDECAR_STATE_FILE.exists():
            cur = json.loads(SIDECAR_STATE_FILE.read_text(encoding="utf-8"))
            if cur.get("pid") == os.getpid():
                SIDECAR_STATE_FILE.unlink()
    except Exception:
        pass


def main() -> int:
    sync_endpoint()
    server = DaemonThreadingHTTPServer(("127.0.0.1", 0), RelayHandler)
    port = server.server_address[1]
    atomic_write_json(
        SIDECAR_STATE_FILE,
        {
            "port": port,
            "token": TOKEN,
            "pid": os.getpid(),
            "updated_at": int(time.time() * 1000),
        },
    )

    def _handle_stop(signum, frame) -> None:
        threading.Thread(target=server.shutdown, daemon=True).start()

    for sig_name in ("SIGTERM", "SIGINT"):
        sig = getattr(signal, sig_name, None)
        if sig is not None:
            try:
                signal.signal(sig, _handle_stop)
            except Exception:
                pass

    sys.stderr.write(f"[agent-pocket-relay] listening on 127.0.0.1:{port} (pid={os.getpid()})\n")
    sys.stderr.flush()
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        pass
    finally:
        server.server_close()
        cleanup_sidecar_state()
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
