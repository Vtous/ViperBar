#!/usr/bin/env bash
set -euo pipefail

DIR="$(cd "$(dirname "$0")" && pwd)"
APP_DEST="/Applications/ViperBar.app"
PLIST_DEST="$HOME/Library/LaunchAgents/com.local.viperbar.plist"

# Stop existing instance if running
pkill -x ViperBar 2>/dev/null || true
sleep 0.5

# Install app bundle to /Applications
rm -rf "$APP_DEST"
cp -R "$DIR/ViperBar.app" "$APP_DEST"

# Install LaunchAgent for Launch at Login
mkdir -p "$HOME/Library/LaunchAgents"
cp "$DIR/com.local.viperbar.plist" "$PLIST_DEST"

# Start the menu bar app
open "$APP_DEST"

sleep 1
pgrep -fl ViperBar
