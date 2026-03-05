#!/usr/bin/env bash

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$SCRIPT_DIR"
CONTAINER_ENV="$PROJECT_ROOT/container_src/.env"
DEFAULT_IMAGE_TAG="cf-shopportal-local:latest"
DEFAULT_PORT="18081"

usage() {
  cat <<EOF
Usage: $(basename "$0") [smoke|build|serve|dev]

Commands:
  smoke  Build Docker image and run a local smoke test (default).
  build  Build Docker image only.
  serve  Build Docker image and run it locally until interrupted.
  dev    Run wrangler dev locally.

Optional env vars:
  IMAGE_TAG        Docker image tag (default: $DEFAULT_IMAGE_TAG)
  PORT             Host port for smoke/serve. If unset and busy, script picks next free port.
  PORT_SEARCH_LIMIT Number of ports to probe after default when PORT is unset (default: 20)
  LOCAL_FORCE_HTTPS Force HTTPS inside the container for smoke/serve (default: false)
  LOCAL_APP_URL     APP_URL injected into container for smoke/serve (default: http://www.inter-epcm.com:<PORT>)
  LOCAL_SESSION_SECURE_COOKIE SESSION_SECURE_COOKIE injected into container (default: false)
  XDG_CONFIG_HOME  Wrangler config/log path (default: $PROJECT_ROOT/.config)
EOF
}

require_cmd() {
  if ! command -v "$1" >/dev/null 2>&1; then
    echo "Error: required command not found: $1" >&2
    exit 1
  fi
}

ensure_container_env() {
  if [[ ! -f "$CONTAINER_ENV" ]]; then
    echo "Error: missing $CONTAINER_ENV" >&2
    echo "Copy your source .env into container_src/.env before local testing." >&2
    exit 1
  fi

  if ! grep -Eq '^APP_KEY=.+$' "$CONTAINER_ENV"; then
    echo "Error: APP_KEY is missing or empty in $CONTAINER_ENV" >&2
    exit 1
  fi
}

validate_port() {
  local port="$1"
  if [[ ! "$port" =~ ^[0-9]+$ ]] || (( port < 1 || port > 65535 )); then
    echo "Error: invalid port '$port'. Use a value between 1 and 65535." >&2
    exit 1
  fi
}

is_port_in_use() {
  local port="$1"

  if command -v ss >/dev/null 2>&1; then
    ss -ltnH "sport = :$port" 2>/dev/null | grep -q .
    return
  fi

  if command -v lsof >/dev/null 2>&1; then
    lsof -tiTCP:"$port" -sTCP:LISTEN >/dev/null 2>&1
    return
  fi

  # Last-resort probe when ss/lsof are unavailable.
  (echo >"/dev/tcp/127.0.0.1/$port") >/dev/null 2>&1
}

resolve_smoke_port() {
  local start_port="${PORT:-$DEFAULT_PORT}"
  local probe_limit="${PORT_SEARCH_LIMIT:-20}"
  local probe=0
  local candidate="$start_port"

  validate_port "$start_port"
  if [[ ! "$probe_limit" =~ ^[0-9]+$ ]]; then
    echo "Error: PORT_SEARCH_LIMIT must be a non-negative integer." >&2
    exit 1
  fi

  if [[ -n "${PORT:-}" ]]; then
    if is_port_in_use "$candidate"; then
      echo "Error: PORT $candidate is already in use. Choose a different PORT." >&2
      exit 1
    fi
    echo "$candidate"
    return
  fi

  while (( probe <= probe_limit && candidate <= 65535 )); do
    if ! is_port_in_use "$candidate"; then
      if (( probe > 0 )); then
        echo "Info: Port $start_port is busy; using $candidate instead." >&2
      fi
      echo "$candidate"
      return
    fi
    probe=$((probe + 1))
    candidate=$((start_port + probe))
  done

  local end_port=$((start_port + probe_limit))
  if (( end_port > 65535 )); then
    end_port=65535
  fi
  echo "Error: no free port found in range ${start_port}-${end_port}. Set PORT explicitly." >&2
  exit 1
}

build_image() {
  require_cmd docker
  ensure_container_env

  local image_tag="${IMAGE_TAG:-$DEFAULT_IMAGE_TAG}"
  cd "$PROJECT_ROOT"
  echo "Building image: $image_tag"
  docker build -t "$image_tag" .
}

smoke_test() {
  require_cmd docker
  require_cmd curl
  build_image

  local image_tag="${IMAGE_TAG:-$DEFAULT_IMAGE_TAG}"
  local port=""
  local local_force_https=""
  local local_app_url=""
  local local_secure_cookie=""
  local cid=""
  local body_file=""
  port="$(resolve_smoke_port)"
  local_force_https="${LOCAL_FORCE_HTTPS:-false}"
  local_app_url="${LOCAL_APP_URL:-http://www.inter-epcm.com:${port}}"
  local_secure_cookie="${LOCAL_SESSION_SECURE_COOKIE:-false}"
  body_file="$(mktemp)"

  cleanup() {
    if [[ -n "${cid:-}" ]]; then
      docker rm -f "$cid" >/dev/null 2>&1 || true
    fi
    if [[ -n "${body_file:-}" ]]; then
      rm -f "$body_file"
    fi
  }

  trap cleanup EXIT
  cid="$(docker run -d \
    -e "FORCE_HTTPS=${local_force_https}" \
    -e "APP_URL=${local_app_url}" \
    -e "SESSION_SECURE_COOKIE=${local_secure_cookie}" \
    -p "${port}:8080" \
    "$image_tag")"

  sleep 3

  echo "Running smoke test against http://127.0.0.1:${port}"
  for host in "www.inter-epcm.com" "shop.inter-epcm.com" "backend.inter-epcm.com"; do
    code="$(curl -sS -o "$body_file" -w '%{http_code}' -H "Host: $host" "http://127.0.0.1:${port}/" || true)"
    echo "$host -> HTTP $code"
  done

  echo "Container logs (tail):"
  docker logs --tail 80 "$cid" || true
}

serve_local() {
  require_cmd docker
  build_image

  local image_tag="${IMAGE_TAG:-$DEFAULT_IMAGE_TAG}"
  local port=""
  local local_force_https=""
  local local_app_url=""
  local local_secure_cookie=""
  port="$(resolve_smoke_port)"
  local_force_https="${LOCAL_FORCE_HTTPS:-false}"
  local_app_url="${LOCAL_APP_URL:-http://www.inter-epcm.com:${port}}"
  local_secure_cookie="${LOCAL_SESSION_SECURE_COOKIE:-false}"

  echo "Serving on http://127.0.0.1:${port} (Ctrl+C to stop)"
  docker run --rm \
    -e "FORCE_HTTPS=${local_force_https}" \
    -e "APP_URL=${local_app_url}" \
    -e "SESSION_SECURE_COOKIE=${local_secure_cookie}" \
    -p "${port}:8080" \
    "$image_tag"
}

run_wrangler_dev() {
  require_cmd npm
  ensure_container_env

  export XDG_CONFIG_HOME="${XDG_CONFIG_HOME:-$PROJECT_ROOT/.config}"
  mkdir -p "$XDG_CONFIG_HOME"

  cd "$PROJECT_ROOT"
  echo "Starting wrangler dev with XDG_CONFIG_HOME=$XDG_CONFIG_HOME"
  npm run dev
}

cmd="${1:-smoke}"
case "$cmd" in
  smoke)
    smoke_test
    ;;
  build)
    build_image
    ;;
  serve)
    serve_local
    ;;
  dev)
    run_wrangler_dev
    ;;
  -h|--help|help)
    usage
    ;;
  *)
    usage
    exit 1
    ;;
esac
