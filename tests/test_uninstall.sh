#!/usr/bin/env bash

set -Eeuo pipefail

TEST_TEMP_DIR="$(mktemp -d -t xray-node-uninstall-test.XXXXXXXX)"
trap 'rm -rf -- "$TEST_TEMP_DIR"' EXIT

export XRAY_NODE_STATE_DIR="${TEST_TEMP_DIR}/managed/state"
export XRAY_CONFIG_DIR="${TEST_TEMP_DIR}/managed/config"
export XRAY_ASSET_DIR="${TEST_TEMP_DIR}/managed/assets"
export XRAY_BIN="${TEST_TEMP_DIR}/managed/bin/xray"
export WGCF_BIN="${TEST_TEMP_DIR}/managed/libexec/xray-node/wgcf"
export XRAY_SERVICE_FILE="${TEST_TEMP_DIR}/managed/systemd/xray.service"

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck disable=SC1091
source "${ROOT_DIR}/xray-node.sh"

mkdir -p "$STATE_DIR" "$CONFIG_DIR" "$ASSET_DIR" "$(dirname "$XRAY_BIN")" \
  "$(dirname "$WGCF_BIN")" "$(dirname "$SERVICE_FILE")" "${TEST_TEMP_DIR}/unrelated"
touch "$STATE_FILE" "$CONFIG_FILE" "${ASSET_DIR}/geoip.dat" "${ASSET_DIR}/geosite.dat" \
  "$XRAY_BIN" "$WGCF_BIN" "$SERVICE_FILE" "${TEST_TEMP_DIR}/unrelated/keep"
touch "${CONFIG_FILE}.xray-node-new" "${XRAY_BIN}.xray-node-new"

remove_managed_files

for removed in "$STATE_DIR" "$CONFIG_FILE" "${ASSET_DIR}/geoip.dat" \
  "${ASSET_DIR}/geosite.dat" "$XRAY_BIN" "$WGCF_BIN" "$SERVICE_FILE"; do
  [[ ! -e "$removed" ]] || { printf 'FAIL: managed path was not removed: %s\n' "$removed" >&2; exit 1; }
done
[[ ! -e "${CONFIG_FILE}.xray-node-new" && ! -e "${XRAY_BIN}.xray-node-new" ]] \
  || { printf 'FAIL: interrupted-install staging files were not removed\n' >&2; exit 1; }
[[ -f "${TEST_TEMP_DIR}/unrelated/keep" ]] \
  || { printf 'FAIL: unrelated file was removed\n' >&2; exit 1; }

if validate_recursive_removal_target '/etc'; then
  printf 'FAIL: unsafe recursive-removal target was accepted\n' >&2
  exit 1
fi
if validate_managed_file_target '/bin/bash' 'xray'; then
  printf 'FAIL: unsafe managed-file target was accepted\n' >&2
  exit 1
fi

printf 'Uninstall-cleanup tests passed.\n'
