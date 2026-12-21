#!/usr/bin/env bash
# Agent-Pocket Connector · macOS / Linux 一键安装脚本（预编译优先、免 clone、单次授权）
# 远程用法: curl -fsSL --retry 3 https://github.com/astro-im/Agent-Pocket/releases/latest/download/install.sh | bash -s -- --up
set -euo pipefail

REPO="${AGENT_POCKET_REPO:-astro-im/Agent-Pocket}"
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
if [[ -n "${AGENT_POCKET_DOWNLOAD_URL:-}" ]]; then
  DOWNLOAD_URL="${AGENT_POCKET_DOWNLOAD_URL}"
elif [[ -n "${AGENT_POCKET_RELEASE_TAG:-}" ]]; then
  DOWNLOAD_URL="https://github.com/${REPO}/releases/download/${AGENT_POCKET_RELEASE_TAG}/${ASSET_NAME}"
else
  DOWNLOAD_URL="https://github.com/${REPO}/releases/latest/download/${ASSET_NAME}"
fi

mkdir -p "${INSTALL_DIR}" "${STATE_DIR}"

install_plugins() {
  local plugins_root="$1"
  local agy_src="${plugins_root}/antigravity-bridge"
  local dsh_src="${plugins_root}/dsh-bridge"

  if [[ -d "${agy_src}" && -d "${HOME}/.gemini/config" ]]; then
    local agy_dst="${HOME}/.gemini/config/plugins/agent-pocket-bridge"
    mkdir -p "${HOME}/.gemini/config/plugins"
    rm -rf "${agy_dst}"
    cp -R "${agy_src}" "${agy_dst}"
    chmod +x "${agy_dst}/hooks/"*.py 2>/dev/null || true
    echo "✓ 已安装 Antigravity Bridge 插件到 ${agy_dst}"
  fi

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
  cp "${BIN_SRC}" "${BIN_DST}"
  chmod 755 "${BIN_DST}"
  for libfile in "${CONNECTOR_DIR}/build/libim_net_sdk.dylib" \
                 "${CONNECTOR_DIR}/build/lib/release/libim_net_sdk.dylib" \
                 "${CONNECTOR_DIR}/build/libim_net_sdk.so" \
                 "${CONNECTOR_DIR}/build/lib/release/libim_net_sdk.so"; do
    if [[ -f "${libfile}" ]]; then
      cp "${libfile}" "${INSTALL_DIR}/"
      break
    fi
  done
  echo "✓ 已安装本地构建的 agent-pocket 到 ${BIN_DST}"
  install_plugins "${CONNECTOR_DIR}/plugins"
  INSTALLED=1
fi

# 2. 预编译 Release 极速下载安装（默认路径，5-10 秒完成）
if [[ "${INSTALLED}" -eq 0 ]]; then
  echo "正在下载 Agent-Pocket 预编译包 (${ASSET_NAME})..."
  if curl -fsSL --retry 3 --retry-all-errors --retry-delay 1 --connect-timeout 10 "${DOWNLOAD_URL}" -o "${TMP_DIR}/${ASSET_NAME}"; then
    mkdir -p "${TMP_DIR}/extract"
    tar -xzf "${TMP_DIR}/${ASSET_NAME}" -C "${TMP_DIR}/extract"
    EXTRACTED_BIN="$(find "${TMP_DIR}/extract" -type f -name 'agent-pocket' | head -n 1 || true)"
    if [[ -z "${EXTRACTED_BIN}" ]]; then
      echo "✗ 预编译包中未找到 agent-pocket 可执行文件" >&2
      exit 1
    fi
    PKG_DIR="$(dirname "${EXTRACTED_BIN}")"
    cp "${EXTRACTED_BIN}" "${BIN_DST}"
    chmod 755 "${BIN_DST}"
    for ext in dylib so; do
      for libfile in "${PKG_DIR}"/*.${ext}; do
        if [[ -f "${libfile}" ]]; then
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
    echo "⚠ 尚未从 GitHub Release 下载到 ${ASSET_NAME}（${DOWNLOAD_URL}）"
    if [[ -n "${CONNECTOR_DIR}" ]]; then
      echo "正在回退到本地源码构建..."
      CMAKE_GEN=()
      if command -v ninja >/dev/null 2>&1; then
        CMAKE_GEN=(-G Ninja)
      fi
      cmake "${CMAKE_GEN[@]}" -S "${CONNECTOR_DIR}" -B "${CONNECTOR_DIR}/build" -DCMAKE_BUILD_TYPE=Release
      cmake --build "${CONNECTOR_DIR}/build" --target agent-pocket -j
      cp "${CONNECTOR_DIR}/build/agent-pocket" "${BIN_DST}"
      chmod 755 "${BIN_DST}"
      for libfile in "${CONNECTOR_DIR}/build/libim_net_sdk.dylib" "${CONNECTOR_DIR}/build/lib/release/libim_net_sdk.dylib"; do
        [[ -f "${libfile}" ]] && cp "${libfile}" "${INSTALL_DIR}/" && break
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

# 后台常驻启动，等待输出配对码后立即退出（确保 Agent 一句话安装仅需一次授权）
pkill -f "${BIN_DST} up" 2>/dev/null || pkill -f "agent-pocket up" 2>/dev/null || true
sleep 0.3

LOG_FILE="${STATE_DIR}/connector.log"
rm -f "${LOG_FILE}"
nohup "${BIN_DST}" up > "${LOG_FILE}" 2>&1 < /dev/null &
DAEMON_PID=$!

for _ in $(seq 1 30); do
  if [[ -f "${LOG_FILE}" ]] && grep -qE "配对码|已绑定主人账号|尚未配置|失败" "${LOG_FILE}" 2>/dev/null; then
    break
  fi
  if ! kill -0 "${DAEMON_PID}" 2>/dev/null; then
    break
  fi
  sleep 0.35
done

if [[ -f "${LOG_FILE}" ]]; then
  cat "${LOG_FILE}"
fi
if kill -0 "${DAEMON_PID}" 2>/dev/null; then
  echo ""
  echo "✓ Agent-Pocket 已在后台运行 (PID ${DAEMON_PID})，日志: ${LOG_FILE}"
fi
