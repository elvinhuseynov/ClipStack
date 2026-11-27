#!/usr/bin/env bash
# Runs every automated check: lint, warning-free Debug and Release builds, unit tests.
source "$(dirname "$0")/common.sh"
START=$(date +%s)

"$ROOT/Scripts/lint.sh"
"$ROOT/Scripts/build.sh" Debug SWIFT_TREAT_WARNINGS_AS_ERRORS=YES GCC_TREAT_WARNINGS_AS_ERRORS=YES
"$ROOT/Scripts/build.sh" Release SWIFT_TREAT_WARNINGS_AS_ERRORS=YES GCC_TREAT_WARNINGS_AS_ERRORS=YES
"$ROOT/Scripts/test.sh"

log "Verification passed in $(( $(date +%s) - START ))s"
