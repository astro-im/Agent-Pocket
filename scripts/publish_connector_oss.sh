#!/usr/bin/env bash
# Connector 双边发布脚本（阿里云 OSS + GitHub Releases）
# 内置 8 并发 HTTP Range 分块抗断流下载器：可从 GitHub Actions Run / GitHub Release / 本地目录收集三端包，
# 在 Apple Silicon Mac 上支持直接复用本机 Release 构建打包 macOS arm64（免等 GitHub macOS 队列），
# 并一键双边同步到阿里云 OSS（含 releases/<tag>/、releases/ 与 connector-latest.json）及 GitHub Releases。
#
# 用法:
#   bash scripts/publish_connector_oss.sh <tag> [选项]
# 选项:
#   --from-run <run_id>   从指定 GitHub Actions Run 并发分片拉取 Windows/Linux (及可选 macOS) Artifacts
#   --local-macos         使用本机 connector/build Release 产物打包 agent-pocket-macos-arm64.tar.gz
#   --dir <assets_dir>    直接使用本地目录中已准备好的三端产物
#   --publish-github      同时创建或覆盖更新 GitHub Release (<tag>)
#   --commit <short_sha>  指定写入 connector-latest.json 的 7 位 commit SHA
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ENV_FILE="${AGENT_POCKET_ENV_FILE:-$ROOT_DIR/.env}"
if [[ ! -f "$ENV_FILE" && -f "$HOME/.agent-pocket/.env" ]]; then
  ENV_FILE="$HOME/.agent-pocket/.env"
fi
if [[ -f "$ENV_FILE" ]]; then
  set -a
  # shellcheck disable=SC1090
  source "$ENV_FILE"
  set +a
fi

: "${AGENT_POCKET_OSS_ACCESS_KEY_ID:?请在 .env 或环境变量中设置 AGENT_POCKET_OSS_ACCESS_KEY_ID}"
: "${AGENT_POCKET_OSS_ACCESS_KEY_SECRET:?请在 .env 或环境变量中设置 AGENT_POCKET_OSS_ACCESS_KEY_SECRET}"
OSS_BUCKET="${AGENT_POCKET_OSS_BUCKET:-agent-pocket-9h6wm4-public-bj}"
OSS_ENDPOINT="${AGENT_POCKET_OSS_ENDPOINT:-oss-cn-beijing.aliyuncs.com}"
OSS_PREFIX="${AGENT_POCKET_OSS_PREFIX:-releases}"
PUBLIC_BASE_URL="${AGENT_POCKET_OSS_PUBLIC_BASE_URL:-https://${OSS_BUCKET}.${OSS_ENDPOINT}/${OSS_PREFIX}}"
REPO="${AGENT_POCKET_REPO:-astro-im/Agent-Pocket}"

TAG=""
RUN_ID=""
ASSETS_DIR=""
COMMIT_SHA=""
LOCAL_MACOS=false
PUBLISH_GITHUB=false

while [[ $# -gt 0 ]]; do
  case "$1" in
    --from-run)
      RUN_ID="${2:-}"
      shift 2
      ;;
    --local-macos)
      LOCAL_MACOS=true
      shift
      ;;
    --dir)
      ASSETS_DIR="${2:-}"
      shift 2
      ;;
    --publish-github)
      PUBLISH_GITHUB=true
      shift
      ;;
    --commit)
      COMMIT_SHA="${2:-}"
      shift 2
      ;;
    -h|--help)
      sed -n '2,15p' "${BASH_SOURCE[0]}"
      exit 0
      ;;
    -*)
      echo "未知参数: $1" >&2
      exit 1
      ;;
    *)
      if [[ -z "$TAG" ]]; then
        TAG="$1"
      else
        echo "多余参数: $1" >&2
        exit 1
      fi
      shift
      ;;
  esac
done

if [[ -z "$TAG" ]]; then
  TAG="$(git -C "$ROOT_DIR" describe --tags --abbrev=0 2>/dev/null || true)"
fi
if [[ -z "$TAG" ]]; then
  echo "请指定发布标签，例如: bash scripts/publish_connector_oss.sh v0.3.0" >&2
  exit 1
fi
VERSION_CLEAN="${TAG#v}"

if [[ -z "$COMMIT_SHA" ]]; then
  COMMIT_SHA="$(git -C "$ROOT_DIR" rev-list -n 1 "$TAG" 2>/dev/null | cut -c1-7 || true)"
  if [[ -z "$COMMIT_SHA" ]]; then
    COMMIT_SHA="$(git -C "$ROOT_DIR" rev-parse --short HEAD 2>/dev/null || echo "unknown")"
  fi
fi

TMP_WORK="$(mktemp -d "${TMPDIR:-/tmp}/ap-oss-sync.XXXXXX")"
trap 'rm -rf "$TMP_WORK"' EXIT

package_local_macos() {
  local mac_stage="$TMP_WORK/_mac_stage"
  mkdir -p "$mac_stage"
  # Always reconfigure & rebuild after commit/tag so AGENT_POCKET_VERSION and
  # AGENT_POCKET_GIT_SHA baked into the binary match the release tag & HEAD.
  echo "▶ 正在重新配置并编译本机 macOS arm64 Release 二进制（对齐 ${TAG} / ${COMMIT_SHA}）..."
  cmake -S "$ROOT_DIR/connector" -B "$ROOT_DIR/connector/build" -DCMAKE_BUILD_TYPE=Release
  cmake --build "$ROOT_DIR/connector/build" --target agent-pocket -j

  local bin_path="$ROOT_DIR/connector/build/agent-pocket"
  local built_banner
  built_banner="$("$bin_path" --help 2>&1 | head -n 1 || true)"
  if [[ "$built_banner" != *"v${VERSION_CLEAN}"* ]]; then
    echo "✗ 本机编译产物版本号不匹配：期望包含 v${VERSION_CLEAN}，实际: ${built_banner}" >&2
    exit 1
  fi
  if [[ -n "$COMMIT_SHA" && "$COMMIT_SHA" != "unknown" ]]; then
    if ! strings "$bin_path" | grep -Fqx "$COMMIT_SHA"; then
      echo "✗ 本机编译产物 commit 不匹配：期望包含 ${COMMIT_SHA}" >&2
      exit 1
    fi
  fi
  echo "  ✓ 校验通过: ${built_banner} (${COMMIT_SHA})"

  cp "$bin_path" "$mac_stage/"
  chmod 755 "$mac_stage/agent-pocket"
  for libfile in \
    "$ROOT_DIR/connector/build/libim_net_sdk.dylib" \
    "$ROOT_DIR/connector/build/_prebuilt_sdk/lib/libim_net_sdk.dylib" \
    "$ROOT_DIR/connector/build/lib/release/libim_net_sdk.dylib"; do
    if [[ -f "$libfile" ]]; then
      cp "$libfile" "$mac_stage/"
      break
    fi
  done
  cp -R "$ROOT_DIR/connector/plugins" "$mac_stage/plugins"
  tar -czf "$TMP_WORK/agent-pocket-macos-arm64.tar.gz" -C "$mac_stage" .
  rm -rf "$mac_stage"
  echo "  ✓ 已打包本机 agent-pocket-macos-arm64.tar.gz"
}

if [[ -n "$ASSETS_DIR" ]]; then
  cp "$ASSETS_DIR"/* "$TMP_WORK/" 2>/dev/null || true
else
  if $LOCAL_MACOS && [[ "$(uname -s)-$(uname -m)" == "Darwin-arm64" ]]; then
    package_local_macos
  fi

  if [[ -n "$RUN_ID" ]]; then
    echo "▶ 正在从 GitHub Actions Run (${RUN_ID}) 并发分片拉取跨平台构建产物..."
    REPO="$REPO" RUN_ID="$RUN_ID" WORK_DIR="$TMP_WORK" NEED_MAC="$([[ -f "$TMP_WORK/agent-pocket-macos-arm64.tar.gz" ]] && echo 0 || echo 1)" \
    python3 - <<'PY'
import concurrent.futures, json, os, re, subprocess, time, zipfile

repo = os.environ["REPO"]
run_id = os.environ["RUN_ID"]
work_dir = os.environ["WORK_DIR"]
need_mac = os.environ["NEED_MAC"] == "1"
token = subprocess.check_output(["gh", "auth", "token"], text=True).strip()

wanted = {"agent-pocket-windows-x64", "agent-pocket-linux-x64"}
if need_mac:
    wanted.add("agent-pocket-macos-arm64")

raw = subprocess.check_output(
    ["gh", "api", f"repos/{repo}/actions/runs/{run_id}/artifacts"], text=True
)
arts = {a["name"]: str(a["id"]) for a in json.loads(raw).get("artifacts", []) if not a.get("expired")}
missing = wanted - set(arts.keys())
if missing:
    raise SystemExit(f"Run {run_id} 缺少构建产物: {sorted(missing)}（当前已有: {sorted(arts.keys())}）")

def get_signed_url(aid):
    api = f"https://api.github.com/repos/{repo}/actions/artifacts/{aid}/zip"
    for _ in range(6):
        p = subprocess.run(
            ["curl", "-sS", "-D", "-", "-o", "/dev/null", "--max-time", "15",
             "-H", f"Authorization: Bearer {token}", "-H", "Accept: application/vnd.github+json", api],
            capture_output=True, text=True
        )
        m = re.search(r"(?im)^location:\s*(\S+)\s*$", p.stdout)
        if m:
            return m.group(1).strip()
        time.sleep(1)
    raise RuntimeError(f"无法获取 Artifact {aid} 下载直链")

def download_zip(name, aid):
    out_zip = os.path.join(work_dir, f"_{name}.zip")
    signed = get_signed_url(aid)
    hdr = subprocess.check_output(
        ["curl", "-sS", "-D", "-", "-o", "/dev/null", "--retry", "4", "--max-time", "15",
         "-H", "Range: bytes=0-0", signed], text=True
    )
    m = re.search(r"(?im)^content-range:\s*bytes\s+0-0/(\d+)\s*$", hdr)
    total = int(m.group(1))
    print(f"  ↓ {name} ({total/1024/1024:.2f} MB)...", flush=True)
    chunk = 512 * 1024
    ranges = [(s, min(s + chunk - 1, total - 1)) for s in range(0, total, chunk)]

    def fetch_one(idx_rng):
        idx, (s, e) = idx_rng
        pf = f"{out_zip}.p{idx}"
        expect = e - s + 1
        for att in range(1, 7):
            url = signed if att <= 3 else get_signed_url(aid)
            rc = subprocess.call(["curl", "-fsSL", "--max-time", "25", "-r", f"{s}-{e}", "-o", pf, url])
            if rc == 0 and os.path.exists(pf) and os.path.getsize(pf) == expect:
                return idx, pf
            time.sleep(1)
        raise RuntimeError(f"{name} 分片 {s}-{e} 下载失败")

    with concurrent.futures.ThreadPoolExecutor(max_workers=8) as pool:
        parts = dict(pool.map(fetch_one, enumerate(ranges)))
    with open(out_zip, "wb") as out:
        for i in range(len(ranges)):
            with open(parts[i], "rb") as f:
                out.write(f.read())
            os.remove(parts[i])
    with zipfile.ZipFile(out_zip, "r") as zf:
        zf.extractall(work_dir)
    os.remove(out_zip)

for name in sorted(wanted):
    download_zip(name, arts[name])
PY
  else
    echo "▶ 正在从 GitHub Release (${REPO} @ ${TAG}) 并发分片拉取三端构建产物..."
    REPO="$REPO" TAG="$TAG" WORK_DIR="$TMP_WORK" python3 - <<'PY'
import concurrent.futures, json, os, re, subprocess, time

repo, tag, work_dir = os.environ["REPO"], os.environ["TAG"], os.environ["WORK_DIR"]
raw = subprocess.check_output(["gh", "release", "view", tag, "--repo", repo, "--json", "assets"], text=True)
assets = {a["name"]: (a["url"], int(a["size"])) for a in json.loads(raw).get("assets", [])}
for fname in ["agent-pocket-macos-arm64.tar.gz", "agent-pocket-linux-x64.tar.gz", "agent-pocket-windows-x64.zip"]:
    if os.path.exists(os.path.join(work_dir, fname)):
        continue
    if fname not in assets:
        raise SystemExit(f"Release {tag} 中未找到 {fname}")
    url, total = assets[fname]
    out_file = os.path.join(work_dir, fname)
    print(f"  ↓ {fname} ({total/1024/1024:.2f} MB)...", flush=True)
    chunk = 512 * 1024
    ranges = [(s, min(s + chunk - 1, total - 1)) for s in range(0, total, chunk)]

    def fetch_one(idx_rng):
        idx, (s, e) = idx_rng
        pf = f"{out_file}.p{idx}"
        expect = e - s + 1
        for _ in range(6):
            rc = subprocess.call(["curl", "-fsSL", "--max-time", "25", "-r", f"{s}-{e}", "-o", pf, url])
            if rc == 0 and os.path.exists(pf) and os.path.getsize(pf) == expect:
                return idx, pf
            time.sleep(1)
        raise RuntimeError(f"{fname} 分片 {s}-{e} 下载失败")

    with concurrent.futures.ThreadPoolExecutor(max_workers=8) as pool:
        parts = dict(pool.map(fetch_one, enumerate(ranges)))
    with open(out_file, "wb") as out:
        for i in range(len(ranges)):
            with open(parts[i], "rb") as f:
                out.write(f.read())
            os.remove(parts[i])
PY
  fi
fi

cp "$ROOT_DIR/connector/scripts/install.sh" "$TMP_WORK/install.sh"
cp "$ROOT_DIR/connector/scripts/install.ps1" "$TMP_WORK/install.ps1"

for rf in "agent-pocket-macos-arm64.tar.gz" "agent-pocket-linux-x64.tar.gz" "agent-pocket-windows-x64.zip" "install.sh" "install.ps1"; do
  if [[ ! -f "$TMP_WORK/$rf" ]]; then
    echo "缺少发布产物: $TMP_WORK/$rf" >&2
    exit 1
  fi
done

(
  cd "$TMP_WORK"
  if command -v sha256sum >/dev/null 2>&1; then
    sha256sum agent-pocket-linux-x64.tar.gz agent-pocket-macos-arm64.tar.gz agent-pocket-windows-x64.zip > SHA256SUMS.txt
  else
    shasum -a 256 agent-pocket-linux-x64.tar.gz agent-pocket-macos-arm64.tar.gz agent-pocket-windows-x64.zip > SHA256SUMS.txt
  fi
)

PUBLISHED_AT="$(date -u +"%Y-%m-%dT%H:%M:%SZ")"

echo "▶ [1/2] 正在发布 Connector ${TAG} (commit ${COMMIT_SHA}) 到阿里云 OSS..."
OSS_BUCKET="$OSS_BUCKET" OSS_ENDPOINT="$OSS_ENDPOINT" OSS_PREFIX="$OSS_PREFIX" \
PUBLIC_BASE_URL="$PUBLIC_BASE_URL" WORK_DIR="$TMP_WORK" TAG="$TAG" \
VERSION_CLEAN="$VERSION_CLEAN" COMMIT_SHA="$COMMIT_SHA" PUBLISHED_AT="$PUBLISHED_AT" REPO="$REPO" \
python3 - <<'PY'
import base64, datetime, hashlib, hmac, http.client, json, os, time, xml.etree.ElementTree as ET

ak, sk = os.environ["AGENT_POCKET_OSS_ACCESS_KEY_ID"], os.environ["AGENT_POCKET_OSS_ACCESS_KEY_SECRET"]
bucket, ep = os.environ["OSS_BUCKET"], os.environ["OSS_ENDPOINT"]
prefix = os.environ["OSS_PREFIX"].strip("/")
public_base = os.environ["PUBLIC_BASE_URL"].rstrip("/")
work_dir, tag, version = os.environ["WORK_DIR"], os.environ["TAG"], os.environ["VERSION_CLEAN"]
commit, published_at, repo = os.environ["COMMIT_SHA"], os.environ["PUBLISHED_AT"], os.environ["REPO"]

def oss_req(method, key, query="", body=b"", ctype="", extra=None, timeout=60):
    date = datetime.datetime.now(datetime.timezone.utc).strftime("%a, %d %b %Y %H:%M:%S GMT")
    extra = extra or {}
    oss_h = sorted((k.lower(), v.strip()) for k, v in extra.items() if k.lower().startswith("x-oss-"))
    canon_h = "".join(f"{k}:{v}\n" for k, v in oss_h)
    sub = f"?{query}" if query else ""
    s2s = f"{method}\n\n{ctype}\n{date}\n{canon_h}/{bucket}/{key}{sub}"
    sig = base64.b64encode(hmac.new(sk.encode(), s2s.encode(), hashlib.sha1).digest()).decode()
    hdrs = {"Date": date, "Authorization": f"OSS {ak}:{sig}", **extra}
    if ctype:
        hdrs["Content-Type"] = ctype
    conn = http.client.HTTPSConnection(f"{bucket}.{ep}", timeout=timeout)
    conn.request(method, f"/{key}{sub}", body=body if body else None, headers=hdrs)
    resp = conn.getresponse()
    data, rhdrs, st = resp.read(), dict(resp.getheaders()), resp.status
    conn.close()
    return st, rhdrs, data

def upload_file(fp, key, ctype, cc):
    sz = os.path.getsize(fp)
    if sz <= 4 * 1024 * 1024:
        raw = open(fp, "rb").read()
        for att in range(1, 4):
            st, _, data = oss_req("PUT", key, "", raw, ctype, {"Cache-Control": cc}, 90)
            if st == 200:
                print(f"  ↑ {key} ({sz/1024:.1f} KB)", flush=True)
                return
            if att == 3:
                raise RuntimeError(f"PUT {key} failed ({st}): {data[:200]}")
            time.sleep(2)
        return
    st, _, data = oss_req("POST", key, "uploads", b"", ctype, {"Cache-Control": cc})
    if st != 200:
        raise RuntimeError(f"InitMultipart {key} failed ({st})")
    uid = ET.fromstring(data).findtext(".//UploadId")
    parts, sent, pnum = [], 0, 1
    with open(fp, "rb") as f:
        while True:
            chunk = f.read(5 * 1024 * 1024)
            if not chunk:
                break
            etag = None
            for att in range(1, 4):
                pst, ph, _ = oss_req("PUT", key, f"partNumber={pnum}&uploadId={uid}", chunk, "", timeout=90)
                if pst == 200:
                    etag = ph.get("ETag") or ph.get("etag")
                    break
                if att == 3:
                    raise RuntimeError(f"Part {pnum} failed ({pst})")
                time.sleep(2)
            parts.append((pnum, etag))
            sent += len(chunk)
            print(f"  ↑ {key}: {sent/(1024*1024):.1f}/{sz/(1024*1024):.1f} MB ({sent*100//sz}%)", flush=True)
            pnum += 1
    xml_b = "<CompleteMultipartUpload>" + "".join(
        f"<Part><PartNumber>{n}</PartNumber><ETag>{et}</ETag></Part>" for n, et in parts
    ) + "</CompleteMultipartUpload>"
    cst, _, _ = oss_req("POST", key, f"uploadId={uid}", xml_b.encode(), "application/xml")
    if cst != 200:
        raise RuntimeError(f"CompleteMultipart {key} failed ({cst})")

def sha256_of(fp):
    h = hashlib.sha256()
    with open(fp, "rb") as f:
        for b in iter(lambda: f.read(65536), b""):
            h.update(b)
    return h.hexdigest()

items = [
    ("agent-pocket-macos-arm64.tar.gz", "application/gzip", "public, max-age=300"),
    ("agent-pocket-linux-x64.tar.gz", "application/gzip", "public, max-age=300"),
    ("agent-pocket-windows-x64.zip", "application/zip", "public, max-age=300"),
    ("SHA256SUMS.txt", "text/plain; charset=utf-8", "no-cache, max-age=0"),
    ("install.sh", "text/plain; charset=utf-8", "no-cache, max-age=0"),
    ("install.ps1", "text/plain; charset=utf-8", "no-cache, max-age=0"),
]
meta = {}
for fn, ct, cc in items:
    fp = os.path.join(work_dir, fn)
    upload_file(fp, f"{prefix}/{tag}/{fn}" if prefix else f"{tag}/{fn}", ct, "public, max-age=86400")
    upload_file(fp, f"{prefix}/{fn}" if prefix else fn, ct, cc)
    meta[fn] = {
        "oss_url": f"{public_base}/{fn}",
        "oss_versioned_url": f"{public_base}/{tag}/{fn}",
        "github_url": f"https://github.com/{repo}/releases/download/{tag}/{fn}",
        "size": os.path.getsize(fp),
        "sha256": sha256_of(fp),
    }

m_bytes = (json.dumps({
    "version": version, "tag": tag, "commit": commit, "published_at": published_at, "assets": meta
}, ensure_ascii=False, indent=2) + "\n").encode()
mst, _, _ = oss_req("PUT", f"{prefix}/connector-latest.json" if prefix else "connector-latest.json",
                    "", m_bytes, "application/json; charset=utf-8", {"Cache-Control": "no-cache, max-age=0"})
if mst != 200:
    raise RuntimeError(f"Upload connector-latest.json failed ({mst})")
print("  ✓ 阿里云 OSS 同步完成 (connector-latest.json 已更新)")
PY

if $PUBLISH_GITHUB; then
  echo "▶ [2/2] 正在同步发布到 GitHub Release (${REPO} @ ${TAG})..."
  FILES=(
    "$TMP_WORK/agent-pocket-windows-x64.zip"
    "$TMP_WORK/agent-pocket-macos-arm64.tar.gz"
    "$TMP_WORK/agent-pocket-linux-x64.tar.gz"
    "$TMP_WORK/SHA256SUMS.txt"
    "$TMP_WORK/install.sh"
    "$TMP_WORK/install.ps1"
  )
  if gh release view "$TAG" --repo "$REPO" >/dev/null 2>&1; then
    gh release upload "$TAG" "${FILES[@]}" --repo "$REPO" --clobber
  else
    gh release create "$TAG" "${FILES[@]}" --repo "$REPO" --title "Agent-Pocket ${TAG}" --generate-notes
  fi
  echo "  ✓ GitHub Release 同步完成: https://github.com/${REPO}/releases/tag/${TAG}"
fi
