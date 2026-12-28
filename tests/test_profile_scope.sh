#!/usr/bin/env bash
# No node credentials, panel requests or changes to running containers.
set -Eeuo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."
source ./setup-remnanode.sh
if ! command -v sha256sum >/dev/null; then
  sha256sum() { shasum -a 256 "$@"; }
fi
STAGE_DIR="$(mktemp -d)"
ip() {
  [[ "$*" == "-o -4 addr show scope global" ]] || return 1
  printf '2: eth0 inet 192.0.2.111/24 scope global eth0\n'
  printf '3: eth1 inet %s/32 scope global eth1\n' "$test_address"
}
digest() { printf '%s' "$1" | sha256sum | awk '{print $1}'; }
test_pin="$(digest test-node)"
single_sum="$(sed "s/__NODE_PIN__/$test_pin/" bin/tokervpn-profile-scope.cjs | sha256sum | awk '{print $1}')"
single_binding="$(digest 192.0.2.11) single $test_pin $single_sum"
PROFILE_BINDING="$single_binding"
test_address=192.0.2.12
(
  docker() { exit 91; }
  fetch_verified_module() { exit 92; }
  SELECTED_IMAGE=unchanged
  SELECTED_IMAGE_ID=unchanged
  PANEL_IP=192.0.2.11
  prepare_profile_scope_image
  report_profile_scope unused
  [[ "$SELECTED_IMAGE" == unchanged && "$SELECTED_IMAGE_ID" == unchanged ]]
)
test_address=192.0.2.11
profile_scope_target
[[ "$(sha256sum bin/tokervpn-profile-scope.cjs | awk '{print $1}')" == "$PROFILE_SCOPE_MODULE_SHA256" ]]
printf 'unsupported' >"$STAGE_DIR/unknown.js"
if patch_profile_scope "$STAGE_DIR/unknown.js" 2>"$STAGE_DIR/error"; then exit 93; fi
grep -Fq 'Unsupported RemnaNode bundle' "$STAGE_DIR/error"
[[ "$(cat "$STAGE_DIR/unknown.js")" == unsupported ]]
(
  SELECTED_IMAGE=remnanode-profile-scope:example
  docker() {
    [[ "$*" == "logs --since start --tail 1000 remnanode" ]] || exit 94
    printf '[profile-scope] local profile comparison active\n'
    printf '[profile-scope] native profile comparison\n'
  }
  report_profile_scope start >"$STAGE_DIR/status" 2>&1
  grep -Fq 'штатное сравнение профиля' "$STAGE_DIR/status"
)
# All bindings are synthetic. Templates without a binding have no target.
[[ "$(sha256sum bin/tokervpn-profile-multi.cjs | awk '{print $1}')" == "$PROFILE_SCOPE_MULTI_SHA256" ]]
write_profile_scope_module "$STAGE_DIR/bound.cjs"
[[ "$(sha256sum "$STAGE_DIR/bound.cjs" | awk '{print $1}')" == "$single_sum" ]]
(
  test_address=192.0.2.16
  expected="$({
    sed -e "s/__NODE_PIN__/$test_pin/" -e '/^module\.exports={capture,unchanged};$/q' bin/tokervpn-profile-multi.cjs
    printf '%s\n' 'module.exports.updatePeers = () => false;'
  } | sha256sum | awk '{print $1}')"
  PROFILE_BINDING="$(digest "$test_address") compare $test_pin $expected"
  profile_scope_target
  [[ "$PROFILE_MODE" == compare ]]
  write_profile_scope_module "$STAGE_DIR/bound.cjs"
  node -e 'if (require(process.argv[1]).updatePeers({}, {}) !== false) process.exit(1)' "$STAGE_DIR/bound.cjs"
)
for invalid in "" "$single_binding extra" "$single_binding"$'\n'"$single_binding" \
    "$single_binding $test_pin $test_pin $test_pin" "bad multi $test_pin $single_sum"; do
  PROFILE_BINDING="$invalid"
  if profile_scope_target; then exit 90; fi
  [[ -z "$PROFILE_SCOPE_EXPECTED$PROFILE_SCOPE_PIN$WATCH_ENTRY" ]]
done
test_checksum="$(sed "s/__NODE_PIN__/$test_pin/" bin/tokervpn-profile-multi.cjs | sha256sum | awk '{print $1}')"
multi_binding="$(digest 192.0.2.15) multi $test_pin $test_checksum"
PROFILE_BINDING="$multi_binding"
test_address=192.0.2.15
profile_scope_target
[[ "$PROFILE_SCOPE_PIN" == "$test_pin" ]]
write_profile_scope_module "$STAGE_DIR/bound.cjs"
[[ "$(sha256sum "$STAGE_DIR/bound.cjs" | awk '{print $1}')" == "$test_checksum" ]]
if (
  PROFILE_SCOPE_EXPECTED="$PROFILE_SCOPE_MODULE_SHA256"
  write_profile_scope_module "$STAGE_DIR/bound.cjs"
) 2>"$STAGE_DIR/error"; then exit 96; fi
grep -Fq 'не совпадает с проверенной версией' "$STAGE_DIR/error"
test_address=192.0.2.12
if profile_scope_target; then exit 95; fi
[[ -z "$PROFILE_SCOPE_PIN" && -z "$PROFILE_SCOPE_EXPECTED" ]]
test_address=192.0.2.11
PROFILE_BINDING="$single_binding"
profile_scope_target
[[ "$PROFILE_SCOPE_PIN" == "$test_pin" && "$PROFILE_SCOPE_EXPECTED" == "$single_sum" ]]
(
  PROFILE_BINDING="$single_binding $(digest "$test_address") $(digest peer) $(digest node.example.org)"
  profile_scope_target
  [[ "$WATCH_ENTRY" == "$(digest "$test_address")" && "$WATCH_DOMAIN" == "$(digest node.example.org)" ]]
)
(
  COMPOSE_FILE="$STAGE_DIR/compose"
  PROFILE_SCOPE_FILE="$STAGE_DIR/scope"
  select_monitor_panel() { MONITOR_AUTO_PANEL=fixture; }
  fetch_private_binding() { return 1; }
  load_private_binding 2>/dev/null
  [[ -z "$PROFILE_BINDING" ]]
  printf 'image: remnanode-profile-scope:fixture\n' >"$COMPOSE_FILE"
  recover_installed_binding() { return 1; }
  if (load_private_binding) 2>/dev/null; then exit 97; fi
  printf '%s\n' "$single_binding" >"$PROFILE_SCOPE_FILE"
  chmod 600 "$PROFILE_SCOPE_FILE"
  require_trusted_root_file() { [[ -f "$1" && ! -L "$1" ]]; }
  stat() { if [[ "$2" == %a ]]; then echo 600; else echo 210; fi; }
  load_private_binding 2>/dev/null
  [[ "$PROFILE_MODE" == single && "$PROFILE_BINDING" == "$single_binding" ]]
  fetch_private_binding() { echo legacy; }
  load_private_binding
  [[ "$PROFILE_MODE" == single && "$PROFILE_BINDING" == "$single_binding" ]]
  fetch_private_binding() { printf '%s\n' "$multi_binding"; }
  if (load_private_binding) 2>/dev/null; then exit 98; fi
  [[ "$(cat "$PROFILE_SCOPE_FILE")" == "$single_binding" ]]
  rm -f "$PROFILE_SCOPE_FILE" "$COMPOSE_FILE"
)
if (( EUID == 0 )); then
  (
    SSH_PEERS_NODE_IP="$STAGE_DIR/node-ip"
    TRANSPORT_SCRIPT="$STAGE_DIR/no-watch"
    printf '1.1.1.1\n' >"$SSH_PEERS_NODE_IP"
    timeout() {
      [[ "$1" == 12 && "$2" == docker && "$3" == cp && "$4" == remnanode:/opt/app/dist/tokervpn-profile-scope.cjs ]] || return 1
      cp "$STAGE_DIR/bound.cjs" "$5"
    }
    for PROFILE_BINDING in "$single_binding" "$multi_binding"; do
      if [[ "$PROFILE_BINDING" == "$single_binding" ]]; then test_address=192.0.2.11; else test_address=192.0.2.15; fi
      profile_scope_target
      write_profile_scope_module "$STAGE_DIR/bound.cjs"
      [[ "$(recover_installed_binding)" == "$(digest 1.1.1.1) $PROFILE_MODE $PROFILE_SCOPE_PIN $PROFILE_SCOPE_EXPECTED" ]]
    done
    printf '//tampered\n' >>"$STAGE_DIR/bound.cjs"
    if recover_installed_binding >/dev/null 2>&1; then exit 99; fi
    rm -f "$SSH_PEERS_NODE_IP"
  )
fi
echo "PASS profile scope selection, module pin and incompatible bundle refusal"

# Optional integration on the disposable amd64 CI runner only.
[[ "${1:-}" == --docker ]] || exit 0
SELECTED_IMAGE="ghcr.io/remnawave/node@sha256:cf2c999a4239be7ea9b09beba04cb61934cedf20840a51b9835ab05e38b9b4d8"
docker pull "$SELECTED_IMAGE"
SELECTED_IMAGE_ID="$(docker image inspect --format '{{.Id}}' "$SELECTED_IMAGE")"
CORE_REVOCATION_SHA256="$(docker run --rm --network none --cap-drop ALL --entrypoint sha256sum \
  "$SELECTED_IMAGE_ID" /usr/local/bin/xray | awk '{print $1}')"
base="$SELECTED_IMAGE"
base_id="$SELECTED_IMAGE_ID"
# Only synthetic data is rendered. No service is activated.
rm -f "$STAGE_DIR/bound.cjs" "$STAGE_DIR/profile-template.cjs" "$STAGE_DIR/unknown.js" "$STAGE_DIR/error" "$STAGE_DIR/status"
rmdir "$STAGE_DIR"
SECRET_VALUE=synthetic
STANDARD_INSTALL=1
ENV_FILE=/dev/null
render_node_files
grep -Fq "image: $SELECTED_IMAGE" "$STAGE_DIR/docker-compose.yml"
grep -Fq 'NODE_OPTIONS=--require=' "$STAGE_DIR/.env"
[[ "$SELECTED_IMAGE" == remnanode-profile-scope:* && "$SELECTED_IMAGE_ID" != "$base_id" ]]
built="$SELECTED_IMAGE_ID"
SELECTED_IMAGE="$base"
SELECTED_IMAGE_ID="$base_id"
RESUME_TLS=1
prepare_profile_scope_image
[[ "$SELECTED_IMAGE_ID" == "$built" ]]
echo "PASS verified cold build and reuse without rebuilding"

# Verify another install from the same base with the multi-inbound variant.
test_address=192.0.2.15
PROFILE_BINDING="$multi_binding"
SELECTED_IMAGE="$base"
SELECTED_IMAGE_ID="$base_id"
RESUME_TLS=0
STAGE_DIR="$STAGE_DIR/multi"
mkdir -m 0700 "$STAGE_DIR"
prepare_profile_scope_image
[[ "$PROFILE_SCOPE_PIN" == "$test_pin" && "$SELECTED_IMAGE_ID" != "$built" ]]
multi_id="$SELECTED_IMAGE_ID"
SELECTED_IMAGE="$base"
SELECTED_IMAGE_ID="$base_id"
RESUME_TLS=1
prepare_profile_scope_image
[[ "$SELECTED_IMAGE_ID" == "$multi_id" ]]
STAGE_DIR="$(dirname "$STAGE_DIR")"
echo "PASS verified multi-inbound image and reuse"
