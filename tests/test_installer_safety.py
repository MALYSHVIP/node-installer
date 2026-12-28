"""Offline tests; mutating commands are mocked. BASH_BIN must be Bash >= 4.4."""
import hashlib
import os
from pathlib import Path
import re
import shlex
import subprocess
import tempfile
import unittest

SCRIPT = (Path(__file__).resolve().parents[1] / "setup-remnanode.sh").resolve()
BASH = os.environ.get("BASH_BIN", "bash")


class InstallerTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory(prefix="remnanode-test-")
        self.addCleanup(self.tmp.cleanup)
        self.root = Path(self.tmp.name)

    def shell(self, code, ok=True):
        prelude = f"""
source {shlex.quote(str(SCRIPT))}
trap - ERR INT TERM
T={shlex.quote(str(self.root))}
systemctl() {{ echo UNEXPECTED_SYSTEMCTL >&2; return 90; }}
docker() {{ echo UNEXPECTED_DOCKER >&2; return 90; }}
nft() {{ echo UNEXPECTED_NFT >&2; return 90; }}
apt-get() {{ echo UNEXPECTED_APT >&2; return 90; }}
swapon() {{ return 1; }}
sleep() {{ :; }}
certbot_family_supported() {{ return 1; }}
acme_directory_ready() {{ echo UNEXPECTED_ACME >&2; return 90; }}
"""
        r = subprocess.run([BASH, "-c", prelude + code], capture_output=True, text=True, timeout=20)
        if ok:
            self.assertEqual(r.returncode, 0, r.stdout + r.stderr)
        else:
            self.assertNotEqual(r.returncode, 0, r.stdout + r.stderr)
        self.assertNotIn("UNEXPECTED_", r.stderr)
        return r

    def test_udp_defaults_never_shrink_existing_buffers(self):
        self.shell("""
SYSCTL_FILE="$T/sysctl.conf"
sysctl() {
 if [[ "$1" == -p ]]; then return 0; fi
 case "$2" in
  net.core.rmem_default) echo 16777216;;
  net.core.wmem_default) echo 4194304;;
  net.core.rmem_max|net.core.wmem_max) echo 134217728;;
  net.core.netdev_max_backlog|net.ipv4.tcp_max_syn_backlog) echo 65536;;
  net.ipv4.tcp_available_congestion_control) echo 'reno cubic bbr';;
  net.ipv4.tcp_congestion_control) echo bbr;;
  *) echo 0;;
 esac
}
modprobe() { :; }
EXPECT_HYSTERIA=1
configure_minimal_sysctl
grep -qx 'net.core.rmem_default = 16777216' "$SYSCTL_FILE"
grep -qx 'net.core.wmem_default = 4194304' "$SYSCTL_FILE"
grep -qx 'net.core.rmem_max = 134217728' "$SYSCTL_FILE"
grep -qx 'net.core.wmem_max = 134217728' "$SYSCTL_FILE"
grep -qx 'net.core.netdev_max_backlog = 65536' "$SYSCTL_FILE"
""")

    def test_apt_noninteractive_input_and_config_policy(self):
        self.shell("""
prepare_package_network() { :; }
apt_log_path_for_attempt() { printf '%s/apt.log' "$T"; }
apt-get() {
 [[ ! -t 0 ]] || exit 85
 if read -r value; then exit 86; fi
 printf '%s\n' "$@" >"$T/apt-args"
}
apt_retry install -y package
for value in Dpkg::Use-Pty=0 Dpkg::Options::=--force-confdef Dpkg::Options::=--force-confold; do
 grep -Fqx "$value" "$T/apt-args"
done
""")

    def test_package_phase_inherits_ignored_terminal_stop_signals(self):
        self.shell("""
collect_inputs() { :; }
validate_panel_ips_strict() { :; }
validate_secret_payload() { :; }
preflight_host() { :; }
print_plan() { :; }
create_backup() {
 python3 -c 'import signal; assert signal.getsignal(signal.SIGTTIN)==signal.SIG_IGN; assert signal.getsignal(signal.SIGTTOU)==signal.SIG_IGN'
 exit 0
}
YES=1
run_install
""")

    def test_plan_hides_runtime_values(self):
        self.shell("""
PANEL_IPS=192.0.2.10
XHTTP_DOMAIN=node.example.com
MASKED_BBR_DOMAIN=second.example.org
ENABLE_MASKED_BBR=1
ENABLE_XHTTP=1
SECRET_VALUE=fixture-only
print_plan >"$T/plan"
! grep -Eq '192[.]0[.]2[.]10|node[.]example|second[.]example|fixture-only' "$T/plan" || exit 99
""")

    def test_syntax(self):
        subprocess.run([BASH, "-n", str(SCRIPT)], check=True)

    def test_acme_retries_a_transient_validation_error(self):
        self.shell("""
BACKUP_DIR="$T"
XHTTP_DOMAIN=node.example.com
timeout() {
  [[ "$1" == --kill-after=5s && "$2" == 110s && "$3" == certbot ]]
  printf 'attempt\\n' >>"$T/attempts"
  if (( $(wc -l <"$T/attempts") == 1 )); then
    printf 'Type: connection\\nDetail: Error getting validation data\\n' >&2
    return 1
  fi
  echo 'certificate ready'
}
verify_acme_http_path() { printf 'check\\n' >>"$T/checks"; }
request_letsencrypt_certificate certonly --webroot
(( $(wc -l <"$T/attempts") == 2 && $(wc -l <"$T/checks") == 1 ))
grep -qx 'certificate ready' "$T/certbot-http01.log"
""")

    def test_acme_stops_after_confirmed_different_target(self):
        result = self.shell(r"""
BACKUP_DIR="$T"
XHTTP_DOMAIN=node.example.com
ACME_PROXY_FILE="$T/none"
MUTATION_STARTED=1
rollback_from_backup() { echo rollback >>"$T/rollback"; }
run_certbot_attempt() {
  echo try >>"$T/attempts"
  echo 'Type: connection'
  echo 'Detail: 192.0.2.9: Fetching http://node.example.com/.well-known/acme-challenge/opaque: Connection refused'
  return 1
}
timeout() {
  [[ "$1 $2 $3 $4 $5 $6" == "8s python3 -I - $XHTTP_DOMAIN $T/certbot-http01.log" ]] || return 91
  cat >/dev/null
}
request_letsencrypt_certificate certonly --webroot
""", ok=False)
        self.assertIn("Проверьте A/AAAA и TCP/80", result.stdout + result.stderr)
        self.assertEqual((self.root / "attempts").read_text(), "try\n")
        self.assertEqual((self.root / "rollback").read_text(), "rollback\n")
        for value in ("192.0.2.9", "node.example.com", "opaque"):
            self.assertNotIn(value, result.stdout + result.stderr)

    def test_acme_mismatch_uses_ca_dns_and_interfaces(self):
        from unittest.mock import patch
        import ipaddress
        import json
        import socket
        src = SCRIPT.read_text().split("<<'PY_TARGET'\n", 1)[1].split("\nPY_TARGET", 1)[0]
        scope = {}
        exec(src.split("\nsys.exit(", 1)[0], scope)
        log = self.root / "certbot.log"
        def mismatch(failed, records, interfaces, name="node.example.org", prefix=""):
            log.write_text(f"  Detail: {prefix}{failed}: Fetching http://{name}/.well-known/acme-challenge/test: Timeout during connect\n")
            payload = json.dumps([{"addr_info": [{"local": ip} for ip in interfaces]}])
            with patch.object(socket, "getaddrinfo", return_value=[(0,0,0,"",(ip,80)) for ip in records]), \
                    patch.object(subprocess, "check_output", return_value=payload):
                return scope["mismatch"]("node.example.org", log)

        old, own = "192.0.2.9", "192.0.2.10"
        v6, own6 = "2001:db8::1", "2001:db8::2"
        self.assertFalse(mismatch(old, [old], ["198.51.100.2"]))
        self.assertFalse(mismatch(old, [old], []))
        # Treat documentation-only fixture addresses as public in these cases.
        with patch.object(ipaddress.IPv4Address, "is_global", True), \
                patch.object(ipaddress.IPv6Address, "is_global", True):
            self.assertTrue(mismatch(old, [old], [own]))
            self.assertTrue(mismatch("["+v6+"]", [v6], [own6], prefix="During secondary validation: "))
            self.assertTrue(mismatch(v6, [v6], [own6]))
            self.assertFalse(mismatch(old, [old], [own6]))
            self.assertFalse(mismatch(old, [own], [own6, own]))
            self.assertFalse(mismatch(old, [old, own], [own]))
            self.assertFalse(mismatch(old, [old, own6], [own, own6]))
            self.assertFalse(mismatch(old, [old], [own], name="other.example.org"))
            self.assertFalse(mismatch(old, ["192.0.2.11"], [own]))

    def test_acme_diagnostic_failure_allows_normal_retry(self):
        self.shell(r"""
BACKUP_DIR="$T"
ACME_PROXY_FILE="$T/none"
XHTTP_DOMAIN=node.example.com
find_usable_certbot_lineage() { return 1; }
verify_acme_http_path() { echo checked >>"$T/checks"; }
timeout() { [[ "$1" == 8s ]] && echo called >>"$T/probes"; return 124; }
run_certbot_attempt() {
  echo try >>"$T/attempts"
  [[ -f "$T/checks" ]] && return 0
  echo 'Type: connection'
  echo 'Detail: 192.0.2.9: Fetching http://node.example.com/.well-known/acme-challenge/test: Connection refused'
  return 1
}
request_letsencrypt_certificate certonly --webroot
[[ "$(cat "$T/probes")" == called && "$(cat "$T/checks")" == checked ]]
(( $(wc -l <"$T/attempts") == 2 ))
""")

    def test_acme_local_only_success_with_no_hairpin_is_private(self):
        result = self.shell(r"""
NGINX_ACME_ROOT="$T/root"
mkdir -p "$NGINX_ACME_ROOT/.well-known/acme-challenge"
XHTTP_DOMAIN=node.example.com
curl() {
  local body=""
  [[ " $* " == *' -s '* && " $* " != *' -sS '* ]] || return 99
  if [[ " $* " == *' --resolve '* ]]; then
    while [[ "$1" != -o ]]; do shift; done
    body="$2"
    cat "$NGINX_ACME_ROOT"/.well-known/acme-challenge/rwnode-preflight.* >"$body"
    printf 200
  else
    printf 000
    return 7
  fi
}
verify_acme_http_path
""")
        self.assertNotIn("node.example.com", result.stdout + result.stderr)
        self.assertIn("A/AAAA", result.stdout + result.stderr)

    def test_acme_does_not_retry_wrong_challenge_content(self):
        result = self.shell("""
BACKUP_DIR="$T"
XHTTP_DOMAIN=node.example.com
timeout() {
  printf 'attempt\\n' >>"$T/attempts"
  printf 'Type: unauthorized\\nDetail: Invalid response\\n' >&2
  return 1
}
verify_acme_http_path() { return 90; }
request_letsencrypt_certificate certonly --webroot
""", ok=False)
        self.assertIn('TLS для указанного домена не выпущен', result.stderr)
        self.assertNotIn('node.example.com', result.stderr)
        self.assertEqual((self.root / 'attempts').read_text(), 'attempt\n')

    def test_acme_timeout_then_missing_authorization_then_success(self):
        self.shell(r"""
BACKUP_DIR="$T"
ACME_PROXY_FILE="$T/none"
XHTTP_DOMAIN=node.example.com
find_usable_certbot_lineage() { return 1; }
certbot_family_supported() { return 1; }
sleep() { echo "$1" >>"$T/waits"; }
verify_acme_http_path() { echo ok >>"$T/checks"; }
timeout() {
  [[ "$*" == '--kill-after=5s 110s certbot certonly --webroot' ]] || exit 89
  echo try >>"$T/attempts"
  case $(wc -l <"$T/attempts" | tr -d ' ') in
    1) echo 'requests.exceptions.ReadTimeout: Read timed out. (read timeout=45)' >&2; return 1 ;;
    2) echo 'Error finalizing order :: authorizations for these identifiers not found: node.example.com' >&2; return 1 ;;
    3) echo 'issued' ;;
    *) exit 88 ;;
  esac
}
request_letsencrypt_certificate certonly --webroot
""")
        self.assertEqual((self.root / 'waits').read_text().split(), ['15', '45'])
        self.assertEqual((self.root / 'checks').read_text().split(), ['ok'] * 2)
        self.assertEqual((self.root / 'certbot-http01.log').read_text(), 'issued\n')
        logs = list(self.root.glob('certbot-http01.attempt-*.log'))
        self.assertEqual(len(logs), 2)
        for log in logs:
            self.assertEqual(log.stat().st_mode & 0o777, 0o600)

    def test_acme_exhaustion_is_bounded_and_rolls_back_once(self):
        result = self.shell(r"""
BACKUP_DIR="$T"
ACME_PROXY_FILE="$T/none"
XHTTP_DOMAIN=node.example.com
MUTATION_STARTED=1
rollback_from_backup() { echo rollback >>"$T/rollback"; }
find_usable_certbot_lineage() { return 1; }
sleep() { echo "$1" >>"$T/waits"; }
verify_acme_http_path() { echo ok >>"$T/checks"; }
timeout() {
  echo try >>"$T/attempts"
  echo 'Error finalizing order :: authorizations for these identifiers not found: node.example.com'
  return 1
}
request_letsencrypt_certificate certonly
""", ok=False)
        self.assertEqual((self.root / 'waits').read_text().split(), ['15', '45', '90'])
        self.assertEqual((self.root / 'attempts').read_text().split(), ['try'] * 4)
        self.assertEqual((self.root / 'checks').read_text().split(), ['ok'] * 3)
        self.assertEqual((self.root / 'rollback').read_text().split(), ['rollback'])
        self.assertIn('--resume-tls', result.stderr)
        self.assertNotIn('TCP/80', result.stderr)

    def test_acme_permanent_errors_override_timeout(self):
        self.shell(r"""
for failure in 'Type: unauthorized' 'NXDOMAIN' 'Invalid response' 'Incorrect TXT record' \
 'urn:ietf:params:acme:error:rateLimited' 'HTTP 429' 'Retry-After: 500' \
 'too many failed authorizations' 'Type: caa' 'CERTIFICATE_VERIFY_FAILED' \
 'accountDoesNotExist' 'urn:ietf:params:acme:error:rejectedIdentifier'; do
  printf '%s\nReadTimeout\n' "$failure" >"$T/error"
  [[ "$(acme_failure_kind "$T/error" 124)" == stop ]]
done
echo 'unknown error' >"$T/error"
[[ "$(acme_failure_kind "$T/error" 1)" == stop ]]
[[ "$(acme_failure_kind "$T/error" 124)" == transport ]]
""")

    def test_acme_recover_completed_order_before_another_request(self):
        self.shell(r"""
BACKUP_DIR="$T"
ACME_PROXY_FILE="$T/none"
CERTBOT_DNS_CREDENTIALS="$T/no-token"
XHTTP_DOMAIN=node.example.com
TLS_DIR="$T"
tls_pair_usable_for_domain() { [[ "$1" == "$T/managed/fullchain.pem" ]]; }
find_usable_certbot_lineage() { [[ -e "$T/issued" ]] && echo "$T/managed"; }
verify_acme_http_path() { [[ ! -e "$T/issued" ]]; }
copy_tls_pair() { [[ "$*" == "$T/managed/fullchain.pem $T/managed/privkey.pem" ]]; }
timeout() { [[ ! -e "$T/issued" ]] || exit 89; touch "$T/issued"; return 124; }
obtain_or_copy_certificate
[[ "$CERTBOT_MANAGED" == 1 && "$CERTBOT_LINEAGE_DIR" == "$T/managed" ]]
""")

    def test_acme_reject_certificate_for_different_hostname(self):
        self.shell(r"""
openssl() {
  [[ "$*" == *"-checkhost node.example.com"* ]] && echo 'Hostname node.example.com does match certificate' ||
    echo 'Hostname wrong.example.com does NOT match certificate'
  return 0
}
certificate_matches_domain cert node.example.com
if certificate_matches_domain cert wrong.example.com; then exit 90; fi
""")

    def test_acme_optional_proxy_rotation_is_scoped_and_quiet(self):
        result = self.shell(r"""
BACKUP_DIR="$T"
XHTTP_DOMAIN=node.example.com
ACME_PROXY_FILE="$T/proxies"
require_trusted_root_file() { [[ "$1" == "$ACME_PROXY_FILE" ]]; }
stat() { echo '0:600'; }
printf '%s\n' '# private routes' 'a.example.org:3128' 'b.example.org:3128' 'c.example.org:3128' >"$ACME_PROXY_FILE"
find_usable_certbot_lineage() { return 1; }
unset HTTPS_PROXY https_proxy
export NO_PROXY='*' no_proxy='*'
verify_acme_http_path() { [[ -z "${HTTPS_PROXY:-}" && "$NO_PROXY" == '*' ]]; }
timeout() {
  echo "${HTTPS_PROXY:-direct}" >>"$T/routes"
  if [[ -n "${HTTPS_PROXY:-}" ]]; then
    [[ "$https_proxy" == "$HTTPS_PROXY" && -z "$NO_PROXY$no_proxy" ]] || exit 90
  fi
  [[ "${HTTPS_PROXY:-}" == http://c.example.org:3128 ]] && return 0
  case "${HTTPS_PROXY:-direct}" in
    direct) echo 'Requesting https://acme-v02.api.letsencrypt.org/directory: Connection refused' ;;
    http://a.example.org:3128) echo 'Network is unreachable' ;;
    *) echo "ProxyError $HTTPS_PROXY" ;;
  esac
  return 1
}
request_letsencrypt_certificate certonly
verify_acme_http_path
""")
        self.assertEqual((self.root / 'routes').read_text().split(),
                         ['direct'] + [f'http://{c}.example.org:3128' for c in 'abc'])
        self.assertNotIn('.example.org:3128', result.stdout + result.stderr)

    def test_acme_malformed_proxy_file_is_never_executed(self):
        self.shell(r"""
ACME_PROXY_FILE="$T/proxies"
require_trusted_root_file() { :; }
stat() { echo '0:600'; }
for entry in 'host:123;touch $T/bad' 'user:pass@host:3128' 'host:65536' 'host:0' '$(touch $T/bad)'; do
  echo "$entry" >"$ACME_PROXY_FILE"
  if (load_acme_proxies); then exit 89; fi
done
printf 'a:1\nb:2\nc:3\nd:4\n' >"$ACME_PROXY_FILE"
if (load_acme_proxies); then exit 89; fi
echo host:3128 >"$ACME_PROXY_FILE"
stat() { echo '0:644'; }
if (load_acme_proxies); then exit 89; fi
[[ ! -e "$T/bad" ]]
""")

    def test_acme_dns_retries_preserve_arguments_and_skip_http(self):
        result = self.shell(r"""
BACKUP_DIR="$T"
XHTTP_DOMAIN=node.example.com
load_acme_proxies() { exit 89; }
verify_acme_http_path() { exit 89; }
find_usable_certbot_lineage() { return 1; }
certbot_family_supported() { return 0; }
acme_directory_ready() { return 0; }
run_certbot_attempt() {
  [[ "$1" == 180s && -z "$2" && "$4" == certonly && "$5" == --dns-cloudflare ]] || exit 90
  echo "${3:-normal}" >>"$T/family"
  echo 'sensitive-dns-output'
  [[ "$3" == 6 ]] && return 0
  return 124
}
request_acme_certificate dns01 180s certonly --dns-cloudflare
""")
        self.assertEqual((self.root / 'family').read_text().split(), ['4', '6'])
        self.assertNotIn('sensitive-dns-output', result.stdout + result.stderr)

    def test_acme_family_preference_only_reorders_ca_answers(self):
        self.shell(r"""
cat >"$T/fixture.py" <<'PY'
import socket, sys
assert sys.argv[1:] == ["certonly", "--webroot"]
fn = socket.getaddrinfo
fn.__globals__["resolve"] = lambda *a, **k: [(socket.AF_INET6,), (socket.AF_INET,)]
ca = "acme-v02.api.letsencrypt.org"
assert fn(ca, 443) == [(socket.AF_INET,), (socket.AF_INET6,)]
assert fn(ca, 80)[0][0] == socket.AF_INET6
assert fn("node.example.org", 443)[0][0] == socket.AF_INET6
PY
timeout() {
  [[ "$3 $4 $5" == '/usr/bin/python3 -I -c' && "$8" == /usr/bin/certbot ]]
  python3 -I -c "$6" "$7" "$T/fixture.py" "${@:9}"
}
run_certbot_attempt 110s '' 4 certonly --webroot
""")

    def test_acme_direct_fallback_never_prefers_unreachable_family(self):
        self.shell(r"""
acme_directory_ready() { [[ "$1" == 4 ]]; }
[[ "$(acme_direct_family 6)" == 4 && "$(acme_direct_family 4)" == 4 ]]
acme_directory_ready() { [[ "$1" == 6 ]]; }
[[ "$(acme_direct_family 4)" == 6 ]]
acme_directory_ready() { return 1; }
[[ -z "$(acme_direct_family 4)" ]]
""")

    def test_resume_tls_preserves_standard_input_and_disallows_update(self):
        self.shell(r"""
PANEL_IPS_INPUT=panel.example.com
parse_args install --resume-tls
standard_install_requested
[[ "$RESUME_TLS" == 1 ]]
if (parse_args update --resume-tls); then exit 90; fi
""")

    def test_resume_tls_reuses_only_verified_images_without_build(self):
        fixture = r"""
BACKUP_DIR="$T"
parse_args install --resume-tls
id_base="sha256:$(printf 'a%.0s' {1..64})"
id_fixed="sha256:$(printf 'b%.0s' {1..64})"
hash="$(printf 'c%.0s' {1..64})"
mktemp() { mkdir -p "$T/build"; echo "$T/build"; }
write_core_revocation_probe() { :; }
core_fix_architecture() { echo amd64; }
core_revocation_probe_image() {
  echo "$1" >>"$T/probes"
  echo '{}' >"$2"
  if [[ "$1" == "$id_base" ]]; then return 42; fi
  [[ "$1" == remnanode-hysteria-revoke:* ]]
}
docker() {
  case "$*" in
    *pull*|build*) echo UNEXPECTED_BUILD >&2; exit 92 ;;
    'image inspect --format {{.Id}} remnanode-hysteria-revoke:'*) echo "$id_fixed" ;;
    'image inspect --format {{.Id}} '*) echo "$id_base" ;;
    *org.opencontainers.image.source*) echo https://github.com/remnawave/node ;;
    *RepoDigests*) echo "ghcr.io/remnawave/node@$id_base" ;;
    *Architecture*) echo amd64 ;;
    *revocation.base*) echo "$id_base" ;;
    *revocation.overlay*) echo "$CORE_FIX_OVERLAY_SHA256" ;;
    *revocation.sha256*) echo "$hash" ;;
    'image inspect remnanode-hysteria-revoke:'*) [[ "$scenario" != missing ]] ;;
    'image inspect sha256:'*)
      printf '[{"RootFS":{"Layers":["base"]}},{"RootFS":{"Layers":["%s","patch"]}}]' "$layer" ;;
    'run '*xray*' version') echo 'Xray 26.7.28 (Xray) 5ca6f4b linux/amd64' ;;
    'run '*sha256sum*) echo "$hash" ;;
    *) echo UNEXPECTED_DOCKER >&2; exit 91 ;;
  esac
}
select_tls_resume_image
prepare_hysteria_revocation_guard
[[ "$SELECTED_IMAGE_ID" == "$id_fixed" && "$CORE_REVOCATION_MODE" == patched-verified ]]
"""
        self.shell('scenario=reuse\nlayer=base\n' + fixture)
        self.assertEqual(len((self.root / 'probes').read_text().splitlines()), 2)
        missing = self.shell('scenario=missing\nlayer=base\n' + fixture, ok=False)
        self.assertIn("Сборка отключена", missing.stderr)
        tampered = self.shell('scenario=wrong\nlayer=other\n' + fixture, ok=False)
        self.assertIn("Derived Node base layers changed", tampered.stderr)

    def test_resume_tls_stopped_docker_only_after_empty_install_rollback(self):
        self.shell(r"""
PANEL_IPS_INPUT=panel.example.com
BACKUP_ROOT="$T"
ENV_FILE="$T/env"
COMPOSE_FILE="$T/compose"
STATE_FILE="$T/state"
select_rollback_backup() { echo "$T"; }
docker_uses_empty_default_root() { [[ "$empty" == 1 ]]; }
docker() { [[ "$*" == "context show" ]] || exit 91; echo default; }
systemctl() { [[ "$*" == 'is-active --quiet docker.service' ]] || exit 92; return 3; }
printf 'HAD_CONTAINER=0\nWAS_RUNNING=0\n' >"$T/manifest.env"
echo test >"$T/failed-node-root.tgz"
echo test >"$T/core-revocation-selftest.json"
empty=1
if empty_docker_after_tls_rollback; then exit 93; fi
touch "$T/certbot-http01.log"
assert_local_docker_context
[[ "$DEFER_DOCKER_START" == 1 ]]
empty=0
if empty_docker_after_tls_rollback; then exit 94; fi
empty=1
DRY_RUN=1
if empty_docker_after_tls_rollback; then exit 95; fi
DRY_RUN=0
MODE=status
if empty_docker_after_tls_rollback; then exit 96; fi
MODE=install
echo 'HAD_CONTAINER=1' >"$T/manifest.env"
if empty_docker_after_tls_rollback; then exit 97; fi
""")

    def test_unconfigured_node_stays_offline_and_preserves_receiver(self):
        self.shell("""
MONITOR_SITE="$T/no-settings"
SSH_PEERS_FILE="$T/no-peers"
SSH_PEERS_PULL_SCRIPT="$T/old-receiver"
SSH_PEERS_SCRIPT="$T/applier"
NODE_ROOT="$T"
read_monitor_site
[[ "$MONITOR_READY" == 0 && -z "$MONITOR_ADMIN_IP" ]]
install_verified_python_module() { echo "$1" >>"$T/modules"; }
timeout() { exit 33; }
touch "$SSH_PEERS_PULL_SCRIPT"
install_ssh_peers_pull_module
! grep -qx remnanode-ssh-peers-pull "$T/modules"
rm "$SSH_PEERS_PULL_SCRIPT"
install_ssh_peers_pull_module
[[ "$(grep -cx remnanode-ssh-peers-pull "$T/modules")" == 1 ]]
STANDARD_INSTALL=1
tokervpn_ip_checks_enabled
""")

    def test_monitor_settings_are_not_sourced(self):
        self.shell("""
MONITOR_SITE="$T/site"
require_trusted_root_file() { :; }
printf '%s\\n' 'monitor.example.com' '$(touch "$T/leak")' 'invalid' > "$MONITOR_SITE"
chmod 0600 "$MONITOR_SITE"
read_monitor_site
""", ok=False)
        self.assertFalse((self.root / 'leak').exists())

    def ssh_jail(self, config, socket="", status=0, ok=True, existing=""):
        jail = Path(tempfile.mkdtemp(dir=self.root)) / "ssh.local"
        result = self.shell(f"""
SSH_JAIL={shlex.quote(str(jail))}
PANEL_IPS=192.0.2.10
SSH_CONNECTION="192.0.2.11 40000 192.0.2.12 22"
sshd() {{
  [[ "$*" == -T ]] || return 2
  printf '%s\\n' {shlex.quote(config)}
  return {status}
}}
systemctl() {{
  [[ "$*" == 'show -p ActiveState -p Listen ssh.socket' ]] || return 2
  printf '%s\\n' {shlex.quote(socket)}
}}
existing={shlex.quote(existing)}
if [[ -n "$existing" ]]; then printf '%s' "$existing" >"$SSH_JAIL"; fi
prepare_ssh_jail
cat "$SSH_JAIL"
""", ok=ok)
        self.assertEqual(jail.is_file(), ok)
        return result

    def test_sshd_port_case_and_deduplication(self):
        for config, expected in (
                ("port 22", "22"),
                ("Port 22\nAddressFamily any\nListenAddress [::]:22\nListenAddress 0.0.0.0:22", "22"),
                ("PORT 3022\nport 2222\nPort 3022\nGatewayPorts no", "3022,2222"),
                ("port 22\nlistenaddress 0.0.0.0:2222\nListenAddress [::]:2200", "2222,2200"),
                ("ListenAddress [2001:db8::1]:65535", "65535")):
            with self.subTest(config=config):
                out = self.ssh_jail(config).stdout
                self.assertIn(f"\nport = {expected}\n", out)
                self.assertIn("ignoreip = 127.0.0.1/8 ::1 192.0.2.10 192.0.2.11", out)

    def test_ssh_socket_must_be_active(self):
        listeners = "Listen=[::]:4422 (Stream)\nListen=0.0.0.0:4422 (Stream)\nListen=0.0.0.0:123 (Datagram)"
        for state, expected in (("active", "4422"), ("inactive", "2222")):
            out = self.ssh_jail("Port 2222", f"ActiveState={state}\n{listeners}").stdout
            self.assertIn(f"\nport = {expected}\n", out)

    def test_missing_or_invalid_ssh_ports_do_not_guess(self):
        for config, socket, status in (
                ("GatewayPorts no", "", 0), ("Port 0", "", 0), ("Port 65536", "", 0),
                ("Port 2222\nPort 22,tcp", "", 0), ("Port 22", "", 1),
                ("Port 22", "ActiveState=active\nListen=/tmp/status (Stream)", 0)):
            with self.subTest(config=config, socket=socket, status=status):
                result = self.ssh_jail(config, socket, status, ok=False)
                self.assertIn("[ERROR] Не удалось определить порты SSH", result.stderr)

    def test_existing_ssh_jail_keeps_operator_settings(self):
        original = "[sshd]\nport = 2200\nmaxretry = 4\n"
        self.assertEqual(self.ssh_jail("Port 2200", existing=original).stdout, original)


    def test_fail2ban_reload_waits_for_the_control_socket(self):
        self.shell("""
SSH_JAIL="$T/ssh.local"
PANEL_IPS=192.0.2.10
sshd() { printf 'port 22\\n'; }
apt_retry() { :; }
systemctl() { :; }
timeout() {
  [[ "$*" == '2s fail2ban-client ping' ]]
  if [[ ! -e "$T/starting" ]]; then touch "$T/starting"; return 255; fi
  touch "$T/ready"
}
fail2ban-client() {
  [[ "$1" == -t ]] || [[ "$1" == reload && -e "$T/ready" ]]
}
configure_ssh_protection
""")

    def test_xhttp_tcp_requires_a_loopback_listener(self):
        self.shell("""
XHTTP_DOMAIN=node.example.com
XHTTP_TCP_PORT=18443
validate_xhttp
ss() { printf 'LISTEN 0 128 127.0.0.1:18443 0.0.0.0:*\\n'; }
xhttp_upstream_ready
ss() { printf 'LISTEN 0 128 0.0.0.0:18443 0.0.0.0:*\\n'; }
if xhttp_upstream_ready; then exit 90; fi
nginx() { echo 'nginx version: nginx/1.28.3' >&2; }
render_nginx_xhttp_site >"$T/site"
grep -Fq 'grpc_pass 127.0.0.1:18443;' "$T/site"
""")

    @unittest.skipUnless(os.getuid() == 0 and Path('/proc/net/unix').is_file(), 'requires root on Linux')
    def test_xhttp_recovery_cleans_only_stale_xray_sockets(self):
        self.shell("""
ENABLE_XHTTP=1
XHTTP_SOCKET="$T/primary.socket"
XHTTP_GUARD_SCRIPT="$T/guard.sh"
XHTTP_GUARD_SERVICE="$T/guard.service"
XHTTP_GUARD_TIMER="$T/guard.timer"
XHTTP_GUARD_MARKER="$T/guard.marker"
LOCK_FILE="$T/installer.lock"
systemctl() { :; }
python3 - "$T" <<'PY' &
from pathlib import Path
import socket
import sys
import time

root = Path(sys.argv[1])
for name in ('primary.socket', 'xrxh-uk3.socket', 'xrxh-no-lock.socket', 'other.socket'):
    path = root / name
    with socket.socket(socket.AF_UNIX) as server:
        server.bind(str(path))
    if name != 'xrxh-no-lock.socket':
        path.with_suffix('.socket.lock').touch()
with socket.socket(socket.AF_UNIX) as server:
    path = root / 'xrxh-live.socket'
    server.bind(str(path))
    path.with_suffix('.socket.lock').touch()
    server.listen(1)
    (root / 'ready').touch()
    until = time.monotonic() + 8
    while not (root / 'done').exists() and time.monotonic() < until:
        time.sleep(0.03)
PY
listener=$!
for attempt in {1..100}; do
  [[ ! -e "$T/ready" ]] || break
  command sleep 0.02
done
[[ -e "$T/ready" ]]
configure_xhttp_socket_guard
[[ ! -e "$T/primary.socket" && ! -e "$T/xrxh-uk3.socket" ]]
[[ -S "$T/xrxh-live.socket" && -S "$T/xrxh-no-lock.socket" && -S "$T/other.socket" ]]
touch "$T/done"
wait "$listener"
""")

    def test_nginx_security_versions(self):
        self.shell("""
nginx_version_is_fixed ubuntu:noble 1.24.0-2ubuntu7.20
nginx_version_is_fixed ubuntu:resolute 1.28.3-2ubuntu1.14
nginx_version_is_fixed debian:bookworm 1.22.1-9+deb12u11
nginx_version_is_fixed debian:trixie 1.26.3-3+deb13u11
nginx_version_is_fixed ubuntu:noble 1.30.7-1~noble
nginx_version_is_fixed ubuntu:noble 1.31.9-1~noble
if nginx_version_is_fixed ubuntu:noble 1.24.0-2ubuntu7.19 ||
   nginx_version_is_fixed debian:bookworm 1.22.1-9+deb12u9 ||
   nginx_version_is_fixed ubuntu:noble 1.31.8-1~noble; then
  exit 1
fi
""")

    def test_port_guard_conflicts_with_public_port_range(self):
        self.shell("""
ENABLE_XHTTP=0; ENABLE_MASKED_BBR=0; PUBLIC_UDP_PORTS=47799-47801
validate_settings
""", ok=False)

    def test_nginx_hardening_keeps_custom_site_and_is_repeatable(self):
        self.shell("""
NGINX_MAIN_CONF="$T/nginx.conf"
NGINX_DEFAULT_SITE="$T/default"
XHTTP_DOMAIN=node.example.com
printf 'http {\\n  # server_tokens off;\\n  ssl_protocols TLSv1 TLSv1.1 TLSv1.2 TLSv1.3;\\n  ssl_prefer_server_ciphers on;\\n}\\n' >"$NGINX_MAIN_CONF"
printf 'custom vhost\\n' >"$NGINX_DEFAULT_SITE"
dpkg-query() { printf '/etc/nginx/sites-available/default 00000000000000000000000000000000\\n'; }
md5sum() { printf '11111111111111111111111111111111\\n'; }
harden_nginx_defaults
[[ "$NGINX_CONFIG_CHANGED" == 1 ]]
grep -qx '  ssl_protocols TLSv1.2 TLSv1.3;' "$NGINX_MAIN_CONF"
grep -qx '  server_tokens off;' "$NGINX_MAIN_CONF"
grep -qx 'custom vhost' "$NGINX_DEFAULT_SITE"
md5sum() { printf '00000000000000000000000000000000\\n'; }
harden_nginx_defaults
grep -Fq 'https://node.example.com$request_uri' "$NGINX_DEFAULT_SITE"
grep -Fq 'location ^~ /.well-known/acme-challenge/' "$NGINX_DEFAULT_SITE"
NGINX_CONFIG_CHANGED=0
harden_nginx_defaults
[[ "$NGINX_CONFIG_CHANGED" == 0 ]]
""")

    def test_help_without_root(self):
        output = subprocess.check_output([BASH, str(SCRIPT), "--help"], text=True)
        self.assertIn("Node 3.4.2", output)
        self.assertIn("видимым вводом", output)

    def test_visible_secret_prompt(self):
        self.shell("declare -f ask_secret | grep -q 'ask \"SECRET_KEY'; declare -f ask | grep -q 'read -e -r -p'")

    def test_standard_install_does_not_override_advanced_or_maintenance(self):
        self.shell("""
PANEL_IPS_INPUT=192.0.2.10
standard_install_requested
( parse_args --dry-run; standard_install_requested )
for mode in update repair; do
  ( parse_args "$mode"; ! standard_install_requested )
done
for option in --advanced --yes --no-xhttp --no-hysteria --no-firewall --upgrade-system; do
  ( parse_args install "$option"; ! standard_install_requested )
done
( SECRET_FILE=/tmp/unused; ! standard_install_requested )
( XHTTP_DOMAIN_INPUT=node.example.com; ! standard_install_requested )
""")

    def test_standard_invalid_domain_blank_key_and_early_failure(self):
        result = self.shell("""
PANEL_IPS_INPUT=192.0.2.10
load_saved_state() { :; }
validate_existing_compose_overrides() { :; }
create_backup() { echo UNEXPECTED_BACKUP >&2; }
ask_bool() { echo UNEXPECTED_QUESTION >&2; exit 86; }
ask() {
  count=$((count + 1))
  case "$count" in
    1) PROMPT_VALUE=192.0.2.1 ;;
    2) PROMPT_VALUE=node.example.com ;;
    3) PROMPT_VALUE="" ;;
    4) PROMPT_VALUE=short ;;
    *) echo UNEXPECTED_INPUT >&2; exit 87 ;;
  esac
}
count=0
run_install
""", ok=False)
        self.assertIn("Некорректная длина SECRET_KEY", result.stderr)
        self.assertIn("пустая строка", result.stderr)

    def test_maintenance_keeps_saved_identity(self):
        self.shell("""
for mode in update repair; do
  (
    MODE="$mode"
    PANEL_IPS_INPUT=192.0.2.10
    load_saved_state() {
      ENABLE_XHTTP=1
      ENABLE_MASKED_BBR=0
      XHTTP_DOMAIN_INPUT=old.example.com
    }
    detect_legacy_xhttp() { :; }
    validate_existing_compose_overrides() { :; }
    detect_existing_secret() { SECRET_VALUE="$(printf '%0128d' 1)"; }
    ask() { echo UNEXPECTED_INPUT >&2; exit 88; }
    collect_inputs
    [[ "$STANDARD_INSTALL" == 0 && "$XHTTP_DOMAIN" == old.example.com && ${#SECRET_VALUE} == 128 ]]
  )
done
""")

    def test_transport_readiness_follows_the_selected_profile(self):
        self.shell("""
PROFILE_WAIT_SECONDS=0
STANDARD_INSTALL=1
ENABLE_XHTTP=1
ENABLE_MASKED_BBR=0
EXPECT_HYSTERIA=1
XHTTP_TCP_PORT=17444
REQUIRE_PROFILE_READY=1
docker() { echo true; }
systemctl() { :; }
ss() { echo listener; }
nginx() { :; }
verify_local_tls_h2_alpn() { :; }
profile_contract() { echo "$payload"; }
verify_local_xhttp_h2_edge() { echo edge >>"$T/probes"; }
xhttp_upstream_ready() { [[ "$payload" == *17444 ]]; }
write_firewall() { exit 81; }
for kind in xhttp-only hysteria-only mixed; do
  : >"$T/probes"
  case "$kind" in
    xhttp-only) payload="ready 1 1 - - 0 0 0 0 17444" ;;
    hysteria-only) payload="ready 1 0 5451 5451 0 1 0 0 -" ;;
    mixed) payload="ready 3 1 443,5443 443,5443 0 2 0 0 17444" ;;
  esac
  verify_profile_transports
  [[ "$PROFILE_VERIFIED" == 1 ]]
  case "$kind" in
    xhttp-only|mixed) [[ "$(cat "$T/probes")" == edge ]] ;;
    hysteria-only) [[ ! -s "$T/probes" ]] ;;
  esac
done
payload="degraded 2 0 5451 5451 0 3 1 0 -"
verify_profile_transports
[[ "$PROFILE_VERIFIED" == 0 ]]
REQUIRE_PROFILE_READY=0
for payload in "pending 0 0 - - 0 0 0 0 -" "degraded 1 0 - - 1 0 0 0 -" "malformed"; do
  verify_profile_transports
  [[ "$PROFILE_VERIFIED" == 0 ]]
done
HYSTERIA_PORT_EXPLICIT=x
HYSTERIA_PORT=443
payload="ready 1 0 5451 5451 0 1 0 0 -"
verify_profile_transports
[[ "$PROFILE_VERIFIED" == 0 ]]
""")

    def test_additional_hysteria_requires_owned_socket_and_managed_firewall(self):
        self.shell("""
STANDARD_INSTALL=1
docker() { echo '42 xray'; }
ss() { echo "UNCONN users:((xray,pid=$owner,fd=5))"; }
write_firewall() { echo applied >>"$T/ufw"; }
owner=43
verify_additional_hysteria_listener
[[ "$PUBLIC_UDP_PORTS" == 443 && ! -e "$T/ufw" ]]
owner=42
( PUBLIC_UDP_PORTS_EXPLICIT=x; verify_additional_hysteria_listener; [[ ! -e "$T/ufw" ]] )
( MANAGE_FIREWALL=0; verify_additional_hysteria_listener; [[ ! -e "$T/ufw" ]] )
verify_additional_hysteria_listener
verify_additional_hysteria_listener
[[ "$PUBLIC_UDP_PORTS" == 443,8443 && "$(cat "$T/ufw")" == applied ]]
""")

    def test_policy_payload_matches_pinned_digest(self):
        module = SCRIPT.parent / "bin" / "tokervpn-ip-checks.cjs"
        digest = hashlib.sha256(module.read_bytes()).hexdigest()
        self.assertIn(f'IP_CHECKS_SHA256="{digest}"', SCRIPT.read_text())

    def test_booleans(self):
        self.shell("""
for v in 1 true TRUE yes on; do bool_valid "$v"; bool_true "$v"; done
for v in 0 false FALSE no off; do bool_valid "$v"; ! bool_true "$v"; done
! bool_valid garbage
""")

    def test_ports(self):
        self.shell("""
for v in '' 443 1,65535 443,8000-9000; do validate_ports_csv "$v"; done
port_in_csv 8450 '443,8000-9000'
! port_in_csv 9001 '443,8000-9000'
for v in 0 65536 ,443 443, 443,,80 00080 9000-8000 1-2-3 999999999999999999999999999; do
  ! validate_ports_csv "$v" || exit 2
done
""")

    def test_domains(self):
        self.shell("""
validate_domain node.example.com
validate_domain xn--e1afmkfd.xn--p1ai
for v in .example.com example..com -node.example.com node-.example.com 'node;evil.com'; do
  ! validate_domain "$v" || exit 2
done
""")

    def test_ips(self):
        self.shell("""
validate_ipv4_cidr_basic 192.0.2.2
validate_ipv4_cidr_basic 192.0.2.0/24
validate_ipv6_cidr_basic 2001:db8::1/128
for v in 256.0.0.1 192.0.2.1/ 192.0.2.1/08 192.0.2.1/99 0.0.0.0/0; do
  ! validate_ipv4_cidr_basic "$v" || exit 2
done
! validate_ipv6_cidr_basic ::/0
PANEL_IPS='192.0.2.2 2001:db8::1/128'; validate_panel_ips_strict
""")

    def test_no_world_open_api(self):
        for ip in ["0.0.0.0/0", "::/0", "0.0.0.0", "ff00::/8", "2001:::5"]:
            with self.subTest(ip=ip):
                self.shell(f"PANEL_IPS={shlex.quote(ip)}; validate_panel_ips_strict", ok=False)

    def test_defaults(self):
        self.shell("""
[[ "$NODE_VERSION" == 3.4.2 && "$MIN_XRAY_VERSION" == 26.7.28 ]]
[[ "$ENABLE_QUIC_TUNING" == 0 && "$ENABLE_OUTBOUND_SSH_GUARD" == 1 ]]
[[ "$ENABLE_DNS_REFLECTION_GUARD" == 1 && "$EXPECT_HYSTERIA" == 0 ]]
ENABLE_XHTTP=0; ENABLE_MASKED_BBR=0; validate_settings
""")

    def test_bad_settings(self):
        for code in [
            "NODE_VERSION=2.8.0", "NODE_VERSION=4.0.0", "NODE_VERSION=3.4.2-beta",
            "NODE_IMAGE_INPUT=remnawave/node:latest", "NODE_IMAGE_INPUT=remnawave/node:2.8.0",
            "NODE_IMAGE_INPUT=evil.example/node:3.4.2", "NODE_PORT=443; PUBLIC_TCP_PORTS=443",
            "NODE_PORT=999999999999999999999999", "NODE_IMAGE_INPUT='image;touch /tmp/evil'",
        ]:
            with self.subTest(code=code):
                self.shell("ENABLE_XHTTP=0; " + code + "; validate_settings", ok=False)

    def test_explicit_official_image(self):
        self.shell("ENABLE_XHTTP=0; ENABLE_MASKED_BBR=0; NODE_IMAGE_INPUT=remnawave/node:3.4.2; validate_settings")

    def test_repair_does_not_restore_old_release(self):
        self.shell("""
STATE_FILE="$T/state"; INSTALLER_CONFIG="$T/absent"
printf 'SAVED_NODE_VERSION=2.8.0\nSAVED_NODE_IMAGE=remnawave/node:2.8.0\nSAVED_NODE_PORT=3333\nSAVED_ENABLE_OUTBOUND_SSH_GUARD=1\n' >"$STATE_FILE"
require_trusted_root_file() { :; }
MODE=repair; load_saved_state
[[ "$NODE_VERSION" == 3.4.2 && -z "$NODE_IMAGE_INPUT" && "$NODE_PORT" == 3333 ]]
[[ "$ENABLE_OUTBOUND_SSH_GUARD" == 1 ]]
NODE_PORT=4444; NODE_PORT_EXPLICIT=1; load_saved_state
[[ "$NODE_PORT" == 4444 ]]
""")

    def test_apt_failures_are_not_success(self):
        r = self.shell("""
prepare_package_network() { :; }
apt_log_path_for_attempt() { printf '%s/apt.log' "$T"; }
apt_output_contains_dns_error() { return 1; }
apt-get() { printf 'try\n' >>"$T/attempts"; echo 'mock failure'; return 100; }
apt_retry update
""", ok=False)
        self.assertEqual(r.returncode, 100)
        self.assertEqual((self.root / "attempts").read_text().count("try"), 4)

    def test_apt_success(self):
        self.shell("""
prepare_package_network() { :; }
apt_log_path_for_attempt() { printf '%s/apt.log' "$T"; }
apt-get() { echo mock-success; return 0; }
apt_retry update
""")

    def test_dry_run_no_backup(self):
        self.shell("""
DRY_RUN=1
collect_inputs() { :; }
validate_panel_ips_strict() { :; }
validate_secret_payload() { :; }
preflight_host() { :; }
print_plan() { :; }
create_backup() { exit 88; }
run_install
""")

    def test_dry_run_no_lock(self):
        self.shell("""
uname() { echo Linux; }
require_root() { :; }
assert_local_docker_context() { :; }
acquire_lock() { exit 88; }
run_install() { [[ "$DRY_RUN" == 1 ]]; }
main update --dry-run
""")

    def test_docker_no_socket_activation(self):
        r = self.shell("""
docker() { [[ "$*" == 'context show' ]] || exit 91; echo default; }
systemctl() { [[ "$*" == 'is-active --quiet docker.service' ]] || exit 91; return 3; }
assert_local_docker_context
""", ok=False)
        self.assertIn("остановлен", r.stderr)

    def test_remote_docker_rejected(self):
        self.shell("DOCKER_HOST=tcp://192.0.2.1:2375; assert_local_docker_context", ok=False)

    def test_render_compose(self):
        r = self.shell("""
SECRET_VALUE=AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
SELECTED_IMAGE=ghcr.io/remnawave/node:3.4.2
ENABLE_XHTTP=1
ENV_FILE="$T/old.env"
printf 'NFTABLES_LOGGING=false\nSNI_VERIFICATION=true\nCUSTOM_CORE_URL=https://bad.invalid/xray\n' >"$ENV_FILE"
docker() { [[ "$1" == compose ]]; }
render_node_files
cp "$STAGE_DIR/docker-compose.yml" "$T/compose.yml"
cp "$STAGE_DIR/.env" "$T/rendered.env"
""")
        import yaml
        node = yaml.safe_load((self.root / "compose.yml").read_text())["services"]["remnanode"]
        self.assertEqual(node["image"], "ghcr.io/remnawave/node:3.4.2")
        self.assertEqual(node["network_mode"], "host")
        self.assertEqual(node["cap_add"], ["NET_ADMIN"])
        self.assertIn("/dev/shm:/dev/shm:rw", node["volumes"])
        self.assertNotIn("privileged", node)
        self.assertNotIn("entrypoint", node)
        env = (self.root / "rendered.env").read_text()
        self.assertIn("NFTABLES_LOGGING=false", env)
        self.assertIn("SNI_VERIFICATION=true", env)
        self.assertNotIn("CUSTOM_CORE_URL", env)
        self.assertEqual((self.root / "rendered.env").stat().st_mode & 0o777, 0o600)
        self.assertNotIn("AAAA", r.stdout + r.stderr)

    def test_activation_scoped_to_node(self):
        self.shell("""
SELECTED_IMAGE_ID=sha256:111; SELECTED_IMAGE=remnawave/node:3.4.2
container_needs_recreate() { return 0; }
docker() {
  if [[ "$1 $2" == 'image inspect' ]]; then echo sha256:111; return 0; fi
  printf '%s\n' "$*" >"$T/activation"
}
activate_node
grep -q -- '--pull never remnanode' "$T/activation"
! grep -q -- '--remove-orphans' "$T/activation"
""")

    def test_changed_image_rejected(self):
        self.shell("SELECTED_IMAGE_ID=sha256:111; docker() { echo sha256:222; }; activate_node", ok=False)

    def test_secret_redacted(self):
        self.shell("""
ENV_FILE="$T/env"
printf 'SECRET_KEY=private-base64-value\n' >"$ENV_FILE"
printf 'hello private-base64-value\nSECRET_KEY=other-value\nnormal line\n' | redact_log_stream >"$T/log"
! grep -q 'private-base64-value\\|other-value' "$T/log"
grep -q 'normal line' "$T/log"
""")

    def test_profile_readiness(self):
        self.shell("PROFILE_VERIFIED=1; profile_not_ready 'missing socket'; [[ $PROFILE_VERIFIED == 0 ]]")
        self.shell("REQUIRE_PROFILE_READY=1; profile_not_ready 'missing socket'", ok=False)

    def test_http2_not_http1(self):
        self.shell("curl() { printf 'HTTP/1.1 400 Bad Request\\r\\n'; }; ! verify_local_xhttp_h2_edge")
        self.shell("curl() { printf 'HTTP/2 400\\r\\n'; }; verify_local_xhttp_h2_edge")

    def backup_fixture(self, version=3):
        folder = self.root / "backup"
        folder.mkdir()
        (folder / "manifest.env").write_text(f"BACKUP_FORMAT={version}\nHAD_NODE_ROOT=0\nHAD_CONTAINER=0\nHAD_SYSTEM_FILES=0\n")
        (folder / "sysctl-runtime.tsv").touch()
        if version == 3:
            (folder / "SHA256SUMS").write_text("".join(
                f"{hashlib.sha256((folder / name).read_bytes()).hexdigest()}  {name}\n"
                for name in ["manifest.env", "sysctl-runtime.tsv"]))
        return shlex.quote(str(folder))

    def shim(self):
        return """
require_trusted_root_file() { :; }
sha256sum() {
  if [[ -x /usr/bin/sha256sum ]]; then /usr/bin/sha256sum "$@"; elif [[ "$1" == --check ]]; then command shasum -a 256 -c "$3"; else command shasum -a 256 "$@"; fi
}
"""

    def test_dry_rollback(self):
        folder = self.backup_fixture()
        r = self.shell(self.shim() + f"DRY_RUN=1; rollback_from_backup {folder}")
        self.assertIn("Изменений нет", r.stdout)

    def test_corrupt_backup(self):
        folder = self.backup_fixture()
        with (self.root / "backup/manifest.env").open("a") as f:
            f.write("# corrupted\n")
        r = self.shell(self.shim() + f"rollback_from_backup {folder}", ok=False)
        self.assertIn("checksum mismatch", r.stderr)

    def test_missing_checksums(self):
        folder = self.backup_fixture()
        (self.root / "backup/SHA256SUMS").unlink()
        r = self.shell(self.shim() + f"rollback_from_backup {folder}", ok=False)
        self.assertIn("без SHA256SUMS", r.stderr)

    def test_legacy_backup(self):
        folder = self.backup_fixture(2)
        r = self.shell(self.shim() + f"DRY_RUN=1; rollback_from_backup {folder}")
        self.assertIn("Legacy backup", r.stderr)

    def test_backup_atomic_checksums(self):
        self.shell(self.shim() + """
BACKUP_ROOT="$T/backups"; NODE_ROOT="$T/absent"
docker() { return 1; }
legacy_units() { :; }; managed_units() { :; }
backup_system_paths() { BACKUP_HAS_SYSTEM_FILES=0; }
backup_sysctl_runtime() { : >"$BACKUP_DIR/sysctl-runtime.tsv"; }
create_backup
[[ "$MUTATION_STARTED" == 1 && -z "$BACKUP_STAGE_DIR" ]]
[[ -f "$BACKUP_DIR/SHA256SUMS" ]]
grep -qx 'BACKUP_FORMAT=3' "$BACKUP_DIR/manifest.env"
""")

    def test_generated_shell_syntax(self):
        blocks = re.findall(r"<<('?EOF'?)\n(#!/usr/bin/env bash\n.*?)\nEOF", SCRIPT.read_text(), re.S)
        self.assertGreaterEqual(len(blocks), 9)
        for index, (delimiter, content) in enumerate(blocks):
            if delimiter == "EOF":
                content = re.sub(r"\\([$\\])", r"\1", content)
            r = subprocess.run([BASH, "-n"], input=content, text=True, capture_output=True)
            self.assertEqual(r.returncode, 0, f"script #{index}: {r.stderr}")

    def test_embedded_python_syntax(self):
        blocks = re.findall(r"<<'PY'\n(.*?)\nPY", SCRIPT.read_text(), re.S)
        self.assertGreaterEqual(len(blocks), 5)
        for index, content in enumerate(blocks):
            compile(content, f"embedded-python-{index}", "exec")



    def test_subshell_failure_rolls_back_once(self):
        self.shell("""
MUTATION_STARTED=1; BACKUP_DIR="$T/backup"
rollback_from_backup() { printf 'rollback\\n' >>"$T/rollback-count"; }
trap 'on_error $? $LINENO' ERR
out="$(false)"
""", ok=False)
        self.assertEqual((self.root / "rollback-count").read_text().splitlines(), ["rollback"])

    def test_subshell_cannot_clean_parent_stage(self):
        self.shell("""
STAGE_DIR="$T/stage"; mkdir "$STAGE_DIR"
ignored="$(cleanup_stage)"
[[ -d "$STAGE_DIR" ]]
""")

    def test_state_preserves_empty_ports(self):
        self.shell("""
STATE_FILE="$T/state"; INSTALLER_CONFIG="$T/absent"
printf "SAVED_PUBLIC_TCP_PORTS=''\nSAVED_PUBLIC_UDP_PORTS=''\n" >"$STATE_FILE"
require_trusted_root_file() { :; }
load_saved_state
[[ -z "$PUBLIC_TCP_PORTS" && -z "$PUBLIC_UDP_PORTS" ]]
""")

    def test_profile_option_conflict(self):
        self.shell("ENABLE_XHTTP=0; REQUIRE_PROFILE_READY=1; VERIFY_PROFILE_TRANSPORTS=0; validate_settings", ok=False)

    def test_root_file_permissions(self):
        self.shell("""
touch "$T/file"
stat() { case "$2" in %u) echo 0;; %a) echo 600;; esac; }
require_trusted_root_file "$T/file"
""")
        self.shell("""
touch "$T/file"
stat() { case "$2" in %u) echo 0;; %a) echo 666;; esac; }
require_trusted_root_file "$T/file"
""", ok=False)

    def test_real_pki_secret(self):
        self.shell("""
openssl req -x509 -newkey rsa:2048 -nodes -keyout "$T/ca.key" -out "$T/ca.pem" -days 365 -subj /CN=TestCA >/dev/null 2>&1
openssl req -newkey rsa:2048 -nodes -keyout "$T/node.key" -out "$T/node.csr" -subj /CN=TestNode >/dev/null 2>&1
openssl x509 -req -in "$T/node.csr" -CA "$T/ca.pem" -CAkey "$T/ca.key" -CAcreateserial -out "$T/node.pem" -days 365 >/dev/null 2>&1
openssl pkey -in "$T/ca.key" -pubout -out "$T/jwt.pem" >/dev/null 2>&1
SECRET_VALUE="$(python3 -c '
import base64,json,pathlib,sys
p=pathlib.Path(sys.argv[1])
d={k:(p/f).read_text() for k,f in dict(caCertPem="ca.pem",jwtPublicKey="jwt.pem",nodeCertPem="node.pem",nodeKeyPem="node.key").items()}
print(base64.b64encode(json.dumps(d).encode()).decode())
' "$T")"
sha256sum() { if [[ -x /usr/bin/sha256sum ]]; then /usr/bin/sha256sum; else command shasum -a 256; fi; }
validate_secret_basic
validate_secret_payload
[[ -z "$SECRET_CHECK_DIR" ]]
""")

    def test_invalid_pki_secret(self):
        self.shell("SECRET_VALUE=not-real-pki; validate_secret_payload", ok=False)

if __name__ == "__main__":
    unittest.main()
