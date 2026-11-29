#!/usr/bin/env bash
# Runs the balance probes of docs/design/BALANCE.md with tools/room_pace.gd and
# writes one text log and one JSON file per probe into OUT (default
# captures/balance). Probes run JOBS at a time (default: the CPU count).
#   tools/balance_sweep.sh [--out DIR] [--seeds N] [--quick]
# --quick runs 4 seeds and skips the slow passive and random-perk runs.
# Env: GODOT=/path/to/godot
set -uo pipefail

GODOT="${GODOT:-godot}"
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
OUT="$ROOT/captures/balance"
SEEDS=12
QUICK=0
while [ $# -gt 0 ]; do
    case "$1" in
        --out) OUT="$2"; shift 2 ;;
        --seeds) SEEDS="$2"; shift 2 ;;
        --quick) QUICK=1; SEEDS=4; shift ;;
        -h|--help) sed -n '2,7p' "${BASH_SOURCE[0]}"; exit 0 ;;
        *) echo "balance_sweep.sh: unknown argument '$1'" >&2; exit 2 ;;
    esac
done
mkdir -p "$OUT"
OUT="$(cd "$OUT" && pwd)"
JOBS="${JOBS:-$(nproc 2>/dev/null || echo 2)}"

# name | room_pace.gd arguments
PROBES=(
    "run-competent|--run --profile competent --perks greedy"
    "run-average|--run --profile average --perks greedy"
    "run-competent-nododge|--run --profile competent --perks greedy --no-dodge"
    "floors-competent|--floors --profile competent --perks greedy"
    "floors-average|--floors --profile average --perks greedy"
    "rooms-competent|--kind normal --profile competent --perks greedy"
    "rooms-average|--kind normal --profile average --perks greedy"
    "boss-none|--kind boss --profile competent --perks none"
    "boss-greedy|--kind boss --profile competent --perks greedy"
    "boss-nododge|--kind boss --profile competent --perks none --no-dodge"
    "boss-average|--kind boss --profile average --perks greedy"
)
if [ "$QUICK" = 0 ]; then
    PROBES+=(
        "run-passive|--run --profile passive --perks greedy"
        "run-competent-random|--run --profile competent --perks random"
        "floors-passive|--floors --profile passive --perks greedy"
    )
fi

run_probe() {
    local name="${1%%|*}" args="${1#*|}"
    # shellcheck disable=SC2086
    "$GODOT" --headless --path "$ROOT/game" --script ../tools/room_pace.gd -- --seeds "$SEEDS" $args \
        --json "$OUT/$name.json" 2>&1 | grep -vE "^(Floor|Room) |ObjectDB|resources still|at: (cleanup|clear)" \
        > "$OUT/$name.txt"
    echo "done: $name"
}

running=0
for probe in "${PROBES[@]}"; do
    run_probe "$probe" &
    running=$((running + 1))
    if [ "$running" -ge "$JOBS" ]; then
        wait -n
        running=$((running - 1))
    fi
done
wait
echo "logs and JSON in $OUT"
