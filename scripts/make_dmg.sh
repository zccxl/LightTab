#!/bin/bash
# Build the drag-and-drop image and its release checksum.
set -euo pipefail
cd "$(dirname "$0")/.."
source ./scripts/make_app.sh

IMAGE_ROOT="$WORK_DIR/image"
mkdir "$IMAGE_ROOT"
cp -R "$APP_DIR" "$IMAGE_ROOT/"
ln -s /Applications "$IMAGE_ROOT/Applications"
cp -X docs/Install.txt "$IMAGE_ROOT/Install.txt"
cp -X docs/Install.zh-CN.txt "$IMAGE_ROOT/使用说明.txt"

DMG="LightTab-${VERSION}.dmg"
# LZMA + HFS+ avoids APFS metadata and UDZO padding; -layout NONE avoids a stale first chunk.
hdiutil create -volname LightTab -fs HFS+ -layout NONE -srcfolder "$IMAGE_ROOT" -format ULMO "$WORK_DIR/$DMG" >/dev/null
hdiutil verify "$WORK_DIR/$DMG" >/dev/null
# Keep the rate-limit fallback in sync with the GitHub release notes.
METADATA="$WORK_DIR/update.plist"
plutil -create xml1 "$METADATA"
plutil -insert tag_name -string "v$VERSION" "$METADATA"
plutil -insert draft -bool NO "$METADATA"
plutil -insert prerelease -bool NO "$METADATA"
plutil -insert body -string "$(<docs/ReleaseNotes.md)" "$METADATA"
plutil -convert json -o "$WORK_DIR/update.json" "$METADATA"
(
    cd "$WORK_DIR"
    shasum -a 256 "$DMG" > SHA256SUMS.txt
)
mv -f "$WORK_DIR/$DMG" "dist/$DMG"
mv -f "$WORK_DIR/SHA256SUMS.txt" dist/SHA256SUMS.txt
mv -f "$WORK_DIR/update.json" dist/update.json
echo "Built dist/$DMG (Apple silicon)"
cat dist/SHA256SUMS.txt
