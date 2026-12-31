#!/usr/bin/env python3
"""Tool call security & review classifier for Antigravity PreToolUse hook."""
import json
import re
from pathlib import Path
from typing import List, Optional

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
    r"\bgit\s+push\b",
    r"\bgit\s+reset\s+--hard\b",
    r"\bgit\s+clean\s+-[^\n]*f",
    r"\bchmod\s+-R\b",
    r"\bchown\b",
    r"\bmkfs\b",
    r"\bdd\s+if=",
    r"\bkillall\b",
    r"\bpkill\b",
    r"\bkill\s+-9\b",
    r"\blaunchctl\s+(unload|bootout|remove|load|bootstrap|kickstart)\b",
    r"\bsystemctl\b",
    r"\bshutdown\b",
    r"\breboot\b",
    r"\b(npm|pnpm|yarn|cargo)\s+publish\b",
    r"\btwine\s+upload\b",
    r"\bkubectl\s+(apply|delete|patch|exec)\b",
    r"\bdocker\s+(push|rm|rmi|system\s+prune)\b",
    r"\bterraform\s+(apply|destroy)\b",
    r"\bcurl\b[^\n]*\|\s*(ba)?sh\b",
    r"\bwget\b[^\n]*\|\s*(ba)?sh\b",
    r"ConversationService/(Update|Delete)Conversation",
    r"LanguageServerService/",
    r"\bcurl\b[^\n]*-X\s*(POST|PUT|PATCH|DELETE)\b[^\n]*(ANTIGRAVITY_LS_ADDRESS|ANTIGRAVITY_CSRF_TOKEN|exa\.language_server_pb)",
    r"\bDROP\s+(TABLE|DATABASE)\b",
    r"\bTRUNCATE\s+TABLE\b",
)

# Commands reaching outside the isolated sandbox (network / loopback IPC / remote hosts / AppleScript)
# which Antigravity's Auto policy evaluates and intercepts for user confirmation.
SANDBOX_ESCAPE_OR_NET_PATTERNS = (
    r"https?://",
    r"\b(127\.0\.0\.1|localhost|0\.0\.0\.0)\b",
    r"\[::1\]",
    r"\b(curl|wget|nc|ncat|socat|telnet|ssh|scp|sftp|rsync|ftp|sendmail|osascript)\b",
    r"\b(urllib\.request|urllib3|urlopen|httpx|aiohttp|socket\.connect)\b",
    r"\brequests\.(get|post|put|patch|delete|request|Session)\b",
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
    "send",
    "post",
    "dispatch",
)


def first_non_empty(d: dict, keys: tuple) -> str:
    for k in keys:
        v = d.get(k)
        if isinstance(v, str) and v.strip():
            return v.strip()
    return ""


def _truthy_flag(val) -> bool:
    if isinstance(val, bool):
        return val
    if isinstance(val, (int, float)):
        return val != 0
    if isinstance(val, str):
        return val.strip().lower() in ("true", "1", "yes")
    return False


def is_safe_readonly_command(cmd: str) -> bool:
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


def normalize_command_rule(action_type: str, command: str) -> str:
    compact = re.sub(r"\s+", " ", (command or "").strip())
    if not compact:
        return ""
    prefix = "cmd" if action_type == "run_command" else action_type
    return f"{prefix}:{compact[:320]}"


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


def _classify_command_call(name: str, args: dict) -> Optional[dict]:
    lower = name.lower()
    if lower == "manage_task":
        action = first_non_empty(args, ("Action", "action")).lower()
        if action not in ("send_input", "kill"):
            return None
        cmd = first_non_empty(args, ("Input", "input", "TaskId", "task_id")) or f"manage_task:{action}"
    else:
        cmd = first_non_empty(args, ("CommandLine", "command", "cmd", "script", "Input", "input"))

    bypass_sandbox = _truthy_flag(args.get("BypassSandbox", args.get("bypassSandbox")))
    if not cmd or (not bypass_sandbox and is_safe_readonly_command(cmd)):
        return None

    cwd = first_non_empty(args, ("Cwd", "cwd", "workdir", "working_directory"))
    summary = first_non_empty(args, ("toolSummary", "description", "reason"))
    is_destructive = any(re.search(p, cmd, flags=re.IGNORECASE) for p in HIGH_RISK_CMD_PATTERNS)
    is_net_or_ipc = any(re.search(p, cmd, flags=re.IGNORECASE) for p in SANDBOX_ESCAPE_OR_NET_PATTERNS)
    requires_auto_review = is_destructive or bypass_sandbox or is_net_or_ipc
    risk = "high" if requires_auto_review else "medium"

    is_input = lower in ("send_command_input", "manage_task")
    if summary:
        action_title = f"允许 {summary}?"
    else:
        action_title = "允许向终端发送输入?" if is_input else "允许运行终端命令?"

    if is_destructive:
        impact = "高风险命令：可能删除文件、推送远端变更或修改系统状态，执行后不可撤销"
    elif bypass_sandbox and is_net_or_ipc:
        impact = "沙盒外网络/本地服务调用：请求跳出终端沙盒并访问网络或本地服务接口，可能产生外部副作用"
    elif is_net_or_ipc:
        impact = "网络/本地服务通信：命令访问 HTTP、本地端口或外部进程接口（需沙盒外权限确认）"
    elif bypass_sandbox:
        impact = "沙盒外执行：命令请求跳出终端隔离沙盒直接访问宿主机环境"
    else:
        impact = "将在工作区终端执行命令，可能产生文件变更或副作用"

    reason_parts = []
    if summary:
        reason_parts.append(summary)
    if bypass_sandbox:
        reason_parts.append("BypassSandbox=true（请求在隔离沙盒外运行）")
    reason_text = " · ".join(reason_parts) if reason_parts else "Agent 请求在电脑终端执行命令"

    return {
        "action_type": "run_command",
        "action_title": action_title,
        "command": cmd,
        "cwd": cwd,
        "risk": risk,
        "requires_auto_review": requires_auto_review,
        "target_noun": "命令",
        "reason": reason_text,
        "impact": impact,
        "detail": json.dumps(args, ensure_ascii=False, indent=2)[:2500],
    }


def _classify_file_call(name: str, args: dict, workspace_paths: List[str], cwd: str) -> dict:
    lower = name.lower()
    target = first_non_empty(args, ("Path", "TargetFile", "path", "file_path", "target_file"))
    is_delete = "delete" in lower
    is_overwrite = _truthy_flag(args.get("Overwrite"))
    sensitive_prefixes = (
        "/etc/",
        "/usr/",
        "/System/",
        "/Library/",
        str(Path.home() / ".ssh"),
        str(Path.home() / ".gemini" / "config"),
    )
    resolved = _resolve_target_path(target, workspace_paths, cwd)
    is_artifact = bool(target) and not is_delete and _is_antigravity_artifact_path(resolved)
    out_of_ws = False if is_artifact else _is_outside_workspace(resolved, workspace_paths, cwd)
    target_paths = [p for p in (target, str(resolved) if resolved else "") if p]
    is_sensitive = any(tp.startswith(p) for tp in target_paths for p in sensitive_prefixes)

    requires_auto_review = is_delete or bool(target and (is_sensitive or out_of_ws))
    risk = "high" if requires_auto_review else "medium"
    short_name = Path(target).name if target else name
    verb = "删除文件" if is_delete else ("覆盖写入文件" if is_overwrite else "修改文件")
    action_title = f"允许{verb} {short_name}?"

    preview_args = dict(args)
    for large_key in ("Content", "content", "Replacement", "ReplacementContent"):
        val = preview_args.get(large_key)
        if isinstance(val, str) and len(val) > 1800:
            preview_args[large_key] = val[:1800] + "\n... (已截断)"

    if is_delete:
        impact = "将永久删除目标文件"
    elif is_sensitive:
        impact = "将修改系统或配置敏感路径文件"
    elif is_artifact:
        impact = "将更新 Antigravity 会话产物文档（brain 目录）"
    elif out_of_ws:
        impact = "将修改当前工作区目录之外的文件"
    elif is_overwrite:
        impact = "将覆盖整个目标文件内容"
    else:
        impact = "将修改工作区内文件内容"

    return {
        "action_type": "delete_file" if is_delete else ("write_file" if "write" in lower else "edit_file"),
        "action_title": action_title,
        "command": target or name,
        "cwd": str(Path(target).parent) if target else cwd,
        "risk": risk,
        "requires_auto_review": requires_auto_review,
        "target_noun": "文件操作",
        "reason": first_non_empty(args, ("Description", "Summary", "reason")) or f"Agent 请求调用 {name}",
        "impact": impact,
        "detail": json.dumps(preview_args, ensure_ascii=False, indent=2)[:2500],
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
        sub_tool = first_non_empty(args, ("ToolName", "toolName", "tool")) or name
        server = first_non_empty(args, ("ServerName", "serverName", "server"))
        check_name = sub_tool.lower()
        if _is_readonly_mcp_tool(check_name, lower.startswith("mcp_") and sub_tool == name):
            return None
        risk = "high" if any(k in check_name for k in HIGH_RISK_MCP_KEYWORDS) else "medium"
        full_name = f"{server}.{sub_tool}" if server and server not in sub_tool else sub_tool
        return {
            "action_type": "mcp_tool",
            "action_title": f"允许调用 MCP · {sub_tool}?",
            "command": full_name,
            "cwd": cwd,
            "risk": risk,
            "requires_auto_review": True,
            "target_noun": "MCP 工具",
            "reason": first_non_empty(args, ("toolSummary", "reason", "description"))
            or f"Agent 请求调用外部 MCP 工具 {full_name}",
            "impact": "将调用外部 MCP 服务并可能触发外部系统变更",
            "detail": json.dumps(args, ensure_ascii=False, indent=2)[:2500],
        }

    if lower.startswith("browser_") or lower == "open_browser_url":
        if any(k in lower for k in ("screenshot", "snapshot", "read", "list", "get", "console")):
            return None
        target = first_non_empty(args, ("url", "Url", "URL", "selector", "text")) or name
        return {
            "action_type": "browser_action",
            "action_title": f"允许浏览器操作 · {name}?",
            "command": target,
            "cwd": cwd,
            "risk": "medium",
            "requires_auto_review": True,
            "target_noun": "浏览器操作",
            "reason": first_non_empty(args, ("toolSummary", "reason")) or f"Agent 请求执行浏览器操作 {name}",
            "impact": "将在浏览器中访问外部页面或执行交互操作",
            "detail": json.dumps(args, ensure_ascii=False, indent=2)[:2500],
        }
    return None


def classify_tool_call(
    tool_name: str,
    args: dict,
    workspace_paths: Optional[List[str]] = None,
    cwd: str = "",
) -> Optional[dict]:
    """Returns structured approval metadata dict, or None if safe/read-only."""
    name = (tool_name or "").strip()
    lower = name.lower()
    if lower in (
        "run_command",
        "bash",
        "shell",
        "exec_command",
        "run_shell_command",
        "send_command_input",
        "manage_task",
    ):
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
