#!/usr/bin/env bash
# Static checks: swift-format lint (strict).  Usage: Scripts/lint.sh [--fix]
source "$(dirname "$0")/common.sh"

if [[ "${1:-}" == "--fix" ]]; then
    log "Formatting sources"
    xcrun swift-format format --in-place --recursive --parallel "${SOURCE_DIRS[@]}"
fi

log "Linting sources with swift-format"
xcrun swift-format lint --strict --recursive --parallel "${SOURCE_DIRS[@]}"
log "Lint passed"
