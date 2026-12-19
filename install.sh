#!/usr/bin/env bash
#
# xray-atrust — one-click Xray VLESS + WebSocket + TLS node
# SNI/Host masquerades as a-trust.at (Red Bull zero-rating domain).
#
# Repository: https://github.com/bq328/xray-atrust
#

set -Eeuo pipefail

APP_NAME="xray-atrust"
VERSION="1.0.0"
DEFAULT_DOMAIN="a-trust.at"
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
默认伪装域名：a-trust.at（Red Bull 免流域名）

用法：
  sudo bash install.sh [install] [选项]     安装 / 重装（默认命令）
  sudo bash install.sh status               查看运行状态
  sudo bash install.sh info                 查看节点信息和客户端配置
  sudo bash install.sh uninstall [--keep-xray]  卸载节点
  sudo bash install.sh help                 显示帮助

install 选项：
  -d, --domain <域名>   伪装 SNI / Host，默认 a-trust.at
      --port <端口>     监听端口，默认 443
      --path <路径>     WebSocket 路径，默认 /ws
      --uuid <UUID>     指定 UUID；默认保留已有 UUID 或自动生成
      --new-uuid        强制重新生成 UUID
      --server <地址>   客户端连接使用的服务器 IP / 域名；默认自动探测公网 IPv4
      --no-firewall     不自动修改本机 ufw / firewalld
      --upgrade         即使已安装 Xray，也运行官方脚本升级
  -h, --help            显示帮助

示例：
  sudo bash install.sh
  sudo bash install.sh --server 203.0.113.10
  sudo bash install.sh --domain a-trust.at --port 443 --path /ws
  sudo bash install.sh info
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
}

load_meta() {
  if [[ -f "${META_FILE}" ]]; then
    # The file is root-owned and written by this script.
    # shellcheck disable=SC1090
    source "${META_FILE}"
  fi
}

parse_options() {
  while [[ $# -gt 0 ]]; do
    case "$1" in
      -d|--domain)
        [[ $# -ge 2 ]] || die "$1 需要一个参数"
        domain="$2"
        shift 2
        ;;
      --domain=*)
        domain="${1#*=}"
        shift
        ;;
      --port)
        [[ $# -ge 2 ]] || die "$1 需要一个参数"
        port="$2"
        shift 2
        ;;
      --port=*)
        port="${1#*=}"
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

validate_domain() {
  domain="$(printf '%s' "${domain}" | tr '[:upper:]' '[:lower:]')"
  [[ -n "${domain}" ]] || die "域名不能为空"
  [[ "${#domain}" -le 253 ]] || die "域名太长：${domain}"
  if [[ ! "${domain}" =~ ^[A-Za-z0-9]([A-Za-z0-9-]*[A-Za-z0-9])?(\.[A-Za-z0-9]([A-Za-z0-9-]*[A-Za-z0-9])?)+$ ]]; then
    die "域名格式不合法：${domain}（只填域名，例如 a-trust.at，不要带 https://）"
  fi
}

validate_port() {
  [[ "${port}" =~ ^[0-9]{1,5}$ ]] || die "端口必须是数字：${port}"
  port=$((10#${port}))
  if (( port < 1 || port > 65535 )); then
    die "端口超出范围（1-65535）：${port}"
  fi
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
    server_addr="$(printf '%s' "${server_addr}" | sed -e 's/^\[//' -e 's/\]$//')"
    if [[ ! "${server_addr}" =~ ^[A-Za-z0-9.:_-]+$ ]]; then
      die "服务器地址不合法：${server_addr}"
    fi
  fi
}

validate_inputs() {
  validate_domain
  validate_port
  validate_path
  validate_server_addr
  if [[ -n "${uuid}" ]]; then
    validate_uuid
  fi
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
  local tmp_key tmp_cert errlog
  tmp_key="$(mktemp)"
  tmp_cert="$(mktemp)"
  errlog="$(mktemp)"

  if ! openssl req -x509 -newkey rsa:2048 -sha256 -nodes -days 3650 \
      -keyout "${tmp_key}" -out "${tmp_cert}" \
      -subj "/CN=${domain}" \
      -addext "subjectAltName=DNS:${domain}" >"${errlog}" 2>&1; then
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
  openssl x509 -in "${XRAY_CERT}" -noout -checkhost "${domain}" >/dev/null 2>&1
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

write_client_json() {
  mkdir -p "${META_DIR}"
  chmod 0700 "${META_DIR}"
  local addr="${server_addr:-VPS_IP}"
  local tmp="${CLIENT_JSON}.tmp"

  cat >"${tmp}" <<EOF
{
  "log": { "loglevel": "warning" },
  "inbounds": [
    {
      "listen": "127.0.0.1",
      "port": 10808,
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
          "host": "${domain}"
        }
      }
    }
  ]
}
EOF
  chmod 0600 "${tmp}"
  mv -f "${tmp}" "${CLIENT_JSON}"
}

build_link() {
  local host="${server_addr:-VPS_IP}"
  if [[ "${host}" == *:* && "${host}" != \[* ]]; then
    host="[${host}]"
  fi
  local encoded_path="${ws_path//\//%2F}"
  printf 'vless://%s@%s:%s?encryption=none&security=tls&sni=%s&alpn=http%%2F1.1&allowInsecure=1&type=ws&host=%s&path=%s#%s' \
    "${uuid}" "${host}" "${port}" "${domain}" "${domain}" "${encoded_path}" "${domain}"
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
  printf '  Host         : %s\n' "${domain}"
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

do_install() {
  require_root
  command -v systemctl >/dev/null 2>&1 || die "需要 systemd（未找到 systemctl）"
  validate_inputs
  install_deps
  ensure_xray

  if [[ -z "${uuid}" ]]; then
    uuid="$("${XRAY_BIN}" uuid)"
    validate_uuid
  else
    log "沿用已有 / 指定的 UUID"
  fi

  if cert_covers_domain; then
    log "已有证书覆盖 ${domain}，复用（重装不会改变客户端证书指纹）"
  else
    log "生成自签证书：CN=${domain}，SAN=DNS:${domain}"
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

  if [[ -z "${server_addr}" ]]; then
    server_addr="$(detect_public_ip || true)"
  fi
  if [[ -z "${cert_sha256}" ]]; then
    cert_sha256="$(cert_fingerprint || true)"
  fi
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
  if command -v ss >/dev/null 2>&1; then
    local listeners
    listeners="$(ss -lntp 2>/dev/null || true)"
    if grep -Eq ":${port}[[:space:]]" <<<"${listeners}"; then
      printf '端口监听      : 是\n'
    else
      printf '端口监听      : 否\n'
    fi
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

main() {
  local command_name="install"
  case "${1:-}" in
    "")                    command_name="install" ;;
    install|status|info|uninstall) command_name="$1"; shift ;;
    help|-h|--help)        usage; exit 0 ;;
    -*)                    command_name="install" ;;
    *) die "未知命令：$1（用 --help 查看用法）" ;;
  esac

  init_defaults
  load_meta
  parse_options "$@"

  case "${command_name}" in
    install)   do_install ;;
    status)    do_status ;;
    info)      do_info ;;
    uninstall) do_uninstall ;;
  esac
}

if [[ "${ATRUST_SOURCE_ONLY:-0}" != "1" ]]; then
  main "$@"
fi
