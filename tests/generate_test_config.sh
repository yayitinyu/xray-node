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
VMESS_JSON='{"v":"2","ps":"VMess","add":"vmess.example.com","port":"443","id":"e641f5ad-9397-41e3-bf1a-e8740dfed019","aid":"0","scy":"auto","net":"tcp","type":"none","tls":"none"}'
VMESS_URI="vmess://$(printf '%s' "$VMESS_JSON" | openssl base64 -A | tr '+/' '-_' | tr -d '=')"
vmess_uri_to_json "$VMESS_URI" "${PROXY_DIR}/proxy-vmess.json" 'proxy-vmess'
trojan_uri_to_json \
  'trojan://test-password@trojan.example.com:443?security=tls&sni=trojan.example.com&type=tcp' \
  "${PROXY_DIR}/proxy-trojan.json" 'proxy-trojan'
SS_USERINFO="$(printf '%s' 'chacha20-ietf-poly1305:test-password' | openssl base64 -A | tr '+/' '-_' | tr -d '=')"
shadowsocks_uri_to_json "ss://${SS_USERINFO}@ss.example.com:8388" \
  "${PROXY_DIR}/proxy-shadowsocks.json" 'proxy-shadowsocks'
socks_uri_to_json 'socks5://socksuser:sockspass@192.0.2.10:1080' \
  "${PROXY_DIR}/proxy-socks.json" 'proxy-socks'
http_uri_to_json 'https://httpuser:httppass@192.0.2.20:8443' \
  "${PROXY_DIR}/proxy-http.json" 'proxy-http'

printf '%s\n' \
  'warp|geosite:google,domain:example.com,ip:1.1.1.1/32' \
  'proxy-upstream|geosite:netflix,domain:chatgpt.com,ip:2001:db8::/32' \
  'direct-v4|domain:v4.example.com' \
  'direct-v6|domain:v6.example.com' >"$ROUTES_FILE"

PORT=443
SNI='www.lovelive-anime.jp'
SERVER_ADDRESS='2001:db8::1'
IP_PREFERENCE=6
DIRECT_STRATEGY='UseIPv6'
NETWORK='tcp'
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
  and any(.routing.rules[];
    .ruleTag == "managed-to-direct-v4"
    and (.domain | index("domain:v4.example.com")) != null)
  and any(.routing.rules[];
    .ruleTag == "managed-to-direct-v6"
    and (.domain | index("domain:v6.example.com")) != null)
  and any(.outbounds[]; .tag == "direct" and .settings.targetStrategy == "UseIPv6")
  and any(.outbounds[]; .tag == "direct-v4" and .settings.targetStrategy == "UseIPv4")
  and any(.outbounds[]; .tag == "direct-v6" and .settings.targetStrategy == "UseIPv6")
  and any(.outbounds[]; .tag == "proxy-vmess" and .protocol == "vmess")
  and any(.outbounds[]; .tag == "proxy-trojan" and .protocol == "trojan")
  and any(.outbounds[]; .tag == "proxy-shadowsocks" and .protocol == "shadowsocks")
  and any(.outbounds[]; .tag == "proxy-socks" and .protocol == "socks")
  and any(.outbounds[]; .tag == "proxy-http" and .protocol == "http")
' "$OUTPUT_CONFIG" >/dev/null

# Test XHTTP configuration generation
NETWORK='xhttp'
XHTTP_PATH='/custom_xhttp'
XHTTP_MODE='auto'
XHTTP_CONFIG="${OUTPUT_CONFIG}.xhttp.json"
write_config "$XHTTP_CONFIG"

jq -e '
  .inbounds[0].streamSettings.network == "xhttp"
  and .inbounds[0].streamSettings.security == "reality"
  and .inbounds[0].streamSettings.xhttpSettings.path == "/custom_xhttp"
  and .inbounds[0].streamSettings.xhttpSettings.mode == "auto"
  and (.inbounds[0].settings.clients[0].flow == null or .inbounds[0].settings.clients[0].flow == "")
' "$XHTTP_CONFIG" >/dev/null
