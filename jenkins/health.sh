#!/usr/bin/env bash
# Check that the app answers on this server: frontend page, backend and its database.
#   jenkins/health.sh <testing|production> [watch-minutes]
# First waits up to 60 s. With watch-minutes it then checks every 15 s and fails after
# 3 failed checks in a row. Exit 0 = healthy.
set -uo pipefail
ENVIRONMENT="${1:?testing or production}"; MINUTES="${2:-0}"
. "$(dirname "$0")/app.sh"
BACKEND_PORT="$(grep -E "^${PORT_VAR:-PORT}=" "$LIVE_DIR/$SERVER/.env" | tail -1 | cut -d= -f2 | tr -d '"'"'"' \r')"
[ -n "$BACKEND_PORT" ] || { echo "ERROR: no ${PORT_VAR:-PORT} in $BACKEND_ENV"; exit 1; }

APPS=2; [ -n "$CLIENT" ] || APPS=1   # backend only: one PM2 app
online() {
  pm2 jlist | jq -e --arg f "${FRONTEND_APP:-}" --arg b "$BACKEND_APP" --argjson n "$APPS" \
    '[.[] | select((.name == $f or .name == $b) and .pm2_env.status == "online")] | length == $n' >/dev/null
}
answers() {
  { [ -z "$CLIENT" ] || curl -fsS -m 5 -o /dev/null "http://127.0.0.1:$FRONTEND_PORT/"; } &&
    curl -fsS -m 5 "http://127.0.0.1:$BACKEND_PORT$HEALTH_PATH" | grep -qF "$HEALTH_TEXT"
}
database() { [ -z "$DB_CHECK_PATH" ] || curl -fsS -m 10 -o /dev/null "http://127.0.0.1:$BACKEND_PORT$DB_CHECK_PATH"; }

echo "== health of $ENVIRONMENT on $(hostname) (frontend :${FRONTEND_PORT:-none}, backend :$BACKEND_PORT)"
ready=0
for i in $(seq 1 30); do
  if { online && answers && database; } 2>/dev/null; then ready=1; echo "ready after try $i"; break; fi
  sleep 2
done
if [ "$ready" != 1 ]; then
  echo "ERROR: no good answer within 60 s. Last try:"
  online || echo "PM2: not both apps are online"
  answers || echo "frontend or backend does not answer"
  database || echo "the backend cannot reach its database"
  pm2 logs "$BACKEND_APP" --lines 40 --nostream || true
  exit 1
fi

end=$(( $(date +%s) + MINUTES * 60 )); misses=0
while [ "$(date +%s)" -lt "$end" ]; do
  sleep 15
  if online && answers; then misses=0; else misses=$((misses + 1)); echo "check failed ($misses/3)"; fi
  [ "$misses" -lt 3 ] || { echo "ERROR: $ENVIRONMENT on $(hostname) is unhealthy"; exit 1; }
done
echo "== healthy"
