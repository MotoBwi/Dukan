#!/usr/bin/env bash
# Put a build live on this server with PM2, or undo it. Works the same on both servers.
#   jenkins/deploy.sh deploy   <testing|production> <release>   the built checkout this script lies in
#   jenkins/deploy.sh rollback <testing|production> <release>   undo that release, if it went live here
#
# Before a deploy changes anything it saves the running commit, frontend and .env files.
# A rollback puts exactly those back. Database changes are never undone.
set -euo pipefail
MODE="${1:?deploy or rollback}"; ENVIRONMENT="${2:?testing or production}"; RELEASE="${3:?release name}"
SOURCE="$(cd "$(dirname "$0")/.." && pwd)"
. "$SOURCE/jenkins/app.sh"
PREVIOUS="$RELEASES/previous"
mkdir -p "$PREVIOUS" "$(dirname "$LIVE_DIR")"

# One deploy or rollback at a time. After a cancelled build the rollback waits for the deploy
# that is still running, and then undoes it.
if [ "${DEPLOY_LOCK_HELD:-}" != 1 ]; then
  DEPLOY_LOCK_HELD=1 exec flock -o -w 1800 "$RELEASES/lock" "$0" "$@"
fi

pm2 ping >/dev/null   # starts PM2 if needed, so its banner does not end up in the JSON below
app_exists() { pm2 jlist | jq -e --arg n "$1" '.[] | select(.name == $n)' >/dev/null; }

put_live() {  # put_live <commit> <folder with dist, client.env, server.env>
  echo "== checkout ${1:0:8}"
  git -C "$LIVE_DIR" -c advice.detachedHead=false checkout -f -B "$BRANCH" "$1"
  git -C "$LIVE_DIR" clean -fd -e "$KEEP"
  [ -z "$CLIENT" ] || install -m 600 "$2/client.env" "$LIVE_DIR/$CLIENT/.env"
  install -m 600 "$2/server.env" "$LIVE_DIR/$SERVER/.env"

  echo "== backend packages"
  (cd "$LIVE_DIR/$SERVER" && { npm ci --omit=dev --no-audit --no-fund ${INSTALL_FLAGS:-} || npm ci --omit=dev --no-audit --no-fund ${INSTALL_FLAGS:-}; })
  if [ -n "${SERVED_DIST:-}" ]; then
    mkdir -p "$LIVE_DIR/$SERVER/$SERVED_DIST"
    rsync -a --checksum --delete "$2/served_dist/" "$LIVE_DIR/$SERVER/$SERVED_DIST/"
  fi
  if [ -n "$CLIENT" ]; then
    mkdir -p "$LIVE_DIR/$CLIENT/dist"
    rsync -a --checksum --delete "$2/dist/" "$LIVE_DIR/$CLIENT/dist/"
  fi

  echo "== PM2"
  if [ -z "$CLIENT" ]; then :
  elif app_exists "$FRONTEND_APP"; then pm2 restart "$FRONTEND_APP"
  else pm2 serve "$LIVE_DIR/$CLIENT/dist" "$FRONTEND_PORT" --name "$FRONTEND_APP" --spa; fi
  if [ -n "${START_ENV:-}" ]; then   # variables the backend needs at start, e.g. NODE_ENV=production
    if app_exists "$BACKEND_APP"; then env $START_ENV pm2 reload "$BACKEND_APP" --update-env
    else (cd "$LIVE_DIR/$SERVER" && env $START_ENV pm2 start "$START_FILE" --name "$BACKEND_APP"); fi
  elif app_exists "$BACKEND_APP"; then pm2 reload "$BACKEND_APP"
  else (cd "$LIVE_DIR/$SERVER" && pm2 start "$START_FILE" --name "$BACKEND_APP"); fi
  pm2 save
}

case "$MODE" in
deploy)
  SHA="$(git -C "$SOURCE" rev-parse HEAD)"
  if { [ -n "$CLIENT" ] && { [ ! -f "$SOURCE/$CLIENT/dist/index.html" ] || [ ! -s "$SOURCE/$CLIENT/.env" ]; }; } || [ ! -s "$SOURCE/$SERVER/.env" ] ||
     { [ -n "${SERVED_DIST:-}" ] && [ ! -f "$SOURCE/$SERVER/$SERVED_DIST/index.html" ]; }; then
    echo "ERROR: run jenkins/build.sh $ENVIRONMENT first"; exit 2
  fi
  echo "== deploy $RELEASE to $ENVIRONMENT on $(hostname)"

  # `unfinished` means the live copy never passed its check, so the saved one is the better one.
  if [ -f "$RELEASES/unfinished" ]; then
    echo "== the last deploy here did not finish, keeping the older saved release"
  elif { [ -z "$CLIENT" ] || { [ -f "$LIVE_DIR/$CLIENT/dist/index.html" ] && [ -f "$LIVE_DIR/$CLIENT/.env" ]; }; } &&
       [ -f "$LIVE_DIR/$SERVER/.env" ] && git -C "$LIVE_DIR" rev-parse -q --verify HEAD >/dev/null 2>&1 &&
       { [ -z "${SERVED_DIST:-}" ] || [ -f "$LIVE_DIR/$SERVER/$SERVED_DIST/index.html" ]; }; then
    echo "== save the running release for rollback"
    if [ -n "$CLIENT" ]; then
      rsync -a --checksum --delete "$LIVE_DIR/$CLIENT/dist/" "$PREVIOUS/dist/"
      install -m 600 "$LIVE_DIR/$CLIENT/.env" "$PREVIOUS/client.env"
    fi
    install -m 600 "$LIVE_DIR/$SERVER/.env" "$PREVIOUS/server.env"
    [ -z "${SERVED_DIST:-}" ] || rsync -a --checksum --delete "$LIVE_DIR/$SERVER/$SERVED_DIST/" "$PREVIOUS/served_dist/"
    git -C "$LIVE_DIR" rev-parse HEAD > "$PREVIOUS/commit"
  else
    echo "== first deploy on this server, nothing to save"
    rm -f "$PREVIOUS/commit"
  fi
  touch "$RELEASES/unfinished"
  echo "$RELEASE" > "$RELEASES/release"

  NEW="$RELEASES/new"
  mkdir -p "$NEW"
  if [ -n "$CLIENT" ]; then
    rsync -a --checksum --delete "$SOURCE/$CLIENT/dist/" "$NEW/dist/"
    install -m 600 "$SOURCE/$CLIENT/.env" "$NEW/client.env"
  fi
  install -m 600 "$SOURCE/$SERVER/.env" "$NEW/server.env"
  [ -z "${SERVED_DIST:-}" ] || rsync -a --checksum --delete "$SOURCE/$SERVER/$SERVED_DIST/" "$NEW/served_dist/"
  [ -d "$LIVE_DIR/.git" ] || git init -q -b "$BRANCH" "$LIVE_DIR"
  # The build checkout holds only its last commit. --update-shallow lets the live copy take it
  # anyway; the live copy keeps its older commits, so a rollback still works.
  git -C "$LIVE_DIR" fetch -q --no-tags --update-shallow "$SOURCE" HEAD
  put_live "$SHA" "$NEW"
  "$SOURCE/jenkins/health.sh" "$ENVIRONMENT"
  rm -f "$RELEASES/unfinished"
  echo "== $ENVIRONMENT on $(hostname) now runs $RELEASE"
  ;;
rollback)
  if [ "$(cat "$RELEASES/release" 2>/dev/null)" != "$RELEASE" ]; then
    echo "== $RELEASE did not go live on $(hostname), nothing to undo"
    exit 0
  fi
  if [ -f "$PREVIOUS/commit" ]; then
    echo "== undo $RELEASE on $(hostname)"
    put_live "$(cat "$PREVIOUS/commit")" "$PREVIOUS"
    "$SOURCE/jenkins/health.sh" "$ENVIRONMENT"
  else
    echo "== $RELEASE was the first release on $(hostname), stopping it"
    for app in ${FRONTEND_APP:-} "$BACKEND_APP"; do
      if app_exists "$app"; then pm2 delete "$app"; fi
    done
    pm2 save --force
    # so the next deploy does not save it as a good one
    if [ -n "$CLIENT" ]; then rm -f "$LIVE_DIR/$CLIENT/dist/index.html"; else rm -f "$LIVE_DIR/$SERVER/.env"; fi
  fi
  rm -f "$RELEASES/unfinished"
  echo "undone: $RELEASE" > "$RELEASES/release"
  echo "== $RELEASE is undone on $(hostname)"
  ;;
*) echo "unknown mode: $MODE"; exit 2 ;;
esac
