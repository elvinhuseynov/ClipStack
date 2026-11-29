#!/usr/bin/env bash
# Builds a tester release and puts it on the website (website/downloads/ClipStack.dmg), then updates
# the version, size, date and SHA-256 shown on the page. Commit and push to deploy (Netlify).
source "$(dirname "$0")/common.sh"

"$ROOT/Scripts/package.sh"
APP="$ROOT/dist/$APP_NAME.app"
VERSION="$(defaults read "$APP/Contents/Info" CFBundleShortVersionString)"
DMG="$ROOT/dist/$APP_NAME-$VERSION.dmg"
SITE="$ROOT/website"

mkdir -p "$SITE/downloads"
rm -f "$SITE"/downloads/*.dmg
cp "$DMG" "$SITE/downloads/$APP_NAME.dmg"

SHA="$(shasum -a 256 "$SITE/downloads/$APP_NAME.dmg" | cut -d' ' -f1)"
SIZE="$(python3 -c "import os,sys; print(f'{os.path.getsize(sys.argv[1]) / 1_000_000:.1f} MB')" "$SITE/downloads/$APP_NAME.dmg")"
DATE="$(date +%Y-%m-%d)"

python3 - "$SITE/index.html" "$VERSION" "$SIZE" "$DATE" "$SHA" <<'PY'
import re, sys
path, version, size, date, sha = sys.argv[1:]
html = open(path, encoding="utf-8").read()
for key, value in {"version": version, "size": size, "date": date, "sha256": sha}.items():
    html = re.sub(r'(<[^>]*data-release="%s"[^>]*>)[^<]*(<)' % key, lambda m: m.group(1) + value + m.group(2), html)
open(path, "w", encoding="utf-8").write(html)
PY

log "Website updated: version $VERSION, $SIZE, SHA-256 $SHA"
log "Commit website/ and push to deploy."
