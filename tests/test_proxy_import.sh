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

share_uri_to_json "$VMESS_URI" "${TEST_TEMP_DIR}/dispatch.json" 'proxy-dispatch'
jq -e '.protocol == "vmess" and .tag == "proxy-dispatch"' "${TEST_TEMP_DIR}/dispatch.json" >/dev/null

printf 'Share-link import tests passed.\n'
