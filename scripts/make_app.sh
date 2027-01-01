#!/bin/bash
# Also sourced by make_dmg.sh and install.sh so the lock covers their use of dist.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."

VERSION="1.9.1"
BUILD="16"
APP_DIR=dist/LightTab.app

if [[ "$(uname -m)" != arm64 ]]; then
    echo "Build LightTab in a native Apple silicon terminal." >&2
    exit 1
fi
mkdir -p dist
if ! shlock -p "$$" -f dist/.lighttab.lock; then
    echo "Another build is running or dist is not writable." >&2
    exit 1
fi
cleanup() {
    if [[ -n "$WORK_DIR" ]]; then
        if [[ -e "$WORK_DIR/previous.app" && ! -e "$APP_DIR" ]]; then
            mv "$WORK_DIR/previous.app" "$APP_DIR"
        fi
        rm -rf "$WORK_DIR"
    fi
    rm -f dist/.lighttab.lock
}
WORK_DIR=""
trap cleanup EXIT
trap 'exit 130' HUP INT TERM
WORK_DIR="$(mktemp -d dist/.lighttab.XXXXXXXX)"

STAGED_APP="$WORK_DIR/LightTab.app"
mkdir -p "$STAGED_APP/Contents/MacOS" "$STAGED_APP/Contents/Resources"

# One dependency-free module. Build it directly with either Xcode or the
# standalone Command Line Tools, without loading a SwiftPM manifest.
BINARY="$STAGED_APP/Contents/MacOS/LightTab"
swiftc -Osize -whole-module-optimization -lto=llvm-full -swift-version 5 -module-name LightTab \
    -target arm64-apple-macosx13.0 \
    -Xfrontend -disable-reflection-metadata -Xfrontend -disable-reflection-names \
    -Xlinker -dead_strip -Xlinker -dead_strip_dylibs \
    Sources/LightTab/*.swift -o "$BINARY"
strip -Sx "$BINARY"
cp -X Resources/AppIcon.icns LICENSE PRIVACY.md "$STAGED_APP/Contents/Resources/"
for language in en zh-Hans; do
    strings="Sources/LightTab/Localization/$language.lproj/Localizable.strings"
    plutil -lint -s "$strings"
    mkdir "$STAGED_APP/Contents/Resources/$language.lproj"
    cp -X "$strings" "$STAGED_APP/Contents/Resources/$language.lproj/"
done

cat > "$STAGED_APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>CFBundleExecutable</key><string>LightTab</string>
	<key>CFBundleIdentifier</key><string>com.zxl.LightTab</string>
	<key>CFBundleName</key><string>LightTab</string>
	<key>CFBundleDevelopmentRegion</key><string>en</string>
	<key>CFBundleDisplayName</key><string>LightTab</string>
	<key>CFBundlePackageType</key><string>APPL</string>
	<key>CFBundleShortVersionString</key><string>$VERSION</string>
	<key>CFBundleVersion</key><string>$BUILD</string>
	<key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
	<key>CFBundleIconFile</key><string>AppIcon</string>
	<key>LSMinimumSystemVersion</key><string>13.0</string>
	<key>LSUIElement</key><true/>
	<key>NSHighResolutionCapable</key><true/>
	<key>NSPrincipalClass</key><string>NSApplication</string>
</dict>
</plist>
PLIST

# Use an explicit signing choice only. A clean checkout builds ad hoc.
SIGN_IDENTITY="${LIGHTTAB_SIGN_IDENTITY:-}"
if [[ -z "$SIGN_IDENTITY" && -e .git ]]; then
    SIGN_IDENTITY="$(git config --local --get lighttab.signIdentity || true)"
fi
codesign --force --options runtime --sign "${SIGN_IDENTITY:--}" "$STAGED_APP"
codesign --verify --strict -R='identifier "com.zxl.LightTab"' "$STAGED_APP"
if LC_ALL=C grep -aEq '/Users/|/private/var/folders/|lighttab_jump\.txt|AppListCLI|JumpDebug|runDebugFlags|runStress|dumpTree' "$BINARY"; then
    echo "The release binary contains local paths or development diagnostics." >&2
    exit 1
elif [[ $? -ne 1 ]]; then
    exit 1
fi

if [[ -e "$APP_DIR" || -L "$APP_DIR" ]]; then
    if [[ -L "$APP_DIR" || ! -d "$APP_DIR" ]]; then
        echo "Unexpected item at $APP_DIR" >&2
        exit 1
    fi
    mv "$APP_DIR" "$WORK_DIR/previous.app"
fi
mv "$STAGED_APP" "$APP_DIR"
echo "Built $APP_DIR ($VERSION, build $BUILD)"
