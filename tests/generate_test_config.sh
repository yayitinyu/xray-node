#!/usr/bin/env bash

set -Eeuo pipefail

if [[ $# -ne 3 ]]; then
  printf 'Usage: %s XRAY_BINARY TEMP_DIR OUTPUT_CONFIG\n' "${0##*/}" >&2
  exit 2
fi

XRAY_TEST_BINARY="$1"
TEST_TEMP_DIR="$2"
OUTPUT_CONFIG="$3"
ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

export XRAY_NODE_STATE_DIR="${TEST_TEMP_DIR}/state"
# shellcheck disable=SC1091
source "${ROOT_DIR}/xray-node.sh"

mkdir -p "$WARP_DIR"
cp "${ROOT_DIR}/tests/fixtures/wgcf-profile.conf" "${WARP_DIR}/wgcf-profile.conf"
mkdir -p "$PROXY_DIR"
normalize_proxy_json \
  "${ROOT_DIR}/tests/fixtures/proxy-client-config.json" \
  "${PROXY_DIR}/proxy-upstream.json" \
  'proxy-upstream'
jq -S . "${PROXY_DIR}/proxy-upstream.json" >"${TEST_TEMP_DIR}/proxy-actual.sorted.json"
jq -S . "${ROOT_DIR}/tests/fixtures/proxy-upstream.json" >"${TEST_TEMP_DIR}/proxy-expected.sorted.json"
cmp "${TEST_TEMP_DIR}/proxy-actual.sorted.json" "${TEST_TEMP_DIR}/proxy-expected.sorted.json"
printf '%s\n' \
  'warp|geosite:google' \
  'proxy-upstream|geosite:netflix' >"$ROUTES_FILE"

PORT=443
SNI='www.lovelive-anime.jp'
SERVER_ADDRESS='2001:db8::1'
IP_PREFERENCE=6
WARP_ENABLED="${TEST_WARP_ENABLED:-on}"
WARP_GEOSITES=''
FIREWALL_MODE='none'
REGENERATE_IDENTITY=1

generate_identity "$XRAY_TEST_BINARY"
write_config "$OUTPUT_CONFIG"
