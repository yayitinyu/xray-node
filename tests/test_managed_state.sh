#!/usr/bin/env bash

set -Eeuo pipefail

TEST_TEMP_DIR="$(mktemp -d -t xray-node-state-test.XXXXXXXX)"
trap 'rm -rf -- "$TEST_TEMP_DIR"' EXIT
export XRAY_NODE_STATE_DIR="${TEST_TEMP_DIR}/state"

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck disable=SC1091
source "${ROOT_DIR}/xray-node.sh"

# Git for Windows cannot chmod NTFS directories. The production implementation
# still uses install(1); this shim only keeps the state test portable on NTFS.
install() {
  if [[ "${1:-}" != '-d' ]]; then
    command install "$@"
    return
  fi
  shift
  if [[ "${1:-}" == '-m' ]]; then
    shift 2
  fi
  mkdir -p "$@"
}

fail() {
  printf 'FAIL: %s\n' "$1" >&2
  exit 1
}

SAVED_WARP_ENABLED='on'
SAVED_WARP_GEOSITES='google,netflix'
ensure_managed_state

grep -qx 'warp|geosite:google,geosite:netflix' "$ROUTES_FILE" \
  || fail 'legacy WARP route was not migrated'

set_route_record 'proxy-upstream' 'openai,domain:chatgpt.com,ip:198.51.100.0/24'
grep -qx 'proxy-upstream|geosite:openai,domain:chatgpt.com,ip:198.51.100.0/24' "$ROUTES_FILE" \
  || fail 'mixed proxy route was not stored'

add_route_matchers 'proxy-upstream' 'domain:api.openai.com,ip:2001:db8::/32'
grep -qx 'proxy-upstream|geosite:openai,domain:chatgpt.com,ip:198.51.100.0/24,domain:api.openai.com,ip:2001:db8::/32' "$ROUTES_FILE" \
  || fail 'route matchers were not appended to the existing rule'

remove_route_matcher 'proxy-upstream' 'domain:chatgpt.com'
grep -qx 'proxy-upstream|geosite:openai,ip:198.51.100.0/24,domain:api.openai.com,ip:2001:db8::/32' "$ROUTES_FILE" \
  || fail 'one route matcher was not removed independently'

set_route_record 'proxy-upstream' 'netflix'
[[ "$(grep -c '^proxy-upstream|' "$ROUTES_FILE")" == '1' ]] \
  || fail 'proxy route was duplicated instead of replaced'
grep -qx 'proxy-upstream|geosite:netflix' "$ROUTES_FILE" \
  || fail 'proxy route replacement has incorrect matchers'

move_route_record 'proxy-upstream' 'direct'
grep -qx 'direct|geosite:netflix' "$ROUTES_FILE" \
  || fail 'route outbound was not changed'
if grep -q '^proxy-upstream|' "$ROUTES_FILE"; then
  fail 'old route outbound remained after editing'
fi

set_route_record 'block' 'domain:ads.example.com'
if move_route_record 'direct' 'block'; then
  fail 'route move overwrote an existing destination rule'
else
  move_status=$?
  [[ "$move_status" == '2' ]] || fail 'existing destination rule returned an unexpected status'
fi

set_route_record 'direct-v4' 'domain:v4only.com,ip:198.51.100.0/24'
grep -qx 'direct-v4|domain:v4only.com,ip:198.51.100.0/24' "$ROUTES_FILE" \
  || fail 'direct-v4 route was not stored'

move_route_record 'direct-v4' 'direct-v6'
grep -qx 'direct-v6|domain:v4only.com,ip:198.51.100.0/24' "$ROUTES_FILE" \
  || fail 'direct-v4 route was not moved to direct-v6'

remove_route_record 'direct-v6'

printf 'All managed-state tests passed.\n'
