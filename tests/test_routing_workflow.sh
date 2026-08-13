#!/usr/bin/env bash

set -Eeuo pipefail

TEST_TEMP_DIR="$(mktemp -d -t xray-node-routing-workflow-test.XXXXXXXX)"
trap 'rm -rf -- "$TEST_TEMP_DIR"' EXIT
export XRAY_NODE_STATE_DIR="${TEST_TEMP_DIR}/state"

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck disable=SC1091
source "${ROOT_DIR}/xray-node.sh"

# Git for Windows cannot chmod NTFS directories. Production still uses
# install(1); this shim keeps state-only workflow tests portable on NTFS.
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

mkdir -p "$PROXY_DIR"
: >"$ROUTES_FILE"
WARP_ENABLED='off'

# Config generation/service activation is covered separately. These workflow
# tests focus on interactive state transitions and rollback boundaries.
# shellcheck disable=SC2329 # Invoked indirectly by sourced routing helpers.
apply_manager_change() {
  return 0
}

printf '1\n2\nexample.com\n' | add_routing_rule >/dev/null
grep -qx 'direct|domain:example.com' "$ROUTES_FILE" \
  || fail 'add-rule workflow did not create the selected route'

printf '1\n1\n1\nopenai\n0\n' | edit_routing_rule >/dev/null
grep -qx 'direct|geosite:openai' "$ROUTES_FILE" \
  || fail 'edit-rule workflow did not replace all matchers'

printf '1\n2\n3\n198.51.100.0/24\n0\n' | edit_routing_rule >/dev/null
grep -qx 'direct|geosite:openai,ip:198.51.100.0/24' "$ROUTES_FILE" \
  || fail 'edit-rule workflow did not append a matcher'

printf '1\n3\n1\n0\n' | edit_routing_rule >/dev/null
grep -qx 'direct|ip:198.51.100.0/24' "$ROUTES_FILE" \
  || fail 'edit-rule workflow did not delete one matcher'

printf '1\n4\n2\n' | edit_routing_rule >/dev/null
grep -qx 'block|ip:198.51.100.0/24' "$ROUTES_FILE" \
  || fail 'edit-rule workflow did not change the outbound'

printf '1\ny\n' | delete_routing_rule >/dev/null
[[ ! -s "$ROUTES_FILE" ]] || fail 'delete-rule workflow left a route behind'

# shellcheck disable=SC2329 # Invoked indirectly by sourced routing helpers.
apply_manager_change() {
  return 1
}
if printf '1\n2\nrollback.example.com\n' | add_routing_rule >/dev/null 2>&1; then
  fail 'failed activation was reported as successful'
fi
[[ ! -s "$ROUTES_FILE" ]] || fail 'failed activation did not restore the previous routes'

printf 'Routing-workflow tests passed.\n'
