#!/usr/bin/env bash
# ─────────────────────────────────────────────────────────────────
# ci/security/secrets.sh — fail if a commit adds a secret (API key,
# password, private key, token…) using gitleaks.
#
# Scans only the commits in this push / pull request, so old history
# does not block new work. Findings are redacted in the logs.
#
# Env:
#   BASE_SHA   first commit NOT to scan (push: event.before, PR: base sha)
#   HEAD_SHA   last commit to scan (default HEAD)
#   SCAN_ALL=true  scan the whole history instead (manual audits)
#
# gitleaks is downloaded at a pinned version and its checksum verified.
# False positives: add them to .gitleaks.toml (allowlist), never disable the check.
# ─────────────────────────────────────────────────────────────────
source "$(dirname "$0")/../lib.sh"
require git curl tar
cd "$REPO_ROOT"

GITLEAKS_VERSION="8.30.1"
BIN_DIR="${RUNNER_TEMP:-$REPO_ROOT/.cache}/gitleaks-$GITLEAKS_VERSION"

install_gitleaks() {
  if [ -x "$BIN_DIR/gitleaks" ]; then return; fi
  local os arch asset url
  case "$(uname -s)" in Linux) os=linux ;; Darwin) os=darwin ;; *) die "unsupported OS" ;; esac
  case "$(uname -m)" in x86_64|amd64) arch=x64 ;; arm64|aarch64) arch=arm64 ;; *) die "unsupported arch" ;; esac
  asset="gitleaks_${GITLEAKS_VERSION}_${os}_${arch}.tar.gz"
  url="https://github.com/gitleaks/gitleaks/releases/download/v${GITLEAKS_VERSION}"
  mkdir -p "$BIN_DIR" && cd "$BIN_DIR"
  curl -sSfL -o "$asset" "$url/$asset"
  curl -sSfL -o checksums.txt "$url/gitleaks_${GITLEAKS_VERSION}_checksums.txt"
  grep " ${asset}\$" checksums.txt | sha256sum -c - >/dev/null 2>&1 \
    || grep " ${asset}\$" checksums.txt | shasum -a 256 -c - >/dev/null \
    || die "gitleaks checksum mismatch — refusing to run it"
  tar -xzf "$asset" gitleaks && rm -f "$asset"
  cd "$REPO_ROOT"
}

section "Install gitleaks v$GITLEAKS_VERSION (checksum verified)"
install_gitleaks
"$BIN_DIR/gitleaks" version
end_section

HEAD_SHA="${HEAD_SHA:-$(git rev-parse HEAD)}"
REPORT="$(mktemp)"; trap 'rm -f "$REPORT"' EXIT
args=(git --config .gitleaks.toml --redact --no-banner --exit-code 1 --report-format json --report-path "$REPORT")

if [ "${SCAN_ALL:-}" = "true" ]; then
  scope="full history"
elif [ -n "${BASE_SHA:-}" ] && [ "$BASE_SHA" != "0000000000000000000000000000000000000000" ] \
     && git cat-file -e "$BASE_SHA^{commit}" 2>/dev/null; then
  scope="commits ${BASE_SHA:0:7}..${HEAD_SHA:0:7}"
  args+=(--log-opts="${BASE_SHA}..${HEAD_SHA}")
else
  scope="latest commit ${HEAD_SHA:0:7}"
  args+=(--log-opts="-1 ${HEAD_SHA}")
fi

section "Scan ($scope)"
if "$BIN_DIR/gitleaks" "${args[@]}" .; then
  end_section
  log "no secrets found in $scope"
  summary "### Secret scan"; summary "✅ No secrets found ($scope, gitleaks v$GITLEAKS_VERSION)"
else
  end_section
  count=$(python3 -c "import json,sys; print(len(json.load(open('$REPORT'))))" 2>/dev/null || echo "?")
  summary "### Secret scan"; summary "❌ **$count possible secret(s)** in $scope — see the job log"
  python3 - "$REPORT" <<'EOF' 2>/dev/null || true
import json,sys
for f in json.load(open(sys.argv[1])):
    print(f"  {f['RuleID']:<28} {f['File']}:{f['StartLine']}  commit {f['Commit'][:7]}")
EOF
  die "gitleaks found $count possible secret(s). Remove them, rotate the credential, and if it is a false positive add it to .gitleaks.toml"
fi
