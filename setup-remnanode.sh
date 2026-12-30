#!/usr/bin/env bash
set -Eeuo pipefail

# RemnaNode installer for the Remnawave 3.x generation (Node 3.4.2).
# Reference: https://github.com/remnawave/node/releases/tag/3.4.2
# Reference: https://docs.rw/install/remnawave-node/
# Supported hosts: Ubuntu/Debian, systemd, linux/amd64 or linux/arm64.
# Hysteria revocation is verified in an isolated container; a tested derived
# image is built when required. Running container files are never patched.

umask 027
export PATH="/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"
export DEBIAN_FRONTEND=noninteractive
# Do not restart unrelated production services during dependency installation.
export NEEDRESTART_MODE=l

INSTALLER_VERSION="4.1.30"
INSTALLER_REPO="${INSTALLER_REPO:-MALYSHVIP/node-installer}"
INSTALLER_REF="${INSTALLER_REF:-main}"
INSTALLER_MAIN_BASHPID="$BASHPID"
BOOTSTRAP_TMP_FILE=""
# The bootstrap execs this shell so sudo-rs directly monitors the process that
# reads the terminal. Retain only its own validated temporary source path for
# EXIT cleanup; never delete a local checkout or an arbitrary inherited path.
if [[ "${NODE_INSTALLER_BOOTSTRAP_TMP_FILE:-}" == "${BASH_SOURCE[0]:-}" &&
      "${BASH_SOURCE[0]:-}" == /tmp/node-installer.sh.* &&
      -f "${BASH_SOURCE[0]}" && ! -L "${BASH_SOURCE[0]}" ]]; then
  BOOTSTRAP_TMP_FILE="${BASH_SOURCE[0]}"
fi
unset NODE_INSTALLER_BOOTSTRAP_TMP_FILE
DEFAULT_NODE_VERSION="3.4.2"
PANEL_COMPAT_VERSION="3.4.x (panel must already be upgraded)"
MIN_XRAY_VERSION="26.7.28"

NODE_ROOT="/opt/remnanode"
COMPOSE_FILE="$NODE_ROOT/docker-compose.yml"
ENV_FILE="$NODE_ROOT/.env"
IP_CHECKS_MODULE="tokervpn-ip-checks.cjs"
IP_CHECKS_SHA256="10f008a786945aca0042ecb20dcdd559c6451613d5596486b74a66e25ea07b0c"
IP_CHECKS_CONTAINER_FILE="/opt/app/tokervpn-ip-checks.cjs"
TLS_DIR="/etc/remnanode/tls"
LOG_DIR="/var/log/remnanode"
STATE_DIR="/var/lib/remnanode-installer"
STATE_FILE="$STATE_DIR/state.env"
BACKUP_ROOT="/var/backups/remnanode"
LOCK_FILE="/run/lock/remnanode-installer.lock"
LOCK_PID_FILE="/run/lock/remnanode-installer.pid"

SYSCTL_FILE="/etc/sysctl.d/99-remnanode.conf"
LOGROTATE_FILE="/etc/logrotate.d/remnanode"
FIREWALL_SCRIPT="/usr/local/sbin/remnanode-firewall.sh"
FIREWALL_SERVICE="/etc/systemd/system/remnanode-firewall.service"
INSTALLER_CONFIG="/etc/remnanode-installer.conf"
PANEL_IPS_FILE="/etc/cake_panel/trusted_panel_ips.txt"
MAINTENANCE_SCRIPT="/usr/local/sbin/remnanode-maintenance.sh"
MAINTENANCE_SERVICE="/etc/systemd/system/remnanode-maintenance.service"
MAINTENANCE_TIMER="/etc/systemd/system/remnanode-maintenance.timer"
XHTTP_GUARD_SCRIPT="/usr/local/sbin/remnanode-xhttp-socket-guard.sh"
XHTTP_GUARD_SERVICE="/etc/systemd/system/remnanode-xhttp-socket-guard.service"
XHTTP_GUARD_TIMER="/etc/systemd/system/remnanode-xhttp-socket-guard.timer"
XHTTP_GUARD_MARKER="/run/remnanode-xhttp-guard.last-restart"
PROFILE_HEALTH_SCRIPT="/usr/local/sbin/remnanode-profile-health"
PROFILE_HEALTH_TIMER="/etc/systemd/system/remnanode-profile-health.timer"
PROFILE_HEALTH_SERVICE="/etc/systemd/system/remnanode-profile-health.service"
PROFILE_HEALTH_SHA256="6545369bdb84f0fce02e779e3b228c29efce8098bbf29cad81cba546e85f651e"
AUTO_GO_LIMIT=""
TRANSPORT_SCRIPT="/usr/local/sbin/toker-sweden-check"
TRANSPORT_TIMER="/etc/systemd/system/toker-sweden-check.timer"
TRANSPORT_SERVICE="/etc/systemd/system/toker-sweden-check.service"
TRANSPORT_LIMIT="/etc/systemd/system/tokervpn-leo-sweden-ss.service.d/70-memory.conf"
CASCADE_CONFIG="/etc/remnanode/cascade-reconcile.json"
CASCADE_SCRIPT="/usr/local/sbin/remnanode-cascade-reconcile"
CASCADE_SERVICE="/etc/systemd/system/remnanode-cascade-reconcile.service"
CASCADE_TIMER="/etc/systemd/system/remnanode-cascade-reconcile.timer"
QUIC_RUNTIME_SCRIPT="/usr/local/sbin/remnanode-quic-runtime.sh"
QUIC_RUNTIME_SERVICE="/etc/systemd/system/remnanode-quic-runtime.service"
SPAMHAUS_EGRESS_GUARD_SCRIPT="/usr/local/sbin/remnanode-spamhaus-egress-guard.sh"
SPAMHAUS_EGRESS_GUARD_SERVICE="/etc/systemd/system/remnanode-spamhaus-egress-guard.service"
SPAMHAUS_EGRESS_GUARD_TIMER="/etc/systemd/system/remnanode-spamhaus-egress-guard.timer"
OUTBOUND_SSH_GUARD_SCRIPT="/usr/local/sbin/remnanode-outbound-ssh-guard.sh"
OUTBOUND_SSH_GUARD_SERVICE="/etc/systemd/system/remnanode-outbound-ssh-guard.service"
SSH_PEERS_SCRIPT="/usr/local/sbin/remnanode-ssh-peers"
SSH_PEERS_NETWORKS_SCRIPT="/usr/local/sbin/monitor_peer_networks.py"
SSH_PEERS_FILE="/etc/remnanode/ssh-peers.allow"
SSH_PEERS_SERVICE="/etc/systemd/system/remnanode-ssh-peers.service"
SSH_PEERS_OUTBOUND_DROPIN="/etc/systemd/system/remnanode-outbound-ssh-guard.service.d/90-ssh-peers.conf"
SSH_PEERS_SPAMHAUS_DROPIN="/etc/systemd/system/remnanode-spamhaus-egress-guard.service.d/90-ssh-peers.conf"
SSH_PEERS_PULL_SCRIPT="/usr/local/sbin/remnanode-ssh-peers-pull"
SSH_PEERS_PULL_SERVICE="/etc/systemd/system/remnanode-ssh-peers-pull.service"
SSH_PEERS_PULL_TIMER="/etc/systemd/system/remnanode-ssh-peers-pull.timer"
SSH_PEERS_PUBLIC_KEY="/etc/remnanode/ssh-peers-signing.pub"
SSH_PEERS_TOKEN="/etc/remnanode/ssh-peers-token"
SSH_PEERS_NODE_IP="/etc/remnanode/ssh-peers-node-ip"
MONITOR_SITE="/etc/remnanode-monitor.conf"
PROFILE_SCOPE_FILE="/etc/remnanode/installer-scope"
MONITOR_READY=0
MONITOR_AUTO_PANEL=""
MONITOR_ADMIN_IP=""
DNS_REFLECTION_GUARD_SCRIPT="/usr/local/sbin/remnanode-dns-reflection-guard.sh"
DNS_REFLECTION_GUARD_SERVICE="/etc/systemd/system/remnanode-dns-reflection-guard.service"
BITTORRENT_GUARD_SCRIPT="/usr/local/sbin/vpn-torrent-guard.sh"
BITTORRENT_GUARD_SERVICE="/etc/systemd/system/vpn-torrent-guard.service"
JOURNALD_DROPIN="/etc/systemd/journald.conf.d/60-remnanode-limits.conf"
LEGACY_REBOOT_MARKER="$STATE_DIR/legacy-runtime-boot-id"
SCTP_CONF="/etc/modprobe.d/90-nginx-security-sctp.conf"
SSH_JAIL="/etc/fail2ban/jail.d/90-toker-sshd.local"
PORT_GUARD="/usr/local/sbin/tokervpn-port-47800-guard"
PORT_GUARD_SERVICE="/etc/systemd/system/tokervpn-port-47800-guard.service"
PORT_GUARD_TIMER="/etc/systemd/system/tokervpn-port-47800-guard.timer"
PORT_GUARD_STATE="/etc/tokervpn-port-47800/expected.json"
RESERVED_PORTS="/proc/sys/net/ipv4/ip_local_reserved_ports"
NGINX_MAIN_CONF="/etc/nginx/nginx.conf"
NGINX_DEFAULT_SITE="/etc/nginx/sites-enabled/default"
ROLLBACK_LEGACY_SECURITY=0

NGINX_SITE_AVAILABLE="/etc/nginx/sites-available/remnanode-xhttp.conf"
NGINX_SITES_ENABLED_SITE="/etc/nginx/sites-enabled/remnanode-xhttp.conf"
NGINX_CONF_D_SITE="/etc/nginx/conf.d/remnanode-xhttp.conf"
NGINX_SITE_ENABLED="$NGINX_SITES_ENABLED_SITE"
NGINX_BOOTSTRAP_AVAILABLE="/etc/nginx/sites-available/remnanode-acme-bootstrap.conf"
NGINX_SITES_ENABLED_BOOTSTRAP="/etc/nginx/sites-enabled/remnanode-acme-bootstrap.conf"
NGINX_CONF_D_BOOTSTRAP="/etc/nginx/conf.d/remnanode-acme-bootstrap.conf"
NGINX_BOOTSTRAP_ENABLED="$NGINX_SITES_ENABLED_BOOTSTRAP"
NGINX_ACME_ROOT="/var/www/remnanode-acme"
CERT_DEPLOY_HOOK="/etc/letsencrypt/renewal-hooks/deploy/50-remnanode-tls"
CERTBOT_DNS_CREDENTIALS="/etc/letsencrypt/cloudflare-remnanode.ini"
ACME_PROXY_FILE="/etc/letsencrypt/remnanode-acme-proxies.conf"
RESUME_TLS=0
DEFER_DOCKER_START=0
NGINX_CAPACITY_DROPIN="/etc/systemd/system/nginx.service.d/60-remnanode-capacity.conf"
NGINX_LOCK_FILE="/run/lock/remnanode-nginx.lock"
COVER_ROOT="/var/www/remnanode-cover"
HYSTERIA_MASQUERADE_FILE="$STATE_DIR/hysteria-masquerade.json"
MASKED_BBR_CONTRACT_FILE="$STATE_DIR/masked-bbr-contract.json"
MASKED_BBR_PASSWORD_FILE="$STATE_DIR/masked-bbr-password"
HYSTERIA_COVER_STATUS="not-checked"

MODE="install"
STANDARD_INSTALL=0
ADVANCED_INSTALL=0
YES="${YES:-0}"
DRY_RUN="${DRY_RUN:-0}"
PROMPT_TIMEOUT="${PROMPT_TIMEOUT:-900}"
PROMPT_INPUT_FD=""
BACKUP_REQUEST="${BACKUP_REQUEST:-}"

# Preserve the distinction between "unset" and an explicitly supplied default.
NODE_VERSION_EXPLICIT="${NODE_VERSION+x}"
NODE_IMAGE_EXPLICIT="${NODE_IMAGE+x}"
NODE_PORT_EXPLICIT="${NODE_PORT+x}"
ENABLE_XHTTP_EXPLICIT="${ENABLE_XHTTP+x}"
ENABLE_MASKED_BBR_EXPLICIT="${ENABLE_MASKED_BBR+x}"
XHTTP_PATH_EXPLICIT="${XHTTP_PATH+x}"
XHTTP_SOCKET_EXPLICIT="${XHTTP_SOCKET+x}"
XHTTP_TCP_PORT_EXPLICIT="${XHTTP_TCP_PORT+x}"
MANAGE_FIREWALL_EXPLICIT="${MANAGE_FIREWALL+x}"
PUBLIC_TCP_PORTS_EXPLICIT="${PUBLIC_TCP_PORTS+x}"
PUBLIC_UDP_PORTS_EXPLICIT="${PUBLIC_UDP_PORTS+x}"
BLOCK_SMTP_EGRESS_EXPLICIT="${BLOCK_SMTP_EGRESS+x}"
BLOCK_SMTP_FORWARD_EXPLICIT="${BLOCK_SMTP_FORWARD+x}"
SMTP_EGRESS_PORTS_EXPLICIT="${SMTP_EGRESS_PORTS+x}"
ENABLE_SPAMHAUS_EGRESS_GUARD_EXPLICIT="${ENABLE_SPAMHAUS_EGRESS_GUARD+x}"
ENABLE_OUTBOUND_SSH_GUARD_EXPLICIT="${ENABLE_OUTBOUND_SSH_GUARD+x}"
ENABLE_DNS_REFLECTION_GUARD_EXPLICIT="${ENABLE_DNS_REFLECTION_GUARD+x}"
ENABLE_BITTORRENT_GUARD_EXPLICIT="${ENABLE_BITTORRENT_GUARD+x}"
ENABLE_BBR_EXPLICIT="${ENABLE_BBR+x}"
ENABLE_QUIC_TUNING_EXPLICIT="${ENABLE_QUIC_TUNING+x}"
AUTO_SWAP_EXPLICIT="${AUTO_SWAP+x}"
ENABLE_MAINTENANCE_EXPLICIT="${ENABLE_MAINTENANCE+x}"
BACKUP_RETENTION_EXPLICIT="${BACKUP_RETENTION+x}"
JOURNAL_MAX_USE_EXPLICIT="${JOURNAL_MAX_USE+x}"
JOURNAL_RETENTION_EXPLICIT="${JOURNAL_RETENTION+x}"
EXPECT_HYSTERIA_EXPLICIT="${EXPECT_HYSTERIA+x}"
HYSTERIA_PORT_EXPLICIT="${HYSTERIA_PORT+x}"

NODE_VERSION="${NODE_VERSION:-$DEFAULT_NODE_VERSION}"
NODE_IMAGE_INPUT="${NODE_IMAGE:-}"
NODE_PORT="${NODE_PORT:-2222}"
PANEL_IPS_INPUT="${PANEL_IPS:-${PANEL_IP:-}}"
SECRET_FILE="${SECRET_FILE:-}"
SECRET_INPUT="${SECRET_KEY:-}"

ENABLE_XHTTP="${ENABLE_XHTTP:-auto}"
XHTTP_DOMAIN_INPUT="${XHTTP_DOMAIN:-}"
ENABLE_MASKED_BBR="${ENABLE_MASKED_BBR:-auto}"
MASKED_BBR_DOMAIN_INPUT="${MASKED_BBR_DOMAIN:-}"
DEFAULT_XHTTP_PATH=/stable-in-443/
DEFAULT_XHTTP_SOCKET=/dev/shm/xrxh-stable.socket
XHTTP_PATH="${XHTTP_PATH:-$DEFAULT_XHTTP_PATH}"
XHTTP_SOCKET="${XHTTP_SOCKET:-$DEFAULT_XHTTP_SOCKET}"
XHTTP_TCP_PORT="${XHTTP_TCP_PORT:-}"
LETSENCRYPT_EMAIL="${LETSENCRYPT_EMAIL:-}"
TLS_CERT_FILE="${TLS_CERT_FILE:-}"
TLS_KEY_FILE="${TLS_KEY_FILE:-}"

MANAGE_FIREWALL="${MANAGE_FIREWALL:-1}"
PUBLIC_TCP_PORTS="${PUBLIC_TCP_PORTS-443}"
PUBLIC_UDP_PORTS="${PUBLIC_UDP_PORTS-443}"
BLOCK_SMTP_EGRESS="${BLOCK_SMTP_EGRESS:-1}"
BLOCK_SMTP_FORWARD="${BLOCK_SMTP_FORWARD:-1}"
SMTP_EGRESS_PORTS="${SMTP_EGRESS_PORTS:-25,465,587,2525}"
# HOST-WIDE policies, not native per-profile Node plugins. All guards
# are on for new installs; updates keep explicitly saved policy choices.
ENABLE_SPAMHAUS_EGRESS_GUARD="${ENABLE_SPAMHAUS_EGRESS_GUARD:-1}"
ENABLE_OUTBOUND_SSH_GUARD="${ENABLE_OUTBOUND_SSH_GUARD:-1}"
ENABLE_DNS_REFLECTION_GUARD="${ENABLE_DNS_REFLECTION_GUARD:-1}"
ENABLE_BITTORRENT_GUARD="${ENABLE_BITTORRENT_GUARD:-1}"
ENABLE_BBR="${ENABLE_BBR:-1}"
ENABLE_QUIC_TUNING="${ENABLE_QUIC_TUNING:-0}"
AUTO_SWAP="${AUTO_SWAP:-1}"
ENABLE_MAINTENANCE="${ENABLE_MAINTENANCE:-1}"
BACKUP_RETENTION="${BACKUP_RETENTION:-5}"
JOURNAL_MAX_USE="${JOURNAL_MAX_USE:-256M}"
JOURNAL_RETENTION="${JOURNAL_RETENTION:-14day}"
REQUIRE_NODE_PLUGINS="${REQUIRE_NODE_PLUGINS:-1}"
VERIFY_PROFILE_TRANSPORTS="${VERIFY_PROFILE_TRANSPORTS:-1}"
REQUIRE_PROFILE_READY="${REQUIRE_PROFILE_READY:-0}"
EXPECT_HYSTERIA="${EXPECT_HYSTERIA:-0}"
HYSTERIA_PORT="${HYSTERIA_PORT:-443}"
PROFILE_WAIT_SECONDS="${PROFILE_WAIT_SECONDS:-30}"
ALLOW_OLD_KERNEL="${ALLOW_OLD_KERNEL:-0}"
ALLOW_LOW_MEMORY="${ALLOW_LOW_MEMORY:-0}"
ALLOW_NO_NET_ADMIN="${ALLOW_NO_NET_ADMIN:-0}"
ALLOW_CUSTOM_IMAGE="${ALLOW_CUSTOM_IMAGE:-0}"
RUN_SYSTEM_UPGRADE="${RUN_SYSTEM_UPGRADE:-0}"
STABILITY_SECONDS="${STABILITY_SECONDS:-30}"
APT_LOCK_TIMEOUT="${APT_LOCK_TIMEOUT:-600}"
INSTALLER_REPLACE_TIMEOUT="${INSTALLER_REPLACE_TIMEOUT:-90}"

PANEL_IPS=""
XHTTP_DOMAIN=""
MASKED_BBR_DOMAIN=""
SECRET_VALUE=""
SELECTED_IMAGE=""
SELECTED_IMAGE_ID=""
STAGE_DIR=""
SECRET_CHECK_DIR=""
ROLLBACK_STAGE_DIR=""
BACKUP_STAGE_DIR=""
BACKUP_DIR=""
PROMPT_VALUE=""
LOCK_ACQUIRED=0
MUTATION_STARTED=0
ROLLBACK_RUNNING=0
INSTALL_CHANGED=0
LEGACY_DETECTED=0
LEGACY_RUNTIME_TUNING_DETECTED=0
CERTBOT_MANAGED=0
CERTBOT_LINEAGE_DIR=""
TLS_CHANGED=0
BACKUP_HAS_SYSTEM_FILES=0
TLS_MIN_VALID_SECONDS=604800
NGINX_RESTART_REQUIRED=0
NGINX_CONFIG_CHANGED=0
NGINX_LOCK_FD=""
APT_LAST_LOG=""
PROFILE_VERIFIED=0

log() {
  printf '\n[%s] %s\n' "$(date '+%H:%M:%S')" "$*"
}

warn() {
  printf '\n[WARN] %s\n' "$*" >&2
}

die() {
  printf '\n[ERROR] %s\n' "$*" >&2
  if [[ "${MUTATION_STARTED:-0}" == "1" && "${ROLLBACK_RUNNING:-0}" == "0" ]] && \
     declare -F on_error >/dev/null 2>&1; then
    on_error 1 "${BASH_LINENO[0]:-unknown}"
  fi
  exit 1
}

bool_true() {
  case "$(printf '%s' "${1:-0}" | tr '[:upper:]' '[:lower:]')" in
    1|true|yes|y|on|д|да) return 0 ;;
    *) return 1 ;;
  esac
}

bool_valid() {
  case "$(printf '%s' "${1:-}" | tr '[:upper:]' '[:lower:]')" in
    1|true|yes|y|on|д|да|0|false|no|n|off|н|нет) return 0 ;;
    *) return 1 ;;
  esac
}

trim() {
  local value="${1:-}"
  value="${value//$'\r'/}"
  value="${value#"${value%%[![:space:]]*}"}"
  value="${value%"${value##*[![:space:]]}"}"
  printf '%s' "$value"
}

# Print the first line but continue draining stdin. Unlike `head -n1`, this
# cannot close a Docker/ss/systemctl producer early and turn a successful
# command into SIGPIPE (141) under `set -o pipefail`.
first_line() {
  awk 'NR == 1 { first=$0 } END { if (NR > 0) print first }'
}

unit_known_to_systemd() {
  local unit="$1"
  systemctl list-unit-files "$unit" --no-legend 2>/dev/null | grep . >/dev/null && return 0
  systemctl list-units --all "$unit" --no-legend 2>/dev/null | grep . >/dev/null && return 0
  return 1
}

apt_log_dir() {
  local base="$STATE_DIR/apt-logs"
  if [[ -n "$BACKUP_DIR" ]]; then
    base="$BACKUP_DIR/apt-logs"
  fi
  install -d -m 0700 "$base"
  printf '%s' "$base"
}

apt_log_path_for_attempt() {
  local label="$1"
  local dir=""
  dir="$(apt_log_dir)"
  printf '%s/%s-%s-%s.log' "$dir" "$label" "$(date -u +%Y%m%dT%H%M%SZ)" "$$"
}

apt_output_contains_dns_error() {
  local log_file="$1"
  [[ -r "$log_file" ]] || return 1
  grep -Eiq 'Temporary failure resolving|Could not resolve|Name or service not known|No address associated with hostname|Failure resolving' "$log_file"
}

collect_apt_repo_hosts() {
  local file=""
  local line=""
  local token=""
  local host=""
  local result=""

  for file in /etc/apt/sources.list /etc/apt/sources.list.d/*.list /etc/apt/sources.list.d/*.sources; do
    [[ -r "$file" ]] || continue
    while IFS= read -r line; do
      line="${line%%#*}"
      line="$(trim "$line")"
      [[ -n "$line" ]] || continue
      case "$line" in
        URIs:*)
          line="${line#URIs:}"
          ;;
      esac
      for token in $line; do
        case "$token" in
          http://*|https://*)
            host="${token#*://}"
            host="${host%%/*}"
            host="${host%%:*}"
            host="${host#[}"
            host="${host%]}"
            [[ -n "$host" ]] || continue
            case " $result " in
              *" $host "*) ;;
              *) result+=" $host" ;;
            esac
            ;;
        esac
      done
    done <"$file"
  done

  result="$(trim "$result")"
  [[ -n "$result" ]] || result="archive.ubuntu.com security.ubuntu.com deb.debian.org"
  printf '%s\n' "$result" | tr ' ' '\n'
}

host_resolves_via_glibc() {
  local host="$1"
  getent ahostsv4 "$host" >/dev/null 2>&1 || \
    getent ahosts "$host" >/dev/null 2>&1 || \
    getent hosts "$host" >/dev/null 2>&1
}

first_unresolved_apt_host() {
  local host=""
  while IFS= read -r host; do
    [[ -n "$host" ]] || continue
    host_resolves_via_glibc "$host" || {
      printf '%s' "$host"
      return 1
    }
  done < <(collect_apt_repo_hosts)
  return 0
}

prepare_package_network() {
  local unresolved_host=""

  unresolved_host="$(first_unresolved_apt_host || true)"
  [[ -z "$unresolved_host" ]] && return 0

  if command -v nft >/dev/null 2>&1 && nft list table inet remnanode_dns_reflection_guard >/dev/null 2>&1; then
    if command -v resolvectl >/dev/null 2>&1 && resolvectl query "$unresolved_host" >/dev/null 2>&1; then
      warn "Обнаружен конфликт DNS guard с glibc/APT: resolvectl разрешает $unresolved_host, но системный resolver нет. Временно снимаю stale DNS guard до завершения apt-этапа."
    else
      warn "Системный resolver не может разрешить $unresolved_host. Временно снимаю stale DNS guard перед apt."
    fi
    nft delete table inet remnanode_dns_reflection_guard >/dev/null 2>&1 || true
    systemctl stop remnanode-dns-reflection-guard.service >/dev/null 2>&1 || true
    sleep 1
    unresolved_host="$(first_unresolved_apt_host || true)"
    [[ -z "$unresolved_host" ]] && return 0
  fi

  if systemctl is-active --quiet systemd-resolved.service 2>/dev/null; then
    resolvectl flush-caches >/dev/null 2>&1 || true
    systemctl restart systemd-resolved.service >/dev/null 2>&1 || true
    sleep 1
    unresolved_host="$(first_unresolved_apt_host || true)"
    [[ -z "$unresolved_host" ]] && return 0
  fi

  warn "APT/DNS preflight: системный resolver всё ещё не может разрешить $unresolved_host. Проверьте /etc/resolv.conf, upstream DNS и egress до 53/tcp+udp."
  return 1
}

# The sudo relay owns the user terminal. Reading an ancestor PTY competes
# with it and sees raw CR bytes. Always read our own terminal.
open_prompt_input() {
  if [[ -n "$PROMPT_INPUT_FD" && -t "$PROMPT_INPUT_FD" ]]; then
    return 0
  fi
  if [[ -t 0 ]]; then
    PROMPT_INPUT_FD=0
    return 0
  fi
  if { exec {PROMPT_INPUT_FD}</dev/tty; } 2>/dev/null && [[ -t "$PROMPT_INPUT_FD" ]]; then
    return 0
  fi
  PROMPT_INPUT_FD=""
  return 1
}

ask() {
  local prompt="$1"
  local value=""
  local rc=0

  [[ "$PROMPT_TIMEOUT" =~ ^[0-9]+$ ]] && (( PROMPT_TIMEOUT >= 1 && PROMPT_TIMEOUT <= 3600 )) || \
    die "PROMPT_TIMEOUT должен быть целым числом от 1 до 3600 секунд."

  open_prompt_input || \
    die "Не удалось открыть SSH-терминал для ввода. Передайте параметры через PANEL_IP/PANEL_IPS, XHTTP_DOMAIN и SECRET_FILE."
  # Both values are intentionally visible while editing. Prompt through
  # Readline only after it has taken control of the terminal. The builtin
  # stays in sudo's monitored child and accepts long pasted keys.
  IFS= read -e -r -p $'\n[INPUT] '"$prompt"$'\n' \
    -t "$PROMPT_TIMEOUT" -u "$PROMPT_INPUT_FD" value || rc=$?

  (( rc == 0 )) || die "Ввод не получен или прерван на запросе: $prompt (таймаут ${PROMPT_TIMEOUT}s)."
  PROMPT_VALUE="$value"
}

ask_secret() {
  while true; do
    ask "SECRET_KEY из карточки ноды в мастер-панели (ввод отображается): "
    [[ -n "$(trim "$PROMPT_VALUE")" ]] && return 0
    warn "Получена пустая строка. Вставьте SECRET_KEY и нажмите Enter один раз."
  done
}

ask_bool() {
  local prompt="$1"
  local answer=""

  while true; do
    ask "$prompt"
    answer="$(trim "$PROMPT_VALUE")"
    if [[ -z "$answer" ]]; then
      PROMPT_VALUE=0
      return 0
    fi
    if bool_valid "$answer"; then
      if bool_true "$answer"; then
        PROMPT_VALUE=1
      else
        PROMPT_VALUE=0
      fi
      return 0
    fi
    warn "Непонятный ответ '$answer'. Введите y/д (да) или n/н (нет); Enter означает нет."
  done
}

usage() {
  printf 'RemnaNode installer %s for Panel 3.4.x / Node %s\n\n' "$INSTALLER_VERSION" "$DEFAULT_NODE_VERSION"
  cat <<'EOF'
Usage:
  setup-remnanode.sh [install|update|repair|status|logs|xray-logs|rollback] [options]

Options:
  --panel-ip IP             IP/CIDR мастер-панели; можно повторять
  --panel-ips "LIST"        IPv4/IPv6/CIDR через запятую или пробел
  --node-port PORT          Control API port, default: 2222
  --node-version VERSION    Pinned stable Node 3.x version, default: 3.4.2
  --image IMAGE             Official image override
  --masked-bbr-domain DOMAIN
                             Hysteria 2 + TLS/H3 + BBR + Salamander (без GECKO)
  --no-masked-bbr           Не создавать/не требовать masked-BBR contract
  --xhttp-domain DOMAIN     Настроить Nginx/TLS для xHTTP
  --xhttp-path PATH         Default: /stable-in-443/
  --xhttp-socket PATH       Default: /dev/shm/xrxh-stable.socket
  --no-xhttp                Удалить legacy xHTTP-конфиг этого installer
  --no-hysteria             Не требовать и не проверять Hysteria/UDP
  --hysteria                Проверять Hysteria/UDP
  --require-profile-ready   При неготовом профиле считать установку неуспешной
  --quic-tuning             Opt-in изменение offload/qdisc сетевого интерфейса
  --no-quic-tuning          Не применять offload/qdisc (по умолчанию)
  --antiabuse-guards        Включить все дополнительные HOST-WIDE блокировки
  --no-firewall             Отключить весь firewall installer (control + SMTP guard)
  --allow-smtp              Не блокировать исходящие SMTP-порты
  --block-smtp-forward      Также блокировать SMTP в FORWARD (по умолчанию включено)
  --no-spamhaus-guard       Не ставить Spamhaus DROP egress guard
  --no-outbound-ssh-guard   Не блокировать исходящий/forwarded TCP/22
  --no-dns-reflection-guard Не блокировать публичный DNS egress/forward
  --bittorrent-guard        Включить BitTorrent guard без изменения SSH/DNS guards
  --no-bittorrent-guard     Не ставить BitTorrent copyright-abuse guard
  --no-antiabuse-guards     Отключить все дополнительные anti-abuse guards
  --no-bbr                  Не применять минимальный BBR sysctl
  --no-swap                 Не создавать небольшой swap на low-RAM VPS
  --no-maintenance          Не ставить безопасную еженедельную гигиену
  --allow-old-kernel        Разрешить kernel < 5.7 без Node Plugins
  --allow-low-memory        Разрешить RAM ниже 768 MiB
  --allow-no-net-admin      Не считать отсутствие NET_ADMIN ошибкой
  --upgrade-system          Выполнить обычный apt-get upgrade
  --backup PATH             Backup для команды rollback
  --advanced                Ручной выбор транспортов и подтверждение плана
  --dry-run                 Только проверить и показать план
  --resume-tls              Продолжить после сбоя TLS без новой сборки ядра
  --yes                     Не задавать подтверждающие вопросы
  -h, --help                Показать справку

Secrets:
  Передайте SECRET_FILE=/root/node-secret.txt или вставьте SECRET_KEY в
  интерактивном запросе с видимым вводом. Не передавайте secret аргументом процесса.
  Обычный install с PANEL_IP запрашивает домен и SECRET_KEY заново.
  После ввода начнётся установка с перезапуском ноды. Для проверки есть --dry-run.

Examples (run on the NODE, not the master-panel):
  sudo bash setup-remnanode.sh install --panel-ip 192.0.2.10
  sudo bash setup-remnanode.sh update --dry-run
  sudo bash setup-remnanode.sh update --yes
  sudo bash setup-remnanode.sh status
  sudo bash setup-remnanode.sh logs       # Node logs, Ctrl-C to stop following
  sudo bash setup-remnanode.sh xray-logs  # Xray s6 log, Ctrl-C to stop following

Update/repair target the version built into this installer, not an old saved tag.
The installer does not upgrade the master panel, bots or third-party keys.
Backups contain secrets: keep /var/backups/remnanode private (root only).
Rollback restores managed configuration/image; it does not downgrade OS packages.

Cover protection:
  Masked BBR: Hysteria 2 over UDP/443, TLS ALPN h3, BBR, plain Salamander,
  disablePathMTUDiscovery=true and NO packetSize/GECKO fragmentation.
  A root-only master-panel merge contract is saved at:
    /var/lib/remnanode-installer/masked-bbr-contract.json
  xHTTP/Nginx: public page + custom 404, HTTP 301, TLS 1.2/1.3 and HSTS.
  UDP/443 stays with Hysteria; Nginx does not claim QUIC or advertise Alt-Svc.
  Hysteria masquerade is controlled by the MASTER-PANEL profile, not .env.
  A ready masquerade object is saved at:
    /var/lib/remnanode-installer/hysteria-masquerade.json
  This object is NOT a full profile. Preserve BBR, users, routes and bridges.
  No protection can guarantee that a provider will not block an IP/protocol.
EOF
}

need_arg() {
  [[ $# -ge 2 && -n "${2:-}" ]] || die "Для $1 требуется значение"
}

parse_args() {
  local panel_cli=""

  if [[ $# -gt 0 ]]; then
    case "$1" in
      install|update|repair|status|logs|xray-logs|rollback)
        MODE="$1"
        shift
        ;;
    esac
  fi

  while [[ $# -gt 0 ]]; do
    # Keep confirmation for custom installations, especially host-wide options.
    case "$1" in
      --panel-ip|--panel-ips|--dry-run|--resume-tls) ;;
      *) ADVANCED_INSTALL=1 ;;
    esac
    case "$1" in
      --panel-ip)
        need_arg "$@"
        panel_cli+=" ${2}"
        shift 2
        ;;
      --panel-ips)
        need_arg "$@"
        panel_cli+=" ${2}"
        shift 2
        ;;
      --node-port)
        need_arg "$@"
        NODE_PORT="$2"
        NODE_PORT_EXPLICIT=1
        shift 2
        ;;
      --node-version)
        need_arg "$@"
        NODE_VERSION="$2"
        NODE_VERSION_EXPLICIT=1
        shift 2
        ;;
      --image)
        need_arg "$@"
        NODE_IMAGE_INPUT="$2"
        NODE_IMAGE_EXPLICIT=1
        shift 2
        ;;
      --masked-bbr-domain)
        need_arg "$@"
        MASKED_BBR_DOMAIN_INPUT="$2"
        ENABLE_MASKED_BBR=1
        ENABLE_MASKED_BBR_EXPLICIT=1
        EXPECT_HYSTERIA=1
        EXPECT_HYSTERIA_EXPLICIT=1
        shift 2
        ;;
      --no-masked-bbr)
        ENABLE_MASKED_BBR=0
        ENABLE_MASKED_BBR_EXPLICIT=1
        MASKED_BBR_DOMAIN_INPUT=""
        shift
        ;;
      --xhttp-domain)
        need_arg "$@"
        XHTTP_DOMAIN_INPUT="$2"
        ENABLE_XHTTP=1
        ENABLE_XHTTP_EXPLICIT=1
        shift 2
        ;;
      --xhttp-path)
        need_arg "$@"
        XHTTP_PATH="$2"
        XHTTP_PATH_EXPLICIT=1
        shift 2
        ;;
      --xhttp-socket)
        need_arg "$@"
        XHTTP_SOCKET="$2"
        XHTTP_SOCKET_EXPLICIT=1
        shift 2
        ;;
      --no-xhttp)
        ENABLE_XHTTP=0
        ENABLE_XHTTP_EXPLICIT=1
        XHTTP_DOMAIN_INPUT=""
        shift
        ;;
      --no-hysteria)
        EXPECT_HYSTERIA=0
        EXPECT_HYSTERIA_EXPLICIT=1
        shift
        ;;
      --hysteria)
        EXPECT_HYSTERIA=1
        EXPECT_HYSTERIA_EXPLICIT=1
        shift
        ;;
      --require-profile-ready)
        REQUIRE_PROFILE_READY=1
        shift
        ;;
      --quic-tuning|--no-quic-tuning)
        [[ "$1" == "--quic-tuning" ]] && ENABLE_QUIC_TUNING=1 || ENABLE_QUIC_TUNING=0
        ENABLE_QUIC_TUNING_EXPLICIT=1
        shift
        ;;
      --antiabuse-guards)
        ENABLE_SPAMHAUS_EGRESS_GUARD=1
        ENABLE_OUTBOUND_SSH_GUARD=1
        ENABLE_DNS_REFLECTION_GUARD=1
        ENABLE_BITTORRENT_GUARD=1
        ENABLE_SPAMHAUS_EGRESS_GUARD_EXPLICIT=1
        ENABLE_OUTBOUND_SSH_GUARD_EXPLICIT=1
        ENABLE_DNS_REFLECTION_GUARD_EXPLICIT=1
        ENABLE_BITTORRENT_GUARD_EXPLICIT=1
        shift
        ;;
      --no-firewall)
        MANAGE_FIREWALL=0
        MANAGE_FIREWALL_EXPLICIT=1
        shift
        ;;
      --allow-smtp)
        BLOCK_SMTP_EGRESS=0
        BLOCK_SMTP_EGRESS_EXPLICIT=1
        BLOCK_SMTP_FORWARD=0
        BLOCK_SMTP_FORWARD_EXPLICIT=1
        shift
        ;;
      --block-smtp-forward)
        BLOCK_SMTP_FORWARD=1
        BLOCK_SMTP_FORWARD_EXPLICIT=1
        shift
        ;;
      --no-spamhaus-guard)
        ENABLE_SPAMHAUS_EGRESS_GUARD=0
        ENABLE_SPAMHAUS_EGRESS_GUARD_EXPLICIT=1
        shift
        ;;
      --no-outbound-ssh-guard)
        ENABLE_OUTBOUND_SSH_GUARD=0
        ENABLE_OUTBOUND_SSH_GUARD_EXPLICIT=1
        shift
        ;;
      --no-dns-reflection-guard)
        ENABLE_DNS_REFLECTION_GUARD=0
        ENABLE_DNS_REFLECTION_GUARD_EXPLICIT=1
        shift
        ;;
      --bittorrent-guard)
        ENABLE_BITTORRENT_GUARD=1
        ENABLE_BITTORRENT_GUARD_EXPLICIT=1
        shift
        ;;
      --no-bittorrent-guard)
        ENABLE_BITTORRENT_GUARD=0
        ENABLE_BITTORRENT_GUARD_EXPLICIT=1
        shift
        ;;
      --no-antiabuse-guards)
        ENABLE_SPAMHAUS_EGRESS_GUARD=0
        ENABLE_OUTBOUND_SSH_GUARD=0
        ENABLE_DNS_REFLECTION_GUARD=0
        ENABLE_BITTORRENT_GUARD=0
        ENABLE_SPAMHAUS_EGRESS_GUARD_EXPLICIT=1
        ENABLE_OUTBOUND_SSH_GUARD_EXPLICIT=1
        ENABLE_DNS_REFLECTION_GUARD_EXPLICIT=1
        ENABLE_BITTORRENT_GUARD_EXPLICIT=1
        shift
        ;;
      --no-bbr)
        ENABLE_BBR=0
        ENABLE_BBR_EXPLICIT=1
        shift
        ;;
      --no-swap)
        AUTO_SWAP=0
        AUTO_SWAP_EXPLICIT=1
        shift
        ;;
      --no-maintenance)
        ENABLE_MAINTENANCE=0
        ENABLE_MAINTENANCE_EXPLICIT=1
        shift
        ;;
      --allow-old-kernel)
        ALLOW_OLD_KERNEL=1
        shift
        ;;
      --allow-low-memory)
        ALLOW_LOW_MEMORY=1
        shift
        ;;
      --allow-no-net-admin)
        ALLOW_NO_NET_ADMIN=1
        shift
        ;;
      --upgrade-system)
        RUN_SYSTEM_UPGRADE=1
        shift
        ;;
      --backup)
        need_arg "$@"
        BACKUP_REQUEST="$2"
        shift 2
        ;;
      --advanced)
        shift
        ;;
      --resume-tls)
        [[ "$MODE" == install ]] || die "--resume-tls доступен только при установке."
        RESUME_TLS=1
        shift
        ;;
      --dry-run)
        DRY_RUN=1
        shift
        ;;
      --yes|-y)
        YES=1
        shift
        ;;
      -h|--help)
        usage
        exit 0
        ;;
      *)
        die "Неизвестный аргумент: $1"
        ;;
    esac
  done

  if [[ -n "$(trim "$panel_cli")" ]]; then
    PANEL_IPS_INPUT="$panel_cli"
  fi
}

require_root() {
  [[ "$(id -u)" -eq 0 ]] || die "Запустите installer от root (через sudo)."
}

acquire_lock() {
  local owner_pid=""

  command -v flock >/dev/null 2>&1 || \
    die "Нужен flock из пакета util-linux (apt-get install util-linux)."
  [[ "$INSTALLER_REPLACE_TIMEOUT" =~ ^[0-9]+$ ]] && (( INSTALLER_REPLACE_TIMEOUT >= 10 )) || \
    die "INSTALLER_REPLACE_TIMEOUT должен быть целым числом не меньше 10 секунд."
  install -d -m 0755 "$(dirname "$LOCK_FILE")"
  exec 9>"$LOCK_FILE"
  if flock -n 9; then
    mark_lock_owner
    return 0
  fi
  exec 9>&-

  owner_pid="$(find_previous_installer_pid || true)"
  [[ -n "$owner_pid" ]] || \
    die "Lock занят, но безопасно определить предыдущий installer не удалось. Проверьте: fuser -v $LOCK_FILE"

  warn "Останавливаю предыдущий installer (PID $owner_pid) и жду завершения rollback до ${INSTALLER_REPLACE_TIMEOUT}s."
  resume_stopped_installer_lock_holders "$owner_pid"
  kill -TERM "$owner_pid" 2>/dev/null || true

  exec 9>"$LOCK_FILE"
  flock -w "$INSTALLER_REPLACE_TIMEOUT" 9 || \
    die "Предыдущий installer не завершил безопасный rollback за ${INSTALLER_REPLACE_TIMEOUT}s. Новый запуск не начат, чтобы не повредить ноду."
  mark_lock_owner
  log "Предыдущий installer остановлен; новый запуск продолжен."
}

lock_holder_pids() {
  local fd=""
  local pid=""
  local target=""
  local seen=" "
  local fuser_output=""

  if [[ -r "$LOCK_PID_FILE" ]]; then
    pid="$(tr -dc '0-9' <"$LOCK_PID_FILE")"
    if [[ -n "$pid" ]]; then
      for fd in /proc/"$pid"/fd/*; do
        [[ -e "$fd" ]] || continue
        target="$(readlink -f "$fd" 2>/dev/null || true)"
        [[ "$target" == "$LOCK_FILE" ]] || continue
        printf '%s\n' "$pid"
        seen+="$pid "
        break
      done
    fi
  fi

  if command -v fuser >/dev/null 2>&1; then
    fuser_output="$(fuser "$LOCK_FILE" 2>/dev/null || true)"
    for pid in $fuser_output; do
      [[ "$pid" =~ ^[0-9]+$ ]] || continue
      case "$seen" in
        *" $pid "*) ;;
        *) printf '%s\n' "$pid"; seen+="$pid " ;;
      esac
    done
    return 0
  fi

  for fd in /proc/[0-9]*/fd/*; do
    [[ -e "$fd" ]] || continue
    target="$(readlink -f "$fd" 2>/dev/null || true)"
    [[ "$target" == "$LOCK_FILE" ]] || continue
    pid="${fd#/proc/}"
    pid="${pid%%/*}"
    case "$seen" in
      *" $pid "*) ;;
      *) printf '%s\n' "$pid"; seen+="$pid " ;;
    esac
  done
}

is_installer_process() {
  local pid="$1"
  local cmdline=""

  [[ "$pid" =~ ^[0-9]+$ && "$pid" != "$BASHPID" && "$pid" != "$$" ]] || return 1
  [[ -r "/proc/$pid/cmdline" ]] || return 1
  [[ "$(stat -c %u "/proc/$pid" 2>/dev/null || printf 1)" == "0" ]] || return 1
  cmdline="$(tr '\0' ' ' <"/proc/$pid/cmdline" 2>/dev/null || true)"
  case "$cmdline" in
    *setup-remnanode.sh*|*'/tmp/node-installer.'*.sh*|*'/tmp/node-installer.sh.'*) return 0 ;;
    *) return 1 ;;
  esac
}

find_previous_installer_pid() {
  local pid=""
  while IFS= read -r pid; do
    is_installer_process "$pid" || continue
    printf '%s' "$pid"
    return 0
  done < <(lock_holder_pids)
  return 1
}

is_descendant_or_self() {
  local pid="$1"
  local ancestor="$2"
  local parent=""

  while [[ "$pid" =~ ^[0-9]+$ && "$pid" != "0" ]]; do
    [[ "$pid" == "$ancestor" ]] && return 0
    [[ -r "/proc/$pid/status" ]] || return 1
    parent="$(awk '$1 == "PPid:" { print $2; exit }' "/proc/$pid/status" 2>/dev/null || true)"
    [[ "$parent" =~ ^[0-9]+$ && "$parent" != "$pid" ]] || return 1
    pid="$parent"
  done
  return 1
}

resume_stopped_installer_lock_holders() {
  local owner_pid="$1"
  local holder_pid=""
  local state=""
  local -a stopped_pids=()

  # A suspended installer cannot handle TERM or run its rollback trap. Its
  # children may inherit the lock fd and be suspended too. Never resume a
  # process outside the verified old installer's tree or its whole job group.
  while IFS= read -r holder_pid; do
    [[ -d "/proc/$holder_pid" ]] || continue
    is_descendant_or_self "$holder_pid" "$owner_pid" || \
      die "Lock удерживает PID $holder_pid вне дерева предыдущего installer; автоматическое замещение отменено."
    state="$(awk '$1 == "State:" { print $2; exit }' "/proc/$holder_pid/status" 2>/dev/null || true)"
    [[ "$state" == T || "$state" == t ]] && stopped_pids+=("$holder_pid")
  done < <(lock_holder_pids)

  for holder_pid in "${stopped_pids[@]}"; do
    warn "Возобновляю остановленный процесс предыдущего installer (PID $holder_pid) для безопасного завершения."
    kill -CONT "$holder_pid" 2>/dev/null || true
  done
}

mark_lock_owner() {
  local tmp=""
  tmp="$(mktemp "${LOCK_PID_FILE}.XXXXXX")"
  printf '%s\n' "$BASHPID" >"$tmp"
  chmod 0600 "$tmp"
  mv -f "$tmp" "$LOCK_PID_FILE"
  LOCK_ACQUIRED=1
}

release_installer_lock() {
  local recorded=""
  [[ "$LOCK_ACQUIRED" == "1" ]] || return 0
  if [[ -r "$LOCK_PID_FILE" ]]; then
    recorded="$(tr -dc '0-9' <"$LOCK_PID_FILE")"
    [[ "$recorded" != "$BASHPID" ]] || rm -f "$LOCK_PID_FILE"
  fi
  flock -u 9 2>/dev/null || true
  exec 9>&- 2>/dev/null || true
  LOCK_ACQUIRED=0
}

version_ge() {
  local have="$1"
  local need="$2"
  [[ "$(printf '%s\n%s\n' "$need" "$have" | sort -V | first_line)" == "$need" ]]
}

# Measure the filesystem containing an existing directory or the nearest
# parent of a future one. Output variable names are internal constants.
measure_filesystem() {
  local path="$1" result="" blocks="" unit="" device="" mib=""
  [[ "$path" == /* ]] || die "Ожидался абсолютный путь для проверки диска: $path"
  while [[ ! -e "$path" && "$path" != "/" ]]; do
    path="$(dirname -- "$path")" || die "Не удалось определить родительский каталог для $1."
  done

  # df may fail while processing the mount table. Query only this path.
  # Use the same device ID for bind mounts and aliases of one filesystem.
  if result="$(python3 -I -c '
import os, sys
path = sys.argv[1]
fs = os.statvfs(path)
unit = fs.f_frsize or fs.f_bsize
if unit <= 0 or fs.f_bavail > fs.f_blocks:
    sys.exit(1)
print(max(0, fs.f_bavail) * unit // 1048576, os.stat(path).st_dev)
' "$path" 2>/dev/null)" && [[ "$result" =~ ^([0-9]{1,18})[[:blank:]]([0-9]+)$ ]]; then
    mib="${BASH_REMATCH[1]}"
    device="${BASH_REMATCH[2]}"
  else
    # Minimal images need the check before Python is installed.
    if result="$(LC_ALL=C stat -f -c '%a %S' -- "$path" 2>/dev/null)" &&
       [[ "$result" =~ ^([0-9]{1,18})[[:blank:]]([1-9][0-9]{0,9})$ ]]; then
      blocks="${BASH_REMATCH[1]}"
      unit="${BASH_REMATCH[2]}"
      if (( 10#$blocks <= 9223372036854775807 / unit )); then
        mib=$((10#$blocks * unit / 1048576))
      fi
    fi
    if [[ -n "${3:-}" ]]; then
      device="$(LC_ALL=C stat -L -c '%d' -- "$path" 2>/dev/null)" || device=""
    fi
  fi
  [[ -n "$mib" ]] || die "Не удалось измерить свободное место для $1. Проверьте файловую систему и команду stat -f для $path."
  printf -v "$2" '%s' "$mib"
  if [[ -n "${3:-}" ]]; then
    [[ "$device" =~ ^[0-9]+$ ]] || die "Не удалось определить устройство файловой системы для $1."
    printf -v "$3" '%s' "$device"
  fi
}

normalize_panel_ips() {
  local raw="${1:-}"
  local token=""
  local result=""

  raw="${raw//,/ }"
  raw="${raw//$'\n'/ }"
  for token in $raw; do
    token="$(trim "$token")"
    [[ -n "$token" ]] || continue
    case " $result " in
      *" $token "*) ;;
      *) result+=" $token" ;;
    esac
  done
  printf '%s' "$(trim "$result")"
}

validate_ipv4_cidr_basic() {
  local value="$1"
  local ip="${value%%/*}"
  local prefix=""
  local IFS=.
  local -a parts=()
  local part=""

  [[ "$value" == */* ]] && prefix="${value##*/}"
  [[ "$ip" =~ ^([0-9]{1,3}\.){3}[0-9]{1,3}$ ]] || return 1
  read -r -a parts <<<"$ip"
  for part in "${parts[@]}"; do
    [[ "$part" =~ ^[0-9]+$ ]] || return 1
    (( 10#$part >= 0 && 10#$part <= 255 )) || return 1
  done
  if [[ -n "$prefix" ]]; then
    [[ "$prefix" =~ ^(0|[1-9][0-9]{0,1})$ ]] || return 1
    (( 10#$prefix >= 1 && 10#$prefix <= 32 )) || return 1
  fi
  [[ "$value" != */ ]] || return 1
  return 0
}

validate_ipv6_cidr_basic() {
  local value="$1"
  local ip="${value%%/*}"
  local prefix=""
  [[ "$value" == */* ]] && prefix="${value##*/}"
  [[ "$ip" == *:* && "$ip" =~ ^[0-9A-Fa-f:.]+$ ]] || return 1
  if [[ -n "$prefix" ]]; then
    [[ "$prefix" =~ ^(0|[1-9][0-9]{0,2})$ ]] || return 1
    (( 10#$prefix >= 1 && 10#$prefix <= 128 )) || return 1
  fi
  [[ "$value" != */ ]] || return 1
  return 0
}

validate_panel_ips_basic() {
  local value=""
  [[ -n "$PANEL_IPS" ]] || die "Не задан PANEL_IP/PANEL_IPS."
  for value in $PANEL_IPS; do
    validate_ipv4_cidr_basic "$value" || validate_ipv6_cidr_basic "$value" || \
      die "Некорректный IP/CIDR панели: $value"
  done
}

validate_panel_ips_strict() {
  local -a panel_items=()
  read -r -a panel_items <<<"$PANEL_IPS"
  printf '%s\n' "${panel_items[@]}" | python3 -c '
import ipaddress, sys
for line in sys.stdin:
    value = line.strip()
    if not value:
        continue
    try:
        network = ipaddress.ip_network(value, strict=False)
        if network.prefixlen == 0 or network.network_address.is_unspecified or network.is_multicast:
            raise ValueError("use specific panel addresses, not an open or multicast allowlist")
    except ValueError as exc:
        raise SystemExit(f"invalid panel IP/CIDR {value}: {exc}")
' || die "Строгая проверка PANEL_IPS не пройдена."
}

normalize_domain() {
  local value
  value="$(trim "${1:-}")"
  value="${value#http://}"
  value="${value#https://}"
  value="${value%%/*}"
  value="${value%.}"
  printf '%s' "$value" | tr '[:upper:]' '[:lower:]'
}

validate_domain() {
  local domain="$1"
  local label=""
  local -a labels=()
  [[ ${#domain} -le 253 ]] || return 1
  [[ "$domain" =~ ^[a-z0-9]([a-z0-9.-]*[a-z0-9])?$ ]] || return 1
  [[ "$domain" == *.* ]] || return 1
  [[ "$domain" != *..* ]] || return 1
  IFS='.' read -r -a labels <<<"$domain"
  for label in "${labels[@]}"; do
    [[ ${#label} -le 63 && "$label" =~ ^[a-z0-9]([a-z0-9-]*[a-z0-9])?$ ]] || return 1
  done
  return 0
}

normalize_xhttp_path() {
  XHTTP_PATH="$(trim "$XHTTP_PATH")"
  [[ "$XHTTP_PATH" == /* ]] || XHTTP_PATH="/$XHTTP_PATH"
  [[ "$XHTTP_PATH" == */ ]] || XHTTP_PATH="$XHTTP_PATH/"
}

validate_xhttp() {
  validate_domain "$XHTTP_DOMAIN" || die "Некорректный XHTTP_DOMAIN."
  normalize_xhttp_path
  [[ "$XHTTP_PATH" =~ ^/[A-Za-z0-9._~/-]+/$ ]] || die "Некорректный XHTTP_PATH."
  [[ "$XHTTP_PATH" != *..* && "$XHTTP_PATH" != *//* ]] || die "Опасный XHTTP_PATH."
  [[ "$XHTTP_SOCKET" =~ ^/dev/shm/[A-Za-z0-9._-]+\.(socket|sock)$ ]] || \
    die "XHTTP_SOCKET должен быть безопасным socket-файлом непосредственно в /dev/shm."
  if [[ -n "$XHTTP_TCP_PORT" ]]; then
    [[ "$XHTTP_TCP_PORT" =~ ^[1-9][0-9]{3,4}$ ]] && \
      (( XHTTP_TCP_PORT >= 1024 && XHTTP_TCP_PORT <= 65535 )) && \
      [[ "$XHTTP_TCP_PORT" != "$NODE_PORT" && "$XHTTP_TCP_PORT" != 47800 ]] || \
      die "XHTTP_TCP_PORT должен быть отдельным локальным TCP-портом (1024-65535, кроме control port и 47800)."
  fi
}

xhttp_upstream_ready() {
  if [[ -z "$XHTTP_TCP_PORT" ]]; then
    [[ -S "$XHTTP_SOCKET" ]]
  else
    ss -H -ltn "sport = :$XHTTP_TCP_PORT" | awk -v local="127.0.0.1:$XHTTP_TCP_PORT" \
      '$4 == local { found=1 } $4 != local && $4 !~ /^\[::1\]:/ { public=1 } END { exit(!found || public) }'
  fi
}

validate_ports_csv() {
  local list="$1"
  local item=""
  local first=""
  local last=""
  local -a items=()
  [[ -z "$list" ]] && return 0
  [[ "$list" =~ ^[0-9,-]+$ && "$list" != ,* && "$list" != *, && "$list" != *,,* ]] || return 1
  IFS=',' read -r -a items <<<"$list"
  for item in "${items[@]}"; do
    if [[ "$item" == *-* ]]; then
      first="${item%-*}"
      last="${item#*-}"
      [[ "$first" =~ ^[1-9][0-9]{0,4}$ && "$last" =~ ^[1-9][0-9]{0,4}$ ]] || return 1
      (( 10#$first >= 1 && 10#$first <= 10#$last && 10#$last <= 65535 )) || return 1
    else
      [[ "$item" =~ ^[1-9][0-9]{0,4}$ ]] || return 1
      (( 10#$item >= 1 && 10#$item <= 65535 )) || return 1
    fi
  done
}

port_in_csv() {
  local needle="$1"
  local list="$2"
  local item=""
  local first=""
  local last=""
  local -a items=()
  [[ -z "$list" ]] && return 1
  validate_ports_csv "$list" || return 1
  IFS=',' read -r -a items <<<"$list"
  for item in "${items[@]}"; do
    if [[ "$item" == *-* ]]; then
      first="${item%-*}"
      last="${item#*-}"
      (( 10#$needle >= 10#$first && 10#$needle <= 10#$last )) && return 0
    elif (( 10#$needle == 10#$item )); then
      return 0
    fi
  done
  return 1
}

validate_settings() {
  local setting=""
  for setting in YES DRY_RUN ENABLE_XHTTP ENABLE_MASKED_BBR MANAGE_FIREWALL BLOCK_SMTP_EGRESS \
    BLOCK_SMTP_FORWARD ENABLE_SPAMHAUS_EGRESS_GUARD ENABLE_OUTBOUND_SSH_GUARD \
    ENABLE_DNS_REFLECTION_GUARD ENABLE_BITTORRENT_GUARD ENABLE_BBR AUTO_SWAP \
    ENABLE_MAINTENANCE ENABLE_QUIC_TUNING REQUIRE_NODE_PLUGINS \
    VERIFY_PROFILE_TRANSPORTS REQUIRE_PROFILE_READY EXPECT_HYSTERIA ALLOW_OLD_KERNEL \
    ALLOW_LOW_MEMORY ALLOW_NO_NET_ADMIN ALLOW_CUSTOM_IMAGE RUN_SYSTEM_UPGRADE; do
    bool_valid "${!setting}" || die "$setting должен быть boolean (0/1, true/false, yes/no)."
  done
  [[ "$NODE_PORT" =~ ^[0-9]{1,5}$ ]] || die "NODE_PORT должен быть числом (до 5 цифр)."
  NODE_PORT=$((10#$NODE_PORT))
  (( NODE_PORT >= 1024 && NODE_PORT <= 65535 )) || die "NODE_PORT должен быть 1024..65535."
  if [[ ! "$NODE_VERSION" =~ ^3\.[0-9]{1,3}\.[0-9]{1,3}$ ]] || ! version_ge "$NODE_VERSION" "$DEFAULT_NODE_VERSION"; then
    die "Нужна стабильная версия Node 3.x не ниже $DEFAULT_NODE_VERSION. Для возврата используйте rollback."
  fi
  if bool_true "$REQUIRE_PROFILE_READY" && ! bool_true "$VERIFY_PROFILE_TRANSPORTS"; then
    die "REQUIRE_PROFILE_READY требует VERIFY_PROFILE_TRANSPORTS=1."
  fi
  if bool_true "$ENABLE_MASKED_BBR"; then
    bool_true "$EXPECT_HYSTERIA" || die "Masked BBR требует EXPECT_HYSTERIA=1."
    [[ "$HYSTERIA_PORT" == 443 ]] || die "Проверенная masked-BBR схема требует HYSTERIA_PORT=443."
    bool_true "$ENABLE_QUIC_TUNING" && \
      die "Masked BBR несовместим с принудительным --quic-tuning: рабочая схема сохраняет штатные offload/qdisc."
    validate_domain "$MASKED_BBR_DOMAIN" || die "Некорректный MASKED_BBR_DOMAIN."
    if bool_true "$ENABLE_XHTTP" && [[ "$XHTTP_DOMAIN" != "$MASKED_BBR_DOMAIN" ]]; then
      die "Совместный masked BBR + xHTTP должен использовать один домен: UDP/443 обслуживает Hysteria, TCP/443 — Nginx/xHTTP."
    fi
  fi
  [[ "$STABILITY_SECONDS" =~ ^[0-9]{1,3}$ ]] || die "STABILITY_SECONDS должен быть числом."
  STABILITY_SECONDS=$((10#$STABILITY_SECONDS))
  (( STABILITY_SECONDS >= 10 && STABILITY_SECONDS <= 600 )) || \
    die "STABILITY_SECONDS должен быть 10..600."
  validate_ports_csv "$PUBLIC_TCP_PORTS" || die "Некорректный PUBLIC_TCP_PORTS."
  validate_ports_csv "$PUBLIC_UDP_PORTS" || die "Некорректный PUBLIC_UDP_PORTS."
  validate_ports_csv "$SMTP_EGRESS_PORTS" || die "Некорректный SMTP_EGRESS_PORTS."
  if { bool_true "$BLOCK_SMTP_EGRESS" || bool_true "$BLOCK_SMTP_FORWARD"; } && \
     [[ -z "$SMTP_EGRESS_PORTS" ]]; then
    die "При BLOCK_SMTP_EGRESS=1 список SMTP_EGRESS_PORTS не может быть пустым."
  fi
  [[ "$HYSTERIA_PORT" =~ ^[0-9]{1,5}$ ]] || die "HYSTERIA_PORT должен быть числом."
  HYSTERIA_PORT=$((10#$HYSTERIA_PORT))
  (( HYSTERIA_PORT >= 1 && HYSTERIA_PORT <= 65535 )) || die "HYSTERIA_PORT должен быть 1..65535."
  if bool_true "$EXPECT_HYSTERIA" && ! port_in_csv "$HYSTERIA_PORT" "$PUBLIC_UDP_PORTS"; then
    if [[ -n "$PUBLIC_UDP_PORTS" ]]; then
      PUBLIC_UDP_PORTS="$HYSTERIA_PORT,$PUBLIC_UDP_PORTS"
    else
      PUBLIC_UDP_PORTS="$HYSTERIA_PORT"
    fi
  fi
  [[ "$PROFILE_WAIT_SECONDS" =~ ^[0-9]{1,3}$ ]] || die "PROFILE_WAIT_SECONDS должен быть числом."
  PROFILE_WAIT_SECONDS=$((10#$PROFILE_WAIT_SECONDS))
  (( PROFILE_WAIT_SECONDS >= 0 && PROFILE_WAIT_SECONDS <= 300 )) || \
    die "PROFILE_WAIT_SECONDS должен быть 0..300."
  [[ "$BACKUP_RETENTION" =~ ^[0-9]{1,2}$ ]] || die "BACKUP_RETENTION должен быть числом."
  BACKUP_RETENTION=$((10#$BACKUP_RETENTION))
  (( BACKUP_RETENTION >= 2 && BACKUP_RETENTION <= 50 )) || \
    die "BACKUP_RETENTION должен быть 2..50."
  [[ "$JOURNAL_MAX_USE" =~ ^[1-9][0-9]*[KMG]$ ]] || die "JOURNAL_MAX_USE: пример 256M."
  [[ "$JOURNAL_RETENTION" =~ ^[1-9][0-9]*(s|min|h|day|week|month|year)$ ]] || \
    die "JOURNAL_RETENTION: пример 14day."
  if port_in_csv "$NODE_PORT" "$PUBLIC_TCP_PORTS"; then
    die "NODE_PORT $NODE_PORT нельзя включать в PUBLIC_TCP_PORTS: control API должен быть доступен только панели."
  fi
  if { bool_true "$MANAGE_FIREWALL" || [[ -x "$PORT_GUARD" ]]; } && { [[ "$NODE_PORT" == 47800 ]] ||
     port_in_csv 47800 "$PUBLIC_TCP_PORTS" || port_in_csv 47800 "$PUBLIC_UDP_PORTS"; }; then
    die "TCP/UDP 47800 зарезервирован защитой. Выберите другой порт."
  fi

  [[ "$APT_LOCK_TIMEOUT" =~ ^[0-9]{1,4}$ ]] || die "APT_LOCK_TIMEOUT должен быть числом (секунды)."
  if [[ -n "$NODE_IMAGE_INPUT" ]]; then
    [[ "$NODE_IMAGE_INPUT" =~ ^[a-zA-Z0-9][a-zA-Z0-9./_:@-]*$ ]] || die "Некорректное имя Docker image."
    if ! bool_true "$ALLOW_CUSTOM_IMAGE"; then
      [[ "$NODE_IMAGE_INPUT" == "ghcr.io/remnawave/node:$NODE_VERSION" || "$NODE_IMAGE_INPUT" == "remnawave/node:$NODE_VERSION" ]] || \
        die "--image должен быть официальным image с точным тегом $NODE_VERSION. Latest и несовпадающие версии запрещены."
    fi
  fi
}

require_trusted_root_file() {
  local file="$1"
  local owner="" mode=""
  [[ -f "$file" && ! -L "$file" ]] || die "Ожидался обычный root-owned файл: $file"
  owner="$(stat -c %u "$file")"
  mode="$(stat -c %a "$file")"
  if [[ "$owner" != 0 || ! "$mode" =~ ^[0-7]{3,4}$ ]] || (( (8#$mode & 0022) != 0 )); then
    die "Небезопасные owner/permissions: $file (нужен root и запрет записи group/other)."
  fi
}

load_saved_state() {
  local state_source=""

  if [[ -r "$STATE_FILE" ]]; then
    state_source="$STATE_FILE"
  elif [[ -r "$INSTALLER_CONFIG" ]]; then
    state_source="$INSTALLER_CONFIG"
  fi
  if [[ -n "$state_source" ]]; then
    require_trusted_root_file "$state_source"
    # shellcheck disable=SC1090
    source "$state_source"
  fi

  [[ -n "$PANEL_IPS_INPUT" ]] || PANEL_IPS_INPUT="${SAVED_PANEL_IPS:-}"
  if [[ -z "$XHTTP_DOMAIN_INPUT" && -z "$ENABLE_XHTTP_EXPLICIT" ]] && \
     bool_true "${SAVED_ENABLE_XHTTP:-0}"; then
    XHTTP_DOMAIN_INPUT="${SAVED_XHTTP_DOMAIN:-}"
  fi
  [[ -n "$MASKED_BBR_DOMAIN_INPUT" ]] || MASKED_BBR_DOMAIN_INPUT="${SAVED_MASKED_BBR_DOMAIN:-}"
  [[ -n "$NODE_PORT_EXPLICIT" || -z "${SAVED_NODE_PORT:-}" ]] || NODE_PORT="$SAVED_NODE_PORT"
  [[ -n "$ENABLE_XHTTP_EXPLICIT" || -z "${SAVED_ENABLE_XHTTP:-}" ]] || ENABLE_XHTTP="$SAVED_ENABLE_XHTTP"
  [[ -n "$ENABLE_MASKED_BBR_EXPLICIT" || -z "${SAVED_ENABLE_MASKED_BBR:-}" ]] || ENABLE_MASKED_BBR="$SAVED_ENABLE_MASKED_BBR"
  [[ -n "$XHTTP_PATH_EXPLICIT" || -z "${SAVED_XHTTP_PATH:-}" ]] || XHTTP_PATH="$SAVED_XHTTP_PATH"
  [[ -n "$XHTTP_SOCKET_EXPLICIT" || -z "${SAVED_XHTTP_SOCKET:-}" ]] || XHTTP_SOCKET="$SAVED_XHTTP_SOCKET"
  if [[ -z "$XHTTP_TCP_PORT_EXPLICIT" && -z "$XHTTP_SOCKET_EXPLICIT" ]]; then
    if [[ -n "${SAVED_XHTTP_TCP_PORT+x}" ]]; then
      XHTTP_TCP_PORT="$SAVED_XHTTP_TCP_PORT"
    elif [[ -f "$NGINX_SITE_AVAILABLE" ]] && \
      grep -Fxq '# remnanode-installer-managed-xhttp' "$NGINX_SITE_AVAILABLE"; then
      require_trusted_root_file "$NGINX_SITE_AVAILABLE"
      XHTTP_TCP_PORT="$(sed -nE 's/^[[:space:]]*grpc_pass 127\.0\.0\.1:([1-9][0-9]{3,4});[[:space:]]*$/\1/p' "$NGINX_SITE_AVAILABLE")"
    fi
  fi
  [[ -n "$MANAGE_FIREWALL_EXPLICIT" || -z "${SAVED_MANAGE_FIREWALL:-}" ]] || MANAGE_FIREWALL="$SAVED_MANAGE_FIREWALL"
  [[ -n "$PUBLIC_TCP_PORTS_EXPLICIT" || -z "${SAVED_PUBLIC_TCP_PORTS+x}" ]] || PUBLIC_TCP_PORTS="$SAVED_PUBLIC_TCP_PORTS"
  [[ -n "$PUBLIC_UDP_PORTS_EXPLICIT" || -z "${SAVED_PUBLIC_UDP_PORTS+x}" ]] || PUBLIC_UDP_PORTS="$SAVED_PUBLIC_UDP_PORTS"
  [[ -n "$BLOCK_SMTP_EGRESS_EXPLICIT" || -z "${SAVED_BLOCK_SMTP_EGRESS:-}" ]] || BLOCK_SMTP_EGRESS="$SAVED_BLOCK_SMTP_EGRESS"
  [[ -n "$BLOCK_SMTP_FORWARD_EXPLICIT" || -z "${SAVED_BLOCK_SMTP_FORWARD:-}" ]] || BLOCK_SMTP_FORWARD="$SAVED_BLOCK_SMTP_FORWARD"
  [[ -n "$SMTP_EGRESS_PORTS_EXPLICIT" || -z "${SAVED_SMTP_EGRESS_PORTS:-}" ]] || SMTP_EGRESS_PORTS="$SAVED_SMTP_EGRESS_PORTS"
  [[ -n "$ENABLE_SPAMHAUS_EGRESS_GUARD_EXPLICIT" || -z "${SAVED_ENABLE_SPAMHAUS_EGRESS_GUARD:-}" ]] || ENABLE_SPAMHAUS_EGRESS_GUARD="$SAVED_ENABLE_SPAMHAUS_EGRESS_GUARD"
  [[ -n "$ENABLE_OUTBOUND_SSH_GUARD_EXPLICIT" || -z "${SAVED_ENABLE_OUTBOUND_SSH_GUARD:-}" ]] || ENABLE_OUTBOUND_SSH_GUARD="$SAVED_ENABLE_OUTBOUND_SSH_GUARD"
  [[ -n "$ENABLE_DNS_REFLECTION_GUARD_EXPLICIT" || -z "${SAVED_ENABLE_DNS_REFLECTION_GUARD:-}" ]] || ENABLE_DNS_REFLECTION_GUARD="$SAVED_ENABLE_DNS_REFLECTION_GUARD"
  # Legacy implicit 0 migrates to protection; explicit v2 opt-out is preserved.
  if [[ -z "$ENABLE_BITTORRENT_GUARD_EXPLICIT" ]]; then
    if [[ "${SAVED_BITTORRENT_POLICY_V2:-0}" == "1" && -n "${SAVED_ENABLE_BITTORRENT_GUARD:-}" ]]; then
      ENABLE_BITTORRENT_GUARD="$SAVED_ENABLE_BITTORRENT_GUARD"
    elif [[ "${SAVED_ENABLE_BITTORRENT_GUARD:-}" == "1" ]]; then
      ENABLE_BITTORRENT_GUARD=1
    fi
  fi
  [[ -n "$ENABLE_BBR_EXPLICIT" || -z "${SAVED_ENABLE_BBR:-}" ]] || ENABLE_BBR="$SAVED_ENABLE_BBR"
  [[ -n "$ENABLE_QUIC_TUNING_EXPLICIT" || -z "${SAVED_ENABLE_QUIC_TUNING:-}" ]] || ENABLE_QUIC_TUNING="$SAVED_ENABLE_QUIC_TUNING"
  [[ -n "$AUTO_SWAP_EXPLICIT" || -z "${SAVED_AUTO_SWAP:-}" ]] || AUTO_SWAP="$SAVED_AUTO_SWAP"
  [[ -n "$ENABLE_MAINTENANCE_EXPLICIT" || -z "${SAVED_ENABLE_MAINTENANCE:-}" ]] || ENABLE_MAINTENANCE="$SAVED_ENABLE_MAINTENANCE"
  [[ -n "$BACKUP_RETENTION_EXPLICIT" || -z "${SAVED_BACKUP_RETENTION:-}" ]] || BACKUP_RETENTION="$SAVED_BACKUP_RETENTION"
  [[ -n "$JOURNAL_MAX_USE_EXPLICIT" || -z "${SAVED_JOURNAL_MAX_USE:-}" ]] || JOURNAL_MAX_USE="$SAVED_JOURNAL_MAX_USE"
  [[ -n "$JOURNAL_RETENTION_EXPLICIT" || -z "${SAVED_JOURNAL_RETENTION:-}" ]] || JOURNAL_RETENTION="$SAVED_JOURNAL_RETENTION"
  [[ -n "$EXPECT_HYSTERIA_EXPLICIT" || -z "${SAVED_EXPECT_HYSTERIA:-}" ]] || EXPECT_HYSTERIA="$SAVED_EXPECT_HYSTERIA"
  [[ -n "$HYSTERIA_PORT_EXPLICIT" || -z "${SAVED_HYSTERIA_PORT:-}" ]] || HYSTERIA_PORT="$SAVED_HYSTERIA_PORT"

  # Status describes the installed release. All mutation modes target this
  # installer's pinned release unless explicitly overridden by the operator.
  if [[ "$MODE" == "status" ]]; then
    [[ -n "$NODE_VERSION_EXPLICIT" || -z "${SAVED_NODE_VERSION:-}" ]] || NODE_VERSION="$SAVED_NODE_VERSION"
    [[ -n "$NODE_IMAGE_EXPLICIT" || -z "${SAVED_NODE_IMAGE:-}" ]] || NODE_IMAGE_INPUT="$SAVED_NODE_IMAGE"
  fi
}

detect_legacy_xhttp() {
  local site="/etc/nginx/sites-available/remnanode-xhttp.conf"
  local detected=""
  if [[ -n "$ENABLE_XHTTP_EXPLICIT" ]] && ! bool_true "$ENABLE_XHTTP"; then
    return 0
  fi
  [[ -n "$XHTTP_DOMAIN_INPUT" || ! -r "$site" ]] && return 0
  detected="$(awk '$1 == "server_name" {gsub(/;/, "", $2); print $2; exit}' "$site" 2>/dev/null || true)"
  if validate_domain "$detected" 2>/dev/null; then
    XHTTP_DOMAIN_INPUT="$detected"
  fi
}

is_known_legacy_compose_override() {
  local override_file="$1"
  [[ -f "$override_file" && -r "$override_file" ]] || return 1
  grep -Eq '(/opt/remnanode/overrides/|/opt/app/dist/src/common/utils/generate-api-config\.js|/opt/app/dist/src/modules/stats/stats\.service\.js|/opt/app/dist/src/modules/xray-core/xray\.service\.js|:[[:space:]]*/usr/local/bin/(xray|rw-core)(:|[[:space:]]|$))' \
    "$override_file"
}

validate_existing_compose_overrides() {
  local override_file=""
  local -a override_files=(
    "$NODE_ROOT/docker-compose.override.yml"
    "$NODE_ROOT/docker-compose.override.yaml"
  )

  for override_file in "${override_files[@]}"; do
    [[ -e "$override_file" || -L "$override_file" ]] || continue
    if is_known_legacy_compose_override "$override_file"; then
      LEGACY_DETECTED=1
      warn "Найдена известная legacy-подмена $(basename "$override_file"); после backup она будет удалена, а контейнер пересоздан."
      continue
    fi
    die "Найден неизвестный $override_file. Установщик не удаляет пользовательские Compose override автоматически: сохраните его отдельно и перенесите нужные параметры в новый основной compose после ручной проверки."
  done
}

detect_existing_secret() {
  local value=""

  if [[ -n "$SECRET_FILE" ]]; then
    [[ -r "$SECRET_FILE" ]] || die "SECRET_FILE недоступен: $SECRET_FILE"
    value="$(tr -d '\r\n' <"$SECRET_FILE")"
  elif [[ -n "$SECRET_INPUT" ]]; then
    value="$SECRET_INPUT"
  elif [[ -r "$ENV_FILE" ]]; then
    value="$(sed -n 's/^SECRET_KEY=//p' "$ENV_FILE" | first_line)"
  elif (( ! DEFER_DOCKER_START )) && command -v docker >/dev/null 2>&1 && docker inspect remnanode >/dev/null 2>&1; then
    value="$(docker inspect --format '{{range .Config.Env}}{{println .}}{{end}}' remnanode 2>/dev/null | sed -n 's/^SECRET_KEY=//p' | first_line)"
  fi

  normalize_node_secret "$value"
}

normalize_node_secret() {
  local value
  value="$(trim "$1")"
  value="${value#SECRET_KEY=}"
  if [[ "$value" == \"*\" && "$value" == *\" ]]; then
    value="${value:1:${#value}-2}"
  elif [[ "$value" == \'*\' && "$value" == *\' ]]; then
    value="${value:1:${#value}-2}"
  fi

  SECRET_VALUE="$value"
  unset SECRET_KEY SECRET_INPUT
}

validate_secret_basic() {
  [[ -n "$SECRET_VALUE" ]] || die "SECRET_KEY пустой."
  [[ "$SECRET_VALUE" != *$'\n'* && "$SECRET_VALUE" != *$'\r'* ]] || die "SECRET_KEY содержит перенос строки."
  [[ "$SECRET_VALUE" =~ ^[A-Za-z0-9_+/=-]+$ ]] || die "SECRET_KEY содержит недопустимые символы."
  (( ${#SECRET_VALUE} >= 128 && ${#SECRET_VALUE} <= 131072 )) || die "Некорректная длина SECRET_KEY для Node 3.x."
}

validate_secret_payload() {
  local check_dir=""
  local cert_public=""
  local key_public=""
  check_dir="$(mktemp -d /tmp/remnanode-secret-check.XXXXXX)"
  SECRET_CHECK_DIR="$check_dir"
  chmod 0700 "$check_dir"

  if ! printf '%s' "$SECRET_VALUE" | python3 -c '
import base64, json, os, sys
out = sys.argv[1]
raw = sys.stdin.buffer.read().strip()
try:
    raw += b"=" * (-len(raw) % 4)
    try:
        decoded = base64.b64decode(raw, validate=True)
    except Exception:
        decoded = base64.urlsafe_b64decode(raw)
    payload = json.loads(decoded.decode("utf-8"))
except Exception:
    raise SystemExit(1)
files = {
    "caCertPem": "ca.pem",
    "jwtPublicKey": "jwt-public.pem",
    "nodeCertPem": "node-cert.pem",
    "nodeKeyPem": "node-key.pem",
}
if not isinstance(payload, dict) or any(not isinstance(payload.get(k), str) or not payload[k].strip() for k in files):
    raise SystemExit(1)
for key, name in files.items():
    path = os.path.join(out, name)
    value = payload[key].replace("\\n", "\n").replace("\r\n", "\n")
    with open(path, "x", encoding="utf-8", newline="\n") as handle:
        handle.write(value)
    os.chmod(path, 0o600)
' "$check_dir"
  then
    rm -rf "$check_dir"
    SECRET_CHECK_DIR=""
    die "SECRET_KEY не является валидным PKI payload RemnaNode 3.x. Скопируйте его заново из обновлённой панели."
  fi

  if ! openssl x509 -in "$check_dir/ca.pem" -checkend "$TLS_MIN_VALID_SECONDS" -noout >/dev/null 2>&1 || \
     ! openssl x509 -in "$check_dir/node-cert.pem" -checkend "$TLS_MIN_VALID_SECONDS" -noout >/dev/null 2>&1 || \
     ! openssl pkey -in "$check_dir/node-key.pem" -noout >/dev/null 2>&1 || \
     ! openssl pkey -pubin -in "$check_dir/jwt-public.pem" -noout >/dev/null 2>&1 || \
     ! openssl verify -CAfile "$check_dir/ca.pem" "$check_dir/node-cert.pem" >/dev/null 2>&1; then
    rm -rf "$check_dir"
    SECRET_CHECK_DIR=""
    die "Сертификаты/ключи SECRET_KEY повреждены, просрочены или не образуют доверенную цепочку."
  fi

  cert_public="$(openssl x509 -in "$check_dir/node-cert.pem" -pubkey -noout | \
    openssl pkey -pubin -outform DER 2>/dev/null | sha256sum | awk '{print $1}')"
  key_public="$(openssl pkey -in "$check_dir/node-key.pem" -pubout -outform DER 2>/dev/null | \
    sha256sum | awk '{print $1}')"
  rm -rf "$check_dir"
  SECRET_CHECK_DIR=""
  [[ -n "$cert_public" && "$cert_public" == "$key_public" ]] || \
    die "nodeCertPem и nodeKeyPem в SECRET_KEY не образуют пару."
}

# Decide before loading any previous installation. Explicit profile options,
# unattended deployments, update and repair keep their original semantics.
standard_install_requested() {
  [[ "$MODE" == install && -n "$PANEL_IPS_INPUT" && "$ADVANCED_INSTALL" == 0 ]] &&
    ! bool_true "$YES" &&
    [[ -z "$XHTTP_DOMAIN_INPUT$MASKED_BBR_DOMAIN_INPUT$SECRET_FILE$SECRET_INPUT" &&
       -z "$ENABLE_XHTTP_EXPLICIT$ENABLE_MASKED_BBR_EXPLICIT$EXPECT_HYSTERIA_EXPLICIT" &&
       -z "$XHTTP_PATH_EXPLICIT$XHTTP_SOCKET_EXPLICIT$XHTTP_TCP_PORT_EXPLICIT" &&
       -z "$HYSTERIA_PORT_EXPLICIT$ENABLE_BBR_EXPLICIT$TLS_CERT_FILE$TLS_KEY_FILE" ]]
}

configure_standard_install() {
  # Only the panel supplies Xray's users, QUIC congestion and optional masking.
  # Never invent a Salamander password for a panel-managed profile.
  ENABLE_XHTTP=1
  XHTTP_DOMAIN_INPUT=""
  XHTTP_PATH="$DEFAULT_XHTTP_PATH"
  XHTTP_SOCKET="$DEFAULT_XHTTP_SOCKET"
  XHTTP_TCP_PORT=""
  ENABLE_MASKED_BBR=0
  MASKED_BBR_DOMAIN_INPUT=""
  MASKED_BBR_DOMAIN=""
  EXPECT_HYSTERIA=1
  HYSTERIA_PORT=443
  ENABLE_BBR=1
  SECRET_VALUE=""
  if ! bool_true "$DRY_RUN"; then
    log "После ввода домена и SECRET_KEY установка начнётся автоматически. Действующая нода перезапустится. Для отмены нажмите Ctrl+C."
  fi
}

collect_inputs() {
  local required_port=""
  STANDARD_INSTALL=0
  if standard_install_requested; then
    STANDARD_INSTALL=1
  fi
  load_saved_state
  if bool_true "$STANDARD_INSTALL"; then
    configure_standard_install
  else
    detect_legacy_xhttp
  fi
  validate_existing_compose_overrides

  PANEL_IPS="$(normalize_panel_ips "$PANEL_IPS_INPUT")"
  if [[ -z "$PANEL_IPS" && -r /etc/cake_panel/trusted_panel_ips.txt ]]; then
    PANEL_IPS="$(normalize_panel_ips "$(tr '\n' ' ' </etc/cake_panel/trusted_panel_ips.txt)")"
  fi
  if [[ -z "$PANEL_IPS" ]]; then
    bool_true "$YES" && die "В non-interactive режиме нужен PANEL_IP/PANEL_IPS."
    ask 'IP или CIDR мастер-панели: '
    PANEL_IPS="$(normalize_panel_ips "$PROMPT_VALUE")"
  fi
  validate_panel_ips_basic

  if [[ "$ENABLE_MASKED_BBR" == "auto" ]]; then
    if [[ -n "$MASKED_BBR_DOMAIN_INPUT" ]]; then
      ENABLE_MASKED_BBR=1
    elif bool_true "$YES"; then
      ENABLE_MASKED_BBR=0
    else
      ask_bool 'Настроить рабочий masked BBR (Hysteria 2 + TLS/H3 + Salamander без GECKO)? [y/д/N/н]'
      ENABLE_MASKED_BBR="$PROMPT_VALUE"
    fi
  fi

  if bool_true "$ENABLE_MASKED_BBR"; then
    EXPECT_HYSTERIA=1
    [[ -n "$ENABLE_QUIC_TUNING_EXPLICIT" ]] || ENABLE_QUIC_TUNING=0
    MASKED_BBR_DOMAIN="$(normalize_domain "$MASKED_BBR_DOMAIN_INPUT")"
    if [[ -z "$MASKED_BBR_DOMAIN" ]]; then
      bool_true "$YES" && die "Для masked BBR нужен MASKED_BBR_DOMAIN."
      while ! validate_domain "$MASKED_BBR_DOMAIN"; do
        ask 'Домен masked BBR: '
        MASKED_BBR_DOMAIN="$(normalize_domain "$PROMPT_VALUE")"
        validate_domain "$MASKED_BBR_DOMAIN" || warn "Введите корректный домен без https:// и пути."
      done
    fi
    validate_domain "$MASKED_BBR_DOMAIN" || die "Некорректный MASKED_BBR_DOMAIN."
    for required_port in 80 443; do
      if ! port_in_csv "$required_port" "$PUBLIC_TCP_PORTS"; then
        [[ -n "$PUBLIC_TCP_PORTS" ]] && PUBLIC_TCP_PORTS="$required_port,$PUBLIC_TCP_PORTS" || PUBLIC_TCP_PORTS="$required_port"
      fi
    done
    if ! port_in_csv 443 "$PUBLIC_UDP_PORTS"; then
      [[ -n "$PUBLIC_UDP_PORTS" ]] && PUBLIC_UDP_PORTS="443,$PUBLIC_UDP_PORTS" || PUBLIC_UDP_PORTS=443
    fi
  fi

  if [[ "$ENABLE_XHTTP" == "auto" ]]; then
    if [[ -n "$XHTTP_DOMAIN_INPUT" ]]; then
      ENABLE_XHTTP=1
    elif bool_true "$YES"; then
      ENABLE_XHTTP=0
    else
      ask_bool 'Настроить также xHTTP через Nginx/TLS? [y/д/N/н]'
      ENABLE_XHTTP="$PROMPT_VALUE"
    fi
  fi

  if bool_true "$ENABLE_XHTTP"; then
    if [[ -z "$XHTTP_DOMAIN_INPUT" ]] && bool_true "$ENABLE_MASKED_BBR"; then
      XHTTP_DOMAIN_INPUT="$MASKED_BBR_DOMAIN"
    fi
    XHTTP_DOMAIN="$(normalize_domain "$XHTTP_DOMAIN_INPUT")"
    if [[ -z "$XHTTP_DOMAIN" ]]; then
      bool_true "$YES" && die "Для xHTTP нужен XHTTP_DOMAIN."
      while ! validate_domain "$XHTTP_DOMAIN"; do
        if bool_true "$STANDARD_INSTALL"; then
          ask 'Домен ноды для XHTTP и Hysteria 2: '
        else
          ask 'Домен xHTTP: '
        fi
        XHTTP_DOMAIN="$(normalize_domain "$PROMPT_VALUE")"
        if bool_true "$STANDARD_INSTALL" && [[ "$XHTTP_DOMAIN" =~ ^[0-9.]+$ ]]; then
          XHTTP_DOMAIN=""
        fi
        validate_domain "$XHTTP_DOMAIN" || warn "Введите корректный домен и нажмите Enter один раз."
      done
    fi
    if bool_true "$STANDARD_INSTALL" && [[ "$XHTTP_DOMAIN" == "${SAVED_XHTTP_DOMAIN:-}" ]] &&
       bool_true "${SAVED_ENABLE_XHTTP:-0}"; then
      XHTTP_PATH="${SAVED_XHTTP_PATH:-$DEFAULT_XHTTP_PATH}"
      XHTTP_SOCKET="${SAVED_XHTTP_SOCKET:-$DEFAULT_XHTTP_SOCKET}"
      XHTTP_TCP_PORT="${SAVED_XHTTP_TCP_PORT:-}"
    fi
    validate_xhttp
    if bool_true "$ENABLE_MASKED_BBR" && [[ "$XHTTP_DOMAIN" != "$MASKED_BBR_DOMAIN" ]]; then
      die "Для совместного masked BBR + xHTTP укажите один и тот же домен."
    fi
    if ! port_in_csv 80 "$PUBLIC_TCP_PORTS"; then
      if [[ -n "$PUBLIC_TCP_PORTS" ]]; then
        PUBLIC_TCP_PORTS="80,$PUBLIC_TCP_PORTS"
      else
        PUBLIC_TCP_PORTS="80"
      fi
    fi
    if ! port_in_csv 443 "$PUBLIC_TCP_PORTS"; then
      if [[ -n "$PUBLIC_TCP_PORTS" ]]; then
        PUBLIC_TCP_PORTS="443,$PUBLIC_TCP_PORTS"
      else
        PUBLIC_TCP_PORTS="443"
      fi
    fi
  elif bool_true "$ENABLE_MASKED_BBR"; then
    # Certificate and ordinary HTTPS-cover helpers share this edge domain even
    # when the optional xHTTP location is disabled.
    XHTTP_DOMAIN="$MASKED_BBR_DOMAIN"
  else
    XHTTP_DOMAIN=""
  fi

  if bool_true "$EXPECT_HYSTERIA" && ! bool_true "$ENABLE_XHTTP" && ! bool_true "$ENABLE_MASKED_BBR"; then
    if [[ -n "$TLS_CERT_FILE" || -n "$TLS_KEY_FILE" ]]; then
      [[ -n "$TLS_CERT_FILE" && -n "$TLS_KEY_FILE" ]] || \
        die "Для Hysteria нужно задать и TLS_CERT_FILE, и TLS_KEY_FILE."
    elif [[ ! -r "$TLS_DIR/fullchain.pem" || ! -r "$TLS_DIR/privkey.pem" ]]; then
      warn "Локальная TLS-пара Hysteria отсутствует: сертификат должен передаваться панелью в профиле. Иначе задайте TLS_CERT_FILE/TLS_KEY_FILE."
    fi
  fi
  if ! bool_true "$STANDARD_INSTALL"; then
    detect_existing_secret
  fi
  if [[ -z "$SECRET_VALUE" ]]; then
    bool_true "$YES" && die "В non-interactive режиме нужен SECRET_FILE или SECRET_KEY."
    ask_secret
    normalize_node_secret "$PROMPT_VALUE"
    PROMPT_VALUE=""
  fi
  validate_secret_basic
  validate_settings
}

preflight_host() {
  local os_id=""
  local os_like=""
  local arch=""
  local kernel=""
  local mem_mb=""
  local cpu_count=""
  local free_mb=""
  local existing_node_mb=0
  local swap_reserve_mb=0
  local required_free_mb=1536
  local current_swap_mb=0
  local control_listener=""
  local image_reserve_mb=0
  local image_size_bytes=0
  local backup_free_mb=0
  local backup_need_mb=256
  local opt_free_mb=0
  local docker_free_mb=0
  local docker_root="/var/lib/docker"
  local backup_device=""
  local docker_device=""
  local listener_pid=""
  local node_pids=""
  local listener_line=""

  [[ -r /etc/os-release ]] || die "Не удалось определить ОС."
  [[ ! -L "$NODE_ROOT" && ! -L "$TLS_DIR" && ! -L "$STATE_DIR" && ! -L "$BACKUP_ROOT" ]] || \
    die "Управляемые каталоги не должны быть symlink: Node/TLS/state/backup. Проверьте пути вручную."
  # shellcheck disable=SC1091
  source /etc/os-release
  os_id="${ID:-}"
  os_like="${ID_LIKE:-}"
  case " $os_id $os_like " in
    *" ubuntu "*|*" debian "*) ;;
    *) die "Поддерживаются только Ubuntu и Debian. Обнаружено: ${PRETTY_NAME:-unknown}" ;;
  esac

  [[ "$(tr -d '\n' </proc/1/comm 2>/dev/null || true)" == "systemd" ]] || \
    die "Требуется systemd как PID 1."

  arch="$(uname -m)"
  case "$arch" in
    x86_64|amd64|aarch64|arm64) ;;
    *) die "Официальный RemnaNode поддерживает linux/amd64 и linux/arm64, обнаружено: $arch." ;;
  esac

  kernel="$(uname -r | cut -d- -f1)"
  if ! version_ge "$kernel" "5.7"; then
    if bool_true "$ALLOW_OLD_KERNEL"; then
      warn "Kernel $kernel ниже 5.7: Node запустится, но nftables plugins могут не работать."
    else
      die "Kernel $kernel ниже 5.7. Обновите kernel или задайте ALLOW_OLD_KERNEL=1."
    fi
  fi

  mem_mb="$(awk '/MemTotal/ {print int($2/1024)}' /proc/meminfo)"
  cpu_count="$(getconf _NPROCESSORS_ONLN 2>/dev/null || nproc)"
  measure_filesystem / free_mb
  current_swap_mb="$(awk '/SwapTotal/ {print int($2/1024)}' /proc/meminfo)"
  if bool_true "$AUTO_SWAP"; then
    if (( mem_mb < 1536 && current_swap_mb < 512 )); then
      swap_reserve_mb=1024
    elif (( mem_mb < 2048 && current_swap_mb == 0 )); then
      swap_reserve_mb=512
    fi
  fi
  if [[ -d "$NODE_ROOT" ]]; then
    existing_node_mb="$(du -sm "$NODE_ROOT" 2>/dev/null | awk '{print $1}' || printf '0')"
    [[ "$existing_node_mb" =~ ^[0-9]+$ ]] || existing_node_mb=0
  fi
  if (( ! DEFER_DOCKER_START )) && command -v docker >/dev/null 2>&1 && docker inspect remnanode >/dev/null 2>&1; then
    image_size_bytes="$(docker image inspect --format '{{.Size}}' "$(docker inspect --format '{{.Image}}' remnanode)" 2>/dev/null || printf '0')"
    [[ "$image_size_bytes" =~ ^[0-9]+$ ]] || image_size_bytes=0
    image_reserve_mb=$(((image_size_bytes + 1048575) / 1048576))
  fi
  required_free_mb=$((required_free_mb + swap_reserve_mb + existing_node_mb + image_reserve_mb))
  backup_need_mb=$((backup_need_mb + existing_node_mb + image_reserve_mb))
  (( cpu_count >= 1 )) || die "Нужен минимум 1 CPU."
  if (( mem_mb < 768 )) && ! bool_true "$ALLOW_LOW_MEMORY"; then
    die "RAM ${mem_mb} MiB ниже безопасного минимума. Нужен VPS от 1 GiB или ALLOW_LOW_MEMORY=1."
  fi
  (( free_mb >= required_free_mb )) || \
    die "Недостаточно места: свободно ${free_mb} MiB, безопасный минимум сейчас ${required_free_mb} MiB (image/packages/backup/swap)."

  measure_filesystem "$BACKUP_ROOT" backup_free_mb backup_device
  measure_filesystem "$NODE_ROOT" opt_free_mb
  if (( ! DEFER_DOCKER_START )) && command -v docker >/dev/null 2>&1 && docker info >/dev/null 2>&1; then
    docker_root="$(docker info --format '{{.DockerRootDir}}' 2>/dev/null || printf '/var/lib/docker')"
  fi
  measure_filesystem "$docker_root" docker_free_mb docker_device
  if [[ "$backup_device" == "$docker_device" ]]; then
    backup_need_mb=$((backup_need_mb + 1024))
  fi
  (( backup_free_mb >= backup_need_mb )) || \
    die "Недостаточно места на filesystem backup: ${backup_free_mb} MiB, требуется около ${backup_need_mb} MiB ($BACKUP_ROOT)."
  (( opt_free_mb >= 256 )) || die "На filesystem $NODE_ROOT осталось меньше 256 MiB."
  (( docker_free_mb >= 1024 )) || \
    die "На Docker filesystem ($docker_root) нужно минимум 1024 MiB свободного места."

  if command -v timedatectl >/dev/null 2>&1; then
    if [[ "$(timedatectl show -p NTPSynchronized --value 2>/dev/null || true)" == "no" ]]; then
      warn "NTP пока не синхронизирован. Неверное время может ломать mTLS."
    fi
  fi

  if bool_true "$MANAGE_FIREWALL" && systemctl is-active --quiet firewalld.service 2>/dev/null; then
    die "Обнаружен активный firewalld. Отключите его или запустите с --no-firewall и настройте ${NODE_PORT}/tcp вручную."
  fi
  if (( ! DEFER_DOCKER_START )) && command -v docker >/dev/null 2>&1 && ! docker info >/dev/null 2>&1; then
    die "Docker daemon недоступен. Не запускаю его в preflight: иначе можно запустить намеренно остановленные контейнеры. Проверьте Docker и запустите его вручную перед полным backup."
  fi
  if command -v ss >/dev/null 2>&1; then
    control_listener="$(ss -H -ltnp "( sport = :$NODE_PORT )" 2>/dev/null || true)"
    if [[ -n "$control_listener" ]]; then
      (( ! DEFER_DOCKER_START )) || die "Control port $NODE_PORT занят при выключенном Docker."
      # The mere existence of a remnanode container does not make every
      # listener its own. In particular never firewall the host SSH port.
      node_pids="$(docker top remnanode -eo pid 2>/dev/null | awk 'NR>1 {print $1}' || true)"
      while IFS= read -r listener_line; do
        listener_pid="$(sed -n 's/.*pid=\([0-9][0-9]*\).*/\1/p' <<<"$listener_line")"
        if [[ -z "$listener_pid" ]] || ! grep -Fxq "$listener_pid" <<<"$node_pids"; then
          die "Control port $NODE_PORT занят не подтверждённым процессом ноды: $listener_line"
        fi
      done <<<"$control_listener"
    fi
  fi

  log "Preflight: ${PRETTY_NAME:-$os_id}, kernel=$kernel, arch=$arch, CPU=$cpu_count, RAM=${mem_mb}MiB, free=${free_mb}MiB"
}

print_plan() {
  log "План установки"
  printf '  mode:             %s\n' "$MODE"
  printf '  panel compatible: %s\n' "$PANEL_COMPAT_VERSION"
  printf '  node version:     %s\n' "$NODE_VERSION"
  if (( RESUME_TLS )); then
    printf '  TLS resume:       local Docker images only, mandatory self-test, no kernel build\n'
  else
    printf '  Hysteria revoke:  isolated TCP/UDP/VLESS self-test; automatic verified patch if needed\n'
  fi
  printf '  node port:        %s/tcp\n' "$NODE_PORT"
  printf '  panel sources:    (hidden)\n'
  printf '  firewall:         %s\n' "$MANAGE_FIREWALL"
  printf '  public TCP ports: %s\n' "${PUBLIC_TCP_PORTS:-none}"
  printf '  public UDP ports: %s\n' "${PUBLIC_UDP_PORTS:-none}"
  if bool_true "$MANAGE_FIREWALL"; then
    printf '  SMTP anti-abuse:  OUTPUT=%s FORWARD=%s (tcp/%s)\n' "$BLOCK_SMTP_EGRESS" "$BLOCK_SMTP_FORWARD" "$SMTP_EGRESS_PORTS"
  else
    printf '  SMTP anti-abuse:  disabled together with installer firewall\n'
  fi
  printf '  anti-abuse guards: spamhaus=%s ssh22=%s dns53=%s bittorrent=%s\n' \
    "$ENABLE_SPAMHAUS_EGRESS_GUARD" "$ENABLE_OUTBOUND_SSH_GUARD" \
    "$ENABLE_DNS_REFLECTION_GUARD" "$ENABLE_BITTORRENT_GUARD"
  printf '  port 47800 guard: %s\n' "$MANAGE_FIREWALL"
  printf '  BBR baseline:     %s\n' "$ENABLE_BBR"
  printf '  offload/qdisc:    %s (host-wide, opt-in)\n' "$ENABLE_QUIC_TUNING"
  printf '  automatic swap:   %s\n' "$AUTO_SWAP"
  printf '  safe maintenance: %s (keep %s backups)\n' "$ENABLE_MAINTENANCE" "$BACKUP_RETENTION"
  printf '  native plugins:   %s\n' "$REQUIRE_NODE_PLUGINS"
  printf '  Hysteria check:   %s, udp/%s\n' "$EXPECT_HYSTERIA" "$HYSTERIA_PORT"
  if bool_true "$ENABLE_MASKED_BBR"; then
    printf '  masked BBR:       Hysteria 2 + TLS/h3 + BBR + Salamander (no GECKO)\n'
    printf '  masked domain:    (hidden)\n'
    printf '  mobile profile:   disablePathMTUDiscovery=true; normal offload/qdisc preserved\n'
  fi
  if bool_true "$ENABLE_XHTTP"; then
    printf '  xHTTP domain:     (hidden)\n'
    printf '  xHTTP path:       %s\n' "$XHTTP_PATH"
    printf '  xHTTP upstream:  %s\n' "${XHTTP_TCP_PORT:+127.0.0.1:}${XHTTP_TCP_PORT:-$XHTTP_SOCKET}"
    printf '  xHTTP transport:  HTTP/2 over TLS (HTTP/3 disabled)\n'
  else
    printf '  xHTTP module:     disabled\n'
  fi
  printf '  secret:           valid-looking, length=%s (hidden)\n' "${#SECRET_VALUE}"
}

apt_retry() {
  local attempt=1
  local max=4
  local rc=0
  local log_path=""

  while :; do
    if ! prepare_package_network; then
      warn "DNS preflight не смог полностью восстановить resolver; продолжаю попытку apt и сохраню подробный лог ошибки."
    fi
    log_path="$(apt_log_path_for_attempt "apt-${attempt}")"
    APT_LAST_LOG="$log_path"
    if apt-get -o "DPkg::Lock::Timeout=$APT_LOCK_TIMEOUT" -o APT::Update::Error-Mode=any \
      -o Acquire::Retries=2 -o Acquire::http::Timeout=30 -o Acquire::https::Timeout=30 \
      -o Dpkg::Use-Pty=0 -o Dpkg::Options::=--force-confdef -o Dpkg::Options::=--force-confold \
      "$@" </dev/null 2>&1 | tee "$log_path"; then
      return 0
    else
      # Capture the failed pipeline here. `$?` AFTER `fi` is zero without an
      # else branch, which previously reported four failed attempts as success.
      rc=$?
    fi
    if apt_output_contains_dns_error "$log_path"; then
      warn "apt-get $* завершился DNS-ошибкой; пробую восстановить resolver и повторить."
      prepare_package_network || true
    fi
    if (( attempt >= max )); then
      warn "Последний лог apt сохранён: $log_path"
      return "$rc"
    fi
    warn "apt-get $* не выполнен, повтор $attempt/$max"
    sleep $((attempt * 4))
    ((attempt++))
  done
}

install_base_packages() {
  log "Устанавливаю минимальные зависимости"
  apt_retry update
  apt_retry install -y --no-install-recommends \
    ca-certificates curl ethtool gnupg iproute2 iptables nftables openssl \
    python3 procps kmod logrotate tar gzip util-linux

  if bool_true "$RUN_SYSTEM_UPGRADE"; then
    log "Выполняю opt-in обновление пакетов ОС"
    apt_retry upgrade -y
  fi
}

ensure_docker() {
  local installer=""
  local attempt=1 rc=0 apt_config="" docker_log=""
  log "Проверяю Docker Engine и Compose после установки пакетов."

  if command -v docker >/dev/null 2>&1 && ! docker compose version >/dev/null 2>&1; then
    die "Docker уже установлен без Compose plugin. Установите совместимый Docker Compose v2/v5 и повторите: существующий Engine автоматически не заменяю."
  fi
  if command -v docker >/dev/null 2>&1 && docker compose version >/dev/null 2>&1; then
    systemctl enable docker.service >/dev/null || die "Не удалось включить Docker при загрузке."
    systemctl start docker.service >/dev/null || die "Не удалось запустить Docker."
    docker info >/dev/null 2>&1 || die "Docker daemon недоступен после запуска."
    return 0
  fi

  log "Устанавливаю Docker Engine и Compose plugin официальным способом"
  installer="$(mktemp /tmp/get-docker.XXXXXX.sh)"
  curl --proto '=https' --proto-redir '=https' --tlsv1.2 -fsSL \
    --connect-timeout 15 --max-time 120 --retry 3 --retry-delay 3 \
    https://get.docker.com -o "$installer"
  sh -n "$installer" || die "Получен некорректный Docker installer."
  apt_config="$(mktemp /tmp/remnanode-docker-apt.XXXXXX)"
  printf 'Acquire::Retries "2";\nAcquire::http::Timeout "30";\nAcquire::https::Timeout "30";\nDPkg::Lock::Timeout "%s";\nAPT::Update::Error-Mode "any";\nDpkg::Use-Pty "0";\nDpkg::Options { "--force-confdef"; "--force-confold"; };\n' \
    "$APT_LOCK_TIMEOUT" >"$apt_config"
  while (( attempt <= 3 )); do
    docker_log="$(apt_log_path_for_attempt "docker-${attempt}")"
    APT_LAST_LOG="$docker_log"
    if APT_CONFIG="$apt_config" sh "$installer" </dev/null 2>&1 | tee "$docker_log"; then
      rc=0
      break
    else
      rc=$?
    fi
    (( attempt == 3 )) && break
    warn "Установка Docker прервана (код $rc); повтор $attempt/3. Репозитории ОС не подменяются."
    sleep $((attempt * 4))
    ((attempt++))
  done
  rm -f -- "$apt_config"
  rm -f "$installer"
  (( rc == 0 )) || die "Docker не установлен после 3 попыток; точный лог: $docker_log"
  systemctl enable docker.service >/dev/null
  systemctl start docker.service
  docker info >/dev/null 2>&1 || die "Docker daemon недоступен после установки."
  docker compose version >/dev/null 2>&1 || die "Docker Compose v2 не установлен."
}

legacy_paths() {
  cat <<'EOF'
/usr/local/sbin/remnanode-watchdog.sh
/etc/systemd/system/remnanode-watchdog.service
/etc/systemd/system/remnanode-watchdog.timer
/usr/local/sbin/remnanode-bbr-telemetry-deps.sh
/etc/systemd/system/remnanode-bbr-telemetry-deps.service
/etc/systemd/system/remnanode-bbr-telemetry-deps.timer
/usr/local/sbin/remnanode-oom-guard.sh
/etc/systemd/system/remnanode-oom-guard.service
/etc/systemd/system/remnanode-oom-guard.timer
/usr/local/sbin/remnanode-nightly-cleanup.sh
/etc/systemd/system/remnanode-nightly-cleanup.service
/etc/systemd/system/remnanode-nightly-cleanup.timer
/usr/local/sbin/remnanode-rps.sh
/etc/systemd/system/remnanode-rps.service
/etc/systemd/system/remnanode-qdisc.service
/usr/local/sbin/remnanode-offload-tune.sh
/etc/systemd/system/remnanode-offload-tune.service
/usr/local/sbin/remnanode-mss-clamp.sh
/etc/systemd/system/remnanode-mss-clamp.service
/usr/local/sbin/remnanode-xhttp-sync.sh
/etc/systemd/system/remnanode-xhttp-sync.service
/etc/systemd/system/remnanode-xhttp-sync.timer
/etc/systemd/system/remnanode-compose.service
/etc/systemd/system/node-mtu.service
/etc/systemd/system/nginx.service.d/oom-protect.conf
/etc/systemd/system/nginx.service.d/limits.conf
/etc/systemd/system/nginx.service.d/restart-on-failure.conf
/etc/nginx/conf.d/00-tokervpn-xhttp-tuning.conf
/etc/nginx/sites-available/remnanode-xhttp-http.conf
/etc/nginx/sites-enabled/remnanode-xhttp-http.conf
/etc/nginx/sites-available/remnanode-xhttp-h3-8443.conf
/etc/nginx/sites-enabled/remnanode-xhttp-h3-8443.conf
/etc/ssh/sshd_config.d/99-remnanode-stability.conf
/etc/systemd/resolved.conf.d/99-remnanode.conf
/etc/security/limits.d/99-remnanode.conf
EOF
}

legacy_units() {
  cat <<'EOF'
remnanode-watchdog.timer
remnanode-watchdog.service
remnanode-bbr-telemetry-deps.timer
remnanode-bbr-telemetry-deps.service
remnanode-oom-guard.timer
remnanode-oom-guard.service
remnanode-nightly-cleanup.timer
remnanode-nightly-cleanup.service
remnanode-rps.service
remnanode-qdisc.service
remnanode-offload-tune.service
remnanode-mss-clamp.service
remnanode-xhttp-sync.timer
remnanode-xhttp-sync.service
remnanode-compose.service
node-mtu.service
EOF
}

managed_units() {
  cat <<'EOF'
remnanode-maintenance.timer
remnanode-profile-health.timer
remnanode-xhttp-socket-guard.timer
remnanode-xhttp-socket-guard.service
remnanode-cascade-reconcile.timer
remnanode-cascade-reconcile.service
toker-sweden-check.timer
toker-sweden-check.service
remnanode-quic-runtime.service
remnanode-firewall.service
remnanode-spamhaus-egress-guard.timer
remnanode-spamhaus-egress-guard.service
remnanode-outbound-ssh-guard.service
remnanode-ssh-peers.service
remnanode-dns-reflection-guard.service
vpn-torrent-guard.service
remnanode-bittorrent-guard.service
remnanode-ssh-peers-pull.timer
remnanode-ssh-peers-pull.service
docker.service
docker.socket
containerd.service
nginx.service
certbot.timer
EOF
  if (( ROLLBACK_LEGACY_SECURITY == 0 )); then
    printf '%s\n' fail2ban.service tokervpn-port-47800-guard.service tokervpn-port-47800-guard.timer
  fi
}

backup_system_paths() {
  local -a relative=()
  local path=""
  BACKUP_HAS_SYSTEM_FILES=0

  while IFS= read -r path; do
    [[ -e "$path" || -L "$path" ]] || continue
    relative+=("${path#/}")
  done < <(legacy_paths)

  for path in \
    "$SYSCTL_FILE" "$LOGROTATE_FILE" "$FIREWALL_SCRIPT" "$FIREWALL_SERVICE" \
    "$INSTALLER_CONFIG" "$STATE_FILE" "$NGINX_SITE_AVAILABLE" "$NGINX_SITES_ENABLED_SITE" \
    "$NGINX_CONF_D_SITE" "$NGINX_BOOTSTRAP_AVAILABLE" "$NGINX_SITES_ENABLED_BOOTSTRAP" \
    "$NGINX_CONF_D_BOOTSTRAP" \
    "$CERT_DEPLOY_HOOK" "$NGINX_CAPACITY_DROPIN" "$MAINTENANCE_SCRIPT" "$MAINTENANCE_SERVICE" \
    "$MAINTENANCE_TIMER" "$XHTTP_GUARD_SCRIPT" "$XHTTP_GUARD_SERVICE" "$XHTTP_GUARD_TIMER" \
    "$PROFILE_HEALTH_SCRIPT" "$PROFILE_HEALTH_TIMER" "$PROFILE_HEALTH_SERVICE" \
    "$TRANSPORT_SCRIPT" "$TRANSPORT_TIMER" "$TRANSPORT_SERVICE" "$TRANSPORT_LIMIT" \
    "$CASCADE_SCRIPT" "$CASCADE_SERVICE" "$CASCADE_TIMER" \
    "$QUIC_RUNTIME_SCRIPT" "$QUIC_RUNTIME_SERVICE" \
    "$SPAMHAUS_EGRESS_GUARD_SCRIPT" "$SPAMHAUS_EGRESS_GUARD_SERVICE" "$SPAMHAUS_EGRESS_GUARD_TIMER" \
    "$OUTBOUND_SSH_GUARD_SCRIPT" "$OUTBOUND_SSH_GUARD_SERVICE" \
    "$SSH_PEERS_SCRIPT" "$SSH_PEERS_FILE" "$SSH_PEERS_SERVICE" "$SSH_PEERS_NETWORKS_SCRIPT" \
    "$SSH_PEERS_OUTBOUND_DROPIN" "$SSH_PEERS_SPAMHAUS_DROPIN" \
    "$SSH_PEERS_PULL_SCRIPT" "$SSH_PEERS_PULL_SERVICE" "$SSH_PEERS_PULL_TIMER" \
    "$PROFILE_SCOPE_FILE" "$MONITOR_SITE" "$SSH_PEERS_PUBLIC_KEY" "$SSH_PEERS_TOKEN" "$SSH_PEERS_NODE_IP" \
    "$DNS_REFLECTION_GUARD_SCRIPT" "$DNS_REFLECTION_GUARD_SERVICE" \
    "$BITTORRENT_GUARD_SCRIPT" "$BITTORRENT_GUARD_SERVICE" \
    /usr/local/sbin/remnanode-bittorrent-guard.sh /etc/systemd/system/remnanode-bittorrent-guard.service \
    "$JOURNALD_DROPIN" "$LEGACY_REBOOT_MARKER" "$TLS_DIR" "$PANEL_IPS_FILE" \
    "$COVER_ROOT/index.html" "$COVER_ROOT/404.html" "$HYSTERIA_MASQUERADE_FILE" \
    "$MASKED_BBR_CONTRACT_FILE" "$MASKED_BBR_PASSWORD_FILE" \
    "$SCTP_CONF" "$SSH_JAIL" "$PORT_GUARD" "$PORT_GUARD_SERVICE" "$PORT_GUARD_TIMER" "$PORT_GUARD_STATE" "$NGINX_DEFAULT_SITE" \
    /etc/nginx/conf.d/00-remnanode-hash-tuning.conf \
    /etc/fstab /etc/nginx/nginx.conf /etc/ufw/user.rules /etc/ufw/user6.rules; do
    [[ -e "$path" || -L "$path" ]] || continue
    case " ${relative[*]} " in
      *" ${path#/} "*) ;;
      *) relative+=("${path#/}") ;;
    esac
  done

  if (( ${#relative[@]} > 0 )); then
    tar -C / -czf "$BACKUP_DIR/system-files.tgz" "${relative[@]}"
    chmod 0600 "$BACKUP_DIR/system-files.tgz"
    BACKUP_HAS_SYSTEM_FILES=1
  fi
}

managed_sysctl_keys() {
  cat <<'EOF'
fs.file-max
net.core.somaxconn
net.core.netdev_max_backlog
net.core.rmem_max
net.core.wmem_max
net.core.rmem_default
net.core.wmem_default
net.ipv4.ip_local_port_range
net.ipv4.tcp_fastopen
net.ipv4.tcp_fin_timeout
net.ipv4.tcp_keepalive_time
net.ipv4.tcp_keepalive_intvl
net.ipv4.tcp_keepalive_probes
net.ipv4.tcp_max_syn_backlog
net.ipv4.tcp_mtu_probing
net.ipv4.tcp_slow_start_after_idle
net.ipv4.tcp_rmem
net.ipv4.tcp_wmem
net.ipv4.udp_mem
net.ipv4.udp_rmem_min
net.ipv4.udp_wmem_min
net.netfilter.nf_conntrack_max
net.core.default_qdisc
net.ipv4.tcp_congestion_control
EOF
}

managed_sysctl_key_allowed() {
  local wanted="$1"
  local key=""
  while IFS= read -r key; do
    [[ "$wanted" == "$key" ]] && return 0
  done < <(managed_sysctl_keys)
  return 1
}

backup_sysctl_runtime() {
  local key=""
  local value=""
  : >"$BACKUP_DIR/sysctl-runtime.tsv"
  while IFS= read -r key; do
    value="$(sysctl -n "$key" 2>/dev/null || true)"
    [[ -n "$value" && "$value" != *$'\n'* ]] || continue
    # Linux renders vector sysctls such as tcp_rmem with tabs. Normalize the
    # separators so the TSV backup keeps the complete value and rollback can
    # restore it as one quoted sysctl assignment.
    value="$(printf '%s' "$value" | tr '\t' ' ' | tr -s ' ')"
    value="$(trim "$value")"
    [[ -n "$value" && "$value" != *$'\t'* ]] || continue
    printf '%s\t%s\n' "$key" "$value" >>"$BACKUP_DIR/sysctl-runtime.tsv"
  done < <(managed_sysctl_keys)
  chmod 0600 "$BACKUP_DIR/sysctl-runtime.tsv"
}

create_backup() {
  local timestamp=""
  local final_backup=""
  local previous_image=""
  local previous_image_id=""
  local had_node_root=0
  local had_container=0
  local was_running=0
  local had_swap_file=0
  local was_swap_active=0
  local unit=""
  local previous_legacy_enabled_units=""
  local previous_legacy_active_units=""
  local previous_managed_enabled_units=""
  local previous_managed_active_units=""
  local had_image_archive=0

  install -d -m 0700 "$BACKUP_ROOT"
  while :; do
    timestamp="$(date -u +%Y%m%dT%H%M%SZ)"
    final_backup="$BACKUP_ROOT/$timestamp"
    [[ -e "$final_backup" ]] || break
    sleep 1
  done
  BACKUP_STAGE_DIR="$BACKUP_ROOT/.partial-$timestamp-$$"
  BACKUP_DIR="$BACKUP_STAGE_DIR"
  install -d -m 0700 "$BACKUP_DIR"

  if [[ -d "$NODE_ROOT" ]]; then
    had_node_root=1
    tar -C / -czf "$BACKUP_DIR/node-root.tgz" \
      --exclude='opt/remnanode/backups' \
      --exclude='opt/remnanode/*.bak.*' \
      opt/remnanode
    chmod 0600 "$BACKUP_DIR/node-root.tgz"
  fi

  if (( ! DEFER_DOCKER_START )) && command -v docker >/dev/null 2>&1 && docker inspect remnanode >/dev/null 2>&1; then
    had_container=1
    previous_image="$(docker inspect --format '{{.Config.Image}}' remnanode 2>/dev/null || true)"
    previous_image_id="$(docker inspect --format '{{.Image}}' remnanode 2>/dev/null || true)"
    [[ "$(docker inspect --format '{{.State.Running}}' remnanode 2>/dev/null || true)" == "true" ]] && was_running=1
    [[ -n "$previous_image" && -n "$previous_image_id" ]] || \
      die "Не удалось определить точный image существующего remnanode для backup."
    docker image save "$previous_image_id" | gzip -1 >"$BACKUP_DIR/previous-image.tar.gz"
    chmod 0600 "$BACKUP_DIR/previous-image.tar.gz"
    gzip -t "$BACKUP_DIR/previous-image.tar.gz"
    had_image_archive=1
  fi
  if [[ "$had_container" == "1" && ! -r "$COMPOSE_FILE" ]]; then
    die "Найден контейнер remnanode без $COMPOSE_FILE; безопасный автоматический rollback невозможен."
  fi
  if [[ -r "$NODE_ROOT/docker-compose.override.yml" && -r "$NODE_ROOT/docker-compose.override.yaml" ]]; then
    die "Одновременно найдены docker-compose.override.yml и .yaml; нельзя однозначно сохранить runtime для rollback."
  fi
  [[ -e /swapfile-remnanode ]] && had_swap_file=1
  if command -v swapon >/dev/null 2>&1 && \
     swapon --show=NAME --noheadings 2>/dev/null | grep -Fx /swapfile-remnanode >/dev/null; then
    was_swap_active=1
  fi

  while IFS= read -r unit; do
    if systemctl is-enabled --quiet "$unit" 2>/dev/null; then
      previous_legacy_enabled_units+=" $unit"
    fi
    if systemctl is-active --quiet "$unit" 2>/dev/null; then
      previous_legacy_active_units+=" $unit"
    fi
  done < <(legacy_units)
  previous_legacy_enabled_units="$(trim "$previous_legacy_enabled_units")"
  previous_legacy_active_units="$(trim "$previous_legacy_active_units")"
  while IFS= read -r unit; do
    if systemctl is-enabled --quiet "$unit" 2>/dev/null; then
      previous_managed_enabled_units+=" $unit"
    fi
    if systemctl is-active --quiet "$unit" 2>/dev/null; then
      previous_managed_active_units+=" $unit"
    fi
  done < <(managed_units)
  previous_managed_enabled_units="$(trim "$previous_managed_enabled_units")"
  previous_managed_active_units="$(trim "$previous_managed_active_units")"

  backup_system_paths
  backup_sysctl_runtime
  # An empty file is a valid snapshot of an empty reserved-ports setting.
  if [[ -r "$RESERVED_PORTS" ]]; then
    cat "$RESERVED_PORTS" >"$BACKUP_DIR/reserved-ports-before"
  else
    : >"$BACKUP_DIR/reserved-ports-before"
  fi

  {
    printf 'BACKUP_FORMAT=%q\n' "3"
    printf 'CREATED_AT=%q\n' "$timestamp"
    printf 'HAD_NODE_ROOT=%q\n' "$had_node_root"
    printf 'HAD_CONTAINER=%q\n' "$had_container"
    printf 'WAS_RUNNING=%q\n' "$was_running"
    printf 'HAD_SWAP_FILE=%q\n' "$had_swap_file"
    printf 'WAS_SWAP_ACTIVE=%q\n' "$was_swap_active"
    printf 'PREVIOUS_IMAGE=%q\n' "$previous_image"
    printf 'PREVIOUS_IMAGE_ID=%q\n' "$previous_image_id"
    printf 'HAD_IMAGE_ARCHIVE=%q\n' "$had_image_archive"
    printf 'HAD_SYSTEM_FILES=%q\n' "$BACKUP_HAS_SYSTEM_FILES"
    printf 'PREVIOUS_LEGACY_ENABLED_UNITS=%q\n' "$previous_legacy_enabled_units"
    printf 'PREVIOUS_LEGACY_ACTIVE_UNITS=%q\n' "$previous_legacy_active_units"
    printf 'PREVIOUS_MANAGED_ENABLED_UNITS=%q\n' "$previous_managed_enabled_units"
    printf 'PREVIOUS_MANAGED_ACTIVE_UNITS=%q\n' "$previous_managed_active_units"
  } >"$BACKUP_DIR/manifest.env"
  chmod 0600 "$BACKUP_DIR/manifest.env"

  # Do not publish an incomplete backup or touch the running installation
  # until every archive and its checksum are readable.
  [[ ! -f "$BACKUP_DIR/node-root.tgz" ]] || tar -tzf "$BACKUP_DIR/node-root.tgz" >/dev/null
  [[ ! -f "$BACKUP_DIR/system-files.tgz" ]] || tar -tzf "$BACKUP_DIR/system-files.tgz" >/dev/null
  (
    cd "$BACKUP_DIR"
    local -a files=(manifest.env sysctl-runtime.tsv reserved-ports-before)
    local file=""
    for file in node-root.tgz system-files.tgz previous-image.tar.gz; do
      [[ ! -f "$file" ]] || files+=("$file")
    done
    sha256sum "${files[@]}" >SHA256SUMS
    chmod 0600 SHA256SUMS
    sha256sum --check --strict SHA256SUMS >/dev/null
  )

  mv "$BACKUP_DIR" "$final_backup"
  BACKUP_STAGE_DIR=""
  BACKUP_DIR="$final_backup"

  MUTATION_STARTED=1
  log "Backup создан: $BACKUP_DIR"
}

remove_known_current_files_for_rollback() {
  local path=""
  rm -f -- "$SYSCTL_FILE" "$LOGROTATE_FILE" "$FIREWALL_SCRIPT" "$FIREWALL_SERVICE" \
    "$INSTALLER_CONFIG" "$STATE_FILE" "$NGINX_SITE_AVAILABLE" "$NGINX_SITES_ENABLED_SITE" \
    "$NGINX_CONF_D_SITE" "$NGINX_BOOTSTRAP_AVAILABLE" "$NGINX_SITES_ENABLED_BOOTSTRAP" \
    "$NGINX_CONF_D_BOOTSTRAP" \
    "$CERT_DEPLOY_HOOK" "$NGINX_CAPACITY_DROPIN" "$MAINTENANCE_SCRIPT" "$MAINTENANCE_SERVICE" \
    "$MAINTENANCE_TIMER" "$XHTTP_GUARD_SCRIPT" "$XHTTP_GUARD_SERVICE" "$XHTTP_GUARD_TIMER" \
    "$CASCADE_SCRIPT" "$CASCADE_SERVICE" "$CASCADE_TIMER" \
    "$QUIC_RUNTIME_SCRIPT" "$QUIC_RUNTIME_SERVICE" \
    "$SPAMHAUS_EGRESS_GUARD_SCRIPT" "$SPAMHAUS_EGRESS_GUARD_SERVICE" "$SPAMHAUS_EGRESS_GUARD_TIMER" \
    "$OUTBOUND_SSH_GUARD_SCRIPT" "$OUTBOUND_SSH_GUARD_SERVICE" \
    "$SSH_PEERS_SCRIPT" "$SSH_PEERS_FILE" "$SSH_PEERS_SERVICE" "$SSH_PEERS_NETWORKS_SCRIPT" \
    "$SSH_PEERS_OUTBOUND_DROPIN" "$SSH_PEERS_SPAMHAUS_DROPIN" \
    "$SSH_PEERS_PULL_SCRIPT" "$SSH_PEERS_PULL_SERVICE" "$SSH_PEERS_PULL_TIMER" \
    "$PROFILE_SCOPE_FILE" "$MONITOR_SITE" "$SSH_PEERS_PUBLIC_KEY" "$SSH_PEERS_TOKEN" "$SSH_PEERS_NODE_IP" \
    "$DNS_REFLECTION_GUARD_SCRIPT" "$DNS_REFLECTION_GUARD_SERVICE" \
    "$BITTORRENT_GUARD_SCRIPT" "$BITTORRENT_GUARD_SERVICE" \
    /usr/local/sbin/remnanode-bittorrent-guard.sh /etc/systemd/system/remnanode-bittorrent-guard.service \
    "$JOURNALD_DROPIN" "$LEGACY_REBOOT_MARKER" /etc/nginx/conf.d/00-remnanode-hash-tuning.conf \
    "$COVER_ROOT/index.html" "$COVER_ROOT/404.html" "$HYSTERIA_MASQUERADE_FILE" \
    "$MASKED_BBR_CONTRACT_FILE" "$MASKED_BBR_PASSWORD_FILE"
  while IFS= read -r path; do
    rm -f -- "$path"
  done < <(legacy_paths)
}

safe_positive_int() {
  local value="${1:-0}"
  [[ "$value" =~ ^[0-9]+$ ]] || value=0
  printf '%s' "$value"
}

primary_uplink_iface() {
  local iface=""
  iface="$(ip route show default 2>/dev/null | awk '/default/ && !found {print $5; found=1}')"
  if [[ -z "$iface" ]]; then
    iface="$(ip -o link show up 2>/dev/null | awk -F': ' '$2 != "lo" && !found {print $2; found=1}')"
  fi
  printf '%s' "$iface"
}

iface_driver() {
  local iface="$1"
  [[ -n "$iface" ]] || return 0
  ethtool -i "$iface" 2>/dev/null | awk -F': ' '/^driver:/ && !found {print $2; found=1}'
}

adaptive_udp_mem_triplet() {
  local mem_mb=0
  local hysteria_expected=0
  mem_mb="$(safe_positive_int "${1:-0}")"
  hysteria_expected="$(safe_positive_int "${2:-0}")"

  if (( mem_mb >= 6144 )); then
    printf '186252 248336 372504'
  elif (( mem_mb >= 3072 )); then
    if (( hysteria_expected == 1 )); then
      printf '186252 248336 372504'
    else
      printf '131072 174762 262144'
    fi
  elif (( mem_mb >= 1536 )); then
    printf '98304 131072 196608'
  else
    printf '65536 87380 131072'
  fi
}

adaptive_quic_runtime_profile() {
  local cpu_count=0
  local mem_mb=0
  local driver=""
  local virtual_driver=0
  cpu_count="$(safe_positive_int "${1:-0}")"
  mem_mb="$(safe_positive_int "${2:-0}")"
  driver="$(trim "${3:-}")"

  case "$driver" in
    virtio_net|vmxnet3|ena|gve)
      virtual_driver=1
      ;;
  esac

  if (( cpu_count <= 4 || mem_mb <= 6144 )); then
    printf 'safe'
    return 0
  fi
  if (( virtual_driver == 1 && cpu_count <= 8 && mem_mb <= 8192 )); then
    printf 'safe'
    return 0
  fi
  printf 'balanced'
}

remove_remnanode_container_gracefully() {
  command -v docker >/dev/null 2>&1 || return 0
  docker inspect remnanode >/dev/null 2>&1 || return 0
  docker stop --time 45 remnanode >/dev/null 2>&1 || true
  docker rm remnanode >/dev/null 2>&1 || docker rm -f remnanode >/dev/null 2>&1 || true
  ! docker inspect remnanode >/dev/null 2>&1
}

cleanup_native_plugin_tables_without_node() {
  if command -v docker >/dev/null 2>&1 && docker inspect remnanode >/dev/null 2>&1; then
    return 0
  fi
  command -v nft >/dev/null 2>&1 || return 0
  nft delete table ip remnanode >/dev/null 2>&1 || true
  nft delete table ip6 remnanode6 >/dev/null 2>&1 || true
}

rollback_from_backup() {
  local backup="$1"
  local had_node_root=0
  local failed_copy=""
  local failed_copy_archive=""
  local had_container=0
  local was_running=0
  local previous_image=""
  local previous_image_id=""
  local had_swap_file=0
  local was_swap_active=0
  local rollback_failed=0
  local actual_image_id=""
  local previous_legacy_enabled_units=""
  local previous_legacy_active_units=""
  local previous_managed_enabled_units=""
  local previous_managed_active_units=""
  local unit=""
  local backup_format=""
  local had_image_archive=0
  local had_system_files=0
  local image_ready=1
  local staged_node_root=""
  local -a rollback_compose_args=()
  local sysctl_key=""
  local sysctl_value=""
  local sysctl_extra=""

  [[ -r "$backup/manifest.env" ]] || die "Некорректный backup: $backup"
  require_trusted_root_file "$backup/manifest.env"
  if [[ -f "$backup/SHA256SUMS" ]]; then
    require_trusted_root_file "$backup/SHA256SUMS"
    (cd "$backup" && sha256sum --check --strict SHA256SUMS >/dev/null) || die "Backup checksum mismatch; откат не начат."
  elif grep -qx 'BACKUP_FORMAT=3' "$backup/manifest.env"; then
    die "Backup format 3 без SHA256SUMS неполный; откат не начат."
  else
    warn "Legacy backup format 2: контрольных сумм нет; проверю архивы перед откатом."
  fi
  ROLLBACK_RUNNING=1
  # shellcheck disable=SC1090,SC1091
  source "$backup/manifest.env"
  backup_format="${BACKUP_FORMAT:-}"
  [[ -f "$backup/reserved-ports-before" ]] || ROLLBACK_LEGACY_SECURITY=1
  had_node_root="${HAD_NODE_ROOT:-0}"
  had_container="${HAD_CONTAINER:-0}"
  was_running="${WAS_RUNNING:-0}"
  previous_image="${PREVIOUS_IMAGE:-}"
  previous_image_id="${PREVIOUS_IMAGE_ID:-}"
  had_swap_file="${HAD_SWAP_FILE:-0}"
  was_swap_active="${WAS_SWAP_ACTIVE:-0}"
  previous_legacy_enabled_units="${PREVIOUS_LEGACY_ENABLED_UNITS:-}"
  previous_legacy_active_units="${PREVIOUS_LEGACY_ACTIVE_UNITS:-}"
  previous_managed_enabled_units="${PREVIOUS_MANAGED_ENABLED_UNITS:-}"
  previous_managed_active_units="${PREVIOUS_MANAGED_ACTIVE_UNITS:-}"
  had_image_archive="${HAD_IMAGE_ARCHIVE:-0}"
  had_system_files="${HAD_SYSTEM_FILES:-0}"

  [[ "$backup_format" == "2" || "$backup_format" == "3" ]] || \
    die "Backup schema $backup_format не поддерживается; нужен format 2/3."
  for unit in "$had_node_root" "$had_container" "$was_running" "$had_swap_file" \
    "$was_swap_active" "$had_image_archive" "$had_system_files"; do
    [[ "$unit" == "0" || "$unit" == "1" ]] || die "Manifest backup содержит некорректный boolean."
  done
  [[ "$had_container" == "0" || "$had_node_root" == "1" ]] || \
    die "Manifest inconsistent: container был без node root."
  [[ "$was_running" == "0" || "$had_container" == "1" ]] || \
    die "Manifest inconsistent: running state без container."
  [[ "$was_swap_active" == "0" || "$had_swap_file" == "1" ]] || \
    die "Manifest inconsistent: active swap без swap file."
  [[ "$had_image_archive" == "$had_container" ]] || \
    die "Manifest inconsistent: image archive не совпадает с container state."
  if [[ "$had_node_root" == "1" ]]; then
    [[ -r "$backup/node-root.tgz" ]] || die "Backup неполный: отсутствует node-root.tgz."
    tar -tzf "$backup/node-root.tgz" >/dev/null || die "Backup повреждён: node-root.tgz не читается."
  fi
  if [[ "$had_system_files" == "1" ]]; then
    [[ -r "$backup/system-files.tgz" ]] || die "Backup неполный: отсутствует system-files.tgz."
    tar -tzf "$backup/system-files.tgz" >/dev/null || die "Backup повреждён: system-files.tgz не читается."
  fi
  if [[ "$had_container" == "1" ]]; then
    [[ -n "$previous_image" && -n "$previous_image_id" && "$had_image_archive" == "1" ]] || \
      die "Backup контейнера не содержит точный image/digest archive."
    [[ -r "$backup/previous-image.tar.gz" ]] || die "Backup неполный: отсутствует previous-image.tar.gz."
    gzip -t "$backup/previous-image.tar.gz" || die "Backup повреждён: previous-image.tar.gz не читается."
    command -v docker >/dev/null 2>&1 || die "Для восстановления контейнера нужен уже установленный Docker."
    docker compose version >/dev/null 2>&1 || die "Для восстановления контейнера нужен Docker Compose v2."
  fi
  if [[ -r "$backup/sysctl-runtime.tsv" ]]; then
    while IFS=$'\t' read -r sysctl_key sysctl_value sysctl_extra; do
      [[ -n "$sysctl_key" && -n "$sysctl_value" && -z "$sysctl_extra" ]] || \
        die "Backup содержит повреждённый sysctl-runtime.tsv."
      managed_sysctl_key_allowed "$sysctl_key" || \
        die "Backup содержит неожиданный sysctl key: $sysctl_key"
    done <"$backup/sysctl-runtime.tsv"
  fi

  if bool_true "$DRY_RUN"; then
    log "Dry-run rollback: архивы проверены; были бы восстановлены конфигурация, image и состояния служб из $backup. Изменений нет."
    ROLLBACK_RUNNING=0
    return 0
  fi

  log "Выполняю rollback из $backup"
  if [[ "$had_node_root" == "1" ]]; then
    ROLLBACK_STAGE_DIR="$(mktemp -d /opt/.remnanode-rollback.XXXXXX)"
    chmod 0700 "$ROLLBACK_STAGE_DIR"
    tar -C "$ROLLBACK_STAGE_DIR" -xzf "$backup/node-root.tgz"
    staged_node_root="$ROLLBACK_STAGE_DIR/opt/remnanode"
    [[ -d "$staged_node_root" ]] || die "Backup node-root.tgz не содержит opt/remnanode."
    if [[ "$had_container" == "1" ]]; then
      [[ -r "$staged_node_root/docker-compose.yml" ]] || \
        die "Backup контейнера не содержит docker-compose.yml; переключение файлов отменено."
    fi
    if [[ -r "$staged_node_root/docker-compose.override.yml" && \
          -r "$staged_node_root/docker-compose.override.yaml" ]]; then
      die "Backup содержит два неоднозначных Compose override; автоматический rollback остановлен до переключения файлов."
    fi
  fi
  if [[ -d "$NODE_ROOT" ]]; then
    failed_copy="$(dirname "$NODE_ROOT")/remnanode.failed-$(date -u +%Y%m%dT%H%M%SZ)-$$"
    mv "$NODE_ROOT" "$failed_copy"
  fi

  if [[ "$had_node_root" == "1" ]]; then
    mv "$staged_node_root" "$NODE_ROOT"
    rm -rf -- "$ROLLBACK_STAGE_DIR"
    ROLLBACK_STAGE_DIR=""
  else
    install -d -m 0750 "$NODE_ROOT"
  fi

  systemctl disable --now remnanode-maintenance.timer >/dev/null 2>&1 || true
  systemctl disable --now remnanode-xhttp-socket-guard.timer >/dev/null 2>&1 || true
  systemctl stop remnanode-xhttp-socket-guard.service >/dev/null 2>&1 || true
  if [[ -f "$backup/profile-health-backup" ]]; then
    systemctl disable --now remnanode-profile-health.timer >/dev/null 2>&1 || true
    systemctl stop remnanode-profile-health.service >/dev/null 2>&1 || true
  fi
  if [[ -f "$backup/transport-backup" ]]; then systemctl disable --now toker-sweden-check.timer >/dev/null 2>&1 || true; fi
  systemctl disable --now remnanode-cascade-reconcile.timer >/dev/null 2>&1 || true
  systemctl stop remnanode-cascade-reconcile.service >/dev/null 2>&1 || true
  systemctl disable --now remnanode-quic-runtime.service >/dev/null 2>&1 || true
  systemctl disable --now remnanode-ssh-peers-pull.timer >/dev/null 2>&1 || true
  if (( ROLLBACK_LEGACY_SECURITY == 0 )); then
    systemctl disable --now tokervpn-port-47800-guard.timer tokervpn-port-47800-guard.service fail2ban.service >/dev/null 2>&1 || true
    if command -v nft >/dev/null 2>&1 && nft list table inet tokervpn_port_47800 >/dev/null 2>&1; then
      nft delete table inet tokervpn_port_47800 || rollback_failed=1
    fi
    rm -f -- "$SCTP_CONF" "$SSH_JAIL" "$PORT_GUARD" "$PORT_GUARD_SERVICE" "$PORT_GUARD_TIMER" "$PORT_GUARD_STATE" "$NGINX_DEFAULT_SITE"
    if [[ -w "$RESERVED_PORTS" ]]; then
      printf '%s\n' "$(<"$backup/reserved-ports-before")" >"$RESERVED_PORTS" || rollback_failed=1
    fi
  fi
  for unit in remnanode-spamhaus-egress-guard.timer remnanode-spamhaus-egress-guard.service \
    remnanode-outbound-ssh-guard.service remnanode-ssh-peers.service \
    remnanode-dns-reflection-guard.service vpn-torrent-guard.service; do
    systemctl disable --now "$unit" >/dev/null 2>&1 || true
  done
  for unit in remnanode_spamhaus_egress_guard remnanode_outbound_ssh_guard \
    remnanode_ssh_peers remnanode_dns_reflection_guard vpn_torrent_guard; do
    nft delete table inet "$unit" >/dev/null 2>&1 || true
  done
  remove_bittorrent_string_runtime
  rm -f -- "$XHTTP_GUARD_MARKER"
  systemctl disable remnanode-firewall.service >/dev/null 2>&1 || true
  systemctl daemon-reload >/dev/null 2>&1 || true
  systemctl stop remnanode-firewall.service >/dev/null 2>&1 || true
  cleanup_installer_ufw_rules || true
  cleanup_installer_iptables_runtime || true
  if [[ -f "$backup/profile-health-backup" ]]; then
    rm -f -- "$PROFILE_HEALTH_SCRIPT" "$PROFILE_HEALTH_TIMER" "$PROFILE_HEALTH_SERVICE"
  fi
  if [[ -f "$backup/transport-backup" ]]; then
    rm -f -- "$TRANSPORT_SCRIPT" "$TRANSPORT_TIMER" "$TRANSPORT_SERVICE" "$TRANSPORT_LIMIT"
  fi
  remove_known_current_files_for_rollback
  rm -rf -- "$TLS_DIR"
  rm -f -- "$PANEL_IPS_FILE"
  if [[ "$had_system_files" == "1" ]]; then
    tar -C / -xzf "$backup/system-files.tgz"
  fi
  if [[ -f "$backup/web-permissions.acl" ]]; then
    require_trusted_root_file "$backup/web-permissions.acl"
    restore_web_permissions "$backup/web-permissions.acl" || rollback_failed=1
  fi

  if command -v docker >/dev/null 2>&1 && ! docker info >/dev/null 2>&1; then
    systemctl start docker.service >/dev/null 2>&1 || rollback_failed=1
  fi

  if [[ -f "$backup/reserve.json" ]]; then
    node_reserve undo "$backup" || warn "Нельзя безопасно отключить резервную подкачку, проверьте свободную память."
  fi
  if [[ "$had_swap_file" == "0" ]]; then
    if swapon --show=NAME --noheadings 2>/dev/null | grep -Fx /swapfile-remnanode >/dev/null; then
      if swapoff /swapfile-remnanode >/dev/null 2>&1; then
        rm -f /swapfile-remnanode
      else
        warn "Rollback: не удалось отключить созданный swap."
        rollback_failed=1
      fi
    else
      rm -f /swapfile-remnanode
    fi
  elif [[ "$was_swap_active" == "1" ]]; then
    swapon --show=NAME --noheadings 2>/dev/null | grep -Fx /swapfile-remnanode >/dev/null || \
      swapon /swapfile-remnanode >/dev/null 2>&1 || rollback_failed=1
  fi

  systemctl daemon-reload || rollback_failed=1
  if [[ "$had_container" == "1" && "$had_node_root" == "1" && -r "$COMPOSE_FILE" ]]; then
    rollback_compose_args=(-f "$COMPOSE_FILE")
    if [[ -r "$NODE_ROOT/docker-compose.override.yml" ]]; then
      rollback_compose_args+=(-f "$NODE_ROOT/docker-compose.override.yml")
    elif [[ -r "$NODE_ROOT/docker-compose.override.yaml" ]]; then
      rollback_compose_args+=(-f "$NODE_ROOT/docker-compose.override.yaml")
    fi
    if ! docker image inspect "$previous_image_id" >/dev/null 2>&1; then
      docker load -i "$backup/previous-image.tar.gz" >/dev/null 2>&1 || image_ready=0
    fi
    if ! docker image inspect "$previous_image_id" >/dev/null 2>&1; then
      image_ready=0
      rollback_failed=1
    fi
    if (( image_ready == 1 )); then
      # Digest-only images cannot be passed to `docker tag`. An explicit
      # override also prevents a moved registry tag from changing rollback.
      if [[ "$previous_image" != *@* && "$previous_image" != sha256:* ]]; then
        docker tag "$previous_image_id" "$previous_image" >/dev/null 2>&1 || rollback_failed=1
      fi
      printf 'services:\n  remnanode:\n    image: "%s"\n' "$previous_image_id" >"$NODE_ROOT/.rollback-image.yml"
      chmod 0600 "$NODE_ROOT/.rollback-image.yml"
      rollback_compose_args+=(-f "$NODE_ROOT/.rollback-image.yml")
      if ! docker compose --project-directory "$NODE_ROOT" "${rollback_compose_args[@]}" \
        up -d --force-recreate --no-deps --no-build --pull never remnanode; then
        rollback_failed=1
      fi
      if [[ "$was_running" == "0" ]]; then
        docker stop remnanode >/dev/null 2>&1 || rollback_failed=1
      fi
      if ! docker inspect remnanode >/dev/null 2>&1; then
        rollback_failed=1
      else
        actual_image_id="$(docker inspect --format '{{.Image}}' remnanode 2>/dev/null || true)"
        [[ "$actual_image_id" == "$previous_image_id" ]] || rollback_failed=1
        if [[ "$was_running" == "1" && "$(docker inspect --format '{{.State.Running}}' remnanode 2>/dev/null || true)" != "true" ]]; then
          rollback_failed=1
        fi
      fi
    else
      remove_remnanode_container_gracefully || rollback_failed=1
      cleanup_native_plugin_tables_without_node
    fi
  else
    remove_remnanode_container_gracefully || rollback_failed=1
    cleanup_native_plugin_tables_without_node
    [[ "$had_container" == "0" ]] || rollback_failed=1
  fi
  if command -v nginx >/dev/null 2>&1 && ! nginx -t >/dev/null 2>&1; then
    rollback_failed=1
  fi
  if command -v ufw >/dev/null 2>&1 && LC_ALL=C ufw status 2>/dev/null | grep '^Status: active' >/dev/null; then
    ufw reload >/dev/null 2>&1 || rollback_failed=1
  fi
  if systemctl is-active --quiet systemd-resolved.service 2>/dev/null; then
    systemctl restart systemd-resolved.service >/dev/null 2>&1 || rollback_failed=1
  fi
  for unit in $previous_legacy_enabled_units; do
    if unit_known_to_systemd "$unit"; then
      systemctl enable "$unit" >/dev/null 2>&1 || rollback_failed=1
    else
      rollback_failed=1
    fi
  done
  for unit in $previous_legacy_active_units; do
    if unit_known_to_systemd "$unit"; then
      systemctl start "$unit" >/dev/null 2>&1 || rollback_failed=1
    else
      rollback_failed=1
    fi
  done
  while IFS= read -r unit; do
    if [[ "$unit" == remnanode-profile-health.timer && ! -f "$backup/profile-health-backup" ]]; then continue; fi
    if ! unit_known_to_systemd "$unit"; then
      if [[ " $previous_managed_enabled_units " == *" $unit "* || \
            " $previous_managed_active_units " == *" $unit "* ]]; then
        rollback_failed=1
      fi
      continue
    fi
    if [[ " $previous_managed_enabled_units " == *" $unit "* ]]; then
      systemctl enable "$unit" >/dev/null 2>&1 || rollback_failed=1
    else
      systemctl disable "$unit" >/dev/null 2>&1 || true
    fi
    if [[ " $previous_managed_active_units " == *" $unit "* ]]; then
      case "$unit" in
        remnanode-firewall.service|docker.service|docker.socket|containerd.service)
          # Docker infrastructure may already be serving the restored node;
          # start is idempotent, while restart would interrupt it.
          systemctl start "$unit" >/dev/null 2>&1 || rollback_failed=1
          ;;
        *)
          systemctl restart "$unit" >/dev/null 2>&1 || rollback_failed=1
          ;;
      esac
    else
      systemctl stop "$unit" >/dev/null 2>&1 || true
    fi
  done < <(managed_units)
  while IFS= read -r unit; do
    if [[ "$unit" == remnanode-profile-health.timer && ! -f "$backup/profile-health-backup" ]]; then continue; fi
    if ! unit_known_to_systemd "$unit"; then
      if [[ " $previous_managed_enabled_units " == *" $unit "* || \
            " $previous_managed_active_units " == *" $unit "* ]]; then
        rollback_failed=1
      fi
      continue
    fi
    if [[ " $previous_managed_active_units " == *" $unit "* ]]; then
      systemctl is-active --quiet "$unit" >/dev/null 2>&1 || rollback_failed=1
    elif systemctl is-active --quiet "$unit" >/dev/null 2>&1; then
      rollback_failed=1
    fi
    if [[ " $previous_managed_enabled_units " == *" $unit "* ]]; then
      systemctl is-enabled --quiet "$unit" >/dev/null 2>&1 || rollback_failed=1
    elif systemctl is-enabled --quiet "$unit" >/dev/null 2>&1; then
      rollback_failed=1
    fi
  done < <(managed_units)
  # Keep the temporary control-port boundary until the previous firewall is
  # confirmed. A restored remnanode firewall may atomically replace the same
  # nft table; another active firewall gets priority before we remove ours.
  if [[ " $previous_managed_active_units " == *" remnanode-firewall.service "* ]]; then
    if ! systemctl is-active --quiet remnanode-firewall.service; then
      rollback_failed=1
      warn "Rollback: предыдущий firewall не активен; временная control-port защита сохранена."
    elif grep -Fq 'table inet remnanode_installer' "$FIREWALL_SCRIPT" 2>/dev/null; then
      if ! nft list table inet remnanode_installer >/dev/null 2>&1; then
        rollback_failed=1
        warn "Rollback: предыдущий firewall не создал ожидаемую nft table."
      fi
    else
      command -v nft >/dev/null 2>&1 && \
        nft delete table inet remnanode_installer >/dev/null 2>&1 || true
    fi
  else
    command -v nft >/dev/null 2>&1 && \
      nft delete table inet remnanode_installer >/dev/null 2>&1 || true
  fi
  systemctl restart systemd-journald.service >/dev/null 2>&1 || true
  # Restore only the keys recorded by this installer, never reapply every
  # unrelated sysctl configuration on the host.
  if [[ -r "$backup/sysctl-runtime.tsv" ]]; then
    while IFS=$'\t' read -r sysctl_key sysctl_value sysctl_extra; do
      sysctl -w "$sysctl_key=$sysctl_value" >/dev/null 2>&1 || rollback_failed=1
    done <"$backup/sysctl-runtime.tsv"
  fi
  if [[ -n "$failed_copy" && -d "$failed_copy" ]]; then
    failed_copy_archive="$backup/failed-node-root.tgz"
    tar -C "$(dirname "$failed_copy")" -czf "$failed_copy_archive" "$(basename "$failed_copy")"
    chmod 0600 "$failed_copy_archive"
    rm -rf -- "$failed_copy"
    failed_copy=""
  fi
  ROLLBACK_RUNNING=0
  warn "Откат не отменяет установку пакетов ОС, выпущенные ACME-сертификаты и runtime offload/qdisc. При включённом tuning может понадобиться плановая перезагрузка."
  if (( rollback_failed != 0 )); then
    warn "Rollback восстановил файлы, но одна или несколько служб не вернулись в ожидаемое состояние."
    return 1
  fi
  if [[ -n "$failed_copy_archive" ]]; then
    log "Rollback завершён. Неудачная конфигурация сохранена в $failed_copy_archive."
  else
    log "Rollback завершён. Новая конфигурация ноды ещё не была создана."
  fi
}

on_error() {
  local rc="$1"
  local line="$2"
  trap - ERR INT TERM
  # ERR is inherited by command substitutions/pipelines. Recovery must run
  # once in the owning shell, not twice concurrently from a child and parent.
  if [[ "$BASHPID" != "$INSTALLER_MAIN_BASHPID" ]]; then
    exit "$rc"
  fi
  printf '\n[ERROR] Installer остановлен на строке %s (код %s).\n' "$line" "$rc" >&2
  if [[ -n "$APT_LAST_LOG" && -r "$APT_LAST_LOG" ]]; then
    printf '[ERROR] Последний apt log: %s\n' "$APT_LAST_LOG" >&2
  fi
  if [[ "$MUTATION_STARTED" == "1" && "$ROLLBACK_RUNNING" == "0" && -n "$BACKUP_DIR" ]]; then
    rollback_from_backup "$BACKUP_DIR"
  fi
  exit "$rc"
}

cleanup_stage() {
  [[ "$BASHPID" == "$INSTALLER_MAIN_BASHPID" ]] || return 0
  cleanup_core_fix_build
  release_installer_lock
  [[ -z "$BOOTSTRAP_TMP_FILE" ]] || rm -f -- "$BOOTSTRAP_TMP_FILE"
  [[ -z "$STAGE_DIR" || ! -d "$STAGE_DIR" ]] || rm -rf "$STAGE_DIR"
  [[ -z "$SECRET_CHECK_DIR" || ! -d "$SECRET_CHECK_DIR" ]] || rm -rf "$SECRET_CHECK_DIR"
  [[ -z "$ROLLBACK_STAGE_DIR" || ! -d "$ROLLBACK_STAGE_DIR" ]] || rm -rf "$ROLLBACK_STAGE_DIR"
  [[ -z "$BACKUP_STAGE_DIR" || ! -d "$BACKUP_STAGE_DIR" ]] || rm -rf "$BACKUP_STAGE_DIR"
}

trap 'on_error $? $LINENO' ERR
trap 'on_error 130 $LINENO' INT TERM
trap cleanup_stage EXIT

stop_legacy_units() {
  local path=""
  local unit=""
  local -a units=()
  mapfile -t units < <(legacy_units)

  if [[ -r "$SYSCTL_FILE" ]] && \
     grep -Eq 'net\.core\.(dev_weight|netdev_budget|rps_sock_flow_entries)|tcp_(base_mss|min_snd_mss|max_tw_buckets)|vm\.(page-cluster|vfs_cache_pressure)' "$SYSCTL_FILE"; then
    LEGACY_DETECTED=1
    LEGACY_RUNTIME_TUNING_DETECTED=1
  fi

  # A disabled legacy unit may no longer be visible as active, while its
  # global OS changes still remain. Detect known files as well, so migration
  # restores distro security timers and reports the one-time reboot need.
  while IFS= read -r path; do
    [[ -e "$path" || -L "$path" ]] || continue
    LEGACY_DETECTED=1
    case "$path" in
      /usr/local/sbin/remnanode-rps.sh|/etc/systemd/system/remnanode-rps.service|\
      /etc/systemd/system/remnanode-qdisc.service|/usr/local/sbin/remnanode-offload-tune.sh|\
      /etc/systemd/system/remnanode-offload-tune.service|/usr/local/sbin/remnanode-mss-clamp.sh|\
      /etc/systemd/system/remnanode-mss-clamp.service|/etc/systemd/system/node-mtu.service|\
      /etc/ssh/sshd_config.d/99-remnanode-stability.conf|/etc/systemd/resolved.conf.d/99-remnanode.conf)
        LEGACY_RUNTIME_TUNING_DETECTED=1
        ;;
    esac
  done < <(legacy_paths)

  for unit in "${units[@]}"; do
    if systemctl list-unit-files "$unit" --no-legend 2>/dev/null | grep . >/dev/null; then
      LEGACY_DETECTED=1
      systemctl disable --now "$unit" >/dev/null 2>&1 || true
    fi
  done

  # Old releases forced public resolvers globally. Remove only that known
  # drop-in before apt/Docker downloads; the backup can restore it on rollback.
  if [[ -e /etc/systemd/resolved.conf.d/99-remnanode.conf ]]; then
    rm -f /etc/systemd/resolved.conf.d/99-remnanode.conf
    if systemctl is-active --quiet systemd-resolved.service 2>/dev/null; then
      systemctl restart systemd-resolved.service || \
        warn "Legacy DNS drop-in удалён, но systemd-resolved не перезапустился."
    fi
  fi
}

cleanup_legacy_firewall_runtime() {
  nft delete table inet remnanode_guard >/dev/null 2>&1 || true
  # Keep the legacy BitTorrent policy until replacement is verified.
}

cleanup_legacy_bittorrent_runtime() {
  local bin="" hook="" chain=""
  # The replacement has already passed verification (or was explicitly disabled).
  systemctl disable --now remnanode-bittorrent-guard.service >/dev/null 2>&1 || true
  nft delete table inet remnanode_bittorrent_guard >/dev/null 2>&1 || true
  for bin in iptables ip6tables; do
    command -v "$bin" >/dev/null 2>&1 || continue
    for hook in OUTPUT FORWARD; do
      for chain in REMNANODE_TORRENT_GUARD REMNANODE_BT_OUT REMNANODE_BT_FWD REMNANODE_BT6_OUT REMNANODE_BT6_FWD; do
        while "$bin" -w 3 -C "$hook" -j "$chain" >/dev/null 2>&1; do
          "$bin" -w 3 -D "$hook" -j "$chain" || break
        done
      done
    done
    for chain in REMNANODE_TORRENT_GUARD REMNANODE_BT_OUT REMNANODE_BT_FWD REMNANODE_BT6_OUT REMNANODE_BT6_FWD; do
      "$bin" -w 3 -F "$chain" >/dev/null 2>&1 || true
      "$bin" -w 3 -X "$chain" >/dev/null 2>&1 || true
    done
  done
  rm -f /usr/local/sbin/remnanode-bittorrent-guard.sh /etc/systemd/system/remnanode-bittorrent-guard.service
  systemctl daemon-reload
}

cleanup_legacy_files() {
  local path=""
  local override_file=""
  local legacy_runtime_file=""
  local -a override_files=(
    "$NODE_ROOT/docker-compose.override.yml"
    "$NODE_ROOT/docker-compose.override.yaml"
  )
  local -a legacy_runtime_files=(
    "$NODE_ROOT/overrides/generate-api-config.js"
    "$NODE_ROOT/overrides/stats.service.js"
    "$NODE_ROOT/overrides/xray.service.js"
  )
  log "Удаляю только известные legacy-подмены и restart-таймеры старого installer"
  stop_legacy_units
  cleanup_legacy_firewall_runtime
  while IFS= read -r path; do
    [[ "$path" == "$NGINX_SITE_AVAILABLE" || "$path" == "$NGINX_SITE_ENABLED" ]] && continue
    rm -f -- "$path"
  done < <(legacy_paths)

  for override_file in "${override_files[@]}"; do
    [[ -e "$override_file" || -L "$override_file" ]] || continue
    is_known_legacy_compose_override "$override_file" || \
      die "Отказ удалять неизвестный Compose override: $override_file"
    rm -f -- "$override_file"
    INSTALL_CHANGED=1
    LEGACY_DETECTED=1
  done

  for legacy_runtime_file in "${legacy_runtime_files[@]}"; do
    [[ -e "$legacy_runtime_file" || -L "$legacy_runtime_file" ]] || continue
    rm -f -- "$legacy_runtime_file"
    INSTALL_CHANGED=1
    LEGACY_DETECTED=1
  done
  rmdir "$NODE_ROOT/overrides" >/dev/null 2>&1 || true
  systemctl daemon-reload
}

prepare_directories() {
  install -d -m 0750 "$NODE_ROOT" "$TLS_DIR" "$LOG_DIR" "$STATE_DIR"
  install -d -m 0700 "$BACKUP_ROOT"
}

# The same reserve code is used for one-at-a-time maintenance and cold setup.
node_reserve() {
  python3 - "$1" "$2" <<'RESERVEPY'
"""Small supplemental reserve. Roll back only entries owned by this transaction."""
import os, shutil, subprocess, sys, json, stat, tempfile
from pathlib import Path
swap=Path('/swapfile-tokervpn-reserve')
tab=Path('/etc/fstab')
cfg=Path('/etc/sysctl.d/96-remnanode-reserve.conf')
line=b'/swapfile-tokervpn-reserve none swap sw,nofail 0 0\n'
setting=b'vm.swappiness = 15\n'
def run(*a):
    return subprocess.check_output(a,stderr=subprocess.PIPE,timeout=45).decode().strip()
def info():
    return {s.split(':')[0]:int(s.split()[1])//1024 for s in Path('/proc/meminfo').read_text().splitlines() if s.startswith(('MemAvailable:', 'SwapTotal:','MemTotal:'))}
def size(memory, current, free, fs):
    if fs!='ext4' or free<12288 or current>=1536 or memory<768:return 0
    return 2048 if not current else 1536 if current<768 else 1024
def atomic(p,data):
    with tempfile.NamedTemporaryFile(dir=p.parent,delete=False) as t:
        t.write(data)
        t.flush()
        os.fsync(t.fileno())
        if p.exists():
            st=p.stat()
            os.fchown(t.fileno(),st.st_uid,st.st_gid)
            os.fchmod(t.fileno(),stat.S_IMODE(st.st_mode))
    os.replace(t.name,p)
def active():
    return str(swap) in run('swapon','--noheadings','--show=NAME').split()
def undo(state):
    if not state.exists():return
    q=json.loads(state.read_bytes())
    if not swap.exists() or swap.is_symlink() or swap.stat().st_ino!=q['inode']:return
    if active():
        used=int(next(l.split()[1] for l in run('swapon','--bytes','--noheadings','--show=NAME,USED').splitlines() if l.split()[0]==str(swap)))
        if info()['MemAvailable']<used//1048576+256 and used:
            raise RuntimeError('reserve in use, unsafe to detach')
        run('swapoff',str(swap))
    if not tab.is_symlink() and line in tab.read_bytes().splitlines(keepends=True):
        atomic(tab,b''.join(l for l in tab.read_bytes().splitlines(keepends=True) if l!=line))
    if q['tune'] and not cfg.is_symlink() and cfg.exists() and cfg.read_bytes()==setting:
        if run('sysctl','-n','vm.swappiness')=='15':
            run('sysctl','-q','-w','vm.swappiness='+str(int(q['prev'])))
        cfg.unlink()
    swap.unlink()
    run('systemctl','daemon-reload')
def install(state):
    if any(os.path.lexists(p) for p in (state,swap)) or tab.is_symlink() or not tab.is_file():return
    old=tab.read_bytes()
    if str(swap).encode() in old:return
    m=info()
    amount=size(m['MemTotal'],m['SwapTotal'],shutil.disk_usage('/').free//1048576,run('findmnt','-n','-o','FSTYPE','/'))
    if not amount:return
    prev=int(run('sysctl','-n','vm.swappiness'))
    tune=not os.path.lexists(cfg) and prev==60
    with swap.open('xb') as f:
        os.fchmod(f.fileno(),0o600)
        atomic(state,json.dumps(dict(tune=tune,prev=prev,inode=os.fstat(f.fileno()).st_ino)).encode())
    try:
        run('fallocate','-l',str(amount)+'M',str(swap))
        run('mkswap',str(swap))
        run('swapon',str(swap))
        if not active() or tab.read_bytes()!=old:raise RuntimeError('swap or fstab changed')
        atomic(tab,old+(b'' if old.endswith(b'\n') else b'\n')+line)
        if tune:
            with cfg.open('xb') as f:f.write(setting)
            run('sysctl','-q','-p',str(cfg))
            if run('sysctl','-n','vm.swappiness')!='15':raise RuntimeError('swappiness')
        run('systemctl','daemon-reload')
        if str(swap) not in run('findmnt','--fstab','--types','swap','--noheadings','--output','SOURCE').split():raise RuntimeError('fstab')
    except BaseException:
        undo(state)
        raise
if __name__=='__main__':
    os.umask(0o077)
    {'install':install,'undo':undo}[sys.argv[1]](Path(sys.argv[2])/'reserve.json')
RESERVEPY
}

# A soft Go GC target leaves headroom for the OS, Node.js, buffers and Docker.
node_go_limit() {
  local mb="$1"
  [[ "$mb" =~ ^[0-9]+$ ]] && (( mb >= 768 )) || return 0
  printf '%sMiB' "$((mb * 60 / 100 / 64 * 64))"
}

# Reserve headroom inside the smallest known RAM boundary. Never count swap as RAM.
effective_memory_mib() {
  local mb="$1" cap="" limit=0
  [[ "$mb" =~ ^[0-9]+$ ]] || return 1
  shift
  for cap in "$@"; do
    [[ "$cap" =~ ^[1-9][0-9]{0,17}$ ]] || continue
    limit=$((cap / 1048576))
    if (( limit < mb )); then mb="$limit"; fi
  done
  printf '%s' "$mb"
}

node_memory_target() {
  local cap="" mem="" current="" file=""
  current="$(sed -n 's/^GOMEMLIMIT=//p' "$ENV_FILE" 2>/dev/null | tail -n1 || true)"
  if [[ -n "$current" && "$current" != "${SAVED_AUTO_GO_LIMIT:-}" ]]; then
    [[ "$current" =~ ^(off|[0-9]+(B|KiB|MiB|GiB|TiB)?)$ ]] || die "Проверьте значение GOMEMLIMIT в .env."
    printf 'manual=%s' "$current"
    return 0
  fi
  [[ -r /proc/meminfo ]] || return 0
  mem="$(awk '/MemTotal/ {print int($2/1024)}' /proc/meminfo)"
  cap="$(docker inspect --format '{{.HostConfig.Memory}}' remnanode 2>/dev/null || true)"
  mem="$(effective_memory_mib "$mem" "$cap")"
  for file in /sys/fs/cgroup/memory.max /sys/fs/cgroup/memory/memory.limit_in_bytes; do
    if [[ -r "$file" ]]; then mem="$(effective_memory_mib "$mem" "$(<"$file")")"; fi
  done
  node_go_limit "$mem"
}

configure_small_swap() {
  local mem_mb=""
  local swap_mb=""
  local target_mb=0
  local swap_file="/swapfile-remnanode"

  bool_true "$AUTO_SWAP" || return 0
  mem_mb="$(awk '/MemTotal/ {print int($2/1024)}' /proc/meminfo)"
  swap_mb="$(awk '/SwapTotal/ {print int($2/1024)}' /proc/meminfo)"

  if (( mem_mb < 1536 && swap_mb < 512 )); then
    target_mb=1024
  elif (( mem_mb < 2048 && swap_mb == 0 )); then
    target_mb=512
  else
    return 0
  fi

  if swapon --show=NAME --noheadings 2>/dev/null | grep -Fx "$swap_file" >/dev/null; then
    log "Swap $swap_file уже активен; не изменяю его на работающей системе."
    return 0
  fi
  if [[ -e "$swap_file" ]]; then
    warn "$swap_file уже существует, но не активен; не перезаписываю чужой файл."
    return 0
  fi

  log "Low-RAM VPS: пробую создать безопасный swap ${target_mb}MiB"
  if [[ "$(stat -f -c %T / 2>/dev/null || true)" == "btrfs" ]]; then
    touch "$swap_file"
    chattr +C "$swap_file" >/dev/null 2>&1 || true
  fi
  if ! fallocate -l "${target_mb}M" "$swap_file" 2>/dev/null; then
    dd if=/dev/zero of="$swap_file" bs=1M count="$target_mb" status=none
  fi
  chmod 0600 "$swap_file"
  mkswap "$swap_file" >/dev/null
  if swapon "$swap_file"; then
    grep -Fq "$swap_file none swap sw 0 0" /etc/fstab || \
      printf '%s\n' "$swap_file none swap sw 0 0" >>/etc/fstab
  else
    warn "Provider запрещает swapon; продолжаю без swap."
    rm -f "$swap_file"
  fi
}

sysctl_floor() {
  local key="$1" floor="$2" current=""
  current="$(sysctl -n "$key" 2>/dev/null || true)"
  [[ "$current" =~ ^[0-9]+$ ]] || current=0
  (( current > floor )) && floor="$current"
  printf '%s' "$floor"
}

configure_minimal_sysctl() {
  local bbr_available=0
  local tmp=""
  local mem_mb=""
  local cpu_count=1
  local hysteria_expected=0
  local socket_receive_default=1048576
  local socket_send_default=1048576
  local receive_max=0 send_max=0
  local socket_max=8388608
  local netdev_backlog=4096
  local syn_backlog=4096
  local conntrack_target=131072
  local conntrack_current=0
  local udp_mem_triplet=""

  cpu_count="$(safe_positive_int "$(nproc --all 2>/dev/null || getconf _NPROCESSORS_ONLN 2>/dev/null || printf '1')")"
  mem_mb="$(awk '/MemTotal/ {print int($2/1024)}' /proc/meminfo)"
  bool_true "$EXPECT_HYSTERIA" && hysteria_expected=1
  if (( mem_mb >= 6144 )); then
    socket_max=67108864
    netdev_backlog=32768
    syn_backlog=16384
    conntrack_target=524288
  elif (( mem_mb >= 3072 )); then
    socket_max=33554432
    (( hysteria_expected == 1 )) && socket_max=67108864
    netdev_backlog=16384
    syn_backlog=8192
    conntrack_target=262144
  elif (( mem_mb >= 1536 )); then
    socket_max=16777216
    (( hysteria_expected == 1 )) && socket_max=33554432
    netdev_backlog=16384
    syn_backlog=8192
    conntrack_target=262144
  fi
  if (( cpu_count >= 8 && mem_mb >= 3072 )); then
    (( netdev_backlog < 32768 )) && netdev_backlog=32768
    (( syn_backlog < 16384 )) && syn_backlog=16384
  fi
  if (( mem_mb >= 1536 )); then
    socket_send_default=2097152
    socket_receive_default=2097152
    if (( hysteria_expected == 1 && mem_mb >= 3072 )); then
      socket_receive_default=8388608
    fi
  fi
  socket_receive_default="$(sysctl_floor net.core.rmem_default "$socket_receive_default")"
  socket_send_default="$(sysctl_floor net.core.wmem_default "$socket_send_default")"
  receive_max="$(sysctl_floor net.core.rmem_max "$socket_max")"
  send_max="$(sysctl_floor net.core.wmem_max "$socket_max")"
  (( receive_max < socket_receive_default )) && receive_max="$socket_receive_default"
  (( send_max < socket_send_default )) && send_max="$socket_send_default"
  netdev_backlog="$(sysctl_floor net.core.netdev_max_backlog "$netdev_backlog")"
  syn_backlog="$(sysctl_floor net.ipv4.tcp_max_syn_backlog "$syn_backlog")"
  udp_mem_triplet="$(adaptive_udp_mem_triplet "$mem_mb" "$hysteria_expected")"

  tmp="$(mktemp)"
  {
    printf '# Managed by RemnaNode installer %s\n' "$INSTALLER_VERSION"
    printf 'fs.file-max = 2097152\n'
    printf 'net.core.somaxconn = %s\n' "$syn_backlog"
    printf 'net.core.netdev_max_backlog = %s\n' "$netdev_backlog"
    printf 'net.core.rmem_max = %s\n' "$receive_max"
    printf 'net.core.wmem_max = %s\n' "$send_max"
    printf 'net.core.rmem_default = %s\n' "$socket_receive_default"
    printf 'net.core.wmem_default = %s\n' "$socket_send_default"
    printf 'net.ipv4.ip_local_port_range = 10240 65535\n'
    printf 'net.ipv4.tcp_fastopen = 3\n'
    printf 'net.ipv4.tcp_fin_timeout = 15\n'
    printf 'net.ipv4.tcp_keepalive_time = 120\n'
    printf 'net.ipv4.tcp_keepalive_intvl = 30\n'
    printf 'net.ipv4.tcp_keepalive_probes = 5\n'
    printf 'net.ipv4.tcp_max_syn_backlog = %s\n' "$syn_backlog"
    printf 'net.ipv4.tcp_mtu_probing = 1\n'
    printf 'net.ipv4.tcp_slow_start_after_idle = 0\n'
    printf 'net.ipv4.tcp_rmem = 4096 131072 %s\n' "$socket_max"
    printf 'net.ipv4.tcp_wmem = 4096 65536 %s\n' "$socket_max"
    printf 'net.ipv4.udp_mem = %s\n' "$udp_mem_triplet"
    printf 'net.ipv4.udp_rmem_min = 16384\n'
    printf 'net.ipv4.udp_wmem_min = 16384\n'
  } >"$tmp"

  if [[ -r /proc/sys/net/netfilter/nf_conntrack_max ]]; then
    conntrack_current="$(cat /proc/sys/net/netfilter/nf_conntrack_max 2>/dev/null || printf '0')"
    [[ "$conntrack_current" =~ ^[0-9]+$ ]] || conntrack_current=0
    (( conntrack_current > conntrack_target )) && conntrack_target="$conntrack_current"
    printf 'net.netfilter.nf_conntrack_max = %s\n' "$conntrack_target" >>"$tmp"
  fi

  if bool_true "$ENABLE_BBR"; then
    modprobe tcp_bbr >/dev/null 2>&1 || true
    if sysctl -n net.ipv4.tcp_available_congestion_control 2>/dev/null | grep -w bbr >/dev/null; then
      bbr_available=1
      {
        printf 'net.core.default_qdisc = fq\n'
        printf 'net.ipv4.tcp_congestion_control = bbr\n'
      } >>"$tmp"
    else
      warn "Kernel не предоставляет BBR; оставляю congestion control провайдера."
    fi
  fi

  install -m 0644 "$tmp" "$SYSCTL_FILE"
  rm -f "$tmp"
  if ! sysctl -p "$SYSCTL_FILE" >/dev/null 2>&1; then
    warn "Provider запретил часть sysctl; Node продолжит работать с системными значениями."
  fi
  if (( bbr_available == 1 )); then
    [[ "$(sysctl -n net.ipv4.tcp_congestion_control 2>/dev/null || true)" == "bbr" ]] || \
      warn "BBR доступен, но provider не разрешил сделать его активным."
  fi
  log "Adaptive network baseline: CPU=${cpu_count}, RAM=${mem_mb}MiB, socket-max=$receive_max/$send_max, defaults=$socket_receive_default/$socket_send_default, udp-mem=[$udp_mem_triplet], backlog=$netdev_backlog"
}

configure_quic_runtime_tuning() {
  local expect_hysteria_flag=0
  local enable_bbr_flag=0
  local iface=""
  local driver="unknown"
  local cpu_count=1
  local mem_mb=0
  local profile="balanced"

  if ! bool_true "$ENABLE_QUIC_TUNING"; then
    if [[ -f "$QUIC_RUNTIME_SERVICE" ]]; then
      warn "Отключаю installer QUIC tuning при загрузке. Ранее изменённые offload/qdisc восстановятся после плановой перезагрузки."
      LEGACY_RUNTIME_TUNING_DETECTED=1
    fi
    systemctl disable --now remnanode-quic-runtime.service >/dev/null 2>&1 || true
    rm -f "$QUIC_RUNTIME_SCRIPT" "$QUIC_RUNTIME_SERVICE"
    systemctl daemon-reload
    return 0
  fi
  warn "Opt-in QUIC tuning меняет настройки всего uplink-интерфейса; rollback не гарантирует восстановление runtime до reboot."

  bool_true "$EXPECT_HYSTERIA" && expect_hysteria_flag=1
  bool_true "$ENABLE_BBR" && enable_bbr_flag=1
  iface="$(primary_uplink_iface)"
  driver="$(iface_driver "$iface")"
  [[ -n "$driver" ]] || driver="unknown"
  cpu_count="$(safe_positive_int "$(nproc --all 2>/dev/null || getconf _NPROCESSORS_ONLN 2>/dev/null || printf '1')")"
  mem_mb="$(safe_positive_int "$(awk '/MemTotal/ {print int($2/1024)}' /proc/meminfo 2>/dev/null || printf '0')")"
  profile="$(adaptive_quic_runtime_profile "$cpu_count" "$mem_mb" "$driver")"

  install -d -m 0755 "$(dirname "$QUIC_RUNTIME_SCRIPT")" "$(dirname "$QUIC_RUNTIME_SERVICE")"
  cat >"$QUIC_RUNTIME_SCRIPT" <<EOF
#!/usr/bin/env bash
set -euo pipefail
export PATH="/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"
ENABLE_BBR=${enable_bbr_flag}
EXPECT_HYSTERIA=${expect_hysteria_flag}

safe_positive_int() {
  local value="\${1:-0}"
  [[ "\$value" =~ ^[0-9]+$ ]] || value=0
  printf '%s' "\$value"
}

primary_uplink_iface() {
  local iface=""
  iface="\$(ip route show default 2>/dev/null | awk '/default/ && !found {print \$5; found=1}')"
  if [[ -z "\$iface" ]]; then
    iface="\$(ip -o link show up 2>/dev/null | awk -F': ' '\$2 != \"lo\" && !found {print \$2; found=1}')"
  fi
  printf '%s' "\$iface"
}

iface_driver() {
  local iface="\$1"
  [[ -n "\$iface" ]] || return 0
  ethtool -i "\$iface" 2>/dev/null | awk -F': ' '/^driver:/ && !found {print \$2; found=1}'
}

adaptive_quic_runtime_profile() {
  local cpu_count=0
  local mem_mb=0
  local driver=""
  local virtual_driver=0
  cpu_count="\$(safe_positive_int "\${1:-0}")"
  mem_mb="\$(safe_positive_int "\${2:-0}")"
  driver="\${3:-}"
  case "\$driver" in
    virtio_net|vmxnet3|ena|gve)
      virtual_driver=1
      ;;
  esac
  if (( cpu_count <= 4 || mem_mb <= 6144 )); then
    printf 'safe'
    return 0
  fi
  if (( virtual_driver == 1 && cpu_count <= 8 && mem_mb <= 8192 )); then
    printf 'safe'
    return 0
  fi
  printf 'balanced'
}

main() {
  local iface=""
  local driver="unknown"
  local cpu_count=1
  local mem_mb=0
  local profile="balanced"

  iface="\$(primary_uplink_iface)"
  [[ -n "\$iface" ]] || exit 0
  driver="\$(iface_driver "\$iface")"
  [[ -n "\$driver" ]] || driver="unknown"
  cpu_count="\$(safe_positive_int "\$(nproc --all 2>/dev/null || getconf _NPROCESSORS_ONLN 2>/dev/null || printf '1')")"
  mem_mb="\$(safe_positive_int "\$(awk '/MemTotal/ {print int(\$2/1024)}' /proc/meminfo 2>/dev/null || printf '0')")"
  profile="\$(adaptive_quic_runtime_profile "\$cpu_count" "\$mem_mb" "\$driver")"

  if (( ENABLE_BBR == 1 )) && command -v tc >/dev/null 2>&1; then
    tc qdisc replace dev "\$iface" root fq >/dev/null 2>&1 || true
  fi

  if (( EXPECT_HYSTERIA == 1 )) && command -v ethtool >/dev/null 2>&1; then
    ethtool -K "\$iface" tx-udp-segmentation off >/dev/null 2>&1 || true
    ethtool -K "\$iface" rx-gro-hw off >/dev/null 2>&1 || true
    ethtool -K "\$iface" rx-udp-gro-forwarding off >/dev/null 2>&1 || true
    if [[ "\$profile" == "safe" ]]; then
      ethtool -K "\$iface" gro off >/dev/null 2>&1 || true
      ethtool -K "\$iface" gso off >/dev/null 2>&1 || true
      ethtool -K "\$iface" tso off >/dev/null 2>&1 || true
    fi
  fi

  if command -v logger >/dev/null 2>&1; then
    logger -t remnanode-quic-runtime -- "iface=\$iface driver=\$driver cpu=\$cpu_count mem=\${mem_mb}MiB profile=\$profile hysteria=\$EXPECT_HYSTERIA bbr=\$ENABLE_BBR"
  fi
}

main "\$@"
EOF
  chmod 0755 "$QUIC_RUNTIME_SCRIPT"

  cat >"$QUIC_RUNTIME_SERVICE" <<EOF
[Unit]
Description=Adaptive QUIC/Hysteria runtime tuning for RemnaNode
After=network-online.target
Wants=network-online.target
Before=docker.service
ConditionPathExists=/sys/class/net

[Service]
Type=oneshot
ExecStart=$QUIC_RUNTIME_SCRIPT
RemainAfterExit=yes

[Install]
WantedBy=multi-user.target
EOF
  chmod 0644 "$QUIC_RUNTIME_SERVICE"

  systemctl daemon-reload >/dev/null
  systemctl enable remnanode-quic-runtime.service >/dev/null || \
    die "Не удалось включить remnanode-quic-runtime.service."
  systemctl restart remnanode-quic-runtime.service >/dev/null || \
    die "Не удалось применить adaptive QUIC/Hysteria runtime tuning."
  log "Adaptive QUIC runtime: iface=${iface:-auto}, driver=${driver}, CPU=${cpu_count}, RAM=${mem_mb}MiB, profile=${profile}"
}

write_logrotate() {
  # Rotate only explicit *.log files written by Xray profiles. Internal
  # supervisor/s6 streams and Docker json logs have their own bounded stores.
  cat >"$LOGROTATE_FILE" <<EOF
$LOG_DIR/*.log {
    size 50M
    rotate 5
    compress
    delaycompress
    missingok
    notifempty
    copytruncate
}
EOF
  chmod 0644 "$LOGROTATE_FILE"
}

configure_log_hygiene_and_maintenance() {
  if ! bool_true "$ENABLE_MAINTENANCE"; then
    systemctl disable --now remnanode-maintenance.timer >/dev/null 2>&1 || true
    rm -f "$MAINTENANCE_SCRIPT" "$MAINTENANCE_SERVICE" "$MAINTENANCE_TIMER"
    if [[ -e "$JOURNALD_DROPIN" ]]; then
      rm -f "$JOURNALD_DROPIN"
      systemctl restart systemd-journald.service
    fi
    systemctl daemon-reload
    return 0
  fi

  install -d -m 0755 /etc/systemd/journald.conf.d
  cat >"$JOURNALD_DROPIN" <<EOF
[Journal]
SystemMaxUse=$JOURNAL_MAX_USE
RuntimeMaxUse=64M
MaxRetentionSec=$JOURNAL_RETENTION
Compress=yes
RateLimitIntervalSec=30s
RateLimitBurst=20000
EOF
  chmod 0644 "$JOURNALD_DROPIN"
  systemctl restart systemd-journald.service

  cat >"$MAINTENANCE_SCRIPT" <<EOF
#!/usr/bin/env bash
set -Eeuo pipefail

export PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
BACKUP_ROOT="$BACKUP_ROOT"
BACKUP_RETENTION=$BACKUP_RETENTION
LOCK_FILE="$LOCK_FILE"

exec 9>"\$LOCK_FILE"
flock -n 9 || exit 0

logger -t remnanode-maintenance -- "safe maintenance started"

# Bounded logs and distro-defined temporary-file policy. No Docker image,
# network, volume or working-container pruning is performed.
journalctl --vacuum-time="$JOURNAL_RETENTION" --vacuum-size="$JOURNAL_MAX_USE" >/dev/null 2>&1 || true
systemd-tmpfiles --clean >/dev/null 2>&1 || true
apt-get clean >/dev/null 2>&1 || true
find /tmp -maxdepth 1 -type d -name 'remnanode-stage.*' -mtime +2 -exec rm -rf -- {} + 2>/dev/null || true
find "\$BACKUP_ROOT" -mindepth 1 -maxdepth 1 -type d -name '.partial-*' -mtime +2 -exec rm -rf -- {} + 2>/dev/null || true

mapfile -t backups < <(
  find "\$BACKUP_ROOT" -mindepth 1 -maxdepth 1 -type d -printf '%f\n' 2>/dev/null |
    grep -E '^[0-9]{8}T[0-9]{6}Z\$' | sort -r
)
if (( \${#backups[@]} > BACKUP_RETENTION )); then
  for ((i = BACKUP_RETENTION; i < \${#backups[@]}; i++)); do
    candidate="\$BACKUP_ROOT/\${backups[i]}"
    [[ "\$candidate" == "\$BACKUP_ROOT/"* ]] && rm -rf -- "\$candidate"
  done
fi

if ! disk_used="\$(python3 -I -c '
import os
fs = os.statvfs("/")
used = fs.f_blocks - fs.f_bfree
total = used + fs.f_bavail
if total <= 0:
    raise SystemExit(1)
print((100 * used + total - 1) // total)
')"; then
  logger -p daemon.warning -t remnanode-maintenance -- "could not measure root filesystem usage"
elif (( disk_used >= 90 )); then
  logger -p daemon.warning -t remnanode-maintenance -- "root filesystem usage is \${disk_used}%"
fi
if ! docker inspect -f '{{.State.Running}}' remnanode 2>/dev/null | grep -x true >/dev/null; then
  logger -p daemon.warning -t remnanode-maintenance -- "remnanode container is not running; Docker restart policy remains responsible for recovery"
fi
if docker inspect -f '{{if .State.Health}}{{.State.Health.Status}}{{else}}none{{end}}' remnanode 2>/dev/null | grep -x unhealthy >/dev/null; then
  logger -p daemon.warning -t remnanode-maintenance -- "remnanode API healthcheck is unhealthy; no blind restart was performed"
fi

logger -t remnanode-maintenance -- "safe maintenance completed"
EOF
  chmod 0700 "$MAINTENANCE_SCRIPT"

  cat >"$MAINTENANCE_SERVICE" <<EOF
[Unit]
Description=Safe bounded maintenance for RemnaNode
After=docker.service

[Service]
Type=oneshot
ExecStart=$MAINTENANCE_SCRIPT
Nice=10
IOSchedulingClass=idle
EOF

  cat >"$MAINTENANCE_TIMER" <<EOF
[Unit]
Description=Weekly safe maintenance for RemnaNode

[Timer]
OnCalendar=weekly
RandomizedDelaySec=2h
Persistent=true
Unit=remnanode-maintenance.service

[Install]
WantedBy=timers.target
EOF

  systemctl daemon-reload
  systemctl enable --now remnanode-maintenance.timer >/dev/null
}

cleanup_installer_ufw_rules() {
  local keep_comment="${1:-}"
  local line=""
  local number=""
  local attempt=0
  local deleted=0
  command -v ufw >/dev/null 2>&1 || return 0
  LC_ALL=C ufw status 2>/dev/null | grep '^Status: active' >/dev/null || return 0

  while :; do
    if [[ -n "$keep_comment" ]]; then
      line="$(LC_ALL=C ufw status numbered 2>/dev/null | \
        grep -F 'remnanode-installer' | grep -Fv "$keep_comment" | first_line || true)"
    else
      line="$(LC_ALL=C ufw status numbered 2>/dev/null | grep -F 'remnanode-installer' | first_line || true)"
    fi
    number="$(sed -n 's/^\[ *\([0-9][0-9]*\)\].*/\1/p' <<<"$line")"
    [[ -n "$number" ]] || break
    deleted=0
    for attempt in 1 2 3; do
      if ufw --force delete "$number" >/dev/null 2>&1; then
        deleted=1
        break
      fi
      sleep "$attempt"
    done
    if (( deleted == 0 )); then
      warn "Не удалось удалить старое UFW rule №$number после 3 попыток."
      return 1
    fi
  done
}

cleanup_installer_iptables_runtime() {
  local bin=""
  local chain=""
  local hook=""

  # Remove rules from short-lived 3.0.x builds that used iptables chains.
  for bin in iptables ip6tables; do
    command -v "$bin" >/dev/null 2>&1 || continue
    for hook in INPUT OUTPUT FORWARD; do
      for chain in RWNODE_CTL RWNODE_EGRESS; do
        while "$bin" -w 3 -C "$hook" -j "$chain" >/dev/null 2>&1; do
          "$bin" -w 3 -D "$hook" -j "$chain" || break
        done
      done
    done
    for chain in RWNODE_CTL RWNODE_EGRESS; do
      "$bin" -w 3 -F "$chain" >/dev/null 2>&1 || true
      "$bin" -w 3 -X "$chain" >/dev/null 2>&1 || true
    done
  done
}

cleanup_installer_firewall_runtime() {
  command -v nft >/dev/null 2>&1 && \
    nft delete table inet remnanode_installer >/dev/null 2>&1 || true
  cleanup_installer_ufw_rules
  cleanup_installer_iptables_runtime
}

write_firewall() {
  local source=""
  local ipv4_elements=""
  local ipv6_elements=""
  local ipv4_elements_line=""
  local ipv6_elements_line=""
  local public_tcp_rule=""
  local public_udp_rule=""
  local smtp_output_rule=""
  local smtp_forward_rule=""
  local nft_tcp_ports="${PUBLIC_TCP_PORTS//,/, }"
  local nft_udp_ports="${PUBLIC_UDP_PORTS//,/, }"
  local nft_smtp_ports="${SMTP_EGRESS_PORTS//,/, }"
  local ufw_comment=""

  ufw_comment="remnanode-installer-$(printf '%s|' "$PANEL_IPS" "$NODE_PORT" "$PUBLIC_TCP_PORTS" \
    "$PUBLIC_UDP_PORTS" | sha256sum | cut -c1-12)"

  if ! bool_true "$MANAGE_FIREWALL"; then
    systemctl disable remnanode-firewall.service >/dev/null 2>&1 || true
    systemctl daemon-reload >/dev/null 2>&1 || true
    systemctl stop remnanode-firewall.service >/dev/null 2>&1 || true
    cleanup_installer_firewall_runtime
    rm -f "$FIREWALL_SCRIPT" "$FIREWALL_SERVICE"
    systemctl daemon-reload
    warn "Firewall installer полностью отключён: нет allowlist для ${NODE_PORT}/tcp и нет SMTP guard. Настройте оба ограничения на уровне provider firewall."
    return 0
  fi

  for source in $PANEL_IPS; do
    if [[ "$source" == *:* ]]; then
      [[ -z "$ipv6_elements" ]] || ipv6_elements+=", "
      ipv6_elements+="$source"
    else
      [[ -z "$ipv4_elements" ]] || ipv4_elements+=", "
      ipv4_elements+="$source"
    fi
  done
  [[ -z "$ipv4_elements" ]] || ipv4_elements_line="        elements = { $ipv4_elements };"
  [[ -z "$ipv6_elements" ]] || ipv6_elements_line="        elements = { $ipv6_elements };"
  [[ -z "$nft_tcp_ports" ]] || public_tcp_rule="        tcp dport { $nft_tcp_ports } accept"
  [[ -z "$nft_udp_ports" ]] || public_udp_rule="        udp dport { $nft_udp_ports } accept"
  if bool_true "$BLOCK_SMTP_EGRESS"; then
    smtp_output_rule="        ct direction original tcp dport { $nft_smtp_ports } reject with tcp reset"
  fi
  if bool_true "$BLOCK_SMTP_FORWARD"; then
    smtp_forward_rule="        ct direction original tcp dport { $nft_smtp_ports } reject with tcp reset"
  fi

  cat >"$FIREWALL_SCRIPT" <<EOF
#!/usr/bin/env bash
set -Eeuo pipefail

RULES="\$(mktemp)"
cleanup() { rm -f "\$RULES"; }
trap cleanup EXIT

if nft list table inet remnanode_installer >/dev/null 2>&1; then
  printf '%s\n' 'delete table inet remnanode_installer' >"\$RULES"
fi

cat >>"\$RULES" <<'NFT'
table inet remnanode_installer {
    set panel_v4 {
        type ipv4_addr;
        flags interval;
        auto-merge;
$ipv4_elements_line
    }

    set panel_v6 {
        type ipv6_addr;
        flags interval;
        auto-merge;
$ipv6_elements_line
    }

    chain input {
        type filter hook input priority -5; policy accept;
        iifname "lo" tcp dport $NODE_PORT accept
        ip saddr @panel_v4 tcp dport $NODE_PORT accept
        ip6 saddr @panel_v6 tcp dport $NODE_PORT accept
        tcp dport $NODE_PORT drop
$public_tcp_rule
$public_udp_rule
    }

    chain output {
        type filter hook output priority -5; policy accept;
$smtp_output_rule
    }

    chain forward {
        type filter hook forward priority -5; policy accept;
$smtp_forward_rule
    }
}
NFT

nft -c -f "\$RULES"
nft -f "\$RULES"

# nft is the primary safety boundary and is applied first. UFW is then kept in
# sync because a later UFW base chain may otherwise still block public ports.
if command -v ufw >/dev/null 2>&1 && LC_ALL=C ufw status 2>/dev/null | grep '^Status: active' >/dev/null; then
  for source in $PANEL_IPS; do
    if [[ "\$source" == *:* ]] && grep -Eq '^[[:space:]]*IPV6[[:space:]]*=[[:space:]]*(no|false|0)' /etc/default/ufw 2>/dev/null; then
      logger -p daemon.warning -t remnanode-firewall -- "skip IPv6 UFW rule while UFW IPv6 support is disabled: \$source"
      continue
    fi
    ufw allow proto tcp from "\$source" to any port "$NODE_PORT" comment '$ufw_comment' >/dev/null
  done
  IFS=',' read -r -a tcp_ports <<<"$PUBLIC_TCP_PORTS"
  for port in "\${tcp_ports[@]}"; do
    [[ -n "\$port" ]] || continue
    ufw allow "\${port//-/:}/tcp" comment '$ufw_comment' >/dev/null
  done
  IFS=',' read -r -a udp_ports <<<"$PUBLIC_UDP_PORTS"
  for port in "\${udp_ports[@]}"; do
    [[ -n "\$port" ]] || continue
    ufw allow "\${port//-/:}/udp" comment '$ufw_comment' >/dev/null
  done
fi
EOF
  chmod 0700 "$FIREWALL_SCRIPT"

  cat >"$FIREWALL_SERVICE" <<EOF
[Unit]
Description=RemnaNode control allowlist and anti-abuse egress guard
After=network-online.target ufw.service
Wants=network-online.target
Before=docker.service

[Service]
Type=oneshot
ExecStart=$FIREWALL_SCRIPT
RemainAfterExit=yes

[Install]
WantedBy=multi-user.target
RequiredBy=docker.service
EOF

  # Keep the old nft table enforcing the control-port policy until the new
  # ruleset passes nft -c and replaces it atomically inside the service.
  cleanup_installer_iptables_runtime
  systemctl daemon-reload
  systemctl enable remnanode-firewall.service >/dev/null
  if systemctl is-active --quiet remnanode-firewall.service; then
    "$FIREWALL_SCRIPT"
  else
    systemctl start remnanode-firewall.service
  fi
  nft list table inet remnanode_installer >/dev/null
  cleanup_installer_ufw_rules "$ufw_comment"
}

remove_bittorrent_string_runtime() {
  local bin=""
  local hook=""
  local chain=""
  for bin in iptables ip6tables; do
    command -v "$bin" >/dev/null 2>&1 || continue
    for hook in OUTPUT FORWARD; do
      for chain in VPN_BT_OUT VPN_BT_FWD VPN_BT6_OUT VPN_BT6_FWD; do
        while "$bin" -w 3 -C "$hook" -j "$chain" >/dev/null 2>&1; do
          "$bin" -w 3 -D "$hook" -j "$chain" || break
        done
      done
    done
    for chain in VPN_BT_OUT VPN_BT_FWD VPN_BT6_OUT VPN_BT6_FWD; do
      "$bin" -w 3 -F "$chain" >/dev/null 2>&1 || true
      "$bin" -w 3 -X "$chain" >/dev/null 2>&1 || true
    done
  done
}

disable_guard_unit() {
  local script="$1"
  local service="$2"
  local timer="${3:-}"
  local table="${4:-}"
  [[ -z "$timer" ]] || systemctl disable --now "$(basename "$timer")" >/dev/null 2>&1 || true
  systemctl disable --now "$(basename "$service")" >/dev/null 2>&1 || true
  [[ -z "$table" ]] || nft delete table inet "$table" >/dev/null 2>&1 || true
  rm -f "$script" "$service"
  [[ -z "$timer" ]] || rm -f "$timer"
  systemctl daemon-reload >/dev/null 2>&1 || true
}

write_spamhaus_egress_guard() {
  cat >"$SPAMHAUS_EGRESS_GUARD_SCRIPT" <<'EOF'
#!/usr/bin/env bash
set -Eeuo pipefail
export PATH="/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"

NFT="$(command -v nft || true)"
PYTHON="$(command -v python3 || true)"
[[ -n "$NFT" ]] || { echo "nft is required" >&2; exit 1; }
[[ -n "$PYTHON" ]] || { echo "python3 is required" >&2; exit 1; }

WORKDIR="$(mktemp -d /tmp/remnanode-spamhaus.XXXXXX)"
cleanup() { rm -rf "$WORKDIR"; }
trap cleanup EXIT

RAW="$WORKDIR/raw.txt"
ELEMENTS="$WORKDIR/drop_v4.nft"
RAW_V6="$WORKDIR/raw-v6.txt"
ELEMENTS_V6="$WORKDIR/drop_v6.nft"
RULES="$WORKDIR/rules.nft"
: >"$RAW"
: >"$RAW_V6"
CACHE_DIR="${REMNANODE_SPAMHAUS_CACHE_DIR:-/var/lib/remnanode-installer/spamhaus-cache}"

fetch_url() {
  local url="$1"
  if command -v curl >/dev/null 2>&1; then
    curl --proto '=https' --proto-redir '=https' --tlsv1.2 -fsSL \
      --connect-timeout 10 --max-time 25 --retry 1 --retry-max-time 45 --retry-delay 2 "$url"
  elif command -v wget >/dev/null 2>&1; then
    wget --https-only --timeout=25 --tries=2 -qO- "$url"
  else
    return 1
  fi
}

# Official Spamhaus DROP datasets cover both address families. Keep the text
# fallback for IPv4, but never replace an existing policy with a partial list.
if ! "$NFT" list table inet remnanode_spamhaus_egress_guard >/dev/null 2>&1 && \
   [[ -s "$CACHE_DIR/ipv4.raw" && -s "$CACHE_DIR/ipv6.raw" ]]; then
  # Boot restores protection immediately; the periodic timer refreshes it.
  cp "$CACHE_DIR/ipv4.raw" "$RAW"
  cp "$CACHE_DIR/ipv6.raw" "$RAW_V6"
else
  fetch_url "https://www.spamhaus.org/drop/drop_v4.json" >"$RAW" || {
    : >"$RAW"
    fetch_url "https://www.spamhaus.org/drop/drop.txt" >"$RAW" || true
  }
  fetch_url "https://www.spamhaus.org/drop/drop_v6.json" >"$RAW_V6" || true
fi

if [[ -s "$RAW" ]]; then
  "$PYTHON" - "$RAW" "$ELEMENTS" "$RAW_V6" "$ELEMENTS_V6" <<'PY'
import ipaddress
import json
import sys

def convert(raw_path, out_path, version):
    networks = []
    with open(raw_path, "r", encoding="utf-8", errors="ignore") as handle:
        for line in handle:
            item = line.split(";", 1)[0].strip()
            if not item:
                continue
            try:
                if item.startswith("{"):
                    item = json.loads(item).get("cidr", "")
                network = ipaddress.ip_network(item, strict=False)
            except (ValueError, TypeError, AttributeError):
                continue
            if network.version == version:
                networks.append(network)
    collapsed = list(ipaddress.collapse_addresses(networks))
    with open(out_path, "w", encoding="utf-8") as handle:
        if collapsed:
            handle.write("elements = { ")
            handle.write(", ".join(str(network) for network in collapsed))
            handle.write(" };\n")

convert(sys.argv[1], sys.argv[2], 4)
convert(sys.argv[3], sys.argv[4], 6)
PY
fi

# Keep a private, validated last-known list for a boot without network access.
# An update failure while a table is already active leaves that table intact.
if [[ ! -s "$ELEMENTS" || ! -s "$ELEMENTS_V6" ]]; then
  if "$NFT" list table inet remnanode_spamhaus_egress_guard >/dev/null 2>&1; then
    echo "Spamhaus update failed; preserving the active rules." >&2
    exit 1
  fi
  if [[ -s "$CACHE_DIR/ipv4.raw" && -s "$CACHE_DIR/ipv6.raw" ]]; then
    "$PYTHON" - "$CACHE_DIR/ipv4.raw" "$ELEMENTS" "$CACHE_DIR/ipv6.raw" "$ELEMENTS_V6" <<'PY'
import ipaddress
import json
import sys

for raw, output, family in [(sys.argv[1], sys.argv[2], 4), (sys.argv[3], sys.argv[4], 6)]:
    networks = []
    for line in open(raw, encoding="utf-8"):
        item = line.split(";", 1)[0].strip()
        try:
            if item.startswith("{"):
                item = json.loads(item).get("cidr", "")
            net = ipaddress.ip_network(item, strict=False)
        except (ValueError, TypeError, AttributeError):
            continue
        if net.version == family:
            networks.append(net)
    with open(output, "w", encoding="utf-8") as handle:
        if networks:
            handle.write("elements = { " + ", ".join(map(str, ipaddress.collapse_addresses(networks))) + " };\n")
PY
    echo "Spamhaus network fetch unavailable; restoring validated last-known lists." >&2
  fi
fi

if "$NFT" list table inet remnanode_spamhaus_egress_guard >/dev/null 2>&1; then
  printf '%s\n' 'delete table inet remnanode_spamhaus_egress_guard' >"$RULES"
else
  : >"$RULES"
fi

elements_block=""
elements_v6_block=""
if [[ -s "$ELEMENTS" && -s "$ELEMENTS_V6" ]]; then
  elements_block="$(sed 's/^/        /' "$ELEMENTS")"
  elements_v6_block="$(sed 's/^/        /' "$ELEMENTS_V6")"
else
  echo "Spamhaus DROP IPv4/IPv6 is unavailable or empty; keeping the previous rules intact and retrying on the timer." >&2
  exit 1
fi

cat >>"$RULES" <<NFT
table inet remnanode_spamhaus_egress_guard {
    set drop_v4 {
        type ipv4_addr;
        flags interval;
        auto-merge;
$elements_block
    }

    set drop_v6 {
        type ipv6_addr;
        flags interval;
        auto-merge;
$elements_v6_block
    }

    chain output {
        type filter hook output priority -11; policy accept;
        ct state established,related accept
        ip daddr @drop_v4 counter reject with icmpx type admin-prohibited
        ip6 daddr @drop_v6 counter reject with icmpx type admin-prohibited
    }

    chain forward {
        type filter hook forward priority -11; policy accept;
        ct state established,related accept
        ip daddr @drop_v4 counter reject with icmpx type admin-prohibited
        ip6 daddr @drop_v6 counter reject with icmpx type admin-prohibited
    }
}
NFT

"$NFT" -c -f "$RULES"
"$NFT" -f "$RULES"
# Only save a complete fresh pair after successful validation and application.
if [[ -s "$RAW" && -s "$RAW_V6" ]] && \
   "$PYTHON" - "$RAW" "$RAW_V6" <<'PY'
import ipaddress, json, sys
for path, family in zip(sys.argv[1:], (4, 6)):
    count = 0
    for line in open(path, encoding="utf-8"):
        item = line.split(";", 1)[0].strip()
        try:
            if item.startswith("{"):
                item = json.loads(item).get("cidr", "")
            count += ipaddress.ip_network(item, strict=False).version == family
        except (ValueError, TypeError, AttributeError):
            pass
    if not count:
        raise SystemExit(1)
PY
then
  install -d -m 0700 "$CACHE_DIR"
  install -m 0600 "$RAW" "$CACHE_DIR/ipv4.raw.tmp"
  install -m 0600 "$RAW_V6" "$CACHE_DIR/ipv6.raw.tmp"
  mv -f "$CACHE_DIR/ipv4.raw.tmp" "$CACHE_DIR/ipv4.raw"
  mv -f "$CACHE_DIR/ipv6.raw.tmp" "$CACHE_DIR/ipv6.raw"
fi
EOF
  chmod 0700 "$SPAMHAUS_EGRESS_GUARD_SCRIPT"

  cat >"$SPAMHAUS_EGRESS_GUARD_SERVICE" <<EOF
[Unit]
Description=RemnaNode Spamhaus DROP egress guard
Documentation=man:nft(8)
After=network-online.target nftables.service
Wants=network-online.target
Before=docker.service

[Service]
Type=oneshot
ExecStart=$SPAMHAUS_EGRESS_GUARD_SCRIPT
TimeoutStartSec=180s
# Must return to inactive, otherwise the periodic timer will not rerun it.
RemainAfterExit=no

[Install]
WantedBy=multi-user.target
EOF

  cat >"$SPAMHAUS_EGRESS_GUARD_TIMER" <<'EOF'
[Unit]
Description=Refresh RemnaNode Spamhaus DROP egress guard

[Timer]
OnBootSec=2min
OnUnitActiveSec=12h
RandomizedDelaySec=30min
Persistent=true
Unit=remnanode-spamhaus-egress-guard.service

[Install]
WantedBy=timers.target
EOF

  systemctl daemon-reload
  systemctl enable remnanode-spamhaus-egress-guard.service >/dev/null
  systemctl enable --now remnanode-spamhaus-egress-guard.timer >/dev/null
  systemctl start remnanode-spamhaus-egress-guard.service || \
    warn "Spamhaus guard не смог обновить список сейчас; timer повторит попытку позже."
}

write_outbound_ssh_guard() {
  cat >"$OUTBOUND_SSH_GUARD_SCRIPT" <<'EOF'
#!/usr/bin/env bash
set -Eeuo pipefail
export PATH="/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"

NFT="$(command -v nft || true)"
[[ -n "$NFT" ]] || { echo "nft is required" >&2; exit 1; }

RULES="$(mktemp)"
cleanup() { rm -f "$RULES"; }
trap cleanup EXIT

if "$NFT" list table inet remnanode_outbound_ssh_guard >/dev/null 2>&1; then
  printf '%s\n' 'delete table inet remnanode_outbound_ssh_guard' >"$RULES"
else
  : >"$RULES"
fi

cat >>"$RULES" <<'NFT'
table inet remnanode_outbound_ssh_guard {
    chain output {
        type filter hook output priority -8; policy accept;
        ct direction reply accept
        tcp dport 22 counter reject with icmpx type admin-prohibited
    }

    chain forward {
        type filter hook forward priority -8; policy accept;
        ct direction reply accept
        tcp dport 22 counter reject with icmpx type admin-prohibited
    }
}
NFT

"$NFT" -c -f "$RULES"
"$NFT" -f "$RULES"
EOF
  chmod 0700 "$OUTBOUND_SSH_GUARD_SCRIPT"

  cat >"$OUTBOUND_SSH_GUARD_SERVICE" <<EOF
[Unit]
Description=RemnaNode outbound SSH brute-force guard
Documentation=man:nft(8)
After=network-online.target nftables.service
Wants=network-online.target
Before=docker.service

[Service]
Type=oneshot
ExecStart=$OUTBOUND_SSH_GUARD_SCRIPT
RemainAfterExit=yes

[Install]
WantedBy=multi-user.target
EOF

  systemctl daemon-reload
  systemctl enable --now remnanode-outbound-ssh-guard.service >/dev/null
  systemctl restart remnanode-outbound-ssh-guard.service
}

write_dns_reflection_guard() {
  cat >"$DNS_REFLECTION_GUARD_SCRIPT" <<'EOF'
#!/usr/bin/env bash
set -Eeuo pipefail
export PATH="/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"

NFT="$(command -v nft || true)"
PYTHON="$(command -v python3 || true)"
SYSTEMCTL="$(command -v systemctl || true)"
TIMEOUT="$(command -v timeout || true)"
[[ -n "$NFT" ]] || { echo "nft is required" >&2; exit 1; }
[[ -n "$PYTHON" ]] || { echo "python3 is required" >&2; exit 1; }

WORKDIR="$(mktemp -d /tmp/remnanode-dns-guard.XXXXXX)"
cleanup() { rm -rf "$WORKDIR"; }
trap cleanup EXIT

RAW="$WORKDIR/resolvers.raw"
ALLOW_V4="$WORKDIR/resolver_v4.nft"
ALLOW_V6="$WORKDIR/resolver_v6.nft"
RULES="$WORKDIR/rules.nft"
: >"$RAW"

collect_live_xray_dns() {
  local pid=""
  local line=""
  local sock=""
  local token=""
  command -v docker >/dev/null 2>&1 || return 0
  command -v nsenter >/dev/null 2>&1 || return 0
  [[ -n "$SYSTEMCTL" && -n "$TIMEOUT" ]] || return 0
  # This unit runs Before=docker.service. Never contact Docker's socket while
  # the daemon is inactive, otherwise systemd creates a boot-time deadlock.
  "$SYSTEMCTL" is-active --quiet docker.service || return 0
  "$TIMEOUT" 5 docker inspect remnanode >/dev/null 2>&1 || return 0
  pid="$("$TIMEOUT" 5 docker inspect -f '{{.State.Pid}}' remnanode 2>/dev/null || true)"
  [[ "$pid" =~ ^[0-9]+$ && "$pid" -gt 1 ]] || return 0
  line="$("$TIMEOUT" 5 docker top remnanode -eo pid,args 2>/dev/null | awk '/\/usr\/local\/bin\/rw-core/ && !found {print; found=1}')"
  [[ -n "$line" ]] || return 0
  sock="$(printf '%s\n' "$line" | sed -n 's/.*-config @\([^:]*\):\/internal\/get-config.*/\1/p')"
  token="$(printf '%s\n' "$line" | sed -n 's/.*token=\([A-Za-z0-9]*\).*/\1/p')"
  [[ -n "$sock" && -n "$token" ]] || return 0
  nsenter -t "$pid" -n curl -fsS --max-time 10 \
    --abstract-unix-socket "$sock" \
    "http://localhost/internal/get-config?token=$token" 2>/dev/null | \
    "$PYTHON" -c '
import json
import sys

try:
    payload = json.load(sys.stdin)
except Exception:
    raise SystemExit(0)

for item in payload.get("dns", {}).get("servers") or []:
    if isinstance(item, str):
        print(item)
        continue
    if isinstance(item, dict):
        address = item.get("address") or item.get("Address")
        if isinstance(address, str):
            print(address)
' || true
}

# Keep a conservative built-in resolver fallback so the guard never breaks
# common public-recursive DNS choices used by Xray profiles.
cat >>"$RAW" <<'RESOLVERS'
1.1.1.1
1.0.0.1
8.8.8.8
8.8.4.4
9.9.9.9
149.112.112.112
208.67.222.222
208.67.220.220
77.88.8.8
77.88.8.1
RESOLVERS

if command -v resolvectl >/dev/null 2>&1; then
  resolvectl dns 2>/dev/null | tr ' ' '\n' | sed 's/%.*//' >>"$RAW" || true
fi
awk '$1 == "nameserver" {print $2}' /etc/resolv.conf 2>/dev/null >>"$RAW" || true
collect_live_xray_dns >>"$RAW" || true
if ! grep -Eq '[0-9A-Fa-f:.]' "$RAW"; then
  cat >>"$RAW" <<'RESOLVERS'
1.1.1.1
1.0.0.1
8.8.8.8
8.8.4.4
RESOLVERS
fi

"$PYTHON" - "$RAW" "$ALLOW_V4" "$ALLOW_V6" <<'PY'
import ipaddress
import sys
from urllib.parse import urlsplit

raw_path, v4_path, v6_path = sys.argv[1:4]
v4 = []
v6 = []

def extract_ip(token):
    token = token.strip()
    if not token:
        return None
    if "://" in token:
        try:
            token = urlsplit(token).hostname or ""
        except Exception:
            return None
    if not token:
        return None
    try:
        return ipaddress.ip_address(token)
    except ValueError:
        pass
    if token.startswith("[") and "]" in token:
        candidate = token[1:token.index("]")]
        try:
            return ipaddress.ip_address(candidate)
        except ValueError:
            return None
    if token.count(":") == 1 and token.rsplit(":", 1)[1].isdigit():
        candidate = token.rsplit(":", 1)[0]
        try:
            return ipaddress.ip_address(candidate)
        except ValueError:
            return None
    return None

with open(raw_path, "r", encoding="utf-8", errors="ignore") as handle:
    for token in handle.read().replace(",", " ").split():
        addr = extract_ip(token)
        if addr is None:
            continue
        if addr.is_loopback:
            continue
        if addr.version == 4:
            v4.append(ipaddress.ip_network(f"{addr}/32", strict=False))
        else:
            v6.append(ipaddress.ip_network(f"{addr}/128", strict=False))

def write(path, networks):
    collapsed = list(ipaddress.collapse_addresses(networks))
    with open(path, "w", encoding="utf-8") as handle:
        if collapsed:
            handle.write("elements = { ")
            handle.write(", ".join(str(network) for network in collapsed))
            handle.write(" };\n")

write(v4_path, v4)
write(v6_path, v6)
PY

resolver_v4_block=""
resolver_v6_block=""
[[ ! -s "$ALLOW_V4" ]] || resolver_v4_block="$(sed 's/^/        /' "$ALLOW_V4")"
[[ ! -s "$ALLOW_V6" ]] || resolver_v6_block="$(sed 's/^/        /' "$ALLOW_V6")"

resolved_uid=""
for user in systemd-resolve systemd-resolved; do
  if resolved_uid="$(id -u "$user" 2>/dev/null)"; then
    break
  fi
  resolved_uid=""
done

resolver_rules=""
[[ ! -s "$ALLOW_V4" ]] || resolver_rules+="        ip daddr @resolver_v4 udp dport 53 accept"$'\n        ip daddr @resolver_v4 tcp dport 53 accept'$'\n'
[[ ! -s "$ALLOW_V6" ]] || resolver_rules+="        ip6 daddr @resolver_v6 udp dport 53 accept"$'\n        ip6 daddr @resolver_v6 tcp dport 53 accept'$'\n'
# Keep direct resolver access for glibc/apt in resolv.conf foreign mode, while
# also allowing systemd-resolved to reach dynamically learned upstreams.
if [[ "$resolved_uid" =~ ^[0-9]+$ ]]; then
  resolver_rules+="        meta skuid $resolved_uid udp dport 53 accept"$'\n'
  resolver_rules+="        meta skuid $resolved_uid tcp dport 53 accept"
fi

if "$NFT" list table inet remnanode_dns_reflection_guard >/dev/null 2>&1; then
  printf '%s\n' 'delete table inet remnanode_dns_reflection_guard' >"$RULES"
else
  : >"$RULES"
fi

cat >>"$RULES" <<NFT
table inet remnanode_dns_reflection_guard {
    set resolver_v4 {
        type ipv4_addr;
        flags interval;
        auto-merge;
$resolver_v4_block
    }

    set resolver_v6 {
        type ipv6_addr;
        flags interval;
        auto-merge;
$resolver_v6_block
    }

    chain output {
        type filter hook output priority -9; policy accept;
        ct direction reply accept
        oifname "lo" udp dport 53 accept
        oifname "lo" tcp dport 53 accept
        ip daddr 127.0.0.0/8 udp dport 53 accept
        ip daddr 127.0.0.0/8 tcp dport 53 accept
        ip6 daddr ::1 udp dport 53 accept
        ip6 daddr ::1 tcp dport 53 accept
$resolver_rules
        udp dport 53 counter reject with icmpx type admin-prohibited
        tcp dport 53 counter reject with icmpx type admin-prohibited
    }

    chain forward {
        type filter hook forward priority -9; policy accept;
        ct direction reply accept
        udp dport 53 counter reject with icmpx type admin-prohibited
        tcp dport 53 counter reject with icmpx type admin-prohibited
    }
}
NFT

"$NFT" -c -f "$RULES"
"$NFT" -f "$RULES"
EOF
  chmod 0700 "$DNS_REFLECTION_GUARD_SCRIPT"

  cat >"$DNS_REFLECTION_GUARD_SERVICE" <<EOF
[Unit]
Description=RemnaNode DNS reflection/amplification egress guard
Documentation=man:nft(8)
After=network-online.target nftables.service systemd-resolved.service
Wants=network-online.target
Before=docker.service

[Service]
Type=oneshot
ExecStart=$DNS_REFLECTION_GUARD_SCRIPT
TimeoutStartSec=30s
RemainAfterExit=yes

[Install]
WantedBy=multi-user.target
EOF

  systemctl daemon-reload
  systemctl enable --now remnanode-dns-reflection-guard.service >/dev/null
  systemctl restart remnanode-dns-reflection-guard.service
}

write_bittorrent_guard() {
  cat >"$BITTORRENT_GUARD_SCRIPT" <<'EOF'
#!/usr/bin/env bash
# managed-by: bt-deploy-20261028
set -Eeuo pipefail
export PATH="/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"

NFT="$(command -v nft || true)"
IPTABLES="$(command -v iptables || true)"
IP6TABLES="$(command -v ip6tables || true)"
[[ -n "$NFT" ]] || { echo "nft is required" >&2; exit 1; }

RULES="$(mktemp)"
cleanup() { rm -f "$RULES"; }
trap cleanup EXIT

remove_string_rules() {
  local bin="$1"
  local out_chain="$2"
  local fwd_chain="$3"
  local hook=""
  local chain=""
  [[ -n "$bin" ]] || return 0
  for hook in OUTPUT FORWARD; do
    for chain in "$out_chain" "$fwd_chain"; do
      while "$bin" -w 3 -C "$hook" -j "$chain" >/dev/null 2>&1; do
        "$bin" -w 3 -D "$hook" -j "$chain" || break
      done
    done
  done
  for chain in "$out_chain" "$fwd_chain"; do
    "$bin" -w 3 -F "$chain" >/dev/null 2>&1 || true
    "$bin" -w 3 -X "$chain" >/dev/null 2>&1 || true
  done
}

install_string_rules() {
  local bin="$1"
  local out_chain="$2"
  local fwd_chain="$3"
  local chain=""
  local pat=""
  local -a patterns=(
    "BitTorrent protocol"
    "peer_id="
    "info_hash="
    "announce_peer"
    "get_peers"
    "find_node"
    "d1:ad2:id20"
    ".torrent"
  )
  [[ -n "$bin" ]] || return 0
  remove_string_rules "$bin" "$out_chain" "$fwd_chain"
  if ! "$bin" -w 3 -N "$out_chain" >/dev/null 2>&1 || \
     ! "$bin" -w 3 -N "$fwd_chain" >/dev/null 2>&1 || \
     ! "$bin" -w 3 -I OUTPUT 1 -j "$out_chain" >/dev/null 2>&1 || \
     ! "$bin" -w 3 -I FORWARD 1 -j "$fwd_chain" >/dev/null 2>&1; then
    remove_string_rules "$bin" "$out_chain" "$fwd_chain"
    echo "BitTorrent string guard skipped for $bin: chain setup failed." >&2
    return 0
  fi
  for chain in "$out_chain" "$fwd_chain"; do
    for pat in "${patterns[@]}"; do
      if ! "$bin" -w 3 -A "$chain" -m string --algo bm --string "$pat" -j DROP; then
        remove_string_rules "$bin" "$out_chain" "$fwd_chain"
        echo "BitTorrent string guard skipped for $bin: string match is unavailable." >&2
        return 0
      fi
    done
    "$bin" -w 3 -A "$chain" -j RETURN
  done
}

if "$NFT" list table inet vpn_torrent_guard >/dev/null 2>&1; then
  printf '%s\n' 'delete table inet vpn_torrent_guard' >"$RULES"
else
  : >"$RULES"
fi

cat >>"$RULES" <<'NFT'
table inet vpn_torrent_guard {
    chain input {
        type filter hook input priority -7; policy accept;
        ct state new tcp dport { 6881-6999, 2710, 16881, 51413, 53442 } counter reject with icmpx type admin-prohibited
        ct state new udp dport { 6881-6999, 2710, 16881, 51413, 53442 } counter reject with icmpx type admin-prohibited
    }

    chain output {
        type filter hook output priority -7; policy accept;
        ct direction original tcp dport 6881-6999 counter reject with icmpx type admin-prohibited
        ct direction original udp dport 6881-6999 counter reject with icmpx type admin-prohibited
        ct direction original tcp dport { 2710, 6969, 16881, 51413, 53442 } counter reject with icmpx type admin-prohibited
        ct direction original udp dport { 2710, 6969, 16881, 51413, 53442 } counter reject with icmpx type admin-prohibited
    }

    chain forward {
        type filter hook forward priority -7; policy accept;
        ct direction original tcp dport 6881-6999 counter reject with icmpx type admin-prohibited
        ct direction original udp dport 6881-6999 counter reject with icmpx type admin-prohibited
        ct direction original tcp dport { 2710, 6969, 16881, 51413, 53442 } counter reject with icmpx type admin-prohibited
        ct direction original udp dport { 2710, 6969, 16881, 51413, 53442 } counter reject with icmpx type admin-prohibited
    }
}
NFT

"$NFT" -c -f "$RULES"
"$NFT" -f "$RULES"
install_string_rules "$IPTABLES" VPN_BT_OUT VPN_BT_FWD
install_string_rules "$IP6TABLES" VPN_BT6_OUT VPN_BT6_FWD
EOF
  chmod 0700 "$BITTORRENT_GUARD_SCRIPT"

  cat >"$BITTORRENT_GUARD_SERVICE" <<EOF
[Unit]
Description=RemnaNode BitTorrent copyright-abuse egress guard
Documentation=man:nft(8) man:iptables(8)
After=network-online.target nftables.service
Wants=network-online.target
Before=docker.service

[Service]
Type=oneshot
ExecStart=$BITTORRENT_GUARD_SCRIPT
RemainAfterExit=yes

[Install]
WantedBy=multi-user.target
EOF

  systemctl daemon-reload
  systemctl enable --now vpn-torrent-guard.service >/dev/null
  systemctl restart vpn-torrent-guard.service
}

configure_antiabuse_guards() {
  if bool_true "$ENABLE_SPAMHAUS_EGRESS_GUARD"; then
    write_spamhaus_egress_guard
  else
    disable_guard_unit "$SPAMHAUS_EGRESS_GUARD_SCRIPT" "$SPAMHAUS_EGRESS_GUARD_SERVICE" \
      "$SPAMHAUS_EGRESS_GUARD_TIMER" remnanode_spamhaus_egress_guard
  fi

  if bool_true "$ENABLE_OUTBOUND_SSH_GUARD"; then
    write_outbound_ssh_guard
  else
    disable_guard_unit "$OUTBOUND_SSH_GUARD_SCRIPT" "$OUTBOUND_SSH_GUARD_SERVICE" "" \
      remnanode_outbound_ssh_guard
  fi

  if bool_true "$ENABLE_DNS_REFLECTION_GUARD"; then
    write_dns_reflection_guard
  else
    disable_guard_unit "$DNS_REFLECTION_GUARD_SCRIPT" "$DNS_REFLECTION_GUARD_SERVICE" "" \
      remnanode_dns_reflection_guard
  fi

  if bool_true "$ENABLE_BITTORRENT_GUARD"; then
    write_bittorrent_guard
  else
    disable_guard_unit "$BITTORRENT_GUARD_SCRIPT" "$BITTORRENT_GUARD_SERVICE" "" \
      vpn_torrent_guard
    remove_bittorrent_string_runtime
  fi
}

verify_antiabuse_guards() {
  local spec="" bin="" out_chain="" fwd_chain=""
  if bool_true "$MANAGE_FIREWALL"; then
    nft list table inet remnanode_installer >/dev/null 2>&1 || die "Control/SMTP firewall table is missing."
    systemctl is-active --quiet tokervpn-port-47800-guard.timer || die "Таймер защиты порта 47800 не активен."
    "$PORT_GUARD" --check || die "Защита TCP/UDP 47800 не прошла проверку."
  fi
  if bool_true "$ENABLE_SPAMHAUS_EGRESS_GUARD"; then
    systemctl is-active --quiet remnanode-spamhaus-egress-guard.timer || die "Spamhaus refresh timer is not active."
    nft list set inet remnanode_spamhaus_egress_guard drop_v4 >/dev/null 2>&1 || die "Spamhaus IPv4 policy is missing."
    nft list set inet remnanode_spamhaus_egress_guard drop_v6 >/dev/null 2>&1 || die "Spamhaus IPv6 policy is missing."
  fi
  if bool_true "$ENABLE_OUTBOUND_SSH_GUARD"; then
    systemctl is-active --quiet remnanode-outbound-ssh-guard.service || die "Outbound SSH guard is not active."
    nft list table inet remnanode_outbound_ssh_guard >/dev/null 2>&1 || die "Outbound SSH guard table is missing."
  fi
  if bool_true "$ENABLE_DNS_REFLECTION_GUARD"; then
    systemctl is-active --quiet remnanode-dns-reflection-guard.service || die "DNS reflection guard is not active."
    nft list table inet remnanode_dns_reflection_guard >/dev/null 2>&1 || die "DNS reflection guard table is missing."
  fi
  if bool_true "$ENABLE_BITTORRENT_GUARD"; then
    systemctl is-active --quiet vpn-torrent-guard.service || die "BitTorrent guard service is not active."
    nft list table inet vpn_torrent_guard >/dev/null 2>&1 || die "BitTorrent guard table is missing."
    for spec in 'iptables VPN_BT_OUT VPN_BT_FWD' 'ip6tables VPN_BT6_OUT VPN_BT6_FWD'; do
      read -r bin out_chain fwd_chain <<<"$spec"
      if [[ "$bin" == ip6tables && -r /proc/sys/net/ipv6/conf/all/disable_ipv6 && "$(cat /proc/sys/net/ipv6/conf/all/disable_ipv6)" == 1 ]]; then
        continue
      fi
      "$bin" -w 3 -C OUTPUT -j "$out_chain" >/dev/null 2>&1 || die "BitTorrent $bin OUTPUT signatures are missing; legacy policy retained."
      "$bin" -w 3 -C FORWARD -j "$fwd_chain" >/dev/null 2>&1 || die "BitTorrent $bin FORWARD signatures are missing; legacy policy retained."
    done
  fi
  return 0
}

fetch_verified_module() {
  local name="$1" source_file="$2" expected="$3" local_source="" attempt=0
  local_source="$(dirname "${BASH_SOURCE[0]}")/bin/$name"
  if [[ -f "$local_source" && ! -L "$local_source" ]]; then
    cp "$local_source" "$source_file"
  else
    for attempt in 1 2 3; do
      if curl --proto '=https' --proto-redir '=https' --tlsv1.2 -fsSL \
          --connect-timeout 10 --max-time 40 --retry 1 --retry-max-time 60 \
          -H 'Cache-Control: no-cache, no-store' \
          "https://raw.githubusercontent.com/${INSTALLER_REPO}/${INSTALLER_REF}/bin/$name?installer=${INSTALLER_VERSION}-${attempt}-$(date +%s)" -o "$source_file" &&
         [[ "$(sha256sum "$source_file" | awk '{print $1}')" == "$expected" ]]; then
        break
      fi
      (( attempt == 3 )) && die "Не удалось получить проверенный модуль $name."
    done
  fi
  [[ "$(sha256sum "$source_file" | awk '{print $1}')" == "$expected" ]] || die "Контрольная сумма модуля $name не совпадает."
}

install_verified_python_module() (
  local name="$1" target="$2" expected="$3" source_file=""
  source_file="$(mktemp /tmp/remnanode-module.XXXXXX)"
  trap 'rm -f "$source_file"' EXIT
  fetch_verified_module "$name" "$source_file" "$expected"
  python3 - "$source_file" <<'PYMODULE'
import ast, pathlib, sys
ast.parse(pathlib.Path(sys.argv[1]).read_text(encoding='utf-8'))
PYMODULE
  install -m 0700 -o root -g root "$source_file" "$target"
)

install_port_guard() {
  bool_true "$MANAGE_FIREWALL" || return 0
  install_verified_python_module tokervpn-port-47800-guard "$PORT_GUARD" \
    '66bf2af131a1e33307ccc96000c3241617d84dd4a390c600b3bc581e53a6e936'
  cat >"$PORT_GUARD_SERVICE" <<EOF
[Unit]
Description=Reserve and filter TCP/UDP port 47800
After=nftables.service systemd-sysctl.service network-pre.target
Before=docker.service
[Service]
Type=oneshot
ExecStart=$PORT_GUARD
TimeoutStartSec=25
[Install]
WantedBy=multi-user.target
EOF
  cat >"$PORT_GUARD_TIMER" <<'EOF'
[Unit]
Description=Verify the TCP/UDP 47800 firewall policy
[Timer]
OnBootSec=30s
OnUnitActiveSec=60s
AccuracySec=5s
RandomizedDelaySec=5s
Unit=tokervpn-port-47800-guard.service
[Install]
WantedBy=timers.target
EOF
  chmod 0644 "$PORT_GUARD_SERVICE" "$PORT_GUARD_TIMER"
  systemctl daemon-reload
  systemctl enable --now tokervpn-port-47800-guard.service tokervpn-port-47800-guard.timer
}

read_monitor_site() {
  local -a lines=()
  local digest=""
  MONITOR_READY=0
  MONITOR_ADMIN_IP=""
  [[ -e "$MONITOR_SITE" || -L "$MONITOR_SITE" ]] || return 0
  require_trusted_root_file "$MONITOR_SITE"
  [[ "$(stat -c %a "$MONITOR_SITE")" == 600 && "$(stat -c %s "$MONITOR_SITE")" -le 1024 ]] ||
    die "Для настроек мониторинга требуются права 0600 и размер не больше 1024 байт."
  mapfile -t lines < "$MONITOR_SITE"
  [[ ${#lines[@]} == 3 && "$(wc -l < "$MONITOR_SITE")" -eq 3 ]] &&
    cmp -s -- "$MONITOR_SITE" <(printf '%s\n' "${lines[@]}") ||
    die "Ожидаются три строки настроек мониторинга."
  validate_domain "${lines[0]}" && [[ "${lines[0]##*.}" =~ ^[a-z]+$ ]] ||
    die "Некорректный адрес мониторинга."
  if [[ "${lines[1]}" != - ]]; then
    python3 -I -c 'import ipaddress,sys; sys.exit(not ipaddress.IPv4Address(sys.stdin.read()).is_global)' \
      < <(printf %s "${lines[1]}") 2>/dev/null || die "Некорректный IP мониторинга."
    MONITOR_ADMIN_IP="${lines[1]}"
  fi
  digest="$(printf '%s\n' '-----BEGIN PUBLIC KEY-----' "${lines[2]}" '-----END PUBLIC KEY-----' | sha256sum | awk '{print $1}')"
  [[ "$digest" == '0e2d38540c5c693a8ce4d2c5a39bafa8089c5b06d03caa309a1e4a250660cba9' ]] || die "Неверный открытый ключ мониторинга."
  if [[ -e "$SSH_PEERS_PUBLIC_KEY" || -L "$SSH_PEERS_PUBLIC_KEY" ]]; then
    require_trusted_root_file "$SSH_PEERS_PUBLIC_KEY"
    [[ "$(sha256sum "$SSH_PEERS_PUBLIC_KEY" | awk '{print $1}')" == "$digest" ]] ||
      die "Установленный ключ мониторинга не совпадает."
  fi
  MONITOR_READY=1
}

# OpenSSH may emit "port" or "Port". An explicit ListenAddress can
# override Port. Accept only numeric TCP ports, never assume port 22.
ssh_protection_ports() {
  local config="" socket=""
  config="$(LC_ALL=C sshd -T)" || {
    warn "Команда sshd -T завершилась с ошибкой. Проверьте конфигурацию SSH."
    return 1
  }
  # On socket-activated hosts systemd owns the actual listening endpoints.
  if ! socket="$(LC_ALL=C systemctl show -p ActiveState -p Listen ssh.socket 2>/dev/null)"; then
    socket=""
  fi
  if grep -qx 'ActiveState=active' <<<"$socket"; then
    config="$(awk '$1 ~ /^Listen=/ && $2 == "(Stream)" {sub(/^Listen=/, "", $1); print "ListenAddress", $1}' <<<"$socket")" || return 1
  fi
  LC_ALL=C awk '
    function add(port, kind) {
      if (port !~ /^[1-9][0-9]*$/ || length(port) > 5 || port+0 > 65535) {
        invalid=1
        return
      }
      if (!seen[kind,port]++) ports[kind]=ports[kind] (ports[kind] ? "," : "") port
    }
    tolower($1) == "port" {
      if (NF != 2) invalid=1
      else add($2, "default")
    }
    tolower($1) == "listenaddress" {
      endpoint=$2
      sub(/^.*:/, "", endpoint)
      add(endpoint, "listen")
    }
    END {
      result=ports["listen"] ? ports["listen"] : ports["default"]
      if (invalid || !result) exit 1
      print result
    }
  ' <<<"$config"
}

prepare_ssh_jail() {
  local ports="" trusted=""
  ports="$(ssh_protection_ports)" || die "Не удалось определить порты SSH для Fail2ban. Проверьте Port и ListenAddress в выводе sshd -T и параметры активного ssh.socket."
  [[ -n "$ports" ]] && validate_ports_csv "$ports" || die "Недопустимый список портов SSH для Fail2ban."
  # Panel allowlist input has already passed strict IP/CIDR validation.
  trusted="$(printf '%s\n' "$PANEL_IPS" | tr ',' ' ')"
  if [[ -n "${SSH_CONNECTION:-}" ]]; then
    local peer="" rest=""
    read -r peer rest <<<"$SSH_CONNECTION"
    # SSH_CONNECTION may be inherited through sudo. Accept only a literal
    # address to avoid injecting Fail2ban directives into the config.
    if [[ "$peer" =~ ^[0-9A-Fa-f:.]+$ ]]; then
      trusted+=" $peer"
    fi
  fi
  install -d -m 0755 "$(dirname "$SSH_JAIL")"
  # Create the jail before apt, since package hooks may start Fail2ban.
  # Retain a previously installed jail and its operator-defined exemptions.
  if [[ ! -e "$SSH_JAIL" ]]; then
    cat >"$SSH_JAIL" <<EOF
[sshd]
enabled = true
backend = systemd
port = $ports
findtime = 600
maxretry = 5
bantime = 3600
ignoreip = 127.0.0.1/8 ::1 $trusted${MONITOR_ADMIN_IP:+ $MONITOR_ADMIN_IP}
banaction = iptables-multiport
EOF
    chmod 0644 "$SSH_JAIL"
    log "Fail2ban для SSH настроен на TCP-порты $ports."
  fi
}

configure_ssh_protection() {
  command -v sshd >/dev/null 2>&1 || return 0
  prepare_ssh_jail
  apt_retry install -y --no-install-recommends fail2ban python3-systemd
  fail2ban-client -t
  systemctl enable --now fail2ban.service
  # With Type=simple systemd can report success before Fail2ban binds its socket.
  local deadline=$((SECONDS + 20))
  until timeout 2s fail2ban-client ping >/dev/null 2>&1; do
    (( SECONDS < deadline )) || die "Fail2ban не открыл управляющий сокет. Смотрите journalctl -u fail2ban.service."
    sleep 1
  done
  fail2ban-client reload
}

verify_ssh_protection() {
  command -v sshd >/dev/null 2>&1 || return 0
  fail2ban-client status sshd >/dev/null || die "Fail2ban не запустил защиту SSH."
}

disable_unused_sctp() {
  if [[ -d /sys/module/sctp ]]; then
    warn "SCTP уже загружен. Проверьте его использование перед отключением."
    return 0
  fi
  if [[ ! -e "$SCTP_CONF" ]]; then
    printf '%s\n' '# Managed by RemnaNode installer.' 'install sctp /bin/false' 'blacklist sctp' >"$SCTP_CONF"
    chmod 0644 "$SCTP_CONF"
  fi
  [[ "$(modprobe -n -v sctp)" == *'/bin/false'* ]] || die "Не подтверждён запрет автозагрузки SCTP."
}

PULL_MODULE_SHA256="49e86d1ae4aa24df2969018e52e85a5bdb5919a065aa96253c8931d22505a2ea"
NETWORK_MODULE_SHA256="eb6a1f99642ce06de8a6a187e105377f64148ce491551062acb46a71ea0127d6"
select_monitor_panel() {
  local panel=""
  MONITOR_AUTO_PANEL=""
  [[ "$STANDARD_INSTALL" == 1 && ! -e /etc/monitor-ssh-peers/master-mode ]] || return 0
  if [[ "$MONITOR_READY" != 1 && -s "$SSH_PEERS_TOKEN" && -e "$SSH_PEERS_PULL_SCRIPT" ]]; then
    grep -q '^def install_auto(panel):' "$SSH_PEERS_PULL_SCRIPT" || return 0
  fi
  # Ambiguous sources and networks cannot select a discovery endpoint.
  for panel in $PANEL_IPS; do
    [[ "$panel" =~ ^[0-9.]+$ ]] || continue
    if [[ -n "$MONITOR_AUTO_PANEL" ]]; then MONITOR_AUTO_PANEL=""; return 0; fi
    if python3 -I -c 'import ipaddress,sys; a=ipaddress.IPv4Address(sys.argv[1]); sys.exit(not a.is_global or a.is_multicast)' "$panel" 2>/dev/null; then
      MONITOR_AUTO_PANEL="$panel"
    fi
  done
}

activate_monitor_sync() {
  [[ -n "$MONITOR_AUTO_PANEL" ]] || return 0
  "$SSH_PEERS_PULL_SCRIPT" install-auto "$MONITOR_AUTO_PANEL"
  systemctl is-enabled --quiet remnanode-ssh-peers-pull.timer
  systemctl is-active --quiet remnanode-ssh-peers-pull.timer
  if timeout 245 systemctl start remnanode-ssh-peers-pull.service; then
    log "Мониторинг подтвердил применение подписанного списка SSH."
  else
    warn "Мониторинг пока не подтвердил список SSH. Повторные запросы включены, текущие ограничения сохранены."
  fi
}

install_ssh_peers_pull_module() {
  select_monitor_panel
  install_verified_python_module monitor_peer_networks.py "$SSH_PEERS_NETWORKS_SCRIPT" "$NETWORK_MODULE_SHA256"
  install_verified_python_module remnanode-ssh-peers "$SSH_PEERS_SCRIPT" 'df8ecdf40758914fe220f443f784fdce0fc4a2a1d9fc1c143a1d931ac0246fc7'
  # Never replace a provisioned agent with an unconfigured one.
  if [[ -n "$MONITOR_AUTO_PANEL" || "$MONITOR_READY" == 1 || ! -e "$SSH_PEERS_PULL_SCRIPT" ]]; then
    install_verified_python_module remnanode-ssh-peers-pull "$SSH_PEERS_PULL_SCRIPT" "$PULL_MODULE_SHA256"
  fi
  # Rebuild hooks/exemptions immediately after guard replacement. The current
  # signed generation may already be applied, so a timer tick alone is insufficient.
  if [[ -f "$SSH_PEERS_FILE" ]]; then
    require_trusted_root_file "$SSH_PEERS_FILE"
    "$SSH_PEERS_SCRIPT" install-hooks
    log "Сохраненный список разрешенных SSH-IP восстановлен."
  fi
  [[ -z "$MONITOR_AUTO_PANEL" ]] || return 0
  if [[ "$MONITOR_READY" != 1 ]]; then
    warn "Нет локальных настроек мониторинга. Действующий агент и разрешения сохранены. Для новой ноды передайте файл настроек и выполните remnanode-ssh-peers-pull activate."
    return 0
  fi
  log "Подключаю мониторинг по HTTPS с проверкой сертификата ноды."
  if printf '%s' "$SECRET_VALUE" | timeout 120 "$SSH_PEERS_PULL_SCRIPT" enroll; then
    log "Мониторинг подтвердил регистрацию этой ноды по её сертификату."
  else
    warn "Не удалось подключиться к мониторингу. Нода должна быть в его опубликованном списке; сохраненные токен и IP не удалены."
  fi
  if [[ -s "$SSH_PEERS_TOKEN" && -s "$SSH_PEERS_NODE_IP" ]]; then
    "$SSH_PEERS_PULL_SCRIPT" install-hooks
    if timeout 180 "$SSH_PEERS_PULL_SCRIPT" sync; then
      log "Подписанный список разрешенных IP получен и применен."
    else
      warn "Мониторинг временно недоступен или список еще не опубликован. Получатель повторит запрос; действующие разрешения сохранены."
    fi
  else
    log "HTTPS-получатель списка IP установлен; ожидание индивидуального токена ноды."
  fi
}

check_xhttp_port_conflicts() {
  local line=""
  command -v ss >/dev/null 2>&1 || return 0
  line="$(ss -H -ltnp '( sport = :443 )' 2>/dev/null | first_line || true)"
  if [[ -n "$line" && "$line" != *nginx* ]]; then
    die "TCP/443 уже занят не Nginx: $line"
  fi
  line="$(ss -H -ltnp '( sport = :80 )' 2>/dev/null | first_line || true)"
  if [[ -n "$line" && "$line" != *nginx* ]]; then
    die "TCP/80 уже занят не Nginx, Certbot webroot невозможен: $line"
  fi
}

hysteria_listener_line() {
  ss -H -lunp "( sport = :$HYSTERIA_PORT )" 2>/dev/null | first_line || true
}

hysteria_listener_is_expected() {
  local line="${1:-}"
  [[ "$line" == *xray* || "$line" == *rw-core* || "$line" == *remnanode* ]]
}

check_hysteria_port_conflicts() {
  local line=""
  bool_true "$EXPECT_HYSTERIA" || return 0
  command -v ss >/dev/null 2>&1 || return 0
  line="$(hysteria_listener_line)"
  [[ -n "$line" ]] || return 0
  if [[ "$line" == *users:* ]] && ! hysteria_listener_is_expected "$line"; then
    die "UDP/$HYSTERIA_PORT уже занят не RemnaNode/Xray: $line"
  fi
}

tune_nginx_capacity() {
  local mem_mb=""
  local target=4096
  local current=""
  local tmp_dropin=""

  mem_mb="$(awk '/MemTotal/ {print int($2/1024)}' /proc/meminfo)"
  (( mem_mb >= 4096 )) && target=16384 || true
  (( mem_mb >= 1536 && mem_mb < 4096 )) && target=8192 || true

  current="$(awk '$1 == "worker_connections" {gsub(/;/, "", $2); print $2; exit}' /etc/nginx/nginx.conf 2>/dev/null || true)"
  if [[ "$current" =~ ^[0-9]+$ ]] && (( current < target )); then
    sed -E -i "0,/^[[:space:]]*worker_connections[[:space:]]+[0-9]+;/s//        worker_connections $target;/" /etc/nginx/nginx.conf
    NGINX_RESTART_REQUIRED=1
  elif [[ ! "$current" =~ ^[0-9]+$ ]]; then
    warn "Не нашёл стандартный worker_connections в nginx.conf; глобальный Nginx не переписываю."
  fi

  install -d -m 0755 "$(dirname "$NGINX_CAPACITY_DROPIN")"
  tmp_dropin="$(mktemp)"
  cat >"$tmp_dropin" <<'EOF'
[Service]
LimitNOFILE=262144
Restart=on-failure
RestartSec=2s
EOF
  if [[ ! -r "$NGINX_CAPACITY_DROPIN" ]] || ! cmp -s "$tmp_dropin" "$NGINX_CAPACITY_DROPIN"; then
    install -m 0644 "$tmp_dropin" "$NGINX_CAPACITY_DROPIN"
    NGINX_RESTART_REQUIRED=1
  fi
  rm -f "$tmp_dropin"
  chmod 0644 "$NGINX_CAPACITY_DROPIN"
  systemctl daemon-reload
}

nginx_version_is_fixed() {
  local release="$1" installed="$2" minimum=""
  # Minimum fixed revisions for CVE-2026-123007, from distro advisories.
  # A base nginx version alone does not identify the distro backport.
  case "$release:$installed" in
    ubuntu:jammy:*ubuntu*) minimum=1.18.0-6ubuntu14.23 ;;
    ubuntu:noble:*ubuntu*) minimum=1.24.0-2ubuntu7.20 ;;
    ubuntu:resolute:*ubuntu*) minimum=1.28.3-2ubuntu1.13 ;;
    ubuntu:stonking:*ubuntu*) minimum=1.30.4-7ubuntu1.2 ;;
    ubuntu:focal:*ubuntu*) minimum=1.18.0-0ubuntu1.7+esm5 ;;
    ubuntu:bionic:*ubuntu*) minimum=1.14.0-0ubuntu1.11+esm6 ;;
    debian:bookworm:*+deb12*) minimum=1.22.1-9+deb12u11 ;;
    debian:trixie:*+deb13*) minimum=1.26.3-3+deb13u11 ;;
    debian:sid:1.30.6-[0-9]*|debian:forky:1.30.6-[0-9]*) minimum=1.30.6-4 ;;
    *)
      # Upstream mainline 1.31.0..1.31.8 sorts after stable 1.30.7.
      if dpkg --compare-versions "$installed" ge 1.31.0; then
        minimum=1.31.9
      else
        minimum=1.30.7
      fi
      ;;
  esac
  dpkg --compare-versions "$installed" ge "$minimum"
}

ensure_fixed_nginx_package() {
  local installed="" master=""
  local ID="" VERSION_CODENAME=""
  source /etc/os-release
  installed="$(dpkg-query -W -f='${Version}' nginx)"
  nginx_version_is_fixed "$ID:$VERSION_CODENAME" "$installed" || \
    die "nginx $installed не подтверждён как исправленный для CVE-2026-123007. Проверьте доступность обновлений безопасности APT."
  [[ "$(command -v nginx)" == /usr/sbin/nginx ]] || die "В PATH найден nginx вне системного пакета."
  master="$(systemctl show nginx.service --property=MainPID --value)"
  if [[ "$master" =~ ^[1-9][0-9]*$ ]] && ! cmp -s /usr/sbin/nginx "/proc/$master/exe"; then
    NGINX_RESTART_REQUIRED=1
  fi
  log "nginx $installed содержит исправление CVE-2026-123007."
}

verify_running_nginx() {
  local pid="" worker=""
  pid="$(systemctl show nginx.service --property=MainPID --value)"
  [[ "$pid" =~ ^[1-9][0-9]*$ ]] && cmp -s /usr/sbin/nginx "/proc/$pid/exe" ||
    die "Запущенный nginx не совпадает с системным пакетом."
  local -a workers=()
  read -r -a workers <"/proc/$pid/task/$pid/children" || true
  for worker in "${workers[@]}"; do
    if ! cmp -s /usr/sbin/nginx "/proc/$worker/exe" && [[ -e "/proc/$worker/exe" ]]; then
      die "Найден процесс nginx со старым бинарным файлом."
    fi
  done
}

harden_nginx_defaults() {
  local changed="" packaged_hash="" actual_hash="" site="" ipv6_http=""
  # Recognize only the shipped global defaults. Keep custom values and site
  # config intact, including additional nginx virtual hosts on updates.
  changed="$(python3 - "$NGINX_MAIN_CONF" <<'PY'
from pathlib import Path
import re
import sys

path = Path(sys.argv[1])
before = path.read_text()
after = re.sub(r'(?m)^([ \t]*)ssl_protocols\s+TLSv1 TLSv1\.1 TLSv1\.2 TLSv1\.3;',
               r'\1ssl_protocols TLSv1.2 TLSv1.3;', before, count=1)
after = re.sub(r'(?m)^([ \t]*)ssl_prefer_server_ciphers\s+on;',
               r'\1ssl_prefer_server_ciphers off;', after, count=1)
if not re.search(r'(?m)^[ \t]*server_tokens\s+', after):
    after = re.sub(r'(?m)^([ \t]*)#[ \t]*server_tokens off;',
                   r'\1server_tokens off;', after, count=1)
if after != before:
    path.write_text(after)
    print('changed')
PY
)"
  [[ "$changed" != changed ]] || NGINX_CONFIG_CHANGED=1
  [[ -f "$NGINX_DEFAULT_SITE" ]] || return 0
  if ! grep -Fxq '# Managed by RemnaNode installer (default HTTP site).' "$NGINX_DEFAULT_SITE"; then
    packaged_hash="$(dpkg-query -W -f='${Conffiles}\n' nginx-common |
      awk '$1 == "/etc/nginx/sites-available/default" {print $2}')"
    actual_hash="$(md5sum "$NGINX_DEFAULT_SITE" | awk '{print $1}')"
    [[ -n "$packaged_hash" && "$packaged_hash" == "$actual_hash" ]] || return 0
  fi
  if [[ -r /proc/sys/net/ipv6/conf/all/disable_ipv6 ]] &&
     [[ "$(cat /proc/sys/net/ipv6/conf/all/disable_ipv6)" == 0 ]]; then
    ipv6_http="    listen [::]:80 default_server;"
  fi
  site="$(mktemp)"
  cat >"$site" <<EOF
# Managed by RemnaNode installer (default HTTP site).
server {
    listen 80 default_server;
$ipv6_http
    server_name _;
    server_tokens off;
    location ^~ /.well-known/acme-challenge/ {
        root $NGINX_ACME_ROOT;
        default_type text/plain;
        auth_basic off;
        allow all;
        try_files \$uri =404;
    }
    location / {
        return 301 https://$XHTTP_DOMAIN\$request_uri;
    }
}
EOF
  if ! cmp -s "$site" "$NGINX_DEFAULT_SITE"; then
    install -m 0644 "$site" "$NGINX_DEFAULT_SITE"
    NGINX_CONFIG_CHANGED=1
  fi
  rm -f "$site"
}

ensure_nginx_hash_tuning() {
  install -d -m 0755 /etc/nginx/conf.d
  cat >/etc/nginx/conf.d/00-remnanode-hash-tuning.conf <<'EOF'
# Managed by RemnaNode installer.
# Protect the first nginx -t bootstrap pass on images where the default
# server_names hash is too small for the loaded vhost set.
server_names_hash_bucket_size 128;
server_names_hash_max_size 4096;
EOF
}

select_nginx_include_target() {
  local sites_probe="/etc/nginx/sites-enabled/zz-remnanode-include-probe-$$.conf"
  local confd_probe="/etc/nginx/conf.d/zz-remnanode-include-probe-$$.conf"
  local dump=""
  local conflicts=0

  install -d -m 0755 /etc/nginx/sites-available /etc/nginx/sites-enabled /etc/nginx/conf.d
  # Remove only installer-owned enabled entries while probing the real include
  # topology. The running Nginx master keeps serving its already loaded config.
  rm -f "$NGINX_SITES_ENABLED_SITE" "$NGINX_CONF_D_SITE" \
    "$NGINX_SITES_ENABLED_BOOTSTRAP" "$NGINX_CONF_D_BOOTSTRAP"
  printf '%s\n' '# REMNANODE_INCLUDE_PROBE_SITES' >"$sites_probe"
  printf '%s\n' '# REMNANODE_INCLUDE_PROBE_CONFD' >"$confd_probe"
  if ! dump="$(nginx -T 2>&1)"; then
    rm -f "$sites_probe" "$confd_probe"
    die "Существующая Nginx configuration повреждена вне installer; исправьте nginx -T перед xHTTP setup."
  fi
  rm -f "$sites_probe" "$confd_probe"

  if grep -Fq '# REMNANODE_INCLUDE_PROBE_SITES' <<<"$dump"; then
    NGINX_SITE_ENABLED="$NGINX_SITES_ENABLED_SITE"
    NGINX_BOOTSTRAP_ENABLED="$NGINX_SITES_ENABLED_BOOTSTRAP"
  elif grep -Fq '# REMNANODE_INCLUDE_PROBE_CONFD' <<<"$dump"; then
    NGINX_SITE_ENABLED="$NGINX_CONF_D_SITE"
    NGINX_BOOTSTRAP_ENABLED="$NGINX_CONF_D_BOOTSTRAP"
  else
    die "Nginx не загружает ни sites-enabled, ни conf.d; безопасно подключить xHTTP vhost невозможно."
  fi

  conflicts="$(awk -v domain="$XHTTP_DOMAIN" '
    $1 == "server_name" {
      for (i = 2; i <= NF; i++) {
        name = $i
        gsub(/;/, "", name)
        if (name == domain) count++
      }
    }
    END { print count + 0 }
  ' <<<"$dump")"
  (( conflicts == 0 )) || \
    die "Другой Nginx vhost уже использует этот домен. Удалите конфликт перед установкой xHTTP."
}

prepare_public_web_parent() {
  # GNU install can create intermediate parents under the caller's umask.
  # Create /var/www explicitly before either public child (installer umask=027).
  # Never chmod an existing shared parent or follow its symlink implicitly.
  local web_parent="$(dirname "$COVER_ROOT")"
  [[ ! -L "$web_parent" ]] || die "Public web parent не должен быть symlink: $web_parent"
  if [[ ! -e "$web_parent" ]]; then
    install -d -m 0755 "$web_parent"
  fi
  [[ -d "$web_parent" ]] || die "Public web parent не является каталогом: $web_parent"
}

restore_web_permissions() {
  local snapshot="$1" path="" section="" filtered="" rc=0
  command -v setfacl >/dev/null 2>&1 || return 1
  filtered="$(mktemp /tmp/remnanode-acl-restore.XXXXXX)"
  # Files created during a failed install may already have been removed by
  # rollback. Restore only still-existing entries, never recreate those files.
  if ! python3 - "$snapshot" "$filtered" <<'PY'
import os, pathlib, sys
source, target = map(pathlib.Path, sys.argv[1:])
sections = source.read_text().split('\n\n')
with target.open('w') as out:
    for section in sections:
        names = [line[8:] for line in section.splitlines() if line.startswith('# file: ')]
        if len(names) == 1 and os.path.lexists(names[0]):
            if os.path.islink(names[0]):
                raise SystemExit('Refusing ACL restore through symlink')
            out.write(section + '\n\n')
PY
  then
    rm -f -- "$filtered"
    return 1
  fi
  if [[ -s "$filtered" ]]; then
    setfacl --restore="$filtered" || rc=$?
  fi
  rm -f -- "$filtered"
  return "$rc"
}

nginx_worker_can_access() {
  # Ubuntu's Rust coreutils test -x can ignore a named-user ACL. Check actual
  # filesystem operations as the worker, not mode bits or root's access.
  runuser -u "$1" -- python3 - "$2" "$3" <<'PY'
import os, sys
try:
    if sys.argv[1] == 'x':
        os.chdir(sys.argv[2])
    elif sys.argv[1] == 'r':
        fd = os.open(sys.argv[2], os.O_RDONLY | os.O_NOFOLLOW)
        os.close(fd)
    else:
        raise ValueError('unsupported permission')
except (OSError, ValueError):
    raise SystemExit(1)
PY
}

ensure_nginx_public_access() {
  local worker="" path="" need="" mask="" acl="" snapshot=""
  local -a paths=() needs=() denied=() denied_needs=()
  worker="$(nginx -T 2>&1 | awk '!found && $1 == "user" {gsub(/;/, "", $2); print $2; found=1}')"
  [[ "$worker" =~ ^[a-zA-Z_][a-zA-Z0-9_-]*$ ]] && id "$worker" >/dev/null 2>&1 || \
    die "Не удалось определить безопасного пользователя Nginx для проверки webroot."
  for path in /var "$(dirname "$COVER_ROOT")" "$COVER_ROOT" "$NGINX_ACME_ROOT" \
    "$NGINX_ACME_ROOT/.well-known" "$NGINX_ACME_ROOT/.well-known/acme-challenge"; do
    [[ -d "$path" && ! -L "$path" ]] || die "Небезопасный или отсутствующий public web directory: $path"
    paths+=("$path"); needs+=(x)
  done
  for path in "$COVER_ROOT/index.html" "$COVER_ROOT/404.html"; do
    [[ -f "$path" && ! -L "$path" ]] || die "Небезопасный public cover file: $path"
    paths+=("$path"); needs+=(r)
  done
  local i=0
  for ((i=0; i<${#paths[@]}; i++)); do
    if ! nginx_worker_can_access "$worker" "${needs[i]}" "${paths[i]}"; then
      denied+=("${paths[i]}"); denied_needs+=("${needs[i]}")
    fi
  done
  (( ${#denied[@]} > 0 )) || return 0
  command -v getfacl >/dev/null 2>&1 && command -v setfacl >/dev/null 2>&1 || \
    apt_retry install -y --no-install-recommends acl
  [[ -d "$BACKUP_DIR" && -f "$BACKUP_DIR/SHA256SUMS" ]] || die "Нет backup для изменения доступа Nginx."
  snapshot="$BACKUP_DIR/web-permissions.acl"
  [[ ! -e "$snapshot" ]] || die "ACL snapshot уже существует; повторная мутация в одном запуске запрещена."
  getfacl -p -- "${paths[@]}" >"$snapshot"
  chmod 0600 "$snapshot"
  (cd "$BACKUP_DIR" && sha256sum web-permissions.acl >>SHA256SUMS)
  for ((i=0; i<${#denied[@]}; i++)); do
    path="${denied[i]}"; need="${denied_needs[i]}"
    nginx_worker_can_access "$worker" "$need" "$path" && continue
    # Only grant the web worker minimum access. Never recursively chmod a
    # shared root, and never widen an existing ACL mask for other principals.
    acl="$(getfacl -cp -- "$path")"
    mask="$(sed -n 's/^mask:://p' <<<"$acl")"
    if [[ -n "$mask" && "$mask" != *"$need"* ]]; then
      die "Существующий ACL mask запрещает $need на $path. Автоматически расширять чужие ACL небезопасно."
    fi
    if [[ -n "$mask" ]]; then
      setfacl -n -m "u:$worker:$( [[ "$need" == x ]] && printf '%s' '--x' || printf '%s' 'r--' )" "$path"
    else
      setfacl -m "u:$worker:$( [[ "$need" == x ]] && printf '%s' '--x' || printf '%s' 'r--' )" "$path"
    fi
    log "Nginx: добавлен только доступ $need для $worker к $path (исходные ACL сохранены)."
  done
  for ((i=0; i<${#paths[@]}; i++)); do
    nginx_worker_can_access "$worker" "${needs[i]}" "${paths[i]}" || \
      die "Nginx всё ещё не имеет доступа к ${paths[i]}; запрос сертификата отменён."
  done
}

verify_acme_http_path() (
  # Subshell traps cannot replace the installer's rollback traps.
  local probe="" body="" token="" code="" attempt=1
  probe="$(mktemp "$NGINX_ACME_ROOT/.well-known/acme-challenge/rwnode-preflight.XXXXXX")"
  body="$(mktemp /tmp/remnanode-acme-body.XXXXXX)"
  trap 'rm -f -- "$probe" "$body"' EXIT
  token="$(openssl rand -hex 24)"
  printf '%s' "$token" >"$probe"
  chmod 0644 "$probe"
  while (( attempt <= 3 )); do
    code="$(curl --noproxy '*' --proto '=http' -s --connect-timeout 5 --max-time 10 \
      --resolve "$XHTTP_DOMAIN:80:127.0.0.1" -o "$body" -w '%{http_code}' \
      "http://$XHTTP_DOMAIN/.well-known/acme-challenge/$(basename "$probe")")" || code=000
    if [[ "$code" == 200 ]] && [[ "$(cat "$body")" == "$token" ]]; then
      log "ACME preflight: Nginx отдаёт проверочный файл HTTP 200 с правильным содержимым."
      [[ "${1:-}" != local-only ]] || return 0
      # The public path can legitimately be unavailable from inside a NAT.
      # Diagnose it, but do not pretend an internal probe is external validation.
      code="$(curl --noproxy '*' --proto '=http' -s --connect-timeout 5 --max-time 12 \
        -o "$body" -w '%{http_code}' \
        "http://$XHTTP_DOMAIN/.well-known/acme-challenge/$(basename "$probe")")" || code=000
      if [[ "$code" == 200 ]] && [[ "$(cat "$body")" == "$token" ]]; then
        log "ACME preflight: домен также отдаёт правильный файл через публичный адрес."
      elif [[ "$code" != 000 ]]; then
        die "ACME через домен возвращает HTTP $code или чужое содержимое. Проверьте DNS/proxy; сертификат не запрашивался."
      else
        warn "Локальный файл доступен, но проверка через домен не прошла. Проверьте A/AAAA и TCP/80. Доступ извне проверит Let's Encrypt."
      fi
      return 0
    fi
    (( attempt == 3 )) && break
    sleep 1
    ((attempt++))
  done
  namei -l "$probe" >&2 || true
  die "ACME preflight: локальный HTTP $code вместо правильного файла. Запрос Let's Encrypt не отправлен; смотрите Nginx error.log."
)

write_nginx_bootstrap_site() {
  local ipv6_http=""
  if [[ -r /proc/sys/net/ipv6/conf/all/disable_ipv6 ]] && \
     [[ "$(cat /proc/sys/net/ipv6/conf/all/disable_ipv6)" == "0" ]]; then
    ipv6_http="    listen [::]:80;"
  fi
  install -d -m 0755 /etc/nginx/sites-available /etc/nginx/sites-enabled "$NGINX_ACME_ROOT"
  cat >"$NGINX_BOOTSTRAP_AVAILABLE" <<EOF
server {
    listen 80;
$ipv6_http
    server_name $XHTTP_DOMAIN;

    location ^~ /.well-known/acme-challenge/ {
        root $NGINX_ACME_ROOT;
        default_type text/plain;
        auth_basic off;
        allow all;
        try_files \$uri =404;
    }

    location / {
        return 404;
    }
}
EOF
  # A broken/expired final TLS site would make nginx -t fail before Certbot
  # can repair it. Temporarily expose only the HTTP ACME bootstrap site.
  rm -f "$NGINX_SITES_ENABLED_SITE" "$NGINX_CONF_D_SITE"
  ln -sfn "$NGINX_BOOTSTRAP_AVAILABLE" "$NGINX_BOOTSTRAP_ENABLED"
  nginx -t
  systemctl enable --now nginx
  systemctl reload nginx
}

certificate_matches_domain() {
  # Some OpenSSL versions exit 0 even for "does NOT match certificate".
  LC_ALL=C openssl x509 -in "$1" -noout -checkhost "$2" 2>/dev/null |
    grep -Fx "Hostname $2 does match certificate" >/dev/null
}

tls_pair_usable_for_domain() {
  local cert="$1"
  local key="$2"
  local domain="${3:-}"
  local cert_public=""
  local key_public=""

  [[ -r "$cert" && -r "$key" ]] || return 1
  openssl x509 -in "$cert" -checkend "$TLS_MIN_VALID_SECONDS" -noout >/dev/null 2>&1 || return 1
  openssl pkey -in "$key" -noout >/dev/null 2>&1 || return 1
  cert_public="$(openssl x509 -in "$cert" -pubkey -noout 2>/dev/null | \
    openssl pkey -pubin -outform DER 2>/dev/null | sha256sum | awk '{print $1}')" || return 1
  key_public="$(openssl pkey -in "$key" -pubout -outform DER 2>/dev/null | \
    sha256sum | awk '{print $1}')" || return 1
  [[ -n "$cert_public" && "$cert_public" == "$key_public" ]] || return 1
  [[ -z "$domain" ]] || certificate_matches_domain "$cert" "$domain"
}

find_usable_certbot_lineage() {
  local domain="$1"
  local candidate=""
  local candidate_expiry=0
  local best=""
  local best_expiry=0
  local enddate=""
  local -a candidates=()

  [[ -n "$domain" ]] || return 1
  shopt -s nullglob
  candidates=(/etc/letsencrypt/live/*)
  shopt -u nullglob
  for candidate in "${candidates[@]}"; do
    [[ -d "$candidate" ]] || continue
    [[ -r "/etc/letsencrypt/renewal/$(basename "$candidate").conf" ]] || continue
    tls_pair_usable_for_domain "$candidate/fullchain.pem" "$candidate/privkey.pem" "$domain" || continue
    enddate="$(openssl x509 -in "$candidate/fullchain.pem" -noout -enddate 2>/dev/null | cut -d= -f2-)"
    candidate_expiry="$(date -d "$enddate" +%s 2>/dev/null || printf '0')"
    [[ "$candidate_expiry" =~ ^[0-9]+$ ]] || candidate_expiry=0
    if (( candidate_expiry > best_expiry )); then
      best="$candidate"
      best_expiry="$candidate_expiry"
    fi
  done
  [[ -n "$best" ]] || return 1
  printf '%s' "$best"
}

acquire_nginx_lock() {
  [[ -z "$NGINX_LOCK_FD" ]] || return 0
  install -d -m 0755 "$(dirname "$NGINX_LOCK_FILE")"
  exec {NGINX_LOCK_FD}>"$NGINX_LOCK_FILE"
  flock -w 120 "$NGINX_LOCK_FD" || die "Не удалось получить lock для безопасного изменения Nginx."
}

release_nginx_lock() {
  [[ -n "$NGINX_LOCK_FD" ]] || return 0
  flock -u "$NGINX_LOCK_FD" >/dev/null 2>&1 || true
  exec {NGINX_LOCK_FD}>&-
  NGINX_LOCK_FD=""
}

warn_external_tls_lifecycle() {
  local cert="$1"
  local expiry="unknown"
  expiry="$(openssl x509 -in "$cert" -noout -enddate 2>/dev/null | cut -d= -f2- || true)"
  warn "TLS certificate не управляется Certbot этого installer (expires: $expiry). Настройте внешнее продление и повторный запуск installer до истечения certificate."
}

copy_tls_pair() {
  local cert="$1"
  local key="$2"
  local cert_public=""
  local key_public=""
  [[ -r "$cert" && -r "$key" ]] || die "Не найдена TLS-пара: $cert / $key"
  openssl x509 -in "$cert" -noout >/dev/null 2>&1 || die "Некорректный TLS certificate: $cert"
  openssl x509 -in "$cert" -checkend "$TLS_MIN_VALID_SECONDS" -noout >/dev/null 2>&1 || die "TLS certificate истёк или истекает менее чем через 7 суток: $cert"
  openssl pkey -in "$key" -noout >/dev/null 2>&1 || die "Некорректный TLS private key: $key"
  cert_public="$(openssl x509 -in "$cert" -pubkey -noout | openssl pkey -pubin -outform DER 2>/dev/null | sha256sum | awk '{print $1}')"
  key_public="$(openssl pkey -in "$key" -pubout -outform DER 2>/dev/null | sha256sum | awk '{print $1}')"
  [[ -n "$cert_public" && "$cert_public" == "$key_public" ]] || die "TLS certificate и private key не образуют пару."
  if [[ -n "$XHTTP_DOMAIN" ]]; then
    certificate_matches_domain "$cert" "$XHTTP_DOMAIN" || \
      die "TLS certificate не подходит указанному домену."
  fi

  if [[ ! -r "$TLS_DIR/fullchain.pem" || ! -r "$TLS_DIR/privkey.pem" ]] || \
     ! cmp -s "$cert" "$TLS_DIR/fullchain.pem" || ! cmp -s "$key" "$TLS_DIR/privkey.pem"; then
    install -m 0644 "$cert" "$TLS_DIR/fullchain.pem.new"
    install -m 0600 "$key" "$TLS_DIR/privkey.pem.new"
    mv -f "$TLS_DIR/fullchain.pem.new" "$TLS_DIR/fullchain.pem"
    mv -f "$TLS_DIR/privkey.pem.new" "$TLS_DIR/privkey.pem"
    TLS_CHANGED=1
  fi
  chmod 0644 "$TLS_DIR/fullchain.pem"
  chmod 0600 "$TLS_DIR/privkey.pem"
  # Keep compatibility with existing profile variants without exposing the
  # host Let's Encrypt tree inside the container.
  if [[ "$(readlink "$TLS_DIR/cert.pem" 2>/dev/null || true)" != "fullchain.pem" || \
        "$(readlink "$TLS_DIR/cert.key" 2>/dev/null || true)" != "privkey.pem" ]]; then
    TLS_CHANGED=1
  fi
  ln -sfnT fullchain.pem "$TLS_DIR/cert.pem"
  ln -sfnT privkey.pem "$TLS_DIR/cert.key"
}

acme_http_target_mismatch() {
  # Only stop retries after an external connection failure. The first
  # validation must still work for reverse proxies and NAT without hairpin.
  grep -Eiq '^[[:space:]]*Type:[[:space:]]+connection[[:space:]]*$' "$1" || return 1
  grep -Eiq 'Fetching http://' "$1" || return 1
  timeout 8s python3 -I - "$XHTTP_DOMAIN" "$1" 2>/dev/null <<'PY_TARGET'
import ipaddress
import json
import re
import socket
import subprocess
import sys

def mismatch(domain, path):
    with open(path, encoding="utf-8", errors="replace") as log:
        detail = re.search(
            r"(?im)^\s*Detail:\s+(?:During secondary validation:\s+)?"
            r"\[?([0-9a-f:.]+)\]?:\s+Fetching http://" + re.escape(domain)
            + r"(:80)?/\.well-known/acme-challenge/", log.read())
    if not detail:
        return False
    failed = ipaddress.ip_address(detail[1])
    dns = {ipaddress.ip_address(item[4][0]) for item in
           socket.getaddrinfo(domain, 80, type=socket.SOCK_STREAM)}
    if failed not in dns:
        return False  # Already changed, allow the next attempt.
    interfaces = json.loads(subprocess.check_output(
        ["ip", "-j", "address", "show", "scope", "global"], timeout=3))
    local = {ipaddress.ip_address(addr["local"]) for interface in interfaces
             for addr in interface["addr_info"]}
    return dns.isdisjoint(local) and any(
        ip.version == failed.version and ip.is_global and not ip.is_multicast
        for ip in local)

sys.exit(0 if mismatch(sys.argv[1], sys.argv[2]) else 1)
PY_TARGET
}

acme_failure_kind() {
  local output="$1" rc="$2"
  # Inspect this Certbot invocation only. A timeout must not override a
  # recorded rejection, bad challenge, certificate error or retry deadline.
  if grep -Eiq 'rateLimited|too many (requests|failed|certificates|new orders)|(^|[^0-9])429([^0-9]|$)|retry.after|NXDOMAIN|no valid (A|AAAA)|Invalid response|Incorrect TXT|CAA (record|problem)|:[[:space:]]*caa([ :]|$)|CERTIFICATE_VERIFY_FAILED|SSLError|accountDoesNotExist|rejectedIdentifier|invalidContact' "$output"; then
    printf stop
  elif grep -Eiq 'Error finalizing order[[:space:]]*::[[:space:]]*authorizations? for these identifiers not found' "$output"; then
    printf finalize
  elif grep -Eiq 'unauthorized|forbidden|invalid authorization|invalid credentials' "$output"; then
    printf stop
  elif grep -Eiq '^[[:space:]]*Type:[[:space:]]+connection[[:space:]]*$|Error getting validation data|SERVFAIL|urn:ietf:params:acme:error:serverInternal' "$output"; then
    printf validation
  elif (( rc == 124 )) || grep -Eiq 'ConnectionError|ReadTimeout|ConnectTimeout|ProxyError|Read timed out|Connection (reset|timed out|refused|aborted)|Network is unreachable|No route to host|Unable to connect to proxy|Temporary failure in name resolution' "$output"; then
    printf transport
  else
    printf stop
  fi
}

load_acme_proxies() {
  local line="" port=""
  ACME_PROXIES=()
  [[ -e "$ACME_PROXY_FILE" || -L "$ACME_PROXY_FILE" ]] || return 0
  require_trusted_root_file "$ACME_PROXY_FILE"
  [[ "$(stat -c '%u:%a' -- "$ACME_PROXY_FILE")" == 0:600 ]] || \
    die "Файл $ACME_PROXY_FILE должен принадлежать root и иметь права 0600."
  while IFS= read -r line || [[ -n "$line" ]]; do
    line="$(trim "$line")"
    [[ -n "$line" && "$line" != '#'* ]] || continue
    [[ "$line" =~ ^[a-zA-Z0-9][a-zA-Z0-9.-]*:([1-9][0-9]{0,4})$ ]] || \
      die "В $ACME_PROXY_FILE ожидается host:port без паролей, по одному на строку."
    port="${BASH_REMATCH[1]}"
    (( port <= 65535 && ${#ACME_PROXIES[@]} < 3 )) || \
      die "Проверьте порты и количество прокси в $ACME_PROXY_FILE. Допустимо до трёх адресов."
    ACME_PROXIES+=("http://$line")
  done <"$ACME_PROXY_FILE"
}

certbot_family_supported() {
  [[ "$(command -v certbot || true)" == /usr/bin/certbot && -x /usr/bin/python3 &&
     -z "${https_proxy:-}${HTTPS_PROXY:-}${all_proxy:-}${ALL_PROXY:-}" ]] &&
    head -n 1 /usr/bin/certbot | grep -E '^#![[:space:]]*/usr/bin/python3[[:space:]]*$' >/dev/null
}

acme_directory_ready() {
  # A GET of the public directory creates neither an account nor an order.
  curl -q "-$1" --noproxy '*' --proto '=https' -fs --connect-timeout 3 --max-time 6 \
    https://acme-v02.api.letsencrypt.org/directory | grep -F '"newOrder"' >/dev/null
}

acme_direct_family() {
  local preferred="$1" other=6
  [[ "$preferred" == 4 ]] || other=4
  if acme_directory_ready "$preferred"; then
    printf '%s' "$preferred"
  elif acme_directory_ready "$other"; then
    printf '%s' "$other"
  fi
}

run_certbot_attempt() {
  local limit="$1" proxy="$2" family="$3"
  shift 3
  if [[ -n "$proxy" ]]; then
    # Operator-owned CONNECT exit, scoped to this process. Certbot retains
    # responsibility for the TLS handshake, trust store and hostname checks.
    LC_ALL=C HTTPS_PROXY="$proxy" https_proxy="$proxy" NO_PROXY='' no_proxy='' \
      timeout --kill-after=5s "$limit" certbot "$@"
  elif [[ -n "$family" ]]; then
    # Debian/Ubuntu's packaged entry point. Change only the order of the
    # resolver's answers for the CA in this child. Keep both families, the
    # original hostname, system DNS, and the original Certbot entry point.
    LC_ALL=C timeout --kill-after=5s "$limit" /usr/bin/python3 -I -c '
import runpy, socket, sys
preferred = socket.AF_INET if sys.argv[1] == "4" else socket.AF_INET6
resolve = socket.getaddrinfo
def ordered(host, port, *args, **kwargs):
    addresses = resolve(host, port, *args, **kwargs)
    if host in ("acme-v02.api.letsencrypt.org", "acme-staging-v02.api.letsencrypt.org") and str(port) == "443":
        return sorted(addresses, key=lambda a: a[0] != preferred)
    return addresses
socket.getaddrinfo = ordered
sys.argv = sys.argv[2:]
runpy.run_path(sys.argv[0], run_name="__main__")
' "$family" /usr/bin/certbot "$@"
  else
    LC_ALL=C timeout --kill-after=5s "$limit" certbot "$@"
  fi
}

request_acme_certificate() {
  local method="$1" limit="$2" attempt=0 rc=0 delay kind="" recovered=""
  local output="$BACKUP_DIR/certbot-$method.log" hint="" proxy="" family="" route=0 preferred=4
  local -a ACME_PROXIES=()
  shift 2
  CERTBOT_LINEAGE_DIR=""
  # Never route a DNS provider's API calls through an HTTP-01 exit.
  if [[ "$method" == http01 ]]; then
    load_acme_proxies
  fi
  install -m 0600 /dev/null "$output"
  for delay in 0 15 45 90; do
    ((attempt+=1))
    if (( delay > 0 )); then
      warn "Временный сбой ACME ($kind). Следующая попытка $attempt/4 через $delay с."
      sleep "$delay"
      recovered="$(find_usable_certbot_lineage "$XHTTP_DOMAIN" || true)"
      if [[ -n "$recovered" ]]; then
        CERTBOT_LINEAGE_DIR="$recovered"
        log "Найден выпущенный сертификат. Повторный заказ не требуется."
        return 0
      fi
      if [[ "$method" == http01 ]]; then
        verify_acme_http_path
      fi
      if [[ "$kind" == transport ]]; then
        ((route+=1))
        proxy="${ACME_PROXIES[route-1]:-}"
        if [[ -n "$proxy" ]]; then
          log "ACME использует резервный прокси №$route."
        elif [[ "$family" == 4 ]]; then
          preferred=6
        else
          preferred=4
        fi
      fi
    fi
    if [[ -z "$proxy" ]] && certbot_family_supported; then
      family="$(acme_direct_family "$preferred")"
      if [[ -n "$family" ]]; then
        log "API Let’s Encrypt ответил по IPv$family. Использую этот маршрут первым."
      fi
    fi
    if run_certbot_attempt "$limit" "$proxy" "$family" "$@" </dev/null >"$output" 2>&1; then
      log "Certbot завершил запрос $method с попытки $attempt/4."
      return 0
    else
      rc=$?
    fi
    # Logs can contain proxy or DNS provider details. Keep them root-only.
    install -m 0600 "$output" "$BACKUP_DIR/certbot-$method.attempt-$attempt.log"
    kind="$(acme_failure_kind "$output" "$rc")"
    if [[ "$method" == http01 && "$kind" == validation ]] && acme_http_target_mismatch "$output"; then
      kind=target_mismatch
      break
    fi
    if [[ "$kind" == stop ]] || (( attempt == 4 )); then
      break
    fi
  done
  case "$kind" in
    target_mismatch) hint="Центр сертификации не смог подключиться. Адрес из DNS не совпадает с адресами ноды. Проверьте A/AAAA и TCP/80, а при наличии прокси проверьте передачу HTTP-01. Повторы остановлены." ;;
    finalize) hint="Центр сертификации не нашёл авторизацию при завершении заказа." ;;
    transport) hint="Проверьте исходящий HTTPS к API центра сертификации." ;;
    validation)
      if [[ "$method" == http01 ]]; then
        hint="Проверьте A/AAAA и доступ извне на TCP/80 к /.well-known/acme-challenge/."
      else
        hint="Проверьте доступность TXT-записи DNS-01."
      fi ;;
    *) hint="Проверьте ответ Certbot и ограничения выпуска перед повторным запуском." ;;
  esac
  die "TLS для указанного домена не выпущен. $hint Журнал Certbot: $output. Для установки без новой сборки используйте install --resume-tls."
}

request_letsencrypt_certificate() {
  request_acme_certificate http01 110s "$@"
}

request_dns_certificate() {
  require_trusted_root_file "$CERTBOT_DNS_CREDENTIALS"
  [[ "$(stat -c '%u:%a' -- "$CERTBOT_DNS_CREDENTIALS")" == 0:600 ]] || \
    die "Файл $CERTBOT_DNS_CREDENTIALS должен принадлежать root и иметь права 0600."
  grep -Eq '^[[:space:]]*dns_cloudflare_api_token[[:space:]]*=[[:space:]]*[^[:space:]#]' "$CERTBOT_DNS_CREDENTIALS" && \
    ! grep -Eq '^[[:space:]]*dns_cloudflare_(email|api_key)[[:space:]]*=' "$CERTBOT_DNS_CREDENTIALS" || \
    die "В $CERTBOT_DNS_CREDENTIALS нужен ограниченный Cloudflare API Token."
  apt_retry install -y --no-install-recommends python3-certbot-dns-cloudflare
  request_acme_certificate dns01 180s "$@" --dns-cloudflare \
    --dns-cloudflare-credentials "$CERTBOT_DNS_CREDENTIALS" \
    --dns-cloudflare-propagation-seconds 60
  log "Let's Encrypt: сертификат для указанного домена выпущен через DNS-01."
}

obtain_or_copy_certificate() {
  local le_dir=""
  local -a email_args=()
  local -a renewal_args=(--keep-until-expiring)
  local -a certbot_args=()

  if [[ -n "$TLS_CERT_FILE" || -n "$TLS_KEY_FILE" ]]; then
    [[ -n "$TLS_CERT_FILE" && -n "$TLS_KEY_FILE" ]] || die "Нужно задать и TLS_CERT_FILE, и TLS_KEY_FILE."
    copy_tls_pair "$TLS_CERT_FILE" "$TLS_KEY_FILE"
    CERTBOT_MANAGED=0
    CERTBOT_LINEAGE_DIR=""
    warn_external_tls_lifecycle "$TLS_DIR/fullchain.pem"
    return 0
  fi

  le_dir="$(find_usable_certbot_lineage "$XHTTP_DOMAIN" || true)"
  if [[ -n "$le_dir" ]]; then
    copy_tls_pair "$le_dir/fullchain.pem" "$le_dir/privkey.pem"
    CERTBOT_MANAGED=1
    CERTBOT_LINEAGE_DIR="$le_dir"
    return 0
  fi

  if tls_pair_usable_for_domain "$TLS_DIR/fullchain.pem" "$TLS_DIR/privkey.pem" "$XHTTP_DOMAIN"; then
    warn "Найдена рабочая TLS-пара без Certbot lineage; выпускаю управляемый certificate, чтобы нода не отвалилась после её истечения."
  fi

  if [[ -n "$LETSENCRYPT_EMAIL" ]]; then
    email_args=(--email "$LETSENCRYPT_EMAIL")
  else
    email_args=(--register-unsafely-without-email)
  fi

  if [[ -d "/etc/letsencrypt/live/$XHTTP_DOMAIN" ]]; then
    renewal_args=(--force-renewal)
  fi
  log "Получаю Let's Encrypt certificate для указанного домена"
  certbot_args=(certonly -d "$XHTTP_DOMAIN" \
    --cert-name "$XHTTP_DOMAIN" --non-interactive --agree-tos \
    --key-type ecdsa --elliptic-curve secp256r1 \
    "${renewal_args[@]}" "${email_args[@]}")
  if [[ -e "$CERTBOT_DNS_CREDENTIALS" || -L "$CERTBOT_DNS_CREDENTIALS" ]]; then
    request_dns_certificate "${certbot_args[@]}"
  else
    verify_acme_http_path
    request_letsencrypt_certificate "${certbot_args[@]}" --webroot -w "$NGINX_ACME_ROOT"
  fi
  le_dir="${CERTBOT_LINEAGE_DIR:-/etc/letsencrypt/live/$XHTTP_DOMAIN}"
  tls_pair_usable_for_domain "$le_dir/fullchain.pem" "$le_dir/privkey.pem" "$XHTTP_DOMAIN" || \
    die "Certbot завершился, но не создал пригодный certificate для указанного домена."
  copy_tls_pair "$le_dir/fullchain.pem" "$le_dir/privkey.pem"
  CERTBOT_MANAGED=1
  CERTBOT_LINEAGE_DIR="$le_dir"
}

write_cert_deploy_hook() {
  [[ "$CERTBOT_LINEAGE_DIR" == /etc/letsencrypt/live/* ]] || \
    die "Не определён безопасный Certbot lineage для deploy hook."
  install -d -m 0755 "$(dirname "$CERT_DEPLOY_HOOK")"
  cat >"$CERT_DEPLOY_HOOK" <<EOF
#!/usr/bin/env bash
set -Eeuo pipefail
DOMAIN="$XHTTP_DOMAIN"
SRC="$CERTBOT_LINEAGE_DIR"
DST="$TLS_DIR"
LOCK_FILE="$NGINX_LOCK_FILE"
replaced=0
tmp_cert="\$DST/.fullchain.pem.new.\$\$"
tmp_key="\$DST/.privkey.pem.new.\$\$"
old_cert="\$DST/.fullchain.pem.old.\$\$"
old_key="\$DST/.privkey.pem.old.\$\$"
cleanup() { rm -f "\$tmp_cert" "\$tmp_key" "\$old_cert" "\$old_key"; }
trap cleanup EXIT

exec 9>"\$LOCK_FILE"
flock -w 120 9

if [[ -n "\${RENEWED_DOMAINS:-}" && " \${RENEWED_DOMAINS} " != *" \$DOMAIN "* ]]; then
  exit 0
fi
if [[ -n "\${RENEWED_LINEAGE:-}" ]]; then
  SRC="\$RENEWED_LINEAGE"
fi
[[ "\$SRC" == /etc/letsencrypt/live/* ]]

openssl x509 -in "\$SRC/fullchain.pem" -checkend $TLS_MIN_VALID_SECONDS -noout >/dev/null
LC_ALL=C openssl x509 -in "\$SRC/fullchain.pem" -checkhost "\$DOMAIN" -noout |
  grep -Fx "Hostname \$DOMAIN does match certificate" >/dev/null
openssl pkey -in "\$SRC/privkey.pem" -noout >/dev/null
cert_public="\$(openssl x509 -in "\$SRC/fullchain.pem" -pubkey -noout | openssl pkey -pubin -outform DER 2>/dev/null | sha256sum | awk '{print \$1}')"
key_public="\$(openssl pkey -in "\$SRC/privkey.pem" -pubout -outform DER 2>/dev/null | sha256sum | awk '{print \$1}')"
[[ -n "\$cert_public" && "\$cert_public" == "\$key_public" ]]

if ! cmp -s "\$SRC/fullchain.pem" "\$DST/fullchain.pem" || ! cmp -s "\$SRC/privkey.pem" "\$DST/privkey.pem"; then
  install -m 0644 "\$SRC/fullchain.pem" "\$tmp_cert"
  install -m 0600 "\$SRC/privkey.pem" "\$tmp_key"
  if [[ -r "\$DST/fullchain.pem" && -r "\$DST/privkey.pem" ]]; then
    install -m 0644 "\$DST/fullchain.pem" "\$old_cert"
    install -m 0600 "\$DST/privkey.pem" "\$old_key"
  fi
  mv -f "\$tmp_cert" "\$DST/fullchain.pem"
  mv -f "\$tmp_key" "\$DST/privkey.pem"
  replaced=1
fi
ln -sfnT fullchain.pem "\$DST/cert.pem"
ln -sfnT privkey.pem "\$DST/cert.key"

if command -v nginx >/dev/null 2>&1; then
  if ! nginx -t; then
    if [[ "\$replaced" == "1" ]]; then
      if [[ -r "\$old_cert" && -r "\$old_key" ]]; then
        mv -f "\$old_cert" "\$DST/fullchain.pem"
        mv -f "\$old_key" "\$DST/privkey.pem"
      else
        rm -f "\$DST/fullchain.pem" "\$DST/privkey.pem"
      fi
    fi
    exit 1
  fi
  systemctl reload nginx
fi

# Reload a currently running Node so Hysteria receives the renewed certificate.
# Never start a deliberately stopped container; retry only transient failures.
if docker inspect -f '{{.State.Running}}' remnanode 2>/dev/null | grep -x true >/dev/null; then
  restart_ok=0
  for attempt in 1 2 3; do
    if docker restart --time 45 remnanode >/dev/null; then
      restart_ok=1
      break
    fi
    sleep "\$((attempt * 3))"
  done
  [[ "\$restart_ok" == "1" ]]
fi
EOF
  chmod 0700 "$CERT_DEPLOY_HOOK"
}

ensure_certbot_renewal() {
  (( CERTBOT_MANAGED == 1 )) || return 0
  if systemctl list-unit-files certbot.timer --no-legend 2>/dev/null | grep . >/dev/null; then
    systemctl enable --now certbot.timer >/dev/null || \
      die "Не удалось включить certbot.timer; автоматическое продление TLS не гарантировано."
    return 0
  fi
  if [[ -r /etc/cron.d/certbot ]]; then
    log "Автопродление TLS обслуживается /etc/cron.d/certbot."
    return 0
  fi
  die "Certbot установлен без timer/cron для автоматического продления TLS."
}

nginx_https_listeners() {
  local nginx_version="$1"
  local enable_ipv6="${2:-0}"
  local http2_suffix=" http2"
  local modern_http2=0
  # http2 on appeared in Nginx 1.25.1. Preserve the legacy listen option on
  # older Debian/Ubuntu packages, but avoid its deprecation on new packages.
  if [[ -n "$nginx_version" ]] && version_ge "$nginx_version" "1.25.1"; then
    http2_suffix=""
    modern_http2=1
  fi
  printf '    listen 443 ssl%s;\n' "$http2_suffix"
  if bool_true "$enable_ipv6"; then
    printf '    listen [::]:443 ssl%s;\n' "$http2_suffix"
  fi
  if (( modern_http2 == 1 )); then
    printf '    http2 on;\n'
  fi
}

write_cover_assets() {
  # These are PUBLIC, self-contained pages; no accounts, remote assets or JS.
  # Existing custom pages in this dedicated directory are preserved.
  [[ ! -L "$COVER_ROOT" ]] || die "COVER_ROOT не должен быть symlink."
  [[ ! -L "$HYSTERIA_MASQUERADE_FILE" ]] || die "Masquerade export не должен быть symlink."
  prepare_public_web_parent
  install -d -m 0755 "$COVER_ROOT"
  install -d -m 0700 "$STATE_DIR"
  python3 - "$COVER_ROOT" "$HYSTERIA_MASQUERADE_FILE" <<'PY'
import json, os, tempfile
from pathlib import Path
import sys
root, export = Path(sys.argv[1]), Path(sys.argv[2])
page = '''<!doctype html>
<html lang="ru"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<title>Заметки о простом</title><meta name="description" content="Короткие заметки о прогулках, книгах и спокойном ритме жизни.">
<style>body{margin:0;background:#f4f1ea;color:#28332d;font:18px/1.7 Georgia,serif}main{max-width:780px;margin:auto;padding:70px 24px}header{border-bottom:1px solid #d5d7cd;padding-bottom:28px;margin-bottom:36px}small,footer{color:#657269;font:14px/1.6 sans-serif}h1{font-size:clamp(32px,7vw,54px);line-height:1.15;margin:14px 0}h2{font-size:24px}article{margin:32px 0;padding:24px;background:#fffdf8;border-radius:12px}a{color:#3e6551}footer{padding:24px 0;border-top:1px solid #d5d7cd}</style>
</head><body><main><header><small>НЕБОЛЬШОЙ ЛИЧНЫЙ ЖУРНАЛ</small><h1>Заметки о простом</h1><p>Иногда достаточно остановиться и заметить то, что обычно остаётся между делами.</p><nav><a href="#walk">Прогулки</a> · <a href="#books">Книги</a> · <a href="#home">Дом</a></nav></header>
<article id="walk"><h2>Дорога без спешки</h2><p>Привычная улица становится другой, когда идёшь чуть медленнее. Можно рассмотреть окна старых домов, услышать птиц и найти удобную скамейку под деревом.</p></article>
<article id="books"><h2>Несколько страниц вечером</h2><p>Не обязательно заканчивать книгу за неделю. Иногда одна мысль заслуживает больше времени, чем целая глава. Закладка помогает вернуться к разговору завтра.</p></article>
<article id="home"><h2>Место для паузы</h2><p>Чашка чая, открытое окно и чистый стол — простые вещи, которые помогают переключиться после насыщенного дня. Здесь собираются именно такие небольшие наблюдения.</p></article>
<footer>Заметки о простом · Личный журнал</footer></main></body></html>
'''
missing = '''<!doctype html><html lang="ru"><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>Страница не найдена</title><style>body{max-width:680px;margin:12vh auto;padding:24px;background:#f4f1ea;color:#28332d;font:20px/1.6 Georgia,serif}a{color:#3e6551}</style><h1>Страница не найдена</h1><p>Возможно, адрес изменился. Вернитесь к последним заметкам.</p><a href="/">На главную</a></html>'''
def atomic(path, content, mode):
    if path.is_symlink():
        raise SystemExit('Refusing symlink: ' + str(path))
    fd, name = tempfile.mkstemp(prefix='.cover-', dir=path.parent)
    try:
        with os.fdopen(fd, 'w', encoding='utf-8') as f:
            f.write(content)
            f.flush()
            os.fchmod(f.fileno(), mode)
            os.fsync(f.fileno())
        os.replace(name, path)
    finally:
        if os.path.exists(name):
            os.unlink(name)
for name, content in [('index.html', page), ('404.html', missing)]:
    path = root / name
    if path.is_symlink() or (path.exists() and not path.is_file()):
        raise SystemExit('Refusing non-regular cover file: ' + str(path))
    if not path.exists():
        atomic(path, content, 0o644)
    elif path.stat().st_size == 0 or path.stat().st_size > 262144:
        raise SystemExit('Existing public cover page must be nonempty and <= 256 KiB: ' + str(path))
# This object belongs ONLY in streamSettings.hysteriaSettings.masquerade.
# It is not an entire panel profile. Never overwrite the running core config.
masquerade = {'type': 'string', 'statusCode': 200,
    'content': (root / 'index.html').read_text(encoding='utf-8'),
    'headers': {'Content-Type': 'text/html; charset=utf-8',
                'Strict-Transport-Security': 'max-age=604800',
                'X-Content-Type-Options': 'nosniff'}}
atomic(export, json.dumps(masquerade, ensure_ascii=False, indent=2) + '\n', 0o600)
PY
}

write_masked_bbr_contract() {
  local password=""
  local tmp_password=""
  bool_true "$ENABLE_MASKED_BBR" || return 0
  [[ ! -L "$MASKED_BBR_PASSWORD_FILE" && ! -L "$MASKED_BBR_CONTRACT_FILE" ]] || \
    die "Masked-BBR contract/password не должны быть symlink."
  install -d -m 0700 "$STATE_DIR"

  if [[ -r "$MASKED_BBR_PASSWORD_FILE" ]]; then
    require_trusted_root_file "$MASKED_BBR_PASSWORD_FILE"
    password="$(tr -d '\r\n' <"$MASKED_BBR_PASSWORD_FILE")"
    [[ "$password" =~ ^[A-Za-z0-9_-]{43,128}$ ]] || \
      die "Сохранённый Salamander password повреждён; автоматически заменять его опасно."
  else
    password="$(openssl rand -base64 48 | tr '+/' '-_' | tr -d '=\r\n')"
    [[ "$password" =~ ^[A-Za-z0-9_-]{43,128}$ ]] || die "Не удалось создать Salamander password."
    tmp_password="$(mktemp "$STATE_DIR/.masked-bbr-password.XXXXXX")"
    printf '%s\n' "$password" >"$tmp_password"
    chmod 0600 "$tmp_password"
    mv -f "$tmp_password" "$MASKED_BBR_PASSWORD_FILE"
  fi

  python3 - "$MASKED_BBR_DOMAIN" "$HYSTERIA_MASQUERADE_FILE" \
    "$MASKED_BBR_PASSWORD_FILE" "$MASKED_BBR_CONTRACT_FILE" <<'PY'
import json, os, tempfile
from pathlib import Path
import sys

domain = sys.argv[1]
masquerade_path = Path(sys.argv[2])
password_path = Path(sys.argv[3])
output_path = Path(sys.argv[4])
masquerade = json.loads(masquerade_path.read_text(encoding='utf-8'))
password = password_path.read_text(encoding='utf-8').strip()

contract = {
    'schema': 'tokervpn-remnawave-masked-bbr/v1',
    'purpose': 'Merge only streamSettings into one existing Remnawave Hysteria inbound; preserve inbound id, tag, listen, port, users, routing, squads and all unrelated profiles.',
    'domain': domain,
    'transport': 'Hysteria 2 over UDP/443 with TLS ALPN h3, BBR and plain Salamander',
    'forbidden': ['finalmask.udp[].settings.packetSize', 'GECKO fragmentation', 'host-wide offload disabling'],
    'streamSettings': {
        'network': 'hysteria',
        'security': 'tls',
        'tlsSettings': {
            'alpn': ['h3'],
            'certificates': [{
                'certificateFile': '/etc/remnanode/tls/fullchain.pem',
                'keyFile': '/etc/remnanode/tls/privkey.pem'
            }]
        },
        'hysteriaSettings': {
            'version': 2,
            'masquerade': masquerade
        },
        'finalmask': {
            'quicParams': {
                'congestion': 'bbr',
                'disablePathMTUDiscovery': True
            },
            'udp': [{
                'type': 'salamander',
                'settings': {'password': password}
            }]
        }
    },
    'hostDefaults': {
        'address': domain,
        'port': 443,
        'securityLayer': 'TLS',
        'alpn': 'h3',
        'fingerprint': 'firefox'
    }
}

fd, name = tempfile.mkstemp(prefix='.masked-bbr-contract.', dir=output_path.parent)
try:
    with os.fdopen(fd, 'w', encoding='utf-8') as handle:
        json.dump(contract, handle, ensure_ascii=False, indent=2)
        handle.write('\n')
        handle.flush()
        os.fchmod(handle.fileno(), 0o600)
        os.fsync(handle.fileno())
    os.replace(name, output_path)
finally:
    if os.path.exists(name):
        os.unlink(name)
PY
  chmod 0600 "$MASKED_BBR_CONTRACT_FILE" "$MASKED_BBR_PASSWORD_FILE"
  log "Masked-BBR contract создан: $MASKED_BBR_CONTRACT_FILE (root only)."
}

render_nginx_xhttp_site() {
  local ipv6_http=""
  local enable_ipv6=0
  local https_listeners=""
  local grpc_socket_keepalive=""
  local nginx_version=""
  local upstream="unix:$XHTTP_SOCKET"
  [[ -z "$XHTTP_TCP_PORT" ]] || upstream="127.0.0.1:$XHTTP_TCP_PORT"
  if [[ -r /proc/sys/net/ipv6/conf/all/disable_ipv6 ]] && [[ "$(cat /proc/sys/net/ipv6/conf/all/disable_ipv6)" == "0" ]]; then
    ipv6_http="    listen [::]:80;"
    enable_ipv6=1
  fi
  nginx_version="$(nginx -v 2>&1 | sed -n 's#^nginx version: nginx/##p' | awk '{print $1}')"
  https_listeners="$(nginx_https_listeners "$nginx_version" "$enable_ipv6")"
  if [[ -n "$nginx_version" ]] && version_ge "$nginx_version" "1.15.6"; then
    grpc_socket_keepalive="        grpc_socket_keepalive on;"
  else
    warn "Nginx ${nginx_version:-unknown} не поддерживает grpc_socket_keepalive; xHTTP останется совместимым без этой необязательной директивы."
  fi

  cat <<EOF
# remnanode-installer-managed-xhttp
server {
    listen 80;
$ipv6_http
    server_name $XHTTP_DOMAIN;
    server_tokens off;

    location ^~ /.well-known/acme-challenge/ {
        root $NGINX_ACME_ROOT;
        default_type text/plain;
        auth_basic off;
        allow all;
        try_files \$uri =404;
    }

    location / {
        return 301 https://$XHTTP_DOMAIN\$request_uri;
    }
}

server {
$https_listeners
    server_name $XHTTP_DOMAIN;
    server_tokens off;
    access_log off;
    add_header Strict-Transport-Security "max-age=604800" always;
    add_header X-Content-Type-Options nosniff always;

    ssl_certificate $TLS_DIR/fullchain.pem;
    ssl_certificate_key $TLS_DIR/privkey.pem;
    ssl_protocols TLSv1.2 TLSv1.3;
    ssl_session_cache shared:REMNANODE_TLS:10m;
    ssl_session_timeout 1d;
    ssl_session_tickets off;
    client_header_timeout 5m;
    keepalive_timeout 75s;
    keepalive_requests 1000;
    reset_timedout_connection on;

    root $COVER_ROOT;
    index index.html;
    charset utf-8;
    autoindex off;
    disable_symlinks on;
    error_page 404 /404.html;

    location = /404.html { internal; }

    location ^~ $XHTTP_PATH {
        client_max_body_size 0;
        client_body_timeout 5m;
        grpc_read_timeout 315s;
        grpc_send_timeout 5m;
$grpc_socket_keepalive
        grpc_set_header Host \$host;
        grpc_set_header X-Real-IP \$remote_addr;
        grpc_set_header X-Forwarded-For \$proxy_add_x_forwarded_for;
        grpc_set_header X-Forwarded-Proto https;
        grpc_pass $upstream;
    }

    location / {
        try_files \$uri \$uri/ =404;
    }
}
EOF
}

render_nginx_masked_bbr_site() {
  local ipv6_http=""
  local enable_ipv6=0
  local https_listeners=""
  local nginx_version=""
  if [[ -r /proc/sys/net/ipv6/conf/all/disable_ipv6 ]] && \
     [[ "$(cat /proc/sys/net/ipv6/conf/all/disable_ipv6)" == 0 ]]; then
    ipv6_http="    listen [::]:80;"
    enable_ipv6=1
  fi
  nginx_version="$(nginx -v 2>&1 | sed -n 's#^nginx version: nginx/##p' | awk '{print $1}')"
  https_listeners="$(nginx_https_listeners "$nginx_version" "$enable_ipv6")"
  cat <<EOF
# remnanode-installer-managed-masked-bbr-cover
server {
    listen 80;
$ipv6_http
    server_name $MASKED_BBR_DOMAIN;
    server_tokens off;

    location ^~ /.well-known/acme-challenge/ {
        root $NGINX_ACME_ROOT;
        default_type text/plain;
        auth_basic off;
        allow all;
        try_files \$uri =404;
    }

    location / {
        return 301 https://$MASKED_BBR_DOMAIN\$request_uri;
    }
}

server {
$https_listeners
    server_name $MASKED_BBR_DOMAIN;
    server_tokens off;
    access_log off;
    add_header Strict-Transport-Security "max-age=604800" always;
    add_header X-Content-Type-Options nosniff always;

    ssl_certificate $TLS_DIR/fullchain.pem;
    ssl_certificate_key $TLS_DIR/privkey.pem;
    ssl_protocols TLSv1.2 TLSv1.3;
    ssl_session_cache shared:REMNANODE_TLS:10m;
    ssl_session_timeout 1d;
    ssl_session_tickets off;
    keepalive_timeout 75s;
    keepalive_requests 1000;
    reset_timedout_connection on;

    root $COVER_ROOT;
    index index.html;
    charset utf-8;
    autoindex off;
    disable_symlinks on;
    error_page 404 /404.html;
    location = /404.html { internal; }
    location / { try_files \$uri \$uri/ =404; }
}
EOF
}

verify_local_cover() {
  local check_dir="" cycle="" version="" status=""
  check_dir="$(mktemp -d /tmp/remnanode-cover-check.XXXXXX)"
  for cycle in 1 2 3; do
    for version in 1.2 1.3; do
      status="$(curl -sS --http1.1 --noproxy '*' --cacert "$TLS_DIR/fullchain.pem" \
        --tlsv"$version" --tls-max "$version" --connect-timeout 3 --max-time 8 \
        --resolve "$XHTTP_DOMAIN:443:127.0.0.1" -D "$check_dir/headers" \
        -o "$check_dir/body" -w '%{http_code}' "https://$XHTTP_DOMAIN/" 2>/dev/null || true)"
      if [[ "$status" != 200 ]] || ! cmp -s "$check_dir/body" "$COVER_ROOT/index.html" || \
         ! grep -Eiq '^Strict-Transport-Security:[[:space:]]*max-age=604800' "$check_dir/headers"; then
        rm -rf -- "$check_dir"
        die "Прикрытие: TLS $version / HTTP 200 / HSTS / содержимое не подтверждены (проверка $cycle)."
      fi
    done
    status="$(curl -sS --noproxy '*' --connect-timeout 3 --max-time 8 \
      --resolve "$XHTTP_DOMAIN:80:127.0.0.1" -D "$check_dir/headers" \
      -o /dev/null -w '%{http_code}' "http://$XHTTP_DOMAIN/" 2>/dev/null || true)"
    if [[ "$status" != 301 ]] || ! tr -d '\r' <"$check_dir/headers" | \
       grep -Fixq "Location: https://$XHTTP_DOMAIN/"; then
      rm -rf -- "$check_dir"
      die "Прикрытие: HTTP/80 не перенаправляет на правильный HTTPS-домен."
    fi
    status="$(curl -sS --noproxy '*' --cacert "$TLS_DIR/fullchain.pem" --connect-timeout 3 --max-time 8 \
      --resolve "$XHTTP_DOMAIN:443:127.0.0.1" -D "$check_dir/headers" -o "$check_dir/body" \
      -w '%{http_code}' "https://$XHTTP_DOMAIN/remnanode-check-missing-$$-$cycle" 2>/dev/null || true)"
    if [[ "$status" != 404 ]] || ! cmp -s "$check_dir/body" "$COVER_ROOT/404.html" || \
       ! grep -Eiq '^Strict-Transport-Security:[[:space:]]*max-age=604800' "$check_dir/headers"; then
      rm -rf -- "$check_dir"
      die "Прикрытие: собственная страница 404 с HSTS не подтверждена."
    fi
  done
  rm -rf -- "$check_dir"
  log "Прикрытие HTTPS: три проверки HTTP 301, TLS 1.2/1.3, страницы и HSTS успешны."
}

write_nginx_xhttp_site() {
  local tmp_site="" changed=0 had_bootstrap=0 loaded_dump=""
  write_cover_assets
  tmp_site="$(mktemp)"
  render_nginx_xhttp_site >"$tmp_site"
  if [[ ! -r "$NGINX_SITE_AVAILABLE" ]] || ! cmp -s "$tmp_site" "$NGINX_SITE_AVAILABLE"; then
    install -m 0644 "$tmp_site" "$NGINX_SITE_AVAILABLE"
    changed=1
  fi
  rm -f "$tmp_site"
  ln -sfn "$NGINX_SITE_AVAILABLE" "$NGINX_SITE_ENABLED"
  rm -f /etc/nginx/sites-enabled/remnanode-xhttp-http.conf \
    /etc/nginx/sites-available/remnanode-xhttp-http.conf \
    /etc/nginx/sites-enabled/remnanode-xhttp-h3-8443.conf \
    /etc/nginx/sites-available/remnanode-xhttp-h3-8443.conf \
    /etc/nginx/conf.d/00-tokervpn-xhttp-tuning.conf
  if [[ -e "$NGINX_SITES_ENABLED_BOOTSTRAP" || -e "$NGINX_CONF_D_BOOTSTRAP" || \
        -e "$NGINX_BOOTSTRAP_AVAILABLE" ]]; then
    had_bootstrap=1
  fi
  rm -f "$NGINX_SITES_ENABLED_BOOTSTRAP" "$NGINX_CONF_D_BOOTSTRAP" "$NGINX_BOOTSTRAP_AVAILABLE"
  nginx -t
  loaded_dump="$(nginx -T 2>&1)"
  grep -Fq '# remnanode-installer-managed-xhttp' <<<"$loaded_dump" || \
    die "Nginx принял файл, но не загрузил managed xHTTP vhost."
  systemctl enable nginx >/dev/null
  if ! systemctl is-active --quiet nginx.service; then
    systemctl start nginx
  elif (( NGINX_RESTART_REQUIRED == 1 )); then
    systemctl restart nginx
  elif (( changed == 1 || had_bootstrap == 1 || TLS_CHANGED == 1 || NGINX_CONFIG_CHANGED == 1 )); then
    systemctl reload nginx
  fi
  verify_local_cover
  (( changed == 0 )) || log "xHTTP Nginx site обновлён."
}

write_nginx_masked_bbr_site() {
  local tmp_site="" changed=0 had_bootstrap=0 loaded_dump=""
  write_cover_assets
  tmp_site="$(mktemp)"
  render_nginx_masked_bbr_site >"$tmp_site"
  if [[ ! -r "$NGINX_SITE_AVAILABLE" ]] || ! cmp -s "$tmp_site" "$NGINX_SITE_AVAILABLE"; then
    install -m 0644 "$tmp_site" "$NGINX_SITE_AVAILABLE"
    changed=1
  fi
  rm -f "$tmp_site"
  ln -sfn "$NGINX_SITE_AVAILABLE" "$NGINX_SITE_ENABLED"
  if [[ -e "$NGINX_SITES_ENABLED_BOOTSTRAP" || -e "$NGINX_CONF_D_BOOTSTRAP" || \
        -e "$NGINX_BOOTSTRAP_AVAILABLE" ]]; then
    had_bootstrap=1
  fi
  rm -f "$NGINX_SITES_ENABLED_BOOTSTRAP" "$NGINX_CONF_D_BOOTSTRAP" "$NGINX_BOOTSTRAP_AVAILABLE"
  nginx -t
  loaded_dump="$(nginx -T 2>&1)"
  grep -Fq '# remnanode-installer-managed-masked-bbr-cover' <<<"$loaded_dump" || \
    die "Nginx принял файл, но не загрузил managed masked-BBR cover."
  systemctl enable nginx >/dev/null
  if ! systemctl is-active --quiet nginx.service; then
    systemctl start nginx
  elif (( NGINX_RESTART_REQUIRED == 1 )); then
    systemctl restart nginx
  elif (( changed == 1 || had_bootstrap == 1 || TLS_CHANGED == 1 || NGINX_CONFIG_CHANGED == 1 )); then
    systemctl reload nginx
  fi
  verify_local_cover
  (( changed == 0 )) || log "Masked-BBR HTTPS cover обновлён."
}

disable_xhttp_module() {
  command -v nginx >/dev/null 2>&1 && acquire_nginx_lock
  rm -f "$NGINX_SITES_ENABLED_SITE" "$NGINX_CONF_D_SITE" "$NGINX_SITE_AVAILABLE" "$CERT_DEPLOY_HOOK" \
    "$NGINX_CAPACITY_DROPIN" "$NGINX_SITES_ENABLED_BOOTSTRAP" "$NGINX_CONF_D_BOOTSTRAP" "$NGINX_BOOTSTRAP_AVAILABLE" \
    /etc/nginx/sites-enabled/remnanode-xhttp-http.conf \
    /etc/nginx/sites-available/remnanode-xhttp-http.conf \
    /etc/nginx/sites-enabled/remnanode-xhttp-h3-8443.conf \
    /etc/nginx/sites-available/remnanode-xhttp-h3-8443.conf \
    /etc/nginx/conf.d/00-tokervpn-xhttp-tuning.conf
  if command -v nginx >/dev/null 2>&1; then
    nginx -t || die "После отключения xHTTP оставшаяся Nginx configuration невалидна."
    if systemctl is-active --quiet nginx.service; then
      systemctl reload nginx || die "Nginx не применил отключение xHTTP."
    fi
  fi
  systemctl daemon-reload >/dev/null 2>&1 || true
  release_nginx_lock
}

configure_xhttp_module() {
  local need_bootstrap=0
  local existing_le=""
  check_hysteria_port_conflicts
  if ! bool_true "$ENABLE_XHTTP" && ! bool_true "$ENABLE_MASKED_BBR"; then
    disable_xhttp_module
    if [[ -n "$TLS_CERT_FILE" || -n "$TLS_KEY_FILE" ]]; then
      [[ -n "$TLS_CERT_FILE" && -n "$TLS_KEY_FILE" ]] || die "Нужно задать и TLS_CERT_FILE, и TLS_KEY_FILE."
      copy_tls_pair "$TLS_CERT_FILE" "$TLS_KEY_FILE"
      warn_external_tls_lifecycle "$TLS_DIR/fullchain.pem"
    elif [[ -r "$TLS_DIR/fullchain.pem" && -r "$TLS_DIR/privkey.pem" ]]; then
      copy_tls_pair "$TLS_DIR/fullchain.pem" "$TLS_DIR/privkey.pem"
      warn "Использую существующий TLS для Hysteria; при отключённом xHTTP его продление остаётся внешней ответственностью."
    elif bool_true "$EXPECT_HYSTERIA"; then
      warn "Hysteria: локальных TLS-файлов нет; ожидается сертификат в конфигурации от панели."
    fi
    return 0
  fi

  if bool_true "$ENABLE_MASKED_BBR" && bool_true "$ENABLE_XHTTP"; then
    log "Настраиваю совместный edge: Hysteria masked BBR на UDP/443 и xHTTP через Nginx на TCP/443"
  elif bool_true "$ENABLE_MASKED_BBR"; then
    log "Настраиваю TLS и обычное HTTPS-прикрытие для masked BBR; UDP/443 остаётся у Hysteria"
  else
    log "Настраиваю Nginx и XHTTP на TCP/443. UDP/443 остаётся доступен для Hysteria 2 из панели."
  fi
  check_xhttp_port_conflicts
  ensure_nginx_hash_tuning
  apt_retry install -y --no-install-recommends nginx certbot
  acquire_nginx_lock
  ensure_fixed_nginx_package
  select_nginx_include_target
  tune_nginx_capacity
  harden_nginx_defaults
  install -d -m 0755 "$NGINX_ACME_ROOT" "$NGINX_ACME_ROOT/.well-known" \
    "$NGINX_ACME_ROOT/.well-known/acme-challenge"
  ensure_nginx_public_access
  existing_le="$(find_usable_certbot_lineage "$XHTTP_DOMAIN" || true)"

  if [[ -n "$TLS_CERT_FILE" && -n "$TLS_KEY_FILE" ]]; then
    need_bootstrap=0
  elif [[ -n "$existing_le" ]]; then
    need_bootstrap=0
  else
    need_bootstrap=1
  fi

  if (( need_bootstrap == 1 )); then
    write_nginx_bootstrap_site
    release_nginx_lock
  fi
  obtain_or_copy_certificate
  acquire_nginx_lock
  if (( CERTBOT_MANAGED == 1 )); then
    write_cert_deploy_hook
    ensure_certbot_renewal
  else
    rm -f "$CERT_DEPLOY_HOOK"
  fi
  if bool_true "$ENABLE_XHTTP"; then
    write_nginx_xhttp_site
  else
    write_nginx_masked_bbr_site
  fi
  verify_running_nginx
  if [[ -e "$CERTBOT_DNS_CREDENTIALS" || -L "$CERTBOT_DNS_CREDENTIALS" ]]; then
    verify_acme_http_path local-only
  else
    verify_acme_http_path
  fi
  release_nginx_lock
}

configure_xhttp_socket_guard() {
  local guard_rc=0
  local tmp_script=""
  local tmp_service=""
  local tmp_timer=""

  systemctl disable --now remnanode-xhttp-socket-guard.timer >/dev/null 2>&1 || true
  systemctl stop remnanode-xhttp-socket-guard.service >/dev/null 2>&1 || true
  if ! bool_true "$ENABLE_XHTTP"; then
    rm -f "$XHTTP_GUARD_SCRIPT" "$XHTTP_GUARD_SERVICE" "$XHTTP_GUARD_TIMER" "$XHTTP_GUARD_MARKER"
    systemctl daemon-reload
    return 0
  fi

  tmp_script="$(mktemp)"
  tmp_service="$(mktemp)"
  tmp_timer="$(mktemp)"
  cat >"$tmp_script" <<EOF
#!/usr/bin/env bash
set -Eeuo pipefail

export PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
PRIMARY_SOCKET='$XHTTP_SOCKET'
INSTALLER_LOCK_PATH='$LOCK_FILE'
RESTART_MARKER='$XHTTP_GUARD_MARKER'
RESTART_COOLDOWN_SECONDS=300

# The timer must never race an install/update/rollback. The installer invokes
# this root-only helper directly for its one pre-activation check.
if [[ "\${REMNANODE_GUARD_INSTALLER_CONTEXT:-0}" != "1" ]]; then
  exec 8>>"\$INSTALLER_LOCK_PATH"
  flock -n 8 || exit 0
fi

recover_socket() (
local SOCKET_PATH="\$1"
local LOCK_PATH="\${SOCKET_PATH}.lock"
[[ -e "\$SOCKET_PATH" || -L "\$SOCKET_PATH" ]] || exit 0

# Healthy fast path: avoid starting Python on every timer tick. This check can
# only skip deletion, never authorize it; the locked Python check below is the
# authoritative path for anything that may be stale.
if [[ -r /proc/net/unix ]] && \
   awk -v wanted="\$SOCKET_PATH" 'NR > 1 && \$NF == wanted { found=1 } END { exit(found ? 0 : 1) }' /proc/net/unix; then
  exit 0
fi

# Xray serializes Unix bind attempts with <socket>.lock. Python opens that
# exact file with O_NOFOLLOW, takes the same nonblocking flock, validates the
# live kernel socket table and unlinks only an inactive Unix socket.
guard_result=""
if ! guard_result="\$(python3 - "\$SOCKET_PATH" "\$LOCK_PATH" "\$RESTART_MARKER" "\$RESTART_COOLDOWN_SECONDS" "\${REMNANODE_GUARD_INSTALLER_CONTEXT:-0}" <<'PY'
import fcntl
import os
import stat
import subprocess
import sys
import time

socket_path, lock_path, restart_marker = sys.argv[1:4]
restart_cooldown = int(sys.argv[4])
installer_context = sys.argv[5] == "1"
flags = os.O_CREAT | os.O_RDWR
if hasattr(os, "O_CLOEXEC"):
    flags |= os.O_CLOEXEC
if hasattr(os, "O_NOFOLLOW"):
    flags |= os.O_NOFOLLOW

try:
    fd = os.open(lock_path, flags, 0o600)
except OSError as exc:
    print(f"cannot safely open Xray lock {lock_path}: {exc}", file=sys.stderr)
    raise SystemExit(2)

try:
    opened = os.fstat(fd)
    if not stat.S_ISREG(opened.st_mode) or opened.st_uid != 0 or opened.st_nlink != 1:
        print(f"unsafe Xray lock type, owner or link count: {lock_path}", file=sys.stderr)
        raise SystemExit(2)
    try:
        fcntl.flock(fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
    except BlockingIOError:
        raise SystemExit(0)
    try:
        linked = os.lstat(lock_path)
    except FileNotFoundError:
        raise SystemExit(0)
    if (opened.st_dev, opened.st_ino) != (linked.st_dev, linked.st_ino):
        print(f"replaced Xray lock path: {lock_path}", file=sys.stderr)
        raise SystemExit(2)
    if linked.st_uid != 0 or linked.st_nlink != 1:
        print(f"unsafe Xray lock owner/link count: {lock_path}", file=sys.stderr)
        raise SystemExit(2)

    try:
        socket_stat = os.lstat(socket_path)
    except FileNotFoundError:
        raise SystemExit(0)
    if not stat.S_ISSOCK(socket_stat.st_mode):
        print(f"refusing to remove non-socket path: {socket_path}", file=sys.stderr)
        raise SystemExit(2)
    if socket_stat.st_uid != 0 or socket_stat.st_nlink != 1:
        print(f"refusing unsafe socket owner/link count: {socket_path}", file=sys.stderr)
        raise SystemExit(2)

    try:
        with open("/proc/net/unix", "r", encoding="utf-8") as proc_unix:
            for line in proc_unix:
                fields = line.split()
                if len(fields) >= 8 and fields[7] == socket_path:
                    raise SystemExit(0)
    except OSError as exc:
        print(f"cannot verify /proc/net/unix: {exc}", file=sys.stderr)
        raise SystemExit(2)

    try:
        current_socket = os.lstat(socket_path)
    except FileNotFoundError:
        raise SystemExit(0)
    if (
        (current_socket.st_dev, current_socket.st_ino) != (socket_stat.st_dev, socket_stat.st_ino)
        or not stat.S_ISSOCK(current_socket.st_mode)
        or current_socket.st_uid != 0
        or current_socket.st_nlink != 1
    ):
        raise SystemExit(0)
    os.unlink(socket_path)

    if installer_context:
        print("cleaned-installer")
        raise SystemExit(0)

    # Prefer native s6 recovery from the image. A newly supervised rw-core may
    # be waiting on our flock; after we release it, that process can bind the now
    # clean path without interrupting healthy Hysteria sessions. Restart the
    # container only when s6 repeatedly and explicitly reports Xray down.
    try:
        inspected = subprocess.run(
            ["docker", "inspect", "-f", "{{.State.Running}}", "remnanode"],
            stdout=subprocess.PIPE,
            stderr=subprocess.DEVNULL,
            text=True,
            timeout=10,
            check=False,
        )
    except (OSError, subprocess.TimeoutExpired):
        print("cleaned-status-unknown")
        raise SystemExit(0)

    if inspected.returncode != 0 or inspected.stdout.strip() != "true":
        print("cleaned-no-container")
        raise SystemExit(0)

    status_valid = True
    xray_up = False
    for attempt in range(3):
        try:
            xray_status = subprocess.run(
                ["docker", "exec", "remnanode", "/command/s6-svstat", "-o", "up", "/run/service/xray"],
                stdout=subprocess.PIPE,
                stderr=subprocess.DEVNULL,
                text=True,
                timeout=10,
                check=False,
            )
        except (OSError, subprocess.TimeoutExpired):
            status_valid = False
            break
        answer = xray_status.stdout.strip().lower()
        if xray_status.returncode != 0 or answer not in {"true", "false"}:
            status_valid = False
            break
        if answer == "true":
            xray_up = True
            break
        if attempt < 2:
            time.sleep(1)

    if xray_up:
        print("cleaned-supervisor")
        raise SystemExit(0)
    if not status_valid:
        print("cleaned-status-unknown")
        raise SystemExit(0)

    try:
        cooldown_active = False
        try:
            marker_stat = os.lstat(restart_marker)
            if not stat.S_ISREG(marker_stat.st_mode) or marker_stat.st_uid != 0 or marker_stat.st_nlink != 1:
                print(f"unsafe restart marker: {restart_marker}", file=sys.stderr)
                raise SystemExit(2)
            elapsed = time.time() - marker_stat.st_mtime
            cooldown_active = elapsed < 0 or elapsed < restart_cooldown
        except FileNotFoundError:
            pass
        if cooldown_active:
            print("cleaned-cooldown")
            raise SystemExit(0)

        marker_flags = os.O_CREAT | os.O_WRONLY | os.O_TRUNC
        if hasattr(os, "O_CLOEXEC"):
            marker_flags |= os.O_CLOEXEC
        if hasattr(os, "O_NOFOLLOW"):
            marker_flags |= os.O_NOFOLLOW
        marker_fd = os.open(restart_marker, marker_flags, 0o600)
        try:
            os.fchown(marker_fd, 0, 0)
            os.fchmod(marker_fd, 0o600)
            os.write(marker_fd, f"{int(time.time())}\n".encode("ascii"))
        finally:
            os.close(marker_fd)
        restarted = subprocess.run(
            ["docker", "restart", "--time", "45", "remnanode"],
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
            timeout=90,
            check=False,
        )
        if restarted.returncode != 0:
            print("stale socket removed, but remnanode restart failed", file=sys.stderr)
            raise SystemExit(2)
    except (OSError, subprocess.TimeoutExpired) as exc:
        print(f"stale socket removed, but controlled restart failed: {exc}", file=sys.stderr)
        raise SystemExit(2)
    print("cleaned")
finally:
    os.close(fd)
PY
)"; then
  logger -p daemon.err -t remnanode-xhttp-guard -- "safe stale-socket check failed"
  exit 1
fi
case "\$guard_result" in
  cleaned)
    logger -p daemon.warning -t remnanode-xhttp-guard -- "removed stale xHTTP socket and performed one controlled restart: \$SOCKET_PATH"
    ;;
  cleaned-cooldown)
    logger -p daemon.warning -t remnanode-xhttp-guard -- "removed stale xHTTP socket; restart suppressed by 300s cooldown: \$SOCKET_PATH"
    ;;
  cleaned-supervisor)
    logger -p daemon.warning -t remnanode-xhttp-guard -- "removed stale xHTTP socket; native rw-core supervisor is recovering without container restart: \$SOCKET_PATH"
    ;;
  cleaned-status-unknown)
    logger -p daemon.warning -t remnanode-xhttp-guard -- "removed stale xHTTP socket; rw-core status was not provable, so container restart was skipped: \$SOCKET_PATH"
    ;;
  cleaned-no-container)
    logger -p daemon.warning -t remnanode-xhttp-guard -- "removed stale xHTTP socket; container was not running and was left stopped: \$SOCKET_PATH"
    ;;
  cleaned-installer)
    logger -p daemon.warning -t remnanode-xhttp-guard -- "removed stale xHTTP socket; installer will perform one transactional recreate: \$SOCKET_PATH"
    exit 10
    ;;
  *)
    exit 0
    ;;
esac
)

# Other installed profiles can have their own Xray socket in the shared mount.
# Extend recovery only to Xray-named sockets with the matching Xray lock file.
# The cleanup check still holds that lock and verifies inode and kernel state.
shopt -s nullglob
result=0
socket_dir="\${PRIMARY_SOCKET%/*}"
for candidate in "\$PRIMARY_SOCKET" "\$socket_dir"/xrxh-*.socket "\$socket_dir"/xrxh-*.sock; do
  if [[ "\$candidate" == "\$PRIMARY_SOCKET" ]]; then
    [[ "\${primary_seen:-0}" == 0 ]] || continue
    primary_seen=1
  else
    [[ -S "\$candidate" && -f "\$candidate.lock" && ! -L "\$candidate.lock" ]] || continue
  fi
  if recover_socket "\$candidate"; then
    continue
  else
    rc=\$?
  fi
  case "\$rc" in
    10) [[ "\$result" != 0 ]] || result=10 ;;
    *) result=1 ;;
  esac
done
exit "\$result"
EOF

  cat >"$tmp_service" <<EOF
[Unit]
Description=Safe stale xHTTP Unix socket recovery for RemnaNode
After=docker.service

[Service]
Type=oneshot
ExecStart=$XHTTP_GUARD_SCRIPT
TimeoutStartSec=180
Nice=10
IOSchedulingClass=idle
NoNewPrivileges=yes
ProtectSystem=full
ProtectHome=yes
PrivateDevices=yes
ProtectKernelTunables=yes
ProtectKernelModules=yes
ProtectControlGroups=yes
LockPersonality=yes
RestrictAddressFamilies=AF_UNIX
ReadWritePaths=/dev/shm
EOF

  cat >"$tmp_timer" <<'EOF'
[Unit]
Description=Periodic stale xHTTP Unix socket recovery for RemnaNode

[Timer]
OnBootSec=30s
OnUnitInactiveSec=60s
AccuracySec=5s
Persistent=false
Unit=remnanode-xhttp-socket-guard.service

[Install]
WantedBy=timers.target
EOF

  install -m 0700 "$tmp_script" "$XHTTP_GUARD_SCRIPT"
  install -m 0644 "$tmp_service" "$XHTTP_GUARD_SERVICE"
  install -m 0644 "$tmp_timer" "$XHTTP_GUARD_TIMER"
  rm -f "$tmp_script" "$tmp_service" "$tmp_timer"
  systemctl daemon-reload
  systemctl enable remnanode-xhttp-socket-guard.timer >/dev/null

  # Clean a socket left by a previous hard crash before Compose activation.
  # The direct call is safe here because this installer owns LOCK_FILE.
  if REMNANODE_GUARD_INSTALLER_CONTEXT=1 "$XHTTP_GUARD_SCRIPT"; then
    guard_rc=0
  else
    guard_rc=$?
  fi
  case "$guard_rc" in
    0) ;;
    10) INSTALL_CHANGED=1 ;;
    *) die "Безопасная проверка stale xHTTP socket завершилась ошибкой." ;;
  esac
}

start_xhttp_socket_guard() {
  bool_true "$ENABLE_XHTTP" || return 0
  systemctl start remnanode-xhttp-socket-guard.timer
  systemctl is-active --quiet remnanode-xhttp-socket-guard.timer || \
    die "Таймер безопасного восстановления xHTTP socket не запустился."
}

configure_transport_watch() {
  # Only for a verified service pair. No shared Xray restart on a probe error.
  local side="" seconds=120 domain="" unit="tokervpn-leo-sweden-ss.service"
  local family="" ipaddr="" digest="" hash="" after=""
  [[ -n "$PROFILE_SCOPE_EXPECTED" && -n "$WATCH_ENTRY" ]] || return 0
  while read -r _ _ family ipaddr _; do
    [[ "$family" == inet ]] || continue
    digest="$(printf %s "${ipaddr%/*}" | sha256sum | awk '{print $1}')"
    case "$digest" in
      "$WATCH_ENTRY")
        [[ -z "$side" ]] || return 0
        hash="$(printf %s "$XHTTP_DOMAIN" | sha256sum | awk '{print $1}')"
        [[ "$hash" == "$WATCH_DOMAIN" ]] || return 0
        side=entry
        domain="$XHTTP_DOMAIN"
        after="nginx.service docker.service"
        ;;
      "$WATCH_EXIT")
        [[ -z "$side" ]] || return 0
        [[ -f /opt/tokervpn/leo-sweden-ss/config.json ]] || return 0
        systemctl is-enabled --quiet "$unit" || return 0
        side=exit
        seconds=60
        after="$unit"
        ;;
    esac
  done < <(ip -o -4 addr show scope global)
  [[ -n "$side" ]] || return 0
  if [[ -e "$TRANSPORT_SCRIPT" ]]; then
    require_trusted_root_file "$TRANSPORT_SCRIPT"
    hash="$(sha256sum "$TRANSPORT_SCRIPT" | awk '{print $1}')"
    case "$hash" in
      bd610cc1c0376c6e2e5617c201592bba48cfe4c5b2f88002b1e828b73c7408a6|93ee808a1f4ea7ab2c56b2a510eb0e4caf658ffe6884b59c5b3cc12f363ea858|2813120a9392fb8ef29ef573599882864afb4b11f2f7b7439bffcdc7009d3f35) ;;
      *) warn "Сохранён существующий локальный контроль каскада."; return 0 ;;
    esac
  fi
  install_verified_python_module remnanode-transport-watch "$TRANSPORT_SCRIPT" '2813120a9392fb8ef29ef573599882864afb4b11f2f7b7439bffcdc7009d3f35'
  if [[ "$side" == exit && ! -e "$TRANSPORT_LIMIT" && ! -L "$TRANSPORT_LIMIT" ]]; then
    install -d -m 0755 "$(dirname "$TRANSPORT_LIMIT")"
    printf '[Service]\nMemoryHigh=3000M\nEnvironment=GOMEMLIMIT=2200MiB\n' >"$TRANSPORT_LIMIT"
    chmod 0644 "$TRANSPORT_LIMIT"
  fi
  cat >"$TRANSPORT_SERVICE" <<EOF
[Unit]
Description=Verify the dedicated cascade $side
After=network-online.target $after
[Service]
Type=oneshot
UMask=0077
StateDirectory=toker-sweden-check
StateDirectoryMode=0700
ExecStart=/usr/bin/python3 -B $TRANSPORT_SCRIPT $side $domain
TimeoutStartSec=40s
Nice=10
MemoryMax=168M
NoNewPrivileges=yes
PrivateTmp=yes
EOF
  cat >"$TRANSPORT_TIMER" <<EOF
[Unit]
Description=Recheck the dedicated cascade $side
[Timer]
OnBootSec=90s
OnUnitInactiveSec=${seconds}s
AccuracySec=3s
RandomizedDelaySec=5s
[Install]
WantedBy=timers.target
EOF
  chmod 0644 "$TRANSPORT_SERVICE" "$TRANSPORT_TIMER"
  systemctl daemon-reload
  systemctl enable --now toker-sweden-check.timer >/dev/null
  systemctl is-active --quiet toker-sweden-check.timer || die "Не запустилась проверка каскада."
}

configure_cascade_reconcile() {
  [[ -e "$CASCADE_CONFIG" || -L "$CASCADE_CONFIG" ]] || return 0
  require_trusted_root_file "$CASCADE_CONFIG"
  install_verified_python_module remnanode-cascade-reconcile "$CASCADE_SCRIPT" \
    '199a5688d98358f34ff89636578d979ba94a27724a2fbdc11cd08d29ec4b0bd6'
  cat >"$CASCADE_SERVICE" <<EOF
[Unit]
Description=Restore configured RemnaNode cascade endpoint and policy routes
ConditionPathExists=$CASCADE_CONFIG
Wants=network-online.target
After=network-online.target aeza-cascade-network.service

[Service]
Type=oneshot
ExecStart=/usr/bin/flock -n -E 0 $LOCK_FILE $CASCADE_SCRIPT
TimeoutStartSec=90
EOF
  cat >"$CASCADE_TIMER" <<'EOF'
[Unit]
Description=Recheck the configured RemnaNode cascade every minute

[Timer]
OnBootSec=20s
OnUnitInactiveSec=60s
AccuracySec=5s
Unit=remnanode-cascade-reconcile.service

[Install]
WantedBy=timers.target
EOF
  chmod 0644 "$CASCADE_SERVICE" "$CASCADE_TIMER"
  systemctl daemon-reload
  systemctl enable --now remnanode-cascade-reconcile.timer >/dev/null
  systemctl is-active --quiet remnanode-cascade-reconcile.timer || \
    die "Таймер восстановления каскада не запустился."
}

refresh_dns_reflection_guard_runtime() {
  bool_true "$ENABLE_DNS_REFLECTION_GUARD" || return 0
  unit_known_to_systemd remnanode-dns-reflection-guard.service || return 0
  systemctl restart remnanode-dns-reflection-guard.service || \
    die "DNS reflection guard не смог обновить allowlist после старта remnanode."
}

select_tls_resume_image() {
  local image="" id="" source_label="" digest=""
  [[ -z "$NODE_IMAGE_INPUT" ]] || die "--resume-tls требует штатный образ RemnaNode."
  for image in "ghcr.io/remnawave/node:$NODE_VERSION" "remnawave/node:$NODE_VERSION"; do
    id="$(docker image inspect --format '{{.Id}}' "$image" 2>/dev/null)" || continue
    [[ "$id" =~ ^sha256:[a-f0-9]{64}$ ]] || continue
    source_label="$(docker image inspect --format '{{index .Config.Labels "org.opencontainers.image.source"}}' "$id")" || continue
    [[ "$source_label" == https://github.com/remnawave/node ]] || continue
    digest="$(docker image inspect --format '{{range .RepoDigests}}{{println .}}{{end}}' "$id")" || continue
    grep -Eq '^((ghcr\.io|docker\.io)/)?remnawave/node@sha256:[a-f0-9]{64}$' <<<"$digest" || continue
    SELECTED_IMAGE="$image"
    SELECTED_IMAGE_ID="$id"
    log "Продолжаю установку с локальным образом $image. Повторная сборка отключена."
    return 0
  done
  die "Нет локального официального образа RemnaNode $NODE_VERSION. Запустите обычную установку."
}

select_and_pull_image() {
  local -a candidates=()
  local image=""
  local attempt=0
  local source_label=""

  if [[ -n "$NODE_IMAGE_INPUT" ]]; then
    candidates=("$NODE_IMAGE_INPUT")
  else
    candidates=(
      "ghcr.io/remnawave/node:$NODE_VERSION"
      "remnawave/node:$NODE_VERSION"
    )
  fi

  for image in "${candidates[@]}"; do
    for attempt in 1 2 3; do
      log "Pull $image (attempt $attempt/3)"
      if docker pull "$image"; then
        source_label="$(docker image inspect --format '{{index .Config.Labels "org.opencontainers.image.source"}}' "$image" 2>/dev/null || true)"
        if ! bool_true "$ALLOW_CUSTOM_IMAGE" && [[ "$source_label" != "https://github.com/remnawave/node" ]]; then
          warn "Image $image не прошёл проверку OCI source label."
          break
        fi
        SELECTED_IMAGE="$image"
        SELECTED_IMAGE_ID="$(docker image inspect --format '{{.Id}}' "$image")"
        [[ "$SELECTED_IMAGE_ID" =~ ^sha256:[a-f0-9]{64}$ ]] || die "Не удалось зафиксировать image ID после pull."
        return 0
      fi
      sleep $((attempt * 4))
    done
  done
  die "Не удалось получить официальный RemnaNode $NODE_VERSION из GHCR или Docker Hub."
}

# Embedded Hysteria revocation guard. Never touches a running container's files.
CORE_FIX_RELEASE="hy-revoke-v1"
CORE_FIX_COMMIT="5ca6f4b7d4dc20a881d4330e498892697627ec0c"
CORE_FIX_SOURCE_SHA256="45de3ead5186fea442b04c662c554a1ffd1d7bd9093a83410f2edabe74fb766e"
CORE_FIX_BUILDER="golang@sha256:53eeac89074db483fdf0ab3be1df32bf6e47562263d2d0d6baa7f26acb4957dd"
CORE_FIX_OVERLAY_SHA256="8919161266736b7cf0a326372298a9018cdf8cab75133ce27ee171baf34cbe4c"
CORE_FIX_OVERLAY_B64="H4sIAAAAAAACE+1cWZPqyHL+L+f5hkcLAnQj7gOoGxA0nAEaCfTi0IZEI5ZptgaH/7szs6qkkprePI5wOMIPPWfQUpWVlcuXS+k/foW7zWa3/WP/ujvuwl32x2t83oV+kMX/fogPh9Vue/i3ZPfrn//xy18e49df//ylLZtKsxaretgINa3u+8t6UK+pQT1Qmo1Aq5nB0jCDsBkb+tKMo6iuBQH8Vzf82IQ3g1//+BXEy91r/Ouf21OW/QMo2B7j7RGGDrudF1/rbL1p+xJuTCXQRuegtRv4rnoJ9L5iW/1b7BovdrIbPF2byXjaHnmueg63mRNqztXuZje7a57g/Zdw46w911B8t3Owu1EWbJzrYj7ZA4Unu9PPntzO2utmJ+9Kz6ZR14F3HxNv289CLUk8zTl58z5cz87BqjaIetkFxr16c++80DqroOs8e/PRzXfNU3ht36JeX13o4yS+7PrBfJbYVgv+2kTv01pVYfyalWT0vq85a7vbPwfaZWC5Rhb3xvR85Gan6GGhwHMvQde8wfxAk5qGnaPqw1pGL5PI2zqnxTXZW1tlYG08NdgMk0FvlgzWaha45jV2HHjP3tu9URbqI1iv8Rx1O4o3Tfa2tf+I/gbMufdW7Zv9sDPt3uwE/LyFGqx9Ozw9d83Us5L9b1inbT2adtfYBxa+s+4D75Ro3j/ZveHAmgNN82Hy+0VJ+sDHaGO+LNz+wXNyWm6xNjoEOvzeDuu4Nl+b7QK3c3F1Zx9sx9qoo24i4NnAWu+X413fdxdJNDVuBa3GQ6Cpl8W8n41dYz3TozS00pPvXg5AA6z7MLDGyOeJGm5qSQj7geMUdN5fG/Fz1TzbHeCfO06A1kM8bet+1znZXZDD7UgJt85LxGQmDVZtNdi21cXmbR9qaeZZbTuejxTYs/0C5CTQHZA9YwvvHmCs7CnZ07psK1VhH0pyO5i2n/1u5+o5nGdMTnchXoN9v/M87pf6tC34+pSNFNCRbNBrp7DWU2QVPJvpE5Dj2W4wXQ+AF6Q7s42z9YHecNNR8Bm7108XGq1N9+eTHfyWaUk8N1OAF6Bj/SxAHdOHSdRtwl+a8WdfkW9AnwI6CM95qe++3b5Y9wzmf/HVe7JS2y20tzM8B/ttnDx3xOjskszjWpJB/v+XZLExz4G1Jv0Lr636n9O2zJ9cB4Bvt6eNqj6t30APDrsBlzGQq0I3mQyx5zLnBOt98VHnZHnP5243ljC/t+kcQm0mdOAE9qYWWYdX0iuL6IHxSNfpPl/bNVSPe6+jJHCf6fwMZA2eW+jEdzbWfHZyXAPkaPQKegHXgF895woyKHQlia/t8rqeD4nXdQ6gByAT0nzXS+K7Y9Ll6vrsngI6NLlG7ozkhNma1i6atv56dp0jyJfhzIGnqzXKjxZox2xW6NKOy+V7GwKyuUA6iHa2nuecp8zuPG0LGcI9vLvuQq9zPoecDuCxKWi33NzGkC2Cvc3tKdv/4j7w/bhwj9ngAzuL8gHvH8EGOcGmkBnUoWeYG2wt8NMgGnD+hWvcQpD/yIL91CZwLdqBHmR2Nz0HXdjTTZigffDcaB/qkyvYGFrfU7LrexvQm07zQDYD6BtrJsrRC/NBJEM4PvrHwj8wWb0nO0Tncrw3reRf//r1n//4hq//92N8OFYcfm0Zx37T0NVlLdQjddn0I0MxonqzpsVhvdZYBn4ETh/8v15fRsqyoSm1yF/GURyYy6b69xx+MrCmudPv29uRAUp3BmE6B27Gr01AyYmxK2u1zp2iAw496tx3QgNwuIPivZPDDQcIOjC5tSkJ+/bYAQe1Dx52if3yqI8eZvpvqw9Mzc5o/MLVN965tbTRit7RFiAwXBnXTxY6kck5ckc7FHyxrqd1DgQ2gQ4Cxui6gNLu7YdLMnxpNezu+nVwZU54DkodaAcSdhDUT42qEGwQnIKONYAhK3kDBTZRaCw329hW5+zz8a35+DQBR7FwLzsbFNXTMgQ8HByhMO9R6EAJbTKSyzFzumCcFKIF6JsLo5yhkoxemQEZpeBACyOySmWDpjytwWCBUgysfhqAk1m4E0MoBzhcWNvbYUHjIzCbgMMxiAYwZGhYkLc0FzM84BTJyTEFDvTJDpT35NC14/QeMBpIRt7uwftdU12QszfaXne8G4ITWk5x7NnprkFEHkyNKXcsEuDKDR9TXHecAxECWA/2xe69NStzDgOts0be2M9KMuQADBx9F+QmDaxkFekAKsHASAAnKQwk7k1m8nmXIHuwvz/cE11Bx5HLhTx3MU97C6Aly4EF6PhCcy5RbyjTtRpwGUEZDDYzBhpLILbfkO6fZlqKwEbsE40NwHd/Zz0vBFC+rQdHE50l6g9zPCVZP0dzbrQ5nbhfYNyvMh022h1wSIXTbM9grxXBT9KTrKI3GcrdbBdZrb8w+GDA0phxJ0p6D7IP8jcm3gwfDvnvP63W2/ABbEAP6AMQPLgK2j/mozX30nDV1gHgsaAki1IAej0cM2zl94Em4FEPdfmS2wfYQ7DN6n5xNfoE0vF51zvD83ty9g9kjwq6JNtkzaNtbl+QjnG2Da4ScEG6x+s+gJUNOtNIC08T2j8GuOD5/56sXgvdGruT9eDhkdsFGhNlprBvMD+M+eLN24r8PH/WZOtQSJ8JeIwz4GNuAwbv1nRtQ/DpZYzfxiMGAHC9gaDoA+BkcoCDz88XALb5b1gvB0ay/2L3cA3SfpXtQ2HbAbS4Yw7OZFv+tgG7irwEcPKWIQgC3S0Crdsu6bvjM/ytgP/35jkUtji/Jtn/j4HH6RC/VlGGFtY0TVkuDTXS6qqmN9V6fanW6g0linU90pphsxGaarPZMJu6EgdqTY2WTTP0TVPXG00JZfxqmJEaNM36ElBJrDaDhllTdNNQw7heDw2zWTODQNN1rWb4il/XdT2Gqc1GU4uXDSVsar/+Gxhli0FT5NoAtM3jk54qQW94jkHX46n6goHZE74HwU+wMgEf9CEIGq6AVyuwCYrfc1YASs/B1KxFXQia9PS6mK+PMNbVm5oAJNUj2CwC8JTQuI+FgPelYEsEWT3wjbN43s68R7TFYEO2KA+t3RhkHgJVCBYhgJn3IWi1WQCN/h9kdQLBXPEM2MoH5X7wT9fEGP3b09rIomuyKt5t78Nr++iTbEFQvFqfxvPJHIL4E/5m/hlEPslg3VEbZA3tmgJyB7yyBa4prq+jLHrMToDf0mAzYoEF0gwBKuCxFOwEJgS4TcyDJZYkwGcS5nsw8FvMR/J8ws6U6Vil7VDJeVfygQUPOrdivYb8/E74OppP4rnAbOCn9OLdmrQvYDO65ms1qVEaY5MduF/P7+M1xjuSsxMEKjroOgQwx1OgR9wnE20JJbaeAaeuLmUeZxMj7M7eJ5oynmDqTM7loBCxS1IJFKtylc974HvFbDruZwfnc9ayvHHfTjKANg3XVeVFsVabB4Viv6uYnN7L1/eb2U62VvRnMwcCwezwe9VKSPZdNUV5wT1+7kKg517qlKSbGkPw/RnIO853INlvoa3jugd8maFf7ppM/7rqncRH6y/GnzzxBgFmy/xEbt+t7YM13SgB5V5OTtfkOq+i30g9TLQBTpVkdBaomKianNFuv+NBF5MJ7De79wZ+yJHusd94j9n63fnpei8h+5hgIovhCMAMG9hHbZEI+cAkEiZrI/JDhhq4feTLGXiCST5mL7rmxi5sVxISf5sna0sympRlrpyMlbFwHl9loL/AL+BVEN7DEdsRiN8a15PzltbSg5hhyuiieK2wb0iv4gMtjDa02ZcT7G3xfkH/QPAZ5QmTALhGeJbLFcofJUNvw6TwoeA8365/pNcD+MuV/4cfhrvT9vgHOKrlKqk402jpG03fDOLA0GNf9Ze+GizjIKwvlThs1hqBb0SqoZv1QG3EpqnGjciMapERakFdixVfdqb1ODIaDUVTzSiMIvC0QVDzAzXWVHCi9XpdVdTQr/mKqi+b9Wbd8PVlPVoua83GUo9CLfzImebKB4qzD+ZtEBoIylu5YwPnCP+/ifYQZKuLlQEMVcChTg7h1ayBwTSe3BEI0+yMDhfA7ukJQFZk2T91xoVTx3ffO+RtoMFfdwaBgLP3+Pj82snTzANmZJ4gSPWuYqy+6olxr/ZgIGXSFqD4knFPxpLzQeA26DGFBLoPAJrLxhIDYRYcUBLByWwwfo6CwhyiUJEDzNYlp0k0G2MS2Gmawphq1KVMPj3zZ9mourNVCx088NEYI7iZgAMJZn0DA5QBjO3eFvXfHWVfdTh5wDETNE/IOY7njuI/7JIFOBYIpHZkSBxvSkak403JeEy5E0NHU1FoCUCUlJrGZdcwOBvgmKhMMj+WFb6/H3OdTOYdFYAwrM1k2e37/N/zag3NTU58VThvkUgYFEa+2NNSYJkbdLEPxH+QbeJNlacio/yddYCxHzN5w4CWreFpnRt+ZggFULG8nD6ia0a01MFQnxhfL3kwy6teLvBo72EQiEGpjlnWkUIyM3d4FpJ09vTsdi7k0CDYl6pfKQaYoioW6hmsxRjBmrNYdpyPIHeqlwYgZ2ioGaDYl+aurEO6h0GuNJaVapV392CAIQhNVXJM1l7Se6PqnHcIWqo6V60ahFT1yMAuDA92p8n0bWWoLMvOA6IegaWTDO4G73RlvBd6SfNsGU+Lis6PxgBdZgCNA4u9x4E5y8o7qg8B7owc8mwXkcOUQN8quSdfXC4QjBJoKwMVF+2CF0FwkAxb4ndU/J4v4NlJsR5mo4hPAhgD395l2KkqU/C4AIDWYoMyDs5yD/SxiiRbM9ez4h6uR3bIlSrGh0k7uWJYBsALAMCyjIIN6TqH8TZjCV8rzdi/uW0CGU7J1paAMPCkUgVhckl7tGCB17sxeZDD11oBxCnaEL7HP5EXfLeQufUkC7qOgr4Cx8uTwV/4FXoWK04kZ+Ug8Z18YOKic9DnAHjth9YAky+w/2gzThNRsYL58mQL/S3eV4M+5gXx8sPEiQykk69sBgQmFlsf2Dgl3GCSDv00m3ewlf1FtQJ/GPxd3lH1m2S1JctFf2KlMAYmlO6tf91HbEC+KfeHky7YsiO8C6B3uAN9DEYvu9qcklfyPF/bAhwb58N/RfIur1QX8kfjMv8AOGPa2nyoh1tGM+xbXjThtHD5v4j7DCAX94tAjN2XAqEi+Mtp74l5JFwi/B2/DmuiIA/+PYjEIOATvhZFXtMHCWlRfWd8XRYJw3LlkmQX7EjPyaSkg6SHLGm3yO1ungTgdgLkCPBB5M4Qd3zsy35qy0ry1VYj0N2nzHGmszHasW/4Th7Qdg5art8Vf0Cyxmg/0Lq4zSMfwdfNK9RFoSHXAc6zz+36z3X8sW/wgH/nsX/zwAzxAJ//szlZAbHw/1NWqeUJ6e4xiwHn8nVD4GgYwKsVxBHCZqGv1oAu1ZuCvf7EroignNkK/v9ctn/Mp3GpowHeGWUigSvhVex8yRCfDn4qS+7bgcU1HCd2jtGXNhNsPa1jOwT/3Dlh4oLh3/TVm68PYm12t3OKp2ve+SHJCavqp2GvnQWb8Y5fO3yTJ+UuD9FRMKeYJ9fhUncEyIUD+wrym8KYIuH6kCdNrTRPglLxxPrbssLHw+6Sv03rb9iLDsTfSkwdYukJfi9BBy5Rb13qqvkb9JbGhL3h8nRP9t7L2CfJD9bAcFzttvcaF6Km4seastTNZlhXDL+hNgw/qKuGoUR6HBhNs6nXlkszbjSDZthsxqrWqC/j+rJu6A1Vib7XuPBxHuMnuQu90ImfNjpQ8bBD+iNsF9hVFl9KNuwTmSebncoYZSDHiIqID/Hf1BxM3ye30aYTfql2B4KO+u6Q4qmqL4L47UM/EisiEdnm2PeS5H6c/Pb7YqvAjoDpU687aQebyVR04Y1Z8fajYqtGPuhO/Il8yXG1Zb8Nnx/Z31Shf5+ex/jv8fdDcU36WyGuZ/6N9o75SBhndBuro1tChTWBs0G/qKAYUUMBFWNFAfNeYwgvcnPcgAl0K1lJcx85ncrwxb4+PSfFNemPCteEUVmXYhV/lgv8psq7H/ncIPvbUQYyUC3mf7+poigglhsqsBg5bzG8LMl30UxjQxxoX3Ft9LdSrmydY/wX9qO4Jv2tZD77mpOFVj7XDxpBxqcJi+WoGSbqgnxusGuQYV2vm90WeecWXF+JJpHFqRwr4n6Fyug5rLEGgi/ui30qF1xZM8i03VxaQg54TDGtFsKkxoaNiPPaG9QzkLF8D0UH9F3eU/OTLewLy1dQcT/dgF7ffBGXURcbx3ZdD3zRaPezJpNWerchY8PGqnR0YwHhL+wQldeBNklujPqpbMKeybhbeVp74DM78KN/Drrj5K4+5EVy3mwjYSTRkBZ231inrTpKA9d5kDvVx6xof3vW3taTUgd6il3ACto5tGdP2VhgJVobFvhKfp32wTzwzlN6jxfpJJm6JORntpi/nOwXV5XZOi6L1ATRxTG+ZY+QJ/8Des/391Ob2VphDhGb74A3L08uyWJJt7kMf9Fk9Xiv4YfvDxaryjIGa0mpOziPLwSPGM2DOzLH6fiZzEmNd7L9hb3NEF+ATiKWBB83lpq72i/gU1kMXqZ7Ve0CPb7628N+93r8YwVw5nUbHwtgBeivAqKM0Kj5S1VphPUw8ptK2DSXywhbNOK6X48CLQr9uOEv63FUD2JNb/ihqcV+XQnqihb4sVxKagaabgaKsgzVZjNo1JpGXW0GS0WPl1pNbdRrRqT7ugbj4pR6TVEizQ8biqLERqyH5kelpF3eeD9+15cBcAfrfKA+2GCrmVgKSuzN6BoD5A2u9Jv6MChVoqVK1GtVf5/93kQJewglLsU9HUIjVg66RqS+asahmxJi6Wi7oGcFBAuvdqWXFbbHnd0tcy3mAMU2WIYx3yJUMzc62998jtN8+/bzekf13ZG2AP6hK/9hT8qPe1hEj4j9v1He+867BMVTA/howN4BvwAaaznc/e56se/1FOoUDohaM5jzv/0+yGIG8BX7gB6RNxAeE5yFtX53fXKTugl7PhEyUegR7ReEeHN26OJJ66/Cvz8+0zU0n7zMR3r1mKYA1Q8IncqlJV5SmgNMmScDKntKpSAboHxRfzfklA4eAABX7+29a4sfxNrjIZKN74ZwT01DvWMDjeuADrSQvpymEKp43bcMe4PCubNfqJjK6xxDGGOwQXcD+k7pVNIXTN+mwXyIPS1r7xHnq7G5utKza2rIz+ci2K4ZJ0YT/f1Fc9GhJuOEtoCl/Fj4nJcFPkm5ldIwEPINNriedj4nuBUqL047k9nMSnWxXoBhuEd4SGMOMg48BljXs/n7dB9sBMiWJadYyJ1eMW0DenvGQxcAL3ZRb3LJr3VAZvVx0l8tknBl2ODmFQorOs70+TGV7zmz9QVLUbBeGgd+vwFfMdVOkGsnl9sscH/eBvcrKZcBeJrctwyepuepsKthe7g3AF0hZAV3O95Ja+b3+s6k0+4EG3LJmKbHsg3uEcBa7FUBSPRIpd8djF+WP55yH/AU+r35xtx2TbsYkjrXsTKauhZLLaLuAlzpgs4cYc0O6jjs36kse4YVbh3s1XzEvq0n7K/lPZbWPMzHBT6cAEorg0du99Yp9spnYYYwgVIGB/uRwneAIKMLlkI8J7+HB8SuvA8vH9vR+2CbnXxNdIgMQhxKnT+aT7yXNy9XY3neE+luGIPJMeulexL0rIwe3wcmW4/8el7+xD5gUw9W+XmBYj9gLSGEmw4ekrTSd2Pe5/X6ADDvAnzDtBvRFW06V/vr8g2VxbDNAqEcyX9LlMKSUyRB7SLl0dr0V+3d01ZOIRjl9Fo1TVsZqxS+MV4mnvt2A4yDercjf0F2jbUM0NyWvRLjIq2Y+mQpC4XGJx+xybZSuQ97tfr3y2dvzSLkKZWfyqEkrkE624HnMEA+Mx5u8PLbN8M9Pp7lNJF2vsbaiYdCc/Q3ItzmPc2dcNt/wMNVz8rhYFv98mHf4jDiiskolnCYjvJzLbA/b+coP+i3LslxfpBPLvmgPwE/FvewN9xDH9llqU/G32BF9ptwJvVF9/KzJlyf2Di5jcLyjdAXtHNbUSZjvKP9GXNfQSE0n4ddJ+yGJfyFq97E/ZLdIJ4CTgCcsYBQvmJTHmTfLngAYQnIWQvPcZyCq11npdtRCrwAvEz+v8774cvYAPtBZ31rtkqJXrChq8XWPmEPJMjdwZumJXqf1jBWBnqnefugO9tzO/KyADlDWcbwbrHtqxhq2y+7Yt96Jb97GvNnnHmL2miGFqVA1tTfirL/0Cpki/BAxNKnWu2EoTBcng66JGsHu4vrM7CFZoOH9QbVuTb9a7GedX4uwO46KCufz8PpLOZS9yD/VZ5cIwzzOg7YKrYG4VeE7Ij9wUOCC212fM+jb8z9MQ/ZmsjHdtSgNxZ7fQEcAfikSm9prkLGk/UXNlKct8hUr9d+fubn7SJ3csltw1oFPAhx3bxfnM1A2X/ZoY9nMtYS/FbqDHO9O0h+G2bKX1OGmwlbDbCMm5/1mKzHfMwci6GOieurvKSMdPYRFzrd7Oi5porp5wj/f2o8RkV6RrbNzrt3sASG/aEQIz5lo4xsclG2Jp2nlrgCF+JamR3la11yW+ZpzYT4pSh4qBd8IDvoWb0HuOE0KMrQ/4+J/rcxUal/G9Ou4NfLLWvgz/eEpfNYBA9agwxEG8d2OpPxoBeymMkyJJqjK/hI6qXGEnVxv6Oijc5L8ogfCAOkYizE+9UPJvD2hOQEunQLZ3lsdqrQQe9+I/Z4jujcpvroA72wpy/YZjnoegqPQ8CWeGhTModaDZkcAH+PwAuWo8gwn+KkwZS3seVtea0di0vunF2pnANZ9i6JDWvisVXjXukR5Lzos08K3+ltWcsps7/tLsqg59BZhdlYbed8/i0wFaW+87MNtAbEnD6dqUBejHckz7qXYjsRxK6/vXk0FTIl1j+Y5u12Fez1DqvkZ1qEDUacAXLM7J7lsRicxaL8DBjn6fMu5zezMxnGVSmdWy6wzZCuYftkD/X4ItoGjoBts9+rArPN+DVMi2L5DMYs8C6z34VNmyv3Su38PMWOzgPCfh3A3g7ur5k9x9s+FTzrYD++4aF6Sn9SuxZ+sMPiLdP/53MHMHb3qDD/lLc6Y1o5i9gYILuTa+FDhP5I+Rhsw+1S/ujE4h+kBz+Ckl8rtQtATPOXdG8P62X2YDYC3468S3k+g89FNNe4HhZ5HTqTWrENLPUuxUrki9uHcvx0GXC8ifyvi7UFDAfgNWrTqtiqut29VO0XPVfamxvK+KXiW2i+XHeETw4kfSLZJRmp1Qtet3NcQqWnhxHH5dzGZdiC4onzOjkPyj6/vRPXWZs819HZBGQaYrruaMfWJtlkrrsT2KMQ5BfPiRPP0A7weGqoD4Xtnjiz7IHJD9s39FcQZ5t296cxF5ZSS74Lru2H+EEZOvsNfovKq4/87DeVyXj8y84Nkx1i9kVqT8Z9K+SNWljxTC7hVxF/YcypRfiBnROWcooW1bu2snR+jOfacC2ARfoaYUNe0srPIednGN/OnsJ8DeBIpGdH+KSLH3YxLIxtPZ2fv6azsDg/+JkNffgGSzJKcKXzWFqpRjG1SzEh4HjwCYeBOGeMGA7kTcgC0JdhiX3HeFU9Z35HR3M73cZ88YnZYrKBxZk5yzgUe4UlswmVDD8fl5XsMGbn/rbcjs/9Mv9A0wq/xTCo7ifJ0ow+2AM0KCHGzcj/KfgK0v32K7dl0rMyXW0uY7XdQp/UbFku8r3BfASsGXHtVeIB/QZ8wT7OQtdn9P8F5kC8SLKqD8t2O88NCZ0UPuKS+DlWa0u5bpbPlXHcoGTbCz+Vn9PkLYTsjKig1+gCNtoHvTXi536oYNm1A/Fjsv/4HGTpzCfaLSxP3thZPPG++BbEro+1hzHPEfGy64HnCMC+RtQ2PHvPn90dnolyqwJ4SvjM6hGjr+il+pzIWTGaMW6U6JXjSqS3I/kLwJIge0UupjtSYiqF5z5d5BQRk4INmCisNmeM8/x6ZwQYHWOAiI4PCN7gMa68bTf3T8VRCMxpV3JttHZ7ZX98DpnpC+C/cGeX/B6dl8bnRDuDKMFDXDR6K+RK5N5zn4B1E/yA10txPArWkU3Oz11TFzaM0UhYhs6I8hihlIMZPbQUllvIKnO2hF+DPTOVCX2TYlJgfsZvnjeiHM+KYeMKdnpQRCzTRXvJfRTEBmxs8GlXlregmHqENEzy/IugtY91kVo8ZbmpaFo66nINijZ7gRfwiNItdPBe/g2FO+eL759tL1pj5RoXyRTfB5E/mcyk+h22aLP7MhYr5n9PG55t1xws6Wd5zrgHmHE7YrVtlj/MfwPuOvBvTLx7FuYczhSO1x5zPTBty9sCVpd1XeRm+vButtCdq+eMXv1520W/5W3XdYHRC//FfFYFa1G7v1Qzp2M22P4L8TXVVrlvhtiJxa6/xYfMeu2riIHpuysW6WUtdvoZ+O4s1Md5Dh2P+SCuirCuZKWqyIGg/bTdstw48/4BaNCpzjVjNag8Z4fjrDFHk9eqkrBnn6ZuDey3eYtK+ZfM5HGSvL/18oe/WHzE8FNfwnpijT+P4UVrZinOHd/PSfB36YN3EHcBTpn08ONrkdYxBvIaKM7neroVR1uYHr3fz6qdEflv1roSXfl9iG+RJyg/nC70b/me0v3KPtJHz7qAKXsL8S0EbPlOKnbqmdsykaO6yTx4l/Nh45Vz7+7iozEFrwjfstagInccXY05lxteb0r3Ao99NZbIgy2n7QxzDD/Ytz+nV+kICfsGzpL0XtAzhRDSxaO5sw9oCfe8hoT2Er9Hk0buG8tTfOmLnJOvGecI255QFqZtFl+v8u90vK9B9Dg2ciT/+S7efZfHr+KDyrgYN34UP4+YvZqV6gn14phWWq5DAHZDXYR31yKH4biYazMvIg4rz+WsQ6xX946FvkhrL2Emy5PiX7A7Oq2lD+uimlSOnzbOi+dmGug78Gdyjm48/1zJy0O8sY86gp+AVTRnD75x7qMt0VnMC76i9uW4LK6s5O7VNP5ibJq/m6XBo/xBQbBH7ijz517mYPsi4AmwaZWxs5M/Z3HyO5pYbA32OC190PO7PMH1UuyafcyPqQu2ycG+Kucczcd1OZ8u8YPl4deIQ8WxrfdzVcba21ae93/2yL+MpXkxH6Ey/WfY8lbN59/dB/Dz2EeDGFTsJc9BYL6U1UyxP+JRnTmYB8CWfMBI8bO0vxXaMRfAvnWGOYN0BHqOY70EOuYf1pQLHfT6eEQf+89OE8X8c3bFuLm1CjBGmScrdsT2/jMR3/vwarM+ji1+o4740ntWzGdWk+6jnum+W1sxXctEPeER2xkhbkZa7++PhDGQtxPMa7gR8oznXkf7eDOrvNtGuSrGnrGc8kzL6h6bvx3qIxX2cuy5zvXTcR9xXzC+6Gzx+mTbxzbdZ3++z9h3UHAfaC3UqwJjnWCcLJRrSfyP8v/Ti3Tk70d6LuqajTx3peS45mvbghjvIbn9fki04UPyIQ2f2pErxjeti2ybx5KviT+jfdqqDW9JbfTSqknfHfyBvfhsbnpvv3DfPrclZR4kg1VLta1mMpS+/1SpLeX26ce8+MJWoi/7/TCs/X5YXH5brb/sh1nydG1dP+YN2QfEjjO0V3iUpVTXntM+PkixQ9Vm4R7chjhXj+kxYCOMNdZfzHnHJn219vvvYO/N8GUs/ObF13kOVTpqJPU25nnomU7/HmfU4+t8mv+DWHXD/fXjjHJf/cbUaeFxJfx/wJqgZ06Lck6U73nY0ZwQayB23y+nd/M/wCuT5r6T3/jZ96j4B47v5BywToyx9WtuQ6r5S9fIIkX0DeQ1pW+OhTixcxE8ZL6T56FXab4XX+RPiz1b5/m/D+Nj+dtviBt99pkZ8AGGhfH6gOZY53GjVM9gn51RRB2D+KaIb+vyvK0Uc00aon6fj7Gld6S8ppwLmFzznNsqlfNTdKTeeXx7zvM8LP9FOfBn/Ih3R3wjq78bXu09ylHZFn/y7TmWgy/lOdn3evGI7p1c5/jT79XBPBf+fc8if/hBHUWudx1Erh3Xl+OSPLdyeZ/jgTG+VT8p+xI2T7W3oiuPQZ/nEOsGH94u5KvF8ioFbkK+EW3FniJdRT75IHKCPGf+Cr79ImoG+XcFS3lv6VNDvG7tow+2RG1C9I3j52lGSilnK77fCr8dKb8i5ch3xRHLt9+IP8AOiHz1fpAfwfjP/wI5eFz0dmMAAA=="
CORE_FIX_PROBE_B64="Ly8gRGlzcG9zYWJsZSBjb250YWluZXIsIGxvb3BiYWNrIG9ubHksIHN5bnRoZXRpYyBjcmVkZW50aWFscywgbm8gTm9kZS9wYW5lbCBzdGF0ZS4KY29uc3QgYXNzZXJ0PXJlcXVpcmUoJ25vZGU6YXNzZXJ0L3N0cmljdCcpLGZzPXJlcXVpcmUoJ25vZGU6ZnMnKSxuZXQ9cmVxdWlyZSgnbm9kZTpuZXQnKSxkZ3JhbT1yZXF1aXJlKCdub2RlOmRncmFtJyk7CmNvbnN0IHtzcGF3bixzcGF3blN5bmN9PXJlcXVpcmUoJ25vZGU6Y2hpbGRfcHJvY2VzcycpLHtyYW5kb21VVUlELFg1MDlDZXJ0aWZpY2F0ZSxjcmVhdGVIYXNofT1yZXF1aXJlKCdub2RlOmNyeXB0bycpOwpjb25zdCBjZXJ0PWZzLnJlYWRGaWxlU3luYygnL3Byb2JlL2Z1bGxjaGFpbi5wZW0nLCd1dGY4Jyksa2V5PWZzLnJlYWRGaWxlU3luYygnL3Byb2JlL3ByaXZrZXkucGVtJywndXRmOCcpOwpjb25zdCBmaW5nZXJwcmludD1jcmVhdGVIYXNoKCdzaGEyNTYnKS51cGRhdGUobmV3IFg1MDlDZXJ0aWZpY2F0ZShjZXJ0KS5yYXcpLmRpZ2VzdCgnaGV4Jyk7CmNvbnN0IHByb2Nlc3Nlcz1bXSxzb2NrZXRzPW5ldyBTZXQoKTtjb25zdCBkZWxheT1tcz0+bmV3IFByb21pc2Uocj0+c2V0VGltZW91dChyLG1zKSk7CmZ1bmN0aW9uIHhyYXkoY29uZmlnKXsKIGNvbnN0IHA9c3Bhd24oJy91c3IvbG9jYWwvYmluL3hyYXknLFsncnVuJywnLWNvbmZpZycsJ3N0ZGluOiddLHtzdGRpbzpbJ3BpcGUnLCdwaXBlJywncGlwZSddfSk7cC5sb2dzPScnOwogcC5zdGRvdXQub24oJ2RhdGEnLGI9PntwLmxvZ3M9KHAubG9ncytiKS5zbGljZSgtNDAwMCl9KTtwLnN0ZGVyci5vbignZGF0YScsYj0+e3AubG9ncz0ocC5sb2dzK2IpLnNsaWNlKC00MDAwKX0pOwogcC5zdGRpbi5lbmQoSlNPTi5zdHJpbmdpZnkoY29uZmlnKSk7cHJvY2Vzc2VzLnB1c2gocCk7cmV0dXJuIHA7Cn0KYXN5bmMgZnVuY3Rpb24gc3RvcChwKXtpZihwLmV4aXRDb2RlPT09bnVsbCl7cC5raWxsKCdTSUdURVJNJyk7YXdhaXQgUHJvbWlzZS5yYWNlKFtuZXcgUHJvbWlzZShyPT5wLm9uY2UoJ2Nsb3NlJyxyKSksZGVsYXkoMTUwMCldKTtpZihwLmV4aXRDb2RlPT09bnVsbClwLmtpbGwoJ1NJR0tJTEwnKTt9fQpmdW5jdGlvbiBjbGllbnQoYXV0aCxwb3J0KXtyZXR1cm4geHJheSh7bG9nOntsb2dsZXZlbDonZXJyb3InfSxpbmJvdW5kczpbCiB7bGlzdGVuOicxMjcuMC4wLjEnLHBvcnQscHJvdG9jb2w6J2Rva29kZW1vLWRvb3InLHNldHRpbmdzOnthZGRyZXNzOicxMjcuMC4wLjEnLHBvcnQ6MTgwODAsbmV0d29yazondGNwJ319LAoge2xpc3RlbjonMTI3LjAuMC4xJyxwb3J0OnBvcnQrMTAscHJvdG9jb2w6J2Rva29kZW1vLWRvb3InLHNldHRpbmdzOnthZGRyZXNzOicxMjcuMC4wLjEnLHBvcnQ6MTgwODEsbmV0d29yazondWRwJ319CiBdLG91dGJvdW5kczpbe3Byb3RvY29sOidoeXN0ZXJpYScsc2V0dGluZ3M6e3ZlcnNpb246MixhZGRyZXNzOicxMjcuMC4wLjEnLHBvcnQ6MTg3NDN9LHN0cmVhbVNldHRpbmdzOntuZXR3b3JrOidoeXN0ZXJpYScsc2VjdXJpdHk6J3RscycsdGxzU2V0dGluZ3M6e3NlcnZlck5hbWU6J2xvY2FsaG9zdCcscGlubmVkUGVlckNlcnRTaGEyNTY6ZmluZ2VycHJpbnQsYWxwbjpbJ2gzJ119LGh5c3RlcmlhU2V0dGluZ3M6e3ZlcnNpb246MixhdXRofSxmaW5hbG1hc2s6e3F1aWNQYXJhbXM6e2Nvbmdlc3Rpb246J2Jicid9fX19XX0pO30KYXN5bmMgZnVuY3Rpb24gdGNwKHBvcnQsdXVpZCl7cmV0dXJuIG5ldyBQcm9taXNlKHJlc29sdmU9PnsKIGNvbnN0IHM9bmV0LmNvbm5lY3QocG9ydCwnMTI3LjAuMC4xJyk7c29ja2V0cy5hZGQocyk7Y29uc3QgbWFya2VyPSdwcm9iZS0nK3JhbmRvbVVVSUQoKTtsZXQgZG9uZT1mYWxzZSxkYXRhPUJ1ZmZlci5hbGxvYygwKTsKIGNvbnN0IHRpbWVyPXNldFRpbWVvdXQoKCk9PmZpbmlzaChmYWxzZSksMTgwMCk7CiBmdW5jdGlvbiBmaW5pc2gob2spe2lmKGRvbmUpcmV0dXJuO2RvbmU9dHJ1ZTtjbGVhclRpbWVvdXQodGltZXIpO3Mub2ZmKCdkYXRhJyxvbmRhdGEpO2lmKCFvaylzLmRlc3Ryb3koKTtyZXNvbHZlKHtvayxzfSk7fQogZnVuY3Rpb24gb25kYXRhKGIpe2RhdGE9QnVmZmVyLmNvbmNhdChbZGF0YSxiXSk7aWYoZGF0YS5pbmNsdWRlcyhCdWZmZXIuZnJvbShtYXJrZXIpKSlmaW5pc2godHJ1ZSk7fQogcy5vbignZGF0YScsb25kYXRhKTtzLm9uKCdlcnJvcicsKCk9PmZpbmlzaChmYWxzZSkpO3Mub24oJ2Nsb3NlJywoKT0+e3NvY2tldHMuZGVsZXRlKHMpO2ZpbmlzaChmYWxzZSl9KTsKIHMub24oJ2Nvbm5lY3QnLCgpPT57CiAgaWYodXVpZClzLndyaXRlKEJ1ZmZlci5jb25jYXQoW0J1ZmZlci5mcm9tKFswXSksQnVmZmVyLmZyb20odXVpZC5yZXBsYWNlQWxsKCctJywnJyksJ2hleCcpLEJ1ZmZlci5mcm9tKFswLDEsNzAsMTYwLDEsMTI3LDAsMCwxXSksQnVmZmVyLmZyb20obWFya2VyKV0pKTsKICBlbHNlIHMud3JpdGUobWFya2VyKTsKIH0pOwp9KTt9CmFzeW5jIGZ1bmN0aW9uIHBpbmcocyl7cmV0dXJuIG5ldyBQcm9taXNlKHJlc29sdmU9PnsKIGlmKHMuZGVzdHJveWVkKXJldHVybiByZXNvbHZlKGZhbHNlKTtjb25zdCBtYXJrZXI9cmFuZG9tVVVJRCgpO2xldCBkb25lPWZhbHNlLGRhdGE9QnVmZmVyLmFsbG9jKDApO2NvbnN0IHRpbWVyPXNldFRpbWVvdXQoKCk9PmZpbmlzaChmYWxzZSksMTIwMCk7CiBmdW5jdGlvbiBmaW5pc2gob2spe2lmKGRvbmUpcmV0dXJuO2RvbmU9dHJ1ZTtjbGVhclRpbWVvdXQodGltZXIpO3Mub2ZmKCdkYXRhJyxvbmRhdGEpO3Jlc29sdmUob2spO30KIGZ1bmN0aW9uIG9uZGF0YShiKXtkYXRhPUJ1ZmZlci5jb25jYXQoW2RhdGEsYl0pO2lmKGRhdGEuaW5jbHVkZXMoQnVmZmVyLmZyb20obWFya2VyKSkpZmluaXNoKHRydWUpO30KIHMub24oJ2RhdGEnLG9uZGF0YSk7cy53cml0ZShtYXJrZXIsZXJyPT57aWYoZXJyKWZpbmlzaChmYWxzZSl9KTsKfSk7fQphc3luYyBmdW5jdGlvbiB1ZHAocG9ydCl7cmV0dXJuIG5ldyBQcm9taXNlKHJlc29sdmU9PnsKIGNvbnN0IHM9ZGdyYW0uY3JlYXRlU29ja2V0KCd1ZHA0JyksbWFya2VyPUJ1ZmZlci5mcm9tKHJhbmRvbVVVSUQoKSk7bGV0IGRvbmU9ZmFsc2U7Y29uc3QgdGltZXI9c2V0VGltZW91dCgoKT0+ZmluaXNoKGZhbHNlKSwxMjAwKTsKIGZ1bmN0aW9uIGZpbmlzaChvayl7aWYoZG9uZSlyZXR1cm47ZG9uZT10cnVlO2NsZWFyVGltZW91dCh0aW1lcik7cy5jbG9zZSgpO3Jlc29sdmUob2spO30KIHMub24oJ2Vycm9yJywoKT0+ZmluaXNoKGZhbHNlKSk7cy5vbignbWVzc2FnZScsYj0+e2lmKGIuZXF1YWxzKG1hcmtlcikpZmluaXNoKHRydWUpfSk7cy5zZW5kKG1hcmtlcixwb3J0LCcxMjcuMC4wLjEnLGVycj0+e2lmKGVycilmaW5pc2goZmFsc2UpfSk7Cn0pO30KZnVuY3Rpb24gcmVtb3ZlKHRhZyxlbWFpbCl7CiBjb25zdCByPXNwYXduU3luYygnL3Vzci9sb2NhbC9iaW4veHJheScsWydhcGknLCdybXUnLCctLXNlcnZlcj0xMjcuMC4wLjE6MTg3NDAnLCctdGFnPScrdGFnLGVtYWlsXSx7ZW5jb2Rpbmc6J3V0ZjgnLHRpbWVvdXQ6ODAwMH0pOwogYXNzZXJ0KHIuc3RhdHVzPT09MCYmL1JlbW92ZWQgMSB1c2VyLy50ZXN0KHIuc3Rkb3V0KSwnUmVtb3ZhbCBBUEkgZGlkIG5vdCBjb25maXJtIG9uZSB1c2VyJyk7Cn0KKGFzeW5jKCk9PnsKIGNvbnN0IGVjaG89bmV0LmNyZWF0ZVNlcnZlcihzPT57c29ja2V0cy5hZGQocyk7cy5vbignZGF0YScsYj0+cy53cml0ZShiKSk7cy5vbignZXJyb3InLCgpPT57fSk7cy5vbignY2xvc2UnLCgpPT5zb2NrZXRzLmRlbGV0ZShzKSk7fSk7CiBjb25zdCB1ZHBlY2hvPWRncmFtLmNyZWF0ZVNvY2tldCgndWRwNCcpO3VkcGVjaG8ub24oJ21lc3NhZ2UnLChiLHIpPT51ZHBlY2hvLnNlbmQoYixyLnBvcnQsci5hZGRyZXNzKSk7CiBhd2FpdCBuZXcgUHJvbWlzZShyPT5lY2hvLmxpc3RlbigxODA4MCwnMTI3LjAuMC4xJyxyKSk7YXdhaXQgbmV3IFByb21pc2Uocj0+dWRwZWNoby5iaW5kKDE4MDgxLCcxMjcuMC4wLjEnLHIpKTsKIGNvbnN0IHJlcG9ydHM9W107bGV0IHJlc3VsdD0wOwogdHJ5e2ZvcihsZXQgcm91bmQ9MTtyb3VuZDw9Mztyb3VuZCsrKXsKICBjb25zdCBvbGQ9cmFuZG9tVVVJRCgpLGZyZXNoPXJhbmRvbVVVSUQoKTsKICBjb25zdCBzZXJ2ZXI9eHJheSh7bG9nOntsb2dsZXZlbDonZXJyb3InfSxhcGk6e3RhZzonYXBpJyxzZXJ2aWNlczpbJ0hhbmRsZXJTZXJ2aWNlJ119LGluYm91bmRzOlsKICAge3RhZzonYXBpLWluJyxsaXN0ZW46JzEyNy4wLjAuMScscG9ydDoxODc0MCxwcm90b2NvbDonZG9rb2RlbW8tZG9vcicsc2V0dGluZ3M6e2FkZHJlc3M6JzEyNy4wLjAuMSd9fSwKICAge3RhZzoncHJvYmUtaHknLGxpc3RlbjonMTI3LjAuMC4xJyxwb3J0OjE4NzQzLHByb3RvY29sOidoeXN0ZXJpYScsc2V0dGluZ3M6e3ZlcnNpb246MixjbGllbnRzOlt7YXV0aDpvbGQsZW1haWw6J3Byb2JlLW9sZCd9LHthdXRoOmZyZXNoLGVtYWlsOidwcm9iZS1uZXcnfV19LHN0cmVhbVNldHRpbmdzOntuZXR3b3JrOidoeXN0ZXJpYScsc2VjdXJpdHk6J3RscycsdGxzU2V0dGluZ3M6e2FscG46WydoMyddLGNlcnRpZmljYXRlczpbe2NlcnRpZmljYXRlOmNlcnQudHJpbSgpLnNwbGl0KCdcbicpLGtleTprZXkudHJpbSgpLnNwbGl0KCdcbicpfV19LGh5c3RlcmlhU2V0dGluZ3M6e3ZlcnNpb246Mn0sZmluYWxtYXNrOntxdWljUGFyYW1zOntjb25nZXN0aW9uOidiYnInfX19fSwKICAge3RhZzoncHJvYmUtdmxlc3MnLGxpc3RlbjonMTI3LjAuMC4xJyxwb3J0OjE4NzQxLHByb3RvY29sOid2bGVzcycsc2V0dGluZ3M6e2RlY3J5cHRpb246J25vbmUnLGNsaWVudHM6W3tpZDpvbGQsZW1haWw6J3ZsZXNzLW9sZCd9LHtpZDpmcmVzaCxlbWFpbDondmxlc3MtbmV3J31dfSxzdHJlYW1TZXR0aW5nczp7bmV0d29yazondGNwJyxzZWN1cml0eTonbm9uZSd9fQogIF0sb3V0Ym91bmRzOlt7dGFnOidkaXJlY3QnLHByb3RvY29sOidmcmVlZG9tJyxzZXR0aW5nczp7ZmluYWxSdWxlczpbe2FjdGlvbjonYWxsb3cnLGlwOlsnMTI3LjAuMC4xLzMyJ10scG9ydDonMTgwODAsMTgwODEnfV19fV0scm91dGluZzp7cnVsZXM6W3t0eXBlOidmaWVsZCcsaW5ib3VuZFRhZzpbJ2FwaS1pbiddLG91dGJvdW5kVGFnOidhcGknfV19fSk7CiAgY29uc3QgYT1jbGllbnQob2xkLDE4ODAxKSxiPWNsaWVudChmcmVzaCwxODgwMik7YXdhaXQgZGVsYXkoODAwKTsKICBjb25zdCBvbGRDb25uPWF3YWl0IHRjcCgxODgwMSksbmV3Q29ubj1hd2FpdCB0Y3AoMTg4MDIpOwogIGFzc2VydChvbGRDb25uLm9rJiZuZXdDb25uLm9rLCdTeW50aGV0aWMgaW5pdGlhbCBUQ1AgZmFpbGVkOiAnK3NlcnZlci5sb2dzKycgJythLmxvZ3MrJyAnK2IubG9ncyk7CiAgYXNzZXJ0KGF3YWl0IHVkcCgxODgxMSksJ1N5bnRoZXRpYyBpbml0aWFsIFVEUCBmYWlsZWQnKTsKICBjb25zdCB2QmVmb3JlPWF3YWl0IHRjcCgxODc0MSxvbGQpO2Fzc2VydCh2QmVmb3JlLm9rLCdTeW50aGV0aWMgVkxFU1MgaW5pdGlhbCBmYWlsZWQnKTt2QmVmb3JlLnMuZGVzdHJveSgpOwogIHJlbW92ZSgncHJvYmUtaHknLCdwcm9iZS1vbGQnKTsKICBjb25zdCBoZWxkUGFzc2VzPWF3YWl0IHBpbmcob2xkQ29ubi5zKSxuZXdPbGRTdHJlYW09YXdhaXQgdGNwKDE4ODAxKTtuZXdPbGRTdHJlYW0ucy5kZXN0cm95KCk7CiAgY29uc3Qgb2xkVWRwUGFzc2VzPWF3YWl0IHVkcCgxODgxMSksb3RoZXJIZWxkV29ya3M9YXdhaXQgcGluZyhuZXdDb25uLnMpLG90aGVyTmV3PWF3YWl0IHRjcCgxODgwMik7b3RoZXJOZXcucy5kZXN0cm95KCk7CiAgYXNzZXJ0KG90aGVySGVsZFdvcmtzJiZvdGhlck5ldy5vaywnVW5yZXZva2VkIEh5c3RlcmlhIHVzZXIgYWZmZWN0ZWQnKTsKICBpZihoZWxkUGFzc2VzfHxuZXdPbGRTdHJlYW0ub2t8fG9sZFVkcFBhc3Nlcyl7cmVwb3J0cy5wdXNoKHtyb3VuZCxyZXZvY2F0aW9uUGFzczpmYWxzZSxoZWxkUGFzc2VzLG5ld09sZFN0cmVhbVBhc3NlczpuZXdPbGRTdHJlYW0ub2ssb2xkVWRwUGFzc2VzLG90aGVyS2V5V29ya3M6dHJ1ZX0pO3Jlc3VsdD00MjticmVhazt9CiAgYXdhaXQgc3RvcChhKTtjb25zdCBmcmVzaE9sZENsaWVudD1jbGllbnQob2xkLDE4ODAxKTthd2FpdCBkZWxheSg1MDApO2NvbnN0IGZyZXNoT2xkPWF3YWl0IHRjcCgxODgwMSk7ZnJlc2hPbGQucy5kZXN0cm95KCk7YXNzZXJ0KCFmcmVzaE9sZC5vaywnUmV2b2tlZCBjcmVkZW50aWFsIGF1dGhlbnRpY2F0ZWQgYWdhaW4nKTsKICByZW1vdmUoJ3Byb2JlLXZsZXNzJywndmxlc3Mtb2xkJyk7Y29uc3Qgdk9sZD1hd2FpdCB0Y3AoMTg3NDEsb2xkKSx2TmV3PWF3YWl0IHRjcCgxODc0MSxmcmVzaCk7dk9sZC5zLmRlc3Ryb3koKTt2TmV3LnMuZGVzdHJveSgpOwogIGFzc2VydCghdk9sZC5vayYmdk5ldy5vaywnVkxFU1MgYXV0aGVudGljYXRpb24gcmVncmVzc2lvbicpOwogIHJlcG9ydHMucHVzaCh7cm91bmQscmV2b2NhdGlvblBhc3M6dHJ1ZSxoZWxkU3RyZWFtQ2xvc2VkOnRydWUsb2xkTmV3U3RyZWFtUmVqZWN0ZWQ6dHJ1ZSxvbGRVZHBSZWplY3RlZDp0cnVlLGZyZXNoT2xkUmVqZWN0ZWQ6dHJ1ZSxvdGhlcktleVdvcmtzOnRydWUsdmxlc3NSZWdyZXNzaW9uUGFzczp0cnVlfSk7CiAgb2xkQ29ubi5zLmRlc3Ryb3koKTtuZXdDb25uLnMuZGVzdHJveSgpO2Zvcihjb25zdCBwIG9mIFtzZXJ2ZXIsZnJlc2hPbGRDbGllbnQsYl0pYXdhaXQgc3RvcChwKTsKIH19ZmluYWxseXtmb3IoY29uc3QgcCBvZiBwcm9jZXNzZXMpYXdhaXQgc3RvcChwKTtmb3IoY29uc3QgcyBvZiBzb2NrZXRzKXMuZGVzdHJveSgpO2VjaG8uY2xvc2UoKTt1ZHBlY2hvLmNsb3NlKCk7fQogY29uc29sZS5sb2coSlNPTi5zdHJpbmdpZnkoe3Jldm9jYXRpb25QYXNzOnJlc3VsdD09PTAscmVwb3J0c30pKTtwcm9jZXNzLmV4aXRDb2RlPXJlc3VsdDsKfSkoKS5jYXRjaChlPT57Zm9yKGNvbnN0IHAgb2YgcHJvY2Vzc2VzKWlmKHAuZXhpdENvZGU9PT1udWxsKXAua2lsbCgnU0lHS0lMTCcpO2NvbnNvbGUuZXJyb3IoSlNPTi5zdHJpbmdpZnkoe3Jldm9jYXRpb25QYXNzOmZhbHNlLGluZnJhc3RydWN0dXJlRXJyb3I6ZS5tZXNzYWdlfSkpO3Byb2Nlc3MuZXhpdCgyKTt9KTsK"
CORE_FIX_BUILD_DIR=""
CORE_REVOCATION_MODE=""
CORE_REVOCATION_SHA256=""
CORE_BASE_IMAGE=""
CORE_BASE_IMAGE_ID=""

core_fix_architecture() {
  case "${1:-$(uname -m)}" in
    x86_64|amd64) printf amd64 ;;
    aarch64|arm64) printf arm64 ;;
    *) die "Hysteria guard: поддерживаются только linux/amd64 и linux/arm64." ;;
  esac
}

cleanup_core_fix_build() {
  local cid_file="" cid="" scope=""
  [[ -n "$CORE_FIX_BUILD_DIR" && "$CORE_FIX_BUILD_DIR" == /var/tmp/remnanode-hy-build.* && -d "$CORE_FIX_BUILD_DIR" ]] || return 0
  for cid_file in "$CORE_FIX_BUILD_DIR/probe.cid" "$CORE_FIX_BUILD_DIR/build.cid"; do
    [[ -r "$cid_file" ]] || continue
    cid="$(tr -d '\r\n' <"$cid_file")"
    [[ "$cid" =~ ^[a-f0-9]{64}$ ]] || continue
    scope="$(docker inspect --format '{{index .Config.Labels "io.tokervpn.installer-scope"}}' "$cid" 2>/dev/null || true)"
    [[ "$scope" != core-revocation-selftest && "$scope" != core-revocation-build ]] || \
      docker rm -f "$cid" >/dev/null 2>&1 || true
  done
  rm -rf -- "$CORE_FIX_BUILD_DIR"
  CORE_FIX_BUILD_DIR=""
}

write_core_revocation_probe() {
  local probe_dir="$1"
  install -d -m 0700 "$probe_dir"
  python3 - "$probe_dir/selftest.cjs" "$CORE_FIX_PROBE_B64" <<'PY'
import base64,pathlib,sys
pathlib.Path(sys.argv[1]).write_bytes(base64.b64decode(sys.argv[2],validate=True))
PY
  openssl req -x509 -newkey rsa:2048 -sha256 -nodes -days 1 \
    -subj /CN=localhost -addext subjectAltName=DNS:localhost \
    -keyout "$probe_dir/privkey.pem" -out "$probe_dir/fullchain.pem" >/dev/null 2>&1
  chmod 0600 "$probe_dir/privkey.pem" "$probe_dir/fullchain.pem" "$probe_dir/selftest.cjs"
}

core_revocation_probe_image() {
  local image="$1" output="$2"
  rm -f -- "$CORE_FIX_BUILD_DIR/probe.cid"
  timeout --kill-after=10s 120s docker run --rm \
    --cidfile "$CORE_FIX_BUILD_DIR/probe.cid" \
    --label io.tokervpn.installer-scope=core-revocation-selftest \
    --network none --user 0:0 --read-only --cap-drop ALL --security-opt no-new-privileges \
    --pids-limit 64 --cpus 1 --memory 256m \
    --tmpfs /tmp:rw,nosuid,noexec,size=32m \
    -v "$CORE_FIX_BUILD_DIR/probe:/probe:ro" \
    --entrypoint node "$image" /probe/selftest.cjs >"$output" 2>&1
}

apply_core_revocation_overlay() {
  local source_dir="$1"
  python3 - "$source_dir" "$CORE_FIX_OVERLAY_SHA256" "$CORE_FIX_OVERLAY_B64" <<'PY'
import base64,gzip,hashlib,json,pathlib,sys
root=pathlib.Path(sys.argv[1]);encoded=base64.b64decode(sys.argv[3],validate=True)
if hashlib.sha256(encoded).hexdigest()!=sys.argv[2]:raise SystemExit('Embedded core overlay checksum mismatch')
files=json.loads(gzip.decompress(encoded))
expected={'common/protocol/user.go','common/protocol/revocable_sessions.go','common/protocol/revocable_sessions_test.go','proxy/hysteria/account/config.go','proxy/hysteria/account/revocation_test.go','transport/internet/hysteria/hub.go'}
if set(files)!=expected:raise SystemExit('Unexpected core overlay paths')
for name,entry in files.items():
 path=root/name
 if entry['before'] is None:
  if path.exists():raise SystemExit('Overlay new file already exists: '+name)
 elif not path.is_file() or hashlib.sha256(path.read_bytes()).hexdigest()!=entry['before']:
  raise SystemExit('Unsupported Xray source layout: '+name)
 raw=base64.b64decode(entry['content'],validate=True)
 if hashlib.sha256(raw).hexdigest()!=entry['after']:raise SystemExit('Overlay content mismatch: '+name)
for name,entry in files.items():(root/name).write_bytes(base64.b64decode(entry['content'],validate=True))
PY
}

prepare_hysteria_revocation_guard() {
  local arch="" image_arch="" stock_version="" rc=0 cached="" key="" cache_label=""
  local build_memory=0 build_memory_swap=0 build_cpu=1 available_mb=0 swap_free_mb=0 memory_budget_mb=0 free_mb=0 binary_sha=""
  local original_image="$SELECTED_IMAGE" original_id="$SELECTED_IMAGE_ID"
  arch="$(core_fix_architecture)"
  image_arch="$(docker image inspect --format '{{.Architecture}}' "$original_id")"
  [[ "$image_arch" == "$arch" ]] || die "Архитектура image $image_arch не совпадает с нодой $arch."
  CORE_BASE_IMAGE="$original_image"
  CORE_BASE_IMAGE_ID="$original_id"
  CORE_FIX_BUILD_DIR="$(mktemp -d /var/tmp/remnanode-hy-build.XXXXXX)"
  chmod 0700 "$CORE_FIX_BUILD_DIR"
  write_core_revocation_probe "$CORE_FIX_BUILD_DIR/probe"
  log "Hysteria guard: проверяю отзыв TCP/UDP и повторное подключение на изолированном loopback."
  if core_revocation_probe_image "$original_id" "$CORE_FIX_BUILD_DIR/upstream-probe.json"; then
    CORE_REVOCATION_MODE=upstream-verified
    CORE_REVOCATION_SHA256="$(docker run --rm --network none --cap-drop ALL --entrypoint sha256sum "$original_id" /usr/local/bin/xray | awk '{print $1}')"
    [[ "$CORE_REVOCATION_SHA256" =~ ^[a-f0-9]{64}$ ]] || die "Не удалось проверить checksum официального ядра."
    install -m 0600 "$CORE_FIX_BUILD_DIR/upstream-probe.json" "$BACKUP_DIR/core-revocation-selftest.json"
    log "Официальное ядро уже корректно отзывает соединения: три прогона пройдены."
    cleanup_core_fix_build
    return 0
  else
    rc=$?
  fi
  if (( rc != 42 )); then
    install -m 0600 "$CORE_FIX_BUILD_DIR/upstream-probe.json" "$BACKUP_DIR/core-revocation-error.log"
    die "Не удалось достоверно проверить Hysteria (код $rc). Работающая нода не будет заменена непроверенным ядром."
  fi
  stock_version="$(docker run --rm --network none --entrypoint xray "$original_id" version | first_line)"
  [[ "$stock_version" == *"Xray 26.7.28 "* && "$stock_version" =~ [[:space:]]5ca6f4b[[:space:]] ]] || \
    die "Обнаружена ошибка отзыва в неизвестном ядре: $stock_version. Автоматическое понижение версии запрещено; нужен патч для этой версии."
  key="${NODE_VERSION}-${original_id#sha256:}-$arch-${CORE_FIX_OVERLAY_SHA256:0:12}"
  cached="remnanode-hysteria-revoke:${key:0:120}"
  if docker image inspect "$cached" >/dev/null 2>&1; then
    log "Проверяю сохранённое ядро без повторной сборки."
    cache_label="$(docker image inspect --format '{{index .Config.Labels "io.tokervpn.revocation.base"}}' "$cached")"
    [[ "$cache_label" == "$original_id" ]] || die "Неверная provenance кешированного образа исправления."
    [[ "$(docker image inspect --format '{{index .Config.Labels "io.tokervpn.revocation.overlay"}}' "$cached")" == "$CORE_FIX_OVERLAY_SHA256" ]] || die "Неверный patch ID кешированного образа."
    binary_sha="$(docker image inspect --format '{{index .Config.Labels "io.tokervpn.revocation.sha256"}}' "$cached")"
  else
    (( RESUME_TLS == 0 )) || die "Нет готового ядра для этой версии и архитектуры. Сборка отключена. Запустите обычную установку."
    available_mb="$(awk '/MemAvailable:/ {print int($2/1024)}' /proc/meminfo)"
    swap_free_mb="$(awk '/SwapFree:/ {print int($2/1024)}' /proc/meminfo)"
    [[ "$available_mb" =~ ^[0-9]+$ && "$swap_free_mb" =~ ^[0-9]+$ ]] || \
      die "Не удалось определить доступную RAM/swap для сборки."
    memory_budget_mb=$((available_mb + swap_free_mb))
    (( memory_budget_mb >= 768 )) || \
      die "Для первой сборки исправления нужны минимум 768 MiB доступной RAM+swap; сейчас ${memory_budget_mb}MiB."
    build_memory=$((available_mb / 2));(( build_memory >= 512 )) || build_memory=512
    (( build_memory <= 1536 )) || build_memory=1536
    build_memory_swap="$build_memory"
    if (( swap_free_mb > 0 )); then
      build_memory_swap=$((build_memory + swap_free_mb))
      (( build_memory_swap <= 1536 )) || build_memory_swap=1536
    fi
    build_cpu="$(nproc)";(( build_cpu <= 2 )) || build_cpu=2
    measure_filesystem "$CORE_FIX_BUILD_DIR" free_mb
    [[ "$free_mb" =~ ^[0-9]+$ ]] && (( free_mb >= 3500 )) || die "Для первой сборки нужны 3.5 GiB свободного места."
    log "Собираю исправленное ядро для $arch: до $build_cpu CPU, ${build_memory}MiB RAM, лимит RAM+swap ${build_memory_swap}MiB."
    curl --proto '=https' --tlsv1.2 -fL --retry 3 --retry-delay 2 --connect-timeout 15 --max-time 180 \
      "https://codeload.github.com/XTLS/Xray-core/tar.gz/$CORE_FIX_COMMIT" -o "$CORE_FIX_BUILD_DIR/source.tgz"
    printf '%s  %s\n' "$CORE_FIX_SOURCE_SHA256" "$CORE_FIX_BUILD_DIR/source.tgz" | sha256sum -c - >/dev/null
    install -d -m 0700 "$CORE_FIX_BUILD_DIR/source" "$CORE_FIX_BUILD_DIR/image"
    tar -xzf "$CORE_FIX_BUILD_DIR/source.tgz" --strip-components=1 -C "$CORE_FIX_BUILD_DIR/source"
    apply_core_revocation_overlay "$CORE_FIX_BUILD_DIR/source"
    docker pull "$CORE_FIX_BUILDER"
    # The DNS reflection guard intentionally blocks bridged FORWARD DNS.
    # Give this capability-restricted build process the same resolver path
    # as host processes; do not relax the running node's firewall.
    timeout --kill-after=20s 1800s docker run --rm --network host \
      --cidfile "$CORE_FIX_BUILD_DIR/build.cid" --label io.tokervpn.installer-scope=core-revocation-build \
      --cap-drop ALL --security-opt no-new-privileges --pids-limit 128 \
      --cpus "$build_cpu" --memory "${build_memory}m" --memory-swap "${build_memory_swap}m" \
      -e CGO_ENABLED=0 -e GOTOOLCHAIN=local -e GOENV=off -e GOMAXPROCS="$build_cpu" \
      -e GOMEMLIMIT="$((build_memory - 128))MiB" \
      -e 'GOPROXY=https://proxy.golang.org|direct' -e GOSUMDB=off -e GOFLAGS=-mod=readonly \
      -v "$CORE_FIX_BUILD_DIR/source:/src:rw" -v "$CORE_FIX_BUILD_DIR/image:/out:rw" -w /src \
      "$CORE_FIX_BUILDER" sh -ec '
        downloaded=0
        attempt=1
        while [ "$attempt" -le 3 ]; do
          if go mod download; then
            downloaded=1
            break
          fi
          sleep $((attempt * 5))
          attempt=$((attempt + 1))
        done
        [ "$downloaded" -eq 1 ]
        go test -p 1 -count=3 ./common/protocol ./proxy/hysteria/account
        go build -p 1 -trimpath -buildvcs=false -ldflags "-s -w -X github.com/xtls/xray-core/core.build=tokervpn-hy-revoke-v1-5ca6f4b" -o /out/xray ./main
      ' >"$CORE_FIX_BUILD_DIR/build.log" 2>&1 || {
        install -m 0600 "$CORE_FIX_BUILD_DIR/build.log" "$BACKUP_DIR/core-revocation-build.log"
        die "Сборка исправленного ядра не прошла. Подробности: $BACKUP_DIR/core-revocation-build.log"
      }
    binary_sha="$(sha256sum "$CORE_FIX_BUILD_DIR/image/xray" | awk '{print $1}')"
    [[ "$binary_sha" =~ ^[a-f0-9]{64}$ ]] || die "Checksum нового ядра не определён."
    chmod 0755 "$CORE_FIX_BUILD_DIR/image/xray"
    [[ "$(docker image inspect --format '{{.Id}}' "$original_image")" == "$original_id" ]] || die "Официальный image tag изменился во время сборки."
    printf 'FROM %s\nCOPY xray /usr/local/bin/xray\nLABEL io.tokervpn.revocation.base="%s" io.tokervpn.revocation.overlay="%s" io.tokervpn.revocation.sha256="%s"\n' \
      "$original_image" "$original_id" "$CORE_FIX_OVERLAY_SHA256" "$binary_sha" >"$CORE_FIX_BUILD_DIR/image/Dockerfile"
    docker build --network none --pull=false -t "$cached" "$CORE_FIX_BUILD_DIR/image" >"$CORE_FIX_BUILD_DIR/image-build.log" 2>&1 || {
      install -m 0600 "$CORE_FIX_BUILD_DIR/image-build.log" "$BACKUP_DIR/core-revocation-image-build.log"
      die "Не удалось собрать производный образ с исправленным ядром."
    }
  fi
  # Apply the same base layer check on both a cache hit and a fresh build.
  docker image inspect "$original_id" "$cached" >"$CORE_FIX_BUILD_DIR/image-inspect.json"
  python3 - "$CORE_FIX_BUILD_DIR/image-inspect.json" <<'PY'
import json,sys
base,fixed=json.load(open(sys.argv[1]))
if fixed['RootFS']['Layers'][:-1]!=base['RootFS']['Layers']:raise SystemExit('Derived Node base layers changed')
PY
  [[ "$binary_sha" =~ ^[a-f0-9]{64}$ ]] || die "Нет доказанного checksum исправленного ядра."
  [[ "$(docker run --rm --network none --entrypoint sha256sum "$cached" /usr/local/bin/xray | awk '{print $1}')" == "$binary_sha" ]] || die "Checksum ядра образа не совпадает с метаданными."
  log "Проверяю готовый образ: три прогона TCP, UDP, нового подключения и VLESS."
  if ! core_revocation_probe_image "$cached" "$CORE_FIX_BUILD_DIR/fixed-probe.json"; then
    install -m 0600 "$CORE_FIX_BUILD_DIR/fixed-probe.json" "$BACKUP_DIR/core-revocation-error.log"
    die "Исправленный образ не прошёл сетевой self-test. Замена ноды отменена."
  fi
  install -m 0600 "$CORE_FIX_BUILD_DIR/fixed-probe.json" "$BACKUP_DIR/core-revocation-selftest.json"
  SELECTED_IMAGE="$cached"
  SELECTED_IMAGE_ID="$(docker image inspect --format '{{.Id}}' "$cached")"
  CORE_REVOCATION_MODE=patched-verified
  CORE_REVOCATION_SHA256="$binary_sha"
  log "Hysteria guard готов: три сетевых прогона успешны; образ $SELECTED_IMAGE."
  cleanup_core_fix_build
}

verify_core_revocation_guard_runtime() {
  local runtime_sha=""
  [[ "$CORE_REVOCATION_SHA256" =~ ^[a-f0-9]{64}$ ]] || die "Отзыв Hysteria не подтверждён подготовкой image."
  runtime_sha="$(docker exec remnanode sha256sum /usr/local/bin/rw-core | awk '{print $1}')"
  [[ "$runtime_sha" == "$CORE_REVOCATION_SHA256" ]] || \
    die "Панель/конфигурация подменила проверенное ядро. Runtime checksum не совпадает; нужен отдельный совместимый патч."
  log "Runtime Hysteria guard: $CORE_REVOCATION_MODE; checksum подтверждён."
}

# Templates are public. Runtime bindings are private to the monitor and this node.
PROFILE_SCOPE_MODULE_SHA256="300425cade8df24d3fb6c8453df729edf5e034587d233b4a98c39a3ebee3b45f"
PROFILE_SCOPE_BASE_SHA256="872939c73c2d09540e795bb320c18d1b30d7bf808da6262beaa6065cc714cee8"
PROFILE_SCOPE_PATCHED_SHA256="c6e630044890829ad43323bf6db8ace5c08efb6d62ddbe0f1cc2c0135aea2bce"

PROFILE_SCOPE_MULTI_SHA256="3265e1a2dfcf6623fd91ca435a5f0151fabb113e5c9a661d80f067a4e8b44934"
PROFILE_SCOPE_PIN=""
PROFILE_SCOPE_EXPECTED=""
PEER_UPDATE_SHA256="3bd40ed42eadcb3c8949cd75b9bf546641dca8b2d611209805ace5feb8f5fc6d"

PROFILE_BINDING=""
PROFILE_MODE=""
WATCH_ENTRY=""
WATCH_EXIT=""
WATCH_DOMAIN=""

fetch_private_binding() (
  local tmp
  tmp="$(mktemp -d)" || exit 1
  trap 'rm -rf -- "$tmp"' EXIT
  chmod 0700 "$tmp" || exit 1
  fetch_verified_module monitor_peer_networks.py "$tmp/monitor_peer_networks.py" "$NETWORK_MODULE_SHA256" || exit 1
  fetch_verified_module remnanode-ssh-peers-pull "$tmp/pull" "$PULL_MODULE_SHA256" || exit 1
  printf '%s' "$SECRET_VALUE" | timeout 100 python3 -IB -c '
import runpy, sys
sys.path.insert(0,sys.argv.pop(1))
runpy.run_path(sys.path[0]+"/pull",run_name="__main__")
' "$tmp" scope "$MONITOR_AUTO_PANEL"
)

# Migrate only a byte-verified, already installed module. Never execute it.
recover_installed_binding() (
  local tmp
  tmp="$(mktemp -d)" || exit 1
  trap 'rm -rf -- "$tmp"' EXIT
  chmod 0700 "$tmp" || exit 1
  require_trusted_root_file "$SSH_PEERS_NODE_IP"
  timeout 12 docker cp remnanode:/opt/app/dist/tokervpn-profile-scope.cjs "$tmp/installed" || exit 1
  python3 -I - "$tmp/installed" "$SSH_PEERS_NODE_IP" "$TRANSPORT_SCRIPT" \
    "$PROFILE_SCOPE_MODULE_SHA256" "$PROFILE_SCOPE_MULTI_SHA256" \
    "778645b91e4b9d8641fb956b300aca840604d80f22b6567585d75e454d35d9ec" "93ee808a1f4ea7ab2c56b2a510eb0e4caf658ffe6884b59c5b3cc12f363ea858" <<'PY'
import ast, hashlib, ipaddress, re, stat, sys
from pathlib import Path
module, identity, watch = map(Path, sys.argv[1:4])
def safe_bytes(path):
    st = path.lstat()
    if not stat.S_ISREG(st.st_mode) or st.st_uid or st.st_mode & 0o022 or st.st_size > 65536:
        raise ValueError('unsafe migration source')
    return path.read_bytes()
def digest(data):
    return hashlib.sha256(data).hexdigest()
addr = ipaddress.IPv4Address(safe_bytes(identity).decode('ascii').strip())
if not addr.is_global or addr.is_multicast:
    raise ValueError('invalid binding address')
data = safe_bytes(module)
pin, = re.findall(rb"(?m)^const (?:target = |pin=)'([0-9a-f]{64})';$", data)
template = data.replace(pin, b'__NODE_PIN__', 1)
mode = dict(zip(sys.argv[4:7], ['single', 'multi', 'compare']))[digest(template)]
result = [digest(str(addr).encode()), mode, pin.decode(), digest(data)]
if watch.exists() or watch.is_symlink():
    code = safe_bytes(watch)
    if digest(code) == sys.argv[7]:
        values = ast.literal_eval(re.search(rb'(?m)^ENTRY_HASH,EXIT_HASH,DOMAIN_HASH=(.+)$', code)[1].decode())
        if len(values) != 3 or result[0] not in values[:2]:
            raise ValueError('invalid transport binding')
        result.extend(values)
print(' '.join(result))
PY
)

load_private_binding() {
  local data="" cached="" tmp=""
  PROFILE_BINDING=""
  if [[ -e "$PROFILE_SCOPE_FILE" || -L "$PROFILE_SCOPE_FILE" ]]; then
    require_trusted_root_file "$PROFILE_SCOPE_FILE"
    [[ "$(stat -c %a "$PROFILE_SCOPE_FILE")" == 600 && "$(stat -c %s "$PROFILE_SCOPE_FILE")" -le 512 ]] ||
      die "Неверные права или размер локальной привязки."
    cached="$(cat "$PROFILE_SCOPE_FILE")"
  fi
  select_monitor_panel
  if [[ -n "$MONITOR_AUTO_PANEL" ]]; then
    if ! data="$(fetch_private_binding 2>/dev/null)"; then
      warn "Не удалось получить индивидуальную настройку. Проверяю локальную копию."
      data="$cached"
    fi
  else
    data="$cached"
  fi
  if [[ "$data" == legacy ]]; then data="$cached"; fi
  if [[ "$data" == native ]]; then
    if [[ -n "$cached" ]] || { [[ -f "$COMPOSE_FILE" ]] && grep -Fq 'remnanode-profile-scope:' "$COMPOSE_FILE"; }; then
      die "Мониторинг не подтвердил действующую привязку. Проверьте регистрацию ноды."
    fi
    return 0
  fi
  if [[ -z "$data" ]]; then
    if [[ -f "$COMPOSE_FILE" ]] && grep -Fq 'remnanode-profile-scope:' "$COMPOSE_FILE"; then
      if ! data="$(recover_installed_binding 2>/dev/null)" || [[ -z "$data" ]]; then
        die "Локальный модуль не удалось проверить. Установленная конфигурация сохранена."
      fi
    else
      return 0
    fi
  fi
  PROFILE_BINDING="$data"
  if ! profile_scope_target; then
    PROFILE_BINDING=""
    die "Привязка не соответствует локальной ноде."
  fi
  if [[ "$data" != "$cached" ]]; then
    local parent
    parent="$(dirname "$PROFILE_SCOPE_FILE")"
    [[ -d "$parent" ]] || install -d -m 0755 "$parent"
    [[ ! -L "$parent" && "$(stat -c %u "$parent")" == 0 ]] && (( (8#$(stat -c %a "$parent") & 0022) == 0 )) ||
      die "Небезопасный каталог для индивидуальной настройки."
    tmp="$(mktemp "$PROFILE_SCOPE_FILE.XXXXXX")"
    chmod 0600 "$tmp"
    printf '%s\n' "$data" >"$tmp"
    mv -fT "$tmp" "$PROFILE_SCOPE_FILE"
  fi
}

profile_scope_target() {
  local addresses="" family="" address="" digest="" host="" pin="" expected="" mode=""
  local entry="" peer="" domain="" hash='[0-9a-f]{64}'
  PROFILE_MODE="" PROFILE_SCOPE_PIN="" PROFILE_SCOPE_EXPECTED=""
  WATCH_ENTRY="" WATCH_EXIT="" WATCH_DOMAIN=""
  [[ "$PROFILE_BINDING" =~ ^$hash\ (single|multi|compare)\ $hash\ $hash(\ $hash\ $hash\ $hash)?$ ]] || return 1
  read -r host mode pin expected entry peer domain <<<"$PROFILE_BINDING" || return 1
  [[ -z "$entry" || ( "$entry" != "$peer" && ( "$host" == "$entry" || "$host" == "$peer" ) ) ]] || return 1
  addresses="$(ip -o -4 addr show scope global)" || return 1
  while read -r _ _ family address _; do
    [[ "$family" == inet && -n "$address" ]] || continue
    digest="$(printf '%s' "${address%/*}" | sha256sum | awk '{print $1}')"
    [[ "$digest" == "$host" ]] || continue
    PROFILE_MODE="$mode" PROFILE_SCOPE_PIN="$pin" PROFILE_SCOPE_EXPECTED="$expected"
    WATCH_ENTRY="$entry" WATCH_EXIT="$peer" WATCH_DOMAIN="$domain"
    return 0
  done <<<"$addresses"
  return 1
}

write_profile_scope_module() {
  local dest="$1" template="$STAGE_DIR/profile-template.cjs"
  if [[ "$PROFILE_MODE" == single ]]; then
    fetch_verified_module tokervpn-profile-scope.cjs "$template" "$PROFILE_SCOPE_MODULE_SHA256"
    sed "s/__NODE_PIN__/$PROFILE_SCOPE_PIN/" "$template" >"$dest"
  else
    fetch_verified_module tokervpn-profile-multi.cjs "$template" "$PROFILE_SCOPE_MULTI_SHA256"
    if [[ "$PROFILE_MODE" == compare ]]; then
      sed -e "s/__NODE_PIN__/$PROFILE_SCOPE_PIN/" -e '/^module\.exports={capture,unchanged};$/q' "$template" >"$dest"
      printf '%s\n' 'module.exports.updatePeers = () => false;' >>"$dest"
    else
      sed "s/__NODE_PIN__/$PROFILE_SCOPE_PIN/" "$template" >"$dest"
    fi
  fi
  [[ "$(sha256sum "$dest" | awk '{print $1}')" == "$PROFILE_SCOPE_EXPECTED" ]] ||
    die "Модуль сравнения профиля не совпадает с проверенной версией."
}

patch_profile_scope() {
  # Bind only the base-hash decision to the effective profile. Capture before
  # API injection, commit after a successful start. Keep native user checks.
  python3 - "$1" "$PROFILE_SCOPE_BASE_SHA256" "$PROFILE_SCOPE_PATCHED_SHA256" <<'PY'
import hashlib, pathlib, sys
path = pathlib.Path(sys.argv[1])
raw = path.read_bytes()
if hashlib.sha256(raw).hexdigest() != sys.argv[2]:
    raise SystemExit("Unsupported RemnaNode bundle for local profile comparison")
source = raw.decode()
edits = [
    ('case 6:return c=g.sent(),_=generate_api_config_generateApiConfig(', 'case 6:return c=g.sent(),this.internalService.profileScopeActive=null,this.profileScopeCandidate=require("./tokervpn-profile-scope.cjs").capture(e),_=generate_api_config_generateApiConfig('),
    ('case 13:return this.isXrayOnline=!0,', 'case 13:return this.internalService.profileScopeActive=this.profileScopeCandidate,this.logger.log(this.profileScopeCandidate?"[profile-scope] local profile comparison active":"[profile-scope] native profile comparison"),this.isXrayOnline=!0,'),
    ('this.internalService.isNeedRestartCore(e.internals.hashes)', 'this.internalService.isNeedRestartCore(e.internals.hashes,e)'),
    ('function isNeedRestartCore(e){', 'function isNeedRestartCore(e,profileScopeRequest){'),
    ('if(e.emptyConfig!==this.emptyConfigHash)return this.logger.warn("Detected changes in Xray Core base configuration"),!0;', 'if(e.emptyConfig!==this.emptyConfigHash){if(!require("./tokervpn-profile-scope.cjs").unchanged(this.profileScopeActive,profileScopeRequest)){if(!require("./tokervpn-profile-scope.cjs").updatePeers(this,profileScopeRequest))return this.logger.warn("Detected changes in Xray Core base configuration"),!0;this.logger.log("[profile-scope] SSH address lists applied live");}else this.logger.log("[profile-scope] shared profile changed outside this node; checking users");}'),
]
for old, new in edits:
    if source.count(old) != 1:
        raise SystemExit("Unexpected RemnaNode restart logic")
    source = source.replace(old, new)
patched = source.encode()
if hashlib.sha256(patched).hexdigest() != sys.argv[3]:
    raise SystemExit("Patched RemnaNode checksum mismatch")
path.write_bytes(patched)
PY
}

prepare_profile_scope_image() {
  profile_scope_target || return 0
  local base="$SELECTED_IMAGE" base_id="$SELECTED_IMAGE_ID" image="" id="" key=""
  local context="$STAGE_DIR/profile-image" module="tokervpn-profile-scope.cjs"
  local -a isolated=(run --rm --network none --read-only --cap-drop ALL --security-opt=no-new-privileges)
  [[ "$base_id" =~ ^sha256:[a-f0-9]{64}$ && "$CORE_REVOCATION_SHA256" =~ ^[a-f0-9]{64}$ ]] ||
    die "Для сравнения профиля требуется проверенный базовый образ."
  key="$(printf '%s\n' "$base_id" "$PROFILE_SCOPE_PATCHED_SHA256" "$PROFILE_SCOPE_EXPECTED" "$PEER_UPDATE_SHA256" | sha256sum | awk '{print $1}')"
  image="remnanode-profile-scope:$key"
  if ! docker image inspect "$image" >/dev/null 2>&1; then
    (( RESUME_TLS == 0 )) || die "Нет локального образа сравнения профиля. Запустите обычную установку."
    # This directory never contains the node secret or any runtime config.
    mkdir -m 0700 "$context"
    timeout 30 docker "${isolated[@]}" --entrypoint cat "$base_id" /opt/app/dist/main.js >"$context/main.js"
    patch_profile_scope "$context/main.js"
    write_profile_scope_module "$context/$module"
    chmod 0755 "$context/main.js"
    fetch_verified_module tokervpn-peer-update.cjs "$context/tokervpn-peer-update.cjs" "$PEER_UPDATE_SHA256"
    chmod 0644 "$context/$module" "$context/tokervpn-peer-update.cjs"
    [[ "$(docker image inspect --format '{{.Id}}' "$base")" == "$base_id" ]] ||
      die "Базовый образ изменился до сборки локального сравнения профиля."
    printf 'FROM %s\nCOPY main.js %s tokervpn-peer-update.cjs /opt/app/dist/\n' "$base" "$module" >"$context/Dockerfile"
    docker build --network none --pull=false -t "$image" "$context"
  fi
  id="$(docker image inspect --format '{{.Id}}' "$image")"
  [[ "$id" =~ ^sha256:[a-f0-9]{64}$ ]] || die "Не удалось проверить ID образа сравнения профиля."
  docker image inspect "$base_id" "$id" >"$STAGE_DIR/profile-images.json"
  python3 - "$STAGE_DIR/profile-images.json" <<'PY'
import json, sys
with open(sys.argv[1]) as f:
    base, scoped = json.load(f)
if scoped['RootFS']['Layers'][:-1] != base['RootFS']['Layers'] or scoped['Config'] != base['Config']:
    raise SystemExit("Local profile image changed base layers or container settings")
PY
  # Verify the exact same artifacts on a cold install and a cache hit.
  printf '%s  %s\n' "$PROFILE_SCOPE_PATCHED_SHA256" /opt/app/dist/main.js \
    "$PROFILE_SCOPE_EXPECTED" "/opt/app/dist/$module" "$PEER_UPDATE_SHA256" /opt/app/dist/tokervpn-peer-update.cjs "$CORE_REVOCATION_SHA256" /usr/local/bin/xray |
    timeout 30 docker "${isolated[@]}" -i --entrypoint sha256sum "$id" -c -
  timeout 30 docker "${isolated[@]}" --entrypoint node "$id" --check /opt/app/dist/main.js
  timeout 30 docker "${isolated[@]}" --entrypoint node "$id" -e \
    'const s=require("/opt/app/dist/tokervpn-profile-scope.cjs"); if(s.capture({})!==null || s.unchanged(null,{})) process.exit(1)'
  timeout 30 docker "${isolated[@]}" --entrypoint node "$id" --check /opt/app/dist/tokervpn-peer-update.cjs
  SELECTED_IMAGE="$image"
  SELECTED_IMAGE_ID="$id"
  log "Локальное сравнение профиля подготовлено. Активация зависит от UUID ноды и параметров входа."
}

report_profile_scope() {
  [[ "$SELECTED_IMAGE" == remnanode-profile-scope:* ]] || return 0
  local last=""
  last="$(docker logs --since "$1" --tail 1000 remnanode 2>&1 |
    grep -F '[profile-scope]' | tail -n 1 || true)"
  case "$last" in
    *"local profile comparison active"*|*"shared profile changed outside this node"*)
      log "Локальное сравнение профиля активно. Изменения посторонних маршрутов не требуют перезапуска Xray." ;;
    *"native profile comparison"*)
      warn "Параметры ноды или входа отличаются. Действует штатное сравнение профиля." ;;
    *) warn "Образ сравнения профиля установлен. Активация по журналу пока не подтверждена." ;;
  esac
}

tokervpn_ip_checks_enabled() {
  # Use the installation mode and the local policy instead of an operator IP.
  [[ "$MONITOR_READY" == 1 || "$STANDARD_INSTALL" == 1 || -f "$NODE_ROOT/$IP_CHECKS_MODULE" ]]
}

render_node_files() {
  local shm_mount="" policy_mount=""
  local setting="" value="" go_limit=""

  STAGE_DIR="$(mktemp -d /tmp/remnanode-stage.XXXXXX)"
  chmod 0700 "$STAGE_DIR"
  prepare_profile_scope_image

  if tokervpn_ip_checks_enabled; then
    fetch_verified_module "$IP_CHECKS_MODULE" "$STAGE_DIR/$IP_CHECKS_MODULE" "$IP_CHECKS_SHA256"
    chmod 0644 "$STAGE_DIR/$IP_CHECKS_MODULE"
    timeout 30 docker run --rm --network none --cap-drop ALL --read-only \
      -v "$STAGE_DIR/$IP_CHECKS_MODULE:$IP_CHECKS_CONTAINER_FILE:ro" \
      --entrypoint node "$SELECTED_IMAGE_ID" --check "$IP_CHECKS_CONTAINER_FILE"
    policy_mount="      - $NODE_ROOT/$IP_CHECKS_MODULE:$IP_CHECKS_CONTAINER_FILE:ro"
  fi

  {
    printf 'NODE_PORT=%s\n' "$NODE_PORT"
    printf 'SECRET_KEY=%s\n' "$SECRET_VALUE"
    if tokervpn_ip_checks_enabled; then
      printf 'NODE_OPTIONS=--require=%s\n' "$IP_CHECKS_CONTAINER_FILE"
    fi
    if [[ "$PROFILE_MODE" != compare ]] &&
       { bool_true "$STANDARD_INSTALL" || [[ -n "$PROFILE_SCOPE_EXPECTED" || -n "${SAVED_AUTO_GO_LIMIT:-}" ]] ||
         grep -q '^GOMEMLIMIT=' "$ENV_FILE" 2>/dev/null; }; then
      go_limit="$(node_memory_target)"
      if [[ "$go_limit" == manual=* ]]; then
        go_limit="${go_limit#manual=}"
      else
        AUTO_GO_LIMIT="$go_limit"
      fi
      if [[ -n "$go_limit" ]]; then printf 'GOMEMLIMIT=%s\n' "$go_limit"; fi
    fi
    # Only documented Node 3.4.1 booleans may be carried forward. Never inherit
    # old CUSTOM_CORE_URL, patched entrypoints or generated internal tokens.
    for setting in DISABLE_HASHED_SET_CHECK NFTABLES_LOGGING NFTABLES_ACCEPT_REPLY_TRAFFIC SNI_VERIFICATION; do
      value="${!setting-}"
      if [[ -z "$value" && -r "$ENV_FILE" ]]; then
        value="$(sed -n "s/^${setting}=//p" "$ENV_FILE" | tail -n1)"
        value="$(trim "$value")"
        value="${value%\"}"; value="${value#\"}"
        value="${value%\'}"; value="${value#\'}"
      fi
      [[ -n "$value" ]] || continue
      bool_valid "$value" || die "$setting в окружении/.env должен быть boolean."
      if bool_true "$value"; then value=true; else value=false; fi
      printf '%s=%s\n' "$setting" "$value"
    done
  } >"$STAGE_DIR/.env"
  chmod 0600 "$STAGE_DIR/.env"

  if bool_true "$ENABLE_XHTTP"; then
    shm_mount="      - /dev/shm:/dev/shm:rw"
  fi

  cat >"$STAGE_DIR/docker-compose.yml" <<EOF
services:
  remnanode:
    image: $SELECTED_IMAGE
    container_name: remnanode
    hostname: remnanode
    network_mode: host
    restart: always
    stop_grace_period: 45s
    cap_add:
      - NET_ADMIN
    ulimits:
      nofile:
        soft: 1048576
        hard: 1048576
    env_file:
      - .env
    healthcheck:
      test: ["CMD", "node", "-e", "const net=require('net');const s=net.connect($NODE_PORT,'127.0.0.1',()=>{s.end();process.exit(0)});s.setTimeout(3000,()=>process.exit(1));s.on('error',()=>process.exit(1));"]
      interval: 30s
      timeout: 5s
      retries: 3
      start_period: 30s
    volumes:
      - $TLS_DIR:$TLS_DIR:ro
      - $TLS_DIR:/var/lib/remnawave/configs/xray/ssl:ro
      - $LOG_DIR:/var/log/xray
      - $LOG_DIR:/var/log/remnanode
$shm_mount
$policy_mount
    logging:
      driver: json-file
      options:
        max-size: "20m"
        max-file: "5"
EOF

  docker compose --project-directory "$STAGE_DIR" -f "$STAGE_DIR/docker-compose.yml" config >/dev/null
}

node_files_changed() {
  [[ -r "$COMPOSE_FILE" ]] || return 0
  [[ -r "$ENV_FILE" ]] || return 0
  cmp -s "$STAGE_DIR/docker-compose.yml" "$COMPOSE_FILE" || return 0
  cmp -s "$STAGE_DIR/.env" "$ENV_FILE" || return 0
  if tokervpn_ip_checks_enabled; then
    [[ ! -L "$NODE_ROOT/$IP_CHECKS_MODULE" ]] || return 0
    [[ "$(stat -c '%u:%a' "$NODE_ROOT/$IP_CHECKS_MODULE" 2>/dev/null || true)" == 0:644 ]] || return 0
    cmp -s "$STAGE_DIR/$IP_CHECKS_MODULE" "$NODE_ROOT/$IP_CHECKS_MODULE" || return 0
  fi
  return 1
}

install_rendered_files() {
  if node_files_changed; then
    INSTALL_CHANGED=1
    if tokervpn_ip_checks_enabled; then
      install -T -m 0644 -o root -g root "$STAGE_DIR/$IP_CHECKS_MODULE" "$NODE_ROOT/$IP_CHECKS_MODULE"
    fi
    install -m 0640 "$STAGE_DIR/docker-compose.yml" "$COMPOSE_FILE"
    install -m 0600 "$STAGE_DIR/.env" "$ENV_FILE"
  fi
  [[ ! -e "$NODE_ROOT/docker-compose.override.yml" && ! -L "$NODE_ROOT/docker-compose.override.yml" ]] || \
    die "Compose override остался после безопасной миграции: $NODE_ROOT/docker-compose.override.yml"
  [[ ! -e "$NODE_ROOT/docker-compose.override.yaml" && ! -L "$NODE_ROOT/docker-compose.override.yaml" ]] || \
    die "Compose override остался после безопасной миграции: $NODE_ROOT/docker-compose.override.yaml"
}

container_needs_recreate() {
  local running_id=""
  local desired_id=""
  [[ "$INSTALL_CHANGED" == "1" ]] && return 0
  [[ "$TLS_CHANGED" == "1" ]] && return 0
  docker inspect remnanode >/dev/null 2>&1 || return 0
  [[ "$(docker inspect --format '{{.State.Running}}' remnanode 2>/dev/null)" == "true" ]] || return 0
  running_id="$(docker inspect --format '{{.Image}}' remnanode)"
  desired_id="$(docker image inspect --format '{{.Id}}' "$SELECTED_IMAGE")"
  [[ "$running_id" != "$desired_id" ]]
}

activate_node() {
  [[ "$(docker image inspect --format '{{.Id}}' "$SELECTED_IMAGE")" == "$SELECTED_IMAGE_ID" ]] || \
    die "Image tag изменился между pull и запуском; активация отменена."
  if container_needs_recreate; then
    log "Применяю RemnaNode $NODE_VERSION"
    docker compose --project-directory "$NODE_ROOT" -f "$COMPOSE_FILE" up -d --force-recreate --no-deps --no-build --pull never remnanode
    INSTALL_CHANGED=1
  else
    log "Конфигурация и image уже актуальны; контейнер не перезапускаю."
  fi
}

port_listening() {
  ss -H -ltn "sport = :$NODE_PORT" 2>/dev/null | grep . >/dev/null
}

udp_port_listening() {
  local port="$1"
  ss -H -lun "sport = :$port" 2>/dev/null | grep . >/dev/null
}

verify_native_plugins() {
  local deadline=$((SECONDS + 45))
  local logs=""
  local started_at=""
  local plugin=""
  local available=0
  local nft4=0
  local nft6=0
  local -a plugins=("Ingress Filter" "Egress Filter" "Torrent Blocker" "Connection Drop")

  started_at="$(docker inspect --format '{{.State.StartedAt}}' remnanode 2>/dev/null || true)"
  while (( SECONDS < deadline )); do
    nft list table ip remnanode >/dev/null 2>&1 && nft4=1 || nft4=0
    nft list table ip6 remnanode6 >/dev/null 2>&1 && nft6=1 || nft6=0
    if (( nft4 == 1 && nft6 == 1 )) && [[ "$INSTALL_CHANGED" == "0" ]]; then
      log "Native Node Plugins: runtime capability и nftables tables подтверждены (idempotent check)."
      return 0
    fi
    logs="$(docker logs --since "$started_at" --tail 1200 remnanode 2>&1 || docker logs --tail 1200 remnanode 2>&1 || true)"
    available=0
    for plugin in "${plugins[@]}"; do
      grep -Fq "[PLUGIN] $plugin: available" <<<"$logs" && ((available += 1))
    done
    (( available == 4 && nft4 == 1 && nft6 == 1 )) && break
    sleep 2
  done

  if (( available == 4 && nft4 == 1 && nft6 == 1 )); then
    log "Native Node Plugins доступны: ingress, egress, torrent blocker, connection drop; enabled-policy задаёт панель."
    return 0
  fi

  if bool_true "$REQUIRE_NODE_PLUGINS" && ! bool_true "$ALLOW_OLD_KERNEL" && ! bool_true "$ALLOW_NO_NET_ADMIN"; then
    if grep -Fq '[PLUGIN] NftManager initialization failed.' <<<"$logs" || \
       grep -Fq ': not available' <<<"$logs"; then
      die "RemnaNode не смог инициализировать native nftables plugins."
    fi
    die "Не подтверждена готовность native Node Plugins (available=$available/4, nft4=$nft4, nft6=$nft6)."
  fi
  warn "Native Node Plugins не подтверждены (available=$available/4, nft4=$nft4, nft6=$nft6)."
}

profile_not_ready() {
  local message="$1"
  PROFILE_VERIFIED=0
  if bool_true "$REQUIRE_PROFILE_READY"; then
    die "$message"
  fi
  warn "$message"
}

verify_local_xhttp_h2_edge() {
  local attempt=0
  local headers=""
  for attempt in 1 2 3 4 5; do
    headers="$(curl -sS --http2 --noproxy '*' --cacert "$TLS_DIR/fullchain.pem" --connect-timeout 3 --max-time 8 \
      --resolve "$XHTTP_DOMAIN:443:127.0.0.1" -o /dev/null -D - \
      "https://$XHTTP_DOMAIN$XHTTP_PATH" 2>/dev/null || true)"
    if grep -qE '^HTTP/2 400([[:space:]]|$)' <<<"$headers"; then
      return 0
    fi
    sleep 2
  done
  return 1
}

verify_local_tls_h2_alpn() {
  # s_client can also print binary HTTP/2 SETTINGS received after the TLS
  # handshake. Inspect the stream directly instead of putting NUL bytes into
  # a Bash variable. A closed stdin may make s_client exit nonzero after a
  # valid handshake; the ALPN result, not that exit code, is the assertion.
  { timeout 8 openssl s_client -connect 127.0.0.1:443 \
      -servername "$XHTTP_DOMAIN" -alpn h2 </dev/null 2>&1 || true; } | \
    LC_ALL=C grep -aFq 'ALPN protocol: h2'
}

# The extra UDP listener belongs only to a subset of the panel profiles.
# Do not expose a port just because an arbitrary process has bound it.
verify_additional_hysteria_listener() {
  local line="" listeners="" pids=""
  listeners="$(ss -H -lunp 'sport = :8443' 2>/dev/null || true)"
  pids="$(docker top remnanode -eo pid,comm 2>/dev/null | awk '$2 ~ /^(xray|rw-core)$/ {print $1}' || true)"
  while IFS= read -r line; do
    if [[ ! "$line" =~ pid=([0-9]+), ]] || ! grep -Fxq "${BASH_REMATCH[1]}" <<<"$pids"; then
      profile_not_ready "Не подтверждён дополнительный вход Hysteria 2 на UDP/8443 в контейнере ноды. Правила доступа не расширены."
      return 0
    fi
  done <<<"$listeners"
  port_in_csv 8443 "$PUBLIC_UDP_PORTS" && return 0
  if bool_true "$STANDARD_INSTALL" && bool_true "$MANAGE_FIREWALL" && [[ -z "$PUBLIC_UDP_PORTS_EXPLICIT" ]]; then
    PUBLIC_UDP_PORTS="${PUBLIC_UDP_PORTS:+$PUBLIC_UDP_PORTS,}8443"
    write_firewall
    log "Разрешён дополнительный вход активного профиля Hysteria 2 на UDP/8443."
  else
    warn "Профиль использует UDP/8443. Проверьте доступность порта в своих правилах firewall."
  fi
}

configure_profile_health() {
  local file=""
  for file in "$PROFILE_HEALTH_SCRIPT" "$PROFILE_HEALTH_TIMER" "$PROFILE_HEALTH_SERVICE"; do
    if [[ -e "$file" || -L "$file" ]]; then require_trusted_root_file "$file"; fi
  done
  install_verified_python_module remnanode-profile-health "$PROFILE_HEALTH_SCRIPT" "$PROFILE_HEALTH_SHA256"
  cat >"$PROFILE_HEALTH_SERVICE" <<EOF
[Unit]
Description=RemnaNode local profile and route check
After=docker.service

[Service]
Type=oneshot
StateDirectory=remnanode-profile-health
StateDirectoryMode=0700
UMask=0077
TimeoutStartSec=45
MemoryMax=256M
Nice=10
NoNewPrivileges=yes
ProtectSystem=full
ProtectHome=yes
ExecStart=/usr/bin/flock -n -E 0 $LOCK_FILE /usr/bin/python3 -IB $PROFILE_HEALTH_SCRIPT --record
EOF
  cat >"$PROFILE_HEALTH_TIMER" <<EOF
[Unit]
Description=Check the active RemnaNode profile

[Timer]
OnActiveSec=45s
OnUnitInactiveSec=60s
AccuracySec=5s
RandomizedDelaySec=8s

[Install]
WantedBy=timers.target
EOF
  chmod 0644 "$PROFILE_HEALTH_TIMER" "$PROFILE_HEALTH_SERVICE"
  systemctl daemon-reload
  systemctl enable --now remnanode-profile-health.timer >/dev/null
  systemctl is-active --quiet remnanode-profile-health.timer || die "Таймер проверки профиля не активен."
}

profile_contract() {
  EXPECTED_PATH="$XHTTP_PATH" EXPECTED_SOCKET="$XHTTP_SOCKET" \
    timeout 18 python3 -IB "$PROFILE_HEALTH_SCRIPT" --contract
}

align_local_xhttp() {
  local target="$1"
  # Preserve explicit and saved upstreams. Never pass a panel-supplied path to Nginx.
  bool_true "$STANDARD_INSTALL" || return 0
  [[ -z "$XHTTP_TCP_PORT_EXPLICIT$XHTTP_SOCKET_EXPLICIT${SAVED_XHTTP_TCP_PORT:-}" ]] || return 0
  [[ "$target" =~ ^[1-9][0-9]{3,4}$ && "$target" != "$NODE_PORT" && "$target" != 47800 ]] || return 0
  (( target >= 1024 && target <= 65535 )) || return 0
  [[ -z "$XHTTP_TCP_PORT" ]] || return 0
  ( XHTTP_TCP_PORT="$target"; xhttp_upstream_ready ) || return 0
  XHTTP_TCP_PORT="$target"
  validate_xhttp
  acquire_nginx_lock
  write_nginx_xhttp_site
  verify_running_nginx
  release_nginx_lock
  log "Для заданного пути найден единственный локальный вход XHTTP на TCP/$target."
}

verify_profile_transports() {
  local deadline=$((SECONDS + PROFILE_WAIT_SECONDS)) summary="" core_ready=0
  local state="" total="" xhttp="" hy="" public="" missing="" routes="" failed="" unknown="" target=""
  local required=0 port=""
  local format='^(ready|partial|degraded|pending) [0-9]+ [0-9]+ (-|[0-9]+(,[0-9]+)*) (-|[0-9]+(,[0-9]+)*) [0-9]+ [0-9]+ [0-9]+ [0-9]+ (-|socket|[0-9]+)$'
  bool_true "$VERIFY_PROFILE_TRANSPORTS" || return 0
  PROFILE_VERIFIED=1
  if bool_true "$ENABLE_MASKED_BBR" || [[ -n "$HYSTERIA_PORT_EXPLICIT" ]] ||
     { [[ -n "$EXPECT_HYSTERIA_EXPLICIT" ]] && bool_true "$EXPECT_HYSTERIA"; }; then
    required=1
  fi
  while :; do
    core_ready=0
    state=pending
    if [[ "$(docker exec remnanode /command/s6-svstat -o up /run/service/xray 2>/dev/null || true)" == true ]]; then
      core_ready=1
      if summary="$(profile_contract)" &&
         [[ "$summary" =~ $format ]]; then
        read -r state total xhttp hy public missing routes failed unknown target <<<"$summary"
        if [[ "$state" != pending && "$missing" == 0 ]] &&
           { (( ! required )) || [[ ",$hy," == *",$HYSTERIA_PORT,"* ]]; }; then
          break
        fi
      fi
    fi
    (( SECONDS >= deadline )) && break
    sleep 2
  done
  if bool_true "$ENABLE_XHTTP"; then
    systemctl is-active --quiet nginx.service || die "Nginx для xHTTP не активен."
    nginx -t >/dev/null 2>&1 || die "Nginx xHTTP configuration не проходит nginx -t."
    verify_local_tls_h2_alpn || die "Локальная TLS-проверка Nginx не согласовала HTTP/2 ALPN."
  fi
  (( core_ready == 1 )) || profile_not_ready "Xray не запущен под s6."
  if [[ "$state" == pending ]]; then
    profile_not_ready "Панель ещё не передала проверяемый профиль либо локальный API недоступен."
    return 0
  fi
  log "Профиль содержит $total входов, XHTTP $xhttp, Hysteria UDP $hy. Проверено маршрутов $routes."
  [[ "$missing" == 0 ]] || profile_not_ready "Не подтверждено слушателей Xray ($missing)."
  [[ "$unknown" == 0 ]] || profile_not_ready "Часть входов или маршрутов требует отдельной проверки ($unknown)."
  if [[ "$failed" != 0 ]]; then
    # The local profile also contains disabled hosts. Do not roll back other handlers.
    PROFILE_VERIFIED=0
    warn "Недоступны локальные маршруты ($failed из $routes). Сверьте входы со включёнными хостами панели."
  fi
  if bool_true "$ENABLE_XHTTP" && [[ "$xhttp" != 0 ]]; then
    align_local_xhttp "$target"
    if [[ "$target" != "${XHTTP_TCP_PORT:-socket}" ]] || ! xhttp_upstream_ready; then
      profile_not_ready "В профиле нет однозначного локального обработчика для заданного пути XHTTP."
    else
      if [[ -z "$XHTTP_TCP_PORT" ]] && id www-data >/dev/null 2>&1 &&
         ! runuser -u www-data -- test -w "$XHTTP_SOCKET"; then
        profile_not_ready "Nginx worker www-data не имеет доступа к xHTTP socket $XHTTP_SOCKET."
      fi
      verify_local_xhttp_h2_edge || profile_not_ready "Локальная проверка XHTTP по HTTP/2 не получила HTTP 400."
    fi
  fi
  if (( required )) && [[ ",$hy," != *",$HYSTERIA_PORT,"* ]]; then
    profile_not_ready "Xray не подтвердил явно заданный порт Hysteria UDP/$HYSTERIA_PORT."
  fi
  if [[ ",$public," == *,8443,* ]]; then verify_additional_hysteria_listener; fi
  if bool_true "$MANAGE_FIREWALL" && [[ "$public" != - ]]; then
    for port in ${public//,/ }; do
      if ! port_in_csv "$port" "$PUBLIC_UDP_PORTS"; then
        warn "Профиль слушает UDP/$port вне списка публичных портов. Проверьте внешние правила доступа."
      fi
    done
  fi
}

read_live_profile_for_cover_check() {
  # Private in-memory pipe ONLY. Never save/print the raw profile or its users.
  timeout 15 python3 - "${1:-cover}" <<'PY'
import http.client, json, socket, subprocess, sys
from pathlib import Path
try:
    lines = subprocess.check_output(['docker', 'top', 'remnanode', '-eo', 'pid,comm'],
        text=True, stderr=subprocess.DEVNULL, timeout=4).splitlines()[1:]
    candidates = []
    for line in lines:
        fields = line.split()
        if len(fields) < 2 or not fields[0].isdigit() or fields[1] not in ('rw-core', 'xray'):
            continue
        args = Path('/proc/' + fields[0] + '/cmdline').read_bytes().split(b'\0')
        if b'-config' not in args:
            continue
        address = args[args.index(b'-config') + 1].decode()
        if address.startswith('@rwint-') and ':' in address:
            candidates.append(address)
    if len(candidates) != 1:
        raise ValueError('No unique managed core')
    name, path = candidates[0].split(':', 1)
    if '\r' in path or '\n' in path:
        raise ValueError('Invalid local endpoint')
    with socket.socket(socket.AF_UNIX) as conn:
        conn.settimeout(5)
        conn.connect('\0' + name[1:])
        conn.sendall(('GET ' + path + ' HTTP/1.0\r\nHost: localhost\r\n\r\n').encode())
        res = http.client.HTTPResponse(conn)
        res.begin()
        if res.status != 200:
            raise ValueError('Local endpoint unavailable')
        data = res.read(16 * 1024 * 1024 + 1)
        if len(data) > 16 * 1024 * 1024:
            raise ValueError('Profile too large')
        config = json.loads(data)
        config = config.get('response', config)
        if sys.argv[1] == 'ip-checks':
            domains = {'full:' + domain for domain in (
                'ipv4-internet.yandex.net', 'ipv6-internet.yandex.net',
                'ifconfig.me', 'api.ipify.org', 'checkip.amazonaws.com',
                'ip.mail.ru', 'trace-flow.ru',
                'tracker-api.vk-analytics.ru', 'sdk-api.apptracer.ru',
                'zapret.lovit.ru', 'web-sp01.tut.net',
            )}
            protocols = {'vless', 'vmess', 'trojan', 'hysteria', 'shadowsocks', 'socks', 'wireguard'}
            inbounds = {item['tag'] for item in config.get('inbounds', [])
                        if item.get('tag') and item.get('protocol') in protocols}
            if not inbounds:
                print('pending')
                raise SystemExit(0)
            blackholes = {item.get('tag') for item in config.get('outbounds', [])
                          if item.get('protocol') == 'blackhole'}
            rules = [item for item in config.get('routing', {}).get('rules', [])
                     if item.get('outboundTag') != 'REMNAWAVE_API']
            rule, address = (rules + [{}, {}])[:2]
            hosts = config.get('dns', {}).get('hosts', {})
            applied = (rule.get('outboundTag') in blackholes
                       and address.get('outboundTag') in blackholes
                       and inbounds <= set(address.get('inboundTag', []))
                       and '95.131.144.54/32' in address.get('ip', [])
                       and inbounds <= set(rule.get('inboundTag', []))
                       and domains <= set(rule.get('domain', []))
                       and all(hosts.get(domain) == '#3' for domain in domains))
            print('active' if applied else 'missing')
            raise SystemExit(0)
        # Remove accounts and all unrelated fields BEFORE writing to the pipe.
        result = []
        for inbound in config.get('inbounds', []):
            if inbound.get('protocol') != 'hysteria':
                continue
            stream = inbound.get('streamSettings', {})
            masq = stream.get('hysteriaSettings', {}).get('masquerade', {}) or {}
            kind = masq.get('type', '')
            configured = (kind == 'string' and bool(masq.get('content')) and masq.get('statusCode', 200) == 200) or \
                         (kind == 'file' and bool(masq.get('dir'))) or \
                         (kind == 'proxy' and bool(masq.get('url')) and not masq.get('insecure', False))
            finalmask = stream.get('finalmask', {}) or {}
            quic = finalmask.get('quicParams', {}) or {}
            udp = finalmask.get('udp', []) or []
            salamander = [item for item in udp if isinstance(item, dict) and item.get('type') == 'salamander']
            plain_salamander = len(udp) == 1 and len(salamander) == 1 and \
                bool((salamander[0].get('settings', {}) or {}).get('password'))
            no_gecko = all('packetSize' not in (item.get('settings', {}) or {}) for item in salamander)
            tls = stream.get('tlsSettings', {}) or {}
            result.append({
                'bbr': quic.get('congestion') == 'bbr',
                'pmtud_disabled': quic.get('disablePathMTUDiscovery') is True,
                'plain_salamander': plain_salamander,
                'no_gecko': no_gecko,
                'tls_h3': stream.get('security') == 'tls' and 'h3' in (tls.get('alpn', []) or []),
                'masquerade_configured': bool(configured)
            })
        print(json.dumps(result))
except Exception:
    # No exceptions containing private URL, accounts or certificate material.
    print('Managed profile cover inspection unavailable', file=sys.stderr)
    raise SystemExit(2)
PY
}

verify_hysteria_cover_contract() {
  local summary="" state=""
  if ! summary="$(read_live_profile_for_cover_check 2>/dev/null)"; then
    HYSTERIA_COVER_STATUS=unknown
    warn "HTTP/3-прикрытие: runtime-профиль прочитать не удалось; защита НЕ подтверждена."
    if bool_true "$ENABLE_MASKED_BBR" && bool_true "$REQUIRE_PROFILE_READY"; then
      die "Не удалось прочитать runtime-профиль для строгой masked-BBR проверки."
    fi
    return 0
  fi
  state="$(python3 - "$ENABLE_MASKED_BBR" "$summary" <<'PY'
import json, sys
items = json.loads(sys.argv[2])
masked = sys.argv[1].lower() in ('1', 'true', 'yes', 'y', 'on')
basic = lambda x: x['bbr'] and x['masquerade_configured']
exact = lambda x: basic(x) and x['pmtud_disabled'] and x['plain_salamander'] and x['no_gecko'] and x['tls_h3']
print('not-used' if not items else 'configured' if all((exact if masked else basic)(x) for x in items) else 'pending-panel')
PY
)"
  HYSTERIA_COVER_STATUS="$state"
  case "$state" in
    configured)
      if bool_true "$ENABLE_MASKED_BBR"; then
        log "Masked BBR подтверждён в runtime: TLS/h3, BBR, PMTUD off, plain Salamander, masquerade, без GECKO."
      else
        log "Hysteria: BBR и masquerade есть в runtime-профиле; внешний HTTP/3/VPN тест всё равно нужен."
      fi
      ;;
    not-used)
      log "В активном профиле нет Hysteria; HTTP/3-прикрытие Hysteria не требуется."
      if bool_true "$ENABLE_MASKED_BBR" && bool_true "$REQUIRE_PROFILE_READY"; then
        die "Masked BBR включён, но в runtime-профиле нет Hysteria inbound."
      fi
      ;;
    *)
      if bool_true "$ENABLE_MASKED_BBR"; then
        warn "Masked BBR НЕ подтверждён в профиле панели: нужен точный contract $MASKED_BBR_CONTRACT_FILE."
        warn "Не добавляйте packetSize: он включает GECKO, который не прошёл LTE-проверку рабочей схемы."
        if bool_true "$REQUIRE_PROFILE_READY"; then
          die "Runtime-профиль не соответствует masked-BBR contract; установка не считается готовой."
        fi
      else
        warn "Hysteria: BBR/masquerade в профиле НЕ подтверждены. Нода не меняет профиль мастер-панели автоматически."
        warn "Готовый объект masquerade: $HYSTERIA_MASQUERADE_FILE — добавьте только в streamSettings.hysteriaSettings.masquerade нужных inbound-профилей."
      fi
      ;;
  esac
}

verify_node() {
  local deadline=$((SECONDS + 120))
  local logs=""
  local xray_version=""
  local restarts_before=""
  local started_before=""
  local cap_eff=""
  local running_id=""
  local desired_id=""

  log "Проверяю Node API, NET_ADMIN и встроенный Xray"
  while (( SECONDS < deadline )); do
    if [[ "$(docker inspect --format '{{.State.Running}}' remnanode 2>/dev/null || true)" == "true" ]] && port_listening; then
      break
    fi
    sleep 2
  done

  [[ "$(docker inspect --format '{{.State.Running}}' remnanode 2>/dev/null || true)" == "true" ]] || \
    die "Контейнер remnanode не запущен."
  port_listening || die "Node control-port $NODE_PORT не слушает."

  logs="$(docker logs --since "$(docker inspect --format '{{.State.StartedAt}}' remnanode)" --tail 300 remnanode 2>&1 || true)"
  if grep -Eqi 'Invalid SECRET_KEY|SECRET_KEY is not set|invalid node payload|FATAL|UnhandledPromiseRejection' <<<"$logs"; then
    die "RemnaNode сообщил об ошибке SECRET_KEY или критическом старте."
  fi
  running_id="$(docker inspect --format '{{.Image}}' remnanode)"
  desired_id="$SELECTED_IMAGE_ID"
  [[ "$running_id" == "$desired_id" ]] || die "Контейнер запущен не из выбранного image $SELECTED_IMAGE."

  cap_eff="$(docker exec remnanode awk '/^CapEff:/ {print $2}' /proc/1/status 2>/dev/null || true)"
  if ! python3 - "$cap_eff" <<'PY'
import sys
try:
    value = int(sys.argv[1], 16)
except Exception:
    raise SystemExit(1)
raise SystemExit(0 if value & (1 << 12) else 1)
PY
  then
    if bool_true "$ALLOW_NO_NET_ADMIN"; then
      warn "CAP_NET_ADMIN не подтверждён: online count и Node Plugins могут не работать."
    else
      die "CAP_NET_ADMIN недоступен. Native Node 3.x plugins и connection drop не гарантированы."
    fi
  fi

  xray_version="$(docker exec remnanode rw-core version 2>/dev/null | first_line || true)"
  [[ "$xray_version" =~ Xray[[:space:]]+([0-9]+\.[0-9]+\.[0-9]+) ]] || die "Не удалось определить встроенный Xray."
  version_ge "${BASH_REMATCH[1]}" "$MIN_XRAY_VERSION" || die "Xray ${BASH_REMATCH[1]} старее $MIN_XRAY_VERSION."
  verify_core_revocation_guard_runtime

  verify_native_plugins

  restarts_before="$(docker inspect --format '{{.RestartCount}}' remnanode)"
  started_before="$(docker inspect --format '{{.State.StartedAt}}' remnanode)"
  sleep "$STABILITY_SECONDS"
  [[ "$(docker inspect --format '{{.State.Running}}' remnanode 2>/dev/null || true)" == "true" ]] || \
    die "Контейнер остановился во время stability-window."
  [[ "$(docker inspect --format '{{.RestartCount}}' remnanode)" == "$restarts_before" ]] || \
    die "Контейнер перезапустился во время stability-window."
  [[ "$(docker inspect --format '{{.State.StartedAt}}' remnanode)" == "$started_before" ]] || \
    die "StartedAt изменился во время stability-window."
  [[ "$(docker inspect --format '{{if .State.Health}}{{.State.Health.Status}}{{else}}none{{end}}' remnanode)" != "unhealthy" ]] || \
    die "Docker healthcheck Node API получил статус unhealthy."

  verify_profile_transports
  verify_hysteria_cover_contract
  report_profile_scope "$started_before"

  log "Node verification OK: $xray_version; restart_count=$restarts_before"
  if (( PROFILE_VERIFIED == 0 )); then
    warn "VPN profile readiness НЕ подтверждена. Проверьте назначение профиля и логи; Node API readiness не равна готовности VPN."
  fi
  warn "Проверки локальные: связь мастер-панели, внешняя маршрутизация и подключение клиентом требуют отдельного end-to-end теста."
}

write_state() {
  local tmp=""
  tmp="$(mktemp)"
  {
    printf 'SAVED_NODE_VERSION=%q\n' "$NODE_VERSION"
    printf 'SAVED_NODE_IMAGE=%q\n' "$SELECTED_IMAGE"
    printf 'SAVED_CORE_BASE_IMAGE=%q\n' "$CORE_BASE_IMAGE"
    printf 'SAVED_CORE_REVOCATION_MODE=%q\n' "$CORE_REVOCATION_MODE"
    printf 'SAVED_CORE_REVOCATION_SHA256=%q\n' "$CORE_REVOCATION_SHA256"
    printf 'SAVED_NODE_PORT=%q\n' "$NODE_PORT"
    printf 'SAVED_PANEL_IPS=%q\n' "$PANEL_IPS"
    printf 'SAVED_ENABLE_XHTTP=%q\n' "$ENABLE_XHTTP"
    if bool_true "$ENABLE_XHTTP"; then
      printf 'SAVED_XHTTP_DOMAIN=%q\n' "$XHTTP_DOMAIN"
    else
      printf 'SAVED_XHTTP_DOMAIN=%q\n' ""
    fi
    printf 'SAVED_ENABLE_MASKED_BBR=%q\n' "$ENABLE_MASKED_BBR"
    printf 'SAVED_MASKED_BBR_DOMAIN=%q\n' "$MASKED_BBR_DOMAIN"
    printf 'SAVED_XHTTP_PATH=%q\n' "$XHTTP_PATH"
    printf 'SAVED_XHTTP_SOCKET=%q\n' "$XHTTP_SOCKET"
    printf 'SAVED_XHTTP_TCP_PORT=%q\n' "$XHTTP_TCP_PORT"
    printf 'SAVED_MANAGE_FIREWALL=%q\n' "$MANAGE_FIREWALL"
    printf 'SAVED_PUBLIC_TCP_PORTS=%q\n' "$PUBLIC_TCP_PORTS"
    printf 'SAVED_PUBLIC_UDP_PORTS=%q\n' "$PUBLIC_UDP_PORTS"
    printf 'SAVED_BLOCK_SMTP_EGRESS=%q\n' "$BLOCK_SMTP_EGRESS"
    printf 'SAVED_BLOCK_SMTP_FORWARD=%q\n' "$BLOCK_SMTP_FORWARD"
    printf 'SAVED_SMTP_EGRESS_PORTS=%q\n' "$SMTP_EGRESS_PORTS"
    printf 'SAVED_ENABLE_SPAMHAUS_EGRESS_GUARD=%q\n' "$ENABLE_SPAMHAUS_EGRESS_GUARD"
    printf 'SAVED_ENABLE_OUTBOUND_SSH_GUARD=%q\n' "$ENABLE_OUTBOUND_SSH_GUARD"
    printf 'SAVED_ENABLE_DNS_REFLECTION_GUARD=%q\n' "$ENABLE_DNS_REFLECTION_GUARD"
    printf 'SAVED_ENABLE_BITTORRENT_GUARD=%q\n' "$ENABLE_BITTORRENT_GUARD"
    printf 'SAVED_BITTORRENT_POLICY_V2=1\n'
    printf 'SAVED_ENABLE_BBR=%q\n' "$ENABLE_BBR"
    printf 'SAVED_ENABLE_QUIC_TUNING=%q\n' "$ENABLE_QUIC_TUNING"
    printf 'SAVED_AUTO_GO_LIMIT=%q\n' "$AUTO_GO_LIMIT"
    printf 'SAVED_AUTO_SWAP=%q\n' "$AUTO_SWAP"
    printf 'SAVED_ENABLE_MAINTENANCE=%q\n' "$ENABLE_MAINTENANCE"
    printf 'SAVED_BACKUP_RETENTION=%q\n' "$BACKUP_RETENTION"
    printf 'SAVED_JOURNAL_MAX_USE=%q\n' "$JOURNAL_MAX_USE"
    printf 'SAVED_JOURNAL_RETENTION=%q\n' "$JOURNAL_RETENTION"
    printf 'SAVED_EXPECT_HYSTERIA=%q\n' "$EXPECT_HYSTERIA"
    printf 'SAVED_HYSTERIA_PORT=%q\n' "$HYSTERIA_PORT"
    printf 'SAVED_UPDATED_AT=%q\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)"
  } >"$tmp"
  install -m 0600 "$tmp" "$STATE_FILE"
  install -m 0600 "$tmp" "$INSTALLER_CONFIG"
  rm -f "$tmp"

  install -d -m 0750 /etc/cake_panel
  local -a panel_items=()
  read -r -a panel_items <<<"$PANEL_IPS"
  printf '%s\n' "${panel_items[@]}" >"$PANEL_IPS_FILE"
  chmod 0640 "$PANEL_IPS_FILE"
}

restore_security_timers_if_legacy() {
  local unit=""
  local unit_state=""
  [[ "$LEGACY_DETECTED" == "1" ]] || return 0
  for unit in apt-daily.service apt-daily-upgrade.service unattended-upgrades.service \
    apt-daily.timer apt-daily-upgrade.timer; do
    systemctl list-unit-files "$unit" --no-legend 2>/dev/null | grep . >/dev/null || continue
    systemctl unmask "$unit" >/dev/null 2>&1 || true
  done
  for unit in apt-daily.timer apt-daily-upgrade.timer; do
    systemctl list-unit-files "$unit" --no-legend 2>/dev/null | grep . >/dev/null || continue
    systemctl enable --now "$unit" >/dev/null 2>&1 || \
      warn "Не удалось вернуть системный security timer $unit."
  done
  if systemctl list-unit-files unattended-upgrades.service --no-legend 2>/dev/null | grep . >/dev/null; then
    unit_state="$(systemctl is-enabled unattended-upgrades.service 2>/dev/null || true)"
    if [[ "$unit_state" == "disabled" ]]; then
      systemctl enable unattended-upgrades.service >/dev/null 2>&1 || \
        warn "Не удалось вернуть unattended-upgrades.service в enabled state."
    fi
  fi
}

record_legacy_reboot_requirement() {
  local current_boot=""
  local marked_boot=""
  current_boot="$(cat /proc/sys/kernel/random/boot_id 2>/dev/null || true)"
  [[ -n "$current_boot" ]] || return 0

  if [[ "$LEGACY_RUNTIME_TUNING_DETECTED" == "1" ]]; then
    printf '%s\n' "$current_boot" >"$LEGACY_REBOOT_MARKER"
    chmod 0600 "$LEGACY_REBOOT_MARKER"
  elif [[ -r "$LEGACY_REBOOT_MARKER" ]]; then
    marked_boot="$(tr -d '\n' <"$LEGACY_REBOOT_MARKER")"
    [[ "$marked_boot" == "$current_boot" ]] || rm -f "$LEGACY_REBOOT_MARKER"
  fi
}

legacy_reboot_required() {
  local current_boot=""
  local marked_boot=""
  [[ -r "$LEGACY_REBOOT_MARKER" ]] || return 1
  current_boot="$(cat /proc/sys/kernel/random/boot_id 2>/dev/null || true)"
  marked_boot="$(tr -d '\n' <"$LEGACY_REBOOT_MARKER")"
  [[ -n "$current_boot" && "$current_boot" == "$marked_boot" ]]
}

print_profile_contract() {
  if [[ -x "$PROFILE_HEALTH_SCRIPT" ]] && bool_true "$VERIFY_PROFILE_TRANSPORTS" && ! bool_true "$ENABLE_MASKED_BBR"; then
    printf '\nЛокальные входы и маршруты мастер-панели\n'
    timeout 18 python3 -IB "$PROFILE_HEALTH_SCRIPT" || warn "Нет результата проверки профиля."
    return 0
  fi
  printf '\nПрофиль мастер-панели должен совпадать с runtime-контрактом:\n'
  if bool_true "$ENABLE_MASKED_BBR"; then
    printf '  MASKED-BBR-443: Hysteria 2/UDP/%s, TLS/h3, Firefox, BBR, PMTUD off\n' "$HYSTERIA_PORT"
    printf '  Masking:        plain Salamander; packetSize/GECKO запрещён для проверенной LTE-схемы\n'
    printf '  Merge contract: %s (root only; содержит Salamander password)\n' "$MASKED_BBR_CONTRACT_FILE"
  fi
  if bool_true "$ENABLE_XHTTP"; then
    if [[ -n "$XHTTP_TCP_PORT" ]]; then
      printf '  STABLE-IN-443: VLESS/xHTTP, listen=127.0.0.1, port=%s, path=%s\n' "$XHTTP_TCP_PORT" "$XHTTP_PATH"
    else
      printf '  STABLE-IN-443: VLESS/xHTTP, listen=%s,0666, path=%s\n' "$XHTTP_SOCKET" "$XHTTP_PATH"
    fi
    printf '  xHTTP edge:    TCP/443 TLS + HTTP/2 через Nginx; HTTP/3 на Nginx отключён\n'
    printf '  HTTPS cover:   %s; HTTP 301, TLS 1.2/1.3, HSTS, собственная 404\n' "$COVER_ROOT"
  fi
  printf '  Hysteria cover: %s; объект для профиля: %s\n' "$HYSTERIA_COVER_STATUS" "$HYSTERIA_MASQUERADE_FILE"
  printf '  Прикрытие уменьшает явные признаки сервиса, но не гарантирует отсутствие блокировок.\n'
  if bool_true "$EXPECT_HYSTERIA"; then
    printf '  BBR-IN-443:    Hysteria 2 на UDP/%s, TLS из панели либо %s\n' "$HYSTERIA_PORT" "$TLS_DIR"
    printf '  Hysteria BBR:  finalmask.quicParams.congestion=bbr задаётся именно в JSON профиля\n'
    printf '  Hysteria LTE:  finalmask.quicParams.disablePathMTUDiscovery=true рекомендуется для проблемных мобильных сетей\n'
  fi
  printf '  Node Plugins:    включаются и применяются мастер-панелью (по умолчанию они выключены)\n'
  printf '  Torrent Blocker: нужен sniffing.enabled=true и destOverride в inbound-профиле\n'
}

show_status() {
  local state="missing"
  local image="-"
  local restarts="-"
  local started="-"
  local xray="-"
  local cap="unknown"
  local health="-"
  local cap_eff=""
  local plugin_state="capability not confirmed"
  local firewall="inactive"
  local maintenance="inactive"
  local xhttp_guard="inactive"
  local quic_runtime="inactive"
  local spamhaus_guard="inactive"
  local outbound_ssh_guard="inactive"
  local dns_reflection_guard="inactive"
  local bittorrent_guard="inactive"
  local port_guard_status="inactive"
  local ssh_jail_status="inactive"
  local bbr=""
  bbr="$(sysctl -n net.ipv4.tcp_congestion_control 2>/dev/null || printf '-')"

  if command -v docker >/dev/null 2>&1 && docker inspect remnanode >/dev/null 2>&1; then
    state="$(docker inspect --format '{{.State.Status}}' remnanode)"
    image="$(docker inspect --format '{{.Config.Image}}' remnanode)"
    restarts="$(docker inspect --format '{{.RestartCount}}' remnanode)"
    started="$(docker inspect --format '{{.State.StartedAt}}' remnanode)"
    health="$(docker inspect --format '{{if .State.Health}}{{.State.Health.Status}}{{else}}none{{end}}' remnanode)"
    xray="$(docker exec remnanode rw-core version 2>/dev/null | first_line || true)"
    cap_eff="$(docker exec remnanode awk '/^CapEff:/ {print $2}' /proc/1/status 2>/dev/null || true)"
    if python3 - "$cap_eff" >/dev/null 2>&1 <<'PY'
import sys
try:
    value = int(sys.argv[1], 16)
except Exception:
    raise SystemExit(1)
raise SystemExit(0 if value & (1 << 12) else 1)
PY
    then
      cap="available"
    else
      cap="missing"
    fi
  fi
  if nft list table ip remnanode >/dev/null 2>&1 && nft list table ip6 remnanode6 >/dev/null 2>&1; then
    plugin_state="runtime tables present; policy is panel-managed"
  fi
  nft list table inet remnanode_installer >/dev/null 2>&1 && firewall="active"
  systemctl is-active --quiet remnanode-maintenance.timer 2>/dev/null && maintenance="active"
  systemctl is-active --quiet remnanode-xhttp-socket-guard.timer 2>/dev/null && xhttp_guard="active"
  systemctl is-active --quiet remnanode-quic-runtime.service 2>/dev/null && quic_runtime="active"
  if nft list table inet remnanode_spamhaus_egress_guard >/dev/null 2>&1; then
    spamhaus_guard="active"
  elif systemctl is-active --quiet remnanode-spamhaus-egress-guard.timer 2>/dev/null; then
    spamhaus_guard="timer-active"
  fi
  nft list table inet remnanode_outbound_ssh_guard >/dev/null 2>&1 && outbound_ssh_guard="active"
  nft list table inet remnanode_dns_reflection_guard >/dev/null 2>&1 && dns_reflection_guard="active"
  nft list table inet vpn_torrent_guard >/dev/null 2>&1 && bittorrent_guard="active"
  if [[ -x "$PORT_GUARD" ]] && "$PORT_GUARD" --check >/dev/null 2>&1; then
    port_guard_status="active"
  fi
  if command -v fail2ban-client >/dev/null 2>&1 && fail2ban-client status sshd >/dev/null 2>&1; then
    ssh_jail_status="active"
  fi

  printf 'Installer:       %s\n' "$INSTALLER_VERSION"
  printf 'Container:       %s\n' "$state"
  printf 'Image:           %s\n' "$image"
  printf 'Restarts:        %s\n' "$restarts"
  printf 'StartedAt:       %s\n' "$started"
  printf 'Health:          %s\n' "$health"
  printf 'Xray:            %s\n' "$xray"
  printf 'CAP_NET_ADMIN:   %s\n' "$cap"
  printf 'Node Plugins:    %s\n' "$plugin_state"
  printf 'BBR/TCP CC:      %s\n' "$bbr"
  printf 'Firewall:        %s\n' "$firewall"
  printf 'Spamhaus guard:  %s\n' "$spamhaus_guard"
  printf 'SSH egress:      %s\n' "$outbound_ssh_guard"
  printf 'DNS egress:      %s\n' "$dns_reflection_guard"
  printf 'BitTorrent:      %s\n' "$bittorrent_guard"
  printf 'Port 47800:      %s\n' "$port_guard_status"
  printf 'SSH Fail2ban:    %s\n' "$ssh_jail_status"
  printf 'Maintenance:     %s\n' "$maintenance"
  printf 'QUIC runtime:    %s\n' "$quic_runtime"
  printf 'xHTTP recovery:  %s\n' "$xhttp_guard"
  if legacy_reboot_required; then
    printf 'Legacy reboot:   required (one planned reboot)\n'
  else
    printf 'Legacy reboot:   not required\n'
  fi
  if command -v ss >/dev/null 2>&1; then
    printf 'Control port:    %s\n' "$(ss -H -ltn "sport = :${NODE_PORT:-2222}" 2>/dev/null | grep . >/dev/null && echo listening || echo not-listening)"
  fi
  if bool_true "$ENABLE_XHTTP"; then
    printf 'xHTTP upstream:  %s\n' "$(xhttp_upstream_ready && echo ready || echo absent)"
  fi
  if [[ -x "$PROFILE_HEALTH_SCRIPT" ]]; then
    require_trusted_root_file "$PROFILE_HEALTH_SCRIPT"
    timeout 18 python3 -IB "$PROFILE_HEALTH_SCRIPT" || warn "Нет результата проверки профиля."
  elif command -v ss >/dev/null 2>&1; then
    printf 'Configured UDP:  %s\n' "$(udp_port_listening "${HYSTERIA_PORT:-443}" && echo listening || echo not-listening)"
  fi
  if [[ -r "$TLS_DIR/fullchain.pem" ]]; then
    printf 'TLS expires:     %s\n' "$(openssl x509 -in "$TLS_DIR/fullchain.pem" -noout -enddate 2>/dev/null | cut -d= -f2-)"
  fi
  if [[ -r "$MASKED_BBR_CONTRACT_FILE" ]]; then
    printf 'Masked contract: %s\n' "$MASKED_BBR_CONTRACT_FILE"
  fi
}

select_rollback_backup() {
  local selected="$BACKUP_REQUEST"
  local candidate=""
  local backup_root_real=""
  if [[ -z "$selected" ]]; then
    while IFS= read -r candidate; do
      [[ -r "$candidate/manifest.env" ]] || continue
      grep -Eqx 'BACKUP_FORMAT=(2|3)' "$candidate/manifest.env" || continue
      selected="$candidate"
      break
    done < <(find "$BACKUP_ROOT" -mindepth 1 -maxdepth 1 -type d \
      -regextype posix-extended -regex '.*/[0-9]{8}T[0-9]{6}Z' -print 2>/dev/null | sort -r)
  fi
  [[ -n "$selected" ]] || die "Не найден полный backup format 2/3 в $BACKUP_ROOT."
  backup_root_real="$(realpath -e "$BACKUP_ROOT" 2>/dev/null || true)"
  selected="$(realpath -e "$selected" 2>/dev/null || true)"
  [[ -n "$backup_root_real" && -n "$selected" && "$selected" == "$backup_root_real"/* ]] || \
    die "Backup должен находиться в $BACKUP_ROOT."
  [[ "$(basename "$selected")" =~ ^[0-9]{8}T[0-9]{6}Z$ ]] || die "Некорректное имя backup: $selected"
  [[ -r "$selected/manifest.env" ]] || die "Не найден manifest backup: $selected"
  grep -Eqx 'BACKUP_FORMAT=(2|3)' "$selected/manifest.env" || die "Backup не завершён или имеет неподдерживаемый format."
  printf '%s' "$selected"
}

run_install() {
  [[ ! -e /etc/monitor-ssh-peers/master-mode ]] || die "На мастер-панели используется отдельный агент."
  collect_inputs
  if command -v python3 >/dev/null 2>&1 && command -v openssl >/dev/null 2>&1; then
    validate_panel_ips_strict
    validate_secret_payload
  elif bool_true "$DRY_RUN"; then
    warn "Python 3/OpenSSL отсутствует: dry-run выполнил базовую проверку; строгая JSON/IP/PKI-проверка будет после установки зависимостей."
  fi
  preflight_host
  if (( RESUME_TLS )); then
    [[ -n "$XHTTP_DOMAIN" ]] || die "--resume-tls требует домен для TLS."
    if (( ! DEFER_DOCKER_START )); then select_tls_resume_image; fi
  fi
  print_plan

  if bool_true "$DRY_RUN"; then
    log "Dry-run завершён: изменений не внесено."
    return 0
  fi

  if ! bool_true "$YES" && ! bool_true "$STANDARD_INSTALL"; then
    ask_bool 'Применить этот план? Краткий перезапуск ноды прервёт подключения. [y/д/N/н]'
    bool_true "$PROMPT_VALUE" || {
      log "Отменено: изменений нет."
      return 0
    }
  fi

  # No later phase asks the operator for input. Background-terminal stop
  # signals must not suspend package hooks or tee below sudo-rs.
  trap '' TTIN TTOU
  create_backup
  touch "$BACKUP_DIR/transport-backup" "$BACKUP_DIR/profile-health-backup"
  install_base_packages
  read_monitor_site
  validate_panel_ips_strict
  validate_secret_payload
  configure_ssh_protection
  disable_unused_sctp
  install_port_guard
  ensure_docker
  load_private_binding
  if (( RESUME_TLS && DEFER_DOCKER_START )); then select_tls_resume_image; fi
  DEFER_DOCKER_START=0
  # The verified Hysteria patch is compiled before node files are rendered.
  # Low-memory VPSes therefore need their requested swap before this step.
  if bool_true "$AUTO_SWAP" && profile_scope_target && [[ "$PROFILE_MODE" != compare ]]; then
    node_reserve install "$BACKUP_DIR"
  fi
  configure_small_swap
  if (( ! RESUME_TLS )); then
    select_and_pull_image
  fi
  prepare_hysteria_revocation_guard
  render_node_files
  stop_legacy_units
  prepare_directories
  cleanup_legacy_files
  configure_minimal_sysctl
  configure_quic_runtime_tuning
  write_logrotate
  configure_log_hygiene_and_maintenance
  write_firewall
  configure_antiabuse_guards
  # The automatic receiver starts after installation of the local identity.
  # The monitoring panel never logs into nodes to transfer the IP list.
  install_ssh_peers_pull_module
  write_cover_assets
  write_masked_bbr_contract
  configure_xhttp_module
  install_rendered_files
  activate_monitor_sync
  configure_xhttp_socket_guard
  activate_node
  start_xhttp_socket_guard
  configure_profile_health
  verify_node
  if tokervpn_ip_checks_enabled; then
    case "$(read_live_profile_for_cover_check ip-checks)" in
      active) log "TokerVPN: DNS и блокировка подключений к сервисам проверки IP подтверждены в профиле." ;;
      missing) die "TokerVPN: действующий профиль Xray не получил политику проверки IP." ;;
      *) log "TokerVPN: модуль проверки IP установлен; он применит политику после загрузки профиля панели." ;;
    esac
  fi
  verify_antiabuse_guards
  verify_ssh_protection
  cleanup_legacy_bittorrent_runtime
  refresh_dns_reflection_guard_runtime
  configure_cascade_reconcile
  configure_transport_watch
  write_state
  restore_security_timers_if_legacy
  record_legacy_reboot_requirement

  MUTATION_STARTED=0
  # Apply only after the installation has committed. The timer retries after boot.
  log "Автоматическая проверка маршрутов локальных туннелей"
  timeout 40 python3 -IB "$PROFILE_HEALTH_SCRIPT" --ensure-routes || warn "Маршруты повторно проверит таймер."
  log "Установка Node завершена; готовность клиентского VPN проверяется отдельно"
  show_status
  print_profile_contract
  if legacy_reboot_required; then
    warn "Старые MTU/RPS/offload/qdisc/DNS/SSH runtime-настройки могли остаться в памяти ядра. Выполните один плановый reboot после проверки доступности ноды."
  fi
  if [[ -e /run/reboot-required ]]; then
    warn "Установленные обновления ОС требуют плановой перезагрузки. Текущее ядро: $(uname -r)."
  fi
  printf '\nBackup для ручного rollback: %s\n' "$BACKUP_DIR"
  printf 'Rollback: sudo bash setup-remnanode.sh rollback --backup %q\n' "$BACKUP_DIR"
  printf 'Логи Node: sudo bash setup-remnanode.sh logs\n'
  printf 'Логи Xray: sudo bash setup-remnanode.sh xray-logs\n'
}

follow_logs() {
  local kind="$1"
  local -a follow=()
  bool_true "$DRY_RUN" || follow=(-f)
  warn "Логи могут содержать IP клиентов и сведения о профиле. Не публикуйте их без проверки."
  # The installer never prints .env or docker inspect Config.Env. Mask the
  # exact current SECRET_KEY too, in case a upstream error included its value.
  if [[ "$kind" == "logs" ]]; then
    docker logs --timestamps --tail 200 "${follow[@]}" remnanode 2>&1 | redact_log_stream
  else
    [[ -f "$LOG_DIR/current" ]] || die "Нет $LOG_DIR/current. Проверьте назначение профиля и статус Xray."
    tail -n 200 "${follow[@]}" "$LOG_DIR/current" | redact_log_stream
  fi
}

redact_log_stream() {
  python3 -u -c '
import re, sys
secret = ""
try:
    with open(sys.argv[1], encoding="utf-8") as stream:
        for line in stream:
            if line.startswith("SECRET_KEY="):
                secret = line.split("=", 1)[1].strip().strip(chr(34)).strip(chr(39))
                break
except OSError:
    pass
try:
    for line in sys.stdin:
        if secret:
            line = line.replace(secret, "[SECRET_KEY REDACTED]")
        line = re.sub(r"(?i)(SECRET_KEY\s*[=:]\s*)\S+", r"\1[REDACTED]", line)
        print(line, end="", flush=True)
except (BrokenPipeError, KeyboardInterrupt):
    pass
' "$ENV_FILE"
}

empty_docker_after_tls_rollback() {
  # A clean install can leave the Docker *package* installed but stopped.
  # Never activate the socket before backup, or guess about a custom root.
  local latest="" manifest=""
  [[ "$MODE" == install && -z "$BACKUP_REQUEST" && ! -e "$ENV_FILE" && ! -e "$COMPOSE_FILE" &&
     ! -e "$STATE_FILE" && -d "$BACKUP_ROOT" && ! -L "$BACKUP_ROOT" ]] || return 1
  bool_true "$DRY_RUN" && return 1
  standard_install_requested || (( RESUME_TLS )) || return 1
  latest="$(select_rollback_backup 2>/dev/null)" || return 1
  manifest="$latest/manifest.env"
  [[ -s "$latest/failed-node-root.tgz" && -s "$latest/core-revocation-selftest.json" &&
     ( -f "$latest/certbot-http01.log" || -f "$latest/certbot-dns01.log" ) ]] || return 1
  grep -Fxq 'HAD_CONTAINER=0' "$manifest" && grep -Fxq 'WAS_RUNNING=0' "$manifest" || return 1
  docker_uses_empty_default_root
}

docker_uses_empty_default_root() {
  local command_line="" containers="/var/lib/docker/containers"
  [[ ! -e /etc/docker/daemon.json && ! -L /var/lib/docker && -d "$containers" && ! -L "$containers" ]] || return 1
  command_line="$(systemctl show docker.service -p ExecStart --value)" || return 1
  [[ "$command_line" == *'/usr/bin/dockerd '* && "$command_line" != *'--data-root'* &&
     "$command_line" != *'--config-file'* && "$command_line" != *' -g'* ]] || return 1
  find "$containers" -maxdepth 0 -empty -print | grep -Fxq "$containers"
}

assert_local_docker_context() {
  # Host-network mounts/firewall must never be combined with a remote daemon.
  [[ -z "${DOCKER_HOST:-}" || "${DOCKER_HOST:-}" == unix:///var/run/docker.sock ]] || \
    die "DOCKER_HOST должен указывать на локальный /var/run/docker.sock."
  [[ -z "${DOCKER_CONTEXT:-}" || "${DOCKER_CONTEXT:-}" == default ]] || die "Нужен default Docker context."
  if command -v docker >/dev/null 2>&1; then
    [[ "$(docker context show 2>/dev/null)" == default ]] || die "Активен не default Docker context; переключите его вручную."
    # Even a READ request to docker.socket can start an inactive daemon.
    if ! systemctl is-active --quiet docker.service; then
      if empty_docker_after_tls_rollback; then
        DEFER_DOCKER_START=1
        log "Обнаружен откат установки TLS без контейнеров. Docker запустится после резервного копирования."
      else
        die "Docker daemon остановлен. Запустите его вручную; installer не использует socket activation для preflight/status/dry-run."
      fi
    fi
  fi
}

main() {
  parse_args "$@"
  if ! bool_valid "$DRY_RUN" || ! bool_valid "$YES"; then
    die "DRY_RUN и YES должны быть boolean."
  fi
  (( BASH_VERSINFO[0] > 4 || (BASH_VERSINFO[0] == 4 && BASH_VERSINFO[1] >= 4) )) || die "Нужен Bash 4.4+ на Linux."
  [[ "$(uname -s)" == Linux ]] || die "Установщик запускается только на Linux-ноде, не на macOS/Windows."
  require_root
  assert_local_docker_context
  if ! bool_true "$DRY_RUN" && [[ "$MODE" != status && "$MODE" != logs && "$MODE" != xray-logs ]]; then
    acquire_lock
  fi

  case "$MODE" in
    status)
      load_saved_state
      show_status
      ;;
    logs|xray-logs)
      trap 'exit 0' INT TERM
      follow_logs "$MODE"
      ;;
    rollback)
      rollback_from_backup "$(select_rollback_backup)"
      show_status
      ;;
    install|update|repair)
      run_install
      ;;
    *)
      die "Неизвестный mode: $MODE"
      ;;
  esac
}

if [[ "${BASH_SOURCE[0]:-}" == "$0" ]]; then
  main "$@"
fi
