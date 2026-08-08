# ─────────────────────────────────────────────────────────────────
# logger.sh — central logger for all backend shell scripts
#
# Usage (one line at the top of any script):
#   LOG_APP="backend"; . "$SCRIPT_DIR/logger.sh"
#
# Then just call:
#   log_info  <component> "message"
#   log_warn  <component> "message"
#   log_error <component> "message"
#   log_output <LEVEL> <component> "$captured_output"   # multi-line, indented
#   wait_until <component> "description" <timeout-secs> <command...>
#
# Output mirrors Spring Boot's default console pattern, so script output
# and service logs read the same:
#   2026-12-19T23:15:02+05:30  INFO 4821 --- [infra] [    kafka] : message
#
# Colours only on an interactive terminal (unless NO_COLOR is set), so
# output redirected to a file stays plain text.
# ─────────────────────────────────────────────────────────────────

LOG_APP="${LOG_APP:-script}"

if [ -t 1 ] && [ -z "${NO_COLOR:-}" ]; then
  C_RESET='\033[0m'; C_BOLD='\033[1m'; C_DIM='\033[2m'; C_GREEN='\033[32m'; C_YELLOW='\033[33m'
  C_RED='\033[31m'; C_MAGENTA='\033[35m'; C_CYAN='\033[36m'
else
  C_RESET=''; C_BOLD=''; C_DIM=''; C_GREEN=''; C_YELLOW=''; C_RED=''; C_MAGENTA=''; C_CYAN=''
fi

PID_SELF=$$
START_TS=$(date +%s)

# ISO-8601 timestamp with a colon in the offset (+05:30), as Spring Boot prints it
ts() { date +%Y-%m-%dT%H:%M:%S%z | sed 's/\([0-9][0-9]\)$/:\1/'; }

# log <LEVEL> <component> <message>
log() {
  case "$1" in
    INFO)  lc="$C_GREEN" ;;
    WARN)  lc="$C_YELLOW" ;;
    ERROR) lc="$C_RED" ;;
    *)     lc="" ;;
  esac
  printf "${C_DIM}%s${C_RESET} ${lc}%5s${C_RESET} ${C_MAGENTA}%s${C_RESET} --- [%s] [${C_CYAN}%9s${C_RESET}] : %s\n" \
    "$(ts)" "$1" "$PID_SELF" "$LOG_APP" "$2" "$3"
}
log_info()  { log INFO  "$1" "$2"; }
log_warn()  { log WARN  "$1" "$2"; }
log_error() { log ERROR "$1" "$2"; }

# log_check <component> <pass|fail> <message>
# Test-result line: INFO + green "PASS", or ERROR + red "FAIL", e.g.
#   ... INFO 4821 --- [check] [    redis] : PASS  Redis PING -> PONG received
log_check() {
  if [ "$2" = "pass" ]; then
    lvl="INFO";  lc="$C_GREEN"; tag="PASS"
  else
    lvl="ERROR"; lc="$C_RED";   tag="FAIL"
  fi
  printf "${C_DIM}%s${C_RESET} ${lc}%5s${C_RESET} ${C_MAGENTA}%s${C_RESET} --- [%s] [${C_CYAN}%9s${C_RESET}] : ${C_BOLD}${lc}%s${C_RESET}  %s\n" \
    "$(ts)" "$lvl" "$PID_SELF" "$LOG_APP" "$1" "$tag" "$3"
}

# log_success <component> <message> — INFO line with the message in green
log_success() {
  printf "${C_DIM}%s${C_RESET} ${C_GREEN}%5s${C_RESET} ${C_MAGENTA}%s${C_RESET} --- [%s] [${C_CYAN}%9s${C_RESET}] : ${C_BOLD}${C_GREEN}%s${C_RESET}\n" \
    "$(ts)" "INFO" "$PID_SELF" "$LOG_APP" "$1" "$2"
}

# log_output <LEVEL> <component> <captured-output>
# Logs each line of captured command output, prefixed with "  | ".
log_output() {
  if [ -n "$3" ]; then
    printf "%s\n" "$3" | while IFS= read -r line; do log "$1" "$2" "  | $line"; done
  fi
  return 0
}

elapsed_since() { echo $(( $(date +%s) - $1 )); }

# wait_until <component> <description> <timeout-secs> <command...>
# Polls <command> every second; logs progress every 10s, then the outcome.
# Returns 0 when <command> succeeds, 1 on timeout.
wait_until() {
  comp="$1"; desc="$2"; timeout="$3"; shift 3
  t0=$(date +%s)
  log_info "$comp" "Waiting for $desc (timeout ${timeout}s)"
  while :; do
    el=$(elapsed_since "$t0")
    if "$@" >/dev/null 2>&1; then
      log_info "$comp" "$desc: ok (took ${el}s)"
      return 0
    fi
    if [ "$el" -ge "$timeout" ]; then
      log_error "$comp" "$desc: timed out after ${timeout}s"
      return 1
    fi
    if [ "$el" -gt 0 ] && [ $((el % 10)) -eq 0 ]; then
      log_info "$comp" "Still waiting for $desc (${el}s elapsed)"
    fi
    sleep 1
  done
}

# require_profile <script-name> <profile> — exits unless profile is dev|prod
require_profile() {
  if [ "$2" != "dev" ] && [ "$2" != "prod" ]; then
    if [ -z "$2" ]; then
      log_error "startup" "Missing profile. You must specify the environment."
    else
      log_error "startup" "Unknown profile: '$2'."
    fi
    log_error "startup" "Usage: bash $1 <dev|prod>   (e.g. bash $1 prod)"
    exit 1
  fi
}

# ── Common checks used by several scripts ────────────────────────
is_healthy()    { [ "$(docker inspect --format '{{.State.Health.Status}}' "$1" 2>/dev/null)" = "healthy" ]; }
is_running()    { docker ps --filter "name=$1" --filter "status=running" --format "{{.Names}}" 2>/dev/null | grep -qx "$1"; }
count_running() { docker ps --filter "name=^$1" --format "{{.Names}}" 2>/dev/null | grep -c . || true; }
port_open()     { nc -z localhost "$1" 2>/dev/null; }
