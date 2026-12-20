#!/usr/bin/env bash
# ─────────────────────────────────────────────────────────────────
# ci/detect-changes.sh — decide what this pipeline run needs to do
#
# Outputs:
#   backend=true|false   backend/ (or deploy.config / ci/ / workflow) changed
#   deploy=true|false    this run should deploy the backend
#
# Deploy happens only when ALL of these hold:
#   - branch is main, and the run is a push or a manual run (never a PR)
#   - the backend changed in this push
#   - deploy.config says BACKEND_DEPLOY_ENABLED=true
#
# Env (set by the workflow; locally they have safe defaults):
#   EVENT_NAME  push | pull_request | workflow_dispatch   (default: push)
#   REF         git ref, e.g. refs/heads/main             (default: current branch)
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

# ── Did the backend change? ─────────────────────────────────────
if [ "$EVENT_NAME" = "workflow_dispatch" ]; then
  backend=true; why="manual run"
elif [ -z "$BASE_SHA" ] || [ "$BASE_SHA" = "0000000000000000000000000000000000000000" ] \
     || ! git cat-file -e "$BASE_SHA^{commit}" 2>/dev/null; then
  backend=true; why="no usable base commit (new branch / first push)"
elif git diff --name-only "$BASE_SHA" "$HEAD_SHA" | grep -q -E "$BACKEND_PATHS"; then
  backend=true; why="backend-related files changed"
else
  backend=false; why="no backend-related files changed"
fi
log "backend=$backend ($why)"

# ── Should we deploy? ───────────────────────────────────────────
enabled="$(read_config BACKEND_DEPLOY_ENABLED)"
log "deploy.config: BACKEND_DEPLOY_ENABLED=${enabled:-<missing>}"

deploy=false; reason=""
if   [ "$REF" != "refs/heads/main" ];          then reason="not on main ($REF)"
elif [ "$EVENT_NAME" = "pull_request" ];       then reason="pull requests never deploy"
elif [ "$backend" != "true" ];                 then reason="backend unchanged"
elif [ "$enabled" != "true" ];                 then reason="BACKEND_DEPLOY_ENABLED is not true in deploy.config"
else deploy=true; reason="main + backend changed + enabled"
fi
log "deploy=$deploy ($reason)"

set_output backend "$backend"
set_output deploy  "$deploy"

summary "### Pipeline plan"
summary "| Check | Result |"
summary "|---|---|"
summary "| Backend changed | \`$backend\` — $why |"
summary "| deploy.config | \`BACKEND_DEPLOY_ENABLED=${enabled:-missing}\` |"
summary "| Deploy backend | **\`$deploy\`** — $reason |"
