#!/usr/bin/env bash
# ─────────────────────────────────────────────────────────────────
# ci/security/dependencies.sh — known-vulnerability audit of dependencies
#
# Policy (tune in deploy.config):
#   frontend runtime deps (shipped to users):  fail on AUDIT_FAIL_LEVEL+ (default high)
#   frontend dev/build-only deps:              reported, never block
#   backend (Maven):                           covered by the PR dependency-review
#                                              gate (alerts in the Security tab)
# ─────────────────────────────────────────────────────────────────
source "$(dirname "$0")/../lib.sh"
require npm python3
cd "$REPO_ROOT/frontend"

level="$(read_config AUDIT_FAIL_LEVEL)"; level="${level:-high}"
case "$level" in low|moderate|high|critical) ;; *) die "AUDIT_FAIL_LEVEL must be low|moderate|high|critical, got '$level'";; esac

tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT

section "npm audit (runtime dependencies)"
npm audit --omit=dev --json > "$tmp/prod.json" 2>/dev/null || true
npm audit --json            > "$tmp/all.json"  2>/dev/null || true
end_section

python3 - "$tmp/prod.json" "$tmp/all.json" "$level" <<'EOF'
import json, os, sys
prod, alld, level = json.load(open(sys.argv[1])), json.load(open(sys.argv[2])), sys.argv[3]
order = ["low", "moderate", "high", "critical"]
def counts(d): return {k: v for k, v in d.get("metadata", {}).get("vulnerabilities", {}).items() if k in order}
def at_or_above(d):
    return {n: v for n, v in d.get("vulnerabilities", {}).items()
            if order.index(v["severity"]) >= order.index(level)}
p, a = counts(prod), counts(alld)
blocking = at_or_above(prod)
dev_only = {n: v for n, v in at_or_above(alld).items() if n not in blocking}

def fmt(c): return ", ".join(f"{c[k]} {k}" for k in reversed(order) if c.get(k)) or "none"
print(f"runtime deps : {fmt(p)}")
print(f"all deps     : {fmt(a)}")
for n, v in sorted(blocking.items()):
    fix = v.get("fixAvailable")
    print(f"  BLOCKING  {n:<24} {v['severity']:<9} fix: {fix if isinstance(fix,bool) else fix.get('name')+'@'+fix.get('version')}")
for n, v in sorted(dev_only.items()):
    print(f"  dev-only  {n:<24} {v['severity']:<9} (build tooling, not shipped)")

s = os.environ.get("GITHUB_STEP_SUMMARY")
if s:
    with open(s, "a") as f:
        f.write("### Dependency audit (frontend)\n| Scope | Vulnerabilities | Blocks? |\n|---|---|---|\n")
        f.write(f"| Runtime (shipped) | {fmt(p)} | {'❌ yes' if blocking else '✅ none ≥ ' + level} |\n")
        f.write(f"| Dev / build only | {fmt(a)} | no (reported) |\n")
if blocking:
    print(f"::error::{len(blocking)} runtime dependency vulnerability(ies) at or above '{level}'. Run 'npm audit fix' in frontend/.")
    sys.exit(1)
if dev_only:
    print(f"::warning::{len(dev_only)} dev/build-only dependency vulnerability(ies) at or above '{level}' (not blocking)")
EOF
log "dependency audit passed (no runtime vulnerabilities at or above '$level')"
