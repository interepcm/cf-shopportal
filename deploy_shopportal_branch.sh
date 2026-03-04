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
Usage: $(basename "$0") <branch-name>

Deploys Cloudflare Worker + Container using branch content from local repo:
  $SOURCE_REPO_DIR

Optional env var:
  SHOPPORTAL_SOURCE_DIR   Override the local source repository path.
  SHOPPORTAL_SOURCE_ENV_FILE  Override the source .env file path.
  XDG_CONFIG_HOME         Override config directory for Wrangler cache/logs.
  CLOUDFLARE_API_TOKEN    API token for non-interactive deploy.
  WORKER_ROUTE            Optional route pattern to attach (example.com/*).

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

if [[ $# -ne 1 ]]; then
  usage
  exit 1
fi

BRANCH="$1"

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
npm run deploy

if [[ -n "${WORKER_ROUTE:-}" ]]; then
  echo "Updating Worker triggers with route: $WORKER_ROUTE"
  npx wrangler triggers deploy --route "$WORKER_ROUTE"
fi

echo "Deployment complete."
