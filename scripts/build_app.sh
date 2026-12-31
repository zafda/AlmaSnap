#!/bin/bash
# Build AlmaSnap and package into dist/AlmaSnap.app.
# Uses a stable local signing certificate if available (so macOS TCC permissions survive rebuilds),
# otherwise falls back to ad-hoc signing (`-`).
set -euo pipefail
cd "$(dirname "$0")/.."

echo "==> swift build -c release"
swift build -c release

BIN="$(swift build -c release --show-bin-path)/AlmaSnap"
APP="dist/AlmaSnap.app"
echo "==> packaging $APP"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/AlmaSnap"
cp Resources/Info.plist "$APP/Contents/Info.plist"
if [ -d Resources/AppIcon.iconset ]; then
    iconutil -c icns Resources/AppIcon.iconset -o "$APP/Contents/Resources/AppIcon.icns"
elif [ -f Resources/AppIcon.icns ]; then
    cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
fi

SIGN_ID="${ALMASNAP_SIGN_IDENTITY:-}"
if [ -z "$SIGN_ID" ]; then
    ALL_IDENTITIES="$(security find-identity -p codesigning 2>/dev/null || true)"
    VALID_IDENTITIES="$(security find-identity -v -p codesigning 2>/dev/null || true)"
    if echo "$ALL_IDENTITIES" | grep -q '"AlmaSnap Dev"'; then
        SIGN_ID="AlmaSnap Dev"
    elif echo "$VALID_IDENTITIES" | grep -q '"Apple Development:'; then
        SIGN_ID="$(echo "$VALID_IDENTITIES" | sed -n 's/.*"\(Apple Development:[^"]*\)".*/\1/p' | head -1)"
    fi
fi

if [ -n "$SIGN_ID" ]; then
    echo "==> codesign with certificate: $SIGN_ID"
    codesign --force --deep --sign "$SIGN_ID" "$APP"
else
    echo "==> ad-hoc codesign (no local code-signing cert found; TCC permissions must be re-granted after rebuild)"
    echo "    Run ./scripts/setup_dev_signing.sh once to create the stable \"AlmaSnap Dev\" identity."
    codesign --force --deep --sign - "$APP"
fi

codesign -dv "$APP" 2>&1 | sed -n '1,3p'
echo "==> done: $(pwd)/$APP"
