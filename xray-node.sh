#!/usr/bin/env bash
# shellcheck disable=SC2030,SC2031 # WORK_DIR is intentionally isolated in menu-action subshells.

set -Eeuo pipefail
umask 077

# ==============================================================================
# 1. Global Constants & Defaults
# ==============================================================================
readonly PROGRAM_NAME="${0##*/}"
readonly STATE_DIR="${XRAY_NODE_STATE_DIR:-/etc/xray-node}"
readonly STATE_FILE="${STATE_DIR}/state.env"
readonly WARP_DIR="${STATE_DIR}/warp"
readonly PROXY_DIR="${STATE_DIR}/proxies"
readonly ROUTES_FILE="${STATE_DIR}/routes.conf"
readonly BACKUP_DIR="${STATE_DIR}/backups"
readonly CONFIG_DIR="${XRAY_CONFIG_DIR:-/usr/local/etc/xray}"
readonly CONFIG_FILE="${CONFIG_DIR}/config.json"
readonly ASSET_DIR="${XRAY_ASSET_DIR:-/usr/local/share/xray}"
readonly XRAY_BIN="${XRAY_BIN:-/usr/local/bin/xray}"
readonly WGCF_BIN="${WGCF_BIN:-/usr/local/libexec/xray-node/wgcf}"
readonly SERVICE_FILE="${XRAY_SERVICE_FILE:-/etc/systemd/system/xray.service}"

readonly DEFAULT_SNI="www.lovelive-anime.jp"
readonly DEFAULT_PORT="443"
readonly DEFAULT_NETWORK="tcp"
readonly DEFAULT_XHTTP_PATH="/xhttp"
readonly DEFAULT_XHTTP_MODE="auto"

# ==============================================================================
# 2. Runtime State & Variables
# ==============================================================================
ACTION="install"
ACTION_EXPLICIT=0
NON_INTERACTIVE=0
ACCEPT_WARP_TOS=0
CONFIRM_UNINSTALL=0
REGENERATE_IDENTITY=0
CONFIG_OPTION_EXPLICIT=0
XRAY_VERSION_EXPLICIT=0
XRAY_VERSION="latest"
WGCF_VERSION="latest"

PORT=""
SNI=""
SERVER_ADDRESS=""
IP_PREFERENCE=""
DIRECT_STRATEGY=""
NETWORK=""
XHTTP_PATH=""
XHTTP_MODE=""
WARP_ENABLED=""
WARP_GEOSITES=""
WARP_GEOSITES_EXPLICIT=0
FIREWALL_MODE=""

WORK_DIR=""
XRAY_RELEASE_DIR=""
RESOLVED_XRAY_VERSION=""

# Saved state placeholders
SAVED_PORT=""
SAVED_SNI=""
SAVED_SERVER_ADDRESS=""
SAVED_IP_PREFERENCE=""
SAVED_DIRECT_STRATEGY=""
SAVED_NETWORK=""
SAVED_XHTTP_PATH=""
SAVED_XHTTP_MODE=""
SAVED_WARP_ENABLED=""
SAVED_WARP_GEOSITES=""
SAVED_FIREWALL_MODE=""
SAVED_UUID=""
SAVED_REALITY_PRIVATE_KEY=""
SAVED_REALITY_PUBLIC_KEY=""
SAVED_SHORT_ID=""

# ==============================================================================
# 3. Logging, Cleanup & Error Handling
# ==============================================================================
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
  xray-node.sh [install|configure|update|geodata|warp|routing|proxy|status|client|versions|uninstall] [options]

Actions:
  install       Install or upgrade Xray, including optional WARP setup.
  configure     Edit individual settings while preserving the node identity.
  update        Unified Xray Core version manager (view, upgrade, or switch).
  geodata       Update geoip.dat and geosite.dat from community rulesets.
  warp          Open the independent WARP outbound manager.
  routing       Manage geosite, domain, and IP routing rules (direct-v4/v6/warp/proxy).
  proxy         Import or manage third-party proxy outbounds (VLESS/VMess/Trojan/SS/SOCKS5/HTTP).
  status        Show the installed version and service status.
  client        Print the VLESS REALITY client URI.
  versions      List recent Xray Core release versions.
  uninstall     Stop Xray and remove all files managed by this script.

Options:
  --port PORT                 Inbound TCP port (default: 443).
  --sni DOMAIN               REALITY SNI/target (default: www.lovelive-anime.jp).
  --network tcp|xhttp        Inbound transport network protocol (default: tcp).
  --xhttp-path PATH          Path for XHTTP transport (default: /xhttp).
  --xhttp-mode MODE          Mode for XHTTP (auto, stream-up, stream-one, packet-up).
  --server-address HOST      Public IPv4, IPv6, or DNS name used in the client URI.
  --ip-preference 4|6        Prefer IPv4 or IPv6 globally.
  --direct-strategy STRAT    Direct outbound domainStrategy (UseIPv4, UseIPv6, UseIPv4v6, UseIPv6v4, AsIs).
  --warp on|off              Enable or disable the WARP outbound.
  --warp-geosite LIST        Comma/space separated geosite names routed to WARP.
  --warp-route LIST          Comma/space separated geosite/domain/IP matchers for WARP.
  --accept-warp-tos          Accept Cloudflare WARP Terms non-interactively.
  --xray-version VERSION     "latest" or a release tag such as v26.7.28.
  --wgcf-version VERSION     "latest" or a wgcf release tag.
  --firewall MODE            auto, ufw, firewalld, iptables, or none.
  --regenerate-identity      Generate a new UUID, REALITY key, and short ID.
  --non-interactive          Do not display configuration prompts.
  --yes                      Confirm destructive non-interactive actions.
  -h, --help                 Show this help.

Examples:
  sudo bash xray-node.sh
  sudo bash xray-node.sh install --warp on --warp-route geosite:google,ip:1.1.1.1/32 \
    --accept-warp-tos --ip-preference 4 --non-interactive
  sudo bash xray-node.sh update --xray-version v26.7.28
  sudo bash xray-node.sh geodata
  sudo bash xray-node.sh uninstall --yes --non-interactive
EOF
}

need_value() {
  [[ $# -ge 2 && -n "$2" ]] || die "$1 requires a value"
}

parse_args() {
  while [[ $# -gt 0 ]]; do
    case "$1" in
      install|configure|update|geodata|warp|routing|proxy|status|client|versions|uninstall)
        (( ACTION_EXPLICIT == 0 )) || die "only one action may be specified"
        ACTION="$1"
        ACTION_EXPLICIT=1
        ;;
      --port)
        need_value "$@"
        PORT="$2"
        CONFIG_OPTION_EXPLICIT=1
        shift
        ;;
      --sni)
        need_value "$@"
        SNI="$2"
        CONFIG_OPTION_EXPLICIT=1
        shift
        ;;
      --network)
        need_value "$@"
        NETWORK="${2,,}"
        CONFIG_OPTION_EXPLICIT=1
        shift
        ;;
      --xhttp-path)
        need_value "$@"
        XHTTP_PATH="$2"
        CONFIG_OPTION_EXPLICIT=1
        shift
        ;;
      --xhttp-mode)
        need_value "$@"
        XHTTP_MODE="${2,,}"
        CONFIG_OPTION_EXPLICIT=1
        shift
        ;;
      --server-address)
        need_value "$@"
        SERVER_ADDRESS="$2"
        CONFIG_OPTION_EXPLICIT=1
        shift
        ;;
      --ip-preference)
        need_value "$@"
        IP_PREFERENCE="$2"
        CONFIG_OPTION_EXPLICIT=1
        shift
        ;;
      --direct-strategy|--direct-preference)
        need_value "$@"
        DIRECT_STRATEGY="$2"
        CONFIG_OPTION_EXPLICIT=1
        shift
        ;;
      --warp)
        need_value "$@"
        WARP_ENABLED="${2,,}"
        CONFIG_OPTION_EXPLICIT=1
        shift
        ;;
      --warp-geosite)
        need_value "$@"
        WARP_GEOSITES="$2"
        WARP_GEOSITES_EXPLICIT=1
        CONFIG_OPTION_EXPLICIT=1
        shift
        ;;
      --warp-route)
        need_value "$@"
        WARP_GEOSITES="$2"
        WARP_GEOSITES_EXPLICIT=1
        CONFIG_OPTION_EXPLICIT=1
        shift
        ;;
      --accept-warp-tos)
        ACCEPT_WARP_TOS=1
        ;;
      --xray-version)
        need_value "$@"
        XRAY_VERSION="$2"
        XRAY_VERSION_EXPLICIT=1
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
        CONFIG_OPTION_EXPLICIT=1
        shift
        ;;
      --regenerate-identity)
        REGENERATE_IDENTITY=1
        CONFIG_OPTION_EXPLICIT=1
        ;;
      --non-interactive)
        NON_INTERACTIVE=1
        ;;
      --yes)
        CONFIRM_UNINSTALL=1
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

# ==============================================================================
# 4. System & Dependency Requirements
# ==============================================================================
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
  for command_name in curl unzip openssl sha256sum jq; do
    command -v "$command_name" >/dev/null 2>&1 || missing+=("$command_name")
  done
  (( ${#missing[@]} == 0 )) && return

  info "Installing required packages: ${missing[*]}"
  if command -v apt-get >/dev/null 2>&1; then
    apt-get update
    DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
      ca-certificates curl unzip openssl jq
  elif command -v dnf >/dev/null 2>&1; then
    dnf install -y ca-certificates curl unzip openssl jq
  elif command -v yum >/dev/null 2>&1; then
    yum install -y ca-certificates curl unzip openssl jq
  elif command -v zypper >/dev/null 2>&1; then
    zypper --non-interactive install ca-certificates curl unzip openssl jq
  elif command -v pacman >/dev/null 2>&1; then
    pacman -Sy --noconfirm ca-certificates curl unzip openssl jq
  else
    die "unsupported package manager; install curl, unzip, openssl, jq, and sha256sum manually"
  fi

  for command_name in curl unzip openssl sha256sum jq; do
    command -v "$command_name" >/dev/null 2>&1 || die "required command is still missing: $command_name"
  done
}

# ==============================================================================
# 5. Remote Downloads & Version Resolution
# ==============================================================================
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

download_geofiles() {
  local target_dir="$1"
  mkdir -p "$target_dir"
  local base_url="https://github.com/LoyalSoldier/v2ray-rules-dat/releases/latest/download"
  local geoip="${target_dir}/geoip.dat"
  local geoip_sha="${target_dir}/geoip.dat.sha256sum"
  local geosite="${target_dir}/geosite.dat"
  local geosite_sha="${target_dir}/geosite.dat.sha256sum"

  info "Downloading latest GeoFiles from LoyalSoldier/v2ray-rules-dat"
  curl_download "${base_url}/geoip.dat" "$geoip"
  curl_download "${base_url}/geoip.dat.sha256sum" "$geoip_sha"
  curl_download "${base_url}/geosite.dat" "$geosite"
  curl_download "${base_url}/geosite.dat.sha256sum" "$geosite_sha"

  local expected_geoip actual_geoip expected_geosite actual_geosite
  expected_geoip="$(awk '{print $1; exit}' "$geoip_sha" | tr -d '\r')"
  actual_geoip="$(sha256sum "$geoip" | awk '{print $1}')"
  [[ -n "$expected_geoip" && "$actual_geoip" == "$expected_geoip" ]] || die "geoip.dat SHA-256 verification failed"

  expected_geosite="$(awk '{print $1; exit}' "$geosite_sha" | tr -d '\r')"
  actual_geosite="$(sha256sum "$geosite" | awk '{print $1}')"
  [[ -n "$expected_geosite" && "$actual_geosite" == "$expected_geosite" ]] || die "geosite.dat SHA-256 verification failed"
}

# ==============================================================================
# 6. State Management & Migration
# ==============================================================================
load_state() {
  SAVED_PORT=""
  SAVED_SNI=""
  SAVED_SERVER_ADDRESS=""
  SAVED_IP_PREFERENCE=""
  SAVED_DIRECT_STRATEGY=""
  SAVED_NETWORK=""
  SAVED_XHTTP_PATH=""
  SAVED_XHTTP_MODE=""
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
    printf 'SAVED_DIRECT_STRATEGY=%q\n' "$DIRECT_STRATEGY"
    printf 'SAVED_NETWORK=%q\n' "$NETWORK"
    printf 'SAVED_XHTTP_PATH=%q\n' "$XHTTP_PATH"
    printf 'SAVED_XHTTP_MODE=%q\n' "$XHTTP_MODE"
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
  local entered_value
  read -r -p "${message} [${default_value}]: " entered_value
  printf -v "$variable_name" '%s' "${entered_value:-$default_value}"
}

prompt_yes_no() {
  local variable_name="$1"
  local message="$2"
  local default_value="$3"
  local suffix='[y/N]'
  [[ "$default_value" == "on" ]] && suffix='[Y/n]'
  local answer
  read -r -p "${message} ${suffix}: " answer
  answer="${answer,,}"
  if [[ -z "$answer" ]]; then
    printf -v "$variable_name" '%s' "$default_value"
  elif [[ "$answer" == "y" || "$answer" == "yes" ]]; then
    printf -v "$variable_name" '%s' 'on'
  elif [[ "$answer" == "n" || "$answer" == "no" ]]; then
    printf -v "$variable_name" '%s' 'off'
  else
    die "please answer yes or no"
  fi
}

prompt_value_or_return() {
  local variable_name="$1"
  local message="$2"
  local default_value="$3"
  local entered_value
  read -r -p "${message} [${default_value}]（0 返回）: " entered_value || return 1
  [[ "$entered_value" != "0" ]] || return 1
  printf -v "$variable_name" '%s' "${entered_value:-$default_value}"
}

prompt_yes_no_or_return() {
  local variable_name="$1"
  local message="$2"
  local default_value="$3"
  local suffix='[y/N/0]'
  [[ "$default_value" == "on" ]] && suffix='[Y/n/0]'
  local answer
  while true; do
    read -r -p "${message} ${suffix}: " answer || return 1
    answer="${answer,,}"
    case "$answer" in
      0) return 1 ;;
      '') printf -v "$variable_name" '%s' "$default_value"; return 0 ;;
      y|yes) printf -v "$variable_name" '%s' 'on'; return 0 ;;
      n|no) printf -v "$variable_name" '%s' 'off'; return 0 ;;
      *) warn "请输入 y、n 或 0" ;;
    esac
  done
}

select_ip_preference() {
  local variable_name="$1"
  local current_value="$2"
  local default_choice=1 choice
  [[ "$current_value" == "6" ]] && default_choice=2
  while true; do
    cat <<'EOF'
  1) IPv4 优先
  2) IPv6 优先
  0) 返回
EOF
    read -r -p "请选择 [${default_choice}]：" choice || return 1
    case "${choice:-$default_choice}" in
      1) printf -v "$variable_name" '%s' '4'; return 0 ;;
      2) printf -v "$variable_name" '%s' '6'; return 0 ;;
      0) return 1 ;;
      *) warn "无效选项" ;;
    esac
  done
}

select_direct_strategy() {
  local variable_name="$1"
  local current_value="${2:-}"
  local default_choice=1 choice
  case "${current_value,,}" in
    useipv6v4|6v4) default_choice=2 ;;
    useipv4|4|4only) default_choice=3 ;;
    useipv6|6|6only) default_choice=4 ;;
    asis) default_choice=5 ;;
    *) default_choice=1 ;;
  esac
  while true; do
    cat <<'EOF'
  1) IPv4 优先 (UseIPv4v6)
  2) IPv6 优先 (UseIPv6v4)
  3) 仅 IPv4 直连出口 (UseIPv4)
  4) 仅 IPv6 直连出口 (UseIPv6)
  5) 跟随系统 DNS 解析 (AsIs)
  0) 返回
EOF
    read -r -p "请选择 Direct 出口策略 [${default_choice}]：" choice || return 1
    case "${choice:-$default_choice}" in
      1) printf -v "$variable_name" '%s' 'UseIPv4v6'; return 0 ;;
      2) printf -v "$variable_name" '%s' 'UseIPv6v4'; return 0 ;;
      3) printf -v "$variable_name" '%s' 'UseIPv4'; return 0 ;;
      4) printf -v "$variable_name" '%s' 'UseIPv6'; return 0 ;;
      5) printf -v "$variable_name" '%s' 'AsIs'; return 0 ;;
      0) return 1 ;;
      *) warn "无效选项" ;;
    esac
  done
}

select_transport_network() {
  local variable_name="$1"
  local current_value="${2:-tcp}"
  local default_choice=1 choice
  [[ "${current_value,,}" == "xhttp" ]] && default_choice=2
  while true; do
    cat <<'EOF'
  1) TCP (VLESS + REALITY + XTLS Vision) [默认/推荐]
  2) XHTTP (VLESS + REALITY + SplitHTTP)
  0) 返回
EOF
    read -r -p "请选择传输协议 [${default_choice}]：" choice || return 1
    case "${choice:-$default_choice}" in
      1) printf -v "$variable_name" '%s' 'tcp'; return 0 ;;
      2) printf -v "$variable_name" '%s' 'xhttp'; return 0 ;;
      0) return 1 ;;
      *) warn "无效选项" ;;
    esac
  done
}

select_firewall_mode() {
  local variable_name="$1"
  local current_value="$2"
  local -a values=(auto ufw firewalld iptables none)
  local index default_choice=1 choice
  for index in "${!values[@]}"; do
    [[ "${values[$index]}" == "$current_value" ]] && default_choice=$((index + 1))
  done
  while true; do
    cat <<'EOF'
  1) 自动检测
  2) UFW
  3) firewalld
  4) iptables
  5) 不修改防火墙
  0) 返回
EOF
    read -r -p "请选择 [${default_choice}]：" choice || return 1
    case "${choice:-$default_choice}" in
      1|2|3|4|5)
        printf -v "$variable_name" '%s' "${values[$((10#$choice - 1))]}"
        return 0
        ;;
      0) return 1 ;;
      *) warn "无效选项" ;;
    esac
  done
}

apply_saved_defaults() {
  local saved_warp_route=''
  if [[ -f "$ROUTES_FILE" ]]; then
    saved_warp_route="$(awk -F'|' '$1 == "warp" && NF == 2 {print $2; exit}' "$ROUTES_FILE")"
  fi
  PORT="${PORT:-${SAVED_PORT:-$DEFAULT_PORT}}"
  SNI="${SNI:-${SAVED_SNI:-$DEFAULT_SNI}}"
  SERVER_ADDRESS="${SERVER_ADDRESS:-${SAVED_SERVER_ADDRESS:-}}"
  IP_PREFERENCE="${IP_PREFERENCE:-${SAVED_IP_PREFERENCE:-4}}"
  DIRECT_STRATEGY="${DIRECT_STRATEGY:-${SAVED_DIRECT_STRATEGY:-}}"
  NETWORK="${NETWORK:-${SAVED_NETWORK:-$DEFAULT_NETWORK}}"
  XHTTP_PATH="${XHTTP_PATH:-${SAVED_XHTTP_PATH:-$DEFAULT_XHTTP_PATH}}"
  XHTTP_MODE="${XHTTP_MODE:-${SAVED_XHTTP_MODE:-$DEFAULT_XHTTP_MODE}}"
  WARP_ENABLED="${WARP_ENABLED:-${SAVED_WARP_ENABLED:-off}}"
  WARP_GEOSITES="${WARP_GEOSITES:-${saved_warp_route:-${SAVED_WARP_GEOSITES:-geosite:google}}}"
  FIREWALL_MODE="${FIREWALL_MODE:-${SAVED_FIREWALL_MODE:-auto}}"
}

apply_defaults_and_prompt() {
  apply_saved_defaults

  (( NON_INTERACTIVE == 0 )) || return 0
  [[ -t 0 ]] || return 0
  printf '\n一键安装设置（每一步都可输入 0 返回）\n'
  prompt_value_or_return PORT '入站 TCP 端口' "$PORT" || return 1
  prompt_value_or_return SNI 'REALITY SNI 域名' "$SNI" || return 1
  select_transport_network NETWORK "$NETWORK" || return 1
  if [[ "$NETWORK" == "xhttp" ]]; then
    prompt_value_or_return XHTTP_PATH 'XHTTP 路径' "$XHTTP_PATH" || return 1
  fi
  select_ip_preference IP_PREFERENCE "$IP_PREFERENCE" || return 1
  select_firewall_mode FIREWALL_MODE "$FIREWALL_MODE" || return 1
  prompt_yes_no_or_return WARP_ENABLED '同时安装并启用 WARP 出口？' "$WARP_ENABLED" || return 1
  if [[ "$WARP_ENABLED" == "on" ]]; then
    prompt_value_or_return WARP_GEOSITES \
      'WARP 初始分流（geosite:、domain: 或 ip:，逗号分隔）' "$WARP_GEOSITES" || return 1
    WARP_GEOSITES_EXPLICIT=1
  fi
  prompt_value_or_return XRAY_VERSION 'Xray Core 版本（latest 或 vX.Y.Z）' "$XRAY_VERSION" || return 1
  prompt_value_or_return SERVER_ADDRESS '客户端链接使用的公网 IP/域名（留空自动检测）' "$SERVER_ADDRESS" || return 1
}

# ==============================================================================
# 7. Validation Helpers
# ==============================================================================
validate_port() {
  [[ "$1" =~ ^[0-9]{1,5}$ ]] && (( 10#$1 >= 1 && 10#$1 <= 65535 ))
}

validate_hostname() {
  local hostname="${1%.}"
  (( ${#hostname} >= 1 && ${#hostname} <= 253 )) || return 1
  [[ "$hostname" =~ ^[A-Za-z0-9]([A-Za-z0-9.-]*[A-Za-z0-9])?$ ]] || return 1
  [[ "$hostname" == *.* ]] || return 1
  [[ "$hostname" != *..* ]] || return 1
  local label
  local -a labels=()
  IFS='.' read -r -a labels <<<"$hostname"
  for label in "${labels[@]}"; do
    (( ${#label} <= 63 )) || return 1
    [[ "$label" != -* && "$label" != *- ]] || return 1
  done
}

validate_server_address() {
  local value="$1"
  [[ "$value" == 'SERVER_IP' ]] && return 0
  [[ -n "$value" && "$value" != *'/'* && "$value" != *' '* && "$value" != *'['* && "$value" != *']'* ]]
  if [[ "$value" == *:* ]]; then
    validate_ipv6_address "$value"
  elif [[ "$value" =~ ^[0-9.]+$ ]]; then
    validate_ipv4_address "$value"
  else
    validate_hostname "$value"
  fi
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
  [[ -n "$result" ]] || die "at least one geosite is required"
  printf '%s\n' "$result"
}

validate_ipv4_address() {
  local address="$1"
  local -a octets=()
  local octet
  IFS='.' read -r -a octets <<<"$address"
  (( ${#octets[@]} == 4 )) || return 1
  for octet in "${octets[@]}"; do
    [[ "$octet" =~ ^[0-9]{1,3}$ ]] || return 1
    (( 10#$octet <= 255 )) || return 1
  done
}

validate_ipv6_address() {
  local address="${1,,}"
  [[ "$address" == *:* && "$address" =~ ^[0-9a-f:.]+$ ]] || return 1
  [[ "$address" != *:::* ]] || return 1

  local compressed=0 remainder="$address"
  if [[ "$address" == *::* ]]; then
    compressed=1
    remainder="${address#*::}"
    [[ "$remainder" != *::* ]] || return 1
  fi

  if [[ "$address" == *.* ]]; then
    local ipv4_tail="${address##*:}"
    validate_ipv4_address "$ipv4_tail" || return 1
    address="${address%:*}:0:0"
  fi

  local -a groups=()
  local group group_count=0
  IFS=':' read -r -a groups <<<"$address"
  for group in "${groups[@]}"; do
    [[ -z "$group" ]] && continue
    [[ "$group" =~ ^[0-9a-f]{1,4}$ ]] || return 1
    ((group_count += 1))
  done
  if (( compressed == 1 )); then
    (( group_count < 8 ))
  else
    (( group_count == 8 ))
  fi
}

validate_ip_or_cidr() {
  local value="$1"
  local address="$value" prefix=''
  if [[ "$value" == */* ]]; then
    address="${value%/*}"
    prefix="${value##*/}"
    [[ "$prefix" =~ ^[0-9]{1,3}$ ]] || return 1
  fi

  if validate_ipv4_address "$address"; then
    [[ -z "$prefix" ]] || (( 10#$prefix <= 32 ))
  elif validate_ipv6_address "$address"; then
    [[ -z "$prefix" ]] || (( 10#$prefix <= 128 ))
  else
    return 1
  fi
}

validate_route_domain() {
  validate_hostname "${1%.}"
}

normalize_route_matcher() {
  local token="${1,,}"
  token="${token#"${token%%[![:space:]]*}"}"
  token="${token%"${token##*[![:space:]]}"}"
  [[ -n "$token" ]] || return 1

  local value
  case "$token" in
    geosite:*)
      value="${token#geosite:}"
      [[ "$value" =~ ^[a-z0-9][a-z0-9._@!-]*$ ]] || return 1
      printf 'geosite:%s\n' "$value"
      ;;
    domain:*|full:*)
      value="${token#*:}"
      value="${value%.}"
      validate_route_domain "$value" || return 1
      printf '%s:%s\n' "${token%%:*}" "$value"
      ;;
    ip:*)
      value="${token#ip:}"
      validate_ip_or_cidr "$value" || return 1
      printf 'ip:%s\n' "$value"
      ;;
    geoip:*)
      value="${token#geoip:}"
      [[ "$value" =~ ^[a-z0-9][a-z0-9._@!-]*$ ]] || return 1
      printf 'geoip:%s\n' "$value"
      ;;
    *)
      if validate_ip_or_cidr "$token"; then
        printf 'ip:%s\n' "$token"
      else
        [[ "$token" =~ ^[a-z0-9][a-z0-9._@!-]*$ ]] || return 1
        printf 'geosite:%s\n' "$token"
      fi
      ;;
  esac
}

normalize_route_matchers() {
  local raw="$1"
  raw="${raw//$'\r'/ }"
  raw="${raw//$'\n'/ }"
  raw="${raw//,/ }"
  local token normalized result=''
  for token in $raw; do
    normalized="$(normalize_route_matcher "$token")" \
      || die "invalid routing matcher: $token"
    case ",${result}," in
      *",${normalized},"*) continue ;;
    esac
    result="${result:+${result},}${normalized}"
  done
  [[ -n "$result" ]] || die "at least one routing matcher is required"
  printf '%s\n' "$result"
}

normalize_matchers_for_type() {
  local matcher_type="$1"
  local raw="$2"
  raw="${raw//$'\r'/ }"
  raw="${raw//$'\n'/ }"
  raw="${raw//,/ }"
  local token prefixed result=''
  for token in $raw; do
    case "$matcher_type" in
      geosite) prefixed="${token#geosite:}"; prefixed="geosite:${prefixed}" ;;
      domain)
        prefixed="${token#domain:}"
        prefixed="${prefixed#full:}"
        prefixed="domain:${prefixed}"
        ;;
      ip)
        prefixed="${token#ip:}"
        prefixed="ip:${prefixed}"
        ;;
      *) die "unknown matcher type: $matcher_type" ;;
    esac
    result="${result:+${result},}${prefixed}"
  done
  normalize_route_matchers "$result"
}

validate_outbound_tag() {
  [[ "$1" =~ ^(direct|direct-v4|direct-v6|block|warp|proxy-[a-z0-9][a-z0-9-]{0,31})$ ]]
}

validate_settings() {
  validate_port "$PORT" || die "port must be an integer from 1 to 65535"
  PORT="$((10#$PORT))"
  validate_hostname "$SNI" || die "SNI must be a valid DNS hostname (use punycode for IDNs)"
  [[ "$IP_PREFERENCE" == "4" || "$IP_PREFERENCE" == "6" ]] \
    || die "IP preference must be 4 or 6"
  [[ "$NETWORK" == "tcp" || "$NETWORK" == "xhttp" ]] \
    || die "network must be tcp or xhttp"
  if [[ "$NETWORK" == "xhttp" ]]; then
    [[ "$XHTTP_PATH" == /* ]] || die "XHTTP path must start with /"
    [[ "$XHTTP_MODE" =~ ^(auto|stream-up|stream-one|packet-up)$ ]] \
      || die "invalid XHTTP mode: $XHTTP_MODE"
  fi
  [[ "$WARP_ENABLED" == "on" || "$WARP_ENABLED" == "off" ]] \
    || die "--warp must be on or off"
  [[ "$FIREWALL_MODE" =~ ^(auto|ufw|firewalld|iptables|none)$ ]] \
    || die "invalid firewall mode: $FIREWALL_MODE"
  if [[ "$WARP_ENABLED" == "on" ]]; then
    WARP_GEOSITES="$(normalize_route_matchers "$WARP_GEOSITES")"
  fi
  if [[ -n "$SERVER_ADDRESS" ]]; then
    validate_server_address "$SERVER_ADDRESS" || die "invalid server address: $SERVER_ADDRESS"
  fi
}

# ==============================================================================
# 8. Routing Record & Outbound Management
# ==============================================================================
ensure_managed_state() {
  install -d -m 0700 "$STATE_DIR" "$PROXY_DIR"
  if [[ ! -f "$ROUTES_FILE" ]]; then
    local legacy_geosites=''
    if [[ "$SAVED_WARP_ENABLED" == "on" && -n "$SAVED_WARP_GEOSITES" ]]; then
      legacy_geosites="$(normalize_geosites "$SAVED_WARP_GEOSITES")"
    fi
    if [[ -n "$legacy_geosites" ]]; then
      printf 'warp|%s\n' "$legacy_geosites" >"$ROUTES_FILE"
    else
      : >"$ROUTES_FILE"
    fi
  fi
  chmod 0600 "$ROUTES_FILE"

  if (( WARP_GEOSITES_EXPLICIT == 1 )); then
    set_route_record warp "$(normalize_route_matchers "$WARP_GEOSITES")"
  fi
}

set_route_record() {
  local outbound_tag="$1"
  local matchers="$2"
  validate_outbound_tag "$outbound_tag" || die "invalid route outbound tag: $outbound_tag"
  matchers="$(normalize_route_matchers "$matchers")"
  install -d -m 0700 "$STATE_DIR"
  [[ -f "$ROUTES_FILE" ]] || : >"$ROUTES_FILE"
  local temporary="${ROUTES_FILE}.new"
  awk -F'|' -v tag="$outbound_tag" '$1 != tag && NF == 2 {print $0}' "$ROUTES_FILE" >"$temporary"
  printf '%s|%s\n' "$outbound_tag" "$matchers" >>"$temporary"
  chmod 0600 "$temporary"
  mv -f "$temporary" "$ROUTES_FILE"
}

route_record_matchers() {
  local outbound_tag="$1"
  [[ -f "$ROUTES_FILE" ]] || return 1
  awk -F'|' -v tag="$outbound_tag" '$1 == tag && NF == 2 {print $2; found=1; exit} END {exit !found}' "$ROUTES_FILE"
}

add_route_matchers() {
  local outbound_tag="$1"
  local additions existing=''
  additions="$(normalize_route_matchers "$2")"
  existing="$(route_record_matchers "$outbound_tag" 2>/dev/null || true)"
  set_route_record "$outbound_tag" "${existing:+${existing},}${additions}"
}

remove_route_matcher() {
  local outbound_tag="$1"
  local removed="$2"
  local existing token result=''
  existing="$(route_record_matchers "$outbound_tag")" || return 1
  removed="$(normalize_route_matcher "$removed")" || return 1
  local -a tokens=()
  IFS=',' read -r -a tokens <<<"$existing"
  for token in "${tokens[@]}"; do
    [[ "$token" == "$removed" ]] && continue
    result="${result:+${result},}${token}"
  done
  if [[ -n "$result" ]]; then
    set_route_record "$outbound_tag" "$result"
  else
    remove_route_record "$outbound_tag"
  fi
}

remove_route_record() {
  local outbound_tag="$1"
  [[ -f "$ROUTES_FILE" ]] || return 0
  local temporary="${ROUTES_FILE}.new"
  awk -F'|' -v tag="$outbound_tag" '$1 != tag && NF == 2 {print $0}' "$ROUTES_FILE" >"$temporary"
  chmod 0600 "$temporary"
  mv -f "$temporary" "$ROUTES_FILE"
}

outbound_available() {
  local tag="$1"
  case "$tag" in
    direct|direct-v4|direct-v6|block) return 0 ;;
    warp) [[ "$WARP_ENABLED" == "on" && -s "${WARP_DIR}/wgcf-profile.conf" ]] ;;
    proxy-*) [[ -s "${PROXY_DIR}/${tag}.json" ]] ;;
    *) return 1 ;;
  esac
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
  if [[ -n "${DIRECT_STRATEGY:-}" ]]; then
    case "${DIRECT_STRATEGY,,}" in
      4|ipv4|useipv4|4only) printf 'UseIPv4\n' ;;
      6|ipv6|useipv6|6only) printf 'UseIPv6\n' ;;
      useipv4v6|4v6) printf 'UseIPv4v6\n' ;;
      useipv6v4|6v4) printf 'UseIPv6v4\n' ;;
      asis) printf 'AsIs\n' ;;
      *)
        if [[ "$IP_PREFERENCE" == "6" ]]; then
          printf 'UseIPv6v4\n'
        else
          printf 'UseIPv4v6\n'
        fi
        ;;
    esac
  elif [[ "$IP_PREFERENCE" == "6" ]]; then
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

json_route_domain_array() {
  local matchers="$1"
  local token result='' first=1
  local -a tokens=()
  IFS=',' read -r -a tokens <<<"$matchers"
  for token in "${tokens[@]}"; do
    case "$token" in
      geosite:*|domain:*|full:*)
        (( first == 1 )) || result+=','
        result+="\"${token}\""
        first=0
        ;;
    esac
  done
  printf '[%s]' "$result"
}

json_route_ip_array() {
  local matchers="$1"
  local token value result='' first=1
  local -a tokens=()
  IFS=',' read -r -a tokens <<<"$matchers"
  for token in "${tokens[@]}"; do
    case "$token" in
      ip:*) value="${token#ip:}" ;;
      geoip:*) value="$token" ;;
      *) continue ;;
    esac
    (( first == 1 )) || result+=','
    result+="\"${value}\""
    first=0
  done
  printf '[%s]' "$result"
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

  local -a addresses=()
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

json_imported_outbounds() {
  [[ -d "$PROXY_DIR" ]] || return 0
  local proxy_file tag
  local files=()
  shopt -s nullglob
  files=("${PROXY_DIR}"/proxy-*.json)
  shopt -u nullglob
  for proxy_file in "${files[@]}"; do
    tag="$(basename "$proxy_file" .json)"
    validate_outbound_tag "$tag" || die "invalid imported proxy filename: $proxy_file"
    printf ',\n'
    jq -c --arg expected "$tag" '
      if type != "object" or .tag != $expected then
        error("proxy tag does not match its filename")
      else . end
    ' "$proxy_file"
  done
}

json_managed_route_rules() {
  [[ -f "$ROUTES_FILE" ]] || return 0
  local outbound_tag matchers domains ips
  while IFS='|' read -r outbound_tag matchers; do
    [[ -n "$outbound_tag" && -n "$matchers" ]] || continue
    validate_outbound_tag "$outbound_tag" || die "invalid outbound tag in routes file: $outbound_tag"
    matchers="$(normalize_route_matchers "$matchers")"
    if ! outbound_available "$outbound_tag"; then
      warn "route for unavailable outbound '${outbound_tag}' is inactive"
      continue
    fi
    domains="$(json_route_domain_array "$matchers")"
    ips="$(json_route_ip_array "$matchers")"
    jq -cn --arg outbound "$outbound_tag" --arg rule_tag "managed-to-${outbound_tag}" \
      --argjson domains "$domains" --argjson ips "$ips" '
        {type: "field", outboundTag: $outbound, ruleTag: $rule_tag}
        + (if ($domains | length) > 0 then {domain: $domains} else {} end)
        + (if ($ips | length) > 0 then {ip: $ips} else {} end)
      '
    printf ',\n'
  done <"$ROUTES_FILE"
}

# ==============================================================================
# 9. Share Link Parsers & Proxy Generators
# ==============================================================================
normalize_proxy_tag() {
  local name="${1,,}"
  name="$(sed -E 's/[^a-z0-9]+/-/g; s/^-+//; s/-+$//; s/-+/-/g' <<<"$name")"
  [[ "$name" =~ ^[a-z0-9][a-z0-9-]{0,31}$ ]] \
    || { warn "代理名称转换后须为 1-32 位小写字母、数字或连字符"; return 1; }
  printf 'proxy-%s\n' "$name"
}

url_decode() {
  local encoded="$1"
  local decoded='' character hex byte index
  for ((index = 0; index < ${#encoded}; index++)); do
    character="${encoded:index:1}"
    if [[ "$character" == '%' ]]; then
      (( index + 2 < ${#encoded} )) || return 1
      hex="${encoded:index+1:2}"
      [[ "$hex" =~ ^[0-9A-Fa-f]{2}$ && "$hex" != '00' ]] || return 1
      printf -v byte '%b' "\\x${hex}"
      decoded+="$byte"
      ((index += 2))
    else
      decoded+="$character"
    fi
  done
  [[ "$decoded" != *$'\r'* && "$decoded" != *$'\n'* ]] || return 1
  printf '%s\n' "$decoded"
}

base64_decode() {
  local encoded="$1"
  [[ -n "$encoded" && "$encoded" != *$'\r'* && "$encoded" != *$'\n'* ]] || return 1
  [[ "$encoded" =~ ^[A-Za-z0-9+/_-]*={0,2}$ ]] || return 1

  local normalized="${encoded//-/+}"
  normalized="${normalized//_/\/}"
  normalized="${normalized%%=*}"
  case $((${#normalized} % 4)) in
    0) ;;
    2) normalized+='==' ;;
    3) normalized+='=' ;;
    *) return 1 ;;
  esac
  printf '%s' "$normalized" | openssl base64 -d -A 2>/dev/null
}

share_uri_fragment_name() {
  local uri="$1"
  local fallback="$2"
  local fragment="$fallback"
  if [[ "$uri" == *'#'* && -n "${uri#*#}" ]]; then
    fragment="$(url_decode "${uri#*#}")" || fragment="$fallback"
  fi
  if ! normalize_proxy_tag "$fragment" >/dev/null 2>&1; then
    fragment="$fallback"
  fi
  printf '%s\n' "$fragment"
}

vless_uri_default_name() {
  share_uri_fragment_name "$1" vless
}

vmess_uri_default_name() {
  local uri="$1"
  local encoded decoded name='vmess'
  encoded="${uri#vmess://}"
  encoded="${encoded%%#*}"
  if decoded="$(base64_decode "$encoded")"; then
    name="$(jq -r 'if type == "object" then (.ps // "vmess") else "vmess" end' <<<"$decoded" 2>/dev/null || printf vmess)"
  fi
  if ! normalize_proxy_tag "$name" >/dev/null 2>&1; then
    name='vmess'
  fi
  printf '%s\n' "$name"
}

proxy_uri_default_name() {
  case "$1" in
    vless://*) vless_uri_default_name "$1" ;;
    vmess://*) vmess_uri_default_name "$1" ;;
    trojan://*) share_uri_fragment_name "$1" trojan ;;
    ss://*) share_uri_fragment_name "$1" shadowsocks ;;
    socks://*|socks5://*) share_uri_fragment_name "$1" socks ;;
    http://*|https://*) share_uri_fragment_name "$1" http ;;
    *) printf 'proxy\n' ;;
  esac
}

parse_uri_host_port() {
  local __puhp_authority="${1%/}"
  local __puhp_host_var="$2"
  local __puhp_port_var="$3"
  local __puhp_host __puhp_port __puhp_suffix
  if [[ "$__puhp_authority" == \[* ]]; then
    [[ "$__puhp_authority" == *']:'* ]] || return 1
    __puhp_host="${__puhp_authority#\[}"
    __puhp_host="${__puhp_host%%\]*}"
    __puhp_suffix="${__puhp_authority#*\]}"
    __puhp_port="${__puhp_suffix#:}"
  else
    [[ "$__puhp_authority" == *:* ]] || return 1
    __puhp_host="${__puhp_authority%:*}"
    __puhp_port="${__puhp_authority##*:}"
    [[ "$__puhp_host" != *:* ]] || return 1
  fi
  validate_server_address "$__puhp_host" || return 1
  validate_port "$__puhp_port" || return 1
  printf -v "$__puhp_host_var" '%s' "$__puhp_host"
  printf -v "$__puhp_port_var" '%s' "$((10#$__puhp_port))"
}

parse_socks_or_http_uri() {
  local __psoh_uri="$1"
  local __psoh_user_var="$2"
  local __psoh_pass_var="$3"
  local __psoh_host_var="$4"
  local __psoh_port_var="$5"
  local __psoh_remainder __psoh_userinfo='' __psoh_host_port='' __psoh_user='' __psoh_pass='' __psoh_host='' __psoh_port=''

  __psoh_remainder="${__psoh_uri#*://}"
  __psoh_remainder="${__psoh_remainder%%#*}"
  __psoh_remainder="${__psoh_remainder%%\?*}"
  __psoh_remainder="${__psoh_remainder%/}"

  if [[ "$__psoh_remainder" != *@* && "$__psoh_remainder" != *:* && ! "$__psoh_remainder" =~ ^\[.*\] ]]; then
    local __psoh_decoded
    if __psoh_decoded="$(base64_decode "$__psoh_remainder")" && [[ "$__psoh_decoded" == *:* ]]; then
      __psoh_remainder="$__psoh_decoded"
    fi
  fi

  if [[ "$__psoh_remainder" == *@* ]]; then
    __psoh_userinfo="${__psoh_remainder%%@*}"
    __psoh_host_port="${__psoh_remainder#*@}"
    if [[ "$__psoh_userinfo" == *:* ]]; then
      __psoh_user="$(url_decode "${__psoh_userinfo%%:*}")" || return 1
      __psoh_pass="$(url_decode "${__psoh_userinfo#*:}")" || return 1
    else
      local __psoh_decoded_creds
      if __psoh_decoded_creds="$(base64_decode "$__psoh_userinfo")" && [[ "$__psoh_decoded_creds" == *:* ]]; then
        __psoh_user="${__psoh_decoded_creds%%:*}"
        __psoh_pass="${__psoh_decoded_creds#*:}"
      else
        __psoh_user="$(url_decode "$__psoh_userinfo")" || return 1
      fi
    fi
  else
    __psoh_host_port="$__psoh_remainder"
  fi

  parse_uri_host_port "$__psoh_host_port" __psoh_host __psoh_port || return 1
  printf -v "$__psoh_user_var" '%s' "$__psoh_user"
  printf -v "$__psoh_pass_var" '%s' "$__psoh_pass"
  printf -v "$__psoh_host_var" '%s' "$__psoh_host"
  printf -v "$__psoh_port_var" '%s' "$__psoh_port"
}

socks_uri_to_json() {
  local uri="$1"
  local candidate="$2"
  local tag="$3"
  [[ "$uri" =~ ^(socks5|socks):// ]] || { warn "仅支持 socks:// 或 socks5:// 分享链接"; return 1; }
  [[ "$uri" != *$'\r'* && "$uri" != *$'\n'* ]] || { warn "SOCKS 链接不能包含换行"; return 1; }

  local user pass host port
  parse_socks_or_http_uri "$uri" user pass host port || { warn "SOCKS 链接格式无效"; return 1; }

  jq -n -c --arg tag "$tag" --arg address "$host" --argjson port "$port" \
    --arg user "$user" --arg pass "$pass" '
      {
        tag: $tag,
        protocol: "socks",
        settings: {
          servers: [
            ({address: $address, port: $port}
              + if $user == "" then {} else {users: [{user: $user, pass: $pass}]} end)
          ]
        }
      }
    ' >"$candidate"
}

http_uri_to_json() {
  local uri="$1"
  local candidate="$2"
  local tag="$3"
  [[ "$uri" =~ ^(http|https):// ]] || { warn "仅支持 http:// 或 https:// 分享链接"; return 1; }
  [[ "$uri" != *$'\r'* && "$uri" != *$'\n'* ]] || { warn "HTTP 链接不能包含换行"; return 1; }

  local is_tls=0
  [[ "$uri" == https://* ]] && is_tls=1

  local user pass host port
  parse_socks_or_http_uri "$uri" user pass host port || { warn "HTTP 代理链接格式无效"; return 1; }

  jq -n -c --arg tag "$tag" --arg address "$host" --argjson port "$port" \
    --arg user "$user" --arg pass "$pass" --argjson is_tls "$is_tls" '
      {
        tag: $tag,
        protocol: "http",
        settings: {
          servers: [
            ({address: $address, port: $port}
              + if $user == "" then {} else {users: [{user: $user, pass: $pass}]} end)
          ]
        }
      }
      + if $is_tls == 1 then {
          streamSettings: {
            security: "tls",
            tlsSettings: {
              serverName: $address
            }
          }
        } else {} end
    ' >"$candidate"
}

vless_uri_to_json() {
  local uri="$1"
  local candidate="$2"
  local tag="$3"
  [[ "$uri" == vless://* ]] || { warn "仅支持 vless:// 分享链接"; return 1; }
  [[ "$uri" != *$'\r'* && "$uri" != *$'\n'* ]] \
    || { warn "VLESS 链接不能包含换行"; return 1; }

  local remainder="${uri#vless://}"
  remainder="${remainder%%#*}"
  [[ "$remainder" == *'?'* ]] || { warn "VLESS 链接缺少参数"; return 1; }
  local authority="${remainder%%\?*}"
  local query="${remainder#*\?}"
  authority="${authority%/}"
  [[ "$authority" == *@* && "${authority#*@}" != *@* ]] \
    || { warn "VLESS 链接的用户或服务器格式无效"; return 1; }

  local user_raw="${authority%%@*}"
  local host_port="${authority#*@}"
  local user_id host port suffix
  user_id="$(url_decode "$user_raw")" || { warn "VLESS 用户 ID 编码无效"; return 1; }
  if [[ "$host_port" == \[* ]]; then
    [[ "$host_port" == *']:'* ]] || { warn "IPv6 服务器必须使用 [地址]:端口"; return 1; }
    host="${host_port#\[}"
    host="${host%%\]*}"
    suffix="${host_port#*\]}"
    port="${suffix#:}"
  else
    [[ "$host_port" == *:* ]] || { warn "VLESS 链接缺少服务器端口"; return 1; }
    host="${host_port%:*}"
    port="${host_port##*:}"
    [[ "$host" != *:* ]] || { warn "IPv6 服务器地址必须放在方括号中"; return 1; }
  fi

  [[ "$user_id" =~ ^[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}$ ]] \
    || { warn "VLESS 用户 ID 必须是 UUID"; return 1; }
  validate_server_address "$host" || { warn "VLESS 服务器地址无效"; return 1; }
  validate_port "$port" || { warn "VLESS 服务器端口无效"; return 1; }
  port="$((10#$port))"

  local pair raw_key raw_value key value
  local -a pairs=()
  local -A parameters=()
  IFS='&' read -r -a pairs <<<"$query"
  for pair in "${pairs[@]}"; do
    [[ "$pair" == *=* ]] || { warn "VLESS 参数格式无效"; return 1; }
    raw_key="${pair%%=*}"
    raw_value="${pair#*=}"
    key="$(url_decode "$raw_key")" || { warn "VLESS 参数名称编码无效"; return 1; }
    value="$(url_decode "$raw_value")" || { warn "VLESS 参数值编码无效"; return 1; }
    key="${key,,}"
    [[ -z "${parameters[$key]+present}" ]] \
      || { warn "VLESS 参数重复：$key"; return 1; }
    parameters[$key]="$value"
  done

  local encryption="${parameters[encryption]:-none}"
  local flow="${parameters[flow]:-}"
  local security="${parameters[security]:-none}"
  local network="${parameters[type]:-tcp}"
  local header_type="${parameters[headertype]:-none}"
  local server_name="${parameters[sni]:-}"
  local fingerprint="${parameters[fp]:-chrome}"
  local public_key="${parameters[pbk]:-}"
  local short_id="${parameters[sid]:-}"
  local spider_x="${parameters[spx]:-/}"
  local xhttp_path="${parameters[path]:-/}"
  local xhttp_mode="${parameters[mode]:-auto}"
  local xhttp_host="${parameters[host]:-}"
  local spider_path

  [[ "${encryption,,}" == 'none' ]] || { warn "仅支持 encryption=none 的 VLESS 节点"; return 1; }
  [[ -z "$flow" || "$flow" == 'xtls-rprx-vision' ]] \
    || { warn "不支持的 VLESS flow：$flow"; return 1; }
  [[ "${security,,}" == 'reality' ]] \
    || { warn "仅支持 security=reality 的 VLESS 链接"; return 1; }

  network="${network,,}"
  if [[ "$network" == "splithttp" || "$network" == "xhttp" ]]; then
    network="xhttp"
    [[ "$xhttp_path" == /* ]] || { warn "VLESS XHTTP path 必须以 / 开头"; return 1; }
    xhttp_path="${xhttp_path#/}"
  elif [[ "$network" == "tcp" && "${header_type,,}" == 'none' ]]; then
    :
  else
    warn "当前仅支持 TCP 或 XHTTP 传输的 VLESS 节点"
    return 1
  fi

  validate_hostname "$server_name" || { warn "VLESS SNI 无效"; return 1; }
  [[ "$fingerprint" =~ ^[A-Za-z0-9._-]+$ ]] || { warn "VLESS 指纹参数无效"; return 1; }

  if [[ "${security,,}" == "reality" ]]; then
    [[ "$public_key" =~ ^[A-Za-z0-9_-]{43}$ ]] || { warn "VLESS REALITY 公钥无效"; return 1; }
    [[ "$short_id" =~ ^([0-9A-Fa-f]{2}){0,8}$ ]] || { warn "VLESS REALITY short ID 无效"; return 1; }
    [[ "$spider_x" == /* && ${#spider_x} -le 2048 ]] || { warn "VLESS REALITY spiderX 无效"; return 1; }
    spider_path="${spider_x#/}"
  fi

  jq -n -c --arg tag "$tag" --arg address "$host" --argjson port "$port" \
    --arg id "$user_id" --arg flow "$flow" --arg server_name "$server_name" \
    --arg fingerprint "${fingerprint,,}" --arg public_key "$public_key" \
    --arg short_id "${short_id,,}" --arg spider_path "${spider_path:-}" \
    --arg network "$network" --arg security "${security,,}" \
    --arg xpath "$xhttp_path" --arg xmode "$xhttp_mode" --arg xhost "$xhttp_host" '
      {
        tag: $tag,
        protocol: "vless",
        settings: {
          vnext: [{
            address: $address,
            port: $port,
            users: [({id: $id, encryption: "none"}
              + (if $network == "tcp" and $flow != "" then {flow: $flow} else {} end))]
          }]
        },
        streamSettings: (
          {
            network: $network,
            security: $security
          }
          + (if $security == "reality" then {
              realitySettings: {
                fingerprint: $fingerprint,
                serverName: $server_name,
                publicKey: $public_key,
                shortId: $short_id,
                spiderX: ("/" + $spider_path)
              }
            } else {
              tlsSettings: {
                serverName: $server_name,
                fingerprint: $fingerprint
              }
            } end)
          + (if $network == "tcp" then {
              tcpSettings: {header: {type: "none"}}
            } elif $network == "xhttp" then {
              xhttpSettings: ({path: ("/" + $xpath), mode: $xmode}
                + (if $xhost == "" then {} else {host: $xhost} end))
            } else {} end)
        )
      }
    ' >"$candidate"
}

vmess_uri_to_json() {
  local uri="$1"
  local candidate="$2"
  local tag="$3"
  [[ "$uri" == vmess://* ]] || { warn "VMess 链接必须以 vmess:// 开头"; return 1; }
  [[ "$uri" != *$'\r'* && "$uri" != *$'\n'* ]] || { warn "VMess 链接不能包含换行"; return 1; }

  local encoded="${uri#vmess://}"
  encoded="${encoded%%#*}"
  local decoded
  decoded="$(base64_decode "$encoded")" || { warn "VMess 链接的 Base64 编码无效"; return 1; }
  jq -e 'type == "object"' <<<"$decoded" >/dev/null 2>&1 \
    || { warn "VMess 链接内容不是有效 JSON"; return 1; }

  local version address port user_id alter_id security network transport_security server_name path_value host_header header_type fingerprint
  version="$(jq -r '.v // "2" | tostring' <<<"$decoded")"
  address="$(jq -r '.add // empty | tostring' <<<"$decoded")"
  port="$(jq -r '.port // empty | tostring' <<<"$decoded")"
  user_id="$(jq -r '.id // empty | tostring' <<<"$decoded")"
  alter_id="$(jq -r '.aid // "0" | tostring' <<<"$decoded")"
  security="$(jq -r '.scy // "auto" | tostring | ascii_downcase' <<<"$decoded")"
  network="$(jq -r '.net // "tcp" | tostring | ascii_downcase' <<<"$decoded")"
  transport_security="$(jq -r '.tls // "none" | tostring | ascii_downcase' <<<"$decoded")"
  server_name="$(jq -r '.sni // empty | tostring' <<<"$decoded")"
  path_value="$(jq -r '.path // "/" | tostring' <<<"$decoded")"
  host_header="$(jq -r '.host // empty | tostring' <<<"$decoded")"
  header_type="$(jq -r '.type // "none" | tostring | ascii_downcase' <<<"$decoded")"
  fingerprint="$(jq -r '.fp // empty | tostring | ascii_downcase' <<<"$decoded")"

  [[ "$version" == '2' ]] || { warn "仅支持 VMess 分享链接版本 2"; return 1; }
  validate_server_address "$address" || { warn "VMess 服务器地址无效"; return 1; }
  validate_port "$port" || { warn "VMess 服务器端口无效"; return 1; }
  port="$((10#$port))"
  [[ "$user_id" =~ ^[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}$ ]] \
    || { warn "VMess 用户 ID 必须是 UUID"; return 1; }
  [[ "$alter_id" == '0' ]] \
    || { warn "当前 Xray 仅支持 alterId=0 的 VMess 节点"; return 1; }
  [[ "$security" =~ ^(auto|aes-128-gcm|chacha20-poly1305)$ ]] \
    || { warn "不支持的 VMess 加密方式：$security"; return 1; }
  [[ "$network" == 'tcp' || "$network" == 'ws' || "$network" == 'xhttp' || "$network" == 'splithttp' ]] \
    || { warn "当前 VMess 导入支持 TCP、WebSocket 或 XHTTP 传输"; return 1; }
  [[ -z "$header_type" || "$header_type" == 'none' ]] \
    || { warn "当前 VMess 导入不支持 HTTP 伪装头"; return 1; }
  [[ "$transport_security" == 'none' || "$transport_security" == 'tls' ]] \
    || { warn "当前 VMess 导入仅支持无传输安全或 TLS"; return 1; }
  [[ "$path_value" == /* && ${#path_value} -le 2048 ]] || { warn "VMess 传输路径无效"; return 1; }
  path_value="${path_value#/}"
  [[ -z "$host_header" || "$host_header" =~ ^[A-Za-z0-9.-]+$ ]] || { warn "VMess Host 参数无效"; return 1; }
  [[ -z "$fingerprint" || "$fingerprint" =~ ^[A-Za-z0-9._-]+$ ]] || { warn "VMess TLS 指纹参数无效"; return 1; }
  if [[ "$transport_security" == 'tls' ]]; then
    server_name="${server_name:-${host_header:-$address}}"
    validate_hostname "$server_name" || { warn "VMess TLS SNI 无效"; return 1; }
  fi

  local normalized_network="$network"
  [[ "$network" == "splithttp" ]] && normalized_network="xhttp"

  jq -n -c --arg tag "$tag" --arg address "$address" --argjson port "$port" \
    --arg id "$user_id" --arg security "$security" --arg network "$normalized_network" \
    --arg transport_security "$transport_security" --arg server_name "$server_name" \
    --arg path "$path_value" --arg host "$host_header" --arg fingerprint "$fingerprint" '
      {
        tag: $tag,
        protocol: "vmess",
        settings: {
          vnext: [{address: $address, port: $port, users: [{id: $id, security: $security}]}]
        },
        streamSettings: (
          {network: $network, security: $transport_security}
          + (if $network == "tcp" then {tcpSettings: {header: {type: "none"}}}
            elif $network == "ws" then {wsSettings: ({path: ("/" + $path)}
              + (if $host == "" then {} else {headers: {Host: $host}} end))}
            elif $network == "xhttp" then {xhttpSettings: ({path: ("/" + $path)}
              + (if $host == "" then {} else {host: $host} end))}
            else {} end)
          + (if $transport_security == "tls" then
              {tlsSettings: ({serverName: $server_name}
                + (if $fingerprint == "" then {} else {fingerprint: $fingerprint} end))}
            else {} end)
        )
      }
    ' >"$candidate"
}

trojan_uri_to_json() {
  local uri="$1"
  local candidate="$2"
  local tag="$3"
  [[ "$uri" == trojan://* ]] || { warn "Trojan 链接必须以 trojan:// 开头"; return 1; }
  [[ "$uri" != *$'\r'* && "$uri" != *$'\n'* ]] || { warn "Trojan 链接不能包含换行"; return 1; }

  local remainder="${uri#trojan://}"
  remainder="${remainder%%#*}"
  local authority query=''
  authority="${remainder%%\?*}"
  [[ "$remainder" == *'?'* ]] && query="${remainder#*\?}"
  [[ "$authority" == *@* && "${authority#*@}" != *@* ]] \
    || { warn "Trojan 链接的密码或服务器格式无效"; return 1; }
  local password host_port parsed_host parsed_port
  password="$(url_decode "${authority%%@*}")" || { warn "Trojan 密码编码无效"; return 1; }
  host_port="${authority#*@}"
  parse_uri_host_port "$host_port" parsed_host parsed_port || { warn "Trojan 服务器地址或端口无效"; return 1; }
  [[ -n "$password" && ${#password} -le 4096 ]] || { warn "Trojan 密码无效"; return 1; }

  local pair raw_key raw_value key value
  local -a pairs=()
  local -A parameters=()
  if [[ -n "$query" ]]; then
    IFS='&' read -r -a pairs <<<"$query"
    for pair in "${pairs[@]}"; do
      [[ "$pair" == *=* ]] || { warn "Trojan 参数格式无效"; return 1; }
      raw_key="${pair%%=*}"
      raw_value="${pair#*=}"
      key="$(url_decode "$raw_key")" || return 1
      value="$(url_decode "$raw_value")" || return 1
      key="${key,,}"
      [[ -z "${parameters[$key]+present}" ]] || { warn "Trojan 参数重复：$key"; return 1; }
      parameters[$key]="$value"
    done
  fi
  local transport_security="${parameters[security]:-tls}"
  local network="${parameters[type]:-tcp}"
  local server_name="${parameters[sni]:-${parameters[peer]:-$parsed_host}}"
  local fingerprint="${parameters[fp]:-chrome}"
  [[ "${transport_security,,}" == 'tls' ]] || { warn "公网 Trojan 节点必须使用 TLS"; return 1; }
  [[ "${network,,}" == 'tcp' ]] || { warn "当前 Trojan 导入仅支持 TCP 传输"; return 1; }
  validate_hostname "$server_name" || { warn "Trojan TLS SNI 无效"; return 1; }
  [[ "$fingerprint" =~ ^[A-Za-z0-9._-]+$ ]] || { warn "Trojan 指纹参数无效"; return 1; }

  jq -n -c --arg tag "$tag" --arg address "$parsed_host" --argjson port "$parsed_port" \
    --arg password "$password" --arg server_name "$server_name" --arg fingerprint "${fingerprint,,}" '
      {
        tag: $tag,
        protocol: "trojan",
        settings: {address: $address, port: $port, password: $password},
        streamSettings: {
          network: "tcp",
          security: "tls",
          tlsSettings: {serverName: $server_name, fingerprint: $fingerprint},
          tcpSettings: {header: {type: "none"}}
        }
      }
    ' >"$candidate"
}

shadowsocks_uri_to_json() {
  local uri="$1"
  local candidate="$2"
  local tag="$3"
  [[ "$uri" == ss://* ]] || { warn "Shadowsocks 链接必须以 ss:// 开头"; return 1; }
  [[ "$uri" != *$'\r'* && "$uri" != *$'\n'* ]] || { warn "Shadowsocks 链接不能包含换行"; return 1; }

  local remainder="${uri#ss://}"
  remainder="${remainder%%#*}"
  local without_query="${remainder%%\?*}"
  if [[ "$remainder" == *'?'* ]]; then
    local query="${remainder#*\?}"
    [[ "$query" != plugin=* && "$query" != *'&plugin='* ]] \
      || { warn "当前不支持带 SIP003 插件的 Shadowsocks 链接"; return 1; }
  fi
  without_query="${without_query%/}"

  local userinfo host_port credentials method password parsed_host parsed_port
  if [[ "$without_query" == *@* ]]; then
    userinfo="${without_query%%@*}"
    host_port="${without_query#*@}"
    if [[ "$userinfo" == *:* ]]; then
      credentials="$(url_decode "$userinfo")" || { warn "Shadowsocks 凭据编码无效"; return 1; }
    else
      credentials="$(base64_decode "$userinfo")" || { warn "Shadowsocks 凭据 Base64 编码无效"; return 1; }
    fi
  else
    local decoded
    decoded="$(base64_decode "$without_query")" || { warn "Shadowsocks 链接编码无效"; return 1; }
    [[ "$decoded" == *@* ]] || { warn "Shadowsocks 链接缺少服务器"; return 1; }
    credentials="${decoded%%@*}"
    host_port="${decoded#*@}"
  fi
  [[ "$credentials" == *:* ]] || { warn "Shadowsocks 链接缺少加密方式或密码"; return 1; }
  method="${credentials%%:*}"
  password="${credentials#*:}"
  parse_uri_host_port "$host_port" parsed_host parsed_port || { warn "Shadowsocks 服务器地址或端口无效"; return 1; }
  method="${method,,}"
  [[ "$method" =~ ^(2022-blake3-aes-128-gcm|2022-blake3-aes-256-gcm|2022-blake3-chacha20-poly1305|aes-128-gcm|aes-256-gcm|chacha20-poly1305|chacha20-ietf-poly1305|xchacha20-poly1305|xchacha20-ietf-poly1305)$ ]] \
    || { warn "Xray 不支持该 Shadowsocks 加密方式：$method"; return 1; }
  [[ -n "$password" && ${#password} -le 4096 ]] || { warn "Shadowsocks 密码无效"; return 1; }

  jq -n -c --arg tag "$tag" --arg address "$parsed_host" --argjson port "$parsed_port" \
    --arg method "$method" --arg password "$password" '
      {tag: $tag, protocol: "shadowsocks",
       settings: {address: $address, port: $port, method: $method, password: $password}}
    ' >"$candidate"
}

share_uri_to_json() {
  case "$1" in
    vless://*) vless_uri_to_json "$@" ;;
    vmess://*) vmess_uri_to_json "$@" ;;
    trojan://*) trojan_uri_to_json "$@" ;;
    ss://*) shadowsocks_uri_to_json "$@" ;;
    socks://*|socks5://*) socks_uri_to_json "$@" ;;
    http://*|https://*) http_uri_to_json "$@" ;;
    *) warn "支持 vless://、vmess://、trojan://、ss://、socks5:// 和 http:// 分享链接"; return 1 ;;
  esac
}

install_proxy_candidate() {
  local candidate="$1"
  local tag="$2"
  local target="${PROXY_DIR}/${tag}.json"
  [[ ! -e "$target" ]] \
    || { warn "代理 '${tag}' 已存在；请先删除或换一个名称"; return 1; }
  chmod 0600 "$candidate"
  mv "$candidate" "$target"
  if ! apply_manager_change; then
    rm -f -- "$target"
    return 1
  fi
  info "已添加第三方代理：$tag"
}

import_proxy_uri() {
  local uri default_name name tag candidate
  read -r -p '请粘贴分享链接（vless/vmess/trojan/ss/socks5/http，0 返回）：' uri || return 1
  [[ "$uri" != '0' ]] || return 0
  default_name="$(proxy_uri_default_name "$uri")"
  prompt_value_or_return name '代理名称' "$default_name" || return 0
  tag="$(normalize_proxy_tag "$name")" || return 1
  make_work_dir
  candidate="${WORK_DIR}/${tag}.json"
  share_uri_to_json "$uri" "$candidate" "$tag" || return 1
  install_proxy_candidate "$candidate" "$tag"
}

add_guided_proxy() {
  local protocol="$1"
  local name tag address port user password candidate
  prompt_value_or_return name '代理名称' "$protocol" || return 0
  tag="$(normalize_proxy_tag "$name")" || return 1
  read -r -p '服务器地址（0 返回）：' address || return 1
  [[ "$address" != '0' ]] || return 0
  read -r -p '服务器端口（0 返回）：' port || return 1
  [[ "$port" != '0' ]] || return 0
  validate_server_address "$address" || { warn "代理服务器地址无效"; return 1; }
  validate_port "$port" || { warn "代理服务器端口无效"; return 1; }
  port="$((10#$port))"
  read -r -p '用户名（留空表示无认证，0 返回）：' user || return 1
  [[ "$user" != '0' ]] || return 0
  password=''
  if [[ -n "$user" ]]; then
    read -r -s -p '密码：' password
    printf '\n'
  fi
  make_work_dir
  candidate="${WORK_DIR}/${tag}.json"
  jq -n -c --arg tag "$tag" --arg protocol "$protocol" --arg address "$address" \
    --argjson port "$port" --arg user "$user" --arg pass "$password" '
      {
        tag: $tag,
        protocol: $protocol,
        settings: {
          servers: [
            ({address: $address, port: $port}
              + if $user == "" then {} else {users: [{user: $user, pass: $pass}]} end)
          ]
        }
      }
    ' >"$candidate"
  install_proxy_candidate "$candidate" "$tag"
}

delete_proxy_outbound() {
  local tag target backup routes_backup
  select_proxy_tag tag || return 0
  target="${PROXY_DIR}/${tag}.json"
  [[ -f "$target" ]] || { warn "找不到代理：$tag"; return 1; }
  prompt_yes_no PROXY_DELETE_CONFIRM "删除 ${tag} 及其分流规则？" off
  [[ "$PROXY_DELETE_CONFIRM" == "on" ]] || { info "已取消"; return 0; }
  install -d -m 0700 "${BACKUP_DIR}/deleted-proxies"
  backup="${BACKUP_DIR}/deleted-proxies/${tag}-$(date -u +%Y%m%dT%H%M%SZ).json"
  make_work_dir
  routes_backup="${WORK_DIR}/routes.conf.backup"
  cp -a "$ROUTES_FILE" "$routes_backup"
  mv "$target" "$backup"
  remove_route_record "$tag"
  if ! apply_manager_change; then
    mv "$backup" "$target"
    cp -a "$routes_backup" "$ROUTES_FILE"
    return 1
  fi
  info "代理已删除；可恢复备份：$backup"
}

# ==============================================================================
# 10. Configuration & Service Generator
# ==============================================================================
write_config() {
  local output="$1"
  local warp_outbound='' imported_outbounds='' managed_rules=''
  if [[ "$WARP_ENABLED" == "on" ]]; then
    warp_outbound="$(json_warp_outbound)"
  fi
  imported_outbounds="$(json_imported_outbounds)"
  managed_rules="$(json_managed_route_rules)"

  local inbound_clients inbound_stream_settings
  if [[ "$NETWORK" == "xhttp" ]]; then
    inbound_clients='[{"id": "'"${SAVED_UUID}"'"}]'
    inbound_stream_settings='{
        "network": "xhttp",
        "security": "reality",
        "realitySettings": {
          "show": false,
          "dest": "'"${SNI}"':443",
          "xver": 0,
          "serverNames": ["'"${SNI}"'"],
          "privateKey": "'"${SAVED_REALITY_PRIVATE_KEY}"'",
          "shortIds": ["'"${SAVED_SHORT_ID}"'"]
        },
        "xhttpSettings": {
          "path": "'"${XHTTP_PATH}"'",
          "mode": "'"${XHTTP_MODE}"'"
        }
      }'
  else
    inbound_clients='[{"id": "'"${SAVED_UUID}"'", "flow": "xtls-rprx-vision"}]'
    inbound_stream_settings='{
        "network": "tcp",
        "security": "reality",
        "realitySettings": {
          "show": false,
          "dest": "'"${SNI}"':443",
          "xver": 0,
          "serverNames": ["'"${SNI}"'"],
          "privateKey": "'"${SAVED_REALITY_PRIVATE_KEY}"'",
          "shortIds": ["'"${SAVED_SHORT_ID}"'"],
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
      }'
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
        "clients": ${inbound_clients},
        "decryption": "none"
      },
      "streamSettings": ${inbound_stream_settings},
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
    },
    {
      "tag": "direct-v4",
      "protocol": "freedom",
      "settings": {
        "targetStrategy": "UseIPv4"
      }
    },
    {
      "tag": "direct-v6",
      "protocol": "freedom",
      "settings": {
        "targetStrategy": "UseIPv6"
      }
    }${warp_outbound}${imported_outbounds},
    {
      "tag": "block",
      "protocol": "blackhole",
      "settings": {}
    }
  ],
  "routing": {
    "domainStrategy": "IPIfNonMatch",
    "rules": [
${managed_rules}      {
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

install_geodata_files() {
  local source_dir="$1"
  install -d -m 0755 "$ASSET_DIR" || return 1
  atomic_install 0644 "${source_dir}/geoip.dat" "${ASSET_DIR}/geoip.dat" || return 1
  atomic_install 0644 "${source_dir}/geosite.dat" "${ASSET_DIR}/geosite.dat" || return 1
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

# ==============================================================================
# 11. Firewall Handlers
# ==============================================================================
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

url_encode() {
  local string="$1"
  local length="${#string}"
  local index char
  for (( index = 0; index < length; index++ )); do
    char="${string:index:1}"
    case "$char" in
      [a-zA-Z0-9.~_-]) printf '%s' "$char" ;;
      *) printf '%%%02X' "'$char" ;;
    esac
  done
}

client_uri() {
  [[ -f "$STATE_FILE" ]] || die "node state was not found; run install first"
  load_state
  [[ -n "$SAVED_SERVER_ADDRESS" && -n "$SAVED_PORT" && -n "$SAVED_UUID" \
    && -n "$SAVED_SNI" && -n "$SAVED_REALITY_PUBLIC_KEY" && -n "$SAVED_SHORT_ID" ]] \
    || die "node state is incomplete"

  if [[ "${SAVED_NETWORK:-tcp}" == "xhttp" ]]; then
    local enc_path
    enc_path="$(url_encode "${SAVED_XHTTP_PATH:-/xhttp}")"
    printf 'vless://%s@%s:%s?encryption=none&security=reality&sni=%s&fp=chrome&pbk=%s&sid=%s&type=xhttp&path=%s&mode=%s#xray-xhttp\n' \
      "$SAVED_UUID" "$(url_host "$SAVED_SERVER_ADDRESS")" "$SAVED_PORT" "$SAVED_SNI" \
      "$SAVED_REALITY_PUBLIC_KEY" "$SAVED_SHORT_ID" "$enc_path" "${SAVED_XHTTP_MODE:-auto}"
  else
    printf 'vless://%s@%s:%s?encryption=none&flow=xtls-rprx-vision&security=reality&sni=%s&fp=chrome&pbk=%s&sid=%s&type=tcp&headerType=none#xray-reality\n' \
      "$SAVED_UUID" "$(url_host "$SAVED_SERVER_ADDRESS")" "$SAVED_PORT" "$SAVED_SNI" \
      "$SAVED_REALITY_PUBLIC_KEY" "$SAVED_SHORT_ID"
  fi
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

rebuild_installed_configuration() {
  [[ -x "$XRAY_BIN" ]] || die "Xray is not installed; run the install action first"
  validate_settings
  create_service_user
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
}

prepare_manager_context() {
  require_root
  require_linux_systemd
  acquire_lock
  install_dependencies
  [[ -x "$XRAY_BIN" ]] || die "Xray is not installed; run the install action first"
  load_state
  apply_saved_defaults
  ensure_managed_state
  validate_settings
}

apply_manager_change() {
  if (
    local WORK_DIR=''
    trap cleanup EXIT
    rebuild_installed_configuration
  ); then
    info "Xray configuration was updated"
    return 0
  fi
  warn "the change was not activated"
  return 1
}

pause_menu() {
  [[ -t 0 ]] || return 0
  read -r -p '按 Enter 返回菜单...' _
}

# ==============================================================================
# 12. Interactive Sub-Managers & Views
# ==============================================================================
list_proxy_outbounds() {
  printf '%-5s %-28s %-14s %s\n' '编号' 'TAG' '协议' '服务器'
  [[ -d "$PROXY_DIR" ]] || { printf '%s\n' '(暂无第三方代理)'; return 0; }
  local proxy_file tag protocol server index=0
  local files=()
  shopt -s nullglob
  files=("${PROXY_DIR}"/proxy-*.json)
  shopt -u nullglob
  for proxy_file in "${files[@]}"; do
    ((index += 1))
    tag="$(basename "$proxy_file" .json)"
    protocol="$(jq -r '.protocol // "?"' "$proxy_file")"
    server="$(jq -r '.settings.address // .settings.servers[0].address // .settings.vnext[0].address // .settings.peers[0].endpoint // "-"' "$proxy_file")"
    printf '%-5s %-28s %-14s %s\n' "${index})" "$tag" "$protocol" "$server"
  done
  (( index > 0 )) || printf '%s\n' '(暂无第三方代理)'
}

list_available_outbounds() {
  local index=1
  printf '  %-5s %-28s %s\n' "${index})" direct '直连（默认出口策略）'
  ((index += 1))
  printf '  %-5s %-28s %s\n' "${index})" direct-v4 '直连 IPv4 出口 (UseIPv4)'
  ((index += 1))
  printf '  %-5s %-28s %s\n' "${index})" direct-v6 '直连 IPv6 出口 (UseIPv6)'
  ((index += 1))
  printf '  %-5s %-28s %s\n' "${index})" block '阻止匹配流量'
  ((index += 1))
  if [[ "$WARP_ENABLED" == "on" ]]; then
    printf '  %-5s %-28s %s\n' "${index})" warp 'Cloudflare WARP'
  else
    printf '  %-5s %-28s %s\n' "${index})" warp 'Cloudflare WARP（当前停用）'
  fi
  ((index += 1))
  local proxy_file tag protocol
  local files=()
  shopt -s nullglob
  files=("${PROXY_DIR}"/proxy-*.json)
  shopt -u nullglob
  for proxy_file in "${files[@]}"; do
    tag="$(basename "$proxy_file" .json)"
    protocol="$(jq -r '.protocol // "?"' "$proxy_file")"
    printf '  %-5s %-28s 第三方 %s 代理\n' "${index})" "$tag" "$protocol"
    ((index += 1))
  done
}

select_outbound_tag() {
  local variable_name="$1"
  local -a tags=(direct direct-v4 direct-v6 block warp)
  local proxy_file candidate_tag choice
  local files=()
  shopt -s nullglob
  files=("${PROXY_DIR}"/proxy-*.json)
  shopt -u nullglob
  for proxy_file in "${files[@]}"; do
    candidate_tag="$(basename "$proxy_file" .json)"
    validate_outbound_tag "$candidate_tag" && tags+=("$candidate_tag")
  done

  while true; do
    list_available_outbounds
    printf '  0)    返回\n'
    read -r -p '请选择出口编号：' choice || return 1
    [[ "$choice" != "0" ]] || return 1
    if [[ "$choice" =~ ^[0-9]+$ ]] \
      && (( 10#$choice >= 1 && 10#$choice <= ${#tags[@]} )); then
      printf -v "$variable_name" '%s' "${tags[$((10#$choice - 1))]}"
      return 0
    fi
    warn "无效选项"
  done
}

select_proxy_tag() {
  local variable_name="$1"
  local proxy_file candidate_tag choice
  local -a tags=() files=()
  shopt -s nullglob
  files=("${PROXY_DIR}"/proxy-*.json)
  shopt -u nullglob
  for proxy_file in "${files[@]}"; do
    candidate_tag="$(basename "$proxy_file" .json)"
    validate_outbound_tag "$candidate_tag" && tags+=("$candidate_tag")
  done
  (( ${#tags[@]} > 0 )) || { warn "暂无可选择的第三方代理"; return 1; }

  while true; do
    list_proxy_outbounds
    printf '0) 返回\n'
    read -r -p '请选择代理编号：' choice || return 1
    [[ "$choice" != "0" ]] || return 1
    if [[ "$choice" =~ ^[0-9]+$ ]] \
      && (( 10#$choice >= 1 && 10#$choice <= ${#tags[@]} )); then
      printf -v "$variable_name" '%s' "${tags[$((10#$choice - 1))]}"
      return 0
    fi
    warn "无效选项"
  done
}

route_matcher_label() {
  case "$1" in
    geosite:*) printf 'Geosite：%s\n' "${1#geosite:}" ;;
    domain:*) printf '域名（含子域名）：%s\n' "${1#domain:}" ;;
    full:*) printf '精确域名：%s\n' "${1#full:}" ;;
    ip:*) printf 'IP/CIDR：%s\n' "${1#ip:}" ;;
    geoip:*) printf 'GeoIP：%s\n' "${1#geoip:}" ;;
    *) printf '%s\n' "$1" ;;
  esac
}

list_route_records() {
  printf '%-5s %-28s %s\n' '编号' '出口' '状态 / 匹配项'
  if [[ ! -s "$ROUTES_FILE" ]]; then
    printf '%s\n' '(暂无自定义分流；未匹配流量使用 direct)'
    return 0
  fi
  local outbound_tag matchers state token index=0 matcher_index
  local -a tokens=()
  while IFS='|' read -r outbound_tag matchers; do
    [[ -n "$outbound_tag" && -n "$matchers" ]] || continue
    ((index += 1))
    state='启用'
    outbound_available "$outbound_tag" || state='停用'
    printf '%-5s %-28s [%s]\n' "${index})" "$outbound_tag" "$state"
    matcher_index=0
    IFS=',' read -r -a tokens <<<"$matchers"
    for token in "${tokens[@]}"; do
      ((matcher_index += 1))
      printf '      %s. %s\n' "$matcher_index" "$(route_matcher_label "$token")"
    done
  done <"$ROUTES_FILE"
}

select_route_outbound() {
  local variable_name="$1"
  local record_tag record_matchers choice
  local -a tags=()
  while IFS='|' read -r record_tag record_matchers; do
    [[ -n "$record_tag" && -n "$record_matchers" ]] && tags+=("$record_tag")
  done <"$ROUTES_FILE"
  (( ${#tags[@]} > 0 )) || { warn "暂无可编辑的分流规则"; return 1; }
  while true; do
    list_route_records
    printf '0) 返回\n'
    read -r -p '请选择规则编号：' choice || return 1
    [[ "$choice" != "0" ]] || return 1
    if [[ "$choice" =~ ^[0-9]+$ ]] \
      && (( 10#$choice >= 1 && 10#$choice <= ${#tags[@]} )); then
      printf -v "$variable_name" '%s' "${tags[$((10#$choice - 1))]}"
      return 0
    fi
    warn "无效选项"
  done
}

prompt_route_matchers() {
  local variable_name="$1"
  local selected_type raw_values normalized_values
  select_matcher_type selected_type || return 1
  read -r -p '请输入一个或多个值（逗号分隔，0 返回）：' raw_values || return 1
  [[ "$raw_values" != '0' ]] || return 1
  if ! normalized_values="$(normalize_matchers_for_type "$selected_type" "$raw_values")"; then
    warn "匹配项格式无效，未修改分流规则"
    return 1
  fi
  printf -v "$variable_name" '%s' "$normalized_values"
}

route_record_exists() {
  route_record_matchers "$1" >/dev/null 2>&1
}

move_route_record() {
  local old_tag="$1"
  local new_tag="$2"
  validate_outbound_tag "$new_tag" || die "invalid route outbound tag: $new_tag"
  [[ "$old_tag" != "$new_tag" ]] || return 0
  route_record_exists "$new_tag" && return 2

  local existing_matchers temporary
  existing_matchers="$(route_record_matchers "$old_tag")" || return 1
  temporary="${ROUTES_FILE}.new"
  awk -F'|' -v tag="$old_tag" '$1 != tag && NF == 2 {print $0}' "$ROUTES_FILE" >"$temporary"
  printf '%s|%s\n' "$new_tag" "$existing_matchers" >>"$temporary"
  chmod 0600 "$temporary"
  mv -f "$temporary" "$ROUTES_FILE"
}

prepare_routes_backup() {
  local variable_name="$1"
  local generated_backup
  make_work_dir
  generated_backup="${WORK_DIR}/routes.conf.backup"
  cp -a "$ROUTES_FILE" "$generated_backup"
  printf -v "$variable_name" '%s' "$generated_backup"
}

activate_route_change() {
  local backup_path="$1"
  if apply_manager_change; then
    return 0
  fi
  cp -a "$backup_path" "$ROUTES_FILE"
  warn "分流规则已恢复到修改前状态"
  return 1
}

add_routing_rule() {
  local selected_outbound new_matchers backup_path existing_matchers=''
  select_outbound_tag selected_outbound || return 0
  existing_matchers="$(route_record_matchers "$selected_outbound" 2>/dev/null || true)"
  if [[ -n "$existing_matchers" ]]; then
    info "${selected_outbound} 已有规则；新匹配项将合并到现有规则"
  fi
  prompt_route_matchers new_matchers || return 0
  prepare_routes_backup backup_path
  add_route_matchers "$selected_outbound" "$new_matchers"
  activate_route_change "$backup_path"
}

replace_routing_matchers() {
  local selected_outbound="$1"
  local replacement_matchers backup_path
  prompt_route_matchers replacement_matchers || return 0
  prepare_routes_backup backup_path
  set_route_record "$selected_outbound" "$replacement_matchers"
  activate_route_change "$backup_path"
}

append_routing_matchers() {
  local selected_outbound="$1"
  local new_matchers backup_path
  prompt_route_matchers new_matchers || return 0
  prepare_routes_backup backup_path
  add_route_matchers "$selected_outbound" "$new_matchers"
  activate_route_change "$backup_path"
}

delete_routing_matcher() {
  local selected_outbound="$1"
  local selected_matcher matchers backup_path
  select_route_matcher selected_matcher "$selected_outbound" || return 0
  matchers="$(route_record_matchers "$selected_outbound")" || return 1
  if [[ "$matchers" != *,* ]]; then
    prompt_yes_no ROUTE_MATCHER_DELETE_CONFIRM '删除最后一个匹配项会同时删除整条规则，继续？' off
    [[ "$ROUTE_MATCHER_DELETE_CONFIRM" == 'on' ]] || { info '已取消'; return 0; }
  fi
  prepare_routes_backup backup_path
  remove_route_matcher "$selected_outbound" "$selected_matcher"
  activate_route_change "$backup_path"
}

move_routing_rule() {
  local current_outbound="$1"
  local new_outbound backup_path move_status
  select_outbound_tag new_outbound || return 0
  [[ "$new_outbound" != "$current_outbound" ]] || { info '出口未变化'; return 0; }
  if route_record_exists "$new_outbound"; then
    warn "${new_outbound} 已有分流规则；请先编辑或删除该规则"
    return 0
  fi
  prepare_routes_backup backup_path
  move_status=0
  move_route_record "$current_outbound" "$new_outbound" || move_status=$?
  if (( move_status != 0 )); then
    cp -a "$backup_path" "$ROUTES_FILE"
    warn "无法修改规则出口"
    return 1
  fi
  activate_route_change "$backup_path"
}

edit_routing_rule() {
  local selected_outbound choice
  select_route_outbound selected_outbound || return 0
  while route_record_exists "$selected_outbound"; do
    printf '\n编辑规则：%s\n' "$selected_outbound"
    cat <<'EOF'
  1) 替换全部匹配项
  2) 添加匹配项
  3) 删除匹配项
  4) 修改出口
  0) 返回分流菜单
EOF
    read -r -p '请选择：' choice || return 0
    case "$choice" in
      1) replace_routing_matchers "$selected_outbound"; pause_menu ;;
      2) append_routing_matchers "$selected_outbound"; pause_menu ;;
      3) delete_routing_matcher "$selected_outbound"; pause_menu ;;
      4)
        move_routing_rule "$selected_outbound"
        pause_menu
        return 0
        ;;
      0) return 0 ;;
      *) warn "无效选项"; pause_menu ;;
    esac
  done
}

delete_routing_rule() {
  local selected_outbound backup_path
  select_route_outbound selected_outbound || return 0
  prompt_yes_no ROUTE_DELETE_CONFIRM "删除 ${selected_outbound} 的全部分流？" off
  [[ "$ROUTE_DELETE_CONFIRM" == 'on' ]] || { info '已取消'; return 0; }
  prepare_routes_backup backup_path
  remove_route_record "$selected_outbound"
  activate_route_change "$backup_path"
}

select_route_matcher() {
  local variable_name="$1"
  local outbound_tag="$2"
  local matchers choice index
  matchers="$(route_record_matchers "$outbound_tag")" || return 1
  local -a matcher_values=()
  IFS=',' read -r -a matcher_values <<<"$matchers"
  while true; do
    printf '\n%s 的匹配项\n' "$outbound_tag"
    for index in "${!matcher_values[@]}"; do
      printf '  %s) %s\n' "$((index + 1))" "$(route_matcher_label "${matcher_values[$index]}")"
    done
    printf '  0) 返回\n'
    read -r -p '请选择要删除的匹配项：' choice || return 1
    [[ "$choice" != "0" ]] || return 1
    if [[ "$choice" =~ ^[0-9]+$ ]] \
      && (( 10#$choice >= 1 && 10#$choice <= ${#matcher_values[@]} )); then
      printf -v "$variable_name" '%s' "${matcher_values[$((10#$choice - 1))]}"
      return 0
    fi
    warn "无效选项"
  done
}

select_matcher_type() {
  local variable_name="$1"
  local choice
  while true; do
    cat <<'EOF'
  1) Geosite
  2) 域名（同时匹配子域名）
  3) IP 或 CIDR
  0) 返回
EOF
    read -r -p '请选择匹配类型：' choice || return 1
    case "$choice" in
      1) printf -v "$variable_name" '%s' geosite; return 0 ;;
      2) printf -v "$variable_name" '%s' domain; return 0 ;;
      3) printf -v "$variable_name" '%s' ip; return 0 ;;
      0) return 1 ;;
      *) warn "无效选项" ;;
    esac
  done
}

run_warp_manager() {
  [[ "${1:-}" == 'prepared' ]] || prepare_manager_context
  if (( NON_INTERACTIVE == 1 )) || [[ ! -t 0 ]]; then
    [[ "$WARP_ENABLED" == "on" || "$WARP_ENABLED" == "off" ]] \
      || die "the warp action requires --warp on or --warp off in non-interactive mode"
    apply_manager_change
    return
  fi

  while true; do
    printf '\nWARP 出口管理（当前：%s）\n' "$WARP_ENABLED"
    cat <<'EOF'
  1) 启用 WARP 出口
  2) 停用 WARP 出口（保留凭据和分流规则）
  3) 查看 WARP 配置状态
  0) 返回上一级
EOF
    local choice
    read -r -p '请选择：' choice
    case "$choice" in
      1)
        WARP_ENABLED='on'
        if apply_manager_change; then
          info "WARP 已启用；可在分流规则中添加 Geosite、域名或 IP"
        else
          load_state
          WARP_ENABLED="${SAVED_WARP_ENABLED:-off}"
        fi
        pause_menu
        ;;
      2)
        WARP_ENABLED='off'
        if ! apply_manager_change; then
          load_state
          WARP_ENABLED="${SAVED_WARP_ENABLED:-on}"
        fi
        pause_menu
        ;;
      3)
        if [[ -s "${WARP_DIR}/wgcf-profile.conf" ]]; then
          printf 'Profile: ready (%s)\n' "${WARP_DIR}/wgcf-profile.conf"
        else
          printf 'Profile: not registered\n'
        fi
        pause_menu
        ;;
      0) return ;;
      *) warn "invalid menu selection"; pause_menu ;;
    esac
  done
}

run_routing_manager() {
  prepare_manager_context
  [[ -t 0 && $NON_INTERACTIVE -eq 0 ]] || die "routing management requires an interactive terminal"
  while true; do
    printf '\n分流规则管理\n'
    cat <<'EOF'
  1) 查看分流规则
  2) 添加规则
  3) 编辑规则
  4) 删除规则
  5) 查看可用出口 (Direct V4/V6/WARP/代理)
  0) 返回主菜单
EOF
    local choice
    read -r -p '请选择：' choice
    case "$choice" in
      1) list_route_records; pause_menu ;;
      2) add_routing_rule; pause_menu ;;
      3) edit_routing_rule ;;
      4) delete_routing_rule; pause_menu ;;
      5) list_available_outbounds; pause_menu ;;
      0) return ;;
      *) warn "invalid menu selection"; pause_menu ;;
    esac
  done
}

reload_manager_settings() {
  PORT=''
  SNI=''
  SERVER_ADDRESS=''
  IP_PREFERENCE=''
  DIRECT_STRATEGY=''
  NETWORK=''
  XHTTP_PATH=''
  XHTTP_MODE=''
  WARP_ENABLED=''
  WARP_GEOSITES=''
  FIREWALL_MODE=''
  load_state
  apply_saved_defaults
}

apply_edited_setting() {
  if apply_manager_change; then
    return 0
  fi
  reload_manager_settings
  return 1
}

run_settings_manager() {
  prepare_manager_context
  while true; do
    printf '\n节点与传输设置\n'
    printf '  入站端口：%s/tcp\n' "$PORT"
    printf '  REALITY SNI：%s\n' "$SNI"
    printf '  传输协议：%s\n' "$NETWORK"
    if [[ "$NETWORK" == "xhttp" ]]; then
      printf '  XHTTP 路径：%s (模式: %s)\n' "$XHTTP_PATH" "$XHTTP_MODE"
    fi
    printf '  客户端地址：%s\n' "${SERVER_ADDRESS:-自动检测}"
    printf '  Direct 出口策略：%s\n' "$(direct_strategy)"
    printf '  全局 IP 优先级：IPv%s\n' "$IP_PREFERENCE"
    printf '  防火墙：%s\n' "$FIREWALL_MODE"
    printf '  WARP：%s\n' "$WARP_ENABLED"
    cat <<'EOF'

  1) 修改入站端口
  2) 修改 REALITY SNI
  3) 修改传输协议 (TCP / XHTTP)
  4) 修改客户端公网地址
  5) 修改 Direct 直连出口策略 (IPv4 / IPv6 优先/仅限)
  6) 修改全局 IP 优先级 (IPv4 / IPv6)
  7) 修改防火墙模式
  8) 管理 WARP 出口
  9) 重新生成 UUID 和 REALITY 密钥
  0) 返回主菜单
EOF
    local choice value previous
    read -r -p '请选择：' choice
    case "$choice" in
      1)
        previous="$PORT"
        prompt_value_or_return value '新的入站 TCP 端口' "$PORT" || continue
        validate_port "$value" || { warn "端口须为 1-65535 的整数"; pause_menu; continue; }
        value="$((10#$value))"
        PORT="$value"
        if apply_edited_setting; then
          if ! (open_firewall_port); then
            warn "端口已修改，但自动放行防火墙失败，请手动放行 TCP ${PORT}"
          fi
        else
          PORT="$previous"
        fi
        pause_menu
        ;;
      2)
        previous="$SNI"
        prompt_value_or_return value '新的 REALITY SNI 域名' "$SNI" || continue
        validate_hostname "$value" || { warn "SNI 必须是有效 DNS 域名"; pause_menu; continue; }
        SNI="$value"
        check_reality_target "$XRAY_BIN"
        apply_edited_setting || SNI="$previous"
        pause_menu
        ;;
      3)
        previous="$NETWORK"
        select_transport_network value "$NETWORK" || continue
        NETWORK="$value"
        if [[ "$NETWORK" == "xhttp" ]]; then
          prompt_value_or_return XHTTP_PATH 'XHTTP 路径' "$XHTTP_PATH" || { NETWORK="$previous"; continue; }
        fi
        apply_edited_setting || NETWORK="$previous"
        pause_menu
        ;;
      4)
        previous="$SERVER_ADDRESS"
        prompt_value_or_return value '客户端链接使用的公网 IP/域名' "$SERVER_ADDRESS" || continue
        validate_server_address "$value" || { warn "公网 IP/域名无效"; pause_menu; continue; }
        SERVER_ADDRESS="$value"
        apply_edited_setting || SERVER_ADDRESS="$previous"
        pause_menu
        ;;
      5)
        previous="$DIRECT_STRATEGY"
        select_direct_strategy value "${DIRECT_STRATEGY:-$(direct_strategy)}" || continue
        DIRECT_STRATEGY="$value"
        apply_edited_setting || DIRECT_STRATEGY="$previous"
        pause_menu
        ;;
      6)
        previous="$IP_PREFERENCE"
        select_ip_preference value "$IP_PREFERENCE" || continue
        IP_PREFERENCE="$value"
        apply_edited_setting || IP_PREFERENCE="$previous"
        pause_menu
        ;;
      7)
        previous="$FIREWALL_MODE"
        select_firewall_mode value "$FIREWALL_MODE" || continue
        FIREWALL_MODE="$value"
        if apply_edited_setting; then
          if ! (open_firewall_port); then
            warn "防火墙自动配置失败，请手动检查 TCP ${PORT}"
          fi
        else
          FIREWALL_MODE="$previous"
        fi
        pause_menu
        ;;
      8)
        run_warp_manager prepared
        reload_manager_settings
        ;;
      9)
        warn "重新生成后，所有旧客户端链接都会失效"
        prompt_yes_no IDENTITY_CONFIRM '确认重新生成节点身份？' off
        [[ "$IDENTITY_CONFIRM" == 'on' ]] || { info "已取消"; continue; }
        REGENERATE_IDENTITY=1
        generate_identity "$XRAY_BIN"
        if apply_edited_setting; then
          REGENERATE_IDENTITY=0
          printf '\n新的客户端链接：\n'
          client_uri
        else
          REGENERATE_IDENTITY=0
        fi
        pause_menu
        ;;
      0) return ;;
      *) warn "无效选项"; pause_menu ;;
    esac
  done
}

run_proxy_manager() {
  prepare_manager_context
  [[ -t 0 && $NON_INTERACTIVE -eq 0 ]] || die "proxy management requires an interactive terminal"
  while true; do
    printf '\n第三方代理出口管理\n'
    cat <<'EOF'
  1) 查看已导入代理
  2) 导入分享链接（VLESS / VMess / Trojan / SS / SOCKS5 / HTTP）
  3) 向导添加 SOCKS5 代理
  4) 向导添加 HTTP 代理
  5) 删除已导入代理
  0) 返回主菜单
EOF
    local choice
    read -r -p '请选择：' choice
    case "$choice" in
      1) list_proxy_outbounds; pause_menu ;;
      2) import_proxy_uri || warn '分享链接未导入'; pause_menu ;;
      3) warn 'SOCKS5 does not encrypt public-network traffic'; add_guided_proxy socks || warn 'SOCKS5 代理未添加'; pause_menu ;;
      4) warn 'HTTP proxy does not encrypt public-network traffic'; add_guided_proxy http || warn 'HTTP 代理未添加'; pause_menu ;;
      5) delete_proxy_outbound || warn '代理未删除'; pause_menu ;;
      0) return ;;
      *) warn "invalid menu selection"; pause_menu ;;
    esac
  done
}

# ==============================================================================
# 13. High-Level Core Actions (Install, Configure, Update, Geodata, Status, etc.)
# ==============================================================================
run_install() {
  require_root
  require_linux_systemd
  load_state
  if ! apply_defaults_and_prompt; then
    info "已取消安装，未修改现有配置"
    return 0
  fi
  acquire_lock
  install_dependencies
  ensure_managed_state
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
  if (( NON_INTERACTIVE == 0 && CONFIG_OPTION_EXPLICIT == 0 )) && [[ -t 0 ]]; then
    run_settings_manager
    return
  fi
  require_root
  require_linux_systemd
  acquire_lock
  install_dependencies
  [[ -x "$XRAY_BIN" ]] || die "Xray is not installed; run the install action first"
  load_state
  apply_saved_defaults
  ensure_managed_state
  validate_settings
  [[ -n "$SERVER_ADDRESS" ]] || detect_public_address
  create_service_user
  generate_identity "$XRAY_BIN"
  rebuild_installed_configuration
  open_firewall_port
  info "Xray configuration was updated"
  printf '\nClient URI:\n'
  client_uri
}

recent_xray_versions() {
  github_json 'https://api.github.com/repos/XTLS/Xray-core/releases?per_page=12' \
    | tr ',' '\n' \
    | sed -nE 's/^[[:space:]]*"tag_name":[[:space:]]*"([^"]+)".*/\1/p' \
    | head -n 12
}

select_xray_version() {
  local variable_name="$1"
  local version choice index
  local -a versions=(latest)
  while IFS= read -r version; do
    [[ -n "$version" ]] && versions+=("$version")
  done < <(recent_xray_versions)

  while true; do
    printf '\n可用 Xray Core 版本列表：\n'
    printf '  1) latest（最新稳定版）\n'
    for ((index = 1; index < ${#versions[@]}; index++)); do
      printf '  %s) %s\n' "$((index + 1))" "${versions[$index]}"
    done
    printf '  0) 返回\n'
    read -r -p '请选择目标版本编号 [1]：' choice || return 1
    choice="${choice:-1}"
    [[ "$choice" != '0' ]] || return 1
    if [[ "$choice" =~ ^[0-9]+$ ]] \
      && (( 10#$choice >= 1 && 10#$choice <= ${#versions[@]} )); then
      printf -v "$variable_name" '%s' "${versions[$((10#$choice - 1))]}"
      return 0
    fi
    warn "无效选项"
  done
}

run_update() {
  require_root
  require_linux_systemd
  acquire_lock
  install_dependencies
  [[ -x "$XRAY_BIN" ]] || die "Xray is not installed; run the install action first"

  local current_version
  current_version="$("$XRAY_BIN" version 2>/dev/null | awk 'NR == 1 {print $2}')"
  printf '\n当前已安装 Xray 版本：%s\n' "${current_version:-未知}"

  if (( NON_INTERACTIVE == 0 && XRAY_VERSION_EXPLICIT == 0 )) && [[ -t 0 ]]; then
    if ! select_xray_version XRAY_VERSION; then
      info "已取消版本更新"
      return 0
    fi
  fi

  download_xray_release
  if [[ -f "$CONFIG_FILE" ]]; then
    validate_config "${XRAY_RELEASE_DIR}/xray" "$CONFIG_FILE" "$XRAY_RELEASE_DIR"
  fi
  local snapshot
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

run_update_geodata() {
  require_root
  require_linux_systemd
  acquire_lock
  install_dependencies
  make_work_dir
  local geo_dir="${WORK_DIR}/geodata"
  download_geofiles "$geo_dir"

  if [[ -x "$XRAY_BIN" && -f "$CONFIG_FILE" ]]; then
    validate_config "$XRAY_BIN" "$CONFIG_FILE" "$geo_dir"
  fi

  local snapshot
  snapshot="$(snapshot_existing_installation)"
  if ! install_geodata_files "$geo_dir"; then
    restore_snapshot "$snapshot"
    die "failed to install GeoFiles; previous files restored"
  fi

  if systemctl is-active --quiet xray.service 2>/dev/null; then
    systemctl restart xray.service || warn "failed to restart Xray service after geodata update"
  fi
  info "GeoFiles (geoip.dat & geosite.dat) updated successfully"
}

validate_recursive_removal_target() {
  local target="$1"
  [[ "$target" == /* ]] || return 1
  local resolved="$target"
  if command -v readlink >/dev/null 2>&1; then
    resolved="$(readlink -m -- "$target")" || return 1
  fi
  case "$resolved" in
    /|/bin|/boot|/dev|/etc|/home|/lib|/lib64|/opt|/proc|/root|/run|/sbin|/srv|/sys|/tmp|/usr|/usr/local|/var)
      return 1
      ;;
  esac
  [[ "$resolved" == */*/* ]]
}

validate_managed_file_target() {
  local target="$1"
  local expected_name="$2"
  [[ "$target" == /* && "$(basename -- "$target")" == "$expected_name" ]]
}

remove_managed_files() {
  validate_recursive_removal_target "$STATE_DIR" \
    || die "refusing unsafe state-directory removal target: $STATE_DIR"
  validate_managed_file_target "$SERVICE_FILE" 'xray.service' \
    || die "refusing unsafe service-file removal target: $SERVICE_FILE"
  validate_managed_file_target "$CONFIG_FILE" 'config.json' \
    || die "refusing unsafe config-file removal target: $CONFIG_FILE"
  validate_managed_file_target "$XRAY_BIN" 'xray' \
    || die "refusing unsafe Xray binary removal target: $XRAY_BIN"
  validate_managed_file_target "$WGCF_BIN" 'wgcf' \
    || die "refusing unsafe wgcf binary removal target: $WGCF_BIN"

  rm -f -- "$SERVICE_FILE" "$CONFIG_FILE" "$XRAY_BIN" \
    "${ASSET_DIR}/geoip.dat" "${ASSET_DIR}/geosite.dat" "$WGCF_BIN" \
    "${SERVICE_FILE}.xray-node-new" "${CONFIG_FILE}.xray-node-new" \
    "${XRAY_BIN}.xray-node-new" "${ASSET_DIR}/geoip.dat.xray-node-new" \
    "${ASSET_DIR}/geosite.dat.xray-node-new" "$WGCF_BIN.xray-node-new"
  rm -rf -- "$STATE_DIR"

  rmdir -- "$CONFIG_DIR" 2>/dev/null || true
  rmdir -- "$ASSET_DIR" 2>/dev/null || true
  rmdir -- "$(dirname "$WGCF_BIN")" 2>/dev/null || true
}

run_uninstall() {
  require_root
  require_linux_systemd
  acquire_lock
  if [[ ! -f "$STATE_FILE" ]]; then
    info "未发现由本脚本管理的安装，未删除任何文件"
    return 0
  fi
  load_state

  if (( NON_INTERACTIVE == 0 )) && [[ -t 0 ]]; then
    cat <<EOF

将停止 Xray，并清除：
  ${SERVICE_FILE}
  ${CONFIG_FILE}
  ${XRAY_BIN}
  ${ASSET_DIR}/geoip.dat、geosite.dat
  ${STATE_DIR}（含 WARP/代理凭据与备份）

不会自动删除无法确认归属的防火墙规则或 xray 系统用户。
EOF
    local confirmation
    read -r -p '输入 UNINSTALL 确认，输入 0 返回：' confirmation
    [[ "$confirmation" != '0' ]] || { info "已取消卸载"; return 0; }
    [[ "$confirmation" == 'UNINSTALL' ]] || { warn "确认文本不匹配，已取消"; return 0; }
  elif (( CONFIRM_UNINSTALL != 1 )); then
    die "non-interactive uninstall requires --yes"
  fi

  systemctl disable --now xray.service >/dev/null 2>&1 \
    || warn "Xray 服务未运行或无法停用，继续清理托管文件"
  remove_managed_files
  systemctl daemon-reload
  systemctl reset-failed xray.service >/dev/null 2>&1 || true
  info "Xray 节点及脚本托管数据已清除"
  warn "如曾由脚本放行端口，请确认无其他服务使用后再通过现有防火墙工具删除对应规则"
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
    printf 'Port: %s/tcp\nSNI: %s\nNetwork: %s\nDirect Strategy: %s\nIP preference: IPv%s first\nWARP: %s\n' \
      "$SAVED_PORT" "$SAVED_SNI" "${SAVED_NETWORK:-tcp}" "${SAVED_DIRECT_STRATEGY:-$(direct_strategy)}" "$SAVED_IP_PREFERENCE" "$SAVED_WARP_ENABLED"
    [[ -s "$ROUTES_FILE" ]] && printf 'Routing rules: %s\n' "$(awk -F'|' 'NF == 2 {count++} END {print count + 0}' "$ROUTES_FILE")"
    if [[ -d "$PROXY_DIR" ]]; then
      local proxy_count
      proxy_count="$(find "$PROXY_DIR" -maxdepth 1 -type f -name 'proxy-*.json' | wc -l | tr -d ' ')"
      printf 'Imported proxies: %s\n' "$proxy_count"
    fi
  fi
}

run_versions() {
  recent_xray_versions
}

dispatch_action() {
  case "$ACTION" in
    install) run_install ;;
    configure) run_configure ;;
    update) run_update ;;
    geodata) run_update_geodata ;;
    warp) run_warp_manager ;;
    routing) run_routing_manager ;;
    proxy) run_proxy_manager ;;
    status) run_status ;;
    client) require_root; client_uri ;;
    versions) run_versions ;;
    uninstall) run_uninstall ;;
  esac
}

# ==============================================================================
# 14. Main Interactive Menu & Program Entry
# ==============================================================================
interactive_main_menu() {
  while true; do
    cat <<'EOF'

========================================
  Xray 节点管理 (VLESS REALITY / XHTTP)
========================================
  1) 一键安装 / 重装节点
  2) 节点与传输设置 (端口/SNI/传输协议/出口策略)
  3) 分流规则管理 (Direct V4/V6/WARP/代理分流)
  4) 第三方代理出口管理 (导入链接 / SOCKS5 / HTTP)
  5) WARP 出口管理 (开关 / 状态 / 分流)
  6) 更新 GeoFiles (GeoIP & GeoSite 规则库)
  7) Xray Core 版本管理与更新 (查看/升级/切换)
  8) 查看运行状态与配置
  9) 显示客户端连接链接
 10) 一键卸载并清除节点
  0) 退出
EOF
    local choice selected_action
    read -r -p '请选择 [1]：' choice
    case "${choice:-1}" in
      1) selected_action='install' ;;
      2) selected_action='configure' ;;
      3) selected_action='routing' ;;
      4) selected_action='proxy' ;;
      5) selected_action='warp' ;;
      6) selected_action='geodata' ;;
      7) selected_action='update' ;;
      8) selected_action='status' ;;
      9) selected_action='client' ;;
      10) selected_action='uninstall' ;;
      0) info 'bye'; return 0 ;;
      *) warn "invalid menu selection"; pause_menu; continue ;;
    esac

    if ! (
      ACTION="$selected_action"
      local WORK_DIR=''
      trap cleanup EXIT
      dispatch_action
    ); then
      warn "operation failed; returning to the main menu"
    fi
    case "$selected_action" in
      configure|warp|routing|proxy) ;;
      *) pause_menu ;;
    esac
  done
}

main() {
  parse_args "$@"
  if (( NON_INTERACTIVE == 0 && ACTION_EXPLICIT == 0 )) && [[ -t 0 ]]; then
    interactive_main_menu
  else
    dispatch_action
  fi
}

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
  main "$@"
fi
