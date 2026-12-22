#!/usr/bin/env bash
# Agent-Pocket 一键双端发版总控脚本
#   1) App (Android OTA)       -> 阿里云 OSS (yudou-android-arm64.bin + yudou-android-latest.json)
#   2) Connector (三端代理)    -> 阿里云 OSS + GitHub Releases 双边同步分发
#
# 用法:
#   bash scripts/release.sh <version|tag> [选项]
#
# 示例:
#   bash scripts/release.sh v0.3.1 --notes "修复若干问题并优化体验"
#   bash scripts/release.sh v0.3.1 --app-only --notes "仅发布移动端热更新"
#   bash scripts/release.sh v0.3.1 --connector-only
#   bash scripts/release.sh --verify-only
#
# 选项:
#   --notes <text>      本次版本更新说明（写入 App OTA 清单与 Git 提交）
#   --app-only          仅构建并发布 Android App 到阿里云 OSS
#   --connector-only    仅构建并双边发布 Connector 到阿里云 OSS + GitHub Releases
#   --skip-tests        跳过发版前单测与 selftest（默认必跑）
#   --verify-only       不构建不发版，仅对线上 OSS 与 GitHub Release 当前公网链接做健康校验
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"

if ! command -v flutter >/dev/null 2>&1; then
  for cand in "/Users/dylan/DevTools/flutter-recovery-build/bin" "/Users/dylan/DevTools/flutter/bin"; do
    if [[ -x "${cand}/flutter" ]]; then
      export PATH="${cand}:$PATH"
      break
    fi
  done
fi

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

OSS_BUCKET="${AGENT_POCKET_OSS_BUCKET:-agent-pocket-9h6wm4-public-bj}"
OSS_ENDPOINT="${AGENT_POCKET_OSS_ENDPOINT:-oss-cn-beijing.aliyuncs.com}"
OSS_PREFIX="${AGENT_POCKET_OSS_PREFIX:-releases}"
PUBLIC_BASE_URL="${AGENT_POCKET_OSS_PUBLIC_BASE_URL:-https://${OSS_BUCKET}.${OSS_ENDPOINT}/${OSS_PREFIX}}"
REPO="${AGENT_POCKET_REPO:-astro-im/Agent-Pocket}"

RAW_VER=""
NOTES=""
DO_APP=true
DO_CONNECTOR=true
SKIP_TESTS=false
VERIFY_ONLY=false

while [[ $# -gt 0 ]]; do
  case "$1" in
    --notes)
      NOTES="${2:-}"
      shift 2
      ;;
    --app-only)
      DO_APP=true
      DO_CONNECTOR=false
      shift
      ;;
    --connector-only)
      DO_APP=false
      DO_CONNECTOR=true
      shift
      ;;
    --skip-tests)
      SKIP_TESTS=true
      shift
      ;;
    --verify-only)
      VERIFY_ONLY=true
      shift
      ;;
    -h|--help)
      sed -n '2,21p' "${BASH_SOURCE[0]}"
      exit 0
      ;;
    -*)
      echo "未知选项: $1" >&2
      exit 1
      ;;
    *)
      if [[ -z "$RAW_VER" ]]; then
        RAW_VER="$1"
      else
        echo "多余参数: $1" >&2
        exit 1
      fi
      shift
      ;;
  esac
done

verify_public_endpoints() {
  local check_tag="${1:-}"
  echo "▶ 正在校验线上公网分发端点（阿里云 OSS + GitHub Releases）..."
  local urls=(
    "${PUBLIC_BASE_URL}/yudou-android-latest.json"
    "${PUBLIC_BASE_URL}/yudou-android-arm64.bin"
    "${PUBLIC_BASE_URL}/connector-latest.json"
    "${PUBLIC_BASE_URL}/install.sh"
    "${PUBLIC_BASE_URL}/install.ps1"
    "${PUBLIC_BASE_URL}/agent-pocket-macos-arm64.tar.gz"
    "${PUBLIC_BASE_URL}/agent-pocket-linux-x64.tar.gz"
    "${PUBLIC_BASE_URL}/agent-pocket-windows-x64.zip"
  )
  local failed=0
  for u in "${urls[@]}"; do
    local code
    code="$(curl -s -o /dev/null -w "%{http_code}" -I "$u")"
    if [[ "$code" == "200" ]]; then
      echo "  ✓ HTTP 200  $u"
    else
      echo "  ✗ HTTP $code $u" >&2
      failed=1
    fi
  done
  local app_ver conn_ver
  app_ver="$(curl -fsSL "${PUBLIC_BASE_URL}/yudou-android-latest.json" | python3 -c 'import json,sys; d=json.load(sys.stdin); print(f"v{d[\"version\"]}+{d[\"build\"]}")')"
  conn_ver="$(curl -fsSL "${PUBLIC_BASE_URL}/connector-latest.json" | python3 -c 'import json,sys; d=json.load(sys.stdin); print(f"{d[\"tag\"]} ({d[\"commit\"]})")')"
  if [[ -z "$check_tag" ]]; then
    check_tag="${conn_ver%% *}"
  fi
  local gh_assets
  gh_assets="$(gh release view "$check_tag" --repo "$REPO" --json assets -q '[.assets[].name] | join(", ")' 2>/dev/null || echo "NOT_FOUND")"
  echo "  • OSS App 当前线上版本       : ${app_ver}"
  echo "  • OSS Connector 当前线上版本 : ${conn_ver}"
  echo "  • GitHub Release (${check_tag}) : ${gh_assets}"
  if [[ "$failed" -ne 0 || "$gh_assets" == "NOT_FOUND" ]]; then
    exit 1
  fi
}

if $VERIFY_ONLY; then
  verify_public_endpoints "${RAW_VER}"
  exit 0
fi

if [[ -z "$RAW_VER" ]]; then
  echo "用法: bash scripts/release.sh <vX.Y.Z> [--notes \"更新说明\"] [--app-only|--connector-only]" >&2
  exit 1
fi

VERSION="${RAW_VER#v}"
TAG="v${VERSION}"
if [[ ! "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
  echo "版本号格式须为 X.Y.Z 或 vX.Y.Z（收到: $RAW_VER）" >&2
  exit 1
fi

: "${AGENT_POCKET_OSS_ACCESS_KEY_ID:?请在 .env 中配置 AGENT_POCKET_OSS_ACCESS_KEY_ID}"
: "${AGENT_POCKET_OSS_ACCESS_KEY_SECRET:?请在 .env 中配置 AGENT_POCKET_OSS_ACCESS_KEY_SECRET}"
: "${AGENT_POCKET_APP_ID:?请在 .env 中配置 AGENT_POCKET_APP_ID}"
: "${AGENT_POCKET_CLIENT_SECRET:?请在 .env 中配置 AGENT_POCKET_CLIENT_SECRET}"

# 1. 自动对齐双端版本号（app/pubspec.yaml 构建号递增 + connector C++ 版本宏对齐）
echo "▶ [Step 1/5] 对齐双端版本号 -> ${TAG}..."
python3 - "$ROOT_DIR" "$VERSION" "$DO_APP" "$DO_CONNECTOR" <<'PY'
import os, re, sys
root, ver, do_app, do_conn = sys.argv[1], sys.argv[2], sys.argv[3] == "true", sys.argv[4] == "true"

if do_app:
    pub = os.path.join(root, "app/pubspec.yaml")
    txt = open(pub, encoding="utf-8").read()
    m = re.search(r"^version:\s*(\d+\.\d+\.\d+)\+(\d+)\s*$", txt, re.M)
    if not m:
        raise SystemExit("无法解析 app/pubspec.yaml 中的 version: X.Y.Z+N")
    cur_ver, cur_build = m.group(1), int(m.group(2))
    new_build = cur_build + 1 if cur_ver != ver or True else cur_build
    # 若已经是目标版本且本次仅重试未改构建号，仍安全递增或保持最新
    if cur_ver == ver:
        new_build = cur_build
    else:
        new_build = cur_build + 1
    txt = txt[:m.start()] + f"version: {ver}+{new_build}" + txt[m.end():]
    open(pub, "w", encoding="utf-8").write(txt)
    print(f"  ✓ App pubspec.yaml -> {ver}+{new_build}")

if do_conn:
    targets = [
        ("connector/CMakeLists.txt", r'(set\(AGENT_POCKET_VERSION\s+")[^"]+("\))'),
        ("connector/src/main.cpp", r'(#define\s+AGENT_POCKET_VERSION\s+")[^"]+(")'),
        ("connector/src/application/dispatcher_payloads.cpp", r'(#define\s+AGENT_POCKET_VERSION\s+")[^"]+(")'),
    ]
    for rel, pat in targets:
        p = os.path.join(root, rel)
        t = open(p, encoding="utf-8").read()
        t2 = re.sub(pat, rf"\g<1>{ver}\2", t)
        open(p, "w", encoding="utf-8").write(t2)
    print(f"  ✓ Connector 版本宏 -> {ver}")
PY

# 2. 双端构建与测试门禁
echo "▶ [Step 2/5] 执行发版前质量门禁..."
if $DO_CONNECTOR; then
  cmake -S connector -B connector/build -DCMAKE_BUILD_TYPE=Release
  cmake --build connector/build --target agent-pocket -j
  if ! $SKIP_TESTS; then
    ./connector/build/agent-pocket selftest
  fi
fi
if $DO_APP && ! $SKIP_TESTS; then
  (
    cd "$ROOT_DIR/app"
    flutter analyze lib
    flutter test \
      test/approval_and_question_test.dart \
      test/completion_feedback_test.dart \
      test/im_connection_and_messages_test.dart \
      test/message_renderer_registry_test.dart \
      test/workspace_cache_test.dart
  )
fi

# 3. 提交代码与推送 Git Tag（触发 GitHub Actions Windows/Linux 构建）
RUN_ID=""
if $DO_CONNECTOR; then
  echo "▶ [Step 3/5] 推送 Git 提交与标签 ${TAG}（触发跨平台 CI 构建）..."
  if git diff --cached --name-only | grep -E '(^|/)\.env$|env\.json$'; then
    echo "检测到敏感配置文件被暂存，已中止！" >&2
    exit 1
  fi
  if [[ -n "$(git status --porcelain)" ]]; then
    git add -A
    if git diff --cached --name-only | grep -E '(^|/)\.env$|env\.json$'; then
      git reset
      echo "检测到敏感配置文件，已中止！" >&2
      exit 1
    fi
    git commit -m "release: ${TAG}${NOTES:+ - ${NOTES}}"
  fi
  git tag -f "$TAG"
  git push origin main
  git push -f origin "$TAG"
  sleep 5
  RUN_ID="$(gh run list --workflow=release-connector.yml --repo "$REPO" --limit 1 --json databaseId -q '.[0].databaseId')"
  echo "  ✓ 已触发 GitHub Actions Run ID: ${RUN_ID}"
else
  echo "▶ [Step 3/5] --app-only 模式，跳过 Connector CI 触发"
fi

# 4. 发布 Android App OTA 到阿里云 OSS（与 GitHub Actions 跨平台编译并行执行！）
if $DO_APP; then
  echo "▶ [Step 4/5] 构建并发布 Android App OTA 到阿里云 OSS..."
  bash "$ROOT_DIR/scripts/publish_android_ota.sh" ${NOTES:+--notes "$NOTES"}
else
  echo "▶ [Step 4/5] --connector-only 模式，跳过 Android App 发布"
fi

# 5. 等待 Windows & Linux CI 产物就绪，合并本机 macOS arm64 并双边发布到 OSS + GitHub Releases
if $DO_CONNECTOR; then
  echo "▶ [Step 5/5] 等待 CI Windows x64 & Linux x64 构建完成并双边发布 Connector..."
  IS_MAC_ARM64=false
  if [[ "$(uname -s)-$(uname -m)" == "Darwin-arm64" ]]; then
    IS_MAC_ARM64=true
  fi

  while true; do
    JOBS_JSON="$(gh api "repos/${REPO}/actions/runs/${RUN_ID}/jobs")"
    STATE="$(JOBS_JSON="$JOBS_JSON" IS_MAC="$IS_MAC_ARM64" python3 - <<'PY'
import json, os
jobs = json.loads(os.environ["JOBS_JSON"]).get("jobs", [])
is_mac = os.environ["IS_MAC"] == "true"
by_name = {j["name"]: (j["status"], j["conclusion"]) for j in jobs}

needed = [k for k in by_name if "Windows" in k or "Linux" in k or (not is_mac and "macOS" in k)]
if not needed:
    print("WAIT")
elif any(by_name[k][1] in ("failure", "cancelled", "timed_out") for k in needed):
    bad = [f"{k}:{by_name[k][1]}" for k in needed if by_name[k][1] not in (None, "success")]
    print("FAIL:" + ",".join(bad))
elif all(by_name[k] == ("completed", "success") for k in needed):
    print("READY")
else:
    prog = [f"{k.split('(')[0].strip()}={by_name[k][0]}" for k in needed]
    print("WAIT:" + ", ".join(prog))
PY
)"
    if [[ "$STATE" == "READY" ]]; then
      echo "  ✓ CI 跨平台构建产物已就绪！"
      break
    elif [[ "$STATE" == FAIL:* ]]; then
      echo "✗ CI 构建失败 (${STATE#FAIL:})，请执行 gh run view ${RUN_ID} --log-failed 查看详情" >&2
      exit 1
    else
      echo "  … 等待 CI (${STATE#WAIT:})"
      sleep 10
    fi
  done

  # 若本机已编好 macOS arm64，而 CI 的 macOS 队列仍在排队，主动取消剩余排队 job 节省配额
  if $IS_MAC_ARM64; then
    gh run cancel "$RUN_ID" --repo "$REPO" >/dev/null 2>&1 || true
  fi

  bash "$ROOT_DIR/scripts/publish_connector_oss.sh" "$TAG" \
    --from-run "$RUN_ID" \
    $($IS_MAC_ARM64 && echo "--local-macos" || true) \
    --publish-github \
    --commit "$(git rev-parse --short HEAD)"

  # 同步刷新本机守护进程
  if [[ -x "$HOME/.local/bin/agent-pocket" ]]; then
    bash "$ROOT_DIR/connector/scripts/install.sh" --no-run
    launchctl kickstart -k "gui/$(id -u)/com.agentpocket.connector" 2>/dev/null || true
  fi
fi

echo ""
verify_public_endpoints "$TAG"
echo ""
echo "🎉 ${TAG} 双端全链路发版完成！"
