#!/bin/bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CONFIG="${REVERIE_CONFIG:-${PULSEEDGE_CONFIG:-release}}"
APP="$ROOT/build/Reverie.app"

echo "[build] Swift package ($CONFIG)"
swift build -c "$CONFIG" --product PulseEdge
BIN_DIR="$(swift build -c "$CONFIG" --show-bin-path)"
BIN="$BIN_DIR/PulseEdge"

echo "[build] Assemble app bundle"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/Reverie"
cp "$ROOT/Sources/PulseEdge/Resources/Info.plist" "$APP/Contents/Info.plist"
# This Xcode installation does not include the optional offline Metal Toolchain.
# Ship the Metal source and compile it with MTLDevice at startup instead; this
# keeps the build self-contained and uses only Apple's Metal framework.
cp "$ROOT/Sources/PulseEdge/Shaders.metal" "$APP/Contents/Resources/Shaders.metal"
printf 'APPL????' > "$APP/Contents/PkgInfo"
chmod 755 "$APP/Contents/MacOS/Reverie"

echo "[build] Code sign"
SIGN_IDENTITY="${REVERIE_SIGN_IDENTITY:-${PULSEEDGE_SIGN_IDENTITY:-}}"
if [[ -z "$SIGN_IDENTITY" ]]; then
    SIGN_IDENTITY="$(security find-identity -v -p codesigning 2>/dev/null | awk -F'"' '/Apple Development/ { print $2; exit }')"
fi
if [[ -n "$SIGN_IDENTITY" ]]; then
    echo "[build] Signing with: $SIGN_IDENTITY"
    codesign --force --options runtime --timestamp=none \
        --sign "$SIGN_IDENTITY" \
        --entitlements "$ROOT/Sources/PulseEdge/Resources/PulseEdge.entitlements" \
        "$APP"
else
    echo "[build] No Apple Development identity found; using ad-hoc signing"
    codesign --force --sign - \
        --entitlements "$ROOT/Sources/PulseEdge/Resources/PulseEdge.entitlements" \
        "$APP"
fi

codesign --verify --deep --strict --verbose=2 "$APP"
echo "[build] Built: $APP"
