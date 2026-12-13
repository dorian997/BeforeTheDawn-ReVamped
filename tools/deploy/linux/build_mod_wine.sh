#!/usr/bin/env bash
# Linux/Wine counterpart of tools/deploy/windows/build_mod.ps1: puts the GSC scripts of the repository
# into z_btd.iwd, runs the CoD4 Mod Tools linker (linker_pc.exe) under Wine to make a NEW mod.ff and
# leaves both in BTD_MOD_DIR. NOT tested on a real VPS: needs a copy of the game + Mod Tools (see docs/auto-update.md).
#
# Environment (auto_publish.sh sets the first two):
#   BTD_REPO_DIR   git clone of the repository                    (default: $HOME/BeforeTheDawn-ReVamped)
#   BTD_MOD_DIR    folder with z_btd.iwd and where mod.ff is written (default: BTD_REPO_DIR)
#   BTD_GAME_DIR   CoD4 install with bin/linker_pc.exe, zone_source/mod.csv (default: $HOME/cod4)
#   WINEPREFIX     (default: $HOME/.wine-btd)   WINEARCH is forced to win32
#   LINKER_TIMEOUT_MIN (default 20)
# Exit 0 = ok, 1 = failed (message on stderr).
set -euo pipefail
REPO="${BTD_REPO_DIR:-$HOME/BeforeTheDawn-ReVamped}"
MODD="${BTD_MOD_DIR:-$REPO}"
GAME="${BTD_GAME_DIR:-$HOME/cod4}"
export WINEPREFIX="${WINEPREFIX:-$HOME/.wine-btd}" WINEARCH=win32 WINEDEBUG=-all
export DISPLAY="${DISPLAY:-}"
TIMEOUT="${LINKER_TIMEOUT_MIN:-20}"
fail() { echo "build_mod_wine: $*" >&2; exit 1; }

command -v wine >/dev/null || fail "wine not installed"
[ -d "$REPO/sourcecode" ] || fail "not found: $REPO/sourcecode"
[ -f "$MODD/z_btd.iwd" ] || fail "not found: $MODD/z_btd.iwd"
[ -f "$GAME/bin/linker_pc.exe" ] || fail "not found: $GAME/bin/linker_pc.exe"
[ -f "$GAME/zone_source/mod.csv" ] || fail "not found: $GAME/zone_source/mod.csv"

# 1. scripts into z_btd.iwd (an iwd is a zip); work on a copy and swap it in when complete
python3 -I - "$REPO/sourcecode" "$MODD/z_btd.iwd" <<'PY'
import os, shutil, sys, zipfile
src, iwd = sys.argv[1], sys.argv[2]
tmp = iwd + ".building"
new = {}
for root, _, files in os.walk(src):
    for f in files:
        if f.endswith(".gsc"):
            p = os.path.join(root, f)
            new[os.path.relpath(p, src).replace(os.sep, "/")] = open(p, "rb").read()
changed = 0
with zipfile.ZipFile(iwd) as zin, zipfile.ZipFile(tmp, "w", zipfile.ZIP_DEFLATED) as zout:
    for item in zin.infolist():
        if item.filename in new:
            data = new.pop(item.filename)
            if data != zin.read(item.filename):
                changed += 1
            zout.writestr(item.filename, data)
        else:
            zout.writestr(item, zin.read(item.filename))
    for name, data in new.items():
        zout.writestr(name, data)
        changed += 1
os.replace(tmp, iwd)
print("z_btd.iwd: %d script(s) updated." % changed)
PY

# 2. linker (from <game>/bin, stdin closed so it never waits for a key)
[ -d "$WINEPREFIX" ] || wine wineboot --init >/dev/null 2>&1 || true
ZONE="$GAME/zone/english/mod.ff"
STAMP="$(mktemp)"; LOG="$(mktemp)"
trap 'rm -f "$STAMP" "$LOG"' EXIT
sleep 1
cd "$GAME/bin"
if command -v xvfb-run >/dev/null && [ -z "$DISPLAY" ]; then RUN=(xvfb-run -a wine); else RUN=(wine); fi
timeout "${TIMEOUT}m" "${RUN[@]}" linker_pc.exe -language english -compress -cleanup mod </dev/null >"$LOG" 2>&1 || true
tail -n 1 "$LOG" || true
# the linker prints many harmless "ERROR: failed loading ..." lines; only a missing/old mod.ff is a failure
[ -f "$ZONE" ] && [ "$ZONE" -nt "$STAMP" ] || { tail -n 30 "$LOG" >&2; fail "linker did not write a new $ZONE"; }

# 3. result into MODD
cp -f "$ZONE" "$MODD/mod.ff"
echo "mod.ff ready: $(stat -c %s "$MODD/mod.ff") bytes in $MODD"
