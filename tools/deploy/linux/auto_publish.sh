#!/usr/bin/env bash
# Linux counterpart of auto_publish.ps1: every INTERVAL minutes fetch master; when it has commits that need
# a build, fast-forward the clone, run build_mod_wine.sh and publish_build.sh. Run it as a systemd service
# (btd-auto-publish.service). Env: BTD_REPO_DIR, BTD_MOD_DIR, BTD_BRANCH (master), BTD_INTERVAL_MIN (5),
# BTD_BUILD_COMMAND (default: build_mod_wine.sh next to this file), BTD_STATE_DIR (~/.local/state/btd-publish).
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
REPO="${BTD_REPO_DIR:-$HOME/BeforeTheDawn-ReVamped}"
export BTD_REPO_DIR="$REPO" BTD_MOD_DIR="${BTD_MOD_DIR:-$REPO}"
BRANCH="${BTD_BRANCH:-master}"; EVERY="${BTD_INTERVAL_MIN:-5}"
BUILD="${BTD_BUILD_COMMAND:-$HERE/build_mod_wine.sh}"
STATE="${BTD_STATE_DIR:-$HOME/.local/state/btd-publish}"; mkdir -p "$STATE"
log() { echo "$(date '+%F %T') $*" | tee -a "$STATE/auto_publish.log"; }
# paths whose change needs a new mod.ff / iwd (same list as auto_publish.ps1)
needs_build() { git -C "$REPO" diff --name-only "$1" "$2" | grep -qE '^(sourcecode/|custom_weapons/|custom_bosses/|mod\.csv$|source\.iwd$)'; }
exec 9>"$STATE/lock"; flock -n 9 || { echo "Another auto_publish is running."; exit 0; }
[ -d "$REPO/.git" ] || { echo "$REPO is not a git clone" >&2; exit 1; }
round() {
  git -C "$REPO" fetch --quiet origin "$BRANCH" || return
  local remote published failed failed_at
  remote="$(git -C "$REPO" rev-parse "origin/$BRANCH")"
  published="$(cat "$STATE/published" 2>/dev/null || true)"
  [ "$remote" = "$published" ] && return
  failed="$(cat "$STATE/failed" 2>/dev/null || true)"; failed_at="$(stat -c %Y "$STATE/failed" 2>/dev/null || echo 0)"
  [ "$remote" = "$failed" ] && [ $(( $(date +%s) - failed_at )) -lt 3600 ] && return
  if [ -n "$(git -C "$REPO" status --porcelain --untracked-files=no)" ]; then log "Local changes to tracked files; skipping."; return; fi
  git -C "$REPO" merge --ff-only "origin/$BRANCH" >/dev/null || { log "Fast-forward failed; skipping."; return; }
  if [ -n "$published" ] && git -C "$REPO" cat-file -e "$published^{commit}" 2>/dev/null && ! needs_build "$published" "$remote"; then
    log "Commit ${remote:0:7} needs no build."; echo "$remote" > "$STATE/published"; return; fi
  log "Building ${remote:0:7} ..."
  local started; started="$(mktemp)"; sleep 1
  if BTD_COMMIT="$remote" "$BUILD" >"$STATE/last_build_output.txt" 2>&1 \
     && [ "$BTD_MOD_DIR/mod.ff" -nt "$started" ] && "$HERE/publish_build.sh" >>"$STATE/last_build_output.txt" 2>&1; then
    log "Published ${remote:0:7}."; echo "$remote" > "$STATE/published"; rm -f "$STATE/failed"
  else
    tail -n 15 "$STATE/last_build_output.txt" | sed 's/^/  build: /' | tee -a "$STATE/auto_publish.log"
    log "FAILED for ${remote:0:7}."; echo "$remote" > "$STATE/failed"
  fi
  rm -f "$started"
}
log "Watching $BRANCH of $REPO every $EVERY min."
while true; do round; sleep $(( EVERY * 60 )); done
