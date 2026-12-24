#!/usr/bin/env bash
# Agent-Pocket Connector · macOS / Linux 一键安装脚本（国内 OSS 极速源优先 + GitHub 双源容灾）
# 国内推荐: curl -fsSL --retry 3 https://agent-pocket-9h6wm4-public-bj.oss-cn-beijing.aliyuncs.com/releases/install.sh | bash -s -- --up
# 海外备用: curl -fsSL --retry 3 https://github.com/astro-im/Agent-Pocket/releases/latest/download/install.sh | bash -s -- --up
set -euo pipefail

REPO="${AGENT_POCKET_REPO:-astro-im/Agent-Pocket}"
OSS_BASE_URL="${AGENT_POCKET_OSS_BASE_URL:-https://agent-pocket-9h6wm4-public-bj.oss-cn-beijing.aliyuncs.com/releases}"
INSTALL_DIR="${HOME}/.local/bin"
STATE_DIR="${HOME}/.agent-pocket"
BIN_DST="${INSTALL_DIR}/agent-pocket"
DSH_BIN="/Applications/DeepSeek Harness.app/Contents/Resources/runtime/cli/bin/dsh"

MODE="up"
FOREGROUND=0
FROM_SOURCE=0
for arg in "$@"; do
  case "${arg}" in
    --up) MODE="up" ;;
    --setup) MODE="setup" ;;
    --no-run) MODE="none" ;;
    --foreground) FOREGROUND=1 ;;
    --from-source) FROM_SOURCE=1 ;;
  esac
done

# 兼容 curl | bash（BASH_SOURCE 可能为空）与本地脚本两种执行方式
SCRIPT_PATH="${BASH_SOURCE[0]:-}"
CONNECTOR_DIR=""
if [[ -n "${SCRIPT_PATH}" && -f "${SCRIPT_PATH}" ]]; then
  SCRIPT_DIR="$(cd "$(dirname "${SCRIPT_PATH}")" && pwd)"
  if [[ -f "${SCRIPT_DIR}/../CMakeLists.txt" ]]; then
    CONNECTOR_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"
  fi
fi

UNAME_S="$(uname -s)"
UNAME_M="$(uname -m)"
case "${UNAME_S}" in
  Darwin) OS_NAME="macos" ;;
  Linux)  OS_NAME="linux" ;;
  *)      OS_NAME="$(echo "${UNAME_S}" | tr '[:upper:]' '[:lower:]')" ;;
esac
case "${UNAME_M}" in
  arm64|aarch64) ARCH_NAME="arm64" ;;
  x86_64|amd64)  ARCH_NAME="x64" ;;
  *)             ARCH_NAME="${UNAME_M}" ;;
esac

ASSET_NAME="agent-pocket-${OS_NAME}-${ARCH_NAME}.tar.gz"
DOWNLOAD_URLS=()
if [[ -n "${AGENT_POCKET_DOWNLOAD_URL:-}" ]]; then
  DOWNLOAD_URLS+=("${AGENT_POCKET_DOWNLOAD_URL}")
elif [[ -n "${AGENT_POCKET_RELEASE_TAG:-}" ]]; then
  DOWNLOAD_URLS+=(
    "${OSS_BASE_URL}/${AGENT_POCKET_RELEASE_TAG}/${ASSET_NAME}"
    "https://github.com/${REPO}/releases/download/${AGENT_POCKET_RELEASE_TAG}/${ASSET_NAME}"
  )
else
  DOWNLOAD_URLS+=(
    "${OSS_BASE_URL}/${ASSET_NAME}"
    "https://github.com/${REPO}/releases/latest/download/${ASSET_NAME}"
  )
fi

mkdir -p "${INSTALL_DIR}" "${STATE_DIR}"

persist_antigravity_endpoint() {
  if [[ -n "${ANTIGRAVITY_LS_ADDRESS:-}" && -n "${ANTIGRAVITY_CSRF_TOKEN:-}" ]]; then
    local ep_dir="${STATE_DIR}/agy-bridge"
    local ep_file="${ep_dir}/endpoint.json"
    mkdir -p "${ep_dir}"
    if command -v python3 >/dev/null 2>&1; then
      python3 - "${ep_file}" <<'PY'
import json, os, sys, time
ep_file = sys.argv[1]
payload = {
    "ls_address": os.environ.get("ANTIGRAVITY_LS_ADDRESS", "").strip(),
    "csrf_token": os.environ.get("ANTIGRAVITY_CSRF_TOKEN", "").strip(),
    "updated_at": int(time.time() * 1000),
}
tmp = ep_file + ".tmp"
with open(tmp, "w", encoding="utf-8") as f:
    json.dump(payload, f, ensure_ascii=False)
try:
    os.chmod(tmp, 0o600)
except Exception:
    pass
os.replace(tmp, ep_file)
PY
    else
      printf '{"ls_address":"%s","csrf_token":"%s"}\n' \
        "${ANTIGRAVITY_LS_ADDRESS}" "${ANTIGRAVITY_CSRF_TOKEN}" > "${ep_file}"
      chmod 600 "${ep_file}" 2>/dev/null || true
    fi
    echo "✓ 已同步 Antigravity 本地服务端点到 ${ep_file}"
  fi
}

install_plugins() {
  local plugins_root="$1"
  local agy_src="${plugins_root}/antigravity-bridge"
  local dsh_src="${plugins_root}/dsh-bridge"

  if [[ -d "${agy_src}" ]] && {
      [[ -d "/Applications/Antigravity.app" ]] ||
      [[ -d "${HOME}/.gemini/antigravity" ]] ||
      [[ -d "${HOME}/.gemini/config" ]] ||
      [[ -n "${ANTIGRAVITY_LS_ADDRESS:-}" ]];
    }; then
    local agy_dst="${HOME}/.gemini/config/plugins/agent-pocket-bridge"
    mkdir -p "${HOME}/.gemini/config/plugins"
    rm -rf "${agy_dst}"
    cp -R "${agy_src}" "${agy_dst}"
    chmod +x "${agy_dst}/hooks/"*.py 2>/dev/null || true
    chmod +x "${agy_dst}/sidecars/relay/"*.py 2>/dev/null || true
    echo "✓ 已安装 Antigravity Bridge 插件到 ${agy_dst}"
  fi
  persist_antigravity_endpoint

  if [[ -x "${DSH_BIN}" && -d "${dsh_src}" ]]; then
    local dsh_dst="${STATE_DIR}/plugins/dsh-bridge"
    mkdir -p "${STATE_DIR}/plugins"
    rm -rf "${dsh_dst}"
    cp -R "${dsh_src}" "${dsh_dst}"
    local desktop_pkg="${HOME}/.dsh/profiles/desktop/package.json"
    if [[ ! -f "${desktop_pkg}" ]] || ! grep -q "@agent-pocket/dsh-bridge" "${desktop_pkg}"; then
      if "${DSH_BIN}" plugin --profile desktop add "${dsh_dst}" >/dev/null 2>&1; then
        echo "✓ 已注册 @agent-pocket/dsh-bridge 到 DSH desktop profile（重启 DeepSeek Harness.app 后生效）"
      else
        echo "⚠ DSH 插件自动注册跳过，可稍后手动执行: \"${DSH_BIN}\" plugin --profile desktop add \"${dsh_dst}\""
      fi
    else
      echo "✓ DSH 桌面桥接插件已注册"
    fi
  fi
}

find_cursor_bin() {
  for cand in "${HOME}/.local/bin/agent" "${HOME}/.local/bin/cursor-agent"; do
    if [[ -x "${cand}" ]]; then
      echo "${cand}"
      return 0
    fi
  done
  command -v agent 2>/dev/null || command -v cursor-agent 2>/dev/null || true
}

setup_cursor_cli() {
  if [[ "${AGENT_POCKET_SKIP_CURSOR_AUTH:-0}" == "1" ]]; then
    return 0
  fi
  local has_cursor=0
  if [[ -d "/Applications/Cursor.app" || -d "${HOME}/.cursor" ]] || command -v cursor >/dev/null 2>&1; then
    has_cursor=1
  fi
  local cursor_bin
  cursor_bin="$(find_cursor_bin)"
  if [[ "${has_cursor}" -eq 0 && -z "${cursor_bin}" ]]; then
    return 0
  fi

  if [[ -z "${cursor_bin}" ]]; then
    echo "检测到本机已安装 Cursor，正在一并安装 Cursor CLI..."
    if curl -fsS https://cursor.com/install | bash >/dev/null 2>&1; then
      cursor_bin="$(find_cursor_bin)"
      if [[ -n "${cursor_bin}" ]]; then
        echo "✓ 已安装 Cursor CLI (${cursor_bin})"
      fi
    else
      echo "⚠ Cursor CLI 自动安装跳过，可稍后手动执行: curl -fsS https://cursor.com/install | bash && agent login"
      return 0
    fi
  fi

  if [[ -z "${cursor_bin}" ]]; then
    return 0
  fi

  local st_out=""
  st_out="$("${cursor_bin}" status 2>&1 || true)"
  if echo "${st_out}" | grep -qiE "logged in as|authenticated as" && \
     ! echo "${st_out}" | grep -qiE "not logged in|authentication required|unauthorized"; then
    echo "✓ Cursor CLI 已完成授权登录"
    return 0
  fi

  local login_log="${STATE_DIR}/cursor-login.log"
  rm -f "${login_log}"
  nohup "${cursor_bin}" login > "${login_log}" 2>&1 < /dev/null &
  local login_pid=$!
  for _ in $(seq 1 8); do
    if [[ -f "${login_log}" ]] && grep -qE "https?://" "${login_log}" 2>/dev/null; then
      break
    fi
    if ! kill -0 "${login_pid}" 2>/dev/null; then
      break
    fi
    sleep 0.3
  done
  local auth_url=""
  if [[ -f "${login_log}" ]]; then
    auth_url="$(grep -Eo 'https?://[^[:space:]]+' "${login_log}" | head -n 1 || true)"
  fi
  echo "⚠ 已自动拉起 Cursor 浏览器授权（在弹出的页面点一下确认即可热生效，无需重启连接器）"
  if [[ -n "${auth_url}" ]]; then
    echo "  若浏览器未自动弹出，请打开: ${auth_url}"
  fi
}

INSTALLED=0
TMP_DIR="$(mktemp -d "${TMPDIR:-/tmp}/agent-pocket-install.XXXXXX")"
trap 'rm -rf "${TMP_DIR}"' EXIT

# 1. 若在本地源码仓库且已有编译产物（或指定 --from-source），优先使用本地构建
if [[ -n "${CONNECTOR_DIR}" && ( "${FROM_SOURCE}" -eq 1 || -x "${CONNECTOR_DIR}/build/agent-pocket" ) ]]; then
  BIN_SRC="${CONNECTOR_DIR}/build/agent-pocket"
  if [[ ! -x "${BIN_SRC}" ]]; then
    echo "未找到已编译的 agent-pocket，正在构建..."
    CMAKE_GEN=()
    if command -v ninja >/dev/null 2>&1; then
      CMAKE_GEN=(-G Ninja)
    fi
    cmake "${CMAKE_GEN[@]}" -S "${CONNECTOR_DIR}" -B "${CONNECTOR_DIR}/build" -DCMAKE_BUILD_TYPE=Release
    cmake --build "${CONNECTOR_DIR}/build" --target agent-pocket -j
  fi
  rm -f "${BIN_DST}"
  cp "${BIN_SRC}" "${BIN_DST}"
  chmod 755 "${BIN_DST}"
  for libfile in "${CONNECTOR_DIR}/build/libim_net_sdk.dylib" \
                 "${CONNECTOR_DIR}/build/lib/release/libim_net_sdk.dylib" \
                 "${CONNECTOR_DIR}/build/libim_net_sdk.so" \
                 "${CONNECTOR_DIR}/build/lib/release/libim_net_sdk.so"; do
    if [[ -f "${libfile}" ]]; then
      rm -f "${INSTALL_DIR}/$(basename "${libfile}")"
      cp "${libfile}" "${INSTALL_DIR}/"
      break
    fi
  done
  echo "✓ 已安装本地构建的 agent-pocket 到 ${BIN_DST}"
  install_plugins "${CONNECTOR_DIR}/plugins"
  INSTALLED=1
fi

# 2. 预编译 Release 极速下载安装（默认路径：阿里云 OSS 优先 -> GitHub Releases 兜底）
if [[ "${INSTALLED}" -eq 0 ]]; then
  echo "正在下载 Agent-Pocket 预编译包 (${ASSET_NAME})..."
  DOWNLOAD_OK=0
  USED_URL=""
  for cand_url in "${DOWNLOAD_URLS[@]}"; do
    if curl -fsSL --retry 2 --retry-all-errors --retry-delay 1 --connect-timeout 8 "${cand_url}" -o "${TMP_DIR}/${ASSET_NAME}" 2>/dev/null; then
      DOWNLOAD_OK=1
      USED_URL="${cand_url}"
      break
    fi
  done
  if [[ "${DOWNLOAD_OK}" -eq 1 ]]; then
    echo "✓ 下载完成 (${USED_URL})"
    mkdir -p "${TMP_DIR}/extract"
    tar -xzf "${TMP_DIR}/${ASSET_NAME}" -C "${TMP_DIR}/extract"
    EXTRACTED_BIN="$(find "${TMP_DIR}/extract" -type f -name 'agent-pocket' | head -n 1 || true)"
    if [[ -z "${EXTRACTED_BIN}" ]]; then
      echo "✗ 预编译包中未找到 agent-pocket 可执行文件" >&2
      exit 1
    fi
    PKG_DIR="$(dirname "${EXTRACTED_BIN}")"
    rm -f "${BIN_DST}"
    cp "${EXTRACTED_BIN}" "${BIN_DST}"
    chmod 755 "${BIN_DST}"
    for ext in dylib so; do
      for libfile in "${PKG_DIR}"/*.${ext}; do
        if [[ -f "${libfile}" ]]; then
          rm -f "${INSTALL_DIR}/$(basename "${libfile}")"
          cp "${libfile}" "${INSTALL_DIR}/"
        fi
      done
    done
    if [[ "${OS_NAME}" == "macos" ]]; then
      xattr -dr com.apple.quarantine "${BIN_DST}" "${INSTALL_DIR}/libim_net_sdk.dylib" 2>/dev/null || true
    fi
    echo "✓ 已安装 agent-pocket 到 ${BIN_DST}"
    if [[ -d "${PKG_DIR}/plugins" ]]; then
      install_plugins "${PKG_DIR}/plugins"
    elif [[ -d "${PKG_DIR}/../plugins" ]]; then
      install_plugins "${PKG_DIR}/../plugins"
    fi
    INSTALLED=1
  else
    echo "⚠ 未能从 OSS / GitHub Release 下载到 ${ASSET_NAME}"
    if [[ -n "${CONNECTOR_DIR}" ]]; then
      echo "正在回退到本地源码构建..."
      CMAKE_GEN=()
      if command -v ninja >/dev/null 2>&1; then
        CMAKE_GEN=(-G Ninja)
      fi
      cmake "${CMAKE_GEN[@]}" -S "${CONNECTOR_DIR}" -B "${CONNECTOR_DIR}/build" -DCMAKE_BUILD_TYPE=Release
      cmake --build "${CONNECTOR_DIR}/build" --target agent-pocket -j
      rm -f "${BIN_DST}"
      cp "${CONNECTOR_DIR}/build/agent-pocket" "${BIN_DST}"
      chmod 755 "${BIN_DST}"
      for libfile in "${CONNECTOR_DIR}/build/libim_net_sdk.dylib" "${CONNECTOR_DIR}/build/lib/release/libim_net_sdk.dylib"; do
        [[ -f "${libfile}" ]] && rm -f "${INSTALL_DIR}/$(basename "${libfile}")" && cp "${libfile}" "${INSTALL_DIR}/" && break
      done
      install_plugins "${CONNECTOR_DIR}/plugins"
      INSTALLED=1
    else
      echo "✗ 请先在 GitHub Releases 发布 ${ASSET_NAME}，或在本地仓库内运行本脚本。" >&2
      exit 1
    fi
  fi
fi

if [[ ":${PATH}:" != *":${INSTALL_DIR}:"* ]]; then
  echo "⚠ 建议将 ${INSTALL_DIR} 加入 PATH（例如写入 ~/.zshrc: export PATH=\"\$HOME/.local/bin:\$PATH\"）"
fi

setup_cursor_cli

if [[ "${MODE}" == "none" ]]; then
  exit 0
elif [[ "${MODE}" == "setup" ]]; then
  echo ""
  exec "${BIN_DST}" setup
fi

echo ""
if [[ "${FOREGROUND}" -eq 1 ]]; then
  exec "${BIN_DST}" up
fi

# 后台常驻启动（优先注册系统级用户常驻服务：macOS launchd / Linux systemd --user，失败回退 nohup）
LOG_FILE="${STATE_DIR}/connector.log"
DAEMON_MODE="nohup"
DAEMON_PID=""

wait_and_print_log() {
  for _ in $(seq 1 35); do
    if [[ -f "${LOG_FILE}" ]] && grep -qE "后台中转监听运行中|高清卡片|已绑定主人账号|尚未配置|失败" "${LOG_FILE}" 2>/dev/null; then
      break
    fi
    if [[ -n "${DAEMON_PID}" ]] && ! kill -0 "${DAEMON_PID}" 2>/dev/null; then
      break
    fi
    sleep 0.35
  done
  if [[ -f "${LOG_FILE}" ]]; then
    cat "${LOG_FILE}"
  fi
}

install_and_start_macos_service() {
  local agents_dir="${HOME}/Library/LaunchAgents"
  local plist_path="${agents_dir}/com.agentpocket.connector.plist"
  local uid_num
  uid_num="$(id -u)"
  local merged_path="${INSTALL_DIR}:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin:${PATH}"

  mkdir -p "${agents_dir}"
  launchctl bootout "gui/${uid_num}/com.agentpocket.connector" >/dev/null 2>&1 || \
    launchctl unload "${plist_path}" >/dev/null 2>&1 || true
  pkill -f "${BIN_DST} up" 2>/dev/null || true
  pkill -f "agent-pocket up" 2>/dev/null || true
  sleep 0.6
  rm -f "${LOG_FILE}"

  cat > "${plist_path}" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key>
  <string>com.agentpocket.connector</string>
  <key>ProgramArguments</key>
  <array>
    <string>${BIN_DST}</string>
    <string>up</string>
  </array>
  <key>EnvironmentVariables</key>
  <dict>
    <key>PATH</key>
    <string>${merged_path}</string>
    <key>HOME</key>
    <string>${HOME}</string>
  </dict>
  <key>RunAtLoad</key>
  <true/>
  <key>KeepAlive</key>
  <dict>
    <key>SuccessfulExit</key>
    <false/>
  </dict>
  <key>ThrottleInterval</key>
  <integer>5</integer>
  <key>StandardOutPath</key>
  <string>${LOG_FILE}</string>
  <key>StandardErrorPath</key>
  <string>${LOG_FILE}</string>
</dict>
</plist>
EOF

  launchctl enable "gui/${uid_num}/com.agentpocket.connector" >/dev/null 2>&1 || true
  if launchctl bootstrap "gui/${uid_num}" "${plist_path}" >/dev/null 2>&1 || \
     launchctl load -w "${plist_path}" >/dev/null 2>&1; then
    launchctl kickstart -k "gui/${uid_num}/com.agentpocket.connector" >/dev/null 2>&1 || true
    DAEMON_MODE="launchd"
    return 0
  fi
  return 1
}

install_and_start_linux_service() {
  if ! command -v systemctl >/dev/null 2>&1; then
    return 1
  fi
  if ! systemctl --user show-environment >/dev/null 2>&1; then
    return 1
  fi
  local unit_dir="${HOME}/.config/systemd/user"
  local unit_path="${unit_dir}/agent-pocket.service"
  local merged_path="${INSTALL_DIR}:/usr/local/bin:/usr/bin:/bin:${PATH}"

  mkdir -p "${unit_dir}"
  systemctl --user stop agent-pocket.service >/dev/null 2>&1 || true
  pkill -f "${BIN_DST} up" 2>/dev/null || true
  pkill -f "agent-pocket up" 2>/dev/null || true
  sleep 0.3
  rm -f "${LOG_FILE}"

  cat > "${unit_path}" <<EOF
[Unit]
Description=Agent-Pocket Connector
After=network-online.target

[Service]
Type=simple
ExecStart=${BIN_DST} up
Restart=on-failure
RestartSec=5
Environment=PATH=${merged_path}
StandardOutput=append:${LOG_FILE}
StandardError=append:${LOG_FILE}

[Install]
WantedBy=default.target
EOF

  if systemctl --user daemon-reload >/dev/null 2>&1 && \
     systemctl --user enable agent-pocket.service >/dev/null 2>&1 && \
     systemctl --user restart agent-pocket.service >/dev/null 2>&1; then
    DAEMON_MODE="systemd"
    return 0
  fi
  return 1
}

SERVICE_STARTED=0
if [[ "${OS_NAME}" == "macos" ]]; then
  if install_and_start_macos_service; then
    SERVICE_STARTED=1
  fi
elif [[ "${OS_NAME}" == "linux" ]]; then
  if install_and_start_linux_service; then
    SERVICE_STARTED=1
  fi
fi

if [[ "${SERVICE_STARTED}" -eq 0 ]]; then
  pkill -f "${BIN_DST} up" 2>/dev/null || true
  pkill -f "agent-pocket up" 2>/dev/null || true
  sleep 0.3
  rm -f "${LOG_FILE}"
  nohup "${BIN_DST}" up > "${LOG_FILE}" 2>&1 < /dev/null &
  DAEMON_PID=$!
fi

wait_and_print_log

echo ""
if [[ "${DAEMON_MODE}" == "launchd" ]]; then
  echo "✓ 已注册 macOS 开机自启与崩溃自动拉起常驻服务 (~/Library/LaunchAgents/com.agentpocket.connector.plist)，日志: ${LOG_FILE}"
elif [[ "${DAEMON_MODE}" == "systemd" ]]; then
  echo "✓ 已注册 Linux systemd --user 开机自启与崩溃自动拉起常驻服务 (agent-pocket.service)，日志: ${LOG_FILE}"
elif [[ -n "${DAEMON_PID}" ]] && kill -0 "${DAEMON_PID}" 2>/dev/null; then
  echo "✓ Agent-Pocket 已在后台运行 (PID ${DAEMON_PID})，日志: ${LOG_FILE}"
fi
