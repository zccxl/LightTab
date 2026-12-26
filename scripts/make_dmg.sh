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
hdiutil create -volname LightTab -srcfolder "$IMAGE_ROOT" -format UDZO "$WORK_DIR/$DMG" >/dev/null
hdiutil verify "$WORK_DIR/$DMG" >/dev/null
(
    cd "$WORK_DIR"
    shasum -a 256 "$DMG" > SHA256SUMS.txt
)
mv -f "$WORK_DIR/$DMG" "dist/$DMG"
mv -f "$WORK_DIR/SHA256SUMS.txt" dist/SHA256SUMS.txt
echo "Built dist/$DMG (Apple silicon)"
cat dist/SHA256SUMS.txt
