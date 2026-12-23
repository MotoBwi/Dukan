#!/usr/bin/env bash
# Run the same steps on server003. Called by Jenkins on server002, over SSH as user jenkins.
#   jenkins/server003.sh deploy   <testing|production> <release>
#   jenkins/server003.sh health   <testing|production> [watch-minutes]
#   jenkins/server003.sh rollback <testing|production> <release>
# deploy sends this exact commit to server003 and builds it there. So server003 needs no
# GitHub access, and it takes its .env files from Env Manager itself.
set -euo pipefail
MODE="${1:?deploy, health or rollback}"; ENVIRONMENT="${2:?testing or production}"; ARG="${3:-0}"
cd "$(dirname "$0")/.."
. jenkins/app.sh
HOST="${SERVER003_HOST:-192.168.8.17}"; PORT="${SERVER003_PORT:-22}"   # 22 inside the network, 2222 is only for outside
SSH="ssh -o BatchMode=yes -o ConnectTimeout=10 -o ServerAliveInterval=15 -o ServerAliveCountMax=8 -p $PORT"
[[ $ARG =~ ^[A-Za-z0-9._-]+$ ]] || { echo "not a plain name: $ARG"; exit 2; }
there() { $SSH "jenkins@$HOST" "$1" </dev/null; }

case "$MODE" in
  deploy)
    SHA="$(git rev-parse HEAD)"
    # Jenkins clones only the last commit, so server003 must accept a push without the history.
    there "mkdir -p '$RELEASES' && git init -q '$BUILD_DIR' && git -C '$BUILD_DIR' config receive.shallowUpdate true"
    GIT_SSH_COMMAND="$SSH" git push -q "ssh://jenkins@$HOST$BUILD_DIR" "$SHA:refs/incoming/$ARG"
    # One lock for build and deploy together, see deploy.sh.
    there "cd '$BUILD_DIR' && DEPLOY_LOCK_HELD=1 flock -o -w 1800 '$RELEASES/lock' bash -ec '
      git -c advice.detachedHead=false checkout -q -f --detach $SHA
      git clean -qfd
      jenkins/build.sh $ENVIRONMENT
      jenkins/deploy.sh deploy $ENVIRONMENT $ARG'" ;;
  health)
    there "'$BUILD_DIR/jenkins/health.sh' $ENVIRONMENT $ARG" ;;
  rollback)
    there "if [ -x '$BUILD_DIR/jenkins/deploy.sh' ]; then '$BUILD_DIR/jenkins/deploy.sh' rollback $ENVIRONMENT $ARG
      else echo '== nothing was deployed on server003'; fi" ;;
  *) echo "unknown mode: $MODE"; exit 2 ;;
esac
