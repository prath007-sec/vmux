#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT_DIR"

# Default to ad-hoc signing for distributable public binaries unless a Developer ID cert is passed.
SIGN_IDENTITY="${SIGN_IDENTITY:--}"
export SIGN_IDENTITY

"$ROOT_DIR/scripts/build-app.sh" release

DIST_DIR="$ROOT_DIR/dist"
APP_DIR="$DIST_DIR/Vmux.app"
DMG_ROOT="$DIST_DIR/dmg-root"
DMG_PATH="$DIST_DIR/Vmux.dmg"
ZIP_PATH="$DIST_DIR/Vmux-macos-arm64.zip"

codesign --verify --deep --strict --verbose=2 "$APP_DIR"

rm -rf "$DMG_ROOT" "$DMG_PATH" "$ZIP_PATH"
mkdir -p "$DMG_ROOT"
cp -R "$APP_DIR" "$DMG_ROOT/Vmux.app"
ln -s /Applications "$DMG_ROOT/Applications"

echo "Creating $DMG_PATH..."
hdiutil create \
    -volname "Vmux" \
    -srcfolder "$DMG_ROOT" \
    -ov \
    -format UDZO \
    "$DMG_PATH"

rm -rf "$DMG_ROOT"

echo "Creating $ZIP_PATH..."
ditto -c -k --sequesterRsrc --keepParent "$APP_DIR" "$ZIP_PATH"

echo ""
ls -lh "$DMG_PATH" "$ZIP_PATH"
