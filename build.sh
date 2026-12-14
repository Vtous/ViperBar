#!/usr/bin/env bash
set -euo pipefail

DIR="$(cd "$(dirname "$0")" && pwd)"
APP="$DIR/ViperBar.app"
STAGE="/tmp/ViperBar_stage.app"

export TMPDIR=/tmp
export CLANG_MODULE_CACHE_PATH=/tmp/viperbar-modcache
mkdir -p "$CLANG_MODULE_CACHE_PATH"

rm -rf "$STAGE" "$APP"
mkdir -p "$STAGE/Contents/MacOS" "$STAGE/Contents/Resources"

# 1. Compile C USB IOKit module
clang -Wall -Wextra -O2 -c "$DIR/razer_usb.c" -o "$DIR/razer_usb.o"

# 2. Compile Swift Popover app + original smooth scroll engine
swiftc -O \
    -module-cache-path "$CLANG_MODULE_CACHE_PATH" \
    -import-objc-header "$DIR/razer_usb.h" \
    "$DIR/main.swift" \
    "$DIR/smooth_scroll.swift" \
    "$DIR/razer_usb.o" \
    -framework Cocoa \
    -framework IOKit \
    -framework CoreFoundation \
    -framework CoreGraphics \
    -framework ApplicationServices \
    -framework UserNotifications \
    -o "$STAGE/Contents/MacOS/ViperBar"

rm -f "$DIR/razer_usb.o"

# 3. Bundle Info.plist and AppIcon.icns
cp "$DIR/Info.plist" "$STAGE/Contents/Info.plist"
swift -module-cache-path "$CLANG_MODULE_CACHE_PATH" "$DIR/make_icon.swift" "$STAGE/Contents/Resources/AppIcon.icns"

# 4. Sign cleanly in /tmp (avoids iCloud Drive xattr detritus) then copy
xattr -cr "$STAGE"
codesign --force --deep --sign - "$STAGE"
ditto "$STAGE" "$APP"
rm -rf "$STAGE"

echo "Built: $APP"
