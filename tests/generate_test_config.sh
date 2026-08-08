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

PORT=443
SNI='www.lovelive-anime.jp'
SERVER_ADDRESS='2001:db8::1'
IP_PREFERENCE=6
WARP_ENABLED='on'
WARP_GEOSITES="$(normalize_geosites 'google,geosite:netflix')"
FIREWALL_MODE='none'
REGENERATE_IDENTITY=1

generate_identity "$XRAY_TEST_BINARY"
write_config "$OUTPUT_CONFIG"
