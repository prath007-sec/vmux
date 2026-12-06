#!/usr/bin/env bash
set -euo pipefail

if [ "$(uname -s)" != "Darwin" ]; then
    echo "vmux is a native macOS application and requires macOS 14.0 or newer." >&2
    exit 1
fi

ZIP_URL="${VMUX_DOWNLOAD_URL:-https://github.com/prath007-sec/vmux/releases/latest/download/Vmux-macos-arm64.zip}"
TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT

echo "Downloading vmux..."
curl -fsSL "$ZIP_URL" -o "$TMP_DIR/Vmux-macos-arm64.zip"

echo "Extracting Vmux.app..."
ditto -x -k "$TMP_DIR/Vmux-macos-arm64.zip" "$TMP_DIR/extract"

if [ ! -d "$TMP_DIR/extract/Vmux.app" ]; then
    echo "Error: Vmux.app not found inside archive." >&2
    exit 1
fi

osascript -e 'tell application "Vmux" to quit' >/dev/null 2>&1 || true
for _ in {1..10}; do
    pgrep -x Vmux >/dev/null || break
    sleep 0.2
done
pkill -x Vmux >/dev/null 2>&1 || true

echo "Installing to /Applications/Vmux.app..."
rm -rf /Applications/Vmux.app
cp -R "$TMP_DIR/extract/Vmux.app" /Applications/Vmux.app
xattr -cr /Applications/Vmux.app >/dev/null 2>&1 || true

CLI_SRC="/Applications/Vmux.app/Contents/MacOS/vmux-cli"
CLI_DEST=""
for DIR in /opt/homebrew/bin /usr/local/bin "$HOME/.local/bin"; do
    if [ -d "$DIR" ] && [ -w "$DIR" ]; then
        CLI_DEST="$DIR/vmux"
        break
    fi
done

if [ -z "$CLI_DEST" ]; then
    mkdir -p "$HOME/.local/bin"
    CLI_DEST="$HOME/.local/bin/vmux"
fi

ln -sf "$CLI_SRC" "$CLI_DEST"
echo "Linked CLI: $CLI_DEST -> $CLI_SRC"

open -a /Applications/Vmux.app
for _ in {1..20}; do
    if "$CLI_SRC" ping >/dev/null 2>&1; then
        break
    fi
    sleep 0.3
done

"$CLI_SRC" hooks setup >/dev/null 2>&1 || true

echo ""
echo "vmux installed cleanly!"
echo "  - App:    /Applications/Vmux.app"
echo "  - CLI:    $CLI_DEST"
echo "  - Launch Claude agent team splits: vmux agent-teams claude"
echo "  - New agent tab: Cmd+Shift+G  |  Settings: Cmd+,"
