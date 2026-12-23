#include "infrastructure/engines/grok_daemon_client.hpp"

#include "infrastructure/os/engine_helpers.hpp"
#include "infrastructure/storage/jsonl_mirror_store.hpp"
#include "shell_util.hpp"

#include <algorithm>
#include <cctype>
#include <cstddef>
#include <filesystem>

namespace fs = std::filesystem;

namespace agent_pocket {

namespace {

bool IsDaemonAuthErrorText(const std::string& text) {
  std::string lower = text;
  std::transform(lower.begin(), lower.end(), lower.begin(),
                 [](unsigned char c) { return static_cast<char>(std::tolower(c)); });
  return lower.find("unauthenticated") != std::string::npos ||
         lower.find("authentication required") != std::string::npos ||
         lower.find("not logged in") != std::string::npos ||
         lower.find("unauthorized") != std::string::npos ||
         lower.find("sign in") != std::string::npos;
}

std::string DecodeBase64(const std::string& in) {
  static constexpr int kDec[256] = {
      -1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,
      -1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,62,-1,-1,-1,63,52,53,54,55,56,57,58,59,60,61,-1,-1,-1,-1,-1,-1,
      -1, 0, 1, 2, 3, 4, 5, 6, 7, 8, 9,10,11,12,13,14,15,16,17,18,19,20,21,22,23,24,25,-1,-1,-1,-1,-1,
      -1,26,27,28,29,30,31,32,33,34,35,36,37,38,39,40,41,42,43,44,45,46,47,48,49,50,51,-1,-1,-1,-1,-1,
      -1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,
      -1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,
      -1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,
      -1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,-1,
  };
  std::string out;
  out.reserve((in.size() * 3) / 4);
  int val = 0, valb = -8;
  for (unsigned char c : in) {
    if (c == '=') break;
    int d = kDec[c];
    if (d == -1) continue;
    val = (val << 6) + d;
    valb += 6;
    if (valb >= 0) {
      out.push_back(static_cast<char>((val >> valb) & 0xFF));
      valb -= 8;
    }
  }
  return out;
}

}  // namespace

std::string FindGrokDaemonSocket() {
#ifdef _WIN32
  return "";
#else
  const std::string home = HomeDir();
  if (home.empty()) return "";
  const std::vector<std::string> candidates = {
      home + "/.grok/agent-host-daemon/daemon.sock",
      home + "/.molten-glass/daemon.sock",
      home + "/.cursor-agents/daemon.sock",
  };
  for (const auto& p : candidates) {
    std::error_code ec;
    if (fs::is_socket(p, ec)) return p;
  }
  return "";
#endif
}

GrokDaemonProbeResult ProbeGrokDaemon() {
  GrokDaemonProbeResult res;
  res.socket_path = FindGrokDaemonSocket();
  if (res.socket_path.empty()) return res;

  const char* py = R"PY(
import json, subprocess, sys
sock = sys.argv[1]
r = subprocess.run(
    ["curl", "-sS", "--max-time", "3", "--unix-socket", sock, "--http2-prior-knowledge",
     "-H", "Content-Type: application/json", "-d", "{}",
     "http://localhost/agent.v1.AgentHostService/ListModels"],
    capture_output=True, text=True
)
if r.returncode != 0:
    print("ERR\t" + (r.stderr or r.stdout).strip().replace("\n", " ")[:200])
    sys.exit(0)
try:
    data = json.loads(r.stdout or "{}")
except Exception as e:
    print("ERR\tinvalid json: " + str(e))
    sys.exit(0)
if "code" in data and "models" not in data:
    print("RPC_ERR\t" + str(data.get("code", "")) + ":" + str(data.get("message", "")))
    sys.exit(0)
models = []
for m in (data.get("models") or []):
    mid = str(m.get("modelId") or "").strip()
    if mid == "default":
        mid = "auto"
    if mid and mid not in models:
        models.append(mid)
    if len(models) >= 12:
        break
if not models:
    models = ["auto"]
print("OK\t" + ",".join(models))
)PY";

  auto r = RunCommand(
      std::string("python3 -c ") + ShellQuote(py) + " " + ShellQuote(res.socket_path), "", 5000);
  const std::string line = Trim(r.stdout_text);
  if (line.rfind("OK\t", 0) == 0) {
    res.status = GrokDaemonStatus::kReady;
    std::string csv = line.substr(3);
    size_t start = 0;
    while (start <= csv.size()) {
      size_t comma = csv.find(',', start);
      std::string item =
          Trim(comma == std::string::npos ? csv.substr(start) : csv.substr(start, comma - start));
      if (!item.empty()) res.models.push_back(item);
      if (comma == std::string::npos) break;
      start = comma + 1;
    }
    if (res.models.empty()) res.models = {"auto"};
    return res;
  }
  if (line.rfind("RPC_ERR\t", 0) == 0) {
    res.error_detail = line.substr(8);
    res.status = IsDaemonAuthErrorText(res.error_detail)
                     ? GrokDaemonStatus::kUnauthenticated
                     : GrokDaemonStatus::kUnavailable;
    return res;
  }
  res.error_detail = line.rfind("ERR\t", 0) == 0 ? line.substr(4) : Trim(r.stderr_text);
  return res;
}

std::vector<SessionSummary> ListGrokDaemonSessions(const std::string& socket_path, int limit) {
  if (socket_path.empty()) return {};
  const char* py = R"PY(
import json, subprocess, sys
sock, limit = sys.argv[1], int(sys.argv[2])
r = subprocess.run(
    ["curl", "-sS", "--max-time", "4", "--unix-socket", sock, "--http2-prior-knowledge",
     "-H", "Content-Type: application/json",
     "-d", json.dumps({"limit": limit, "allWorkspaces": True}),
     "http://localhost/agent.v1.AgentHostService/ListSessions"],
    capture_output=True, text=True
)
if r.returncode != 0:
    sys.exit(1)
data = json.loads(r.stdout or "{}")
for s in (data.get("sessions") or [])[:limit]:
    sid = str(s.get("sessionId") or "").strip()
    if not sid: continue
    title = (s.get("title") or sid).strip().replace("\t", " ").replace("\n", " ")
    wps = ((s.get("workspace") or {}).get("workspacePaths") or [])
    cwd = str(wps[0]).rstrip("/") if wps else ""
    upd = str(s.get("updatedAt") or s.get("createdAt") or "")
    st_raw = str(s.get("status") or "")
    st = "RUN_STATE_RUNNING" if "RUNNING" in st_raw else "grok_desktop"
    print(f"{sid}\t{title}\t{cwd}\t{upd}\t{st}")
)PY";
  auto r = RunCommand(std::string("python3 -c ") + ShellQuote(py) + " " +
                          ShellQuote(socket_path) + " " + std::to_string(limit),
                      "", 6000);
  if (r.exit_code != 0) return {};
  return JsonlMirrorStore::ParseSessionTsv("cursor", r.stdout_text);
}

bool CreateGrokDaemonSession(const std::string& socket_path,
                             const std::string& cwd,
                             std::string* out_session_id,
                             std::string* out_error,
                             bool* out_is_auth_error) {
  if (out_is_auth_error) *out_is_auth_error = false;
  if (socket_path.empty()) return false;
  const char* py = R"PY(
import json, subprocess, sys, uuid
sock, cwd = sys.argv[1], sys.argv[2]
sid = str(uuid.uuid4())
body = {"sessionId": sid}
if cwd:
    body["sessionOptions"] = {"workspacePaths": [cwd]}
r = subprocess.run(
    ["curl", "-sS", "--max-time", "8", "--unix-socket", sock, "--http2-prior-knowledge",
     "-H", "Content-Type: application/json", "-d", json.dumps(body),
     "http://localhost/agent.v1.AgentHostService/CreateSession"],
    capture_output=True, text=True
)
if r.returncode != 0:
    print("ERR\t" + (r.stderr or r.stdout).strip())
    sys.exit(1)
try:
    data = json.loads(r.stdout or "{}")
except Exception:
    data = {}
if "code" in data and data.get("code"):
    print("ERR\t" + str(data.get("code")) + ": " + str(data.get("message", "")))
    sys.exit(1)
print("OK\t" + sid)
)PY";
  auto r = RunCommand(std::string("python3 -c ") + ShellQuote(py) + " " +
                          ShellQuote(socket_path) + " " + ShellQuote(cwd),
                      "", 10000);
  std::string line = Trim(r.stdout_text);
  if (r.exit_code == 0 && line.rfind("OK\t", 0) == 0) {
    if (out_session_id) *out_session_id = Trim(line.substr(3));
    return true;
  }
  std::string err = line.rfind("ERR\t", 0) == 0 ? line.substr(4) : Trim(r.stderr_text);
  if (out_error) *out_error = err;
  if (out_is_auth_error) *out_is_auth_error = IsDaemonAuthErrorText(err);
  return false;
}

ActionResult SendGrokDaemonMessage(const std::string& socket_path,
                                   const std::string& session_id,
                                   const std::string& prompt,
                                   const std::string& model,
                                   const ToolProgressFn& on_progress) {
  ActionResult res;
  res.tool_id = "cursor";
  res.session_id = session_id;
  res.mode = "desktop_live";

  const char* py = R"PY(
import base64, json, struct, subprocess, sys, threading

sock, sid, prompt, model = sys.argv[1], sys.argv[2], sys.argv[3], sys.argv[4]
def emit(tag, text):
    b64 = base64.b64encode((text or "").encode("utf-8", "replace")).decode("ascii")
    print(f"{tag}\t{b64}", flush=True)

req_bytes = json.dumps({"sessionId": sid}).encode("utf-8")
frame = struct.pack(">BI", 0, len(req_bytes)) + req_bytes

attach = subprocess.Popen(
    ["curl", "-sS", "-N", "--max-time", "1800", "--unix-socket", sock, "--http2-prior-knowledge",
     "-H", "Content-Type: application/connect+json", "--data-binary", "@-",
     "http://localhost/agent.v1.AgentHostService/AttachSession"],
    stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE
)
attach.stdin.write(frame)
attach.stdin.close()

attached_ready = threading.Event()
send_done = threading.Event()
send_result = {"ok": False, "turn_id": "", "err": ""}

def do_send():
    attached_ready.wait(timeout=1.0)
    body = {"sessionId": sid, "text": prompt}
    if model and model != "auto":
        body["modelId"] = model
    r = subprocess.run(
        ["curl", "-sS", "--max-time", "15", "--unix-socket", sock, "--http2-prior-knowledge",
         "-H", "Content-Type: application/json", "-d", json.dumps(body),
         "http://localhost/agent.v1.AgentHostService/SendMessage"],
        capture_output=True, text=True
    )
    if r.returncode != 0:
        send_result["err"] = (r.stderr or r.stdout).strip()
        send_done.set()
        try: attach.terminate()
        except Exception: pass
        return
    try:
        d = json.loads(r.stdout or "{}")
    except Exception as e:
        send_result["err"] = str(e)
        send_done.set()
        try: attach.terminate()
        except Exception: pass
        return
    if d.get("code"):
        send_result["err"] = f"{d.get('code')}: {d.get('message', '')}"
        send_done.set()
        try: attach.terminate()
        except Exception: pass
        return
    send_result["ok"] = True
    send_result["turn_id"] = str(d.get("turnId") or "")
    send_done.set()

t = threading.Thread(target=do_send, daemon=True)
t.start()

def read_exact(stream, n):
    buf = bytearray()
    while len(buf) < n:
        chunk = stream.read(n - len(buf))
        if not chunk:
            return None
        buf.extend(chunk)
    return bytes(buf)

accumulated = []
turn_active = False
finished = False
err_msg = ""

while True:
    hdr = read_exact(attach.stdout, 5)
    if not hdr:
        break
    flags, length = struct.unpack(">BI", hdr)
    payload = read_exact(attach.stdout, length)
    if payload is None:
        break
    if flags & 2:
        try:
            end_obj = json.loads(payload.decode("utf-8", "ignore"))
            if "error" in end_obj:
                err_msg = str((end_obj["error"] or {}).get("message") or end_obj["error"])
        except Exception:
            pass
        break
    try:
        ev = json.loads(payload.decode("utf-8", "ignore"))
    except Exception:
        continue
    if not attached_ready.is_set():
        attached_ready.set()
    if "turnStarted" in ev:
        send_done.wait(timeout=2.0)
        tid = str((ev.get("turnStarted") or {}).get("turnId") or "")
        target_tid = send_result["turn_id"]
        if send_result["ok"] and (not target_tid or not tid or tid == target_tid):
            turn_active = True
    iu = ev.get("interactionUpdate")
    if isinstance(iu, dict) and turn_active:
        if "textDelta" in iu:
            txt = str((iu.get("textDelta") or {}).get("text") or "")
            if txt:
                accumulated.append(txt)
                emit("D", "".join(accumulated))
        if "turnEnded" in iu or "turnCompleted" in iu:
            finished = True
            break
        if "turnFailed" in iu or "error" in iu:
            err_obj = iu.get("turnFailed") or iu.get("error")
            err_msg = str(err_obj)
            break

t.join(timeout=2.0)
try:
    attach.terminate()
    attach.wait(timeout=2)
except Exception:
    try: attach.kill()
    except Exception: pass

if send_done.is_set() and not send_result["ok"]:
    emit("E", send_result["err"])
    sys.exit(1)
if err_msg and not accumulated:
    emit("E", err_msg)
    sys.exit(1)
emit("F", "".join(accumulated))
)PY";

  std::string cmd = std::string("python3 -c ") + ShellQuote(py) + " " +
                    ShellQuote(socket_path) + " " + ShellQuote(session_id) + " " +
                    ShellQuote(prompt) + " " + ShellQuote(model);

  std::string final_text;
  std::string err_text;
  bool got_done = false;
  auto on_line = [&](const std::string& line) {
    if (line.size() < 2 || line[1] != '\t') return;
    const char tag = line[0];
    const std::string decoded = DecodeBase64(line.substr(2));
    if (tag == 'D') {
      if (!decoded.empty()) {
        final_text = decoded;
        if (on_progress) on_progress(session_id, final_text);
      }
    } else if (tag == 'F') {
      got_done = true;
      if (!decoded.empty()) final_text = decoded;
    } else if (tag == 'E') {
      err_text = decoded;
    }
  };

  constexpr int kTurnTimeoutMs = 30 * 60 * 1000;
  auto r = RunCommand(cmd, "", kTurnTimeoutMs, false, on_line);
  if (!err_text.empty() && !got_done) {
    if (IsDaemonAuthErrorText(err_text)) {
      res.error_code = "AUTH_REQUIRED";
      res.error_message = "Grok Build 桌面端尚未登录授权，请先在电脑 Grok Build 完成登录";
      return res;
    }
    res.error_code = "SEND_FAILED";
    res.error_message = err_text;
    return res;
  }
  if (r.exit_code == 0 && (got_done || !final_text.empty())) {
    res.ok = true;
    res.reply_text = final_text.empty() ? "Grok Build 已执行完成（可在桌面端查看详情）" : final_text;
    return res;
  }
  res.error_code = "SEND_FAILED";
  std::string fallback_err = Trim(r.stderr_text.empty() ? r.stdout_text : r.stderr_text);
  res.error_message = fallback_err.empty() ? "Grok Build 桌面端守护进程通信失败" : fallback_err;
  return res;
}

bool DeleteGrokDaemonSession(const std::string& socket_path,
                             const std::string& session_id,
                             std::string* out_error) {
  if (socket_path.empty() || session_id.empty()) return false;
  const char* py = R"PY(
import json, subprocess, sys
sock, sid = sys.argv[1], sys.argv[2]
r = subprocess.run(
    ["curl", "-sS", "--max-time", "6", "--unix-socket", sock, "--http2-prior-knowledge",
     "-H", "Content-Type: application/json", "-d", json.dumps({"sessionId": sid}),
     "http://localhost/agent.v1.AgentHostService/DeleteSession"],
    capture_output=True, text=True
)
if r.returncode != 0:
    print((r.stderr or r.stdout).strip())
    sys.exit(1)
d = json.loads(r.stdout or "{}")
if d.get("code"):
    print(f"{d.get('code')}: {d.get('message', '')}")
    sys.exit(1)
)PY";
  auto r = RunCommand(std::string("python3 -c ") + ShellQuote(py) + " " +
                          ShellQuote(socket_path) + " " + ShellQuote(session_id),
                      "", 8000);
  if (r.exit_code == 0) return true;
  if (out_error) *out_error = Trim(r.stdout_text.empty() ? r.stderr_text : r.stdout_text);
  return false;
}

}  // namespace agent_pocket
