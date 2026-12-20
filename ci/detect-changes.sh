#!/usr/bin/env bash
# ─────────────────────────────────────────────────────────────────
# ci/detect-changes.sh — decide what this pipeline run needs to do
#
# A run is a RELEASE (and deploys) in two cases:
#
#   A. Automatic: a push to main (direct commit or merged PR) when
#      AUTO_RELEASE_ON_MAIN=true in deploy.config and the commit message
#      does not contain [skip release]. After all checks pass, the run
#      creates a date version tag YY.MM.DD.NN (ci/create-version-tag.sh)
#      and deploys it.
#   B. Manual tag: a pushed tag (any name, e.g. v1.4.0, prod-fix) or a
#      manual run on a tag, whose commit is on main or a release/* branch.
#
# Other branch pushes and PRs build, test and security-check only.
# Each part deploys only if its switch in deploy.config is true.
#
# "Latest tag wins": the tag just pushed is the newest one created, so it
# is deployed. If several tags are pushed close together, the deploy jobs'
# concurrency queue keeps only the most recent waiting run.
#
# Outputs:
#   backend=true|false          backend-related files changed (informational)
#   release=true|false          this run is a release (case A or B)
#   auto_tag=true|false         case A: the run must create the version tag
#   tag=<name>                  case B: the pushed tag (empty otherwise)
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

# ── Is this a release? ──────────────────────────────────────────
release=false; auto_tag=false; tag=""; reason=""
auto_enabled="$(read_config AUTO_RELEASE_ON_MAIN)"
if [ "$REF" = "refs/heads/main" ] && [ "$EVENT_NAME" = "push" ]; then
  if [ "$auto_enabled" != "true" ]; then
    reason="push to main, but AUTO_RELEASE_ON_MAIN is not true in deploy.config"
  elif git log -1 --format=%B "$HEAD_SHA" 2>/dev/null | grep -qiF '[skip release]'; then
    reason="push to main with [skip release] in the commit message"
  else
    release=true; auto_tag=true
    reason="push to main — a version tag YY.MM.DD.NN is created after the checks pass"
  fi
elif [[ "$REF" != refs/tags/* ]]; then
  reason="not main or a tag (${REF#refs/heads/}) — no release"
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
log "deploy.config: AUTO_RELEASE_ON_MAIN=${auto_enabled:-<missing>}"
log "deploy.config: BACKEND_DEPLOY_ENABLED=${be_enabled:-<missing>} FRONTEND_DEPLOY_ENABLED=${fe_enabled:-<missing>}"

decide() {  # decide <enabled-value> → true|false
  [ "$release" = "true" ] && [ "$1" = "true" ] && echo true || echo false
}
deploy_backend="$(decide "$be_enabled")"
deploy_frontend="$(decide "$fe_enabled")"
log "deploy_backend=$deploy_backend deploy_frontend=$deploy_frontend"

set_output backend         "$backend"
set_output release         "$release"
set_output auto_tag        "$auto_tag"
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
