#!/usr/bin/env bash
# Produces a standalone Release build in dist/: ClipStack.app, a zip and a disk image (.dmg).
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

# Disk image with an Applications shortcut, for drag-and-drop installation.
DMG="$DIST/$APP_NAME-$VERSION.dmg"
STAGING="$(mktemp -d)"
trap 'rm -rf "$STAGING"' EXIT
ditto "$DIST/$APP_NAME.app" "$STAGING/$APP_NAME.app"
ln -s /Applications "$STAGING/Applications"
rm -f "$DMG"
hdiutil create -quiet -volname "$APP_NAME $VERSION" -srcfolder "$STAGING" -fs HFS+ -format UDZO -ov "$DMG"
hdiutil verify -quiet "$DMG"

log "Packaged $DIST/$APP_NAME.app ($(du -sh "$DIST/$APP_NAME.app" | cut -f1))"
log "Archive  $ZIP ($(du -h "$ZIP" | cut -f1))"
log "Disk image $DMG ($(du -h "$DMG" | cut -f1))"
codesign -dv "$DIST/$APP_NAME.app" 2>&1 | grep -E "Authority|Signature" || true
