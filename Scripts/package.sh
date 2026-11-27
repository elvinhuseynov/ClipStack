#!/usr/bin/env bash
# Produces a standalone Release build in dist/ (ClipStack.app and a zip).
# Signed with the identity from Config/Local.xcconfig (see setup-signing.sh) or ad-hoc otherwise.
# Not notarized: suitable for personal installation, not public distribution.
source "$(dirname "$0")/common.sh"

"$ROOT/Scripts/build.sh" Release
APP="$(app_path Release)"
DIST="$ROOT/dist"
VERSION="$(defaults read "$APP/Contents/Info" CFBundleShortVersionString)"

rm -rf "$DIST/$APP_NAME.app"
mkdir -p "$DIST"
ditto "$APP" "$DIST/$APP_NAME.app"
codesign --verify --deep --strict "$DIST/$APP_NAME.app"
ZIP="$DIST/$APP_NAME-$VERSION.zip"
rm -f "$ZIP"
ditto -c -k --keepParent "$DIST/$APP_NAME.app" "$ZIP"

log "Packaged $DIST/$APP_NAME.app"
log "Archive  $ZIP"
codesign -dv "$DIST/$APP_NAME.app" 2>&1 | grep -E "Authority|Signature" || true
