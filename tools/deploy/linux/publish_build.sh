#!/usr/bin/env bash
# Linux counterpart of publish_build.ps1: hashes the built files, writes btd-build.json and creates a
# GitHub Release the server updater installs (docs/auto-update.md). Needs git, gh (gh auth login), python3.
# Usage: publish_build.sh [-f]   env: BTD_REPO_DIR, BTD_MOD_DIR, BTD_REPO (default dorian997/BeforeTheDawn-ReVamped)
# -f skips the "mod.ff older than commit" and "uncommitted changes" checks.
set -euo pipefail
REPO_DIR="${BTD_REPO_DIR:-$HOME/BeforeTheDawn-ReVamped}"
MOD_DIR="${BTD_MOD_DIR:-$REPO_DIR}"
GH_REPO="${BTD_REPO:-dorian997/BeforeTheDawn-ReVamped}"
FILES=(mod.ff common_mp.ff z_btd.iwd z_btd_models.iwd zz_btd_thumbs.iwd)
FORCE=0; [ "${1:-}" = "-f" ] && FORCE=1
commit="$(git -C "$REPO_DIR" rev-parse HEAD)"
git -C "$REPO_DIR" fetch --quiet origin
[ -n "$(git -C "$REPO_DIR" branch -r --contains "$commit")" ] || { echo "Commit $commit is not on GitHub" >&2; exit 1; }
if [ $FORCE = 0 ] && [ -n "$(git -C "$REPO_DIR" status --porcelain --untracked-files=no)" ]; then
  echo "Uncommitted changes to tracked files; build would not match the commit (-f to ignore)." >&2; exit 1; fi
paths=()
for n in "${FILES[@]}"; do
  p="$MOD_DIR/$n"
  if [ ! -f "$p" ]; then [ "$n" = mod.ff ] && { echo "mod.ff not found in $MOD_DIR" >&2; exit 1; }; echo "skipping $n (not found)"; continue; fi
  if [ "$n" = mod.ff ] && [ $FORCE = 0 ] && [ "$(stat -c %Y "$p")" -lt "$(git -C "$REPO_DIR" log -1 --format=%ct "$commit")" ]; then
    echo "mod.ff is older than the commit: rebuild it (-f to ignore)." >&2; exit 1; fi
  paths+=("$p")
done
tag="build-$(date -u +%Y%m%d-%H%M%S)-${commit:0:7}"
mf="$(mktemp -d)/btd-build.json"
python3 -I - "$commit" "$mf" "${paths[@]}" <<'PY'
import hashlib, json, os, sys, time
commit, out, files = sys.argv[1], sys.argv[2], sys.argv[3:]
entries = []
for p in files:
    h = hashlib.sha256(open(p, "rb").read()).hexdigest()
    entries.append({"name": os.path.basename(p), "sha256": h, "size": os.path.getsize(p)})
json.dump({"format": 1, "commit": commit, "built": time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime()), "files": entries},
          open(out, "w"), indent=2)
PY
echo "Publishing $tag (${#paths[@]} files) to $GH_REPO ..."
gh release create "$tag" --repo "$GH_REPO" --title "$tag" --notes "Build of commit $commit. Installed automatically by the server updater." --latest "$mf" "${paths[@]}"
echo "Done: $tag."
