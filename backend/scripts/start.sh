#!/bin/bash
# ─────────────────────────────────────────────────────────────────
# start.sh — Start the QuickCommerce backend: infrastructure + services
#
# Usage:  ./scripts/start.sh <dev|prod> [all|infra|backend]
#   all      (default) Colima/Docker infra + monitoring, connectivity
#            check, then all Spring Boot services
#   infra    only Colima/Docker infra + monitoring
#   backend  only the connectivity check + Spring Boot services
#            (infra must already be up)
#
#   dev  → loads .env.dev, full infra (Kafka + local Redis + UIs)
#   prod → loads .env.prod, Kafka only (Redis = Upstash cloud)
#
# Stop:   ./scripts/stop.sh <dev|prod> [all|backend|infra]
# macOS uses Colima as the Docker runtime; on Linux the Docker daemon
# is assumed to be running (systemd service).
# Logging: central logger in logger.sh
# ─────────────────────────────────────────────────────────────────

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
BACKEND_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"   # backend/: compose files, .env, logs, service JARs
cd "$BACKEND_DIR"   # services load .env relative to the working directory
LOG_DIR="$BACKEND_DIR/logs"
JAR_DIR="$BACKEND_DIR"
PID_FILE="$BACKEND_DIR/.pids"

# Central logger (log_info / log_warn / log_error ...)
LOG_APP="start"; . "$SCRIPT_DIR/logger.sh"

# ── Arguments ────────────────────────────────────────────────────
PROFILE="$1"
SCOPE="${2:-all}"
require_profile "$(basename "$0")" "$PROFILE"
case "$SCOPE" in
  all|infra|backend) ;;
  *) log_error "startup" "Unknown scope: '$SCOPE'. Use: all | infra | backend"; exit 1 ;;
esac
export PROFILE   # exported so infra-check.sh sees it
export SPRING_PROFILES_ACTIVE="$PROFILE"
log_info "startup" "Starting with profile '$PROFILE', scope '$SCOPE'"

# ── Load profile env file (used by services and the monitoring stack) ──
ENV_FILE="$BACKEND_DIR/.env.$PROFILE"
if [ -f "$ENV_FILE" ]; then
  set -o allexport; source "$ENV_FILE"; set +o allexport
  log_info "startup" "Loaded $(basename "$ENV_FILE")"
elif [ -f "$BACKEND_DIR/.env" ]; then
  # fallback to .env for backward compatibility
  set -o allexport; source "$BACKEND_DIR/.env"; set +o allexport
  log_warn "startup" ".env.$PROFILE not found; falling back to .env"
else
  log_error "startup" "No env file found. Expected: $ENV_FILE"
  log_error "startup" "Copy .env.example to .env.$PROFILE and fill in your values."
  exit 1
fi

mkdir -p "$LOG_DIR" || exit 1

# ═════════════════════════════════════════════════════════════════
# INFRA — Colima/Docker, Kafka (+ Redis in dev), monitoring
# ═════════════════════════════════════════════════════════════════
start_infra() {
  # ── Resolve docker compose command (plugin vs standalone) ───────
  # Newer Docker Desktop installs 'docker compose' (plugin).
  # Homebrew installs 'docker-compose' (standalone).
  if docker compose version >/dev/null 2>&1; then
    DC="docker compose"
  elif command -v docker-compose >/dev/null 2>&1; then
    DC="docker-compose"
  else
    log_error "compose" "Neither 'docker compose' plugin nor 'docker-compose' found. Run: brew install docker-compose"
    return 1
  fi

  # No live progress bars — they flood the terminal/logs with hundreds of
  # "[+] up 4/6... Waiting" lines. Errors are still printed.
  DC="$DC --progress quiet"

  # Infra and monitoring are separate compose files in the same project
  # ("backend"), so each one sees the other's containers as "orphans".
  # That warning is harmless — silence it. (Never use --remove-orphans here:
  # it would delete the other stack's containers.)
  export COMPOSE_IGNORE_ORPHANS=true

  # Compose project name = directory of the compose files → volume names
  # are "<project>_kafka-data" etc. Used for the targeted Kafka reset below.
  COMPOSE_PROJECT="$(basename "$BACKEND_DIR" | tr '[:upper:]' '[:lower:]')"

  # ── Step 1: Ensure Docker is reachable ──────────────────────────
  OS="$(uname -s)"

  # On macOS: fix missing/broken docker CLI before trying anything else
  if [ "$OS" = "Darwin" ]; then
    DOCKER_BIN="$(command -v docker 2>/dev/null || true)"
    DOCKER_BROKEN=false
    # Broken symlink (in PATH but target missing), or resolves but fails to run
    if [ -n "$DOCKER_BIN" ] && { [ ! -x "$DOCKER_BIN" ] || ! "$DOCKER_BIN" --version >/dev/null 2>&1; }; then
      DOCKER_BROKEN=true
    fi

    if [ -z "$DOCKER_BIN" ] || [ "$DOCKER_BROKEN" = "true" ]; then
      log_warn "docker" "Docker CLI not found or broken; installing via Homebrew"
      # Remove known broken Docker Desktop symlinks
      for broken_link in /usr/local/bin/docker /usr/local/bin/docker-compose; do
        if [ -L "$broken_link" ] && [ ! -e "$broken_link" ]; then
          log_info "docker" "Removing broken symlink: $broken_link"
          sudo rm "$broken_link"
        fi
      done
      if ! command -v brew >/dev/null 2>&1; then
        log_error "docker" "Homebrew not found. Install it from https://brew.sh then re-run."
        return 1
      fi
      brew install docker docker-compose
      log_info "docker" "Docker CLI installed"
    fi
  fi

  if ! docker info >/dev/null 2>&1; then
    if [ "$OS" = "Darwin" ] && command -v colima >/dev/null 2>&1; then
      COLIMA_LOG="$LOG_DIR/colima-start.log"
      log_info "docker" "Starting Colima, output in logs/colima-start.log"
      if ! colima start >"$COLIMA_LOG" 2>&1; then
        log_error "docker" "Colima failed to start. Last lines of $COLIMA_LOG:"
        log_output ERROR "docker" "$(tail -5 "$COLIMA_LOG")"
        log_error "docker" "If the disk is 'in use by instance' (stale lock after a crash), run: colima stop --force && colima start"
        return 1
      fi
      wait_until "docker" "Docker socket" 40 docker info || { log_error "docker" "Run: colima start"; return 1; }
    else
      log_error "docker" "Docker is not reachable."
      if [ "$OS" = "Linux" ]; then
        log_error "docker" "On Oracle VM, ensure Docker is running: sudo systemctl start docker"
        log_error "docker" "Or add your user to the docker group: sudo usermod -aG docker \$USER"
      else
        log_error "docker" "On macOS, run 'colima start' or install the Docker CLI: brew install docker"
      fi
      return 1
    fi
  fi
  log_info "docker" "Docker engine $(docker info --format '{{.ServerVersion}}' 2>/dev/null || echo unknown) is reachable"

  # ── Step 2: Start infra containers if needed ────────────────────
  # prod: Kafka only — Zookeeper + Kafka + Kafka UI (Redis = Upstash cloud,
  #       no local Redis). docker-compose.infra.prod.yml binds ports to 127.0.0.1.
  # dev:  full infra (Kafka + local Redis + UIs)
  if [ "$PROFILE" = "prod" ]; then
    COMPOSE_CMD="$DC -f $BACKEND_DIR/docker/docker-compose.infra.yml"
    if [ -f "$BACKEND_DIR/docker/docker-compose.infra.prod.yml" ]; then
      COMPOSE_CMD="$COMPOSE_CMD -f $BACKEND_DIR/docker/docker-compose.infra.prod.yml"
    fi
    INFRA_SERVICES="zookeeper kafka kafka-ui"
    log_info "compose" "Starting Kafka stack, ports bound to 127.0.0.1"
  else
    COMPOSE_CMD="$DC -f $BACKEND_DIR/docker/docker-compose.infra.yml"
    INFRA_SERVICES=""   # empty = all services
    log_info "compose" "Dev mode: Kafka, Zookeeper, Redis and UIs"
  fi

  KAFKA_UP=""; REDIS_UP=""
  is_running quickcommerce-kafka && KAFKA_UP=1
  if [ "$PROFILE" = "prod" ] || is_running quickcommerce-redis; then
    REDIS_UP=1   # prod: Redis is Upstash, nothing local to check
  fi

  UP_OUTPUT=""
  if [ -z "$REDIS_UP" ] || [ -z "$KAFKA_UP" ]; then
    log_info "compose" "Starting services: ${INFRA_SERVICES:-all}"
    # A non-zero exit here is expected when Kafka dies on start (kafka-ui's
    # depends_on reports it) — the recovery below handles that case.
    UP_OUTPUT=$($COMPOSE_CMD up -d $INFRA_SERVICES 2>&1)

    # Kafka exits with NodeExistsException when Zookeeper still holds the
    # broker registration from an unclean shutdown (Colima crash, laptop sleep).
    # That registration expires with the old Zookeeper session (~18s), so a
    # delayed retry usually fixes it with NO data loss.
    sleep 3
    if ! is_running quickcommerce-kafka; then
      log_warn "kafka" "Kafka broker not running, retrying in 20s"
      sleep 20
      UP_OUTPUT=$($COMPOSE_CMD up -d $INFRA_SERVICES 2>&1)
      sleep 8
    fi

    # Still failing → reset ONLY Kafka + Zookeeper data. Redis data and the
    # quickcommerce-network are kept (no `down -v`), so monitoring containers keep
    # a valid network reference.
    if ! is_running quickcommerce-kafka; then
      log_warn "kafka" "Retry failed, resetting Kafka and Zookeeper volumes"
      log_output WARN "kafka" "$UP_OUTPUT"
      $COMPOSE_CMD rm -sf kafka-ui kafka zookeeper >/dev/null 2>&1
      docker volume rm -f "${COMPOSE_PROJECT}_kafka-data" "${COMPOSE_PROJECT}_zookeeper-data" "${COMPOSE_PROJECT}_zookeeper-log" >/dev/null 2>&1
      UP_OUTPUT=$($COMPOSE_CMD up -d $INFRA_SERVICES 2>&1)
      log_info "kafka" "Kafka and Zookeeper recreated with empty data"
    else
      log_info "compose" "Containers started"
    fi
  else
    log_info "compose" "All infra containers already running"
  fi

  # ── Step 3: Wait for Redis (dev only) + Kafka to be healthy ─────
  if [ "$PROFILE" != "prod" ]; then
    if ! wait_until "redis" "Redis health check" 40 is_healthy quickcommerce-redis; then
      log_error "redis" "Check logs: docker logs quickcommerce-redis"
      return 1
    fi
  fi

  if ! wait_until "kafka" "Kafka health check" 60 is_healthy quickcommerce-kafka; then
    log_output ERROR "kafka" "$UP_OUTPUT"
    log_error "kafka" "Check logs: docker logs --tail 30 quickcommerce-kafka"
    log_error "kafka" "Clean reset (deletes Kafka topics/messages): docker compose -f docker/docker-compose.infra.yml rm -sf kafka-ui kafka zookeeper && docker volume rm ${COMPOSE_PROJECT}_kafka-data ${COMPOSE_PROJECT}_zookeeper-data ${COMPOSE_PROJECT}_zookeeper-log"
    return 1
  fi

  # ── Step 4: (Re)start monitoring stack ──────────────────────────
  # Always restarted (down then up) so monitoring containers reconnect
  # to the current backend_quickcommerce-network.
  if [ "$PROFILE" = "prod" ] && [ -f "$BACKEND_DIR/docker/docker-compose.monitoring.prod.yml" ]; then
    MONITORING_COMPOSE="$BACKEND_DIR/docker/docker-compose.monitoring.prod.yml"
  elif [ -f "$BACKEND_DIR/docker/docker-compose.monitoring.yml" ]; then
    MONITORING_COMPOSE="$BACKEND_DIR/docker/docker-compose.monitoring.yml"
  else
    MONITORING_COMPOSE=""
  fi

  MONITORING_OK=""
  if [ -n "$MONITORING_COMPOSE" ]; then
    log_info "monitor" "Restarting monitoring stack"
    # Compose resolves relative paths (./prometheus.yml, ../.env.dev) from the compose file in docker/.
    # The env file was already exported at the top of this script.
    (cd "$BACKEND_DIR" && $DC -f "$MONITORING_COMPOSE" down >/dev/null 2>&1)
    if MON_OUTPUT=$(cd "$BACKEND_DIR" && $DC -f "$MONITORING_COMPOSE" up -d 2>&1); then
      MONITORING_OK=1
      log_info "monitor" "Prometheus, Grafana and exporters started"
    else
      log_warn "monitor" "Monitoring stack failed to start"
      log_output WARN "monitor" "$MON_OUTPUT"
      log_warn "monitor" "Try manually: cd backend/docker && docker-compose -f $(basename "$MONITORING_COMPOSE") up -d"
    fi
  else
    log_info "monitor" "No monitoring compose file found; skipped"
  fi

  log_info "infra" "Infrastructure ready"
  return 0
}

# ═════════════════════════════════════════════════════════════════
# BACKEND — connectivity check + Spring Boot services in waves
# ═════════════════════════════════════════════════════════════════

# JVM heap cap per service (keeps total RAM manageable on dev machines)
JVM_OPTS="-Xms128m -Xmx384m"

# Wait for a service port to accept connections (nc works on macOS + Ubuntu)
wait_for_port() {
  local name=$1
  local port=$2
  if ! wait_until "service" "$name on port $port" 120 port_open "$port"; then
    log_error "service" "$name did not start. Check logs/${name}.log"
    exit 1
  fi
}

# Start one service JAR in the background, record its PID, wait for its port
start_service() {
  local name=$1
  local jar=$2
  local port=$3
  local logfile="$LOG_DIR/${name}.log"

  if [ ! -f "$jar" ]; then
    log_error "service" "JAR not found: $jar"
    log_error "service" "Run: cd backend && mvn clean package -DskipTests"
    exit 1
  fi

  java $JVM_OPTS -jar "$jar" --spring.profiles.active="$PROFILE" > "$logfile" 2>&1 &
  local pid=$!
  echo "$name=$pid" >> "$PID_FILE"
  log_info "service" "Started $name (PID $pid, port ${port:-n/a}), logs: logs/${name}.log"

  # Wait for the service to be ready before moving to the next one
  if [ -n "$port" ]; then
    wait_for_port "$name" "$port"
  fi
}

start_backend() {
  # ── Infrastructure connectivity check ───────────────────────────
  if [ -f "$SCRIPT_DIR/infra-check.sh" ]; then
    if ! bash "$SCRIPT_DIR/infra-check.sh" "$PROFILE"; then
      log_error "check" "Connectivity check failed, services not started"
      exit 1
    fi
  else
    log_warn "check" "infra-check.sh not found; skipping connectivity check"
  fi

  : > "$PID_FILE" || exit 1   # clear old PIDs

  # WAVE 1 — Eureka (everything registers here)
  log_info "wave" "Wave 1/3: Eureka Server"
  start_service "eureka-server" "$JAR_DIR/eureka-server/target/eureka-server-1.0.0-SNAPSHOT.jar" 8761

  # WAVE 2 — Config Server (all services pull config from here)
  log_info "wave" "Wave 2/3: Config Server"
  start_service "config-server" "$JAR_DIR/config-server/target/config-server-1.0.0-SNAPSHOT.jar" 8888

  # WAVE 3 — Business services, one by one
  #   (each only needs Eureka + Config Server at startup,
  #    no service calls any other service during boot)
  log_info "wave" "Wave 3/3: Business services"
  start_service "auth-service"         "$JAR_DIR/auth-service/target/auth-service-1.0.0-SNAPSHOT.jar"         8081
  start_service "metrics-exporter"     "$JAR_DIR/metrics-exporter/target/metrics-exporter-1.0.0-SNAPSHOT.jar" 8092
  start_service "user-service"         "$JAR_DIR/user-service/target/user-service-1.0.0-SNAPSHOT.jar"         8082
  start_service "notification-service" "$JAR_DIR/notification-service/target/notification-service-1.0.0-SNAPSHOT.jar" 8089
  start_service "api-gateway"          "$JAR_DIR/api-gateway/target/api-gateway-1.0.0-SNAPSHOT.jar"           8080
  start_service "product-service"      "$JAR_DIR/product-service/target/product-service-1.0.0-SNAPSHOT.jar"   8083
  start_service "inventory-service"    "$JAR_DIR/inventory-service/target/inventory-service-1.0.0-SNAPSHOT.jar" 8084
  start_service "coupon-service"       "$JAR_DIR/coupon-service/target/coupon-service-1.0.0-SNAPSHOT.jar"     8090
  start_service "cart-service"         "$JAR_DIR/cart-service/target/cart-service-1.0.0-SNAPSHOT.jar"         8087
  start_service "payment-service"      "$JAR_DIR/payment-service/target/payment-service-1.0.0-SNAPSHOT.jar"   8086
  start_service "order-service"        "$JAR_DIR/order-service/target/order-service-1.0.0-SNAPSHOT.jar"       8085
  start_service "delivery-service"     "$JAR_DIR/delivery-service/target/delivery-service-1.0.0-SNAPSHOT.jar" 8088
  start_service "review-service"       "$JAR_DIR/review-service/target/review-service-1.0.0-SNAPSHOT.jar"     8091
}

# ═════════════════════════════════════════════════════════════════
# RUN
# ═════════════════════════════════════════════════════════════════
if [ "$SCOPE" = "all" ] || [ "$SCOPE" = "infra" ]; then
  start_infra || { log_error "infra" "Infrastructure startup failed. See details above."; exit 1; }
fi

if [ "$SCOPE" = "all" ] || [ "$SCOPE" = "backend" ]; then
  start_backend
fi

# ── Summary ──────────────────────────────────────────────────────
endpoint() { log_info "summary" "$(printf '  %-20s %s' "$1" "$2")"; }

log_info "summary" "Started '$SCOPE' in $(elapsed_since "$START_TS")s"

if [ "$SCOPE" = "all" ] || [ "$SCOPE" = "backend" ]; then
  # Detect public IP (works on Oracle Cloud; falls back to localhost)
  BASE="http://localhost"
  if [ "$PROFILE" = "prod" ]; then
    PUBLIC_IP=$(curl -s --max-time 3 http://169.254.169.254/opc/v1/vnics/ 2>/dev/null \
      | python3 -c "import sys,json; v=json.load(sys.stdin); print(v[0].get('publicIp',''))" 2>/dev/null || true)
    [ -z "$PUBLIC_IP" ] && PUBLIC_IP=$(curl -s --max-time 3 ifconfig.me 2>/dev/null || true)
    BASE="http://${PUBLIC_IP:-YOUR_VM_IP}"
  fi
  endpoint "API Gateway (public)" "$BASE:8080/actuator/health"
  endpoint "Eureka dashboard"     "http://localhost:8761"
  endpoint "Config Server"        "http://localhost:8888/actuator/health"
  endpoint "Auth Service"         "http://localhost:8081/swagger-ui.html"
  endpoint "User Service"         "http://localhost:8082/swagger-ui.html"
  endpoint "Notification Service" "http://localhost:8089/actuator/health"
  endpoint "Product Service"      "http://localhost:8083/swagger-ui.html"
  endpoint "Inventory Service"    "http://localhost:8084/swagger-ui.html"
  endpoint "Coupon Service"       "http://localhost:8090/swagger-ui.html"
  endpoint "Cart Service"         "http://localhost:8087/swagger-ui.html"
  endpoint "Payment Service"      "http://localhost:8086/swagger-ui.html"
  endpoint "Order Service"        "http://localhost:8085/swagger-ui.html"
  endpoint "Delivery Service"     "http://localhost:8088/actuator/health"
  endpoint "Review Service"       "http://localhost:8091/swagger-ui.html"
fi

if [ "$SCOPE" = "all" ] || [ "$SCOPE" = "infra" ]; then
  if [ "$PROFILE" = "prod" ]; then
    endpoint "Redis" "Upstash (cloud)"
  else
    endpoint "Redis" "localhost:6379"
    endpoint "Redis UI" "http://localhost:9191"
  fi
  endpoint "Kafka"    "localhost:9092"
  endpoint "Kafka UI" "http://localhost:9093"
  if [ -n "$MONITORING_OK" ]; then
    endpoint "Prometheus" "http://localhost:9090"
    endpoint "Grafana"    "http://localhost:3000"
  fi
fi

log_info "summary" "Stop with: ./scripts/stop.sh $PROFILE   (services only: ./scripts/stop.sh $PROFILE backend)"
exit 0
