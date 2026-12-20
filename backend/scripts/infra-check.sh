#!/bin/bash
# ─────────────────────────────────────────────────────────────────
# infra-check.sh — Infrastructure Connectivity Tester
#
# Tests (all four sections run IN PARALLEL, results printed in order):
#   1. MongoDB Atlas  — insert doc, read, count, delete, drop test db
#   2. Redis          — ping, set, get, ttl, delete, verify deleted
#   3. Kafka          — create topic, produce, consume THAT message & verify
#   4. Cloudinary CDN — verify API credentials, upload/serve/delete test image
#
# Each section uses a single connection (one mongosh / one redis-cli
# session), so a check costs one TLS handshake instead of one per step.
# On failure the real error (e.g. DNS "not found") is logged.
#
# Usage:  cd backend && ./scripts/infra-check.sh <dev|prod>
#         (start.sh runs it automatically before starting services)
# Logging: central logger in logger.sh
# ─────────────────────────────────────────────────────────────────

set +e  # Don't exit on errors — we report failures ourselves

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
BACKEND_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"   # backend/: compose files, .env, logs, service JARs

# Central logger (log_info / log_warn / log_error ...)
LOG_APP="check"; . "$SCRIPT_DIR/logger.sh"

# ── Require deployment profile (dev|prod) — no default ───────────
# Accepts the profile as $1, or inherits an exported PROFILE from start.sh
PROFILE="${1:-$PROFILE}"
require_profile "$(basename "$0")" "$PROFILE"
export PROFILE

# ── Load .env (profile-aware) ────────────────────────────────────
ENV_FILE="$BACKEND_DIR/.env.$PROFILE"
[ -f "$ENV_FILE" ] || ENV_FILE="$BACKEND_DIR/.env"   # fallback
if [ ! -f "$ENV_FILE" ]; then
  log_error "startup" "No env file found (tried .env.$PROFILE and .env)"
  exit 1
fi

# Read vars safely — handles special chars (&, ?, =) in values like MONGO_URI
# Also strips surrounding quotes (single or double) added for shell safety
_get_env() {
  local raw
  raw=$(grep "^${1}=" "$ENV_FILE" | head -1 | cut -d'=' -f2-)
  raw="${raw%\"}"; raw="${raw#\"}"
  raw="${raw%\'}"; raw="${raw#\'}"
  echo "$raw"
}

MONGO_URI=$(_get_env "MONGO_URI")
REDIS_HOST=$(_get_env "REDIS_HOST")
REDIS_PORT=$(_get_env "REDIS_PORT")
REDIS_PASSWORD=$(_get_env "REDIS_PASSWORD")
CLOUDINARY_CLOUD_NAME=$(_get_env "CLOUDINARY_CLOUD_NAME")
CLOUDINARY_API_KEY=$(_get_env "CLOUDINARY_API_KEY")
CLOUDINARY_API_SECRET=$(_get_env "CLOUDINARY_API_SECRET")

REDIS_HOST="${REDIS_HOST:-localhost}"
REDIS_PORT="${REDIS_PORT:-6379}"

# ── Resolve mongosh binary ───────────────────────────────────────
# mongosh may live outside PATH — check PATH first, then known locations.
if command -v mongosh >/dev/null 2>&1; then
  MONGOSH="$(command -v mongosh)"
elif [ -x "/opt/homebrew/bin/mongosh" ]; then
  MONGOSH="/opt/homebrew/bin/mongosh"
elif [ -x "/usr/local/bin/mongosh" ]; then
  MONGOSH="/usr/local/bin/mongosh"
else
  MONGOSH=""
fi

# ── Per-section result files (sections run in parallel) ──────────
WORK_DIR="$(mktemp -d "${TMPDIR:-/tmp}/infra-check.XXXXXX")"
trap 'rm -rf "$WORK_DIR"' EXIT

# check <section> <name> <pass|fail> <detail>
# Logs one result line and records PASS/FAIL in the section's result file.
check() {
  log_check "$1" "$3" "$2 -> $4"   # green PASS / red FAIL (logger.sh)
  if [ "$3" = "pass" ]; then
    echo PASS >> "$WORK_DIR/$1.res"
  else
    echo FAIL >> "$WORK_DIR/$1.res"
  fi
}

# First non-empty line of an error message, trimmed — for readable failures
first_error() { printf '%s\n' "$1" | grep -v '^[[:space:]]*$' | head -1 | cut -c1-160; }

# ─────────────────────────────────────────────────────────────────
# 1. MONGODB — one mongosh session runs every step
# ─────────────────────────────────────────────────────────────────
check_mongodb() {
  local s="mongodb"
  if [ -z "$MONGOSH" ]; then
    log_error "$s" "mongosh not found; install it: brew install mongosh"
    for t in INSERT READ COUNT DELETE; do check "$s" "MongoDB $t" fail "mongosh missing"; done
    return
  fi

  # $$ (PID) keeps concurrent runs apart: same-second runs used to collide on
  # _id, and one run dropped the shared test db while the other was using it.
  local id="infra_check_$(date +%s)_$$" dbname="connectivity_test_db_$$" out
  # Prints one "step=value" line per step; any connection error goes to stderr
  out=$("$MONGOSH" "$MONGO_URI" --quiet --eval "
    const d = db.getSiblingDB('${dbname}');
    const ins = d.connectivity_check.insertOne({ _id: '${id}', service: 'quick-commerce-microservices', test: 'connectivity', timestamp: new Date() });
    print('insert=' + (ins.acknowledged ? 'ok' : 'fail'));
    const doc = d.connectivity_check.findOne({ _id: '${id}' });
    print('read=' + (doc ? doc.test : 'not_found'));
    print('count=' + d.connectivity_check.countDocuments({ _id: '${id}' }));
    const del = d.connectivity_check.deleteOne({ _id: '${id}' });
    print('delete=' + (del.deletedCount == 1 ? 'ok' : 'fail'));
    print('drop=' + (d.dropDatabase().ok == 1 ? 'ok' : 'fail'));
  " 2>&1)

  val() { printf '%s\n' "$out" | grep "^$1=" | tail -1 | cut -d= -f2-; }
  local err=""
  [ -z "$(val insert)" ] && err="$(first_error "$out")"

  [ "$(val insert)" = "ok" ]           && check "$s" "MongoDB INSERT document" pass "_id=${id}" \
                                       || check "$s" "MongoDB INSERT document" fail "${err:-insert returned: $(val insert)}"
  [ "$(val read)" = "connectivity" ]   && check "$s" "MongoDB READ document" pass "field test='connectivity' verified" \
                                       || check "$s" "MongoDB READ document" fail "got: $(val read)"
  [ "$(val count)" = "1" ]             && check "$s" "MongoDB COUNT verify" pass "count=1 as expected" \
                                       || check "$s" "MongoDB COUNT verify" fail "count=$(val count)"
  [ "$(val delete)" = "ok" ]           && check "$s" "MongoDB DELETE document" pass "deleted, collection clean" \
                                       || check "$s" "MongoDB DELETE document" fail "deleteOne returned: $(val delete)"
  [ "$(val drop)" = "ok" ]             && check "$s" "MongoDB CLEANUP (drop test db)" pass "${dbname} dropped" \
                                       || check "$s" "MongoDB CLEANUP (drop test db)" fail "dropDatabase returned: $(val drop)"
}

# ─────────────────────────────────────────────────────────────────
# 2. REDIS — one redis-cli session, commands piped in order
# ─────────────────────────────────────────────────────────────────
check_redis() {
  local s="redis"
  local key="infra:check:$(date +%s):$$" value="quickcommerce-connectivity-ok"
  local args="-h ${REDIS_HOST} -p ${REDIS_PORT}"
  # Upstash and other cloud Redis require TLS — detect by non-localhost host
  if [ "$REDIS_HOST" != "localhost" ] && [ "$REDIS_HOST" != "127.0.0.1" ]; then
    args="$args --tls"
  fi

  # One reply line per command, in order. Password via env var
  # (not -a) so it never shows up in `ps` output or warnings.
  local out
  out=$(printf 'PING\nSET %s %s EX 60\nGET %s\nTTL %s\nDEL %s\nEXISTS %s\n' \
          "$key" "$value" "$key" "$key" "$key" "$key" \
        | REDISCLI_AUTH="$REDIS_PASSWORD" redis-cli $args 2>&1)

  line() { printf '%s\n' "$out" | sed -n "${1}p"; }
  local err=""
  [ "$(line 1)" != "PONG" ] && err="$(first_error "$out")"

  [ "$(line 1)" = "PONG" ]   && check "$s" "Redis PING" pass "PONG received (${REDIS_HOST})" \
                             || check "$s" "Redis PING" fail "${err:-no reply}"
  [ "$(line 2)" = "OK" ]     && check "$s" "Redis SET key" pass "key=${key}" \
                             || check "$s" "Redis SET key" fail "got: $(line 2)"
  [ "$(line 3)" = "$value" ] && check "$s" "Redis GET and VERIFY" pass "value matched" \
                             || check "$s" "Redis GET and VERIFY" fail "expected='${value}', got='$(line 3)'"
  [ "$(line 4)" -gt 0 ] 2>/dev/null \
                             && check "$s" "Redis TTL verify" pass "TTL=$(line 4)s (set to 60s)" \
                             || check "$s" "Redis TTL verify" fail "TTL=$(line 4)"
  [ "$(line 5)" = "1" ]      && check "$s" "Redis DELETE key" pass "deleted" \
                             || check "$s" "Redis DELETE key" fail "deleted count: $(line 5)"
  [ "$(line 6)" = "0" ]      && check "$s" "Redis verify key deleted" pass "EXISTS=0 confirmed" \
                             || check "$s" "Redis verify key deleted" fail "EXISTS=$(line 6)"
}

# ─────────────────────────────────────────────────────────────────
# 3. KAFKA — produce a unique message, consume from ITS offset
# ─────────────────────────────────────────────────────────────────
check_kafka() {
  local s="kafka" c="quickcommerce-kafka" topic="connectivity.test"
  local msg="quickcommerce-infra-check-$(date +%s)-$$"

  if ! is_running "$c"; then
    check "$s" "Kafka container running" fail "${c} not running; start infra first"
    log_error "$s" "Skipping remaining Kafka tests"
    return
  fi
  check "$s" "Kafka container running" pass "${c} is UP"

  # Each Kafka CLI call starts a JVM inside the container (slow under load),
  # so keep them to a minimum: one --list serves both the topic check and
  # the "Active topics" line; --create only runs when the topic is missing.
  local topics cerr
  topics=$(docker exec "$c" kafka-topics --bootstrap-server localhost:9092 --list 2>/dev/null)
  if printf '%s\n' "$topics" | grep -qx "$topic"; then
    check "$s" "Kafka topic '${topic}'" pass "topic exists and is ready"
  elif cerr=$(docker exec "$c" kafka-topics --bootstrap-server localhost:9092 --create --if-not-exists \
                --topic "$topic" --partitions 1 --replication-factor 1 2>&1); then
    # (create prints a harmless topic-naming warning — not shown)
    check "$s" "Kafka topic '${topic}'" pass "topic created"
    topics=$(printf '%s\n%s\n' "$topics" "$topic")
  else
    check "$s" "Kafka topic '${topic}'" fail "$(first_error "$(printf '%s\n' "$cerr" | grep -v 'limitations in metric names')")"
    return
  fi

  # Remember the end offset BEFORE producing: our message lands exactly there.
  # (The old check read from the beginning and matched a stale message.)
  local offset
  offset=$(docker exec "$c" kafka-get-offsets --bootstrap-server localhost:9092 --topic "$topic" 2>/dev/null \
           | awk -F: '$2 == "0" { print $3 }')
  offset="${offset:-0}"

  local perr
  if perr=$(printf '%s\n' "$msg" | docker exec -i "$c" kafka-console-producer \
              --bootstrap-server localhost:9092 --topic "$topic" 2>&1); then
    check "$s" "Kafka PRODUCE message" pass "message='${msg}' at offset ${offset}"
  else
    check "$s" "Kafka PRODUCE message" fail "$(first_error "$perr")"
  fi

  # Our message is normally AT $offset, but another check running at the same
  # time (two start.sh runs) may have written there first and pushed ours to a
  # later offset. So read one message per offset, from $offset on, until ours
  # turns up. Each read returns as soon as its message arrives; the loop only
  # goes past the first read when runs overlap.
  local consumed="" read_offset="$offset" tries=0
  while [ "$tries" -lt 5 ]; do
    consumed=$(docker exec "$c" kafka-console-consumer --bootstrap-server localhost:9092 \
                 --topic "$topic" --partition 0 --offset "$read_offset" \
                 --max-messages 1 --timeout-ms 10000 2>/dev/null | grep -v '^$' | tail -1)
    [ "$consumed" = "$msg" ] && break
    [ -z "$consumed" ] && break            # nothing at this offset → ours never landed
    read_offset=$((read_offset + 1)); tries=$((tries + 1))
  done
  if [ "$consumed" = "$msg" ]; then
    if [ "$read_offset" = "$offset" ]; then
      check "$s" "Kafka CONSUME and VERIFY" pass "consumed the message just produced"
    else
      check "$s" "Kafka CONSUME and VERIFY" pass "consumed the message just produced (at offset ${read_offset}; another check wrote first)"
    fi
  else
    check "$s" "Kafka CONSUME and VERIFY" fail "expected '${msg}', got '${consumed}'"
  fi

  topics=$(printf '%s\n' "$topics" | grep -v '^__' | grep -v '^$' | sort -u | paste -sd, - | sed 's/,/, /g')
  log_info "$s" "Active topics: ${topics:-none}"
}

# ─────────────────────────────────────────────────────────────────
# 4. CLOUDINARY CDN
# ─────────────────────────────────────────────────────────────────
check_cloudinary() {
  local s="cloudinary"
  if [ -z "$CLOUDINARY_CLOUD_NAME" ] || [ -z "$CLOUDINARY_API_KEY" ] || [ -z "$CLOUDINARY_API_SECRET" ]; then
    log_warn "$s" "Cloudinary credentials missing in .env; skipping Cloudinary checks"
    return
  fi

  # Usage endpoint — verifies cloud name + API key + secret (Basic auth)
  local http
  http=$(curl -s -o /dev/null -w "%{http_code}" --max-time 30 \
    -u "${CLOUDINARY_API_KEY}:${CLOUDINARY_API_SECRET}" \
    "https://api.cloudinary.com/v1_1/${CLOUDINARY_CLOUD_NAME}/usage" 2>/dev/null)
  case "$http" in
    200) check "$s" "Cloudinary API credentials valid" pass "API key + secret accepted" ;;
    401) check "$s" "Cloudinary API credentials valid" fail "HTTP 401, wrong API key or secret in .env" ;;
    *)   check "$s" "Cloudinary API credentials valid" fail "HTTP ${http:-000}, unexpected response (network?)" ;;
  esac

  # Upload test image → verify CDN URL is reachable → delete it
  local img="${BACKEND_DIR}/../resource/test_image.png"
  if [ ! -f "$img" ]; then
    check "$s" "Cloudinary image upload" fail "test file not found: resource/test_image.png"
    return
  fi

  # Unique public_id so parallel runs don't collide
  local ts pid sig resp url
  ts=$(date +%s)
  pid="quickcommerce/infra_check/connectivity_test_${ts}_$$"
  # Sign: SHA1 of "public_id=<id>&timestamp=<ts><api_secret>"
  sig=$(printf '%s' "public_id=${pid}&timestamp=${ts}${CLOUDINARY_API_SECRET}" | openssl dgst -sha1 -hex | awk '{print $NF}')
  resp=$(curl -s --max-time 15 -F "file=@${img}" -F "public_id=${pid}" -F "api_key=${CLOUDINARY_API_KEY}" \
    -F "timestamp=${ts}" -F "signature=${sig}" \
    "https://api.cloudinary.com/v1_1/${CLOUDINARY_CLOUD_NAME}/image/upload" 2>/dev/null)
  url=$(printf '%s' "$resp" | grep -o '"secure_url":"[^"]*"' | cut -d'"' -f4)

  if [ -z "$url" ]; then
    local e
    e=$(printf '%s' "$resp" | grep -o '"message":"[^"]*"' | cut -d'"' -f4)
    check "$s" "Cloudinary image upload" fail "${e:-no secure_url returned, check API credentials}"
    return
  fi
  check "$s" "Cloudinary image upload" pass "public_id=${pid}"

  local cdn
  cdn=$(curl -s -o /dev/null -w "%{http_code}" --max-time 10 "$url" 2>/dev/null)
  [ "$cdn" = "200" ] && check "$s" "Cloudinary CDN delivery" pass "image served from CDN edge" \
                     || check "$s" "Cloudinary CDN delivery" fail "HTTP ${cdn}, uploaded but CDN not serving it"

  local dts dsig dres
  dts=$(date +%s)
  dsig=$(printf '%s' "public_id=${pid}&timestamp=${dts}${CLOUDINARY_API_SECRET}" | openssl dgst -sha1 -hex | awk '{print $NF}')
  dres=$(curl -s --max-time 10 -X POST -F "public_id=${pid}" -F "api_key=${CLOUDINARY_API_KEY}" \
    -F "timestamp=${dts}" -F "signature=${dsig}" \
    "https://api.cloudinary.com/v1_1/${CLOUDINARY_CLOUD_NAME}/image/destroy" 2>/dev/null \
    | grep -o '"result":"[^"]*"' | cut -d'"' -f4)
  [ "$dres" = "ok" ] && check "$s" "Cloudinary image cleanup" pass "test image deleted" \
                     || check "$s" "Cloudinary image cleanup" fail "delete returned '${dres}'; manually remove ${pid}"
}

# ─────────────────────────────────────────────────────────────────
# RUN — all four sections in parallel; each section's lines are printed
# as a block the moment that section finishes (no interleaving)
# ─────────────────────────────────────────────────────────────────
SECTIONS="mongodb redis kafka cloudinary"
log_info "check" "Starting connectivity checks: mongodb, redis, kafka, cloudinary"

# Count PASS/FAIL lines in a section's result file
count_res() { _n=$(grep -c "$2" "$WORK_DIR/$1.res" 2>/dev/null || true); echo "${_n:-0}"; }

for sec in $SECTIONS; do
  (
    t0=$(date +%s)
    "check_${sec}"
    p=$(count_res "$sec" PASS); f=$(count_res "$sec" FAIL)
    if [ "$f" -eq 0 ]; then
      log_success "$sec" "${p}/$((p + f)) passed in $(elapsed_since "$t0")s"
    else
      log_error "$sec" "${f}/$((p + f)) failed in $(elapsed_since "$t0")s"
    fi
    touch "$WORK_DIR/${sec}.done"   # signals the printer below
  ) > "$WORK_DIR/${sec}.log" 2>&1 &
done

# Print finished sections as they complete; heartbeat every 10s otherwise
pending="$SECTIONS"; last_beat=$(date +%s)
while [ -n "$pending" ]; do
  still=""
  for sec in $pending; do
    if [ -f "$WORK_DIR/${sec}.done" ]; then
      cat "$WORK_DIR/${sec}.log"
    else
      still="$still $sec"
    fi
  done
  pending="${still# }"
  [ -z "$pending" ] && break
  if [ $(( $(date +%s) - last_beat )) -ge 10 ]; then
    log_info "check" "Waiting for ${pending} ($(elapsed_since "$START_TS")s)"
    last_beat=$(date +%s)
  fi
  sleep 0.5
done
wait

TOTAL_PASS=0; TOTAL_FAIL=0
for sec in $SECTIONS; do
  TOTAL_PASS=$((TOTAL_PASS + $(count_res "$sec" PASS)))
  TOTAL_FAIL=$((TOTAL_FAIL + $(count_res "$sec" FAIL)))
done

TOTAL=$((TOTAL_PASS + TOTAL_FAIL))
if [ "$TOTAL_FAIL" -eq 0 ]; then
  log_success "summary" "All ${TOTAL} checks passed in $(elapsed_since "$START_TS")s"
  exit 0
else
  log_error "summary" "${TOTAL_FAIL}/${TOTAL} checks failed in $(elapsed_since "$START_TS")s"
  exit 1
fi
