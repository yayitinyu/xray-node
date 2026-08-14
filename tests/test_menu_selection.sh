#!/usr/bin/env bash

set -Eeuo pipefail

TEST_TEMP_DIR="$(mktemp -d -t xray-node-menu-selection-test.XXXXXXXX)"
trap 'rm -rf -- "$TEST_TEMP_DIR"' EXIT
export XRAY_NODE_STATE_DIR="${TEST_TEMP_DIR}/state"

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck disable=SC1091
source "${ROOT_DIR}/xray-node.sh"

fail() {
  printf 'FAIL: %s\n' "$1" >&2
  exit 1
}

mkdir -p "$PROXY_DIR"
printf '%s\n' \
  '{"tag":"proxy-alpha","protocol":"socks","settings":{"address":"127.0.0.1","port":1080}}' \
  >"${PROXY_DIR}/proxy-alpha.json"
printf '%s\n' \
  '{"tag":"proxy-beta","protocol":"http","settings":{"address":"127.0.0.1","port":8080}}' \
  >"${PROXY_DIR}/proxy-beta.json"
printf '%s\n' \
  'warp|geosite:google,domain:example.com' \
  'proxy-beta|ip:198.51.100.0/24' >"$ROUTES_FILE"
WARP_ENABLED='off'

value='old'
prompt_value_or_return value '测试值' 'old' <<<'new' >/dev/null
[[ "$value" == 'new' ]] || fail 'prompt did not update a caller variable named value'

selected=''
select_outbound_tag selected <<<'6' >/dev/null
[[ "$selected" == 'proxy-alpha' ]] || fail 'outbound number did not select proxy-alpha'

selected=''
select_outbound_tag selected <<<'2' >/dev/null
[[ "$selected" == 'direct-v4' ]] || fail 'outbound number did not select direct-v4'

selected=''
select_outbound_tag selected <<<'3' >/dev/null
[[ "$selected" == 'direct-v6' ]] || fail 'outbound number did not select direct-v6'

selected=''
select_proxy_tag selected <<<'2' >/dev/null
[[ "$selected" == 'proxy-beta' ]] || fail 'proxy number did not select proxy-beta'

selected=''
select_route_outbound selected <<<'2' >/dev/null
[[ "$selected" == 'proxy-beta' ]] || fail 'route number did not select proxy-beta'

# Match the caller variable name used by run_routing_manager. This previously
# exposed a Bash dynamic-scope collision and left the caller unset under set -u.
select_route_with_unset_caller() {
  local outbound_tag
  select_route_outbound outbound_tag <<<'2' >/dev/null
  printf '%s\n' "$outbound_tag"
}
[[ "$(select_route_with_unset_caller)" == 'proxy-beta' ]] \
  || fail 'route selection did not update the caller outbound_tag'

selected=''
select_route_matcher selected warp <<<'2' >/dev/null
[[ "$selected" == 'domain:example.com' ]] || fail 'matcher number did not select the domain'

if select_proxy_tag selected <<<'0' >/dev/null; then
  fail 'zero did not return from proxy selection'
fi

recent_xray_versions() {
  printf '%s\n' v26.7.28 v26.6.6
}
selected=''
select_xray_version selected <<<'3' >/dev/null
[[ "$selected" == 'v26.6.6' ]] || fail 'version number did not select the expected release tag'
if select_xray_version selected <<<'0' >/dev/null; then
  fail 'zero did not return from version selection'
fi

printf 'Menu-selection tests passed.\n'
