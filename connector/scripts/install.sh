#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CONNECTOR_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"
BIN_SRC="${CONNECTOR_DIR}/build/agent-pocket"
DSH_BRIDGE_DIR="${CONNECTOR_DIR}/plugins/dsh-bridge"
AGY_BRIDGE_DIR="${CONNECTOR_DIR}/plugins/antigravity-bridge"
DSH_BIN="/Applications/DeepSeek Harness.app/Contents/Resources/runtime/cli/bin/dsh"
INSTALL_DIR="${HOME}/.local/bin"
BIN_DST="${INSTALL_DIR}/agent-pocket"
RUN_UP=0
if [[ "${1:-}" == "--up" ]]; then
  RUN_UP=1
fi

if [[ ! -x "${BIN_SRC}" ]]; then
  echo "未找到已编译的 agent-pocket，正在构建..."
  cmake -S "${CONNECTOR_DIR}" -B "${CONNECTOR_DIR}/build" -DCMAKE_BUILD_TYPE=Release
  cmake --build "${CONNECTOR_DIR}/build" --target agent-pocket -j
fi

mkdir -p "${INSTALL_DIR}"
cp "${BIN_SRC}" "${BIN_DST}"
chmod 755 "${BIN_DST}"
echo "✓ 已安装 agent-pocket 到 ${BIN_DST}"

# Auto-install Antigravity Bridge Hooks plugin
if [[ -d "${AGY_BRIDGE_DIR}" && -d "${HOME}/.gemini/config" ]]; then
  AGY_DST="${HOME}/.gemini/config/plugins/agent-pocket-bridge"
  mkdir -p "${HOME}/.gemini/config/plugins"
  rm -rf "${AGY_DST}"
  cp -R "${AGY_BRIDGE_DIR}" "${AGY_DST}"
  chmod +x "${AGY_DST}/hooks/"*.py
  echo "✓ 已安装 Antigravity Bridge 插件到 ${AGY_DST}"
fi

# Auto-install DSH desktop bridge plugin if DeepSeek Harness is installed and not yet linked
if [[ -x "${DSH_BIN}" && -d "${DSH_BRIDGE_DIR}" ]]; then
  DESKTOP_PKG="${HOME}/.dsh/profiles/desktop/package.json"
  if [[ ! -f "${DESKTOP_PKG}" ]] || ! grep -q "@agent-pocket/dsh-bridge" "${DESKTOP_PKG}"; then
    echo "正在自动安装 DSH 桌面桥接插件（免 Key 复用桌面账号）..."
    if "${DSH_BIN}" plugin --profile desktop add "${DSH_BRIDGE_DIR}" >/dev/null 2>&1; then
      echo "✓ 已注册 @agent-pocket/dsh-bridge 到 DSH desktop profile（重启 DeepSeek Harness.app 后生效）"
    else
      echo "⚠ DSH 插件自动注册未完成，可稍后手动执行: \"${DSH_BIN}\" plugin --profile desktop add \"${DSH_BRIDGE_DIR}\""
    fi
  else
    echo "✓ DSH 桌面桥接插件已注册"
  fi
fi

if [[ ":${PATH}:" != *":${INSTALL_DIR}:"* ]]; then
  echo "⚠ 请将 ${INSTALL_DIR} 加入 PATH（例如写入 ~/.zshrc: export PATH=\"\$HOME/.local/bin:\$PATH\"）"
fi

echo ""
if [[ "${RUN_UP}" -eq 1 ]]; then
  exec "${BIN_DST}" up
else
  exec "${BIN_DST}" setup
fi
