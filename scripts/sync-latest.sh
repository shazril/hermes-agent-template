#!/usr/bin/env bash
# Rebuild the fork's `latest` branch as:
#   upstream template main  +  this fork's compatibility commits
#   + ARG HERMES_REF=<newest stable NousResearch/hermes-agent release>
#
# Safe to run repeatedly (idempotent). The push to `latest` does NOT deploy
# because EasyPanel has autoDeploy=false; the Deploy button builds `latest`.
set -euo pipefail

REPO_DIR=${REPO_DIR:-/root/hermes-ops}
FORK_SLUG=${FORK_SLUG:-shazril/hermes-agent-template}
UPSTREAM_URL=${UPSTREAM_URL:-https://github.com/praveen-ks-2001/hermes-agent-template.git}
API=${API:-https://api.github.com}
log() { printf '[%s] %s\n' "$(date -Is)" "$*"; }

cd "$REPO_DIR"

gh_get() {
  if [ -n "${GITHUB_TOKEN:-}" ]; then
    curl -fsSL -H "Accept: application/vnd.github+json" \
      -H "Authorization: Bearer ${GITHUB_TOKEN}" "$1"
  else
    curl -fsSL -H "Accept: application/vnd.github+json" "$1"
  fi
}

tag=$(gh_get "$API/repos/NousResearch/hermes-agent/releases/latest" \
      | python3 -c 'import json,sys; print(json.load(sys.stdin)["tag_name"])')
if ! [[ $tag =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
  log "ERROR: unexpected upstream tag '$tag' (want stable vX.Y.Z)"; exit 1
fi

git fetch --no-tags --prune origin
git fetch --no-tags upstream main
git checkout -q -f -B latest origin/latest

before=$(git rev-parse HEAD)
# A stale rebase left by an earlier conflict would make every future run fail
# with "already a rebase-merge directory". Discard it before starting fresh.
rm -rf .git/rebase-merge .git/rebase-apply
# A rebase conflict means the fork commits no longer apply to upstream main.
# Abort so the clone stays usable (and the next run can retry), and fail loudly
# instead of pushing a template that silently drops them.
if ! git rebase upstream/main; then
  git rebase --abort >/dev/null 2>&1 || true
  log "ERROR: fork commits no longer rebase onto upstream/main; aborting"
  exit 1
fi

# Re-create the pin commit only when the Dockerfile pin is stale. Unconditionally
# resetting and re-committing an already-correct pin changes its hash every run
# (new commit timestamp), which pushes every timer tick and redeploys EasyPanel.
current_pin=$(sed -n 's/^ARG HERMES_REF=//p' Dockerfile)
if [ "$current_pin" != "$tag" ]; then
  if git log -1 --pretty=%s | grep -q '^chore(release): pin HERMES_REF='; then
    git reset -q --hard HEAD^
  fi
  sed -i "s|^ARG HERMES_REF=.*|ARG HERMES_REF=${tag}|" Dockerfile
  if ! git diff --quiet -- Dockerfile; then
    git commit -q -am "chore(release): pin HERMES_REF=${tag}"
  fi
fi

after=$(git rev-parse HEAD)
if [ "$before" = "$after" ]; then
  log "latest already pins ${tag} at ${after:0:8}; nothing to push"
  exit 0
fi

git push -q --force-with-lease origin latest
log "latest: ${before:0:8} -> ${after:0:8} (HERMES_REF=${tag})"
