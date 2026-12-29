#!/usr/bin/env bash
#
# xray-atrust — one-click Xray VLESS + WebSocket + TLS node
# SNI/Host masquerades as a-trust.at (Red Bull zero-rating domain).
#
# Repository: https://github.com/bq328/xray-atrust
#

set -Eeuo pipefail

APP_NAME="xray-atrust"
VERSION="1.2.0"
DEFAULT_DOMAIN="a-trust.at"
TELEGRAM_K_DOMAIN="kws2.web.telegram.org"
TELEGRAM_Z_DOMAIN="zws2.web.telegram.org"
DEFAULT_PORT="443"
DEFAULT_PATH="/ws"

XRAY_DIR="/usr/local/etc/xray"
XRAY_CONFIG="${XRAY_DIR}/config.json"
XRAY_CERT="${XRAY_DIR}/atrust-cert.pem"
XRAY_KEY="${XRAY_DIR}/atrust-key.pem"
META_DIR="/etc/xray-atrust"
META_FILE="${META_DIR}/meta.env"
CLIENT_JSON="${META_DIR}/client.json"
XRAY_INSTALL_URL="https://github.com/XTLS/Xray-install/raw/main/install-release.sh"
XRAY_BIN=""

if [[ -t 1 ]]; then
  c_reset=$'\033[0m'
  c_blue=$'\033[34m'
  c_green=$'\033[32m'
  c_yellow=$'\033[33m'
  c_red=$'\033[31m'
else
  c_reset=""
  c_blue=""
  c_green=""
  c_yellow=""
  c_red=""
fi

log()  { printf '%s[%s]%s %s\n' "${c_blue}" "${APP_NAME}" "${c_reset}" "$*"; }
ok()   { printf '%s[%s]%s %s\n' "${c_green}" "${APP_NAME}" "${c_reset}" "$*"; }
warn() { printf '%s[%s]%s %s\n' "${c_yellow}" "${APP_NAME}" "${c_reset}" "$*" >&2; }
die()  { printf '%s[%s]%s %s\n' "${c_red}" "${APP_NAME}" "${c_reset}" "$*" >&2; exit 1; }

on_err() {
  local line="${1:-?}"
  local code="${2:-1}"
  printf '\n%s[%s]%s 第 %s 行执行失败（退出码 %s）。\n' \
    "${c_red}" "${APP_NAME}" "${c_reset}" "${line}" "${code}" >&2
}
trap 'on_err "${LINENO}" "$?"' ERR

usage() {
  cat <<'EOF'
xray-atrust — Xray 免流节点一键安装脚本
支持伪装域名：a-trust.at（默认，Red Bull）/ kws2.web.telegram.org（Telegram Web K）/
              zws2.web.telegram.org（Telegram Web A）/ 自定义域名或 IP

用法：
  sudo bash install.sh                     交互管理菜单（终端下）；无终端时默认安装
  sudo bash install.sh [install] [选项]     安装 / 重装；终端下会询问域名和端口
  sudo bash install.sh menu                打开管理菜单
  sudo bash install.sh status               查看运行状态
  sudo bash install.sh info                 查看节点信息和客户端配置
  sudo bash install.sh health               测试节点健康状况（别名 check / test）
  sudo bash install.sh uninstall [--keep-xray]  卸载节点
  sudo bash install.sh help                 显示帮助

install 选项：
  -d, --domain <域名/IP> 伪装 SNI / Host；默认 a-trust.at，可填 kws2.web.telegram.org、zws2.web.telegram.org 或自定义域名/IP
      --port <端口>     监听端口，默认 443
      --path <路径>     WebSocket 路径，默认 /ws
      --uuid <UUID>     指定 UUID；默认保留已有 UUID 或自动生成
      --new-uuid        强制重新生成 UUID
      --server <地址>   客户端连接使用的服务器 IP / 域名；默认自动探测公网 IPv4
      --no-firewall     不自动修改本机 ufw / firewalld
      --upgrade         即使已安装 Xray，也运行官方脚本升级
  -y, --yes, --non-interactive
                        不询问，直接使用命令行参数 / 已保存值 / 默认值
  -h, --help            显示帮助

示例：
  sudo bash install.sh
  sudo bash install.sh --domain kws2.web.telegram.org --port 8443 --yes
  sudo bash install.sh --domain zws2.web.telegram.org --path /apiws --yes
  sudo bash install.sh --domain 203.0.113.20 --port 443 --server 198.51.100.10 --yes
  sudo bash install.sh --server 203.0.113.10
  sudo bash install.sh health
  sudo bash install.sh uninstall --yes
EOF
}

init_defaults() {
  domain="${DEFAULT_DOMAIN}"
  port="${DEFAULT_PORT}"
  ws_path="${DEFAULT_PATH}"
  uuid=""
  server_addr=""
  cert_sha256=""
  open_firewall="1"
  upgrade_xray="0"
  keep_xray="0"
  assume_yes="0"
  domain_from_cli="0"
  port_from_cli="0"
  meta_loaded="0"
}

load_meta() {
  if [[ -f "${META_FILE}" ]]; then
    # The file is root-owned and written by this script.
    # shellcheck disable=SC1090
    source "${META_FILE}"
    meta_loaded="1"
  fi
}

parse_options() {
  while [[ $# -gt 0 ]]; do
    case "$1" in
      -d|--domain)
        [[ $# -ge 2 ]] || die "$1 需要一个参数"
        domain="$2"
        domain_from_cli="1"
        shift 2
        ;;
      --domain=*)
        domain="${1#*=}"
        domain_from_cli="1"
        shift
        ;;
      --port)
        [[ $# -ge 2 ]] || die "$1 需要一个参数"
        port="$2"
        port_from_cli="1"
        shift 2
        ;;
      --port=*)
        port="${1#*=}"
        port_from_cli="1"
        shift
        ;;
      --path)
        [[ $# -ge 2 ]] || die "$1 需要一个参数"
        ws_path="$2"
        shift 2
        ;;
      --path=*)
        ws_path="${1#*=}"
        shift
        ;;
      --uuid)
        [[ $# -ge 2 ]] || die "$1 需要一个参数"
        uuid="$2"
        shift 2
        ;;
      --uuid=*)
        uuid="${1#*=}"
        shift
        ;;
      --new-uuid)
        uuid=""
        shift
        ;;
      --server)
        [[ $# -ge 2 ]] || die "$1 需要一个参数"
        server_addr="$2"
        shift 2
        ;;
      --server=*)
        server_addr="${1#*=}"
        shift
        ;;
      --no-firewall)
        open_firewall="0"
        shift
        ;;
      --firewall)
        open_firewall="1"
        shift
        ;;
      --upgrade)
        upgrade_xray="1"
        shift
        ;;
      --keep-xray)
        keep_xray="1"
        shift
        ;;
      -y|--yes|--non-interactive)
        assume_yes="1"
        shift
        ;;
      -h|--help)
        usage
        exit 0
        ;;
      *)
        die "未知参数：$1（用 --help 查看用法）"
        ;;
    esac
  done
}

require_root() {
  if [[ "${EUID:-$(id -u)}" -ne 0 ]]; then
    die "请使用 root 运行：sudo bash install.sh"
  fi
}

trim() {
  local value="$1"
  value="${value#"${value%%[![:space:]]*}"}"
  value="${value%"${value##*[![:space:]]}"}"
  printf '%s' "${value}"
}

lowercase() {
  printf '%s' "$1" | tr '[:upper:]' '[:lower:]'
}

is_ipv4() {
  local ip="$1" octet
  local -a octets=()
  [[ "${ip}" =~ ^([0-9]{1,3}\.){3}[0-9]{1,3}$ ]] || return 1
  local IFS='.'
  read -r -a octets <<<"${ip}"
  (( ${#octets[@]} == 4 )) || return 1
  for octet in "${octets[@]}"; do
    (( 10#${octet} <= 255 )) || return 1
  done
}

is_ipv6() {
  local ip="$1" left right group total
  local -a groups=()
  [[ "${ip}" == *:* ]] || return 1
  [[ "${ip}" =~ ^[0-9A-Fa-f:]+$ ]] || return 1
  [[ "${ip}" != *:::* ]] || return 1

  if [[ "${ip}" == *::* ]]; then
    left="${ip%%::*}"
    right="${ip#*::}"
    [[ "${right}" != *::* ]] || return 1
    total=0
    if [[ -n "${left}" ]]; then
      IFS=':' read -r -a groups <<<"${left}"
      for group in "${groups[@]}"; do
        [[ "${group}" =~ ^[0-9A-Fa-f]{1,4}$ ]] || return 1
      done
      total=$(( total + ${#groups[@]} ))
    fi
    if [[ -n "${right}" ]]; then
      IFS=':' read -r -a groups <<<"${right}"
      for group in "${groups[@]}"; do
        [[ "${group}" =~ ^[0-9A-Fa-f]{1,4}$ ]] || return 1
      done
      total=$(( total + ${#groups[@]} ))
    fi
    (( total <= 7 )) || return 1
  else
    IFS=':' read -r -a groups <<<"${ip}"
    (( ${#groups[@]} == 8 )) || return 1
    for group in "${groups[@]}"; do
      [[ "${group}" =~ ^[0-9A-Fa-f]{1,4}$ ]] || return 1
    done
  fi
}

is_ip_address() {
  is_ipv4 "$1" || is_ipv6 "$1"
}

canonical_ipv6() {
  local ip="$1" left right group missing i
  local -a head=() tail=() result=()
  if [[ "${ip}" == *::* ]]; then
    left="${ip%%::*}"
    right="${ip#*::}"
    if [[ -n "${left}" ]]; then
      IFS=':' read -r -a head <<<"${left}"
    fi
    if [[ -n "${right}" ]]; then
      IFS=':' read -r -a tail <<<"${right}"
    fi
    missing=$(( 8 - ${#head[@]} - ${#tail[@]} ))
  else
    IFS=':' read -r -a head <<<"${ip}"
    missing=0
  fi

  if (( ${#head[@]} > 0 )); then
    for group in "${head[@]}"; do
      result+=("$(printf '%x' "$((16#${group}))")")
    done
  fi
  for (( i=0; i<missing; i++ )); do
    result+=(0)
  done
  if (( ${#tail[@]} > 0 )); then
    for group in "${tail[@]}"; do
      result+=("$(printf '%x' "$((16#${group}))")")
    done
  fi

  local IFS=':'
  printf '%s' "${result[*]}"
}

is_valid_hostname() {
  local host="$1"
  [[ -n "${host}" && "${#host}" -le 253 ]] || return 1
  [[ "${host}" =~ ^[A-Za-z0-9]([A-Za-z0-9-]*[A-Za-z0-9])?(\.[A-Za-z0-9]([A-Za-z0-9-]*[A-Za-z0-9])?)+$ ]]
}

is_valid_domain_or_ip() {
  local value="$1"
  [[ -n "${value}" && "${#value}" -le 253 ]] || return 1
  is_ip_address "${value}" || is_valid_hostname "${value}"
}

validate_domain_or_ip() {
  domain="$(lowercase "$(trim "${domain}")")"
  if ! is_valid_domain_or_ip "${domain}"; then
    die "免流域名 / IP 格式不合法：${domain}（域名示例：a-trust.at；IP 示例：203.0.113.20；不要带 https://）"
  fi
}

is_valid_port() {
  local p="$1"
  [[ "${p}" =~ ^[0-9]{1,5}$ ]] || return 1
  (( 10#${p} >= 1 && 10#${p} <= 65535 ))
}

validate_port() {
  if ! is_valid_port "${port}"; then
    die "端口不合法：${port}（应为 1-65535 的数字）"
  fi
  port=$((10#${port}))
}

validate_path() {
  [[ -n "${ws_path}" ]] || ws_path="/"
  [[ "${ws_path}" == /* ]] || ws_path="/${ws_path}"
  if [[ ! "${ws_path}" =~ ^/[A-Za-z0-9/_-]*$ ]] || [[ "${ws_path}" == *".."* ]]; then
    die "WebSocket 路径不合法：${ws_path}（示例：/ws，只允许字母、数字、/、_、-）"
  fi
}

validate_uuid() {
  uuid="$(printf '%s' "${uuid}" | tr '[:upper:]' '[:lower:]')"
  if [[ ! "${uuid}" =~ ^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$ ]]; then
    die "UUID 格式不合法：${uuid}"
  fi
}

validate_server_addr() {
  if [[ -n "${server_addr}" ]]; then
    server_addr="$(trim "${server_addr}")"
    server_addr="$(printf '%s' "${server_addr}" | sed -e 's/^\[//' -e 's/\]$//')"
    if [[ ! "${server_addr}" =~ ^[A-Za-z0-9.:_-]+$ ]]; then
      die "服务器地址不合法：${server_addr}"
    fi
  fi
}

validate_inputs() {
  validate_domain_or_ip
  validate_port
  validate_path
  validate_server_addr
  if [[ -n "${uuid}" ]]; then
    validate_uuid
  fi
}

http_host_for_target() {
  if is_ipv6 "${domain}"; then
    printf '[%s]' "${domain}"
  else
    printf '%s' "${domain}"
  fi
}

can_prompt() {
  if [[ -t 0 && -t 1 ]]; then
    return 0
  fi
  if [[ -r /dev/tty && -w /dev/tty ]]; then
    if (true </dev/tty >/dev/tty) 2>/dev/null; then
      return 0
    fi
  fi
  return 1
}

read_tty() {
  local __var="$1" prompt_text="$2" __input=""
  printf '%s' "${prompt_text}" >/dev/tty
  if ! IFS= read -r __input </dev/tty; then
    printf '\n' >/dev/tty
    return 1
  fi
  printf -v "${__var}" '%s' "${__input}"
  return 0
}

press_enter() {
  local _
  printf '\n按回车返回主菜单...' >/dev/tty
  IFS= read -r _ </dev/tty || true
}

prompt_domain_selection() {
  local current="${domain}" choice candidate custom
  while true; do
    printf '\n请选择免流域名（SNI / Host）：\n' >/dev/tty
    printf '  1) a-trust.at（默认，Red Bull 免流）\n' >/dev/tty
    printf '  2) kws2.web.telegram.org（Telegram Web K，DC2）\n' >/dev/tty
    printf '  3) zws2.web.telegram.org（Telegram Web A，DC2）\n' >/dev/tty
    printf '  4) 自定义域名 / IP\n' >/dev/tty
    printf '  当前值：%s\n' "${current}" >/dev/tty
    if ! read_tty choice "请输入序号 [1-4，回车使用 ${current}]: "; then
      return 1
    fi
    choice="$(trim "${choice}")"

    if [[ -z "${choice}" ]]; then
      candidate="${current}"
    else
      case "${choice}" in
        1) candidate="${DEFAULT_DOMAIN}" ;;
        2) candidate="${TELEGRAM_K_DOMAIN}" ;;
        3) candidate="${TELEGRAM_Z_DOMAIN}" ;;
        4)
          if ! read_tty custom "请输入自定义免流域名或 IP [回车使用 ${current}]: "; then
            return 1
          fi
          custom="$(trim "${custom}")"
          if [[ -z "${custom}" ]]; then
            candidate="${current}"
          else
            candidate="${custom}"
          fi
          ;;
        *)
          # 也允许直接输入域名 / IP，省一步选择。
          candidate="${choice}"
          ;;
      esac
    fi

    candidate="$(lowercase "$(trim "${candidate}")")"
    if is_valid_domain_or_ip "${candidate}"; then
      domain="${candidate}"
      return 0
    fi
    warn "无效的域名或 IP：${candidate}，请重新选择。"
  done
}

prompt_port_selection() {
  local choice
  printf '\n端口设置（默认 443，可自定义）：\n' >/dev/tty
  while true; do
    if ! read_tty choice "请输入监听端口 [1-65535，回车使用 ${port}]: "; then
      return 1
    fi
    choice="$(trim "${choice}")"
    if [[ -z "${choice}" ]]; then
      return 0
    fi
    if is_valid_port "${choice}"; then
      port=$((10#${choice}))
      return 0
    fi
    warn "端口无效：${choice}（请输入 1-65535 的数字）。"
  done
}

prompt_install_settings() {
  printf '\n================ 安装 / 重装设置 ================\n' >/dev/tty
  if [[ "${meta_loaded}" == "1" ]]; then
    printf '检测到已安装节点：回车可保留当前选择。\n' >/dev/tty
  fi
  if [[ "${domain_from_cli}" == "0" ]]; then
    prompt_domain_selection || return 1
  fi
  if [[ "${port_from_cli}" == "0" ]]; then
    prompt_port_selection || return 1
  fi
  printf '\n将使用：伪装域名/IP=%s，端口=%s，WS 路径=%s\n' "${domain}" "${port}" "${ws_path}" >/dev/tty
  return 0
}

install_deps() {
  local missing=()
  command -v curl >/dev/null 2>&1 || missing+=(curl)
  command -v openssl >/dev/null 2>&1 || missing+=(openssl)
  (( ${#missing[@]} > 0 )) || return 0

  log "安装依赖：${missing[*]}"
  if command -v apt-get >/dev/null 2>&1; then
    DEBIAN_FRONTEND=noninteractive apt-get update -qq
    DEBIAN_FRONTEND=noninteractive apt-get install -y -qq "${missing[@]}" ca-certificates
  elif command -v dnf >/dev/null 2>&1; then
    dnf install -y -q "${missing[@]}" ca-certificates
  elif command -v yum >/dev/null 2>&1; then
    yum install -y -q "${missing[@]}" ca-certificates
  elif command -v apk >/dev/null 2>&1; then
    apk add --no-cache "${missing[@]}" ca-certificates
  else
    die "未找到支持的包管理器，请手动安装：${missing[*]}"
  fi

  command -v curl >/dev/null 2>&1 || die "curl 安装失败"
  command -v openssl >/dev/null 2>&1 || die "openssl 安装失败"
}

find_xray() {
  if command -v xray >/dev/null 2>&1; then
    XRAY_BIN="$(command -v xray)"
  elif [[ -x /usr/local/bin/xray ]]; then
    XRAY_BIN="/usr/local/bin/xray"
  else
    XRAY_BIN=""
    return 1
  fi
}

ensure_xray() {
  if find_xray && [[ "${upgrade_xray}" == "0" ]]; then
    log "已找到 Xray：${XRAY_BIN}（跳过安装；要升级可加 --upgrade）"
    return 0
  fi

  local installer
  log "下载并运行 Xray 官方安装脚本..."
  installer="$(curl -fsSL --retry 3 --max-time 120 "${XRAY_INSTALL_URL}")" \
    || die "下载 Xray 安装脚本失败，请检查 VPS 网络"
  bash -c "${installer}" @ install || die "Xray 安装失败"

  find_xray || die "Xray 安装后仍未找到 /usr/local/bin/xray"
  log "Xray 已安装：$("${XRAY_BIN}" version 2>/dev/null | head -n 1 || true)"
}

detect_public_ip() {
  local ip provider
  for provider in \
    "https://api.ipify.org" \
    "https://ipv4.icanhazip.com" \
    "https://ifconfig.me/ip"
  do
    ip="$(curl -4 -fsS --connect-timeout 4 --max-time 6 "${provider}" 2>/dev/null | tr -d '[:space:]' || true)"
    if [[ "${ip}" =~ ^([0-9]{1,3}\.){3}[0-9]{1,3}$ ]]; then
      printf '%s' "${ip}"
      return 0
    fi
  done
  return 1
}

generate_cert() {
  mkdir -p "${XRAY_DIR}"
  local tmp_key tmp_cert errlog san_type
  tmp_key="$(mktemp)"
  tmp_cert="$(mktemp)"
  errlog="$(mktemp)"
  if is_ip_address "${domain}"; then
    san_type="IP"
  else
    san_type="DNS"
  fi

  if ! openssl req -x509 -newkey rsa:2048 -sha256 -nodes -days 3650 \
      -keyout "${tmp_key}" -out "${tmp_cert}" \
      -subj "/CN=${domain}" \
      -addext "subjectAltName=${san_type}:${domain}" >"${errlog}" 2>&1; then
    cat "${errlog}" >&2
    rm -f "${tmp_key}" "${tmp_cert}" "${errlog}"
    die "生成自签证书失败（需要 OpenSSL 1.1.1 或更高版本）"
  fi
  rm -f "${errlog}"

  install -m 0640 -o root -g xray "${tmp_cert}" "${XRAY_CERT}"
  install -m 0640 -o root -g xray "${tmp_key}" "${XRAY_KEY}"
  rm -f "${tmp_key}" "${tmp_cert}"
}

cert_covers_domain() {
  [[ -s "${XRAY_CERT}" && -s "${XRAY_KEY}" ]] || return 1
  if is_ip_address "${domain}"; then
    if openssl x509 -in "${XRAY_CERT}" -noout -checkip "${domain}" >/dev/null 2>&1; then
      return 0
    fi
  else
    if openssl x509 -in "${XRAY_CERT}" -noout -checkhost "${domain}" >/dev/null 2>&1; then
      return 0
    fi
  fi

  # 兼容不支持 -checkhost / -checkip 的旧 OpenSSL / LibreSSL：
  # 读取生成的证书 SAN 文本再精确比对。本项目每次只生成一个 SAN。
  local san_text entry_value want
  san_text="$(openssl x509 -in "${XRAY_CERT}" -noout -text 2>/dev/null \
    | sed -n '/Subject Alternative Name/{n;p;}' \
    | tr ',' '\n' \
    | sed 's/^[[:space:]]*//; s/[[:space:]]*$//' \
    | tr '[:upper:]' '[:lower:]' || true)"
  while IFS= read -r entry_value; do
    case "${entry_value}" in
      "dns:"*)
        [[ "${entry_value#dns:}" == "${domain}" ]] && return 0
        ;;
      "ip address:"*)
        entry_value="${entry_value#ip address:}"
        if is_ipv4 "${domain}"; then
          [[ "${entry_value}" == "${domain}" ]] && return 0
        elif is_ipv6 "${domain}"; then
          want="$(canonical_ipv6 "${domain}")"
          if is_ipv6 "${entry_value}" && [[ "$(canonical_ipv6 "${entry_value}")" == "${want}" ]]; then
            return 0
          fi
        fi
        ;;
    esac
  done <<<"${san_text}"
  return 1
}

cert_fingerprint() {
  local fp
  fp="$(openssl x509 -in "${XRAY_CERT}" -noout -fingerprint -sha256 2>/dev/null \
    | sed -n 's/^.*=//p' \
    | tr -d ':\r\n' \
    | tr '[:upper:]' '[:lower:]')"
  [[ "${fp}" =~ ^[0-9a-f]{64}$ ]] || return 1
  printf '%s' "${fp}"
}

write_server_config() {
  mkdir -p "${XRAY_DIR}"
  if [[ -f "${XRAY_CONFIG}" && ! -f "${META_FILE}" ]]; then
    cp -a "${XRAY_CONFIG}" "${XRAY_CONFIG}.bak"
    log "发现原有 Xray 配置，已备份到 ${XRAY_CONFIG}.bak"
  elif [[ -f "${XRAY_CONFIG}" ]] && ! cmp -s "${XRAY_CONFIG}" "${XRAY_CONFIG}.bak"; then
    cp -a "${XRAY_CONFIG}" "${XRAY_CONFIG}.bak"
  fi

  cat >"${XRAY_CONFIG}" <<EOF
{
  "log": { "loglevel": "warning" },
  "inbounds": [
    {
      "tag": "vless-ws-tls",
      "listen": "0.0.0.0",
      "port": ${port},
      "protocol": "vless",
      "settings": {
        "clients": [
          { "id": "${uuid}" }
        ],
        "decryption": "none"
      },
      "streamSettings": {
        "network": "ws",
        "security": "tls",
        "tlsSettings": {
          "alpn": ["http/1.1"],
          "certificates": [
            {
              "certificateFile": "${XRAY_CERT}",
              "keyFile": "${XRAY_KEY}"
            }
          ]
        },
        "wsSettings": {
          "path": "${ws_path}"
        }
      }
    }
  ],
  "outbounds": [
    { "protocol": "freedom" }
  ]
}
EOF
  chown root:xray "${XRAY_CONFIG}"
  chmod 0640 "${XRAY_CONFIG}"
}

write_meta() {
  mkdir -p "${META_DIR}"
  chmod 0700 "${META_DIR}"
  local tmp
  tmp="$(mktemp "${META_DIR}/.meta.XXXXXX")"
  {
    printf 'domain=%q\n' "${domain}"
    printf 'port=%q\n' "${port}"
    printf 'ws_path=%q\n' "${ws_path}"
    printf 'uuid=%q\n' "${uuid}"
    printf 'server_addr=%q\n' "${server_addr}"
    printf 'cert_sha256=%q\n' "${cert_sha256}"
    printf 'open_firewall=%q\n' "${open_firewall}"
  } >"${tmp}"
  chmod 0600 "${tmp}"
  mv -f "${tmp}" "${META_FILE}"
}

render_client_json() {
  local addr="$1" local_port="$2" ws_host
  ws_host="$(http_host_for_target)"

  cat <<EOF
{
  "log": { "loglevel": "warning" },
  "inbounds": [
    {
      "listen": "127.0.0.1",
      "port": ${local_port},
      "protocol": "socks",
      "settings": { "udp": true }
    }
  ],
  "outbounds": [
    {
      "protocol": "vless",
      "settings": {
        "vnext": [
          {
            "address": "${addr}",
            "port": ${port},
            "users": [
              {
                "id": "${uuid}",
                "encryption": "none"
              }
            ]
          }
        ]
      },
      "streamSettings": {
        "network": "ws",
        "security": "tls",
        "tlsSettings": {
          "serverName": "${domain}",
          "pinnedPeerCertSha256": "${cert_sha256}",
          "alpn": ["http/1.1"]
        },
        "wsSettings": {
          "path": "${ws_path}",
          "host": "${ws_host}"
        }
      }
    }
  ]
}
EOF
}

write_client_json() {
  mkdir -p "${META_DIR}"
  chmod 0700 "${META_DIR}"
  local addr="${server_addr:-VPS_IP}"
  local tmp="${CLIENT_JSON}.tmp"

  render_client_json "${addr}" 10808 >"${tmp}"
  chmod 0600 "${tmp}"
  mv -f "${tmp}" "${CLIENT_JSON}"
}

build_link() {
  local host="${server_addr:-VPS_IP}"
  if [[ "${host}" == *:* && "${host}" != \[* ]]; then
    host="[${host}]"
  fi
  local encoded_path="${ws_path//\//%2F}"
  local target_http_host sni_enc host_enc
  target_http_host="$(http_host_for_target)"
  sni_enc="$(printf '%s' "${domain}" | sed 's/%/%25/g; s/:/%3A/g')"
  host_enc="$(printf '%s' "${target_http_host}" | sed 's/%/%25/g; s/:/%3A/g; s/\[/%5B/g; s/\]/%5D/g')"
  printf 'vless://%s@%s:%s?encryption=none&security=tls&sni=%s&alpn=http%%2F1.1&allowInsecure=1&type=ws&host=%s&path=%s#%s' \
    "${uuid}" "${host}" "${port}" "${sni_enc}" "${host_enc}" "${encoded_path}" "${domain}"
}

print_client_info() {
  local shown_addr="${server_addr:-VPS_IP}"
  printf '\n'
  ok "节点配置"
  printf '  地址         : %s\n' "${shown_addr}"
  printf '  端口         : %s\n' "${port}"
  printf '  协议         : VLESS\n'
  printf '  UUID         : %s\n' "${uuid}"
  printf '  传输         : ws\n'
  printf '  路径         : %s\n' "${ws_path}"
  printf '  Host         : %s\n' "$(http_host_for_target)"
  printf '  SNI / Peer   : %s\n' "${domain}"
  printf '  ALPN         : http/1.1\n'
  printf '  证书校验     : 客户端 JSON 用 pinnedPeerCertSha256 固定自签证书指纹\n'
  printf '  SHA-256      : %s\n' "${cert_sha256}"
  printf '  图形客户端   : 自签证书，需打开「允许不安全 / 跳过证书验证 / allowInsecure」\n'
  printf '\nVLESS 分享链接（可导入 v2rayN / v2rayNG / Shadowrocket）：\n%s\n' "$(build_link)"
  printf '\n完整客户端 JSON：%s\n' "${CLIENT_JSON}"
  if [[ -z "${server_addr}" ]]; then
    printf '\n'
    warn "未能自动识别公网地址，链接里的 VPS_IP 请手动替换；也可用 --server 你的公网IP 重跑。"
  fi
}

start_xray() {
  if ! systemctl restart xray; then
    journalctl -u xray -n 40 --no-pager >&2 || true
    die "Xray 启动失败，日志见上"
  fi
  sleep 1
  if ! systemctl is-active --quiet xray; then
    journalctl -u xray -n 40 --no-pager >&2 || true
    die "Xray 启动失败，日志见上"
  fi
}

open_firewall_port() {
  if [[ "${open_firewall}" != "1" ]]; then
    log "按 --no-firewall 要求跳过本机防火墙放行"
    return 0
  fi

  if command -v ufw >/dev/null 2>&1; then
    local ufw_status
    ufw_status="$(ufw status 2>/dev/null || true)"
    if grep -q '^Status: active' <<<"${ufw_status}"; then
      ufw allow "${port}/tcp" >/dev/null
      log "ufw 已放行 ${port}/tcp"
    fi
  fi

  if command -v firewall-cmd >/dev/null 2>&1 && firewall-cmd --state >/dev/null 2>&1; then
    firewall-cmd --permanent --add-port="${port}/tcp" >/dev/null
    firewall-cmd --reload >/dev/null
    log "firewalld 已放行 ${port}/tcp"
  fi
}

port_open_loopback() {
  local p="$1"
  (exec 3<>"/dev/tcp/127.0.0.1/${p}") 2>/dev/null
}

port_listening_local() {
  local p="$1" listeners
  if command -v ss >/dev/null 2>&1; then
    listeners="$(ss -lnt 2>/dev/null || true)"
    grep -Eq "[:.]${p}[[:space:]]" <<<"${listeners}"
  else
    port_open_loopback "${p}"
  fi
}

pick_free_loopback_port() {
  local i candidate
  for (( i=0; i<20; i++ )); do
    candidate=$(( 20000 + RANDOM % 40000 ))
    if ! port_open_loopback "${candidate}"; then
      printf '%s' "${candidate}"
      return 0
    fi
  done
  return 1
}

health_ok() {
  printf '  %s[OK]%s   %s\n' "${c_green}" "${c_reset}" "$*"
}

health_bad() {
  printf '  %s[FAIL]%s %s\n' "${c_red}" "${c_reset}" "$*"
}

do_health() {
  require_root
  [[ -f "${META_FILE}" ]] || die "还没有安装 xray-atrust，先运行：sudo bash install.sh"
  find_xray || die "未找到 xray 可执行文件"

  local failures=0 state direct_code code url tested_url="" tested_code=""
  local tmp_dir client_pid socks_port ready=0 i
  printf '\n'
  log "开始测试节点健康状况（${APP_NAME} ${VERSION}）..."

  # 1. systemd 服务
  state="$(systemctl is-active xray 2>/dev/null || true)"
  if [[ "${state}" == "active" ]]; then
    health_ok "Xray 服务运行中（active）"
  else
    health_bad "Xray 服务未运行（状态：${state:-unknown}）"
    failures=$(( failures + 1 ))
  fi

  # 2. 本地监听端口
  if port_listening_local "${port}"; then
    health_ok "TCP 端口 ${port} 正在本机监听"
  else
    health_bad "TCP 端口 ${port} 未监听"
    failures=$(( failures + 1 ))
  fi

  # 3. 配置、证书、UUID、指纹
  if "${XRAY_BIN}" run -test -c "${XRAY_CONFIG}" >/dev/null 2>&1; then
    health_ok "服务端配置语法校验通过"
  else
    health_bad "服务端配置校验失败：${XRAY_CONFIG}"
    failures=$(( failures + 1 ))
  fi

  if grep -Fq "\"id\": \"${uuid}\"" "${XRAY_CONFIG}" 2>/dev/null; then
    health_ok "服务端 UUID 与安装记录一致"
  else
    health_bad "服务端配置里的 UUID 与安装记录不一致"
    failures=$(( failures + 1 ))
  fi

  local actual_fp
  actual_fp="$(cert_fingerprint || true)"
  if cert_covers_domain && [[ -n "${actual_fp}" ]]; then
    health_ok "证书存在且覆盖伪装域名/IP：${domain}"
  else
    health_bad "证书缺失或不覆盖：${domain}"
    failures=$(( failures + 1 ))
  fi

  if [[ -n "${actual_fp}" && "${actual_fp}" == "${cert_sha256}" ]]; then
    health_ok "证书 SHA-256 与安装记录一致"
  else
    health_bad "证书 SHA-256 与安装记录不一致（重新运行 install 可刷新客户端配置）"
    failures=$(( failures + 1 ))
  fi

  # 4. 在本机起一个临时 Xray 客户端，经回环地址走完整 VLESS + WS + TLS
  #    连接本机 Xray 服务端，再通过 SOCKS5 访问外网。可验证握手、UUID、证书固定和出口。
  tmp_dir="$(mktemp -d)"
  if ! socks_port="$(pick_free_loopback_port)"; then
    health_bad "找不到可用的本地临时端口"
    failures=$(( failures + 1 ))
    rm -rf "${tmp_dir}"
  else
    render_client_json "127.0.0.1" "${socks_port}" >"${tmp_dir}/client.json"
    "${XRAY_BIN}" run -c "${tmp_dir}/client.json" >"${tmp_dir}/client.log" 2>&1 &
    client_pid=$!

    for (( i=0; i<30; i++ )); do
      if ! kill -0 "${client_pid}" 2>/dev/null; then
        break
      fi
      if port_open_loopback "${socks_port}"; then
        ready=1
        break
      fi
      sleep 0.2
    done

    if [[ "${ready}" != "1" ]]; then
      health_bad "临时客户端启动失败，无法完成代理链路测试"
      sed -n '1,8p' "${tmp_dir}/client.log" >&2 || true
      failures=$(( failures + 1 ))
    else
      for url in \
        "https://www.gstatic.com/generate_204" \
        "https://cp.cloudflare.com/generate_204" \
        "http://cp.cloudflare.com/generate_204" \
        "https://1.1.1.1/cdn-cgi/trace" \
        "https://api.ipify.org" \
        "https://www.baidu.com"
      do
        code="$(curl --noproxy "" --socks5-hostname "127.0.0.1:${socks_port}" \
          -sS -o /dev/null -w '%{http_code}' \
          --connect-timeout 5 --max-time 15 "${url}" 2>/dev/null || true)"
        if [[ "${code}" == "200" || "${code}" == "204" ]]; then
          tested_url="${url}"
          tested_code="${code}"
          break
        fi
      done

      if [[ -n "${tested_url}" ]]; then
        health_ok "本地回环代理链路正常：TLS / WS 握手通过，经节点访问外网成功（HTTP ${tested_code}）"
      else
        health_bad "本地回环代理链路异常：临时客户端无法经节点访问外网"
        failures=$(( failures + 1 ))
        direct_code="$(curl --noproxy "" -sS -o /dev/null -w '%{http_code}' \
          --connect-timeout 5 --max-time 10 "https://www.gstatic.com/generate_204" 2>/dev/null || true)"
        if [[ "${direct_code}" == "200" || "${direct_code}" == "204" ]]; then
          warn "VPS 直连外网正常（HTTP ${direct_code}），问题在代理链路；看下面的临时客户端日志。"
        else
          warn "VPS 直连测试地址也失败（HTTP ${direct_code:-000}），可能是 VPS 出口 / DNS 问题，未必是节点本身故障。"
        fi
        sed -n '1,12p' "${tmp_dir}/client.log" >&2 || true
      fi
    fi

    kill "${client_pid}" 2>/dev/null || true
    wait "${client_pid}" 2>/dev/null || true
    rm -rf "${tmp_dir}"
  fi

  printf '\n'
  if (( failures == 0 )); then
    ok "健康检查通过：节点工作正常（全部 7 项通过）。"
    printf '  提示：本项检查走本机回环，云安全组 / 外层防火墙仍需自行确认已放行 TCP %s。\n' "${port}"
    return 0
  else
    warn "健康检查完成：发现 ${failures} 项异常。"
    return 1
  fi
}

do_install() {
  require_root
  command -v systemctl >/dev/null 2>&1 || die "需要 systemd（未找到 systemctl）"
  if [[ "${assume_yes}" != "1" ]] && can_prompt; then
    if ! prompt_install_settings; then
      log "已取消安装"
      return 0
    fi
  fi
  validate_inputs
  install_deps
  ensure_xray

  if [[ -z "${uuid}" ]]; then
    uuid="$("${XRAY_BIN}" uuid)"
    validate_uuid
  else
    log "沿用已有 / 指定的 UUID"
  fi

  if [[ -z "${XRAY_BIN}" ]]; then
    find_xray || die "未找到 xray 可执行文件"
  fi
  local cert_state="missing"
  if cert_covers_domain; then
    cert_state="covered"
    log "已有证书覆盖 ${domain}，复用（重装不会改变客户端证书指纹）"
  else
    cert_state="fresh"
    local san_prefix="DNS"
    if is_ip_address "${domain}"; then
      san_prefix="IP"
    fi
    log "生成自签证书：CN=${domain}，SAN=${san_prefix}:${domain}"
    generate_cert
  fi
  cert_sha256="$(cert_fingerprint)" || die "读取证书 SHA-256 指纹失败"

  log "写入服务端配置：${XRAY_CONFIG}"
  write_server_config

  log "校验服务端配置..."
  if ! "${XRAY_BIN}" run -test -c "${XRAY_CONFIG}" >/dev/null 2>&1; then
    "${XRAY_BIN}" run -test -c "${XRAY_CONFIG}" || true
    die "Xray 服务端配置校验失败"
  fi

  systemctl enable xray >/dev/null 2>&1 || true
  start_xray
  open_firewall_port
  if [[ "${cert_state}" == "fresh" && -f "${XRAY_CERT}" ]]; then
    log "新证书：${XRAY_CERT}"
  fi

  if [[ -z "${server_addr}" ]]; then
    server_addr="$(detect_public_ip || true)"
  fi
  validate_server_addr
  write_meta
  write_client_json
  if ! "${XRAY_BIN}" run -test -c "${CLIENT_JSON}" >/dev/null 2>&1; then
    warn "客户端 JSON 自检未通过，请检查 ${CLIENT_JSON}"
    "${XRAY_BIN}" run -test -c "${CLIENT_JSON}" || true
  fi

  printf '\n'
  ok "xray-atrust ${VERSION} 安装完成，Xray 正在运行。"
  print_client_info
  printf '\n'
  warn "云厂商安全组 / 外层防火墙还需放行 TCP ${port}（脚本只处理本机 ufw / firewalld）。"
  warn "先关 Wi-Fi 用蜂窝流量测几十 MB，再到运营商 App 核对流量详单。"
}

do_status() {
  require_root
  [[ -f "${META_FILE}" ]] || die "还没有安装 xray-atrust，先运行：sudo bash install.sh"

  local state
  state="$(systemctl is-active xray 2>/dev/null || true)"
  printf 'xray 服务状态 : %s\n' "${state:-unknown}"
  printf '监听端口      : %s/tcp\n' "${port}"
  printf '伪装域名      : %s\n' "${domain}"
  printf 'WS 路径       : %s\n' "${ws_path}"
  printf '配置文件      : %s\n' "${XRAY_CONFIG}"
  if port_listening_local "${port}"; then
    printf '端口监听      : 是\n'
  else
    printf '端口监听      : 否\n'
  fi
  if [[ "${state}" != "active" ]]; then
    printf '\n最近日志：\n'
    journalctl -u xray -n 20 --no-pager 2>/dev/null || true
  fi
}

do_info() {
  require_root
  [[ -f "${META_FILE}" ]] || die "还没有安装 xray-atrust，先运行：sudo bash install.sh"

  local dirty="0"
  if [[ -z "${cert_sha256}" ]] && [[ -s "${XRAY_CERT}" ]]; then
    cert_sha256="$(cert_fingerprint || true)"
    if [[ -n "${cert_sha256}" ]]; then
      dirty="1"
    fi
  fi
  if [[ -z "${server_addr}" ]]; then
    server_addr="$(detect_public_ip || true)"
    if [[ -n "${server_addr}" ]]; then
      dirty="1"
    fi
  fi
  if [[ "${dirty}" == "1" ]]; then
    write_meta
    write_client_json
  fi
  print_client_info
}

do_uninstall() {
  require_root
  log "停止并禁用 xray 服务..."
  systemctl disable --now xray >/dev/null 2>&1 || true

  if [[ "${keep_xray}" == "0" ]]; then
    local installer
    log "通过官方脚本卸载 Xray..."
    if installer="$(curl -fsSL --retry 3 --max-time 120 "${XRAY_INSTALL_URL}")"; then
      bash -c "${installer}" @ remove --purge >/dev/null 2>&1 || warn "官方卸载脚本返回失败，可稍后手动重试"
    else
      warn "下载官方卸载脚本失败，仅清理本节点文件"
    fi
  fi

  rm -f "${XRAY_CERT}" "${XRAY_KEY}" "${XRAY_CONFIG}" "${CLIENT_JSON}" "${META_FILE}"
  rmdir "${META_DIR}" 2>/dev/null || true

  if [[ "${keep_xray}" == "1" ]]; then
    ok "已卸载 xray-atrust 节点，保留 Xray 程序（--keep-xray）。"
  else
    ok "已卸载 xray-atrust 和 Xray。"
  fi
}

confirm_and_uninstall() {
  require_root
  local desc answer
  if [[ "${keep_xray}" == "1" ]]; then
    desc="仅卸载 xray-atrust 节点，保留 Xray 程序"
  else
    desc="卸载 xray-atrust 节点并卸载 Xray"
  fi

  if [[ "${assume_yes}" != "1" ]] && can_prompt; then
    if ! read_tty answer "确认${desc}？[y/N]: "; then
      return 0
    fi
    answer="$(lowercase "$(trim "${answer}")")"
    case "${answer}" in
      y|yes|是) ;;
      *)
        log "已取消卸载"
        return 0
        ;;
    esac
  fi
  do_uninstall
}

uninstall_menu() {
  require_root
  can_prompt || die "卸载菜单需要终端（TTY）"

  local choice answer desc
  while true; do
    printf '\n================ 卸载节点 ================\n' >/dev/tty
    if [[ -f "${META_FILE}" ]]; then
      printf '当前节点：%s:%s\n' "${server_addr:-你的VPS_IP}" "${port}" >/dev/tty
    else
      printf '未检测到 xray-atrust 安装记录。\n' >/dev/tty
    fi
    printf '  1) 仅卸载本节点，保留 Xray 程序\n' >/dev/tty
    printf '  2) 完全卸载：本节点 + Xray（默认）\n' >/dev/tty
    printf '  0) 返回\n' >/dev/tty
    if ! read_tty choice "请选择 [0-2，回车默认 2]: "; then
      return 1
    fi
    choice="$(trim "${choice}")"
    case "${choice}" in
      0)
        return 0
        ;;
      1)
        keep_xray="1"
        desc="仅卸载 xray-atrust 节点，保留 Xray 程序"
        ;;
      ""|2)
        keep_xray="0"
        desc="卸载 xray-atrust 节点并卸载 Xray"
        ;;
      *)
        warn "无效选择：${choice}"
        continue
        ;;
    esac

    if ! read_tty answer "确认${desc}？[y/N]: "; then
      return 1
    fi
    answer="$(lowercase "$(trim "${answer}")")"
    case "${answer}" in
      y|yes|是)
        do_uninstall
        return 0
        ;;
      *)
        log "已取消卸载"
        return 0
        ;;
    esac
  done
}

show_main_menu() {
  require_root
  can_prompt || die "交互菜单需要终端（TTY）"

  local choice
  while true; do
    printf '\n==============================================\n'
    printf '  %s %s — 管理菜单\n' "${APP_NAME}" "${VERSION}"
    printf '==============================================\n'
    if [[ -f "${META_FILE}" ]]; then
      printf '  当前节点：%s:%s  伪装域名/IP：%s\n' "${server_addr:-VPS_IP}" "${port}" "${domain}"
    else
      printf '  当前状态：尚未安装\n'
    fi
    printf '\n'
    printf '  1) 安装 / 重装节点（免流域名、端口可选可自定义）\n'
    printf '  2) 查看节点信息 / 导入链接\n'
    printf '  3) 测试节点健康状况\n'
    printf '  4) 查看服务状态\n'
    printf '  5) 卸载节点\n'
    printf '  0) 退出\n\n'
    if ! read_tty choice "请选择 [0-5]: "; then
      printf '\n'
      break
    fi
    choice="$(trim "${choice}")"
    case "${choice}" in
      1)
        do_install || true
        press_enter
        ;;
      2)
        do_info || true
        press_enter
        ;;
      3)
        do_health || true
        press_enter
        ;;
      4)
        do_status || true
        press_enter
        ;;
      5)
        uninstall_menu || true
        press_enter
        ;;
      0|q|Q|quit|exit)
        break
        ;;
      *)
        warn "无效选择：${choice}"
        ;;
    esac
  done
  printf '退出。\n'
}

main() {
  local command_name

  if [[ $# -eq 0 ]]; then
    init_defaults
    load_meta
    if can_prompt; then
      show_main_menu
    else
      assume_yes="1"
      do_install
    fi
    return 0
  fi

  case "${1:-}" in
    help|-h|--help)
      usage
      exit 0
      ;;
    menu)
      command_name="menu"
      shift
      ;;
    install|status|info|health|check|test|uninstall)
      command_name="$1"
      shift
      ;;
    -*)
      command_name="install"
      ;;
    *) die "未知命令：$1（用 --help 查看用法）" ;;
  esac

  init_defaults
  load_meta
  parse_options "$@"

  case "${command_name}" in
    install)   do_install ;;
    status)    do_status ;;
    info)      do_info ;;
    health|check|test) do_health ;;
    uninstall) confirm_and_uninstall ;;
    menu)      show_main_menu ;;
  esac
}

if [[ "${ATRUST_SOURCE_ONLY:-0}" != "1" ]]; then
  main "$@"
fi
