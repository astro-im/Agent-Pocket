#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CONNECTOR_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"
BIN_SRC="${CONNECTOR_DIR}/build/agent-pocket"
INSTALL_DIR="${HOME}/.local/bin"
BIN_DST="${INSTALL_DIR}/agent-pocket"

if [[ ! -x "${BIN_SRC}" ]]; then
  echo "未找到已编译的 agent-pocket，正在构建..."
  cmake -S "${CONNECTOR_DIR}" -B "${CONNECTOR_DIR}/build" -DCMAKE_BUILD_TYPE=Release
  cmake --build "${CONNECTOR_DIR}/build" --target agent-pocket -j
fi

mkdir -p "${INSTALL_DIR}"
cp "${BIN_SRC}" "${BIN_DST}"
chmod 755 "${BIN_DST}"

# Copy bundled libim_net_sdk.dylib alongside or verify rpath
echo "✓ 已安装 agent-pocket 到 ${BIN_DST}"
if [[ ":${PATH}:" != *":${INSTALL_DIR}:"* ]]; then
  echo "⚠ 请将 ${INSTALL_DIR} 加入 PATH（例如写入 ~/.zshrc: export PATH=\"\$HOME/.local/bin:\$PATH\"）"
fi

echo ""
exec "${BIN_DST}" setup
