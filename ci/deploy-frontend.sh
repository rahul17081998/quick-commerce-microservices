#!/usr/bin/env bash
# ─────────────────────────────────────────────────────────────────
# ci/deploy-frontend.sh — deploy the React app to Vercel (production)
#
# Vercel's own git auto-deploy is switched off (frontend/vercel.json:
# "git.deploymentEnabled": false), so production changes only through
# this script, i.e. only from a release tag.
#
# Steps: pull project settings + production env vars → build locally
# (same commit CI just tested) → upload the prebuilt output → promote.
#
# Env:
#   VERCEL_TOKEN        Vercel access token          (secret)
#   VERCEL_ORG_ID       team/user id                 (secret)
#   VERCEL_PROJECT_ID   project id                   (secret)
#   RELEASE_TAG         shown in the summary (optional)
# ─────────────────────────────────────────────────────────────────
source "$(dirname "$0")/lib.sh"
require npx node
cd "$REPO_ROOT"

: "${VERCEL_TOKEN:?VERCEL_TOKEN is not set}"
: "${VERCEL_ORG_ID:?VERCEL_ORG_ID is not set}"
: "${VERCEL_PROJECT_ID:?VERCEL_PROJECT_ID is not set}"
export VERCEL_ORG_ID VERCEL_PROJECT_ID

VERCEL_CLI="vercel@69.6.0"   # pinned; bump deliberately
vercel() { npx --yes "$VERCEL_CLI" "$@" --token "$VERCEL_TOKEN"; }

section "Pull production settings"
vercel pull --yes --environment=production
end_section

section "Build"
vercel build --prod
end_section

section "Deploy"
url="$(vercel deploy --prebuilt --prod | tail -1)"
end_section

log "frontend deployed: $url"
summary "### Frontend deploy"
summary "✅ ${RELEASE_TAG:-this build} is live on Vercel — $url"
