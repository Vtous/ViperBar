#!/usr/bin/env bash
set -euo pipefail

DIR="$(cd "$(dirname "$0")" && pwd)"
APP="$DIR/ViperBar.app"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

export TMPDIR=/tmp
export CLANG_MODULE_CACHE_PATH=/tmp/viperbar-modcache
mkdir -p "$CLANG_MODULE_CACHE_PATH"

# 1. Compile C USB IOKit module
clang -Wall -Wextra -O2 -c "$DIR/razer_usb.c" -o "$DIR/razer_usb.o"

# 2. Compile Swift menu bar app and link with C module
swiftc -O \
    -module-cache-path "$CLANG_MODULE_CACHE_PATH" \
    -import-objc-header "$DIR/razer_usb.h" \
    "$DIR/main.swift" \
    "$DIR/razer_usb.o" \
    -framework Cocoa \
    -framework IOKit \
    -framework CoreFoundation \
    -framework UserNotifications \
    -o "$APP/Contents/MacOS/ViperBar"

rm -f "$DIR/razer_usb.o"

# 3. Bundle Info.plist and AppIcon.icns
cp "$DIR/Info.plist" "$APP/Contents/Info.plist"
swift -module-cache-path "$CLANG_MODULE_CACHE_PATH" "$DIR/make_icon.swift" "$APP/Contents/Resources/AppIcon.icns"
rm -rf "$DIR/AppIcon.iconset"

# 4. Clear extended attributes and ad-hoc sign bundle
xattr -cr "$APP"
codesign --force --deep --sign - "$APP"

echo "Built: $APP"
