#!/usr/bin/env bash
# ─────────────────────────────────────────────────────────────────
# ci/deploy-backend.sh — deploy the backend JARs in dist/jars to the VM
#
# Steps
#   1. preflight   connect (pinned host key), check the VM's repo is clean
#   2. sync code   check out the released commit on the VM (detached)
#                  (scripts, compose files and configs must match the JARs)
#   3. upload      copy dist/jars to a new release dir and verify SHA256SUMS
#   4. switch      stop services → back up current JARs → install new JARs → start
#   5. verify      wait for the gateway health check
#   6. rollback    if verify fails: restore the previous JARs and restart
#
# Env (from the workflow / your shell):
#   VM_HOST, VM_USER       where to deploy
#   VM_SSH_KEY_FILE        private key file   (CI writes the secret to a file)
#   VM_KNOWN_HOSTS_FILE    pinned host key    (CI writes VM_HOST_KEY to a file)
#   VM_APP_DIR             checkout on the VM (default ~/quick-commerce-microservices)
#   DEPLOY_SHA             commit to deploy   (default: local HEAD)
#   RELEASE_TAG            release tag (required; must point at the deployed commit)
#   HEALTH_TIMEOUT         seconds to wait for health (default 300)
# ─────────────────────────────────────────────────────────────────
source "$(dirname "$0")/lib.sh"
require ssh tar
cd "$REPO_ROOT"

: "${VM_HOST:?VM_HOST is not set}"
: "${VM_USER:?VM_USER is not set}"
: "${VM_SSH_KEY_FILE:?VM_SSH_KEY_FILE is not set}"
: "${VM_KNOWN_HOSTS_FILE:?VM_KNOWN_HOSTS_FILE is not set}"
VM_APP_DIR="${VM_APP_DIR:-~/quick-commerce-microservices}"
DEPLOY_SHA="${DEPLOY_SHA:-$(git rev-parse HEAD)}"
HEALTH_TIMEOUT="${HEALTH_TIMEOUT:-300}"
: "${RELEASE_TAG:?RELEASE_TAG is not set — the backend is deployed only from a release tag}"
TAG_NAME="$RELEASE_TAG"
git fetch --quiet --tags --force origin 2>/dev/null || true
tag_sha="$(git rev-parse --verify --quiet "refs/tags/$TAG_NAME^{commit}")" \
  || die "release tag '$TAG_NAME' does not exist — refusing to deploy"
[ "$tag_sha" = "$(git rev-parse "$DEPLOY_SHA^{commit}")" ] \
  || die "tag '$TAG_NAME' points at ${tag_sha:0:7}, not the commit being deployed (${DEPLOY_SHA:0:7})"
RELEASE="$(date -u +%Y%m%d-%H%M%S)-${RELEASE_TAG:-${DEPLOY_SHA:0:7}}"

[ -f dist/jars/SHA256SUMS ] || die "dist/jars is missing — run 'ci/backend.sh --package' first"

SSH_OPTS=(-i "$VM_SSH_KEY_FILE" -o IdentitiesOnly=yes -o StrictHostKeyChecking=yes
          -o UserKnownHostsFile="$VM_KNOWN_HOSTS_FILE" -o ConnectTimeout=20
          -o ServerAliveInterval=30 -o BatchMode=yes)
remote() { ssh "${SSH_OPTS[@]}" "$VM_USER@$VM_HOST" "$@"; }

# ── 1. Preflight ────────────────────────────────────────────────
section "Preflight"
remote "echo connected to \$(hostname) as \$(whoami)" || die "SSH failed (wrong key, host key changed, or VM down)"
remote "cd $VM_APP_DIR && test -z \"\$(git status --porcelain --untracked-files=no)\"" \
  || die "the VM's checkout has local changes — commit them to the repo instead of editing on the server"
end_section

# ── 2. Sync code ────────────────────────────────────────────────
section "Sync code to ${DEPLOY_SHA:0:7}"
# Releases come from release/* branches, so check out the exact commit
# instead of fast-forwarding a branch.
remote "set -e; cd $VM_APP_DIR; git fetch --quiet --tags origin; git checkout --quiet --detach $DEPLOY_SHA; git log --oneline -1"
end_section

# ── 3. Upload + verify ──────────────────────────────────────────
section "Upload release $RELEASE"
REL_DIR="$VM_APP_DIR/backend/.releases/$RELEASE"
remote "mkdir -p $REL_DIR"
tar -C dist/jars -cf - . | remote "tar -C $REL_DIR -xf -"
remote "cd $REL_DIR && sha256sum -c --quiet SHA256SUMS" || die "JAR checksum mismatch after upload"
log "uploaded and verified $(ls -d dist/jars/*/ | wc -l | tr -d ' ') service JARs"
end_section

# ── 4. Switch ───────────────────────────────────────────────────
# Kept in one remote script so a dropped connection can't leave it half done.
section "Switch to new release"
remote "bash -s" <<EOF
set -euo pipefail
cd $VM_APP_DIR/backend
sh scripts/stop.sh prod backend
rm -rf .releases/previous && mkdir -p .releases/previous
for svc_dir in $REL_DIR/*/; do
  svc=\$(basename "\$svc_dir")
  mkdir -p "\$svc/target" ".releases/previous/\$svc"
  cp "\$svc"/target/*-SNAPSHOT.jar ".releases/previous/\$svc/" 2>/dev/null || true
  cp "\$svc_dir"*.jar "\$svc/target/"
done
echo "$RELEASE" > .releases/current
sh scripts/start.sh prod backend
EOF
end_section

# ── 5. Verify ───────────────────────────────────────────────────
section "Health check (up to ${HEALTH_TIMEOUT}s)"
healthy=false
for ((waited=0; waited<HEALTH_TIMEOUT; waited+=10)); do
  if remote "curl -sf -m 5 http://localhost:8080/actuator/health >/dev/null"; then healthy=true; break; fi
  sleep 10
done
end_section

if $healthy; then
  remote "cd $VM_APP_DIR/backend/.releases && ls -1d 2*/ 2>/dev/null | sort | head -n -3 | xargs -r rm -rf"  # keep last 3
  log "deploy $RELEASE healthy"
  summary "### Backend deploy"; summary "✅ Release \`$RELEASE\` is live on the Oracle VM"
  exit 0
fi

# ── 6. Rollback ─────────────────────────────────────────────────
warn "gateway not healthy after ${HEALTH_TIMEOUT}s — rolling back"
remote "tail -40 $VM_APP_DIR/backend/logs/api-gateway.log" || true
remote "bash -s" <<EOF || true
set -e
cd $VM_APP_DIR/backend
sh scripts/stop.sh prod backend
for d in .releases/previous/*/; do
  svc=\$(basename "\$d"); cp "\$d"*.jar "\$svc/target/" 2>/dev/null || true
done
echo "rolled-back-from-$RELEASE" > .releases/current
sh scripts/start.sh prod backend
EOF
summary "### Deploy"; summary "❌ Release \`$RELEASE\` failed its health check — **rolled back** to the previous JARs"
die "deploy failed and was rolled back"
