#!/bin/sh
# Runs the redact engine's portable tests (decision table, blank check, image formats, defaults,
# the JPEG and PNG scrubbers, the JPEG scan verifier, output naming) and fails unless they really ran:
# swift test exits 0 when a filter matches nothing, so the exit code alone proves nothing.
# Each suite has its own floor, so a whole suite going missing fails even when the total looks
# fine. The suites and their floors are the files in scripts/test-floors/redact-portable/, one per
# suite (scripts/lib-test-floors.sh): the PR that adds a suite adds its file, and raising a floor
# edits only that suite's file. A floor counts only the tests that build on every platform this
# runs on (Windows included), so moving a test behind an Apple-only guard means lowering it.
# Gates the macOS test job and the windows-core job in windows-weekly.yml (CHE-136), and the
# linux-portable job in ci.yml, which counts like Windows (no PDFKit or ImageIO tests).
# scripts/test-check-test-floors.sh tests this script against a stub swift.
#
# Usage: scripts/check-redact-portable-tests.sh [filter]
#        scripts/check-redact-portable-tests.sh --log <file>
#        scripts/check-redact-portable-tests.sh --parallel-log <file>
# The filter argument exists only to prove the guard: a filter that matches nothing must fail.
# --log runs no tests: it checks the floors and the three-gate test against <file>, the saved
# output of a swift test run that already ran these suites. macOS test-portable passes the log of its
# Portable tests step, so the 11 suites run once there, not twice (the second run cost about 16 minutes on
# the hosted Mac). A missing or empty log fails, and so does a suite that log did not run.
# --parallel-log is for Linux SwiftPM --parallel --verbose, one report per method.
parallel=no
if [ "${1:-}" = --parallel-log ]; then parallel=yes; set -- --log "${2:-}"; fi
# A relative --log path is the caller's, so resolve it before the cd below.
case "${1:-}:${2:-}" in --log:/*|--log:|--log:[A-Za-z]:*) ;; --log:*) set -- --log "$PWD/$2" ;; esac
cd "$(dirname "$0")/.." || exit 1
from_log=
if [ "${1:-}" = --log ]; then
  from_log="${2:-}"
  [ -n "$from_log" ] || { echo "usage: $0 (--log|--parallel-log) <file>"; exit 2; }
  [ -s "$from_log" ] || { echo "FAIL: no swift test log at $from_log"; exit 1; }
fi
. scripts/lib-test-floors.sh
floors=$(floors_list scripts/test-floors/redact-portable) || exit 1
# On Windows the Cookie differential fuzz takes about 21 minutes (CHE-180 grew its inputs), which
# pushed windows-core past its 30-minute limit, so there it runs in its own windows-cookie-fuzz job
# through scripts/run-slow-suite.sh (CHE-251). On Linux it took about 26 minutes (1551 s, the first
# linux-portable run), so the linux-portable job skips it and Linux leaves it out too. macOS still
# runs it here.
# The over-floor warning only where the floors are the real count: on macOS the PDFKit and ImageIO
# tests run too, so three suites always come out over floors that Windows cannot meet.
notes=scripts/test-floors/redact-portable
case "$(uname -s)" in
  MINGW*|MSYS*|CYGWIN*|Linux) floors=$(printf '%s\n' "$floors" | grep -v '^CookieChainDifferentialTests ') ;;
  Darwin) notes= ;;
esac
if [ -n "$from_log" ]; then
  # The step that wrote the log already printed it and failed on a nonzero swift test exit. Any
  # failure in the log still fails here, so a Tests step that stopped gating, or a failing suite
  # still counted toward its floor, cannot pass this one. The gate is the "Test Case '...' failed"
  # and "Test Suite '...' failed" lines: every assertion failure, and a failed class setUp, prints
  # one. The "(N unexpected)" count (thrown errors) and a signal exit are backstops. The plain
  # failure count is not used: the log covers the whole run, where an XCTExpectFailure
  # (RedactionGapTests) adds to it without failing the test.
  log="$from_log"; status=0
  if grep -Eq "Test (Case|Suite) '.*' failed|\([1-9][0-9]* unexpected\)|Exited with .*signal code" "$log"; then status=1; fi
else
  filter="${1:-$(floors_filter CheapshotPortableTests "$floors")}"
  log="${TMPDIR:-/tmp}/cheapshot-redact-portable-tests.$$.log"
  swift test --filter "$filter" >"$log" 2>&1
  status=$?
  cat "$log"
fi

# The largest "Executed N tests" line is the selected-tests total for the portable bundle
# (the Apple-only bundles, present on macOS, report 0); with --log, the whole run's total.
executed=$(sed -n 's/.*Executed \([0-9][0-9]*\) tests\{0,1\},.*/\1/p' "$log" | sort -n | tail -n 1)
# The fail-closed property itself must be among the tests that passed, by name. XCTest names the
# case "-[Module.Suite test]" on macOS and "Suite.test" on Windows and Linux; accept both.
if [ "$parallel" = yes ]; then read_parallel_log "$log" RedactOutcomeTests.testNoWritableOutcomeWithoutAllThreeGates || exit 1; fi
if grep -Eq "Test Case '(.*[.])?RedactOutcomeTests[ .]testNoWritableOutcomeWithoutAllThreeGates\]?' passed" "$log"; then gate=yes; else gate=no; fi

counts=$(floors_short "$floors" "$log" "$notes")
[ -n "$from_log" ] || rm -f "$log"
printf '%s\n' "$counts" | sed '$d'
short=$(printf '%s\n' "$counts" | sed -n '$s/^short://p')

if [ -n "$from_log" ]; then scope="executed in the whole run"; else scope=executed; fi
echo "== redact portable tests: exit $status, $scope ${executed:-0}, testNoWritableOutcomeWithoutAllThreeGates passed: $gate"
[ "$status" -eq 0 ] || { echo "FAIL: swift test exited $status"; exit 1; }
[ "${executed:-0}" -gt 0 ] || { echo "FAIL: no tests ran"; exit 1; }
[ -z "$short" ] || { echo "FAIL: suites under their floor:$short"; exit 1; }
[ "$gate" = yes ] || { echo "FAIL: testNoWritableOutcomeWithoutAllThreeGates did not pass"; exit 1; }
if [ -n "$from_log" ]; then
  echo "ok: every redact portable suite in $from_log at its floor, the three-gate test among them"
else
  echo "ok: ${executed} redact portable tests ran and passed, every suite at its floor, the three-gate test among them"
fi
