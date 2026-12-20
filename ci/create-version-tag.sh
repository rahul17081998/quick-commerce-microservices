#!/usr/bin/env bash
# ─────────────────────────────────────────────────────────────────
# ci/create-version-tag.sh — create the next date version tag YY.MM.DD.NN
#
# Used for automatic releases on pushes to main. The date is India time
# (Asia/Kolkata); NN counts releases that day: 26.12.20.01, 26.12.20.02, …
#
#   - If HEAD_SHA already has a version tag (a re-run), that tag is reused.
#   - If another run pushed the same number first, the next number is tried.
#
# Tags pushed with the workflow's GITHUB_TOKEN do not start another
# workflow run, so the run that calls this script deploys the tag itself.
#
# Env:
#   HEAD_SHA   commit to tag (default: HEAD)
#   TAG_TZ     time zone for the date (default: Asia/Kolkata)
#
# Output: tag
# ─────────────────────────────────────────────────────────────────
source "$(dirname "$0")/lib.sh"
require git
cd "$REPO_ROOT"

HEAD_SHA="${HEAD_SHA:-$(git rev-parse HEAD)}"
TAG_TZ="${TAG_TZ:-Asia/Kolkata}"
VERSION_RE='^[0-9]{2}\.[0-9]{2}\.[0-9]{2}\.[0-9]{2,}$'

git fetch --quiet --tags --force origin

existing="$(git tag --points-at "$HEAD_SHA" | grep -E "$VERSION_RE" | sort -V | tail -1 || true)"
if [ -n "$existing" ]; then
  log "commit ${HEAD_SHA:0:7} already has version tag $existing — reusing it"
  set_output tag "$existing"
  summary "### Version"; summary "Reused \`$existing\` for \`${HEAD_SHA:0:7}\`"
  exit 0
fi

git config user.name  "github-actions[bot]"
git config user.email "41898282+github-actions[bot]@users.noreply.github.com"

prefix="$(TZ="$TAG_TZ" date +%y.%m.%d)"
for attempt in 1 2 3 4 5; do
  last="$(git tag -l "$prefix.*" | sed "s/^$prefix\.//" | grep -E '^[0-9]+$' | sort -n | tail -1 || true)"
  tag="$(printf '%s.%02d' "$prefix" $(( 10#${last:-0} + 1 )))"
  git tag -a "$tag" -m "Release $tag" "$HEAD_SHA"
  if git push --quiet origin "refs/tags/$tag"; then
    log "created version tag $tag on ${HEAD_SHA:0:7}"
    set_output tag "$tag"
    summary "### Version"; summary "Created \`$tag\` for \`${HEAD_SHA:0:7}\`"
    exit 0
  fi
  warn "tag $tag was taken by another run (attempt $attempt) — retrying"
  git tag -d "$tag" >/dev/null
  git fetch --quiet --tags --force origin
done
die "could not create a version tag after 5 attempts"
