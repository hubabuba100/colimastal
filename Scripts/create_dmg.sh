#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
APP_NAME="Colimastal"
VERSION="0.1.0"
BUILD_DIR="$ROOT_DIR/build"
RESOURCES_DIR="$ROOT_DIR/Resources"
APP_BUNDLE="$BUILD_DIR/$APP_NAME.app"
DMG_FINAL="$BUILD_DIR/$APP_NAME-$VERSION.dmg"
DMG_TEMP="$BUILD_DIR/$APP_NAME-temp.dmg"
STAGING_DIR="$(mktemp -d)"
MOUNT_DIR="/Volumes/$APP_NAME"

cleanup() {
    if [ -d "$MOUNT_DIR" ]; then
        diskutil eject "$MOUNT_DIR" >/dev/null 2>&1 || true
    fi
    rm -rf "$STAGING_DIR" "$DMG_TEMP"
}
trap cleanup EXIT

# 1. Build the .app bundle
"$ROOT_DIR/Scripts/bundle_app.sh"

# 2. Copy DMG background image to correct place
BG_DIR="$STAGING_DIR/.background"
mkdir -p "$BG_DIR"
BG_PNG="$BG_DIR/background.png"
cp "$RESOURCES_DIR/dmg-background.png" "$BG_PNG"

# 3. Stage app + Applications symlink
cp -R "$APP_BUNDLE" "$STAGING_DIR/$APP_NAME.app"
ln -s /Applications "$STAGING_DIR/Applications"

# 4. Create temporary read-write DMG
rm -f "$DMG_FINAL" "$DMG_TEMP"
diskutil image create from \
    --volumeName "$APP_NAME" \
    --format RAW \
    "$STAGING_DIR" \
    "$DMG_TEMP" >/dev/null

# 5. Mount and apply Finder window styling
diskutil image attach "$DMG_TEMP" >/dev/null
sleep 1

osascript << EOF || true
tell application "Finder"
    tell disk "$APP_NAME"
        open
        set current view of container window to icon view
        set toolbar visible of container window to false
        set statusbar visible of container window to false
        set the bounds of container window to {200, 200, 860, 628}
        set viewOptions to the icon view options of container window
        set arrangement of viewOptions to not arranged
        set icon size of viewOptions to 96
        set text size of viewOptions to 13
        set background picture of viewOptions to file ".background:background.png"
        set position of item "$APP_NAME.app" of container window to {180, 195}
        set position of item "Applications" of container window to {480, 195}
        close
        open
        update without registering applications
        delay 1
        close
    end tell
end tell
EOF

sync
diskutil eject "$MOUNT_DIR" >/dev/null

# 6. Convert to compressed read-only DMG
diskutil image create from \
    --format UDZO \
    "$DMG_TEMP" \
    "$DMG_FINAL" >/dev/null

echo "Created styled installer: $DMG_FINAL"
