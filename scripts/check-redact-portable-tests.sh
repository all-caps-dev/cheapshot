#!/bin/sh
# Runs the redact engine's portable tests (decision table, blank check, image formats, defaults,
# the JPEG and PNG scrubbers, the JPEG scan verifier, output naming) and fails unless they really ran:
# swift test exits 0 when a filter matches nothing, so the exit code alone proves nothing.
# Each suite has its own floor, so a whole suite going missing fails even when the total looks
# fine. The suites and their floors are the files in scripts/test-floors/redact-portable/, one per
# suite (scripts/lib-test-floors.sh): the PR that adds a suite adds its file, and raising a floor
# edits only that suite's file. A floor counts only the tests that build on every platform this
# runs on (Windows included), so moving a test behind an Apple-only guard means lowering it.
# Gates the macOS test job and the windows-core job in ci.yml (CHE-136).
# scripts/test-check-test-floors.sh tests this script against a stub swift.
#
# Usage: scripts/check-redact-portable-tests.sh [filter]
# The filter argument exists only to prove the guard: a filter that matches nothing must fail.
cd "$(dirname "$0")/.." || exit 1
. scripts/lib-test-floors.sh
floors=$(floors_list scripts/test-floors/redact-portable) || exit 1
# On Windows the Cookie differential fuzz takes about 21 minutes (CHE-180 grew its inputs), which
# pushed windows-core past its 30-minute limit, so there it runs in its own windows-cookie-fuzz job
# through scripts/run-slow-suite.sh (CHE-251). macOS still runs it here.
# The over-floor warning only where the floors are the real count: on macOS the PDFKit and ImageIO
# tests run too, so three suites always come out over floors that Windows cannot meet.
notes=scripts/test-floors/redact-portable
case "$(uname -s)" in
  MINGW*|MSYS*|CYGWIN*) floors=$(printf '%s\n' "$floors" | grep -v '^CookieChainDifferentialTests ') ;;
  Darwin) notes= ;;
esac
filter="${1:-$(floors_filter CheapshotPortableTests "$floors")}"
log="${TMPDIR:-/tmp}/cheapshot-redact-portable-tests.$$.log"

swift test --filter "$filter" >"$log" 2>&1
status=$?
cat "$log"

# The largest "Executed N tests" line is the selected-tests total for the portable bundle
# (the Apple-only bundles, present on macOS, report 0).
executed=$(sed -n 's/.*Executed \([0-9][0-9]*\) tests\{0,1\},.*/\1/p' "$log" | sort -n | tail -n 1)
# The fail-closed property itself must be among the tests that passed, by name. XCTest names the
# case "-[Module.Suite test]" on macOS and "Suite.test" on Windows and Linux; accept both.
if grep -Eq "Test Case '.*RedactOutcomeTests[ .]testNoWritableOutcomeWithoutAllThreeGates\]?' passed" "$log"; then gate=yes; else gate=no; fi

counts=$(floors_short "$floors" "$log" "$notes")
rm -f "$log"
printf '%s\n' "$counts" | sed '$d'
short=$(printf '%s\n' "$counts" | sed -n '$s/^short://p')

echo "== redact portable tests: exit $status, executed ${executed:-0}, testNoWritableOutcomeWithoutAllThreeGates passed: $gate"
[ "$status" -eq 0 ] || { echo "FAIL: swift test exited $status"; exit 1; }
[ "${executed:-0}" -gt 0 ] || { echo "FAIL: no tests ran"; exit 1; }
[ -z "$short" ] || { echo "FAIL: suites under their floor:$short"; exit 1; }
[ "$gate" = yes ] || { echo "FAIL: testNoWritableOutcomeWithoutAllThreeGates did not pass"; exit 1; }
echo "ok: ${executed} redact portable tests ran and passed, every suite at its floor, the three-gate test among them"
