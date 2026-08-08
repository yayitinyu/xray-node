#!/usr/bin/env bash
# shellcheck disable=SC1091,SC2034

set -Eeuo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
source "${ROOT_DIR}/xray-node.sh"

fail() {
  printf 'FAIL: %s\n' "$1" >&2
  exit 1
}

assert_equal() {
  local expected="$1"
  local actual="$2"
  local label="$3"
  [[ "$expected" == "$actual" ]] || fail "${label}: expected '${expected}', got '${actual}'"
}

assert_equal 'geosite:google,geosite:netflix' \
  "$(normalize_geosites 'google, geosite:netflix google')" \
  'geosite normalization and deduplication'

IP_PREFERENCE=4
assert_equal 'UseIPv4v6' "$(direct_strategy)" 'IPv4 direct preference'
assert_equal 'ForceIPv4v6' "$(warp_strategy)" 'IPv4 WARP preference'

IP_PREFERENCE=6
assert_equal 'UseIPv6v4' "$(direct_strategy)" 'IPv6 direct preference'
assert_equal 'ForceIPv6v4' "$(warp_strategy)" 'IPv6 WARP preference'
assert_equal '[2001:db8::1]' "$(url_host '2001:db8::1')" 'IPv6 URI host formatting'
assert_equal 'v26.7.28' "$(normalize_version '26.7.28' 'unused/repository')" 'version normalization'
assert_equal 'proxy-tokyo-1' "$(normalize_proxy_tag 'Tokyo 1')" 'proxy tag normalization'

validate_port 443 || fail 'valid port rejected'
if validate_port 65536; then fail 'invalid port accepted'; fi
validate_hostname 'www.lovelive-anime.jp' || fail 'valid SNI rejected'
if validate_hostname 'https://example.com'; then fail 'URL accepted as SNI'; fi
if (normalize_geosites 'google,bad"tag' >/dev/null 2>&1); then fail 'unsafe geosite accepted'; fi
validate_outbound_tag 'proxy-tokyo-1' || fail 'valid imported proxy tag rejected'
if validate_outbound_tag 'proxy-Bad_Tag'; then fail 'invalid imported proxy tag accepted'; fi

printf 'All helper tests passed.\n'
