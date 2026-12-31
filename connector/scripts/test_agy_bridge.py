#!/usr/bin/env python3
"""Unit tests for Antigravity PreToolUse review classifier & remote approval hook."""
import io
import json
import os
import sys
import tempfile
import threading
import time
import unittest
from pathlib import Path
from unittest import mock

REPO_ROOT = Path(__file__).resolve().parents[2]
HOOKS_DIR = REPO_ROOT / "connector" / "plugins" / "antigravity-bridge" / "hooks"
sys.path.insert(0, str(HOOKS_DIR))

import pre_tool_approval as pta  # noqa: E402
import tool_classifier as tc  # noqa: E402


class AntigravityBridgeApprovalTests(unittest.TestCase):
    def setUp(self) -> None:
        self.tmp = tempfile.TemporaryDirectory()
        self.bridge = Path(self.tmp.name) / "agy-bridge"
        self.sessions = self.bridge / "sessions"
        self.pending = self.bridge / "pending"
        self.inbox = self.bridge / "inbox"
        self.heartbeat = self.bridge / "connector_heartbeat"
        self.sessions.mkdir(parents=True, exist_ok=True)

        self.patches = [
            mock.patch.object(pta, "BRIDGE_DIR", self.bridge),
            mock.patch.object(pta, "SESSIONS_DIR", self.sessions),
            mock.patch.object(pta, "PENDING_DIR", self.pending),
            mock.patch.object(pta, "INBOX_DIR", self.inbox),
            mock.patch.object(pta, "HEARTBEAT_FILE", self.heartbeat),
            mock.patch.object(pta, "sync_endpoint", None),
        ]
        for p in self.patches:
            p.start()

    def tearDown(self) -> None:
        for p in reversed(self.patches):
            p.stop()
        self.tmp.cleanup()

    def _run_hook_with_mobile_reply(self, payload: dict, target_cid: str, decision: str, reason: str = "") -> dict:
        def replier() -> None:
            pending_file = self.pending / f"{target_cid}.approval.json"
            deadline = time.time() + 3.0
            while time.time() < deadline:
                if pending_file.exists():
                    doc = json.loads(pending_file.read_text(encoding="utf-8"))
                    aid = doc["approval_id"]
                    self.presented_doc = doc
                    inbox_file = self.inbox / f"{target_cid}.approval.{aid}.json"
                    inbox_file.write_text(
                        json.dumps({"approval_id": aid, "decision": decision, "reason": reason}),
                        encoding="utf-8",
                    )
                    return
                time.sleep(0.03)

        self.presented_doc = None
        t = threading.Thread(target=replier, daemon=True)
        t.start()
        out_buf = io.StringIO()
        with mock.patch("sys.stdin", io.StringIO(json.dumps(payload))), mock.patch("sys.stdout", out_buf):
            rc = pta.main()
        t.join(timeout=2.0)
        self.assertEqual(rc, 0)
        raw = out_buf.getvalue().strip()
        return json.loads(raw) if raw else {}

    def test_classifier_detects_multiline_loopback_python_and_bypass_sandbox(self) -> None:
        cmd = (
            'python3 -c "\n'
            "import urllib.request\n"
            "urllib.request.urlopen('http://127.0.0.1:18820/health', timeout=2).close()\n"
            '"'
        )
        info = tc.classify_tool_call(
            "run_command",
            {
                "CommandLine": cmd,
                "toolSummary": "send full-day 2026-12-30 4-page report to 袁少成",
            },
        )
        self.assertIsNotNone(info)
        assert info is not None
        self.assertTrue(info["requires_auto_review"])
        self.assertEqual(info["risk"], "high")
        self.assertEqual(info["action_title"], "允许 send full-day 2026-12-30 4-page report to 袁少成?")

        routine = tc.classify_tool_call("run_command", {"CommandLine": "cmake --build build"})
        self.assertIsNotNone(routine)
        assert routine is not None
        self.assertFalse(routine["requires_auto_review"])
        self.assertEqual(routine["risk"], "medium")

    def test_auto_mode_intercepts_loopback_review_and_emits_auto_approve_for_allow_command(self) -> None:
        cid = "conv_auto_1"
        (self.sessions / f"{cid}.active").write_text("1\n", encoding="utf-8")
        (self.sessions / f"{cid}.permission").write_text("auto\n", encoding="utf-8")

        multiline_cmd = (
            'python3 -c "\n'
            "import urllib.request\n"
            "urllib.request.urlopen('http://127.0.0.1:18820/health').close()\n"
            '"'
        )
        payload = {
            "conversationId": cid,
            "stepIdx": 7,
            "toolCall": {
                "name": "run_command",
                "args": {
                    "CommandLine": multiline_cmd,
                    "toolSummary": "send full-day 2026-12-30 4-page report to 袁少成",
                },
            },
        }
        res = self._run_hook_with_mobile_reply(payload, cid, "allow_command")
        self.assertEqual(res.get("decision"), "auto_approve")
        self.assertIsNotNone(self.presented_doc)
        self.assertTrue(self.presented_doc["auto_mode_review"])
        opt_ids = [o["id"] for o in self.presented_doc["options"]]
        self.assertIn("allow_command", opt_ids)
        self.assertIn("skip", opt_ids)

        # Second invocation of the exact same command auto-approves immediately without blocking
        out_buf = io.StringIO()
        with mock.patch("sys.stdin", io.StringIO(json.dumps(payload))), mock.patch("sys.stdout", out_buf):
            pta.main()
        second = json.loads(out_buf.getvalue())
        self.assertEqual(second.get("decision"), "auto_approve")

    def test_subagent_routes_to_root_conversation_and_supports_deny_feedback_and_skip(self) -> None:
        root_cid = "conv_parent"
        sub_cid = "conv_child_subagent"
        self.heartbeat.write_text(f"{int(time.time() * 1000)}\n", encoding="utf-8")
        (self.sessions / f"{root_cid}.mobile_watching").write_text(
            f"{int(time.time() * 1000)}\n", encoding="utf-8"
        )
        payload = {
            "conversationId": sub_cid,
            "rootConversationId": root_cid,
            "stepIdx": 3,
            "toolCall": {
                "name": "call_mcp_tool",
                "args": {"ServerName": "wechat", "ToolName": "dispatch_proactive"},
            },
        }
        res_deny = self._run_hook_with_mobile_reply(
            payload, root_cid, "deny", reason="先发到内部测试号预览"
        )
        self.assertEqual(res_deny.get("decision"), "deny")
        self.assertIn("先发到内部测试号预览", res_deny.get("reason", ""))
        self.assertTrue(self.presented_doc["action_title"].startswith("子任务 · "))

        res_skip = self._run_hook_with_mobile_reply(payload, root_cid, "skip")
        self.assertEqual(res_skip.get("decision"), "deny")
        self.assertIn("跳过本次操作", res_skip.get("reason", ""))

    def test_stale_connector_heartbeat_bypasses_mobile_watching_without_blocking_desktop(self) -> None:
        cid = "conv_desktop_only"
        stale_ms = int(time.time() * 1000) - 120_000
        self.heartbeat.write_text(f"{stale_ms}\n", encoding="utf-8")
        (self.sessions / f"{cid}.mobile_watching").write_text(
            f"{int(time.time() * 1000)}\n", encoding="utf-8"
        )
        payload = {
            "conversationId": cid,
            "stepIdx": 2,
            "toolCall": {"name": "run_command", "args": {"CommandLine": "curl http://127.0.0.1:8080"}},
        }
        out_buf = io.StringIO()
        with mock.patch("sys.stdin", io.StringIO(json.dumps(payload))), mock.patch("sys.stdout", out_buf):
            rc = pta.main()
        self.assertEqual(rc, 0)
        self.assertEqual(out_buf.getvalue(), "")

    def test_turbo_mode_auto_approves_all_and_mobile_watching_passes_routine_commands(self) -> None:
        cid = "conv_turbo_1"
        (self.sessions / f"{cid}.active").write_text("1\n", encoding="utf-8")
        (self.sessions / f"{cid}.permission").write_text("turbo\n", encoding="utf-8")
        payload_net = {
            "conversationId": cid,
            "stepIdx": 5,
            "toolCall": {"name": "run_command", "args": {"CommandLine": "curl http://127.0.0.1:18820/send"}},
        }
        out_buf = io.StringIO()
        with mock.patch("sys.stdin", io.StringIO(json.dumps(payload_net))), mock.patch("sys.stdout", out_buf):
            rc = pta.main()
        self.assertEqual(rc, 0)
        self.assertEqual(json.loads(out_buf.getvalue()).get("decision"), "auto_approve")

        watch_cid = "conv_watch_routine"
        self.heartbeat.write_text(f"{int(time.time() * 1000)}\n", encoding="utf-8")
        (self.sessions / f"{watch_cid}.mobile_watching").write_text(
            f"{int(time.time() * 1000)}\n", encoding="utf-8"
        )
        payload_routine = {
            "conversationId": watch_cid,
            "stepIdx": 6,
            "toolCall": {"name": "run_command", "args": {"CommandLine": "rg -n foo bar && echo ok"}},
        }
        out_buf2 = io.StringIO()
        with mock.patch("sys.stdin", io.StringIO(json.dumps(payload_routine))), mock.patch("sys.stdout", out_buf2):
            rc2 = pta.main()
        self.assertEqual(rc2, 0)
        self.assertEqual(out_buf2.getvalue(), "")


if __name__ == "__main__":
    unittest.main()
