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
VLESS_URI='vless://16274933-9640-45c0-9931-738a88e36f74@23.129.140.173:23295?encryption=none&flow=xtls-rprx-vision&security=reality&sni=www.lovelive-anime.jp&fp=chrome&pbk=yo0dP1GT1EuLkTbGeRzRciMF4JLVREhbMqQuOfoEt3Q&sid=5611b3fe3410f657&type=tcp&headerType=none#DDPS%20VLESS'
vless_uri_to_json "$VLESS_URI" "${PROXY_DIR}/proxy-upstream.json" 'proxy-upstream'
printf '%s\n' \
  'warp|geosite:google,domain:example.com,ip:1.1.1.1/32' \
  'proxy-upstream|geosite:netflix,domain:chatgpt.com,ip:2001:db8::/32' >"$ROUTES_FILE"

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

jq -e '
  any(.routing.rules[];
    .ruleTag == "managed-to-proxy-upstream"
    and (.domain | index("geosite:netflix")) != null
    and (.domain | index("domain:chatgpt.com")) != null
    and (.ip | index("2001:db8::/32")) != null)
' "$OUTPUT_CONFIG" >/dev/null
