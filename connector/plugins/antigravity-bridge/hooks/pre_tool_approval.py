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
from typing import List, Optional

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
    r"\bkill\s+-9\b",
    r"\blaunchctl\s+(unload|bootout|remove)\b",
    r"\bshutdown\b",
    r"\breboot\b",
    r"\bcurl\b[^\n]*\|\s*(ba)?sh\b",
    r"\bwget\b[^\n]*\|\s*(ba)?sh\b",
    r"ConversationService/(Update|Delete)Conversation",
    r"LanguageServerService/",
    r"\bcurl\b[^\n]*-X\s*(POST|PUT|PATCH|DELETE)\b[^\n]*(ANTIGRAVITY_LS_ADDRESS|ANTIGRAVITY_CSRF_TOKEN|exa\.language_server_pb)",
    r"\bDROP\s+(TABLE|DATABASE)\b",
    r"\bTRUNCATE\s+TABLE\b",
)

READONLY_MCP_PREFIXES = (
    "list_",
    "get_",
    "search_",
    "read_",
    "describe_",
    "find_",
    "query_",
    "gemini_search_docs",
    "gemini_get_doc",
)

HIGH_RISK_MCP_KEYWORDS = (
    "delete",
    "remove",
    "drop",
    "destroy",
    "revoke",
    "publish",
    "purge",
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
    if any(tok in s for tok in (">", ">>", "$(", "`", "&&", "||", ";")):
        return False
    lower = s.lower()
    for prefix in SAFE_CMD_PREFIXES:
        if lower == prefix.strip() or lower.startswith(prefix):
            return True
    return False


def _resolve_target_path(target: str, workspace_paths: List[str], cwd: str) -> Optional[Path]:
    if not target:
        return None
    try:
        p = Path(target).expanduser()
        if not p.is_absolute():
            base = cwd or next((w for w in workspace_paths if isinstance(w, str) and w.strip()), "")
            if base:
                p = Path(base).expanduser() / p
        return p.resolve()
    except Exception:
        return None


def _is_antigravity_artifact_path(resolved: Optional[Path]) -> bool:
    if resolved is None:
        return False
    try:
        brain_root = (Path.home() / ".gemini" / "antigravity" / "brain").resolve()
    except Exception:
        return False
    if resolved != brain_root and brain_root not in resolved.parents:
        return False
    return ".system_generated" not in resolved.parts


def _is_outside_workspace(resolved: Optional[Path], workspace_paths: List[str], cwd: str) -> bool:
    if resolved is None:
        return False
    roots = [p for p in workspace_paths if isinstance(p, str) and p.strip()]
    if cwd and cwd not in roots:
        roots.append(cwd)
    if not roots:
        return False
    for root in roots:
        try:
            root_path = Path(root).expanduser().resolve()
            if resolved == root_path or root_path in resolved.parents:
                return False
        except Exception:
            continue
    return True


def _normalize_command_rule(action_type: str, command: str) -> str:
    compact = re.sub(r"\s+", " ", (command or "").strip())
    if not compact:
        return ""
    if action_type == "run_command":
        return f"cmd:{compact[:240]}"
    return f"{action_type}:{compact[:240]}"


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
        tmp = path.with_suffix(".json.tmp")
        tmp.write_text(json.dumps(sorted(rules), ensure_ascii=False), encoding="utf-8")
        os.replace(tmp, path)
    except Exception:
        pass


def _build_allow_output(info: dict) -> dict:
    out: dict = {"decision": "allow"}
    if info.get("action_type") == "run_command":
        cmd = str(info.get("command") or "").strip()
        if cmd and len(cmd) <= 512 and "\n" not in cmd and "\r" not in cmd and ")" not in cmd:
            out["permissionOverrides"] = [f"command({cmd})"]
    return out


def _emit_json(obj: dict) -> None:
    sys.stdout.write(json.dumps(obj, ensure_ascii=False))
    sys.stdout.flush()


def _classify_command_call(name: str, args: dict) -> Optional[dict]:
    cmd = _first_non_empty(args, ("CommandLine", "command", "cmd", "script", "Input", "input"))
    if not cmd or _is_safe_readonly_command(cmd):
        return None
    cwd = _first_non_empty(args, ("Cwd", "cwd", "workdir", "working_directory"))
    summary = _first_non_empty(args, ("toolSummary", "description", "reason"))
    risk = "medium"
    for pat in HIGH_RISK_CMD_PATTERNS:
        if re.search(pat, cmd, flags=re.IGNORECASE):
            risk = "high"
            break
    is_input = name.lower() == "send_command_input"
    if summary:
        action_title = f"运行命令 · {summary}"
    else:
        action_title = "向终端发送输入" if is_input else "运行终端命令"
    return {
        "action_type": "run_command",
        "action_title": action_title,
        "command": cmd,
        "cwd": cwd,
        "risk": risk,
        "reason": summary or "Agent 请求在电脑终端执行命令",
        "impact": (
            "高风险命令：可能删除文件、修改其他会话或改变系统状态"
            if risk == "high"
            else "将在工作区执行命令，可能产生文件变更或副作用"
        ),
        "detail": json.dumps(args, ensure_ascii=False, indent=2),
    }


def _classify_file_call(name: str, args: dict, workspace_paths: List[str], cwd: str) -> dict:
    lower = name.lower()
    target = _first_non_empty(args, ("Path", "TargetFile", "path", "file_path", "target_file"))
    is_delete = "delete" in lower
    is_overwrite = bool(args.get("Overwrite"))
    risk = "high" if is_delete else "medium"
    sensitive_prefixes = ("/etc/", "/usr/", "/System/", "/Library/", str(Path.home() / ".ssh"))
    resolved = _resolve_target_path(target, workspace_paths, cwd)
    is_artifact = bool(target) and not is_delete and _is_antigravity_artifact_path(resolved)
    out_of_ws = False if is_artifact else _is_outside_workspace(resolved, workspace_paths, cwd)
    target_paths = [p for p in (target, str(resolved) if resolved else "") if p]
    is_sensitive = any(tp.startswith(p) for tp in target_paths for p in sensitive_prefixes)
    if target and (is_sensitive or out_of_ws):
        risk = "high"
    action_title = (
        "删除文件" if is_delete else ("覆盖写入文件" if is_overwrite else "修改/写入文件")
    )
    preview_args = dict(args)
    for large_key in ("Content", "content", "Replacement", "ReplacementContent"):
        val = preview_args.get(large_key)
        if isinstance(val, str) and len(val) > 2000:
            preview_args[large_key] = val[:2000] + "\n... (已截断)"
    if is_delete:
        impact = "将永久删除目标文件"
    elif is_artifact:
        impact = "将更新 Antigravity 会话文档（brain 目录）"
    elif out_of_ws:
        impact = "将修改工作区外的文件"
    elif is_overwrite:
        impact = "将覆盖整个文件内容"
    else:
        impact = "将修改目标文件内容"
    return {
        "action_type": "delete_file" if is_delete else ("write_file" if "write" in lower else "edit_file"),
        "action_title": action_title,
        "command": target or name,
        "cwd": str(Path(target).parent) if target else cwd,
        "risk": risk,
        "reason": _first_non_empty(args, ("Description", "Summary", "reason")) or f"Agent 请求调用 {name}",
        "impact": impact,
        "detail": json.dumps(preview_args, ensure_ascii=False, indent=2),
    }


def _is_readonly_mcp_tool(check_name: str, is_prefixed_mcp: bool) -> bool:
    if any(k in check_name for k in HIGH_RISK_MCP_KEYWORDS):
        return False
    return any(
        check_name == p or check_name.startswith(p) or (is_prefixed_mcp and f"_{p}" in check_name)
        for p in READONLY_MCP_PREFIXES
    )


def _classify_mcp_or_browser(name: str, args: dict, cwd: str) -> Optional[dict]:
    lower = name.lower()
    if lower == "call_mcp_tool" or lower.startswith("mcp_"):
        sub_tool = _first_non_empty(args, ("ToolName", "toolName", "tool")) or name
        server = _first_non_empty(args, ("ServerName", "serverName", "server"))
        check_name = sub_tool.lower()
        if _is_readonly_mcp_tool(check_name, lower.startswith("mcp_") and sub_tool == name):
            return None
        risk = "high" if any(k in check_name for k in HIGH_RISK_MCP_KEYWORDS) else "medium"
        full_name = f"{server}.{sub_tool}" if server and server not in sub_tool else sub_tool
        return {
            "action_type": "mcp_tool",
            "action_title": f"调用 MCP · {sub_tool}",
            "command": full_name,
            "cwd": cwd,
            "risk": risk,
            "reason": _first_non_empty(args, ("toolSummary", "reason", "description"))
            or f"Agent 请求调用外部 MCP 工具 {full_name}",
            "impact": "将调用外部 MCP 服务并可能修改外部状态",
            "detail": json.dumps(args, ensure_ascii=False, indent=2)[:2500],
        }

    if lower.startswith("browser_") or lower == "open_browser_url":
        if any(k in lower for k in ("screenshot", "snapshot", "read", "list", "get", "console")):
            return None
        target = _first_non_empty(args, ("url", "Url", "URL", "selector", "text")) or name
        return {
            "action_type": "browser_action",
            "action_title": f"浏览器操作 · {name}",
            "command": target,
            "cwd": cwd,
            "risk": "medium",
            "reason": _first_non_empty(args, ("toolSummary", "reason")) or f"Agent 请求执行浏览器操作 {name}",
            "impact": "将在浏览器中访问页面或触发交互操作",
            "detail": json.dumps(args, ensure_ascii=False, indent=2)[:2500],
        }
    return None


def classify_tool_call(
    tool_name: str,
    args: dict,
    workspace_paths: Optional[List[str]] = None,
    cwd: str = "",
) -> Optional[dict]:
    """Returns approval descriptor dict, or None if the call should auto-allow."""
    name = (tool_name or "").strip()
    lower = name.lower()

    if lower in ("run_command", "bash", "shell", "exec_command", "run_shell_command", "send_command_input"):
        return _classify_command_call(name, args)

    if lower in (
        "write_file",
        "edit_file",
        "write_to_file",
        "replace_file_content",
        "multi_replace_file_content",
        "multi_edit",
        "delete_file",
        "apply_patch",
    ):
        return _classify_file_call(name, args, workspace_paths or [], cwd)

    return _classify_mcp_or_browser(name, args, cwd)


def _read_perm_mode(cid: str) -> str:
    perm_file = SESSIONS_DIR / f"{cid}.permission"
    if perm_file.exists():
        try:
            raw_perm = perm_file.read_text(encoding="utf-8").strip().lower()
            if raw_perm in ("plan", "ask", "auto"):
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
                    if raw_perm in ("plan", "ask", "auto"):
                        return raw_perm
        except Exception:
            pass
    return "ask"


def _write_pending_approval(cid: str, payload: dict, tool_name: str, info: dict) -> tuple:
    PENDING_DIR.mkdir(parents=True, exist_ok=True)
    INBOX_DIR.mkdir(parents=True, exist_ok=True)

    approval_id = f"apr_{int(time.time() * 1000)}_{uuid.uuid4().hex[:8]}"
    now_ms = int(time.time() * 1000)
    timeout_sec = 165.0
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
        "options": [
            {"id": "allow_once", "label": "是，仅本次允许"},
            {"id": "allow_session", "label": "本会话始终允许"},
            {"id": "deny", "label": "拒绝（告诉智能体改用其他方式）"},
            {"id": "abort", "label": "中断当前任务"},
        ],
        "ts": now_ms,
        "expires_at_ms": now_ms + int(timeout_sec * 1000),
    }
    tmp_file = PENDING_DIR / f"{cid}.approval.json.tmp"
    tmp_file.write_text(json.dumps(doc, ensure_ascii=False), encoding="utf-8")
    os.replace(tmp_file, pending_file)
    return pending_file, inbox_file, timeout_sec


def _wait_for_mobile_decision(
    cid: str,
    payload: dict,
    tool_name: str,
    info: dict,
    active_file: Path,
    allow_session_file: Path,
) -> tuple:
    pending_file, inbox_file, timeout_sec = _write_pending_approval(cid, payload, tool_name, info)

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
            if _read_perm_mode(cid) == "auto" or allow_session_file.exists():
                decision = "passthrough"
                break
            if not active_file.exists():
                decision = "abort"
                break
            time.sleep(0.25)
    finally:
        _cleanup_pending()

    return decision, reason


def _apply_mobile_decision(
    decision: str,
    reason: str,
    info: dict,
    cmd_rule: str,
    allow_session_file: Path,
    allow_cmds_file: Path,
) -> None:
    if decision == "passthrough":
        # Leave approval decision to Antigravity IDE's own Turbo/security policy.
        return

    if decision == "allow_session":
        _save_allowed_rule(allow_cmds_file, cmd_rule)
        if info["risk"] != "high":
            try:
                allow_session_file.write_text("1\n", encoding="utf-8")
            except Exception:
                pass
        _emit_json(_build_allow_output(info))
        return

    if decision == "allow_once":
        _emit_json(_build_allow_output(info))
        return

    if decision == "abort":
        for f in (allow_session_file, allow_cmds_file):
            try:
                if f.exists():
                    f.unlink()
            except Exception:
                pass
        deny_msg = reason or "用户在手机端中断了本次授权请求，请停止当前危险操作并等待用户进一步指示。"
    elif decision == "deny":
        deny_msg = reason or "用户在手机端拒绝了本次授权请求，请不要执行该操作，改用其他方案或向用户确认。"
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

    ws_paths = payload.get("workspacePaths") if isinstance(payload.get("workspacePaths"), list) else []
    cwd = str(payload.get("cwd") or "").strip()
    info = classify_tool_call(tool_name, args, ws_paths, cwd)
    if info is None:
        return 0

    perm_mode = _read_perm_mode(cid)
    if perm_mode == "plan":
        _emit_json({
            "decision": "deny",
            "reason": "当前会话处于「只读规划」权限模式，已禁止修改文件或执行写命令。如需修改，请在手机端切换权限模式。",
        })
        return 0

    allow_session_file = SESSIONS_DIR / f"{cid}.allow_session"
    allow_cmds_file = SESSIONS_DIR / f"{cid}.allow_commands.json"
    cmd_rule = _normalize_command_rule(info["action_type"], info["command"])
    if cmd_rule and cmd_rule in _load_allowed_rules(allow_cmds_file):
        _emit_json(_build_allow_output(info))
        return 0

    if perm_mode == "auto" or allow_session_file.exists():
        # Leave approval decision to Antigravity IDE's own Turbo/security policy
        # instead of forcing mobile popups or overriding IDE safety rules.
        return 0

    decision, reason = _wait_for_mobile_decision(
        cid, payload, tool_name, info, active_file, allow_session_file
    )
    _apply_mobile_decision(decision, reason, info, cmd_rule, allow_session_file, allow_cmds_file)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
