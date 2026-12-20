#!/usr/bin/env bash
# ─────────────────────────────────────────────────────────────────
# ci/detect-changes.sh — decide what this pipeline run needs to do
#
# Releases are deployed from TAGS only. Branch pushes and PRs build,
# test and security-check, but never deploy.
#
# A run deploys only when ALL of these hold:
#   1. it was started by pushing a tag vMAJOR.MINOR.PATCH (e.g. v1.4.0),
#      or by a manual run on such a tag (redeploy / rollback)
#   2. the tagged commit is on a release/* branch
#   3. for a pushed tag: it is the highest version tag (an older tag
#      pushed later is never deployed over a newer release)
#   4. the component's switch in deploy.config is true
#
# Outputs:
#   backend=true|false          backend-related files changed (informational)
#   release=true|false          this run is a valid release (rules 1–3)
#   tag=vX.Y.Z                  the release tag (empty if not a release)
#   deploy_backend=true|false   release + BACKEND_DEPLOY_ENABLED=true
#   deploy_frontend=true|false  release + FRONTEND_DEPLOY_ENABLED=true
#
# Env (set by the workflow; locally they have safe defaults):
#   EVENT_NAME  push | pull_request | workflow_dispatch   (default: push)
#   REF         git ref, e.g. refs/tags/v1.2.0            (default: current branch)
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
TAG_PATTERN='^v[0-9]+\.[0-9]+\.[0-9]+$'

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
  reason="not a tag (${REF#refs/heads/}) — deploys happen only from release tags"
elif [ "$EVENT_NAME" = "pull_request" ]; then
  reason="pull requests never deploy"
else
  tag="${REF#refs/tags/}"
  release_branches="$(git branch -r --contains "$HEAD_SHA" 2>/dev/null | sed 's/^[ *]*//' | grep -E '^origin/release/' || true)"
  latest="$(git tag -l 'v*' --sort=-v:refname | grep -E "$TAG_PATTERN" | head -1)"
  if ! [[ "$tag" =~ $TAG_PATTERN ]]; then
    reason="tag '$tag' is not vMAJOR.MINOR.PATCH"
  elif [ -z "$release_branches" ]; then
    reason="tag '$tag' points at a commit that is not on any release/* branch"
  elif [ "$EVENT_NAME" = "push" ] && [ "$tag" != "$latest" ]; then
    reason="tag '$tag' is older than the latest release '$latest' (use a manual run to roll back)"
  else
    release=true
    reason="tag $tag on $(echo "$release_branches" | head -1 | sed 's#^origin/##')"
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
