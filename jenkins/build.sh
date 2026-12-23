#!/usr/bin/env bash
# Build the checkout this script lies in.
#   jenkins/build.sh                        any branch: build only, no .env files
#   jenkins/build.sh <testing|production>   with the .env files from Env Manager (server001)
# If Env Manager does not answer, the build stops here and nothing is deployed.
set -euo pipefail
cd "$(dirname "$0")/.."
WITH_ENV="${1:-}"
ENVIRONMENT="${1:-testing}"
. jenkins/app.sh

fetch_env() {  # fetch_env <name in Env Manager> <target>
  local new
  new="$(mktemp)"
  if ! sudo -n /usr/local/sbin/env-get "$1" > "$new" || [ ! -s "$new" ]; then
    rm -f "$new"
    echo "ERROR: $1 did not come from Env Manager. Nothing is deployed."
    exit 1
  fi
  install -m 600 "$new" "$2"
  rm -f "$new"
  echo "$1: from Env Manager"
}
packages() { npm ci --no-audit --no-fund || npm ci --no-audit --no-fund; }

if [ -n "$WITH_ENV" ]; then
  echo "== env files"
  [ -z "$CLIENT" ] || fetch_env "$FRONTEND_ENV" "$CLIENT/.env"
  fetch_env "$BACKEND_ENV" "$SERVER/.env"
fi
# The backend side and the frontend build run at the same time. Each writes its own log,
# shown after both end, so the two outputs do not mix.
LOGS="$(mktemp -d)"
trap 'rm -r "$LOGS"' EXIT
backend_side() {
  (cd "$SERVER" && packages)
  if [ -n "${SERVED_DIST:-}" ]; then   # frontend that the backend serves itself
    echo "== frontend served by the backend"
    (cd "$SERVER" && ${BUILD_CMD:-npm run build} && test -f "$SERVED_DIST/index.html")
  fi
}
backend_side > "$LOGS/backend" 2>&1 & backend=$!
frontend=""
if [ -n "$CLIENT" ]; then
  (cd "$CLIENT" && packages && npm run build && test -f dist/index.html) > "$LOGS/frontend" 2>&1 & frontend=$!
fi
ok=1
wait "$backend" || ok=0; echo "== backend packages"; cat "$LOGS/backend"
if [ -n "$frontend" ]; then wait "$frontend" || ok=0; echo "== frontend"; cat "$LOGS/frontend"; fi
[ "$ok" = 1 ] || { echo "ERROR: build failed (see above)"; exit 1; }
