#!/bin/bash
set -euo pipefail

# Live controlled-canvas captures for all four 1.2.0 presets. The quantitative
# 4-preset × 3-pulse matrix and debug dumps are produced headlessly by:
#   PULSEEDGE_DIRECT=1 ./scripts/run-app.sh --stage 6 --fx-preset-self-test \
#     --report ... --debug-dump-dir ...
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
OUT="${1:-$ROOT/docs/quality/presets-live}"
PULSE="${2:-0.5}"
mkdir -p "$OUT"

for preset in balanced dark-neon light-adaptive immersive; do
    echo "[preset] $preset @ pulse=$PULSE"
    rm -f "$OUT/$preset.log" "$OUT/$preset.json" "$OUT/$preset.png"
    (PULSEEDGE_DIRECT=1 "$ROOT/scripts/run-app.sh" --stage 6 --duration 6 \
        --preset "$preset" --demo-canvas-static --pulse-override "$PULSE" \
        --exclude-audio-app com.apple.Music \
        --report "$OUT/$preset.json" --log "$OUT/$preset.log" >/dev/null 2>&1) &
    pid=$!
    for _ in $(seq 1 500); do
        grep -q 'Capture ready' "$OUT/$preset.log" 2>/dev/null && break
        sleep 0.02
    done
    sleep 2.0
    screencapture -x "$OUT/$preset.png"
    wait "$pid"
done

echo "[preset] Captures in $OUT"
