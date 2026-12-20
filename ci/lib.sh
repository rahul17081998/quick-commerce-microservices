#!/usr/bin/env bash
# ─────────────────────────────────────────────────────────────────
# ci/lib.sh — shared helpers for every CI/CD script in ci/
#
# Works the same on a laptop and on GitHub Actions:
#   - log lines are timestamped; on Actions, sections fold into groups
#   - set_output / summary write to $GITHUB_OUTPUT / $GITHUB_STEP_SUMMARY
#     when they exist and are no-ops locally
# ─────────────────────────────────────────────────────────────────
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
export REPO_ROOT

_ts()      { date '+%H:%M:%S'; }
log()      { printf '%s  INFO  %s\n'  "$(_ts)" "$*"; }
warn()     { printf '%s  WARN  %s\n'  "$(_ts)" "$*" >&2; [ -n "${GITHUB_ACTIONS:-}" ] && echo "::warning::$*" || true; }
die()      { printf '%s  ERROR %s\n'  "$(_ts)" "$*" >&2; [ -n "${GITHUB_ACTIONS:-}" ] && echo "::error::$*" || true; exit 1; }

section()  { if [ -n "${GITHUB_ACTIONS:-}" ]; then echo "::group::$*"; else printf '\n── %s ──\n' "$*"; fi; }
end_section() { [ -n "${GITHUB_ACTIONS:-}" ] && echo "::endgroup::" || true; }

# set_output key value  → step output on Actions, printed locally
set_output() {
  if [ -n "${GITHUB_OUTPUT:-}" ]; then echo "$1=$2" >> "$GITHUB_OUTPUT"; fi
  log "output: $1=$2"
}

# summary "markdown line"  → job summary on Actions
summary() { if [ -n "${GITHUB_STEP_SUMMARY:-}" ]; then echo "$*" >> "$GITHUB_STEP_SUMMARY"; fi; }

require() { for c in "$@"; do command -v "$c" >/dev/null 2>&1 || die "required command not found: $c"; done; }

# read_config KEY [file]  → value of KEY=value (comments ignored, trimmed, lowercased)
read_config() {
  local file="${2:-$REPO_ROOT/deploy.config}"
  [ -f "$file" ] || { echo ""; return; }
  grep -E "^[[:space:]]*$1[[:space:]]*=" "$file" | tail -1 | cut -d= -f2- \
    | sed 's/#.*//' | tr -d '[:space:]' | tr '[:upper:]' '[:lower:]'
}
