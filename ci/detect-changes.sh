#!/usr/bin/env bash
# ─────────────────────────────────────────────────────────────────
# ci/detect-changes.sh — decide what this pipeline run needs to do
#
# Releases are deployed from TAGS only. Branch pushes and PRs build,
# test and security-check, but never deploy.
#
# A run deploys only when ALL of these hold:
#   1. it was started by pushing a tag (any name, e.g. v1.4.0,
#      release-dec-2026, prod-fix), or by a manual run on a tag
#      (redeploy / roll back to that tag)
#   2. the tagged commit is on main or a release/* branch
#   3. the component's switch in deploy.config is true
#
# "Latest tag wins": the tag just pushed is the newest one created, so it
# is deployed. If several tags are pushed close together, the deploy jobs'
# concurrency queue keeps only the most recent waiting run.
#
# Outputs:
#   backend=true|false          backend-related files changed (informational)
#   release=true|false          this run is a valid release (rules 1–2)
#   tag=<name>                  the release tag (empty if not a release)
#   deploy_backend=true|false   release + BACKEND_DEPLOY_ENABLED=true
#   deploy_frontend=true|false  release + FRONTEND_DEPLOY_ENABLED=true
#
# Env (set by the workflow; locally they have safe defaults):
#   EVENT_NAME  push | pull_request | workflow_dispatch   (default: push)
#   REF         git ref, e.g. refs/tags/v1.2.0            (default: current branch)
#   DELETED     true when the push deleted the ref         (default: false)
#   BASE_SHA    commit before this push / PR base         (default: HEAD~1)
#   HEAD_SHA    commit being built                        (default: HEAD)
# ─────────────────────────────────────────────────────────────────
source "$(dirname "$0")/lib.sh"
cd "$REPO_ROOT"

EVENT_NAME="${EVENT_NAME:-push}"
REF="${REF:-refs/heads/$(git rev-parse --abbrev-ref HEAD)}"
HEAD_SHA="${HEAD_SHA:-$(git rev-parse HEAD)}"
BASE_SHA="${BASE_SHA:-$(git rev-parse HEAD~1 2>/dev/null || echo "")}"

BACKEND_PATHS='^(backend/|ci/|deploy\.config$|\.github/workflows/ci-cd\.yml$)'

# ── Did the backend change? (informational) ─────────────────────
if [[ "$REF" == refs/tags/* ]] || [ "$EVENT_NAME" = "workflow_dispatch" ]; then
  backend=true; why="release / manual run builds everything"
elif [ -z "$BASE_SHA" ] || [ "$BASE_SHA" = "0000000000000000000000000000000000000000" ] \
     || ! git cat-file -e "$BASE_SHA^{commit}" 2>/dev/null; then
  backend=true; why="no usable base commit (new branch / first push)"
elif git diff --name-only "$BASE_SHA" "$HEAD_SHA" | grep -q -E "$BACKEND_PATHS"; then
  backend=true; why="backend-related files changed"
else
  backend=false; why="no backend-related files changed"
fi
log "backend=$backend ($why)"

# ── Is this a valid release? ────────────────────────────────────
release=false; tag=""; reason=""
if [[ "$REF" != refs/tags/* ]]; then
  reason="not a tag (${REF#refs/heads/}) — deploys happen only from tags"
elif [ "$EVENT_NAME" = "pull_request" ]; then
  reason="pull requests never deploy"
elif [ "${DELETED:-false}" = "true" ]; then
  reason="tag was deleted"
else
  tag="${REF#refs/tags/}"
  on_branches="$(git branch -r --contains "$HEAD_SHA" 2>/dev/null | sed 's/^[ *]*//' | grep -E '^origin/(main|release/.+)$' | sort -r || true)"
  if [ -z "$on_branches" ]; then
    reason="tag '$tag' points at a commit that is not on main or any release/* branch"
  else
    release=true
    reason="tag '$tag' on $(echo "$on_branches" | head -1 | sed 's#^origin/##')"
    [ "$EVENT_NAME" = "workflow_dispatch" ] && reason="$reason (manual redeploy)"
  fi
fi
[ "$release" = "true" ] || tag=""
log "release=$release ($reason)"

# ── Per-component switches ──────────────────────────────────────
be_enabled="$(read_config BACKEND_DEPLOY_ENABLED)"
fe_enabled="$(read_config FRONTEND_DEPLOY_ENABLED)"
log "deploy.config: BACKEND_DEPLOY_ENABLED=${be_enabled:-<missing>} FRONTEND_DEPLOY_ENABLED=${fe_enabled:-<missing>}"

decide() {  # decide <enabled-value> → true|false
  [ "$release" = "true" ] && [ "$1" = "true" ] && echo true || echo false
}
deploy_backend="$(decide "$be_enabled")"
deploy_frontend="$(decide "$fe_enabled")"
log "deploy_backend=$deploy_backend deploy_frontend=$deploy_frontend"

set_output backend         "$backend"
set_output release         "$release"
set_output tag             "$tag"
set_output deploy_backend  "$deploy_backend"
set_output deploy_frontend "$deploy_frontend"

summary "### Pipeline plan"
summary "| Check | Result |"
summary "|---|---|"
summary "| Release | **\`$release\`** — $reason |"
summary "| Backend changed | \`$backend\` — $why |"
summary "| Deploy backend | **\`$deploy_backend\`** (BACKEND_DEPLOY_ENABLED=${be_enabled:-missing}) |"
summary "| Deploy frontend | **\`$deploy_frontend\`** (FRONTEND_DEPLOY_ENABLED=${fe_enabled:-missing}) |"
