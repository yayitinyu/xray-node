#!/usr/bin/env bash

set -Eeuo pipefail
umask 077

readonly PROGRAM_NAME="${0##*/}"
readonly STATE_DIR="${XRAY_NODE_STATE_DIR:-/etc/xray-node}"
readonly STATE_FILE="${STATE_DIR}/state.env"
readonly WARP_DIR="${STATE_DIR}/warp"
readonly BACKUP_DIR="${STATE_DIR}/backups"
readonly CONFIG_DIR="${XRAY_CONFIG_DIR:-/usr/local/etc/xray}"
readonly CONFIG_FILE="${CONFIG_DIR}/config.json"
readonly ASSET_DIR="${XRAY_ASSET_DIR:-/usr/local/share/xray}"
readonly XRAY_BIN="${XRAY_BIN:-/usr/local/bin/xray}"
readonly WGCF_BIN="${WGCF_BIN:-/usr/local/libexec/xray-node/wgcf}"
readonly SERVICE_FILE="${XRAY_SERVICE_FILE:-/etc/systemd/system/xray.service}"
readonly DEFAULT_SNI="www.lovelive-anime.jp"
readonly DEFAULT_PORT="443"

ACTION="install"
ACTION_EXPLICIT=0
NON_INTERACTIVE=0
ACCEPT_WARP_TOS=0
REGENERATE_IDENTITY=0
XRAY_VERSION="latest"
WGCF_VERSION="latest"
PORT=""
SNI=""
SERVER_ADDRESS=""
IP_PREFERENCE=""
WARP_ENABLED=""
WARP_GEOSITES=""
FIREWALL_MODE=""
WORK_DIR=""
XRAY_RELEASE_DIR=""
RESOLVED_XRAY_VERSION=""

log() {
  printf '[%s] %s\n' "$1" "$2"
}

info() {
  log INFO "$*"
}

warn() {
  log WARN "$*" >&2
}

die() {
  log ERROR "$*" >&2
  exit 1
}

cleanup() {
  if [[ -n "${WORK_DIR:-}" && -d "$WORK_DIR" ]]; then
    rm -rf -- "$WORK_DIR"
  fi
}

trap cleanup EXIT

usage() {
  cat <<'EOF'
Usage:
  xray-node.sh [install|configure|update|status|client|versions] [options]

Actions:
  install       Install or upgrade Xray and write the node configuration.
  configure     Rebuild the configuration while preserving the node identity.
  update        Update only Xray Core and geodata.
  status        Show the installed version and service status.
  client        Print the VLESS REALITY client URI.
  versions      List recent Xray Core release versions.

Options:
  --port PORT                 Inbound TCP port (default: 443).
  --sni DOMAIN               REALITY SNI/target (default: www.lovelive-anime.jp).
  --server-address HOST      Public IPv4, IPv6, or DNS name used in the client URI.
  --ip-preference 4|6        Prefer IPv4 or IPv6 for direct and WARP outbounds.
  --warp on|off              Enable or disable the WARP outbound.
  --warp-geosite LIST        Comma/space separated geosite names routed to WARP.
                             Both "google" and "geosite:google" are accepted.
  --accept-warp-tos          Accept Cloudflare WARP Terms non-interactively.
  --xray-version VERSION     "latest" or a release tag such as v26.7.28.
  --wgcf-version VERSION     "latest" or a wgcf release tag.
  --firewall MODE            auto, ufw, firewalld, iptables, or none.
  --regenerate-identity      Generate a new UUID, REALITY key, and short ID.
  --non-interactive          Do not display configuration prompts.
  -h, --help                 Show this help.

Examples:
  sudo bash xray-node.sh
  sudo bash xray-node.sh install --warp on --warp-geosite google,netflix \
    --accept-warp-tos --ip-preference 4 --non-interactive
  sudo bash xray-node.sh update --xray-version v26.7.28
EOF
}

need_value() {
  [[ $# -ge 2 && -n "$2" ]] || die "$1 requires a value"
}

parse_args() {
  while [[ $# -gt 0 ]]; do
    case "$1" in
      install|configure|update|status|client|versions)
        (( ACTION_EXPLICIT == 0 )) || die "only one action may be specified"
        ACTION="$1"
        ACTION_EXPLICIT=1
        ;;
      --port)
        need_value "$@"
        PORT="$2"
        shift
        ;;
      --sni)
        need_value "$@"
        SNI="$2"
        shift
        ;;
      --server-address)
        need_value "$@"
        SERVER_ADDRESS="$2"
        shift
        ;;
      --ip-preference)
        need_value "$@"
        IP_PREFERENCE="$2"
        shift
        ;;
      --warp)
        need_value "$@"
        WARP_ENABLED="${2,,}"
        shift
        ;;
      --warp-geosite)
        need_value "$@"
        WARP_GEOSITES="$2"
        shift
        ;;
      --accept-warp-tos)
        ACCEPT_WARP_TOS=1
        ;;
      --xray-version)
        need_value "$@"
        XRAY_VERSION="$2"
        shift
        ;;
      --wgcf-version)
        need_value "$@"
        WGCF_VERSION="$2"
        shift
        ;;
      --firewall)
        need_value "$@"
        FIREWALL_MODE="${2,,}"
        shift
        ;;
      --regenerate-identity)
        REGENERATE_IDENTITY=1
        ;;
      --non-interactive)
        NON_INTERACTIVE=1
        ;;
      -h|--help)
        usage
        exit 0
        ;;
      *)
        die "unknown argument: $1"
        ;;
    esac
    shift
  done
}

require_root() {
  [[ "$(id -u)" -eq 0 ]] || die "run this action as root (for example: sudo bash $PROGRAM_NAME)"
}

require_linux_systemd() {
  [[ "$(uname -s)" == "Linux" ]] || die "only Linux is supported"
  command -v systemctl >/dev/null 2>&1 || die "systemd is required"
}

make_work_dir() {
  [[ -n "$WORK_DIR" ]] && return
  WORK_DIR="$(mktemp -d -t xray-node.XXXXXXXX)"
}

acquire_lock() {
  command -v flock >/dev/null 2>&1 || return 0
  exec 9>/run/lock/xray-node.lock
  flock -n 9 || die "another xray-node operation is running"
}

install_dependencies() {
  local missing=()
  local command_name
  for command_name in curl unzip openssl sha256sum; do
    command -v "$command_name" >/dev/null 2>&1 || missing+=("$command_name")
  done
  (( ${#missing[@]} == 0 )) && return

  info "Installing required packages: ${missing[*]}"
  if command -v apt-get >/dev/null 2>&1; then
    apt-get update
    DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
      ca-certificates curl unzip openssl
  elif command -v dnf >/dev/null 2>&1; then
    dnf install -y ca-certificates curl unzip openssl
  elif command -v yum >/dev/null 2>&1; then
    yum install -y ca-certificates curl unzip openssl
  elif command -v zypper >/dev/null 2>&1; then
    zypper --non-interactive install ca-certificates curl unzip openssl
  elif command -v pacman >/dev/null 2>&1; then
    pacman -Sy --noconfirm ca-certificates curl unzip openssl
  else
    die "unsupported package manager; install curl, unzip, openssl, and sha256sum manually"
  fi

  for command_name in curl unzip openssl sha256sum; do
    command -v "$command_name" >/dev/null 2>&1 || die "required command is still missing: $command_name"
  done
}

curl_download() {
  local url="$1"
  local output="$2"
  local attempt
  for attempt in 1 2 3 4; do
    if curl --fail --location --silent --show-error \
      --connect-timeout 10 --max-time 300 \
      -H 'Accept: application/vnd.github+json' -H 'User-Agent: xray-node-installer' \
      --output "$output" "$url"; then
      return 0
    fi
    rm -f -- "$output"
    if (( attempt < 4 )); then
      warn "download failed; retrying (${attempt}/4)"
      sleep $((attempt * 2))
    fi
  done
  return 1
}

github_json() {
  local url="$1"
  make_work_dir
  local response="${WORK_DIR}/github-${RANDOM}-${RANDOM}.json"
  curl_download "$url" "$response"
  cat "$response"
}

latest_release_tag() {
  local repository="$1"
  local tag
  tag="$(github_json "https://api.github.com/repos/${repository}/releases/latest" \
    | tr ',' '\n' \
    | sed -nE 's/^[[:space:]]*"tag_name":[[:space:]]*"([^"]+)".*/\1/p' \
    | head -n 1)"
  [[ -n "$tag" ]] || die "could not determine the latest ${repository} release"
  printf '%s\n' "$tag"
}

normalize_version() {
  local requested="$1"
  local repository="$2"
  if [[ "${requested,,}" == "latest" ]]; then
    latest_release_tag "$repository"
    return
  fi
  [[ "$requested" =~ ^v?[0-9]+(\.[0-9]+){1,3}(-[0-9A-Za-z.-]+)?$ ]] \
    || die "invalid release version: $requested"
  [[ "$requested" == v* ]] || requested="v${requested}"
  printf '%s\n' "$requested"
}

xray_arch() {
  case "$(uname -m)" in
    x86_64|amd64) printf '64\n' ;;
    i386|i486|i586|i686) printf '32\n' ;;
    aarch64|arm64) printf 'arm64-v8a\n' ;;
    armv7l|armv7) printf 'arm32-v7a\n' ;;
    armv6l) printf 'arm32-v6\n' ;;
    armv5tel) printf 'arm32-v5\n' ;;
    mips) printf 'mips32\n' ;;
    mipsle) printf 'mips32le\n' ;;
    mips64) printf 'mips64\n' ;;
    mips64le) printf 'mips64le\n' ;;
    ppc64) printf 'ppc64\n' ;;
    ppc64le) printf 'ppc64le\n' ;;
    riscv64) printf 'riscv64\n' ;;
    s390x) printf 's390x\n' ;;
    *) die "unsupported CPU architecture: $(uname -m)" ;;
  esac
}

wgcf_arch() {
  case "$(uname -m)" in
    x86_64|amd64) printf 'amd64\n' ;;
    i386|i486|i586|i686) printf '386\n' ;;
    aarch64|arm64) printf 'arm64\n' ;;
    armv7l|armv7) printf 'armv7\n' ;;
    armv6l) printf 'armv6\n' ;;
    armv5tel) printf 'armv5\n' ;;
    s390x) printf 's390x\n' ;;
    *) die "wgcf has no supported binary for CPU architecture: $(uname -m)" ;;
  esac
}

download_xray_release() {
  make_work_dir
  RESOLVED_XRAY_VERSION="$(normalize_version "$XRAY_VERSION" 'XTLS/Xray-core')"
  local architecture archive_name base_url archive digest expected actual
  architecture="$(xray_arch)"
  archive_name="Xray-linux-${architecture}.zip"
  base_url="https://github.com/XTLS/Xray-core/releases/download/${RESOLVED_XRAY_VERSION}"
  archive="${WORK_DIR}/${archive_name}"
  digest="${archive}.dgst"

  info "Downloading Xray Core ${RESOLVED_XRAY_VERSION} (${architecture})"
  curl_download "${base_url}/${archive_name}" "$archive"
  curl_download "${base_url}/${archive_name}.dgst" "$digest"
  expected="$(awk -F'= ' '$1 == "SHA2-256" {gsub(/\r/, "", $2); print $2; exit}' "$digest")"
  actual="$(sha256sum "$archive" | awk '{print $1}')"
  [[ -n "$expected" && "$actual" == "$expected" ]] || die "Xray archive SHA-256 verification failed"

  XRAY_RELEASE_DIR="${WORK_DIR}/xray-release"
  mkdir -p "$XRAY_RELEASE_DIR"
  unzip -q "$archive" -d "$XRAY_RELEASE_DIR"
  [[ -f "${XRAY_RELEASE_DIR}/xray" ]] || die "the Xray release does not contain the Xray binary"
  chmod 0755 "${XRAY_RELEASE_DIR}/xray"
  [[ -f "${XRAY_RELEASE_DIR}/geoip.dat" && -f "${XRAY_RELEASE_DIR}/geosite.dat" ]] \
    || die "the Xray release is missing geodata"
}

download_wgcf() {
  make_work_dir
  local version version_number architecture asset base_url binary checksums expected actual
  version="$(normalize_version "$WGCF_VERSION" 'ViRb3/wgcf')"
  version_number="${version#v}"
  architecture="$(wgcf_arch)"
  asset="wgcf_${version_number}_linux_${architecture}"
  base_url="https://github.com/ViRb3/wgcf/releases/download/${version}"
  binary="${WORK_DIR}/${asset}"
  checksums="${WORK_DIR}/wgcf-checksums.txt"

  info "Downloading wgcf ${version} (${architecture})"
  curl_download "${base_url}/${asset}" "$binary"
  curl_download "${base_url}/checksums.txt" "$checksums"
  expected="$(awk -v name="$asset" '$2 == name {print $1; exit}' "$checksums")"
  actual="$(sha256sum "$binary" | awk '{print $1}')"
  [[ -n "$expected" && "$actual" == "$expected" ]] || die "wgcf binary SHA-256 verification failed"

  install -d -m 0755 "$(dirname "$WGCF_BIN")"
  install -m 0755 "$binary" "$WGCF_BIN"
}

load_state() {
  SAVED_PORT=""
  SAVED_SNI=""
  SAVED_SERVER_ADDRESS=""
  SAVED_IP_PREFERENCE=""
  SAVED_WARP_ENABLED=""
  SAVED_WARP_GEOSITES=""
  SAVED_FIREWALL_MODE=""
  SAVED_UUID=""
  SAVED_REALITY_PRIVATE_KEY=""
  SAVED_REALITY_PUBLIC_KEY=""
  SAVED_SHORT_ID=""

  [[ -f "$STATE_FILE" ]] || return 0
  local owner mode
  owner="$(stat -c '%u' "$STATE_FILE")"
  mode="$(stat -c '%a' "$STATE_FILE")"
  [[ "$owner" == "0" ]] || die "refusing to load state not owned by root: $STATE_FILE"
  (( (8#$mode & 0077) == 0 )) || die "state file must not be accessible by non-root users: $STATE_FILE"
  # The file is written by save_state with shell-escaped values and is root-only.
  # shellcheck source=/dev/null
  source "$STATE_FILE"
}

save_state() {
  install -d -m 0700 "$STATE_DIR"
  local temporary="${STATE_FILE}.new"
  {
    printf 'SAVED_PORT=%q\n' "$PORT"
    printf 'SAVED_SNI=%q\n' "$SNI"
    printf 'SAVED_SERVER_ADDRESS=%q\n' "$SERVER_ADDRESS"
    printf 'SAVED_IP_PREFERENCE=%q\n' "$IP_PREFERENCE"
    printf 'SAVED_WARP_ENABLED=%q\n' "$WARP_ENABLED"
    printf 'SAVED_WARP_GEOSITES=%q\n' "$WARP_GEOSITES"
    printf 'SAVED_FIREWALL_MODE=%q\n' "$FIREWALL_MODE"
    printf 'SAVED_UUID=%q\n' "$SAVED_UUID"
    printf 'SAVED_REALITY_PRIVATE_KEY=%q\n' "$SAVED_REALITY_PRIVATE_KEY"
    printf 'SAVED_REALITY_PUBLIC_KEY=%q\n' "$SAVED_REALITY_PUBLIC_KEY"
    printf 'SAVED_SHORT_ID=%q\n' "$SAVED_SHORT_ID"
  } >"$temporary"
  chmod 0600 "$temporary"
  mv -f "$temporary" "$STATE_FILE"
}

prompt_value() {
  local variable_name="$1"
  local message="$2"
  local default_value="$3"
  local value
  read -r -p "${message} [${default_value}]: " value
  printf -v "$variable_name" '%s' "${value:-$default_value}"
}

prompt_yes_no() {
  local variable_name="$1"
  local message="$2"
  local default_value="$3"
  local suffix='[y/N]'
  [[ "$default_value" == "on" ]] && suffix='[Y/n]'
  local value
  read -r -p "${message} ${suffix}: " value
  value="${value,,}"
  if [[ -z "$value" ]]; then
    printf -v "$variable_name" '%s' "$default_value"
  elif [[ "$value" == "y" || "$value" == "yes" ]]; then
    printf -v "$variable_name" '%s' 'on'
  elif [[ "$value" == "n" || "$value" == "no" ]]; then
    printf -v "$variable_name" '%s' 'off'
  else
    die "please answer yes or no"
  fi
}

interactive_action_menu() {
  (( NON_INTERACTIVE == 0 && ACTION_EXPLICIT == 0 )) || return 0
  [[ -t 0 ]] || return 0
  cat <<'EOF'

Xray node manager
  1) Install or reconfigure
  2) Update Xray Core
  3) Show status
  4) Print client URI
  5) List recent Xray versions
EOF
  local choice
  read -r -p 'Select [1]: ' choice
  case "${choice:-1}" in
    1) ACTION='install' ;;
    2) ACTION='update' ;;
    3) ACTION='status' ;;
    4) ACTION='client' ;;
    5) ACTION='versions' ;;
    *) die "invalid menu selection" ;;
  esac
}

apply_defaults_and_prompt() {
  PORT="${PORT:-${SAVED_PORT:-$DEFAULT_PORT}}"
  SNI="${SNI:-${SAVED_SNI:-$DEFAULT_SNI}}"
  SERVER_ADDRESS="${SERVER_ADDRESS:-${SAVED_SERVER_ADDRESS:-}}"
  IP_PREFERENCE="${IP_PREFERENCE:-${SAVED_IP_PREFERENCE:-4}}"
  WARP_ENABLED="${WARP_ENABLED:-${SAVED_WARP_ENABLED:-off}}"
  WARP_GEOSITES="${WARP_GEOSITES:-${SAVED_WARP_GEOSITES:-geosite:google}}"
  FIREWALL_MODE="${FIREWALL_MODE:-${SAVED_FIREWALL_MODE:-auto}}"

  (( NON_INTERACTIVE == 0 )) || return 0
  [[ -t 0 ]] || return 0
  prompt_value PORT 'Inbound TCP port' "$PORT"
  prompt_value SNI 'REALITY SNI domain' "$SNI"
  prompt_value IP_PREFERENCE 'IP preference (4 or 6)' "$IP_PREFERENCE"
  prompt_yes_no WARP_ENABLED 'Enable WARP outbound?' "$WARP_ENABLED"
  if [[ "$WARP_ENABLED" == "on" ]]; then
    prompt_value WARP_GEOSITES 'Geosite names routed through WARP (comma separated)' "$WARP_GEOSITES"
  fi
  prompt_value FIREWALL_MODE 'Firewall mode (auto/ufw/firewalld/iptables/none)' "$FIREWALL_MODE"
  prompt_value XRAY_VERSION 'Xray Core version (latest or vX.Y.Z)' "$XRAY_VERSION"
  prompt_value SERVER_ADDRESS 'Public server IP/domain for client URI (empty = auto detect)' "$SERVER_ADDRESS"
}

validate_port() {
  [[ "$1" =~ ^[0-9]+$ ]] && (( 10#$1 >= 1 && 10#$1 <= 65535 ))
}

validate_hostname() {
  local hostname="${1%.}"
  (( ${#hostname} >= 1 && ${#hostname} <= 253 )) || return 1
  [[ "$hostname" =~ ^[A-Za-z0-9]([A-Za-z0-9.-]*[A-Za-z0-9])?$ ]] || return 1
  [[ "$hostname" == *.* ]] || return 1
  [[ "$hostname" != *..* ]] || return 1
  local label
  IFS='.' read -r -a labels <<<"$hostname"
  for label in "${labels[@]}"; do
    (( ${#label} <= 63 )) || return 1
    [[ "$label" != -* && "$label" != *- ]] || return 1
  done
}

validate_server_address() {
  local value="$1"
  [[ -n "$value" && "$value" != *'/'* && "$value" != *' '* && "$value" != *'['* && "$value" != *']'* ]]
  [[ "$value" =~ ^[0-9A-Fa-f:.]+$ || "$value" =~ ^[A-Za-z0-9]([A-Za-z0-9.-]*[A-Za-z0-9])?$ ]]
}

normalize_geosites() {
  local raw="$1"
  raw="${raw//$'\r'/ }"
  raw="${raw//$'\n'/ }"
  raw="${raw//,/ }"
  local token normalized result="" existing
  for token in $raw; do
    token="${token,,}"
    [[ "$token" == geosite:* ]] || token="geosite:${token}"
    normalized="${token#geosite:}"
    [[ "$normalized" =~ ^[a-z0-9][a-z0-9._@!-]*$ ]] \
      || die "invalid geosite name: $token"
    existing=0
    case ",${result}," in
      *",${token},"*) existing=1 ;;
    esac
    (( existing == 1 )) && continue
    result="${result:+${result},}${token}"
  done
  [[ -n "$result" ]] || die "at least one geosite is required when WARP is enabled"
  printf '%s\n' "$result"
}

validate_settings() {
  validate_port "$PORT" || die "port must be an integer from 1 to 65535"
  validate_hostname "$SNI" || die "SNI must be a valid DNS hostname (use punycode for IDNs)"
  [[ "$IP_PREFERENCE" == "4" || "$IP_PREFERENCE" == "6" ]] \
    || die "IP preference must be 4 or 6"
  [[ "$WARP_ENABLED" == "on" || "$WARP_ENABLED" == "off" ]] \
    || die "--warp must be on or off"
  [[ "$FIREWALL_MODE" =~ ^(auto|ufw|firewalld|iptables|none)$ ]] \
    || die "invalid firewall mode: $FIREWALL_MODE"
  if [[ "$WARP_ENABLED" == "on" ]]; then
    WARP_GEOSITES="$(normalize_geosites "$WARP_GEOSITES")"
  fi
  if [[ -n "$SERVER_ADDRESS" ]]; then
    validate_server_address "$SERVER_ADDRESS" || die "invalid server address: $SERVER_ADDRESS"
  fi
}

detect_public_address() {
  local families=('4' '6')
  [[ "$IP_PREFERENCE" == "6" ]] && families=('6' '4')
  local family value
  for family in "${families[@]}"; do
    value="$(curl -"$family" --fail --silent --show-error --max-time 8 https://api64.ipify.org 2>/dev/null || true)"
    value="${value//$'\r'/}"
    value="${value//$'\n'/}"
    if validate_server_address "$value"; then
      SERVER_ADDRESS="$value"
      return 0
    fi
  done
  warn "could not auto-detect a public address; the client URI will use SERVER_IP"
  SERVER_ADDRESS='SERVER_IP'
}

direct_strategy() {
  if [[ "$IP_PREFERENCE" == "6" ]]; then
    printf 'UseIPv6v4\n'
  else
    printf 'UseIPv4v6\n'
  fi
}

warp_strategy() {
  if [[ "$IP_PREFERENCE" == "6" ]]; then
    printf 'ForceIPv6v4\n'
  else
    printf 'ForceIPv4v6\n'
  fi
}

create_service_user() {
  if ! getent group xray >/dev/null 2>&1; then
    groupadd --system xray
  fi
  if ! id xray >/dev/null 2>&1; then
    local nologin_shell
    nologin_shell="$(command -v nologin || true)"
    [[ -n "$nologin_shell" ]] || nologin_shell='/bin/false'
    useradd --system --gid xray --home-dir /nonexistent --shell "$nologin_shell" xray
  elif ! id -nG xray | tr ' ' '\n' | grep -qx 'xray'; then
    usermod --append --groups xray xray
  fi
}

generate_identity() {
  local xray_command="$1"
  if (( REGENERATE_IDENTITY == 0 )) \
    && [[ -n "$SAVED_UUID" && -n "$SAVED_REALITY_PRIVATE_KEY" \
      && -n "$SAVED_REALITY_PUBLIC_KEY" && -n "$SAVED_SHORT_ID" ]]; then
    return 0
  fi

  local key_output
  SAVED_UUID="$("$xray_command" uuid | head -n 1 | tr -d '\r')"
  key_output="$("$xray_command" x25519)"
  SAVED_REALITY_PRIVATE_KEY="$(awk -F': ' '$1 == "PrivateKey" {print $2; exit}' <<<"$key_output" | tr -d '\r')"
  SAVED_REALITY_PUBLIC_KEY="$(awk -F': ' '$1 == "Password (PublicKey)" || $1 == "PublicKey" {print $2; exit}' <<<"$key_output" | tr -d '\r')"
  SAVED_SHORT_ID="$(openssl rand -hex 8)"
  [[ "$SAVED_UUID" =~ ^[0-9a-fA-F-]{36}$ ]] || die "failed to generate a VLESS UUID"
  [[ -n "$SAVED_REALITY_PRIVATE_KEY" && -n "$SAVED_REALITY_PUBLIC_KEY" ]] \
    || die "failed to generate the REALITY key pair"
  [[ "$SAVED_SHORT_ID" =~ ^[0-9a-f]{16}$ ]] || die "failed to generate a REALITY short ID"
}

ensure_warp_tos() {
  [[ "$WARP_ENABLED" == "on" ]] || return 0
  [[ -f "${WARP_DIR}/wgcf-profile.conf" || -f "${WARP_DIR}/wgcf-account.toml" ]] && return 0
  (( ACCEPT_WARP_TOS == 1 )) && return 0
  if (( NON_INTERACTIVE == 0 )) && [[ -t 0 ]]; then
    printf '\nCloudflare WARP Terms: https://www.cloudflare.com/application/terms/\n'
    local answer
    read -r -p 'Registering WARP requires accepting these terms. Accept? [y/N]: ' answer
    [[ "${answer,,}" == "y" || "${answer,,}" == "yes" ]] \
      || die "WARP Terms were not accepted"
    ACCEPT_WARP_TOS=1
    return 0
  fi
  die "new WARP registration requires --accept-warp-tos"
}

prepare_warp_profile() {
  [[ "$WARP_ENABLED" == "on" ]] || return 0
  ensure_warp_tos
  install -d -m 0700 "$WARP_DIR"
  if [[ -s "${WARP_DIR}/wgcf-profile.conf" ]]; then
    info "Reusing the existing WARP profile"
    return 0
  fi

  [[ -x "$WGCF_BIN" ]] || download_wgcf
  (
    cd "$WARP_DIR"
    if [[ ! -s "${WARP_DIR}/wgcf-account.toml" ]]; then
      info "Registering a Cloudflare WARP device"
      "$WGCF_BIN" --config "${WARP_DIR}/wgcf-account.toml" register --accept-tos
    else
      info "Generating a WARP profile from the existing account"
    fi
    "$WGCF_BIN" --config "${WARP_DIR}/wgcf-account.toml" generate \
      --profile "${WARP_DIR}/wgcf-profile.conf"
  )
  chmod 0600 "${WARP_DIR}/wgcf-account.toml" "${WARP_DIR}/wgcf-profile.conf"
}

profile_value() {
  local key="$1"
  local profile="$2"
  awk -F'=' -v wanted="$key" '
    {
      key=$1
      gsub(/^[[:space:]]+|[[:space:]]+$/, "", key)
      if (key == wanted) {
        value=substr($0, index($0, "=") + 1)
        gsub(/^[[:space:]]+|[[:space:]]+$/, "", value)
        print value
        exit
      }
    }
  ' "$profile"
}

json_geosite_array() {
  local csv="$1"
  local token first=1
  IFS=',' read -r -a tokens <<<"$csv"
  printf '['
  for token in "${tokens[@]}"; do
    (( first == 1 )) || printf ','
    printf '"%s"' "$token"
    first=0
  done
  printf ']'
}

json_warp_outbound() {
  local profile="${WARP_DIR}/wgcf-profile.conf"
  local private_key public_key endpoint address_line address address_json='' first=1
  private_key="$(profile_value PrivateKey "$profile")"
  public_key="$(profile_value PublicKey "$profile")"
  endpoint="$(profile_value Endpoint "$profile")"
  address_line="$(profile_value Address "$profile")"
  [[ -n "$private_key" && -n "$public_key" && -n "$endpoint" && -n "$address_line" ]] \
    || die "the WARP profile is incomplete"
  [[ "$private_key" =~ ^[A-Za-z0-9+/=_-]+$ && "$public_key" =~ ^[A-Za-z0-9+/=_-]+$ ]] \
    || die "the WARP profile contains invalid keys"
  [[ "$endpoint" =~ ^([A-Za-z0-9.-]+|\[[0-9A-Fa-f:]+\]):[0-9]+$ ]] \
    || die "invalid WARP endpoint"

  IFS=',' read -r -a addresses <<<"$address_line"
  for address in "${addresses[@]}"; do
    address="${address//[[:space:]]/}"
    [[ "$address" =~ ^[0-9A-Fa-f:./]+$ ]] || die "invalid WARP address: $address"
    (( first == 1 )) || address_json+=','
    address_json+="\"${address}\""
    first=0
  done

  cat <<EOF
,
    {
      "tag": "warp",
      "protocol": "wireguard",
      "settings": {
        "secretKey": "${private_key}",
        "address": [${address_json}],
        "peers": [
          {
            "publicKey": "${public_key}",
            "endpoint": "${endpoint}",
            "allowedIPs": ["0.0.0.0/0", "::/0"]
          }
        ],
        "mtu": 1280,
        "noKernelTun": true,
        "domainStrategy": "$(warp_strategy)"
      }
    }
EOF
}

write_config() {
  local output="$1"
  local warp_outbound='' warp_rule=''
  if [[ "$WARP_ENABLED" == "on" ]]; then
    warp_outbound="$(json_warp_outbound)"
    warp_rule="$(cat <<EOF
      {
        "type": "field",
        "domain": $(json_geosite_array "$WARP_GEOSITES"),
        "outboundTag": "warp",
        "ruleTag": "geosite-to-warp"
      },
EOF
)"
  fi

  cat >"$output" <<EOF
{
  "log": {
    "loglevel": "warning"
  },
  "inbounds": [
    {
      "tag": "vless-reality-in",
      "listen": "::",
      "port": ${PORT},
      "protocol": "vless",
      "settings": {
        "clients": [
          {
            "id": "${SAVED_UUID}",
            "flow": "xtls-rprx-vision"
          }
        ],
        "decryption": "none"
      },
      "streamSettings": {
        "network": "tcp",
        "security": "reality",
        "realitySettings": {
          "show": false,
          "dest": "${SNI}:443",
          "xver": 0,
          "serverNames": ["${SNI}"],
          "privateKey": "${SAVED_REALITY_PRIVATE_KEY}",
          "shortIds": ["${SAVED_SHORT_ID}"],
          "limitFallbackUpload": {
            "afterBytes": 10485760,
            "bytesPerSec": 1048576,
            "burstBytesPerSec": 5242880
          },
          "limitFallbackDownload": {
            "afterBytes": 10485760,
            "bytesPerSec": 1048576,
            "burstBytesPerSec": 5242880
          }
        }
      },
      "sniffing": {
        "enabled": true,
        "destOverride": ["http", "tls", "quic"],
        "routeOnly": true
      }
    }
  ],
  "outbounds": [
    {
      "tag": "direct",
      "protocol": "freedom",
      "settings": {
        "targetStrategy": "$(direct_strategy)"
      }
    }${warp_outbound},
    {
      "tag": "block",
      "protocol": "blackhole",
      "settings": {}
    }
  ],
  "routing": {
    "domainStrategy": "IPIfNonMatch",
    "rules": [
${warp_rule}      {
        "type": "field",
        "ip": ["geoip:private"],
        "outboundTag": "block",
        "ruleTag": "block-private-addresses"
      }
    ]
  }
}
EOF
  chmod 0600 "$output"
}

validate_config() {
  local xray_command="$1"
  local config="$2"
  local asset_path="$3"
  info "Validating the Xray configuration"
  XRAY_LOCATION_ASSET="$asset_path" "$xray_command" run -test -config "$config"
}

write_service_file() {
  local output="$1"
  cat >"$output" <<EOF
[Unit]
Description=Xray Service
Documentation=https://github.com/XTLS/Xray-core
After=network-online.target nss-lookup.target
Wants=network-online.target

[Service]
Type=simple
User=xray
Group=xray
AmbientCapabilities=CAP_NET_BIND_SERVICE
CapabilityBoundingSet=CAP_NET_BIND_SERVICE
NoNewPrivileges=true
ExecStart=${XRAY_BIN} run -config ${CONFIG_FILE}
Restart=on-failure
RestartSec=3s
LimitNOFILE=1048576
PrivateTmp=true
ProtectHome=true
ProtectSystem=full

[Install]
WantedBy=multi-user.target
EOF
  chmod 0600 "$output"
}

snapshot_existing_installation() {
  install -d -m 0700 "$BACKUP_DIR"
  local snapshot
  snapshot="${BACKUP_DIR}/$(date -u +%Y%m%dT%H%M%SZ)"
  local suffix=0
  while [[ -e "$snapshot" ]]; do
    ((suffix += 1))
    snapshot="${BACKUP_DIR}/$(date -u +%Y%m%dT%H%M%SZ)-${suffix}"
  done
  install -d -m 0700 "$snapshot"
  [[ -f "$XRAY_BIN" ]] && cp -a "$XRAY_BIN" "${snapshot}/xray"
  [[ -f "$CONFIG_FILE" ]] && cp -a "$CONFIG_FILE" "${snapshot}/config.json"
  [[ -f "${ASSET_DIR}/geoip.dat" ]] && cp -a "${ASSET_DIR}/geoip.dat" "${snapshot}/geoip.dat"
  [[ -f "${ASSET_DIR}/geosite.dat" ]] && cp -a "${ASSET_DIR}/geosite.dat" "${snapshot}/geosite.dat"
  [[ -f "$SERVICE_FILE" ]] && cp -a "$SERVICE_FILE" "${snapshot}/xray.service"
  printf '%s\n' "$snapshot"
}

restore_snapshot() {
  local snapshot="$1"
  warn "Restoring the previous Xray installation from $snapshot"
  [[ -f "${snapshot}/xray" ]] && cp -a "${snapshot}/xray" "$XRAY_BIN"
  [[ -f "${snapshot}/config.json" ]] && cp -a "${snapshot}/config.json" "$CONFIG_FILE"
  [[ -f "${snapshot}/geoip.dat" ]] && cp -a "${snapshot}/geoip.dat" "${ASSET_DIR}/geoip.dat"
  [[ -f "${snapshot}/geosite.dat" ]] && cp -a "${snapshot}/geosite.dat" "${ASSET_DIR}/geosite.dat"
  [[ -f "${snapshot}/xray.service" ]] && cp -a "${snapshot}/xray.service" "$SERVICE_FILE"
  systemctl daemon-reload || true
  systemctl restart xray.service || true
}

atomic_install() {
  local mode="$1"
  local source="$2"
  local target="$3"
  local owner="${4:-}"
  local group="${5:-}"
  local staged="${target}.xray-node-new"
  rm -f -- "$staged"
  if [[ -n "$owner" && -n "$group" ]]; then
    install -m "$mode" -o "$owner" -g "$group" "$source" "$staged" || return 1
  else
    install -m "$mode" "$source" "$staged" || return 1
  fi
  mv -f -- "$staged" "$target" || return 1
}

install_release_files() {
  install -d -m 0755 "$(dirname "$XRAY_BIN")" "$ASSET_DIR" || return 1
  atomic_install 0755 "${XRAY_RELEASE_DIR}/xray" "$XRAY_BIN" || return 1
  atomic_install 0644 "${XRAY_RELEASE_DIR}/geoip.dat" "${ASSET_DIR}/geoip.dat" || return 1
  atomic_install 0644 "${XRAY_RELEASE_DIR}/geosite.dat" "${ASSET_DIR}/geosite.dat" || return 1
}

commit_full_installation() {
  local candidate_config="$1"
  local candidate_service="$2"
  install_release_files || return 1
  install -d -m 0750 -o root -g xray "$CONFIG_DIR" || return 1
  atomic_install 0640 "$candidate_config" "$CONFIG_FILE" root xray || return 1
  atomic_install 0644 "$candidate_service" "$SERVICE_FILE" || return 1
}

commit_configuration() {
  local candidate_config="$1"
  local candidate_service="$2"
  install -d -m 0750 -o root -g xray "$CONFIG_DIR" || return 1
  atomic_install 0640 "$candidate_config" "$CONFIG_FILE" root xray || return 1
  atomic_install 0644 "$candidate_service" "$SERVICE_FILE" || return 1
}

start_service_or_rollback() {
  local snapshot="$1"
  systemctl daemon-reload
  systemctl enable xray.service >/dev/null
  if ! systemctl restart xray.service; then
    systemctl status xray.service --no-pager -l >&2 || true
    restore_snapshot "$snapshot"
    die "Xray failed to start; the previous installation was restored when available"
  fi
  if ! systemctl is-active --quiet xray.service; then
    restore_snapshot "$snapshot"
    die "Xray did not remain active; the previous installation was restored when available"
  fi
}

firewall_ufw() {
  command -v ufw >/dev/null 2>&1 || return 1
  ufw allow "${PORT}/tcp" comment 'xray-node' >/dev/null 2>&1 \
    || ufw allow "${PORT}/tcp" >/dev/null
  if ufw status | grep -qi '^Status: active'; then
    info "Opened TCP ${PORT} in UFW"
  else
    warn "Added the UFW rule, but UFW is inactive; it was not enabled to avoid locking out SSH"
  fi
}

firewall_firewalld() {
  command -v firewall-cmd >/dev/null 2>&1 || return 1
  firewall-cmd --state >/dev/null 2>&1 || return 1
  firewall-cmd --permanent --add-port="${PORT}/tcp" >/dev/null
  firewall-cmd --add-port="${PORT}/tcp" >/dev/null
  info "Opened TCP ${PORT} in firewalld"
}

firewall_iptables() {
  command -v iptables >/dev/null 2>&1 || return 1
  iptables -C INPUT -p tcp --dport "$PORT" -j ACCEPT >/dev/null 2>&1 \
    || iptables -I INPUT 1 -p tcp --dport "$PORT" -j ACCEPT
  if command -v ip6tables >/dev/null 2>&1; then
    ip6tables -C INPUT -p tcp --dport "$PORT" -j ACCEPT >/dev/null 2>&1 \
      || ip6tables -I INPUT 1 -p tcp --dport "$PORT" -j ACCEPT
  fi
  if command -v netfilter-persistent >/dev/null 2>&1; then
    netfilter-persistent save >/dev/null
    info "Opened and persisted TCP ${PORT} in iptables"
  else
    warn "Opened TCP ${PORT} in iptables for this boot; install a persistence service to retain it after reboot"
  fi
}

open_firewall_port() {
  [[ "$FIREWALL_MODE" != "none" ]] || {
    warn "Firewall changes were skipped"
    return 0
  }

  case "$FIREWALL_MODE" in
    ufw) firewall_ufw || die "UFW is not installed" ;;
    firewalld) firewall_firewalld || die "firewalld is not installed or active" ;;
    iptables) firewall_iptables || die "iptables is not installed" ;;
    auto)
      if command -v ufw >/dev/null 2>&1 && ufw status | grep -qi '^Status: active'; then
        firewall_ufw
      elif firewall_firewalld; then
        :
      elif command -v nft >/dev/null 2>&1 && nft list ruleset 2>/dev/null | grep -q 'hook input'; then
        warn "An nftables ruleset is active, but no safe generic input chain was detected; open TCP ${PORT} manually"
      elif command -v ufw >/dev/null 2>&1; then
        firewall_ufw
      elif iptables -S INPUT >/dev/null 2>&1; then
        firewall_iptables
      else
        warn "No supported host firewall was detected; open TCP ${PORT} in the VPS provider firewall if applicable"
      fi
      ;;
  esac
  warn "Cloud-provider security groups cannot be changed locally; verify TCP ${PORT} there as well"
}

url_host() {
  local address="$1"
  if [[ "$address" == *:* ]]; then
    printf '[%s]\n' "$address"
  else
    printf '%s\n' "$address"
  fi
}

client_uri() {
  [[ -f "$STATE_FILE" ]] || die "node state was not found; run install first"
  load_state
  [[ -n "$SAVED_SERVER_ADDRESS" && -n "$SAVED_PORT" && -n "$SAVED_UUID" \
    && -n "$SAVED_SNI" && -n "$SAVED_REALITY_PUBLIC_KEY" && -n "$SAVED_SHORT_ID" ]] \
    || die "node state is incomplete"
  printf 'vless://%s@%s:%s?encryption=none&flow=xtls-rprx-vision&security=reality&sni=%s&fp=chrome&pbk=%s&sid=%s&type=tcp&headerType=none#xray-reality\n' \
    "$SAVED_UUID" "$(url_host "$SAVED_SERVER_ADDRESS")" "$SAVED_PORT" "$SAVED_SNI" \
    "$SAVED_REALITY_PUBLIC_KEY" "$SAVED_SHORT_ID"
}

check_reality_target() {
  local xray_command="$1"
  info "Checking the REALITY target ${SNI}:443"
  if command -v timeout >/dev/null 2>&1; then
    timeout 15 "$xray_command" tls ping "${SNI}:443" >/dev/null 2>&1 \
      || warn "the REALITY target check failed; verify that ${SNI}:443 is reachable from this VPS"
  else
    warn "timeout is unavailable; skipped the REALITY target connectivity check"
  fi
}

run_install() {
  require_root
  require_linux_systemd
  acquire_lock
  install_dependencies
  load_state
  apply_defaults_and_prompt
  validate_settings
  [[ -n "$SERVER_ADDRESS" ]] || detect_public_address
  create_service_user
  download_xray_release
  generate_identity "${XRAY_RELEASE_DIR}/xray"
  prepare_warp_profile
  check_reality_target "${XRAY_RELEASE_DIR}/xray"

  local candidate_config="${WORK_DIR}/config.json"
  local candidate_service="${WORK_DIR}/xray.service"
  write_config "$candidate_config"
  write_service_file "$candidate_service"
  validate_config "${XRAY_RELEASE_DIR}/xray" "$candidate_config" "$XRAY_RELEASE_DIR"

  local snapshot
  snapshot="$(snapshot_existing_installation)"
  if ! commit_full_installation "$candidate_config" "$candidate_service"; then
    restore_snapshot "$snapshot"
    die "failed to install Xray files; the previous installation was restored when available"
  fi
  start_service_or_rollback "$snapshot"
  save_state
  open_firewall_port

  info "Xray ${RESOLVED_XRAY_VERSION} is active on TCP ${PORT}"
  printf '\nClient URI:\n'
  client_uri
}

run_configure() {
  require_root
  require_linux_systemd
  acquire_lock
  install_dependencies
  [[ -x "$XRAY_BIN" ]] || die "Xray is not installed; run the install action first"
  load_state
  apply_defaults_and_prompt
  validate_settings
  [[ -n "$SERVER_ADDRESS" ]] || detect_public_address
  create_service_user
  generate_identity "$XRAY_BIN"
  prepare_warp_profile
  make_work_dir

  local candidate_config="${WORK_DIR}/config.json"
  local candidate_service="${WORK_DIR}/xray.service"
  write_config "$candidate_config"
  write_service_file "$candidate_service"
  validate_config "$XRAY_BIN" "$candidate_config" "$ASSET_DIR"
  local snapshot
  snapshot="$(snapshot_existing_installation)"
  if ! commit_configuration "$candidate_config" "$candidate_service"; then
    restore_snapshot "$snapshot"
    die "failed to install the configuration; the previous configuration was restored when available"
  fi
  start_service_or_rollback "$snapshot"
  save_state
  open_firewall_port
  info "Xray configuration was updated"
  printf '\nClient URI:\n'
  client_uri
}

run_update() {
  require_root
  require_linux_systemd
  acquire_lock
  install_dependencies
  [[ -x "$XRAY_BIN" ]] || die "Xray is not installed; run the install action first"
  download_xray_release
  if [[ -f "$CONFIG_FILE" ]]; then
    validate_config "${XRAY_RELEASE_DIR}/xray" "$CONFIG_FILE" "$XRAY_RELEASE_DIR"
  fi
  local current_version snapshot
  current_version="$($XRAY_BIN version 2>/dev/null | awk 'NR == 1 {print $2}')"
  snapshot="$(snapshot_existing_installation)"
  if ! install_release_files; then
    restore_snapshot "$snapshot"
    die "failed to install the Xray update; the previous version was restored"
  fi
  if systemctl is-enabled --quiet xray.service 2>/dev/null || systemctl is-active --quiet xray.service; then
    start_service_or_rollback "$snapshot"
  fi
  info "Xray Core updated from ${current_version:-unknown} to ${RESOLVED_XRAY_VERSION}"
}

run_status() {
  require_root
  if [[ -x "$XRAY_BIN" ]]; then
    "$XRAY_BIN" version | head -n 1
  else
    printf 'Xray: not installed\n'
  fi
  if command -v systemctl >/dev/null 2>&1; then
    printf 'Service: %s\n' "$(systemctl is-active xray.service 2>/dev/null || true)"
  fi
  if [[ -f "$STATE_FILE" ]]; then
    load_state
    printf 'Port: %s/tcp\nSNI: %s\nIP preference: IPv%s first\nWARP: %s\n' \
      "$SAVED_PORT" "$SAVED_SNI" "$SAVED_IP_PREFERENCE" "$SAVED_WARP_ENABLED"
    [[ "$SAVED_WARP_ENABLED" == "on" ]] && printf 'WARP geosites: %s\n' "$SAVED_WARP_GEOSITES"
  fi
}

run_versions() {
  github_json 'https://api.github.com/repos/XTLS/Xray-core/releases?per_page=12' \
    | tr ',' '\n' \
    | sed -nE 's/^[[:space:]]*"tag_name":[[:space:]]*"([^"]+)".*/\1/p' \
    | head -n 12
}

main() {
  parse_args "$@"
  interactive_action_menu
  case "$ACTION" in
    install) run_install ;;
    configure) run_configure ;;
    update) run_update ;;
    status) run_status ;;
    client) require_root; client_uri ;;
    versions) run_versions ;;
  esac
}

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
  main "$@"
fi
