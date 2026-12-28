#!/usr/bin/env bash
# Builds the release app and puts it in dist/Chonk-<version>.dmg, the file attached to GitHub releases.
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
"$ROOT_DIR/scripts/build-app.sh" release

VERSION="$(plutil -extract CFBundleShortVersionString raw "$ROOT_DIR/Resources/Info.plist")"
DMG="$ROOT_DIR/dist/Chonk-$VERSION.dmg"
STAGING="$(mktemp -d)"
trap 'rm -rf "$STAGING"' EXIT
# mktemp makes a private folder, and the disk image keeps its permissions
chmod 755 "$STAGING"

ditto "$ROOT_DIR/dist/Chonk.app" "$STAGING/Chonk.app"
# Lets people drag the app straight to Applications
ln -s /Applications "$STAGING/Applications"

echo "==> Creating the disk image..."
hdiutil create -quiet -ov -volname "Chonk" -srcfolder "$STAGING" -fs HFS+ -format UDZO "$DMG"
hdiutil verify -quiet "$DMG"
echo "==> Built $DMG ($(du -h "$DMG" | awk '{print $1}'))"
