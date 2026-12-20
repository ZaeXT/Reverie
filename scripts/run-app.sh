#!/bin/bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP="$ROOT/build/Reverie.app"

if [[ ! -x "$APP/Contents/MacOS/Reverie" ]]; then
    "$ROOT/scripts/build-app.sh"
fi

# LaunchServices is the default launch path so TCC sees a stable app identity
# (bundle identifier + Apple Development signing certificate). Set
# REVERIE_DIRECT=1 for stdout/stderr debugging from a terminal (legacy
# PULSEEDGE_DIRECT is still accepted).
if [[ "${REVERIE_DIRECT:-${PULSEEDGE_DIRECT:-0}}" == "1" ]]; then
    exec "$APP/Contents/MacOS/Reverie" "$@"
fi

exec open -n -g -W "$APP" --args "$@"
