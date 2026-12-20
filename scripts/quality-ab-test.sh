#!/bin/bash
set -euo pipefail

# Live Effect OFF / Effect ON quality regression using the controlled canvas:
#   1) OFF vs ON at pulse=0 (pure-beat, ambient off): must be transparent within
#      one 8-bit rounding step.
#   2) OFF vs ON at pulse=1: luma must not drop, edges must keep >=98% Scharr
#      energy, and only a modest fraction of pixels should change.
# Motion tests (scroll/move/switch) and per-module A/B are covered headlessly by
# `--fx-quality-self-test`.

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP="$ROOT/build/PulseEdge.app"
OUT="${1:-$ROOT/docs/quality/ab}"
mkdir -p "$OUT"

if [[ ! -x "$APP/Contents/MacOS/PulseEdge" ]]; then
    "$ROOT/scripts/build-app.sh"
fi

run_capture() {
    local marker="$1"; shift
    local screenshot="$1"; shift
    local log="$1"; shift
    local wait_seconds="$1"; shift
    rm -f "$log" "$screenshot"
    (PULSEEDGE_DIRECT=1 "$ROOT/scripts/run-app.sh" "$@" --log "$log" >/dev/null 2>&1) &
    local pid=$!
    for _ in $(seq 1 600); do
        grep -q "$marker" "$log" 2>/dev/null && break
        sleep 0.02
    done
    sleep "$wait_seconds"
    screencapture -x "$screenshot"
    wait "$pid"
}

echo "[ab] Effect OFF baseline"
run_capture "Demo canvas shown" "$OUT/off.png" "$OUT/off.log" 2.5 \
    --effects-off --demo-canvas-static --duration 6

echo "[ab] Effect ON, pulse=0 (ambient off)"
run_capture "Capture ready" "$OUT/on-zero.png" "$OUT/on-zero.log" 2.5 \
    --stage 6 --duration 7 --preset balanced --ignore-user-settings --demo-canvas-static --pulse-override 0 \
    --exclude-audio-app com.apple.Music --report "$OUT/on-zero.json"

echo "[ab] Effect ON, pulse=1"
run_capture "Capture ready" "$OUT/on-pulse.png" "$OUT/on-pulse.log" 2.5 \
    --stage 6 --duration 7 --preset balanced --ignore-user-settings --demo-canvas-static --pulse-override 1 \
    --exclude-audio-app com.apple.Music --report "$OUT/on-pulse.json"

echo "[ab] GPU quality, module A/B, motion tests"
PULSEEDGE_DIRECT=1 "$ROOT/scripts/run-app.sh" --stage 6 --fx-quality-self-test \
    --report "$OUT/fx-quality-selftest.json" --log "$OUT/fx-quality-selftest.log" >/dev/null 2>&1

echo "[ab] Compile image comparator"
COMPARE="$OUT/image-quality-compare"
swiftc -O "$ROOT/scripts/image-quality-compare.swift" -o "$COMPARE"

echo "[ab] Compare OFF vs ON (zero pulse)"
"$COMPARE" \
    "$OUT/off.png" "$OUT/on-zero.png" zero "$OUT/zero-pulse-comparison.json"

echo "[ab] Compare OFF vs ON (pulse 1)"
"$COMPARE" \
    "$OUT/off.png" "$OUT/on-pulse.png" pulse "$OUT/pulse-comparison.json"

echo "[ab] Outputs in $OUT"
