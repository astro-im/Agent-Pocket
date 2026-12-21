#!/usr/bin/env bash
# 从项目根目录 .env（或 ~/.agent-pocket/.env）读取 IM 环境配置并打 Android arm64 Release APK
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ENV_FILE="${AGENT_POCKET_ENV_FILE:-$ROOT_DIR/.env}"
if [[ ! -f "$ENV_FILE" && -f "$HOME/.agent-pocket/.env" ]]; then
  ENV_FILE="$HOME/.agent-pocket/.env"
fi

if [[ ! -f "$ENV_FILE" ]]; then
  echo "缺少环境配置文件：$ROOT_DIR/.env（可从 .env.example 复制后填入 IM_APP_ID / IM_CLIENT_SECRET / IM_NAV_URL）" >&2
  exit 1
fi

set -a
# shellcheck disable=SC1090
source "$ENV_FILE"
set +a

: "${AGENT_POCKET_APP_ID:?请在 $ENV_FILE 中设置 AGENT_POCKET_APP_ID}"
: "${AGENT_POCKET_CLIENT_SECRET:?请在 $ENV_FILE 中设置 AGENT_POCKET_CLIENT_SECRET}"
AGENT_POCKET_NAV_URL="${AGENT_POCKET_NAV_URL:-https://nav.astro-talk.org}"

# 同步生成 gitignored 的 app/env.json，方便直接 flutter run --dart-define-from-file=env.json
cat > "$ROOT_DIR/app/env.json" <<EOF
{
  "IM_APP_ID": "${AGENT_POCKET_APP_ID}",
  "IM_CLIENT_SECRET": "${AGENT_POCKET_CLIENT_SECRET}",
  "IM_NAV_URL": "${AGENT_POCKET_NAV_URL}"
}
EOF
chmod 600 "$ROOT_DIR/app/env.json"

cd "$ROOT_DIR/app"
flutter build apk --release --target-platform android-arm64 --dart-define-from-file=env.json
