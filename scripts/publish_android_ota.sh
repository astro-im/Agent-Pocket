#!/usr/bin/env bash
# 编译 Android arm64 Release APK 并发布到阿里云 OSS（agent-pocket-9h6wm4-public-bj）供 APP 内 OTA 更新
#
# 用法:
#   bash scripts/publish_android_ota.sh [--bump] [--skip-build] [--notes "本次更新说明"]
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PUBSPEC="$ROOT_DIR/app/pubspec.yaml"
APK_PATH="$ROOT_DIR/app/build/app/outputs/flutter-apk/app-release.apk"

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

: "${AGENT_POCKET_OSS_ACCESS_KEY_ID:?请在 .env 中设置 AGENT_POCKET_OSS_ACCESS_KEY_ID}"
: "${AGENT_POCKET_OSS_ACCESS_KEY_SECRET:?请在 .env 中设置 AGENT_POCKET_OSS_ACCESS_KEY_SECRET}"
OSS_BUCKET="${AGENT_POCKET_OSS_BUCKET:-agent-pocket-9h6wm4-public-bj}"
OSS_ENDPOINT="${AGENT_POCKET_OSS_ENDPOINT:-oss-cn-beijing.aliyuncs.com}"
OSS_PREFIX="${AGENT_POCKET_OSS_PREFIX:-releases}"
PUBLIC_BASE_URL="${AGENT_POCKET_OSS_PUBLIC_BASE_URL:-https://${OSS_BUCKET}.${OSS_ENDPOINT}/${OSS_PREFIX}}"

# 阿里云默认 *.aliyuncs.com 域名禁止公网直下 .apk 后缀（ApkDownloadForbidden），
# APP 内 OTA 下载后本地会保存为 yudou-update.apk 并做 SHA-256 校验，因此远端对象使用 .bin（若后续绑定自定义 CNAME 可切回 .apk）。
APK_FILENAME="${AGENT_POCKET_OSS_APK_FILENAME:-yudou-android-arm64.bin}"
MANIFEST_FILENAME="yudou-android-latest.json"

BUMP=false
SKIP_BUILD=false
NOTES=""

while [[ $# -gt 0 ]]; do
  case "$1" in
    --bump)
      BUMP=true
      shift
      ;;
    --skip-build)
      SKIP_BUILD=true
      shift
      ;;
    --notes)
      NOTES="${2:-}"
      shift 2
      ;;
    *)
      echo "未知参数: $1" >&2
      exit 1
      ;;
  esac
done

if $BUMP; then
  python3 - "$PUBSPEC" <<'PY'
import re, sys
path = sys.argv[1]
text = open(path, 'r', encoding='utf-8').read()
m = re.search(r'^(version:\s*\d+\.\d+\.\d+\+)(\d+)\s*$', text, re.M)
if not m:
    raise SystemExit("pubspec.yaml 中未找到标准 version: X.Y.Z+N")
new_build = int(m.group(2)) + 1
updated = text[:m.start()] + f"{m.group(1)}{new_build}" + text[m.end():]
open(path, 'w', encoding='utf-8').write(updated)
print(f"✓ 已自动递增构建号 -> {m.group(1).split()[-1]}{new_build}")
PY
fi

VERSION_LINE="$(grep -E '^version:' "$PUBSPEC" | head -n 1 | awk '{print $2}' | tr -d '\r')"
VERSION_NAME="${VERSION_LINE%%+*}"
BUILD_NUMBER="${VERSION_LINE##*+}"
if [[ -z "$VERSION_NAME" || -z "$BUILD_NUMBER" || "$VERSION_NAME" == "$BUILD_NUMBER" ]]; then
  echo "无法从 $PUBSPEC 解析 version: X.Y.Z+N（当前值: $VERSION_LINE）" >&2
  exit 1
fi

if ! $SKIP_BUILD; then
  echo "▶ 正在构建 Android Release APK（v${VERSION_NAME}+${BUILD_NUMBER}）..."
  if ! command -v flutter >/dev/null 2>&1; then
    for cand in "/Users/dylan/DevTools/flutter-recovery-build/bin" "/Users/dylan/DevTools/flutter/bin"; do
      if [[ -x "${cand}/flutter" ]]; then
        export PATH="${cand}:$PATH"
        break
      fi
    done
  fi
  bash "$ROOT_DIR/scripts/build_android.sh"
fi

if [[ ! -f "$APK_PATH" ]]; then
  echo "未找到 APK：$APK_PATH" >&2
  exit 1
fi

SHA256="$(shasum -a 256 "$APK_PATH" | awk '{print $1}')"
SIZE_BYTES="$(stat -f%z "$APK_PATH" 2>/dev/null || stat -c%s "$APK_PATH")"
PUBLISHED_AT="$(date -u +"%Y-%m-%dT%H:%M:%SZ")"

TMP_MANIFEST="$(mktemp)"
trap 'rm -f "$TMP_MANIFEST"' EXIT

python3 - "$TMP_MANIFEST" "$VERSION_NAME" "$BUILD_NUMBER" "${PUBLIC_BASE_URL}/${APK_FILENAME}" "$SHA256" "$SIZE_BYTES" "$NOTES" "$PUBLISHED_AT" <<'PY'
import json, sys
out, ver, build, url, sha, size, notes, pub = sys.argv[1:9]
data = {
    "version": ver,
    "build": int(build),
    "url": url,
    "sha256": sha,
    "size": int(size),
    "notes": notes or f"语兜 v{ver} (build {build}) 常规体验优化与问题修复",
    "published_at": pub,
}
with open(out, "w", encoding="utf-8") as f:
    json.dump(data, f, ensure_ascii=False, indent=2)
    f.write("\n")
PY

echo "▶ 正在分片上传 APK 与更新清单到阿里云 OSS（${OSS_BUCKET}.${OSS_ENDPOINT}/${OSS_PREFIX}）..."
OSS_BUCKET="$OSS_BUCKET" \
OSS_ENDPOINT="$OSS_ENDPOINT" \
OSS_PREFIX="$OSS_PREFIX" \
APK_PATH="$APK_PATH" \
MANIFEST_PATH="$TMP_MANIFEST" \
APK_FILENAME="$APK_FILENAME" \
MANIFEST_FILENAME="$MANIFEST_FILENAME" \
python3 - <<'PY'
import base64, datetime, hashlib, hmac, http.client, os, sys, time, xml.etree.ElementTree as ET

ak = os.environ["AGENT_POCKET_OSS_ACCESS_KEY_ID"]
sk = os.environ["AGENT_POCKET_OSS_ACCESS_KEY_SECRET"]
bucket = os.environ["OSS_BUCKET"]
ep = os.environ["OSS_ENDPOINT"]
prefix = os.environ["OSS_PREFIX"].strip("/")
apk_path = os.environ["APK_PATH"]
manifest_path = os.environ["MANIFEST_PATH"]
apk_key = f"{prefix}/{os.environ['APK_FILENAME']}" if prefix else os.environ["APK_FILENAME"]
manifest_key = f"{prefix}/{os.environ['MANIFEST_FILENAME']}" if prefix else os.environ["MANIFEST_FILENAME"]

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

def multipart_upload(filepath, key, content_type):
    st, _, data = oss_request("POST", key, "uploads", b"", content_type, {
        "Cache-Control": "public, max-age=300",
    })
    if st != 200:
        raise RuntimeError(f"InitMultipart failed ({st}): {data.decode('utf-8', 'replace')[:300]}")
    upload_id = ET.fromstring(data).findtext(".//UploadId")
    if not upload_id:
        raise RuntimeError("Missing UploadId")

    part_size = 5 * 1024 * 1024
    total = os.path.getsize(filepath)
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
                    print(f"  ⚠️ 分片 {part_num} 第 {attempt} 次失败({e})，2 秒后重试...", flush=True)
                    time.sleep(2)
            parts.append((part_num, etag))
            sent += len(chunk)
            pct = sent * 100.0 / total
            print(f"  ↑ {os.path.basename(filepath)}: {sent/(1024*1024):.1f} / {total/(1024*1024):.1f} MB ({pct:.0f}%)", flush=True)
            part_num += 1

    xml_parts = ["<CompleteMultipartUpload>"]
    for num, etag in parts:
        xml_parts.append(f"<Part><PartNumber>{num}</PartNumber><ETag>{etag}</ETag></Part>")
    xml_parts.append("</CompleteMultipartUpload>")
    body = "".join(xml_parts).encode("utf-8")
    cst, _, cdata = oss_request("POST", key, f"uploadId={upload_id}", body, "application/xml", timeout=60)
    if cst != 200:
        raise RuntimeError(f"CompleteMultipart failed ({cst}): {cdata.decode('utf-8', 'replace')[:300]}")

multipart_upload(apk_path, apk_key, "application/octet-stream")

with open(manifest_path, "rb") as f:
    manifest_bytes = f.read()
mst, _, mdata = oss_request(
    "PUT",
    manifest_key,
    "",
    manifest_bytes,
    "application/json; charset=utf-8",
    {"Cache-Control": "no-cache, max-age=0"},
)
if mst != 200:
    raise RuntimeError(f"Upload manifest failed ({mst}): {mdata.decode('utf-8', 'replace')[:300]}")
print("  ✓ OSS 上传完成")
PY

echo "✓ 发布完成！"
echo "  清单: ${PUBLIC_BASE_URL}/${MANIFEST_FILENAME}"
echo "  APK : ${PUBLIC_BASE_URL}/${APK_FILENAME}"
echo "  版本: v${VERSION_NAME} (build ${BUILD_NUMBER}) · SHA256=${SHA256:0:16}..."
