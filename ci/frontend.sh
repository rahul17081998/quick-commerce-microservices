#!/usr/bin/env bash
# ─────────────────────────────────────────────────────────────────
# ci/frontend.sh — install, lint and build the React app
#
# Lint is reported but does not fail the build yet (existing prop-types
# errors). Set FRONTEND_LINT_BLOCKING=true in deploy.config to enforce it.
# The production deploy itself is done by Vercel, not by this script.
# ─────────────────────────────────────────────────────────────────
source "$(dirname "$0")/lib.sh"
require node npm
cd "$REPO_ROOT/frontend"

section "Toolchain"
echo "node $(node -v), npm $(npm -v)"
end_section

section "Install (npm ci)"
npm ci --no-audit --no-fund
end_section

section "Lint"
lint_blocking="$(read_config FRONTEND_LINT_BLOCKING)"
lint_status="✅ clean"
lint_log="$(mktemp)"; trap 'rm -f "$lint_log"' EXIT
if ! npm run --silent lint > "$lint_log" 2>&1; then
  problems=$(grep -E '^✖ [0-9]+ problems' "$lint_log" | tail -1 || true)
  tail -5 "$lint_log"
  if [ "$lint_blocking" = "true" ]; then
    summary "### Frontend"; summary "| Lint | ❌ ${problems} |"
    die "lint failed (${problems}) and FRONTEND_LINT_BLOCKING=true"
  fi
  warn "lint reported ${problems:-problems} (not blocking; set FRONTEND_LINT_BLOCKING=true in deploy.config to enforce)"
  lint_status="⚠️ ${problems:-problems} (non-blocking)"
fi
end_section

section "Build (vite)"
start=$(date +%s)
npm run --silent build
took=$(( $(date +%s) - start ))
size=$(du -sh dist 2>/dev/null | cut -f1)
end_section
log "frontend build ok in ${took}s (dist ${size})"

summary "### Frontend"
summary "| Lint | Build | Bundle |"
summary "|---|---|---|"
summary "| ${lint_status} | ✅ ${took}s | ${size} |"
