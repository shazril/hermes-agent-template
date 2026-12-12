#!/usr/bin/env bash
# Rebuild the fork's `latest` branch as:
#   upstream template main  +  this fork's compatibility commits
#   + ARG HERMES_REF=<newest stable NousResearch/hermes-agent release>
#
# Safe to run repeatedly (idempotent). The push to `latest` does NOT deploy:
# EasyPanel builds `stable`, which only moves via scripts/promote-stable.sh.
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
git checkout -q -B latest origin/latest

before=$(git rev-parse HEAD)
# A rebase conflict means the fork commits no longer apply to upstream main.
# Fail loudly instead of pushing a template that silently drops them.
git rebase upstream/main

current=$(sed -n 's/^ARG HERMES_REF=//p' Dockerfile)
if [ "$current" != "$tag" ]; then
  sed -i "s|^ARG HERMES_REF=.*|ARG HERMES_REF=${tag}|" Dockerfile
  if git log -1 --pretty=%s | grep -q '^chore(release): pin HERMES_REF='; then
    git commit -q -a --amend -m "chore(release): pin HERMES_REF=${tag}"
  else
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
