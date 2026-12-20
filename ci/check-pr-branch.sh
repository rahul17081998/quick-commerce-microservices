#!/usr/bin/env bash
# ─────────────────────────────────────────────────────────────────
# ci/check-pr-branch.sh — only allowed branches may open PRs into main
#
# main is protected: changes arrive only through pull requests. This check
# (a required status check) also limits WHERE they come from:
#   feature/*   new work
#   release/*   release branches
#   hotfix/*    urgent fixes
#   dependabot/* automated dependency updates
#
# Env:
#   BASE_REF   PR target branch (github.base_ref)
#   HEAD_REF   PR source branch (github.head_ref)
# ─────────────────────────────────────────────────────────────────
source "$(dirname "$0")/lib.sh"

BASE_REF="${BASE_REF:?BASE_REF is not set}"
HEAD_REF="${HEAD_REF:?HEAD_REF is not set}"
ALLOWED='^(feature|release|hotfix|dependabot)/.+'

if [ "$BASE_REF" != "main" ]; then
  log "PR into '$BASE_REF' — no branch rule"
  summary "### PR branch"; summary "Into \`$BASE_REF\`: no rule"
  exit 0
fi

if [[ "$HEAD_REF" =~ $ALLOWED ]]; then
  log "PR from '$HEAD_REF' into main is allowed"
  summary "### PR branch"; summary "✅ \`$HEAD_REF\` → \`main\`"
else
  summary "### PR branch"; summary "❌ \`$HEAD_REF\` → \`main\` — use feature/*, release/*, hotfix/* or dependabot/*"
  die "PRs into main must come from feature/*, release/*, hotfix/* or dependabot/* (got '$HEAD_REF')"
fi
