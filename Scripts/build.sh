#!/usr/bin/env bash
# Builds ClipStack.  Usage: Scripts/build.sh [Debug|Release] [extra xcodebuild settings...]
source "$(dirname "$0")/common.sh"
require_xcode

CONFIGURATION="${1:-Debug}"
shift || true

log "Building $APP_NAME ($CONFIGURATION)"
xcodebuild \
    -project "$PROJECT" -scheme "$SCHEME" -configuration "$CONFIGURATION" \
    -destination "$DESTINATION" -derivedDataPath "$DERIVED_DATA" \
    -quiet build "$@"
log "Built $(app_path "$CONFIGURATION")"
