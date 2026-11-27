#!/usr/bin/env bash
# Builds (Debug by default) and launches ClipStack, replacing a running instance.
#   Usage: Scripts/run.sh [Debug|Release]
source "$(dirname "$0")/common.sh"
CONFIGURATION="${1:-Debug}"

"$ROOT/Scripts/build.sh" "$CONFIGURATION"
APP="$(app_path "$CONFIGURATION")"

if pgrep -x "$APP_NAME" >/dev/null; then
    log "Quitting running $APP_NAME"
    osascript -e "tell application id \"$(defaults read "$APP/Contents/Info" CFBundleIdentifier)\" to quit" >/dev/null 2>&1 || pkill -x "$APP_NAME" || true
    sleep 1
fi

log "Launching $APP"
open "$APP"
