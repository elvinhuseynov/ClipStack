#!/usr/bin/env bash
# Runs the unit tests.  Usage: Scripts/test.sh [extra xcodebuild arguments...]
# Tests use mock and privately named pasteboards; they never modify your clipboard.
source "$(dirname "$0")/common.sh"
require_xcode

RESULTS="$ROOT/build/TestResults/$(date +%Y%m%d-%H%M%S).xcresult"
mkdir -p "$(dirname "$RESULTS")"
LOG="$ROOT/build/test.log"

log "Running unit tests"
set +e
xcodebuild \
    -project "$PROJECT" -scheme "$SCHEME" -configuration Debug \
    -destination "$DESTINATION" -derivedDataPath "$DERIVED_DATA" \
    -resultBundlePath "$RESULTS" \
    test "$@" >"$LOG" 2>&1
STATUS=$?
set -e

grep -E "error: -\[|Test Case .* failed|PERF " "$LOG" || true
grep -E "Executed [0-9]+ tests" "$LOG" | tail -1 || true
if [[ $STATUS -ne 0 ]]; then
    grep -E "error:" "$LOG" | grep -v "CoreData" | head -20 || true
    fail "Tests failed (exit $STATUS). Full log: $LOG  Results: $RESULTS"
fi
log "Tests passed. Results: $RESULTS"
