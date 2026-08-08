#!/usr/bin/env bash

set -Eeuo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck disable=SC1091
source "${ROOT_DIR}/xray-node.sh"

# Keep this test independent from root/systemd while exercising the real loop.
dispatch_action() {
  return 1
}

output="$(printf '7\n0\n' | interactive_main_menu 2>&1)"
render_count="$(grep -c 'Xray 节点管理' <<<"$output")"

if [[ "$render_count" != '2' ]]; then
  printf 'FAIL: menu rendered %s times instead of returning after the action\n' "$render_count" >&2
  exit 1
fi

grep -q 'operation failed; returning to the main menu' <<<"$output" \
  || { printf 'FAIL: failed action did not return to the main menu\n' >&2; exit 1; }

printf 'Menu-loop test passed.\n'
