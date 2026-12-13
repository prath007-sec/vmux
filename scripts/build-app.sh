#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT_DIR"

SWIFT_BIN="${SWIFT_BIN:-/usr/bin/swift}"
CONFIG="${1:-release}"

if [ -z "${SIGN_IDENTITY:-}" ]; then
    DETECTED_CERT="$(security find-identity -v -p codesigning 2>/dev/null | sed -n 's/.*"\(Apple Development:[^"]*\)".*/\1/p' | head -n 1 || true)"
    SIGN_IDENTITY="${DETECTED_CERT:--}"
fi

# Generate AppIcon.icns if missing
if [ ! -f "$ROOT_DIR/Resources/AppIcon.icns" ]; then
    echo "Generating Resources/AppIcon.icns..."
    "$SWIFT_BIN" "$ROOT_DIR/scripts/generate-icon.swift" "$ROOT_DIR/Resources/AppIcon.iconset"
    iconutil -c icns "$ROOT_DIR/Resources/AppIcon.iconset" -o "$ROOT_DIR/Resources/AppIcon.icns"
    rm -rf "$ROOT_DIR/Resources/AppIcon.iconset"
fi

echo "Building Vmux and vmux CLI ($CONFIG) using $SWIFT_BIN..."
"$SWIFT_BIN" build -c "$CONFIG"

BIN_DIR="$("$SWIFT_BIN" build -c "$CONFIG" --show-bin-path)"
APP_DIR="$ROOT_DIR/dist/Vmux.app"

rm -rf "$APP_DIR" "$ROOT_DIR/dist/bin"
mkdir -p "$APP_DIR/Contents/MacOS" "$APP_DIR/Contents/Resources/bin" "$APP_DIR/Contents/Resources/agent-shims" "$ROOT_DIR/dist/bin"

# Keep GUI binary `Vmux` in Contents/MacOS and CLI `vmux` in Resources/bin & dist/bin
# plus Mach-O tmux compatibility shim in Resources/agent-shims/tmux
cp "$BIN_DIR/Vmux" "$APP_DIR/Contents/MacOS/Vmux"
cp "$BIN_DIR/vmux-cli" "$APP_DIR/Contents/MacOS/vmux-cli"
cp "$BIN_DIR/vmux-cli" "$APP_DIR/Contents/Resources/bin/vmux"
cp "$BIN_DIR/vmux-cli" "$APP_DIR/Contents/Resources/agent-shims/tmux"
# Same binary again as `claude`: it starts the real claude with this pane's hooks added.
cp "$BIN_DIR/vmux-cli" "$APP_DIR/Contents/Resources/agent-shims/claude"
cp "$ROOT_DIR/Resources/AppIcon.icns" "$APP_DIR/Contents/Resources/AppIcon.icns"
cp "$BIN_DIR/vmux-cli" "$ROOT_DIR/dist/vmux-cli"
cp "$BIN_DIR/vmux-cli" "$ROOT_DIR/dist/bin/vmux"

cat > "$APP_DIR/Contents/Info.plist" << 'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>en</string>
    <key>CFBundleExecutable</key>
    <string>Vmux</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIdentifier</key>
    <string>dev.vmux.app</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>vmux</string>
    <key>CFBundleDisplayName</key>
    <string>Vmux</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>1.2.1</string>
    <key>CFBundleVersion</key>
    <string>5</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>NSMicrophoneUsageDescription</key>
    <string>Programs running in vmux terminals, such as voice input in Claude Code, use the microphone to hear you.</string>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSPrincipalClass</key>
    <string>NSApplication</string>
    <key>NSAppTransportSecurity</key>
    <dict>
        <key>NSAllowsLocalNetworking</key>
        <true/>
        <key>NSAllowsArbitraryLoads</key>
        <true/>
    </dict>
</dict>
</plist>
EOF

plutil -lint "$APP_DIR/Contents/Info.plist"

if [ "$SIGN_IDENTITY" = "-" ]; then
    echo "Code signing Vmux.app (ad-hoc)..."
    codesign --force --sign - "$APP_DIR/Contents/Resources/bin/vmux"
    codesign --force --sign - "$APP_DIR/Contents/Resources/agent-shims/tmux"
    codesign --force --sign - "$APP_DIR/Contents/Resources/agent-shims/claude"
    codesign --force --sign - "$APP_DIR/Contents/MacOS/vmux-cli"
    codesign --force --entitlements "$ROOT_DIR/vmux.entitlements" --sign - "$APP_DIR"
else
    echo "Code signing Vmux.app with: $SIGN_IDENTITY"
    codesign --force --options runtime --sign "$SIGN_IDENTITY" "$APP_DIR/Contents/Resources/bin/vmux"
    codesign --force --options runtime --sign "$SIGN_IDENTITY" "$APP_DIR/Contents/Resources/agent-shims/tmux"
    codesign --force --options runtime --sign "$SIGN_IDENTITY" "$APP_DIR/Contents/Resources/agent-shims/claude"
    codesign --force --options runtime --sign "$SIGN_IDENTITY" "$APP_DIR/Contents/MacOS/vmux-cli"
    codesign --force --options runtime --entitlements "$ROOT_DIR/vmux.entitlements" --sign "$SIGN_IDENTITY" "$APP_DIR"
fi

echo "Verifying code signature..."
codesign --verify --deep --strict --verbose=2 "$APP_DIR"

echo "Packaged & signed app: $APP_DIR"
echo "CLI binary:            $ROOT_DIR/dist/bin/vmux"
