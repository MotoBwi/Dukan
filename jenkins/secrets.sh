#!/usr/bin/env bash
# Look for passwords, keys and tokens in the committed files, comments included.
#   jenkins/secrets.sh
# Exit 0 = nothing found. Anything else stops the build, also when the scan itself cannot run.
# Values are never printed, only the rule, file and line. The rules are in gitleaks.toml.
# Needs Docker, on server002 only.
set -euo pipefail
cd "$(dirname "$0")/.."
IMAGE=zricethezav/gitleaks:v8.24.3
FILES="$(mktemp -d)"
trap 'rm -r "$FILES"' EXIT
chmod 755 "$FILES"

# Only what is committed: no .env files, packages or build output.
git archive HEAD | tar -x -C "$FILES"
cp jenkins/gitleaks.toml "$FILES/.scan-rules.toml"

if docker run --rm --network none --user "$(id -u):$(id -g)" -v "$FILES:/code:ro" -w /code "$IMAGE" \
  dir . --config .scan-rules.toml --redact=100 --no-banner --verbose; then
  echo "== no credentials found"
else
  echo "ERROR: credential found, or the scan could not run (see above)."
  echo "Move the value to Env Manager and change it, because it stays in the git history."
  echo "False alarm: put gitleaks:allow in a comment on that line."
  exit 1
fi
