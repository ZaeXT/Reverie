#!/bin/bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP="$ROOT/build/PulseEdge.app"

if [[ ! -x "$APP/Contents/MacOS/PulseEdge" ]]; then
    "$ROOT/scripts/build-app.sh"
fi

# LaunchServices is the default launch path so TCC sees a stable app identity
# (bundle identifier + Apple Development signing certificate). Set
# PULSEEDGE_DIRECT=1 for stdout/stderr debugging from a terminal.
if [[ "${PULSEEDGE_DIRECT:-0}" == "1" ]]; then
    exec "$APP/Contents/MacOS/PulseEdge" "$@"
fi

exec open -n -g -W "$APP" --args "$@"

