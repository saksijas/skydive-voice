#!/bin/bash
# Runs the test suite and prints a short summary (failures in full, then the totals).
# Usage: scripts/test.sh [swift test arguments]
set -o pipefail
cd "$(dirname "$0")/.."
LOG="$(mktemp -t skydive-voice-test)"
swift test "$@" >"$LOG" 2>&1
STATUS=$?
# The Command Line Tools toolchain intermittently fails to load the Swift Testing macro plugin
# ("plugin for module 'TestingMacros' not found"), usually on the first build after sources changed.
# A later run succeeds without any change, so retry for that error only.
for _ in 1 2 3; do
  if [ $STATUS -ne 0 ] && grep -q "plugin for module 'TestingMacros' not found" "$LOG"; then
    swift test "$@" >"$LOG" 2>&1
    STATUS=$?
  fi
done
sed -E 's/\x1b\[[0-9;]*m//g' "$LOG" | grep -E 'error:|recorded an issue|Test run with|Suite .* (passed|failed)|warning: unre' | cut -c1-400
echo "full log: $LOG (exit $STATUS)"
exit $STATUS
