#!/usr/bin/env bash
# Removes ClipStack from this Mac. Asks before every step; nothing is deleted without a "y".
#
#   Scripts/uninstall.sh              interactive
#   Scripts/uninstall.sh --dry-run    only print what would be removed
#   Scripts/uninstall.sh --keep-data  keep clipboard history, its encryption key and settings
#
# Steps: quit the app, delete the app bundle, delete history (Application Support folder,
# including Backup-* folders), delete the Keychain key, delete settings, reset privacy permissions.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BUNDLE_ID="app.clipstack.ClipStack"
if [[ -f "$ROOT/Config/Branding.xcconfig" ]]; then
    configured="$(sed -n 's/^CLIPSTACK_BUNDLE_ID *= *//p' "$ROOT/Config/Branding.xcconfig" | head -1)"
    [[ -n "$configured" ]] && BUNDLE_ID="$configured"
fi
APP_NAME="ClipStack"
DATA_DIR="$HOME/Library/Application Support/$BUNDLE_ID"
KEY_SERVICE="$BUNDLE_ID.storage-key"

DRY_RUN=false
KEEP_DATA=false
for argument in "$@"; do
    case "$argument" in
        --dry-run) DRY_RUN=true ;;
        --keep-data) KEEP_DATA=true ;;
        *) echo "Unknown option: $argument" >&2; exit 2 ;;
    esac
done

confirm() {
    if $DRY_RUN; then
        echo "  [dry run] would: $1"
        return 1
    fi
    read -r -p "$1? [y/N] " answer
    [[ "$answer" == "y" || "$answer" == "Y" ]]
}

echo "Uninstalling $APP_NAME ($BUNDLE_ID)"

if pgrep -x "$APP_NAME" >/dev/null; then
    if confirm "Quit the running $APP_NAME"; then
        osascript -e "tell application id \"$BUNDLE_ID\" to quit" >/dev/null 2>&1 || pkill -x "$APP_NAME" || true
        sleep 1
    fi
fi

for app in "/Applications/$APP_NAME.app" "$HOME/Applications/$APP_NAME.app"; do
    if [[ -d "$app" ]] && confirm "Move $app to the Trash"; then
        osascript -e "tell application \"Finder\" to delete POSIX file \"$app\"" >/dev/null
        echo "  moved to the Trash"
    fi
done

if ! $KEEP_DATA; then
    if [[ -d "$DATA_DIR" ]]; then
        echo "History folder: $DATA_DIR ($(du -sh "$DATA_DIR" | cut -f1), including any Backup-* folders)"
        if confirm "Permanently delete all clipboard history, pins, snippets and collections"; then
            rm -rf "$DATA_DIR"
            echo "  deleted"
        fi
    fi
    if security find-generic-password -s "$KEY_SERVICE" >/dev/null 2>&1; then
        if confirm "Delete the history encryption key from the Keychain"; then
            security delete-generic-password -s "$KEY_SERVICE" >/dev/null
            echo "  deleted"
        fi
    fi
    if defaults read "$BUNDLE_ID" >/dev/null 2>&1 || defaults read "$BUNDLE_ID.demo" >/dev/null 2>&1; then
        if confirm "Delete $APP_NAME settings"; then
            defaults delete "$BUNDLE_ID" >/dev/null 2>&1 || true
            defaults delete "$BUNDLE_ID.demo" >/dev/null 2>&1 || true
            echo "  deleted"
        fi
    fi
fi

if confirm "Reset $APP_NAME's privacy permissions (Accessibility, Paste from Other Apps, Screen Recording)"; then
    tccutil reset All "$BUNDLE_ID" >/dev/null 2>&1 || true
    echo "  reset"
fi

echo
echo "Done. If $APP_NAME was set to open at login, macOS removes the login item once the app is gone;"
echo "you can check System Settings › General › Login Items."
