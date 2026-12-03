#!/usr/bin/env bash
# Builds ScreenshotApp with SwiftPM and wraps the binary in a signed .app bundle.
#
#   ./scripts/build.sh                 # release build, ad-hoc signed
#   CONFIG=debug ./scripts/build.sh    # debug build
#   SIGN_IDENTITY="ScreenshotApp Dev" ./scripts/build.sh   # sign with a self-signed cert
#                                       (keeps the Screen Recording grant across rebuilds)
set -euo pipefail

cd "$(dirname "$0")/.."
ROOT="$(pwd)"
CONFIG="${CONFIG:-release}"
SIGN_IDENTITY="${SIGN_IDENTITY:--}"   # "-" = ad-hoc
APP_NAME="ScreenshotApp"
APP="$ROOT/build/$APP_NAME.app"

echo "==> swift build -c $CONFIG"
swift build -c "$CONFIG"
BIN_DIR="$(swift build -c "$CONFIG" --show-bin-path)"

echo "==> Assembling $APP"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN_DIR/$APP_NAME" "$APP/Contents/MacOS/$APP_NAME"
cp "$ROOT/Support/Info.plist" "$APP/Contents/Info.plist"
printf 'APPL????' > "$APP/Contents/PkgInfo"

echo "==> codesign (identity: $SIGN_IDENTITY)"
# --options runtime = hardened runtime (harmless locally, required for notarisation later).
codesign --force --deep --options runtime --timestamp=none --sign "$SIGN_IDENTITY" "$APP"
codesign --verify --strict --verbose=2 "$APP"

echo "==> Done: $APP"
echo "    Run:  open \"$APP\""
