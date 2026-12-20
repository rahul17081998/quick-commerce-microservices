#!/bin/bash
# ─────────────────────────────────────────────────────────────────
# stop.sh — Stop the QuickCommerce backend: services + infrastructure
#
# Usage:  ./scripts/stop.sh <dev|prod> [all|backend|infra]
#   all      (default) Spring Boot services, Docker containers
#            (infra + monitoring) and Colima
#   backend  only the Spring Boot services
#   infra    only Docker containers + Colima
#
# Data volumes are kept — Kafka topics and Redis data survive a restart.
# Start:  ./scripts/start.sh <dev|prod> [all|infra|backend]
# Logging: central logger in logger.sh
# ─────────────────────────────────────────────────────────────────

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
BACKEND_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"   # backend/: compose files, .env, logs, service JARs
cd "$BACKEND_DIR"   # services load .env relative to the working directory
PID_FILE="$BACKEND_DIR/.pids"

# Central logger (log_info / log_warn / log_error ...)
LOG_APP="stop"; . "$SCRIPT_DIR/logger.sh"


# ── Arguments ────────────────────────────────────────────────────
PROFILE="$1"
SCOPE="${2:-all}"
require_profile "$(basename "$0")" "$PROFILE"
case "$SCOPE" in
  all|backend|infra) ;;
  *) log_error "shutdown" "Unknown scope: '$SCOPE'. Use: all | backend | infra"; exit 1 ;;
esac
export PROFILE
log_info "shutdown" "Stopping with profile '$PROFILE', scope '$SCOPE'"

# ═════════════════════════════════════════════════════════════════
# BACKEND — Spring Boot services
# ═════════════════════════════════════════════════════════════════

# PID of the process LISTENING on a port (macOS + Linux).
# Uses -sTCP:LISTEN to get only the listening process, not all connections.
# This prevents the multi-PID bug where lsof returns the server + all clients
# connected to the same port, which made `kill "$pid"` fail silently.
get_pid_for_port() {
  local port=$1
  local pid
  pid=$(lsof -ti ":$port" -sTCP:LISTEN 2>/dev/null | head -1)
  if [ -n "$pid" ]; then
    echo "$pid"
    return
  fi
  # Linux fallback: ss + awk (no grep -P needed, POSIX-compatible)
  ss -tlnp 2>/dev/null | grep ":${port} " | awk -F'pid=' '{print $2}' | awk -F',' '{print $1}' | head -1
}

# Seconds each phase waits for a graceful exit before force-killing.
# Spring's own graceful phase is capped at 20s (timeout-per-shutdown-phase),
# so 30s leaves room for Eureka deregistration and connection cleanup.
# Override: STOP_TIMEOUT=60 ./scripts/stop.sh prod
STOP_TIMEOUT="${STOP_TIMEOUT:-30}"

# Service name → port (used when there is no .pids file or a PID is stale)
port_of() {
  case "$1" in
    eureka-server) echo 8761 ;;        config-server) echo 8888 ;;
    api-gateway) echo 8080 ;;          auth-service) echo 8081 ;;
    user-service) echo 8082 ;;         product-service) echo 8083 ;;
    inventory-service) echo 8084 ;;    order-service) echo 8085 ;;
    payment-service) echo 8086 ;;      cart-service) echo 8087 ;;
    delivery-service) echo 8088 ;;     notification-service) echo 8089 ;;
    coupon-service) echo 8090 ;;       review-service) echo 8091 ;;
    metrics-exporter) echo 8092 ;;
  esac
}

# PID of a running service: from .pids if that PID is still alive AND is
# really this service's JAR (guards against PID reuse), else by its port.
pid_of() {
  local name=$1 pid=""
  if [ -f "$PID_FILE" ]; then
    pid=$(grep "^${name}=" "$PID_FILE" | tail -1 | cut -d= -f2)
    if [ -n "$pid" ] && kill -0 "$pid" 2>/dev/null \
       && ps -p "$pid" -o command= 2>/dev/null | grep -q "$name"; then
      echo "$pid"; return
    fi
  fi
  get_pid_for_port "$(port_of "$name")"
}

GRACEFUL=0; FORCED=0

# stop_group <phase> <service...>
# SIGTERM every running service in the group, then wait (polling each PID)
# until all have exited. Only those still alive after STOP_TIMEOUT get SIGKILL.
stop_group() {
  local phase=$1; shift
  local pending="" name pid entry still t0 el

  for name in "$@"; do
    pid=$(pid_of "$name")
    [ -z "$pid" ] && continue
    if kill -TERM "$pid" 2>/dev/null; then
      log_info "$phase" "Sent SIGTERM to $name (PID $pid)"
      pending="$pending $name:$pid"
    fi
  done
  if [ -z "$pending" ]; then
    log_info "$phase" "Nothing running"
    return
  fi

  t0=$(date +%s)
  while [ -n "$pending" ]; do
    still=""
    el=$(elapsed_since "$t0")
    for entry in $pending; do
      name=${entry%%:*}; pid=${entry##*:}
      if kill -0 "$pid" 2>/dev/null; then
        still="$still $entry"
      else
        log_info "$phase" "Stopped $name in ${el}s"
        GRACEFUL=$((GRACEFUL + 1))
      fi
    done
    pending="$still"
    [ -z "$pending" ] && break

    if [ "$el" -ge "$STOP_TIMEOUT" ]; then
      for entry in $pending; do
        name=${entry%%:*}; pid=${entry##*:}
        log_warn "$phase" "$name (PID $pid) did not stop within ${STOP_TIMEOUT}s, killing"
        kill -KILL "$pid" 2>/dev/null
        FORCED=$((FORCED + 1))
      done
      break
    fi
    if [ "$el" -gt 0 ] && [ $((el % 10)) -eq 0 ]; then
      log_info "$phase" "Waiting for$(for e in $pending; do printf ' %s' "${e%%:*}"; done)"
    fi
    sleep 1
  done
}

stop_backend() {
  local t0
  t0=$(date +%s)
  log_info "service" "Stopping services gracefully, timeout ${STOP_TIMEOUT}s"
  [ -f "$PID_FILE" ] || log_info "service" "No .pids file found; locating services by port"

  # Reverse of the startup dependency order:
  # 1. gateway — stop accepting new external traffic first
  stop_group "gateway"  api-gateway
  # 2. business services — independent of each other, stopped together
  stop_group "services" review-service delivery-service order-service payment-service \
                        cart-service coupon-service inventory-service product-service \
                        notification-service user-service auth-service metrics-exporter
  # 3. config server, then 4. Eureka last — both must stay up while the
  #    services above deregister and shut down, or those hang on retries
  stop_group "config"   config-server
  stop_group "registry" eureka-server

  rm -f "$PID_FILE"
  if [ "$FORCED" -eq 0 ]; then
    log_success "service" "Stopped ${GRACEFUL} services gracefully in $(elapsed_since "$t0")s"
  else
    log_warn "service" "Stopped ${GRACEFUL} services gracefully, ${FORCED} forcibly in $(elapsed_since "$t0")s"
  fi
}

# ═════════════════════════════════════════════════════════════════
# INFRA — Docker containers (infra + monitoring) and Colima
# ═════════════════════════════════════════════════════════════════
stop_infra() {
  # Resolve docker compose command (plugin vs standalone)
  if docker compose version >/dev/null 2>&1; then
    DC="docker compose"
  else
    DC="docker-compose"
  fi
  DC="$DC --progress quiet"            # no progress-bar spam
  export COMPOSE_IGNORE_ORPHANS=true   # infra + monitoring share one compose project

  if ! docker info >/dev/null 2>&1; then
    log_info "compose" "Docker not reachable; skipping container shutdown"
  else
    local before after
    before=$(count_running "quickcommerce-")

    # The infra file covers every infra service (dev and prod start subsets
    # of the same file), so one `down` stops whichever was used.
    log_info "compose" "Stopping infra containers"
    if [ -f "$BACKEND_DIR/docker/docker-compose.infra.yml" ]; then
      OUT=$($DC -f "$BACKEND_DIR/docker/docker-compose.infra.yml" down 2>&1) || log_output WARN "compose" "$OUT"
    fi

    # IMPORTANT: monitoring must be stopped too. When the infra `down` removes
    # backend_quickcommerce-network, monitoring containers keep a stale network
    # reference and a later `up -d` fails with "network ... not found".
    # Stopping them here lets start.sh bring them up fresh.
    log_info "monitor" "Stopping monitoring stack"
    # Compose needs the env vars referenced in the monitoring files to parse them
    ENV_FILE="$BACKEND_DIR/.env.$PROFILE"
    [ -f "$ENV_FILE" ] || ENV_FILE="$BACKEND_DIR/.env.dev"
    if [ -f "$ENV_FILE" ]; then
      set -o allexport; source "$ENV_FILE"; set +o allexport
    fi
    # Stop both dev and prod files — they share container names, so whichever
    # was used to start the stack, this ensures it's fully stopped.
    for f in docker-compose.monitoring.yml docker-compose.monitoring.prod.yml; do
      [ -f "$BACKEND_DIR/docker/$f" ] && (cd "$BACKEND_DIR/docker" && $DC -f "$f" down >/dev/null 2>&1)
    done

    after=$(count_running "quickcommerce-")
    if [ "$after" -eq 0 ]; then
      log_info "compose" "Stopped $before container(s); data volumes kept"
    else
      log_warn "compose" "$after quickcommerce container(s) still running:"
      log_output WARN "compose" "$(docker ps --filter 'name=^quickcommerce-' --format '{{.Names}}  {{.Status}}')"
    fi
  fi

  # Stop Colima (macOS only) — frees its RAM.
  # `colima status` writes to stderr, so use its exit code (0 = running)
  # rather than grepping its output.
  if [ "$(uname -s)" = "Darwin" ] && command -v colima >/dev/null 2>&1; then
    if colima status >/dev/null 2>&1; then
      log_info "colima" "Stopping Colima VM"
      if OUT=$(colima stop 2>&1); then
        log_info "colima" "Colima stopped"
      else
        log_warn "colima" "Colima did not stop cleanly; output:"
        log_output WARN "colima" "$(printf '%s\n' "$OUT" | tail -5)"
        log_warn "colima" "Force it with: colima stop --force"
      fi
    else
      log_info "colima" "Colima was not running"
    fi
  fi
}

# ═════════════════════════════════════════════════════════════════
# RUN — services first, then the infra they depend on
# ═════════════════════════════════════════════════════════════════
if [ "$SCOPE" = "all" ] || [ "$SCOPE" = "backend" ]; then
  stop_backend
fi
if [ "$SCOPE" = "all" ] || [ "$SCOPE" = "infra" ]; then
  stop_infra
fi

log_info "summary" "Stopped '$SCOPE' in $(elapsed_since "$START_TS")s"
log_info "summary" "Start again with: ./scripts/start.sh $PROFILE"
exit 0
