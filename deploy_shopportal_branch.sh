#!/usr/bin/env bash

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$SCRIPT_DIR"
PARENT_DIR="$(cd "$PROJECT_ROOT/.." && pwd)"
ENV_FILE="$PROJECT_ROOT/.env"

if [[ -f "$ENV_FILE" ]]; then
  set -a
  # shellcheck disable=SC1090
  source "$ENV_FILE"
  set +a
fi

SOURCE_REPO_DIR="${SHOPPORTAL_SOURCE_DIR:-$PARENT_DIR/shopportal-ZSS}"
SOURCE_ENV_FILE="${SHOPPORTAL_SOURCE_ENV_FILE:-$SOURCE_REPO_DIR/.env}"
TARGET_DIR="$PROJECT_ROOT/container_src"

usage() {
  cat <<EOF
Usage: $(basename "$0") <branch-name> [prod|dev]

Deploys Cloudflare Worker + Container using branch content from local repo:
  $SOURCE_REPO_DIR

Optional env var:
  DEPLOY_TARGET          Deployment target when 2nd arg is omitted (prod|dev, default: prod).
  SHOPPORTAL_SOURCE_DIR   Override the local source repository path.
  SHOPPORTAL_SOURCE_ENV_FILE  Override the source .env file path.
  XDG_CONFIG_HOME         Override config directory for Wrangler cache/logs.
  CLOUDFLARE_API_TOKEN    API token for non-interactive deploy.
  WORKER_NAME             Explicit Worker name override.
  PROD_WORKER_NAME        Prod Worker name (default: cf-shopportal).
  DEV_WORKER_NAME         Dev Worker name (default: cf-shopportal-dev).
  WORKER_ROUTE            Route override applied for any target (example.com/*).
  PROD_WORKER_ROUTE       Prod-only route if WORKER_ROUTE is not set.
  DEV_WORKER_ROUTE        Dev-only route if WORKER_ROUTE is not set.
  WRANGLER_ENV            Wrangler env override.
  PROD_WRANGLER_ENV       Prod Wrangler env if WRANGLER_ENV is not set.
  DEV_WRANGLER_ENV        Dev Wrangler env if WRANGLER_ENV is not set (default: dev).

The script auto-loads variables from:
  $ENV_FILE
  $SOURCE_ENV_FILE (if present)
EOF
}

require_cmd() {
  if ! command -v "$1" >/dev/null 2>&1; then
    echo "Error: required command not found: $1" >&2
    exit 1
  fi
}

if [[ $# -lt 1 || $# -gt 2 ]]; then
  usage
  exit 1
fi

BRANCH="$1"
DEPLOY_TARGET="${2:-${DEPLOY_TARGET:-prod}}"

case "$DEPLOY_TARGET" in
  prod|dev) ;;
  *)
    echo "Error: invalid deploy target '$DEPLOY_TARGET'. Use 'prod' or 'dev'." >&2
    usage
    exit 1
    ;;
esac

DEFAULT_PROD_WORKER_NAME="${PROD_WORKER_NAME:-cf-shopportal}"
DEFAULT_DEV_WORKER_NAME="${DEV_WORKER_NAME:-cf-shopportal-dev}"
if [[ -n "${WORKER_NAME:-}" ]]; then
  TARGET_WORKER_NAME="$WORKER_NAME"
elif [[ "$DEPLOY_TARGET" == "dev" ]]; then
  TARGET_WORKER_NAME="$DEFAULT_DEV_WORKER_NAME"
else
  TARGET_WORKER_NAME="$DEFAULT_PROD_WORKER_NAME"
fi

if [[ "$DEPLOY_TARGET" == "dev" ]]; then
  TARGET_WORKER_ROUTE="${DEV_WORKER_ROUTE:-}"
elif [[ -n "${PROD_WORKER_ROUTE:-}" ]]; then
  TARGET_WORKER_ROUTE="$PROD_WORKER_ROUTE"
elif [[ -n "${WORKER_ROUTE:-}" ]]; then
  TARGET_WORKER_ROUTE="$WORKER_ROUTE"
else
  TARGET_WORKER_ROUTE=""
fi

if [[ -n "${WRANGLER_ENV:-}" ]]; then
  TARGET_WRANGLER_ENV="$WRANGLER_ENV"
elif [[ "$DEPLOY_TARGET" == "dev" ]]; then
  TARGET_WRANGLER_ENV="${DEV_WRANGLER_ENV:-dev}"
else
  TARGET_WRANGLER_ENV="${PROD_WRANGLER_ENV:-}"
fi

require_cmd git
require_cmd npm
require_cmd npx
require_cmd tar

if [[ ! -d "$PROJECT_ROOT" || ! -f "$PROJECT_ROOT/wrangler.jsonc" || ! -f "$PROJECT_ROOT/package.json" ]]; then
  echo "Error: script must live inside the cf-shopportal repo root." >&2
  exit 1
fi

if [[ ! -d "$SOURCE_REPO_DIR/.git" ]]; then
  echo "Error: source repo not found at: $SOURCE_REPO_DIR" >&2
  echo "Set SHOPPORTAL_SOURCE_DIR if your local path is different." >&2
  exit 1
fi

if [[ -f "$SOURCE_ENV_FILE" ]]; then
  set -a
  # shellcheck disable=SC1090
  source "$SOURCE_ENV_FILE"
  set +a
  echo "Loaded source env file: $SOURCE_ENV_FILE"
fi

echo "Using local source repo: $SOURCE_REPO_DIR"
echo "Using branch: $BRANCH"
echo "Deploy target: $DEPLOY_TARGET"
echo "Worker name: $TARGET_WORKER_NAME"
if [[ -n "$TARGET_WRANGLER_ENV" ]]; then
  echo "Wrangler environment: $TARGET_WRANGLER_ENV"
fi
if [[ "$DEPLOY_TARGET" == "dev" && -z "$TARGET_WORKER_ROUTE" && -n "${WORKER_ROUTE:-}" ]]; then
  echo "Note: global WORKER_ROUTE is ignored for dev target. Set DEV_WORKER_ROUTE to attach a dev domain."
fi

export XDG_CONFIG_HOME="${XDG_CONFIG_HOME:-$PROJECT_ROOT/.config}"
mkdir -p "$XDG_CONFIG_HOME"

if git -C "$SOURCE_REPO_DIR" show-ref --verify --quiet "refs/heads/$BRANCH"; then
  SOURCE_REF="$BRANCH"
elif git -C "$SOURCE_REPO_DIR" show-ref --verify --quiet "refs/remotes/origin/$BRANCH"; then
  SOURCE_REF="origin/$BRANCH"
else
  echo "Error: Branch '$BRANCH' does not exist in local repo ($SOURCE_REPO_DIR)." >&2
  echo "If it only exists remotely, run: git -C \"$SOURCE_REPO_DIR\" fetch origin" >&2
  exit 1
fi

echo "Syncing branch '$SOURCE_REF' to $TARGET_DIR..."
mkdir -p "$TARGET_DIR"
find "$TARGET_DIR" -mindepth 1 -maxdepth 1 -exec rm -rf {} +
git -C "$SOURCE_REPO_DIR" archive "$SOURCE_REF" | tar -x -C "$TARGET_DIR"

if [[ -f "$SOURCE_ENV_FILE" ]]; then
  cp "$SOURCE_ENV_FILE" "$TARGET_DIR/.env"
  echo "Copied source env file to: $TARGET_DIR/.env"
fi

if [[ ! -f "$TARGET_DIR/.env" ]]; then
  echo "Error: missing $TARGET_DIR/.env. Deployment would fail with APP_KEY errors." >&2
  echo "Set SHOPPORTAL_SOURCE_ENV_FILE or create $SOURCE_ENV_FILE." >&2
  exit 1
fi

if ! grep -Eq '^APP_KEY=.+$' "$TARGET_DIR/.env"; then
  echo "Error: APP_KEY is missing or empty in $TARGET_DIR/.env." >&2
  exit 1
fi

if [[ ! -d "$PROJECT_ROOT/node_modules" ]]; then
  echo "Installing Worker dependencies..."
  npm install
fi

cd "$PROJECT_ROOT"

if [[ -z "${CLOUDFLARE_API_TOKEN:-}" && ! ( -t 0 && -t 1 ) ]]; then
  echo "Error: non-interactive shell detected and CLOUDFLARE_API_TOKEN is not set." >&2
  echo "Set CLOUDFLARE_API_TOKEN and run again." >&2
  exit 1
fi

if [[ -n "${CLOUDFLARE_API_TOKEN:-}" ]]; then
  echo "Using CLOUDFLARE_API_TOKEN for Wrangler authentication."
elif ! npx wrangler whoami >/dev/null 2>&1; then
  if [[ -t 0 && -t 1 ]]; then
    echo "Cloudflare auth not found. Starting Wrangler login..."
    npx wrangler login
  else
    echo "Error: non-interactive shell and no CLOUDFLARE_API_TOKEN provided." >&2
    echo "Set CLOUDFLARE_API_TOKEN and run again." >&2
    exit 1
  fi
fi

echo "Deploying to Cloudflare..."
deploy_cmd=(npx wrangler deploy --name "$TARGET_WORKER_NAME")
if [[ -n "$TARGET_WRANGLER_ENV" ]]; then
  deploy_cmd+=(--env "$TARGET_WRANGLER_ENV")
fi
"${deploy_cmd[@]}"

if [[ -n "$TARGET_WORKER_ROUTE" ]]; then
  echo "Updating Worker triggers with route: $TARGET_WORKER_ROUTE"
  trigger_cmd=(npx wrangler triggers deploy --name "$TARGET_WORKER_NAME" --route "$TARGET_WORKER_ROUTE")
  if [[ -n "$TARGET_WRANGLER_ENV" ]]; then
    trigger_cmd+=(--env "$TARGET_WRANGLER_ENV")
  fi
  "${trigger_cmd[@]}"
fi

echo "Deployment complete."
