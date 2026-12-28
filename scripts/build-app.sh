#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"

CONFIG="${1:-release}"
# Release builds run on Apple silicon and Intel; debug builds only target this Mac.
ARCHS=()
if [[ "$CONFIG" == "release" ]]; then
    ARCHS=(--arch arm64 --arch x86_64)
fi

echo "==> Compiling Chonk ($CONFIG)..."
swift build -c "$CONFIG" ${ARCHS[@]+"${ARCHS[@]}"}

BIN_PATH="$(swift build -c "$CONFIG" ${ARCHS[@]+"${ARCHS[@]}"} --show-bin-path)/Chonk"
APP_DIR="$ROOT_DIR/dist/Chonk.app"
CONTENTS_DIR="$APP_DIR/Contents"
MACOS_DIR="$CONTENTS_DIR/MacOS"
RESOURCES_DIR="$CONTENTS_DIR/Resources"

rm -rf "$APP_DIR"
mkdir -p "$MACOS_DIR" "$RESOURCES_DIR"

cp "$BIN_PATH" "$MACOS_DIR/Chonk"
chmod +x "$MACOS_DIR/Chonk"
if [[ "$CONFIG" == "release" ]]; then
    # Debug entries hold the full paths of the Mac that built the app
    /usr/bin/strip -S "$MACOS_DIR/Chonk"
fi
cp "$ROOT_DIR/Resources/Info.plist" "$CONTENTS_DIR/Info.plist"

# AppIcon.icns is drawn from Resources/AppIcon.svg; see docs/conventions.md to change it
cp "$ROOT_DIR/Resources/AppIcon.icns" "$RESOURCES_DIR/AppIcon.icns"

# Ad-hoc codesign for clean local execution on macOS
/usr/bin/codesign --force --deep --sign - "$APP_DIR"

BINARY_SIZE=$(du -sh "$MACOS_DIR/Chonk" | awk '{print $1}')
BUNDLE_SIZE=$(du -sh "$APP_DIR" | awk '{print $1}')
echo "==> Built $APP_DIR (Executable: $BINARY_SIZE, Total Bundle: $BUNDLE_SIZE)"
