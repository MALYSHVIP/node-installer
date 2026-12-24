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
PROFILE_SCOPE_ADDRESS_SHA256="$(printf %s 192.0.2.11 | sha256sum | awk '{print $1}')"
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
rm -f "$STAGE_DIR/unknown.js" "$STAGE_DIR/error" "$STAGE_DIR/status"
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
