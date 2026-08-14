#!/usr/bin/env bash

set -Eeuo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck disable=SC1091
source "${ROOT_DIR}/xray-node.sh"

TEST_TEMP_DIR="$(mktemp -d -t xray-node-vless-test.XXXXXXXX)"
trap 'rm -rf -- "$TEST_TEMP_DIR"' EXIT

VLESS_URI='vless://16274933-9640-45c0-9931-738a88e36f74@23.129.140.173:23295?encryption=none&flow=xtls-rprx-vision&security=reality&sni=www.lovelive-anime.jp&fp=chrome&pbk=yo0dP1GT1EuLkTbGeRzRciMF4JLVREhbMqQuOfoEt3Q&sid=5611b3fe3410f657&type=tcp&headerType=none#DDPS%20VLESS'

vless_uri_to_json "$VLESS_URI" "${TEST_TEMP_DIR}/valid.json" 'proxy-ddps-vless'

jq -e '
  .tag == "proxy-ddps-vless"
  and .protocol == "vless"
  and .settings.vnext[0].address == "23.129.140.173"
  and .settings.vnext[0].port == 23295
  and .settings.vnext[0].users[0].id == "16274933-9640-45c0-9931-738a88e36f74"
  and .settings.vnext[0].users[0].flow == "xtls-rprx-vision"
  and .streamSettings.security == "reality"
  and .streamSettings.realitySettings.serverName == "www.lovelive-anime.jp"
  and .streamSettings.realitySettings.publicKey == "yo0dP1GT1EuLkTbGeRzRciMF4JLVREhbMqQuOfoEt3Q"
  and .streamSettings.realitySettings.shortId == "5611b3fe3410f657"
  and .streamSettings.realitySettings.spiderX == "/"
' "${TEST_TEMP_DIR}/valid.json" >/dev/null

[[ "$(vless_uri_default_name "$VLESS_URI")" == 'DDPS VLESS' ]] \
  || { printf 'FAIL: URI fragment was not decoded as the default name\n' >&2; exit 1; }

if vless_uri_to_json "${VLESS_URI/security=reality/security=tls}" \
  "${TEST_TEMP_DIR}/tls.json" 'proxy-tls' >/dev/null 2>&1; then
  printf 'FAIL: non-REALITY VLESS URI was accepted\n' >&2
  exit 1
fi

DUPLICATE_URI="${VLESS_URI%%#*}&security=reality#${VLESS_URI#*#}"
if vless_uri_to_json "$DUPLICATE_URI" \
  "${TEST_TEMP_DIR}/duplicate.json" 'proxy-duplicate' >/dev/null 2>&1; then
  printf 'FAIL: duplicate VLESS URI parameter was accepted\n' >&2
  exit 1
fi

VMESS_JSON='{"v":"2","ps":"Tokyo VMess","add":"vmess.example.com","port":"443","id":"e641f5ad-9397-41e3-bf1a-e8740dfed019","aid":"0","scy":"auto","net":"ws","type":"none","host":"cdn.example.com","path":"/ws","tls":"tls","sni":"vmess.example.com","fp":"chrome"}'
VMESS_URI="vmess://$(printf '%s' "$VMESS_JSON" | openssl base64 -A | tr '+/' '-_' | tr -d '=')"
vmess_uri_to_json "$VMESS_URI" "${TEST_TEMP_DIR}/vmess.json" 'proxy-vmess'
jq -e '
  .tag == "proxy-vmess"
  and .protocol == "vmess"
  and .settings.vnext[0].address == "vmess.example.com"
  and .settings.vnext[0].port == 443
  and .settings.vnext[0].users[0].id == "e641f5ad-9397-41e3-bf1a-e8740dfed019"
  and .streamSettings.network == "ws"
  and .streamSettings.wsSettings.path == "/ws"
  and .streamSettings.wsSettings.headers.Host == "cdn.example.com"
  and .streamSettings.tlsSettings.serverName == "vmess.example.com"
  and .streamSettings.tlsSettings.fingerprint == "chrome"
' "${TEST_TEMP_DIR}/vmess.json" >/dev/null
[[ "$(vmess_uri_default_name "$VMESS_URI")" == 'Tokyo VMess' ]] \
  || { printf 'FAIL: VMess profile name was not decoded\n' >&2; exit 1; }

TROJAN_URI='trojan://secret%3Apass@trojan.example.com:443?security=tls&sni=edge.example.com&fp=chrome&type=tcp#Tokyo%20Trojan'
trojan_uri_to_json "$TROJAN_URI" "${TEST_TEMP_DIR}/trojan.json" 'proxy-trojan'
jq -e '
  .tag == "proxy-trojan"
  and .protocol == "trojan"
  and .settings.address == "trojan.example.com"
  and .settings.port == 443
  and .settings.password == "secret:pass"
  and .streamSettings.security == "tls"
  and .streamSettings.tlsSettings.serverName == "edge.example.com"
' "${TEST_TEMP_DIR}/trojan.json" >/dev/null
if trojan_uri_to_json "${TROJAN_URI/security=tls/security=none}" \
  "${TEST_TEMP_DIR}/trojan-insecure.json" 'proxy-trojan-insecure' >/dev/null 2>&1; then
  printf 'FAIL: insecure public Trojan URI was accepted\n' >&2
  exit 1
fi

SS_USERINFO="$(printf '%s' 'chacha20-ietf-poly1305:correct horse battery staple' | openssl base64 -A | tr '+/' '-_' | tr -d '=')"
SS_URI="ss://${SS_USERINFO}@ss.example.com:8388#Tokyo%20SS"
shadowsocks_uri_to_json "$SS_URI" "${TEST_TEMP_DIR}/shadowsocks.json" 'proxy-shadowsocks'
jq -e '
  .tag == "proxy-shadowsocks"
  and .protocol == "shadowsocks"
  and .settings.address == "ss.example.com"
  and .settings.port == 8388
  and .settings.method == "chacha20-ietf-poly1305"
  and .settings.password == "correct horse battery staple"
' "${TEST_TEMP_DIR}/shadowsocks.json" >/dev/null
if shadowsocks_uri_to_json "${SS_URI%%#*}/?plugin=v2ray-plugin#bad" \
  "${TEST_TEMP_DIR}/shadowsocks-plugin.json" 'proxy-shadowsocks-plugin' >/dev/null 2>&1; then
  printf 'FAIL: unsupported Shadowsocks plugin was accepted\n' >&2
  exit 1
fi

LEGACY_SS_PLAIN='aes-256-gcm:legacy-password@198.51.100.2:8389'
LEGACY_SS_URI="ss://$(printf '%s' "$LEGACY_SS_PLAIN" | openssl base64 -A)"
shadowsocks_uri_to_json "$LEGACY_SS_URI" "${TEST_TEMP_DIR}/shadowsocks-legacy.json" 'proxy-shadowsocks-legacy'
jq -e '
  .settings.address == "198.51.100.2"
  and .settings.port == 8389
  and .settings.method == "aes-256-gcm"
  and .settings.password == "legacy-password"
' "${TEST_TEMP_DIR}/shadowsocks-legacy.json" >/dev/null

parsed_host=''
parsed_port=''
parse_uri_host_port '[2001:db8::1]:8443' parsed_host parsed_port
[[ "$parsed_host" == '2001:db8::1' && "$parsed_port" == '8443' ]] \
  || { printf 'FAIL: bracketed IPv6 host and port were not parsed\n' >&2; exit 1; }

# SOCKS5 Import Tests
SOCKS_URI='socks5://testuser:testpass@192.0.2.10:1080#MySocks'
socks_uri_to_json "$SOCKS_URI" "${TEST_TEMP_DIR}/socks.json" 'proxy-mysocks'
jq -e '
  .tag == "proxy-mysocks"
  and .protocol == "socks"
  and .settings.servers[0].address == "192.0.2.10"
  and .settings.servers[0].port == 1080
  and .settings.servers[0].users[0].user == "testuser"
  and .settings.servers[0].users[0].pass == "testpass"
' "${TEST_TEMP_DIR}/socks.json" >/dev/null

SOCKS_NOAUTH='socks5://192.0.2.11:1081#NoAuthSocks'
socks_uri_to_json "$SOCKS_NOAUTH" "${TEST_TEMP_DIR}/socks-noauth.json" 'proxy-noauth-socks'
jq -e '
  .tag == "proxy-noauth-socks"
  and .protocol == "socks"
  and .settings.servers[0].address == "192.0.2.11"
  and .settings.servers[0].port == 1081
  and (.settings.servers[0].users == null or (.settings.servers[0].users | length) == 0)
' "${TEST_TEMP_DIR}/socks-noauth.json" >/dev/null

# HTTP & HTTPS Import Tests
HTTP_URI='http://httpuser:httppass@192.0.2.20:8080#MyHttp'
http_uri_to_json "$HTTP_URI" "${TEST_TEMP_DIR}/http.json" 'proxy-myhttp'
jq -e '
  .tag == "proxy-myhttp"
  and .protocol == "http"
  and .settings.servers[0].address == "192.0.2.20"
  and .settings.servers[0].port == 8080
  and .settings.servers[0].users[0].user == "httpuser"
  and .settings.servers[0].users[0].pass == "httppass"
' "${TEST_TEMP_DIR}/http.json" >/dev/null

HTTPS_URI='https://proxy.example.com:8443#MyHttps'
http_uri_to_json "$HTTPS_URI" "${TEST_TEMP_DIR}/https.json" 'proxy-myhttps'
jq -e '
  .tag == "proxy-myhttps"
  and .protocol == "http"
  and .settings.servers[0].address == "proxy.example.com"
  and .settings.servers[0].port == 8443
  and .streamSettings.security == "tls"
  and .streamSettings.tlsSettings.serverName == "proxy.example.com"
' "${TEST_TEMP_DIR}/https.json" >/dev/null

# VLESS XHTTP Import Test
VLESS_XHTTP_URI='vless://16274933-9640-45c0-9931-738a88e36f74@23.129.140.173:443?encryption=none&security=reality&sni=www.lovelive-anime.jp&fp=chrome&pbk=yo0dP1GT1EuLkTbGeRzRciMF4JLVREhbMqQuOfoEt3Q&sid=5611b3fe3410f657&type=xhttp&path=%2Fcustom_xhttp&mode=auto#XhttpVless'
vless_uri_to_json "$VLESS_XHTTP_URI" "${TEST_TEMP_DIR}/vless-xhttp.json" 'proxy-xhttp-vless'
jq -e '
  .tag == "proxy-xhttp-vless"
  and .protocol == "vless"
  and .streamSettings.network == "xhttp"
  and .streamSettings.security == "reality"
  and .streamSettings.xhttpSettings.path == "/custom_xhttp"
  and .streamSettings.xhttpSettings.mode == "auto"
' "${TEST_TEMP_DIR}/vless-xhttp.json" >/dev/null

# VMess XHTTP Import Test
VMESS_XHTTP_JSON='{"v":"2","ps":"XHTTP VMess","add":"vmess.example.com","port":"443","id":"e641f5ad-9397-41e3-bf1a-e8740dfed019","aid":"0","scy":"auto","net":"xhttp","type":"none","path":"/xhttp_path","tls":"tls","sni":"vmess.example.com","fp":"chrome"}'
VMESS_XHTTP_URI="vmess://$(printf '%s' "$VMESS_XHTTP_JSON" | openssl base64 -A | tr '+/' '-_' | tr -d '=')"
vmess_uri_to_json "$VMESS_XHTTP_URI" "${TEST_TEMP_DIR}/vmess-xhttp.json" 'proxy-vmess-xhttp'
jq -e '
  .tag == "proxy-vmess-xhttp"
  and .protocol == "vmess"
  and .streamSettings.network == "xhttp"
  and .streamSettings.xhttpSettings.path == "/xhttp_path"
' "${TEST_TEMP_DIR}/vmess-xhttp.json" >/dev/null

share_uri_to_json "$VMESS_URI" "${TEST_TEMP_DIR}/dispatch.json" 'proxy-dispatch'
jq -e '.protocol == "vmess" and .tag == "proxy-dispatch"' "${TEST_TEMP_DIR}/dispatch.json" >/dev/null

share_uri_to_json "$SOCKS_URI" "${TEST_TEMP_DIR}/dispatch-socks.json" 'proxy-dispatch-socks'
jq -e '.protocol == "socks" and .tag == "proxy-dispatch-socks"' "${TEST_TEMP_DIR}/dispatch-socks.json" >/dev/null

share_uri_to_json "$HTTP_URI" "${TEST_TEMP_DIR}/dispatch-http.json" 'proxy-dispatch-http'
jq -e '.protocol == "http" and .tag == "proxy-dispatch-http"' "${TEST_TEMP_DIR}/dispatch-http.json" >/dev/null

printf 'Share-link import tests passed.\n'
