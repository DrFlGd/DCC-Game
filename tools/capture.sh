#!/usr/bin/env bash
# Captures 1280x720 screenshots (the 640x360 canvas at 2x) of key moments for
# one seed, for agents and pull requests (before/after shots). Runs the real
# game under Xvfb with Godot's OpenGL renderer (llvmpipe is enough; no GPU).
#
# Usage (from anywhere):
#   tools/capture.sh [--seed N] [--out DIR] [--set moments|readme|screens|rooms|show|builds|bosses|cat] [--room KIND]
#                    [--clip-frames N] [--web]
#
#   --seed N         run seed (default 5150)
#   --out DIR        output folder (default captures/seed-<N>/ in the repository;
#                    captures/ is git-ignored)
#   --set NAME       moments (default): 01-title, 02-first-room, 03-combat,
#                    04-pause, 05-level-up; readme: the five README shots;
#                    screens: every menu and overlay, plus 150 % text;
#                    rooms: one shot per PR 4 room kind and feature;
#                    show: the PR 5 show layer (ratings, drops, challenge, clock)
#                    builds: the PR 6 build layer (slot column, level-up
#                    cards, synergy banner, perk fight, inventory, pickup card,
#                    controls)
#                    bosses: the PR 7 boss fights (intro cards, phase 1 and
#                    final phase per boss, a phase roar, boss down), three
#                    elites and a mini-boss
#                    cat: the royal cat perched on the crawler, and a fight
#                    with one of her magic missiles in flight
#   --room KIND      with --set rooms: only challenge, shrine, trap, elite,
#                    secret, explosive, reward or waves
#   --clip-frames N  also save N frames of the fight (every second frame) to
#                    DIR/clip/ and, when ffmpeg is installed, DIR/combat.mp4
#   --web            also boot the browser build in headless Chromium and save
#                    web-01..04 shots (needs builds/web/, see game/README.md)
#
# Env: GODOT=/path/to/godot (default: godot on PATH)
#      CAPTURE_TIMEOUT=seconds (default 180)
# Each capture uses a fresh, temporary user:// folder (XDG_DATA_HOME), so saved
# settings, the profile and old telemetry never change the shots.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
GODOT="${GODOT:-godot}"
TIMEOUT="${CAPTURE_TIMEOUT:-180}"
SEED=5150
OUT=""
SET=moments
CLIP=0
ROOM=""
WEB=0

usage() { sed -n '2,32p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; }
while [ $# -gt 0 ]; do
    case "$1" in
        --seed) SEED="${2:?--seed needs a value}"; shift 2 ;;
        --out) OUT="${2:?--out needs a value}"; shift 2 ;;
        --set) SET="${2:?--set needs a value}"; shift 2 ;;
        --clip-frames) CLIP="${2:?--clip-frames needs a value}"; shift 2 ;;
        --room) ROOM="${2:?--room needs a value}"; shift 2 ;;
        --web) WEB=1; shift ;;
        -h|--help) usage; exit 0 ;;
        *) echo "capture.sh: unknown argument '$1' (see --help)" >&2; exit 2 ;;
    esac
done
case "$SEED" in ''|*[!0-9]*) echo "capture.sh: --seed must be a whole number" >&2; exit 2 ;; esac
case "$CLIP" in ''|*[!0-9]*) echo "capture.sh: --clip-frames must be a whole number" >&2; exit 2 ;; esac
[ -n "$OUT" ] || OUT="$ROOT/captures/seed-$SEED"
mkdir -p "$OUT"
OUT="$(cd "$OUT" && pwd)"

if ! command -v "$GODOT" >/dev/null 2>&1; then
    echo "capture.sh: Godot binary '$GODOT' not found (set GODOT=...)" >&2
    exit 2
fi
RUNNER=()
if [ -z "${DISPLAY:-}" ]; then
    if ! command -v xvfb-run >/dev/null 2>&1; then
        echo "capture.sh: no DISPLAY and no xvfb-run; install Xvfb (apt install xvfb)" >&2
        exit 2
    fi
    RUNNER=(xvfb-run -a -s "-screen 0 1280x720x24")
fi

USER_HOME="$(mktemp -d "${TMPDIR:-/tmp}/dcc-capture.XXXXXX")"
LOG="$USER_HOME/capture.log"
cleanup() { rm -rf "$USER_HOME"; }
trap cleanup EXIT

# The game reads JSON from res://, so the import cache must exist.
if [ ! -d "$ROOT/game/.godot/imported" ]; then
    echo "capture.sh: importing the project first (no game/.godot yet)"
    timeout "$TIMEOUT" "$GODOT" --headless --path "$ROOT/game" --editor --quit >/dev/null 2>&1 || true
fi

rm -rf "$OUT/clip"
echo "capture.sh: seed $SEED, set $SET -> $OUT"
set +e
XDG_DATA_HOME="$USER_HOME/data" timeout "$TIMEOUT" "${RUNNER[@]}" "$GODOT" --path "$ROOT/game" \
    --rendering-driver opengl3 --audio-driver Dummy \
    --script "$ROOT/tools/screenshot.gd" -- \
    --seed "$SEED" --out "$OUT" --set "$SET" --clip-frames "$CLIP" ${ROOM:+--room "$ROOM"} >"$LOG" 2>&1
code=$?
set -e
grep -E '^(screenshot|CAPTURE)' "$LOG" || true
if [ "$code" -ne 0 ] || ! grep -q '^CAPTURE OK' "$LOG" || grep -q 'SCRIPT ERROR' "$LOG"; then
    echo "capture.sh: FAILED (exit $code). Last 40 lines of the log:" >&2
    tail -n 40 "$LOG" | sed 's/^/  | /' >&2
    exit 1
fi

if [ "$CLIP" -gt 0 ]; then
    if command -v ffmpeg >/dev/null 2>&1; then
        # Frames were taken every second frame of a ~60 fps game: play at 30 fps.
        ffmpeg -loglevel error -y -framerate 30 -i "$OUT/clip/frame-%04d.png" \
            -c:v libx264 -pix_fmt yuv420p -crf 20 "$OUT/combat.mp4"
        echo "capture.sh: clip -> $OUT/combat.mp4"
    else
        echo "capture.sh: ffmpeg not found; the clip frames are in $OUT/clip/"
    fi
fi

if [ "$WEB" = 1 ]; then
    if [ ! -f "$ROOT/builds/web/index.html" ]; then
        echo "capture.sh: --web needs builds/web/index.html; export it first:" >&2
        echo "  godot --headless --path game --export-release \"Web\" ../builds/web/index.html" >&2
        exit 1
    fi
    node "$ROOT/tools/web_capture.js" --serve "$ROOT/builds/web" --seed "$SEED" --out "$OUT"
fi
echo "capture.sh: done; PNGs in $OUT"
