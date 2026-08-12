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

printf 'VLESS URI-import tests passed.\n'
