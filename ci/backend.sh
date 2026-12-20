#!/usr/bin/env bash
# ─────────────────────────────────────────────────────────────────
# ci/backend.sh — build every backend service and run the tests
#
# Usage:
#   ci/backend.sh             build + unit tests (what CI runs on every push/PR)
#   ci/backend.sh --package   also copy each service JAR to dist/jars/<service>/
#                             (only needed when the run will deploy)
#
# Env:
#   SKIP_TESTS=true           build without running tests (rollbacks only:
#                             the tag's code already passed tests on release)
# ─────────────────────────────────────────────────────────────────
source "$(dirname "$0")/lib.sh"
require mvn java
cd "$REPO_ROOT/backend"

PACKAGE=false
[ "${1:-}" = "--package" ] && PACKAGE=true

section "Toolchain"
java -version 2>&1 | head -1
mvn -v | head -1
end_section

MVN_ARGS=()
if [ "${SKIP_TESTS:-false}" = "true" ]; then
  MVN_ARGS+=(-DskipTests); warn "SKIP_TESTS=true — building without running tests"
fi

section "Build + test (mvn install)"
start=$(date +%s)
# -B batch mode, --no-transfer-progress keeps logs readable,
# -Dstyle.color=never avoids ANSI noise in CI logs
mvn -B --no-transfer-progress -Dstyle.color=never clean install ${MVN_ARGS[@]+"${MVN_ARGS[@]}"}
took=$(( $(date +%s) - start ))
end_section

# Test totals from surefire reports
tests=0; failures=0; errors=0; skipped=0
for f in */target/surefire-reports/*.txt; do
  [ -f "$f" ] || continue
  line=$(grep -E "^Tests run:" "$f" | tail -1) || continue
  t=$(echo "$line" | sed -E 's/.*Tests run: ([0-9]+).*/\1/'); tests=$((tests+t))
  f2=$(echo "$line" | sed -E 's/.*Failures: ([0-9]+).*/\1/'); failures=$((failures+f2))
  e=$(echo "$line" | sed -E 's/.*Errors: ([0-9]+).*/\1/'); errors=$((errors+e))
  s=$(echo "$line" | sed -E 's/.*Skipped: ([0-9]+).*/\1/'); skipped=$((skipped+s))
done
jars=$(ls */target/*-SNAPSHOT.jar 2>/dev/null | wc -l | tr -d ' ')
log "build ok in ${took}s — ${jars} service JARs, tests: ${tests} run, ${failures} failed, ${errors} errors, ${skipped} skipped"

summary "### Backend"
summary "| Build | Service JARs | Tests | Failed | Errors | Skipped |"
summary "|---|---|---|---|---|---|"
summary "| ✅ ${took}s | ${jars} | ${tests} | ${failures} | ${errors} | ${skipped} |"

if $PACKAGE; then
  section "Package JARs for deploy"
  rm -rf "$REPO_ROOT/dist/jars" && mkdir -p "$REPO_ROOT/dist/jars"
  for jar in */target/*-SNAPSHOT.jar; do
    svc="${jar%%/*}"
    mkdir -p "$REPO_ROOT/dist/jars/$svc"
    cp "$jar" "$REPO_ROOT/dist/jars/$svc/"
  done
  # checksums let the deploy step verify nothing was corrupted in transit
  (cd "$REPO_ROOT/dist/jars" && find . -name '*.jar' -type f | sort | xargs shasum -a 256 > SHA256SUMS)
  log "packaged $(ls -d "$REPO_ROOT"/dist/jars/*/ | wc -l | tr -d ' ') services into dist/jars"
  end_section
fi
