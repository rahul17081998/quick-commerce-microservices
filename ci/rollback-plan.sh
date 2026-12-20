#!/usr/bin/env bash
# ─────────────────────────────────────────────────────────────────
# ci/rollback-plan.sh — validate a rollback request and decide what to deploy
#
# A rollback redeploys the code of an earlier tag using TODAY's pipeline
# (scripts in ci/ and switches in deploy.config from main), so it works for
# any tag, whatever pipeline or switches that tag's commit had.
#
# Checks:
#   1. CONFIRM equals TAG (typed twice, so a mistyped tag can't deploy)
#   2. the tag exists
#   3. the tagged commit is on main or a release/* branch
#   4. the requested part is switched on in deploy.config (on main)
#
# Env:
#   TAG          tag to roll back to
#   CONFIRM      the tag typed again
#   COMPONENTS   both | backend | frontend      (default: both)
#
# Outputs: sha, tag, deploy_backend, deploy_frontend
# ─────────────────────────────────────────────────────────────────
source "$(dirname "$0")/lib.sh"
cd "$REPO_ROOT"

TAG="$(echo "${TAG:-}" | tr -d '[:space:]')"
CONFIRM="$(echo "${CONFIRM:-}" | tr -d '[:space:]')"
COMPONENTS="${COMPONENTS:-both}"

[ -n "$TAG" ] || die "no tag given"
[ "$TAG" = "$CONFIRM" ] || die "confirmation '$CONFIRM' does not match tag '$TAG' — nothing deployed"

git fetch --quiet --tags --force origin 2>/dev/null || true
sha="$(git rev-parse --verify --quiet "refs/tags/$TAG^{commit}")" \
  || die "tag '$TAG' does not exist (existing: $(git tag --sort=-creatordate | head -5 | tr '\n' ' '))"

on_branches="$(git branch -r --contains "$sha" | sed 's/^[ *]*//' | grep -E '^origin/(main|release/.+)$' | sort -r || true)"
[ -n "$on_branches" ] || die "tag '$TAG' ($sha) is not on main or any release/* branch"

be_enabled="$(read_config BACKEND_DEPLOY_ENABLED)"
fe_enabled="$(read_config FRONTEND_DEPLOY_ENABLED)"
want_be=false; want_fe=false
case "$COMPONENTS" in
  both)     want_be=true; want_fe=true ;;
  backend)  want_be=true ;;
  frontend) want_fe=true ;;
  *) die "COMPONENTS must be both, backend or frontend (got '$COMPONENTS')" ;;
esac

deploy_backend=false; deploy_frontend=false
if $want_be; then
  if [ "$be_enabled" = "true" ]; then deploy_backend=true
  else warn "backend requested but BACKEND_DEPLOY_ENABLED=${be_enabled:-missing} on main — skipping backend"; fi
fi
if $want_fe; then
  if [ "$fe_enabled" = "true" ]; then deploy_frontend=true
  else warn "frontend requested but FRONTEND_DEPLOY_ENABLED=${fe_enabled:-missing} on main — skipping frontend"; fi
fi
[ "$deploy_backend" = "true" ] || [ "$deploy_frontend" = "true" ] \
  || die "nothing to roll back: the requested parts are switched off in deploy.config"

log "rollback to '$TAG' = ${sha:0:7} ($(git log -1 --format='%s, %cs' "$sha")) on $(echo "$on_branches" | head -1 | sed 's#^origin/##')"
log "deploy_backend=$deploy_backend deploy_frontend=$deploy_frontend"

set_output sha             "$sha"
set_output tag             "$TAG"
set_output deploy_backend  "$deploy_backend"
set_output deploy_frontend "$deploy_frontend"

summary "### Rollback plan"
summary "| | |"
summary "|---|---|"
summary "| Tag | \`$TAG\` → \`${sha:0:7}\` — $(git log -1 --format='%s (%cs)' "$sha") |"
summary "| Backend | **\`$deploy_backend\`** |"
summary "| Frontend | **\`$deploy_frontend\`** |"
