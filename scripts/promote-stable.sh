#!/usr/bin/env bash
# Manual gate: fast-forward `stable` (the branch EasyPanel deploys, with
# autoDeploy on) to `latest`. The push to `stable` triggers the production
# rebuild.
#
#   PROMOTE=yes scripts/promote-stable.sh v1.0.3
#
# The tag argument must match the HERMES_REF currently pinned in `latest`, so
# you promote exactly the release you reviewed.
set -euo pipefail

REPO_DIR=${REPO_DIR:-/root/hermes-ops}
API=${API:-https://api.github.com}
tag_arg=${1:-}
log() { printf '[%s] %s\n' "$(date -Is)" "$*"; }

gh_get() {
  if [ -n "${GITHUB_TOKEN:-}" ]; then
    curl -fsSL -H "Accept: application/vnd.github+json" \
      -H "Authorization: Bearer ${GITHUB_TOKEN}" "$1"
  else
    curl -fsSL -H "Accept: application/vnd.github+json" "$1"
  fi
}

[ "${PROMOTE:-}" = yes ] || { echo "refusing: set PROMOTE=yes to confirm" >&2; exit 2; }
[ -n "$tag_arg" ] || { echo "usage: PROMOTE=yes $0 <tag>" >&2; exit 2; }

cd "$REPO_DIR"
git fetch --no-tags --prune origin
git checkout -q -B latest origin/latest

tag=$(sed -n 's/^ARG HERMES_REF=//p' Dockerfile)
[ "$tag" = "$tag_arg" ] || { log "ERROR: latest pins ${tag}, not ${tag_arg}"; exit 1; }

stable_ok=$(gh_get "$API/repos/NousResearch/hermes-agent/releases/tags/${tag}" \
  | python3 -c 'import json,sys; d=json.load(sys.stdin); print("yes" if d.get("published_at") and not d.get("prerelease") and not d.get("draft") else "no")')
[ "$stable_ok" = yes ] || { log "ERROR: ${tag} is not a published stable release"; exit 1; }

old=$(git rev-parse origin/stable)
new=$(git rev-parse HEAD)
if [ "$old" = "$new" ]; then
  log "stable already at ${new:0:8}; nothing to promote"; exit 0
fi
git push -q --force-with-lease="stable:${old}" origin "HEAD:stable"
log "stable: ${old:0:8} -> ${new:0:8} (HERMES_REF=${tag}) — EasyPanel will rebuild"
