#!/usr/bin/env bash
# Report Jenkins results to GitHub. Needs GH_TOKEN (Jenkins credential `github-status-token`).
#   jenkins/github.sh commit-status <sha> <pending|success|failure|error> <context> <description>
#   jenkins/github.sh deploy-create <environment> <sha>         -> prints the deployment id
#   jenkins/github.sh deploy-status <id> <in_progress|success|failure> <environment>
# The commit-status contexts ("Jenkins / Build", "Jenkins / Deployment") must stay exactly as
# typed in the GitHub branch ruleset. GitHub trouble never fails a build: it only warns.
set -uo pipefail
ENVIRONMENT=testing; . "$(dirname "$0")/app.sh"   # for GITHUB_REPO
API="${GITHUB_API:-https://api.github.com}/repos/$GITHUB_REPO"
OUT="$(mktemp)"
trap 'rm -f "$OUT"' EXIT

warn() { echo "WARNING: GitHub report skipped: $*" >&2; exit 0; }
[ -n "${GH_TOKEN:-}" ] || warn "GH_TOKEN is not set"

post() {  # post <path> <json> -> HTTP code (000 when GitHub cannot be reached), body in $OUT
  curl -sS --connect-timeout 10 --max-time 30 -o "$OUT" -w '%{http_code}' -X POST \
    -H "Authorization: Bearer $GH_TOKEN" -H "Accept: application/vnd.github+json" \
    -H "X-GitHub-Api-Version: 2022-11-28" "$API/$1" --data-binary "$2"
}

case "${1:-}" in
  commit-status)
    SHA="${2:?sha}"; STATE="${3:?state}"; CONTEXT="${4:?context}"; DESC="${5:-}"
    BODY="$(jq -n --arg s "$STATE" --arg c "$CONTEXT" --arg d "$DESC" --arg u "${BUILD_URL:-}" \
      '{state: $s, context: $c, description: ($d[:140]), target_url: $u}')"
    CODE="$(post "statuses/$SHA" "$BODY")"
    [ "$CODE" = 201 ] || warn "commit status returned HTTP $CODE: $(head -c 300 "$OUT")"
    echo "GitHub status [$CONTEXT] $STATE"
    ;;
  deploy-create)
    ENVIRONMENT="${2:?environment}"; SHA="${3:?sha}"
    BODY="$(jq -n --arg ref "$SHA" --arg env "$ENVIRONMENT" \
      --arg d "Jenkins build ${BUILD_NUMBER:-?} " \
      '{ref: $ref, environment: $env, description: $d, auto_merge: false, required_contexts: [],
        production_environment: ($env == "production"), transient_environment: false}')"
    CODE="$(post deployments "$BODY")"
    [ "$CODE" = 201 ] || warn "deployment returned HTTP $CODE: $(head -c 300 "$OUT")"
    jq -r '.id // empty' "$OUT"
    ;;
  deploy-status)
    ID="${2:-}"; STATE="${3:?state}"; ENVIRONMENT="${4:?environment}"
    [ -n "$ID" ] || warn "no deployment id"
    . "$(dirname "$0")/app.sh"   # for SITE of this environment
    URL="$SITE"
    BODY="$(jq -n --arg s "$STATE" --arg env "$ENVIRONMENT" --arg log "${BUILD_URL:-}" \
      --arg d "Deployment $STATE" --arg url "$URL" \
      '{state: $s, environment: $env, description: $d, log_url: $log}
        + (if $s == "success" and $url != "" then {environment_url: $url} else {} end)')"
    CODE="$(post "deployments/$ID/statuses" "$BODY")"
    [ "$CODE" = 201 ] || warn "deployment status returned HTTP $CODE: $(head -c 300 "$OUT")"
    echo "GitHub deployment $ID ($ENVIRONMENT): $STATE"
    ;;
  *) echo "usage: see the top of $0" >&2; exit 2 ;;
esac
