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

set_route_record 'proxy-upstream' 'openai,geosite:github'
grep -qx 'proxy-upstream|geosite:openai,geosite:github' "$ROUTES_FILE" \
  || fail 'proxy route was not stored'

set_route_record 'proxy-upstream' 'netflix'
[[ "$(grep -c '^proxy-upstream|' "$ROUTES_FILE")" == '1' ]] \
  || fail 'proxy route was duplicated instead of replaced'
grep -qx 'proxy-upstream|geosite:netflix' "$ROUTES_FILE" \
  || fail 'proxy route replacement has incorrect geosites'

remove_route_record 'proxy-upstream'
if grep -q '^proxy-upstream|' "$ROUTES_FILE"; then
  fail 'proxy route was not removed'
fi

printf 'All managed-state tests passed.\n'
