#!/bin/sh
# Runs the redaction tests (golden cases, redactor, validators, rule files and their error text, rule catalog, markup decoding)
# and the ledger suites (CHE-48), and fails unless
# they really ran: swift test exits 0 when a filter matches nothing, so the exit code alone
# proves nothing. Used as the gating step of the windows-core job in ci.yml; runs on macOS too.
#
# The suites and their floors are the files in scripts/test-floors/redaction/, one per suite
# (scripts/lib-test-floors.sh): add a file to add a suite, raise its number to guard new tests.
# Each suite must run at least its floor, so a suite that goes missing fails even when the total
# looks fine. scripts/test-check-test-floors.sh tests this script against a stub swift.
#
# Usage: scripts/check-redaction-tests.sh [filter]
# The filter argument exists only to prove the guard: a filter that matches nothing must fail.
cd "$(dirname "$0")/.." || exit 1
. scripts/lib-test-floors.sh
floors=$(floors_list scripts/test-floors/redaction) || exit 1
filter="${1:-$(floors_filter CheapshotPortableTests "$floors")}"
log="${TMPDIR:-/tmp}/cheapshot-redaction-tests.$$.log"

swift test --filter "$filter" >"$log" 2>&1
status=$?
cat "$log"

# The largest "Executed N tests" line is the selected-tests total for the portable bundle
# (the Apple-only bundles, present on macOS, report 0).
executed=$(sed -n 's/.*Executed \([0-9][0-9]*\) tests\{0,1\},.*/\1/p' "$log" | sort -n | tail -n 1)
# XCTest names the case "-[Module.GoldenTests testGoldenCases]" on macOS and
# "GoldenTests.testGoldenCases" on Windows and Linux; accept both.
if grep -Eq "Test Case '.*GoldenTests[ .]testGoldenCases\]?' passed" "$log"; then golden=yes; else golden=no; fi
counts=$(floors_short "$floors" "$log" scripts/test-floors/redaction)
rm -f "$log"
printf '%s\n' "$counts" | sed '$d'
short=$(printf '%s\n' "$counts" | sed -n '$s/^short://p')

echo "== redaction tests: exit $status, executed ${executed:-0}, testGoldenCases passed: $golden"
[ "$status" -eq 0 ] || { echo "FAIL: swift test exited $status"; exit 1; }
[ "${executed:-0}" -gt 0 ] || { echo "FAIL: no tests ran"; exit 1; }
[ -z "$short" ] || { echo "FAIL: suites under their floor:$short"; exit 1; }
[ "$golden" = yes ] || { echo "FAIL: testGoldenCases did not pass"; exit 1; }
echo "ok: ${executed} redaction tests ran and passed, every suite at its floor, golden cases among them"
