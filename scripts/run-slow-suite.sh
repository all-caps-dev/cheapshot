#!/bin/sh
# Runs one slow suite for a test-slow-* job in ci.yml (or windows-cookie-fuzz in windows-weekly.yml) (CHE-226) and fails unless at least
# <floor> of its tests ran, skipped tests not counted: swift test exits 0 when its filter matches
# nothing, so a suite that is renamed, moved or compiled out would otherwise pass green with no
# tests. With no floor given, it is read from scripts/test-floors/slow/<Suite> (CHE-389), the file
# scripts/check-ios-core.sh --suite reads too: raise it there when tests are added to the suite.
#
# Usage: scripts/run-slow-suite.sh <Suite> [floor [Module]]
# Suite is a test class in Module, which defaults to CheapshotCoreTests. The windows-cookie-fuzz
# job passes CheapshotPortableTests (CHE-251).
cd "$(dirname "$0")/.." || exit 1
suite="$1"; floor="${2:-}"; module="${3:-CheapshotCoreTests}"
case "$suite" in ''|*[!A-Za-z0-9_]*) echo "usage: $0 <Suite> [floor [Module]]"; exit 2 ;; esac
if [ -z "$floor" ]; then
  . scripts/lib-test-floors.sh
  floor=$(floor_for scripts/test-floors/slow "$suite") || exit 1
fi
case "$floor" in 0*|*[!0-9]*) echo "usage: $0 <Suite> [floor [Module]], floor a whole number from 1"; exit 2 ;; esac
case "$module" in ''|*[!A-Za-z0-9_]*) echo "usage: $0 <Suite> [floor [Module]], Module letters, digits and _"; exit 2 ;; esac
log="${TMPDIR:-/tmp}/cheapshot-slow-suite.$$.log"

# The trailing / keeps a longer class name that starts with this one (OCRBandingMeasurementTests)
# out. vision-lock.sh takes the Vision lock when CHEAPSHOT_VISION_LOCK names one (CHE-730) and
# otherwise just runs swift test. tee keeps the log live in CI; the exit status comes back through a file because a pipe
# would report tee's.
{ scripts/vision-lock.sh swift test --filter "$module\\.$suite/" 2>&1; echo $? >"$log.status"; } | tee "$log"
status=$(cat "$log.status" 2>/dev/null || echo 1)

# The "Executed N tests" line right after "Test Suite '<Suite>' passed|failed", less its
# "with M tests skipped": XCTest counts a skipped test as executed, and a suite whose tests all
# XCTSkip on the runner would otherwise meet its floor with no test run. 0 when it never ran.
ran=$(awk -v name="$suite" '
  $0 ~ ("Test Suite .?" name "\047 (passed|failed)") { want = 1; next }
  want && /Executed [0-9]+ tests?,/ {
    match($0, /Executed [0-9]+/); n = substr($0, RSTART + 9, RLENGTH - 9) + 0
    if (match($0, /with [0-9]+ tests? skipped/)) { k = substr($0, RSTART + 5); sub(/ .*/, "", k); n -= k + 0 }
    if (n > best) best = n; want = 0 }
  END { print best + 0 }' "$log")
rm -f "$log" "$log.status"

echo "== $suite: swift test exit $status, ran $ran, floor $floor"
# 75 is lockf giving up on the Vision lock (vision-lock.sh): swift test never ran.
[ "$status" -ne 75 ] || { echo "FAIL: gave up waiting for the Vision lock (CHEAPSHOT_VISION_LOCK_WAIT); swift test did not run"; exit 1; }
# 74 is scripts/check-vision-disk.sh (run by vision-lock.sh) finding the disk under its floor (CHE-393).
[ "$status" -ne 74 ] || { echo "FAIL: too little free disk for Vision (scripts/check-vision-disk.sh); swift test did not run"; exit 1; }
# vision-lock.sh runs the disk check before the command, so with a lock named a 1 or 2 may be the
# check (no df reading, a bad floor) rather than swift test: its own stderr line above says which.
[ "$status" -eq 0 ] || { echo "FAIL: swift test (or, with CHEAPSHOT_VISION_LOCK set, scripts/check-vision-disk.sh) exited $status"; exit 1; }
[ "$ran" -ge "$floor" ] || { echo "FAIL: $suite ran $ran tests, under its floor of $floor"; exit 1; }
echo "ok: $suite ran $ran tests and passed"
