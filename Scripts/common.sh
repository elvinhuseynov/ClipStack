#!/usr/bin/env bash
# Shared configuration for ClipStack scripts. Source this file; do not run it directly.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP_NAME="ClipStack"          # Keep in sync with CLIPSTACK_PRODUCT_NAME in Config/Branding.xcconfig
SCHEME="ClipStack"
PROJECT="$ROOT/ClipStack.xcodeproj"
DERIVED_DATA="$ROOT/build/DerivedData"
DESTINATION="platform=macOS,arch=$(uname -m)"
SOURCE_DIRS=("$ROOT/ClipStack" "$ROOT/ClipStackTests")

log() { printf '\033[1;34m==>\033[0m %s\n' "$*"; }
fail() { printf '\033[1;31merror:\033[0m %s\n' "$*" >&2; exit 1; }

require_xcode() {
    command -v xcodebuild >/dev/null || fail "xcodebuild not found. Install Xcode and run: sudo xcode-select -s /Applications/Xcode.app"
}

app_path() {
    echo "$DERIVED_DATA/Build/Products/${1:-Debug}/$APP_NAME.app"
}
