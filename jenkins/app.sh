# What is special about Dukan. The other scripts in this folder are the same for every app.
# Read by the other scripts after they set ENVIRONMENT. Only `main` deploys (production).
GITHUB_REPO=MotoBwi/Dukan
CLIENT=frontend
SERVER=.                              # the Express API lives at the repo root (package.json, src/)
START_FILE=src/server.js
KEEP=uploads/                         # the app writes no files today; the name is kept free for later
# /health answers {"success":true,"data":{"status":"ok"}}. It does not check the database
# (Dukan has no such route yet).
HEALTH_PATH=/health HEALTH_TEXT='"status":"ok"'
DB_CHECK_PATH=
WEB_ROOT="${WEB_ROOT:-/home/qeduin/public_html}"

case "$ENVIRONMENT" in
  production)
    BRANCH=main
    LIVE_DIR=$WEB_ROOT/dukan/Dukan
    FRONTEND_ENV=dukan-frontend.env BACKEND_ENV=dukan-backend.env
    FRONTEND_APP=dukan-frontend BACKEND_APP=dukan-backend
    FRONTEND_PORT=4012
    SITE=https://dukan.education1.uk ;;
  testing) ;;                         # no testing site: LIVE_DIR stays unset, so a deploy stops at once
  *) echo "unknown environment: $ENVIRONMENT" >&2; exit 2 ;;
esac

RELEASES="${RELEASES_ROOT:-/var/lib/jenkins/releases}/dukan-$ENVIRONMENT"     # rollback copy and lock
BUILD_DIR="${BUILD_ROOT:-/var/lib/jenkins/builds}/dukan-$ENVIRONMENT"   # build folder on server003
