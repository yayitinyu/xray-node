#!/usr/bin/env bash

set -Eeuo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck disable=SC1091
source "${ROOT_DIR}/xray-node.sh"

TEST_TEMP_DIR="$(mktemp -d -t xray-node-proxy-test.XXXXXXXX)"
trap 'rm -rf -- "$TEST_TEMP_DIR"' EXIT

normalize_proxy_json \
  "${ROOT_DIR}/tests/fixtures/proxy-client-config.json" \
  "${TEST_TEMP_DIR}/valid.json" \
  'proxy-upstream'

jq -e '
  .tag == "proxy-upstream"
  and .protocol == "socks"
  and .settings.address == "127.0.0.1"
' "${TEST_TEMP_DIR}/valid.json" >/dev/null

if normalize_proxy_json \
  "${ROOT_DIR}/tests/fixtures/proxy-invalid-multiple.json" \
  "${TEST_TEMP_DIR}/multiple.json" \
  'proxy-multiple' >/dev/null 2>&1; then
  printf 'FAIL: multiple proxy outbounds were accepted\n' >&2
  exit 1
fi

if normalize_proxy_json \
  "${ROOT_DIR}/tests/fixtures/proxy-invalid-chain.json" \
  "${TEST_TEMP_DIR}/chain.json" \
  'proxy-chain' >/dev/null 2>&1; then
  printf 'FAIL: outbound dependency on another tag was accepted\n' >&2
  exit 1
fi

printf 'Proxy-import tests passed.\n'
