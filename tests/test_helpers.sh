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
assert_equal 'geosite:openai,domain:chatgpt.com,ip:1.1.1.1/32,ip:2001:db8::/32' \
  "$(normalize_route_matchers 'geosite:openai,domain:chatgpt.com,ip:1.1.1.1/32,ip:2001:db8::/32 domain:chatgpt.com')" \
  'mixed route normalization and deduplication'
assert_equal 'domain:example.com,domain:api.example.com' \
  "$(normalize_matchers_for_type domain 'example.com,api.example.com')" \
  'guided domain matcher normalization'

IP_PREFERENCE=4
assert_equal 'UseIPv4v6' "$(direct_strategy)" 'IPv4 direct preference'
assert_equal 'ForceIPv4v6' "$(warp_strategy)" 'IPv4 WARP preference'

IP_PREFERENCE=6
assert_equal 'UseIPv6v4' "$(direct_strategy)" 'IPv6 direct preference'
assert_equal 'ForceIPv6v4' "$(warp_strategy)" 'IPv6 WARP preference'

DIRECT_STRATEGY=UseIPv4
assert_equal 'UseIPv4' "$(direct_strategy)" 'explicit UseIPv4 direct strategy'
DIRECT_STRATEGY=UseIPv6
assert_equal 'UseIPv6' "$(direct_strategy)" 'explicit UseIPv6 direct strategy'
DIRECT_STRATEGY=AsIs
assert_equal 'AsIs' "$(direct_strategy)" 'explicit AsIs direct strategy'
DIRECT_STRATEGY=''

assert_equal '[2001:db8::1]' "$(url_host '2001:db8::1')" 'IPv6 URI host formatting'
assert_equal 'v26.7.28' "$(normalize_version '26.7.28' 'unused/repository')" 'version normalization'
assert_equal 'proxy-tokyo-1' "$(normalize_proxy_tag 'Tokyo 1')" 'proxy tag normalization'
assert_equal 'proxy-direct-v4' "$(normalize_proxy_tag 'direct-v4')" 'direct-v4 tag normalization'
assert_equal 'MySocks' "$(proxy_uri_default_name 'socks5://user:pass@127.0.0.1:1080#MySocks')" 'socks URI default name'
assert_equal 'MyHttp' "$(proxy_uri_default_name 'http://127.0.0.1:8080#MyHttp')" 'http URI default name'

validate_port 443 || fail 'valid port rejected'
if validate_port 65536; then fail 'invalid port accepted'; fi
if validate_port 999999999999999999999; then fail 'oversized port accepted'; fi
validate_hostname 'www.lovelive-anime.jp' || fail 'valid SNI rejected'
if validate_hostname 'https://example.com'; then fail 'URL accepted as SNI'; fi
validate_server_address '2001:db8::1' || fail 'valid IPv6 server address rejected'
validate_server_address 'node.example.com' || fail 'valid DNS server address rejected'
if validate_server_address '999.999.999.999'; then fail 'invalid IPv4 server address accepted'; fi
if (normalize_geosites 'google,bad"tag' >/dev/null 2>&1); then fail 'unsafe geosite accepted'; fi
validate_ip_or_cidr '192.0.2.1/24' || fail 'valid IPv4 CIDR rejected'
validate_ip_or_cidr '2001:db8::1/64' || fail 'valid IPv6 CIDR rejected'
if validate_ip_or_cidr '192.0.2.999'; then fail 'invalid IPv4 accepted'; fi
if validate_ip_or_cidr '2001:db8:::1'; then fail 'invalid IPv6 accepted'; fi
if (normalize_route_matchers 'domain:not_a_domain' >/dev/null 2>&1); then fail 'invalid domain route accepted'; fi
validate_outbound_tag 'proxy-tokyo-1' || fail 'valid imported proxy tag rejected'
if validate_outbound_tag 'proxy-Bad_Tag'; then fail 'invalid imported proxy tag accepted'; fi

printf 'All helper tests passed.\n'
