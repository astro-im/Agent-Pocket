#!/usr/bin/env bash
# 将指定版本（GitHub Release 或本地目录）的 Connector 三端预编译包与安装脚本同步发布到阿里云 OSS，
# 实现 GitHub Releases + 阿里云 OSS 双边分发（国内满速直连 + connector-latest.json 免 git 版本检测）。
#
# 用法:
#   bash scripts/publish_connector_oss.sh <tag> [--dir <local_assets_dir>] [--commit <short_sha>]
# 示例:
#   bash scripts/publish_connector_oss.sh v0.3.0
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
ASSETS_DIR=""
COMMIT_SHA=""

while [[ $# -gt 0 ]]; do
  case "$1" in
    --dir)
      ASSETS_DIR="${2:-}"
      shift 2
      ;;
    --commit)
      COMMIT_SHA="${2:-}"
      shift 2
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

if [[ -n "$ASSETS_DIR" ]]; then
  cp "$ASSETS_DIR"/* "$TMP_WORK/" 2>/dev/null || true
else
  echo "▶ 正在从 GitHub Release (${REPO} @ ${TAG}) 拉取三端构建产物..."
  gh release download "$TAG" --repo "$REPO" --dir "$TMP_WORK" --clobber
fi

# 始终确保包含最新的安装脚本
if [[ ! -f "$TMP_WORK/install.sh" && -f "$ROOT_DIR/connector/scripts/install.sh" ]]; then
  cp "$ROOT_DIR/connector/scripts/install.sh" "$TMP_WORK/install.sh"
fi
if [[ ! -f "$TMP_WORK/install.ps1" && -f "$ROOT_DIR/connector/scripts/install.ps1" ]]; then
  cp "$ROOT_DIR/connector/scripts/install.ps1" "$TMP_WORK/install.ps1"
fi

REQUIRED_FILES=(
  "agent-pocket-macos-arm64.tar.gz"
  "agent-pocket-linux-x64.tar.gz"
  "agent-pocket-windows-x64.zip"
  "install.sh"
  "install.ps1"
)
for rf in "${REQUIRED_FILES[@]}"; do
  if [[ ! -f "$TMP_WORK/$rf" ]]; then
    echo "缺少发布产物: $TMP_WORK/$rf" >&2
    exit 1
  fi
done

if [[ ! -f "$TMP_WORK/SHA256SUMS.txt" ]]; then
  (
    cd "$TMP_WORK"
    if command -v sha256sum >/dev/null 2>&1; then
      sha256sum agent-pocket-* > SHA256SUMS.txt
    else
      shasum -a 256 agent-pocket-* > SHA256SUMS.txt
    fi
  )
fi

PUBLISHED_AT="$(date -u +"%Y-%m-%dT%H:%M:%SZ")"

echo "▶ 正在同步 Connector ${TAG} (commit ${COMMIT_SHA}) 到阿里云 OSS（${OSS_BUCKET}.${OSS_ENDPOINT}/${OSS_PREFIX}）..."
OSS_BUCKET="$OSS_BUCKET" \
OSS_ENDPOINT="$OSS_ENDPOINT" \
OSS_PREFIX="$OSS_PREFIX" \
PUBLIC_BASE_URL="$PUBLIC_BASE_URL" \
WORK_DIR="$TMP_WORK" \
TAG="$TAG" \
VERSION_CLEAN="$VERSION_CLEAN" \
COMMIT_SHA="$COMMIT_SHA" \
PUBLISHED_AT="$PUBLISHED_AT" \
REPO="$REPO" \
python3 - <<'PY'
import base64, datetime, hashlib, hmac, http.client, json, os, time, xml.etree.ElementTree as ET

ak = os.environ["AGENT_POCKET_OSS_ACCESS_KEY_ID"]
sk = os.environ["AGENT_POCKET_OSS_ACCESS_KEY_SECRET"]
bucket = os.environ["OSS_BUCKET"]
ep = os.environ["OSS_ENDPOINT"]
prefix = os.environ["OSS_PREFIX"].strip("/")
public_base = os.environ["PUBLIC_BASE_URL"].rstrip("/")
work_dir = os.environ["WORK_DIR"]
tag = os.environ["TAG"]
version = os.environ["VERSION_CLEAN"]
commit = os.environ["COMMIT_SHA"]
published_at = os.environ["PUBLISHED_AT"]
repo = os.environ["REPO"]

def oss_request(method, key, query="", body=b"", content_type="", extra_headers=None, timeout=60):
    date = datetime.datetime.now(datetime.timezone.utc).strftime("%a, %d %b %Y %H:%M:%S GMT")
    extra_headers = extra_headers or {}
    oss_hdrs = sorted((k.lower(), v.strip()) for k, v in extra_headers.items() if k.lower().startswith("x-oss-"))
    canon_hdrs = "".join(f"{k}:{v}\n" for k, v in oss_hdrs)
    sub = f"?{query}" if query else ""
    canon_res = f"/{bucket}/{key}{sub}"
    s2s = f"{method}\n\n{content_type}\n{date}\n{canon_hdrs}{canon_res}"
    sig = base64.b64encode(hmac.new(sk.encode(), s2s.encode(), hashlib.sha1).digest()).decode()
    headers = {"Date": date, "Authorization": f"OSS {ak}:{sig}", **extra_headers}
    if content_type:
        headers["Content-Type"] = content_type
    conn = http.client.HTTPSConnection(f"{bucket}.{ep}", timeout=timeout)
    conn.request(method, f"/{key}{sub}", body=body if body else None, headers=headers)
    resp = conn.getresponse()
    data = resp.read()
    hdrs = dict(resp.getheaders())
    conn.close()
    return resp.status, hdrs, data

def upload_file(filepath, key, content_type, cache_control):
    size = os.path.getsize(filepath)
    if size <= 4 * 1024 * 1024:
        with open(filepath, "rb") as f:
            raw = f.read()
        for attempt in range(1, 4):
            st, _, data = oss_request("PUT", key, "", raw, content_type, {"Cache-Control": cache_control}, timeout=90)
            if st == 200:
                print(f"  ↑ {key} ({size / 1024:.1f} KB)", flush=True)
                return
            if attempt == 3:
                raise RuntimeError(f"PUT {key} failed ({st}): {data.decode('utf-8', 'replace')[:200]}")
            time.sleep(2)
        return

    st, _, data = oss_request("POST", key, "uploads", b"", content_type, {"Cache-Control": cache_control})
    if st != 200:
        raise RuntimeError(f"InitMultipart {key} failed ({st}): {data.decode('utf-8', 'replace')[:300]}")
    upload_id = ET.fromstring(data).findtext(".//UploadId")
    part_size = 5 * 1024 * 1024
    parts = []
    sent = 0
    with open(filepath, "rb") as f:
        part_num = 1
        while True:
            chunk = f.read(part_size)
            if not chunk:
                break
            etag = None
            for attempt in range(1, 4):
                try:
                    pst, phdrs, pdata = oss_request(
                        "PUT", key, f"partNumber={part_num}&uploadId={upload_id}", chunk, "", timeout=90
                    )
                    if pst == 200:
                        etag = phdrs.get("ETag") or phdrs.get("etag")
                        break
                    raise RuntimeError(f"HTTP {pst}: {pdata.decode('utf-8', 'replace')[:200]}")
                except Exception as e:
                    if attempt == 3:
                        raise
                    print(f"  ⚠️ {key} 分片 {part_num} 重试({e})...", flush=True)
                    time.sleep(2)
            parts.append((part_num, etag))
            sent += len(chunk)
            print(f"  ↑ {key}: {sent/(1024*1024):.1f}/{size/(1024*1024):.1f} MB ({sent*100.0/size:.0f}%)", flush=True)
            part_num += 1

    xml_body = "<CompleteMultipartUpload>" + "".join(
        f"<Part><PartNumber>{n}</PartNumber><ETag>{et}</ETag></Part>" for n, et in parts
    ) + "</CompleteMultipartUpload>"
    cst, _, cdata = oss_request("POST", key, f"uploadId={upload_id}", xml_body.encode("utf-8"), "application/xml")
    if cst != 200:
        raise RuntimeError(f"CompleteMultipart {key} failed ({cst}): {cdata.decode('utf-8', 'replace')[:300]}")

def sha256_of(filepath):
    h = hashlib.sha256()
    with open(filepath, "rb") as f:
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

assets_meta = {}
for fname, ctype, cc in items:
    fpath = os.path.join(work_dir, fname)
    # 1. Versioned archive key: releases/<tag>/<fname>
    ver_key = f"{prefix}/{tag}/{fname}" if prefix else f"{tag}/{fname}"
    upload_file(fpath, ver_key, ctype, "public, max-age=86400")
    # 2. Latest rolling key: releases/<fname>
    latest_key = f"{prefix}/{fname}" if prefix else fname
    upload_file(fpath, latest_key, ctype, cc)
    assets_meta[fname] = {
        "oss_url": f"{public_base}/{fname}",
        "oss_versioned_url": f"{public_base}/{tag}/{fname}",
        "github_url": f"https://github.com/{repo}/releases/download/{tag}/{fname}",
        "size": os.path.getsize(fpath),
        "sha256": sha256_of(fpath),
    }

manifest = {
    "version": version,
    "tag": tag,
    "commit": commit,
    "published_at": published_at,
    "assets": assets_meta,
}
manifest_bytes = (json.dumps(manifest, ensure_ascii=False, indent=2) + "\n").encode("utf-8")
manifest_key = f"{prefix}/connector-latest.json" if prefix else "connector-latest.json"
mst, _, mdata = oss_request(
    "PUT",
    manifest_key,
    "",
    manifest_bytes,
    "application/json; charset=utf-8",
    {"Cache-Control": "no-cache, max-age=0"},
)
if mst != 200:
    raise RuntimeError(f"Upload connector-latest.json failed ({mst}): {mdata.decode('utf-8', 'replace')[:300]}")
print("  ✓ connector-latest.json 已更新")
PY

echo "✓ Connector 双边 OSS 同步发布完成！"
echo "  清单        : ${PUBLIC_BASE_URL}/connector-latest.json"
echo "  macOS/Linux : curl -fsSL ${PUBLIC_BASE_URL}/install.sh | bash -s -- --up"
echo "  Windows     : irm ${PUBLIC_BASE_URL}/install.ps1 | iex"
