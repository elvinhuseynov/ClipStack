#!/usr/bin/env bash
# Builds a tester release, publishes the .dmg as a GitHub prerelease (tag v<version>-beta.<build>, asset
# ClipStack.dmg, so GitHub counts downloads), then points the website's download button and the old
# /downloads/ClipStack.dmg redirect at it and updates the version, size, date and SHA-256 on the page.
# Commit and push to deploy (Netlify).
source "$(dirname "$0")/common.sh"

REPO="elvinhuseynov/ClipStack"
command -v gh >/dev/null || fail "gh not found. Install the GitHub CLI and run: gh auth login"
git -C "$ROOT" fetch -q origin main
[ "$(git -C "$ROOT" rev-parse HEAD)" = "$(git -C "$ROOT" rev-parse origin/main)" ] \
    || fail "HEAD is not origin/main. Push the source of this build first, so the release tag points at it."

"$ROOT/Scripts/package.sh"
APP="$ROOT/dist/$APP_NAME.app"
VERSION="$(defaults read "$APP/Contents/Info" CFBundleShortVersionString)"
BUILD="$(defaults read "$APP/Contents/Info" CFBundleVersion)"
TAG="v$VERSION-beta.$BUILD"
DMG="$ROOT/dist/$APP_NAME-$VERSION.dmg"
SITE="$ROOT/website"
URL="https://github.com/$REPO/releases/download/$TAG/$APP_NAME.dmg"

SHA="$(shasum -a 256 "$DMG" | cut -d' ' -f1)"
SIZE="$(python3 -c "import os,sys; print(f'{os.path.getsize(sys.argv[1]) / 1_000_000:.1f} MB')" "$DMG")"
DATE="$(date +%Y-%m-%d)"

# The asset's file name becomes its name on GitHub (a "#label" suffix only sets the display label).
STAGE="$(mktemp -d)"
trap 'rm -rf "$STAGE"' EXIT
UPLOAD="$STAGE/$APP_NAME.dmg"
cp "$DMG" "$UPLOAD"

gh release create "$TAG" -R "$REPO" --target "$(git -C "$ROOT" rev-parse HEAD)" --prerelease \
    --title "$APP_NAME $VERSION ($BUILD) · beta" \
    --notes "$APP_NAME beta $VERSION (build $BUILD). SHA-256 of $APP_NAME.dmg: \`$SHA\`. Changelog: https://clipstack-beta.netlify.app/changelog" \
    "$UPLOAD"
# GitHub computes the digest shortly after the upload.
for _ in 1 2 3 4 5 6 7 8 9 10; do
    REMOTE_SHA="$(gh api "repos/$REPO/releases/tags/$TAG" --jq '.assets[] | select(.name == "'"$APP_NAME"'.dmg") | .digest')"
    [ -n "$REMOTE_SHA" ] && break
    sleep 3
done
[ "$REMOTE_SHA" = "sha256:$SHA" ] || fail "GitHub reports '$REMOTE_SHA' for $APP_NAME.dmg, expected sha256:$SHA"

python3 - "$SITE/index.html" "$ROOT/netlify.toml" "$VERSION" "$SIZE" "$DATE" "$SHA" "$URL" <<'PY'
import re, sys
page, toml, version, size, date, sha, url = sys.argv[1:]
html = open(page, encoding="utf-8").read()
for key, value in {"version": version, "size": size, "date": date, "sha256": sha}.items():
    html = re.sub(r'(<[^>]*data-release="%s"[^>]*>)[^<]*(<)' % key, lambda m: m.group(1) + value + m.group(2), html)
html, n = re.subn(r'href="[^"]*"( data-release-href="dmg")', lambda m: f'href="{url}"' + m.group(1), html)
assert n == 1, "download button (data-release-href=\"dmg\") not found"
open(page, "w", encoding="utf-8").write(html)
conf = open(toml, encoding="utf-8").read()
conf, n = re.subn(r'(from = "/downloads/ClipStack.dmg"\n\s*to = ")[^"]*', lambda m: m.group(1) + url, conf)
assert n == 1, "download redirect not found in netlify.toml"
open(toml, "w", encoding="utf-8").write(conf)
PY

log "Released $TAG: $URL"
log "Website updated: version $VERSION, $SIZE, SHA-256 $SHA"
log "Commit website/ and netlify.toml, then push to deploy."
