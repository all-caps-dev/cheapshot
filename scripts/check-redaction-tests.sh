#!/bin/sh
# Runs the redaction tests (golden cases, redactor, validators, rule files and their error text, rule catalog, markup decoding)
# and the ledger suites (CHE-48), and fails unless
# they really ran: swift test exits 0 when a filter matches nothing, so the exit code alone
# proves nothing. Used as the gating step of the windows-core job in windows-weekly.yml and in the
# linux-portable job in ci.yml; runs on macOS too.
#
# The suites and their floors are the files in scripts/test-floors/redaction/, one per suite
# (scripts/lib-test-floors.sh): add a file to add a suite, raise its number to guard new tests.
# Each suite must run at least its floor, so a suite that goes missing fails even when the total
# looks fine. scripts/test-check-test-floors.sh tests this script against a stub swift.
#
# The suites run in batches, one swift test --filter each (see "budget" below), because Windows
# cannot take them all on one command line.
#
# Usage: scripts/check-redaction-tests.sh [filter]
#        scripts/check-redaction-tests.sh --log <file>
#        scripts/check-redaction-tests.sh --parallel-log <file>
# The filter argument exists only to prove the guard: a filter that matches nothing must fail.
# It runs as one batch, with no swift test list.
# --log runs no tests: it checks the floors and the golden cases against <file>, the saved output
# of a swift test run that already ran these suites. linux-portable uses --parallel-log on its Portable
# tests step, so the suites run once there, not twice (the second pass cost about 12 minutes). A
# missing or empty log fails, and so does a failure line in it, as in check-redact-portable-tests.sh.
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
floors=$(floors_list scripts/test-floors/redaction) || exit 1
tmp="${TMPDIR:-/tmp}/cheapshot-redaction-tests.$$.log"
trap 'rm -f "${tmp:?}" "$tmp.list" "$tmp.plan" "$tmp.batch"' EXIT
log="$tmp"

# On Windows, SwiftPM turns --filter into every matched test name and passes them all on one
# command line, which Windows caps at 32,767 characters (error 206, "The file name is invalid").
# So swift test list names every test first; a suite costs the length of each name its filter
# matches plus a separator, and suites, in floor-file order, fill a batch until the next one would
# pass the budget. A suite bigger than the budget gets a batch to itself. The budget is about half
# the limit, so a batch can grow a long way before it matters. CHEAPSHOT_REDACTION_BATCH_CHARS
# overrides it, for scripts/test-check-test-floors.sh.
budget="${CHEAPSHOT_REDACTION_BATCH_CHARS:-16000}"
case "$budget" in ''|0*|*[!0-9]*) echo "FAIL: CHEAPSHOT_REDACTION_BATCH_CHARS must be a whole number from 1, is '$budget'"; exit 1 ;; esac
if [ -n "$from_log" ]; then
  # The step that wrote the log already failed on a nonzero swift test exit; the same failure
  # lines check-redact-portable-tests.sh --log reads still fail here. The largest "Executed N
  # tests" line is the whole run's total.
  log="$from_log"; status=0
  if grep -Eq "Test (Case|Suite) '.*' failed|\([1-9][0-9]* unexpected\)|Exited with .*signal code" "$log"; then status=1; fi
  executed=$(sed -n 's/.*Executed \([0-9][0-9]*\) tests\{0,1\},.*/\1/p' "$log" | sort -n | tail -n 1)
  executed=${executed:-0}
elif [ -n "${1:-}" ]; then
  printf '%s\n' "$1" >"$log.plan"
else
  swift test list >"$log.list" 2>&1
  s=$?
  [ "$s" -eq 0 ] || { cat "$log.list"; echo "FAIL: swift test list exited $s"; exit 1; }
  # Each plan line is "<characters> <Suite|Suite|...>". A floor suite missing from the list still
  # gets a batch (cost 0), runs 0 tests and fails its floor below, as when one filter ran them all.
  # The list path goes through the environment: awk -v would turn the backslashes of a Windows
  # TMPDIR (D:\a\_temp) into escape sequences.
  plan=$(printf '%s\n' "$floors" | LIST="$log.list" awk -v budget="$budget" '
    BEGIN { list = ENVIRON["LIST"]; while ((getline l < list) > 0) { sub(/\r$/, "", l); if (l ~ /^CheapshotPortableTests\.[A-Za-z0-9_]+\//) names[++n] = l } }
    # The same unanchored regex the batch filter uses, so a name it over-matches is counted too.
    function cost(s,   i, c) { c = 0; for (i = 1; i <= n; i++) if (names[i] ~ ("CheapshotPortableTests.(" s ")")) c += length(names[i]) + 1; return c }
    NF { c = cost($1)
         if (batch != "" && used + c > budget) { print used, batch; batch = ""; used = 0 }
         batch = batch (batch == "" ? "" : "|") $1; used += c }
    END { if (n == 0) exit 3
          if (batch != "") print used, batch }')
  [ -n "$plan" ] || { cat "$log.list"; echo "FAIL: swift test list named no CheapshotPortableTests tests"; exit 1; }
  : >"$log.plan"
  printf '%s\n' "$plan" | while read -r chars suites; do
    echo "== batch: $chars of $budget characters: $suites"
    printf 'CheapshotPortableTests.(%s)\n' "$suites" >>"$log.plan"
  done
fi

if [ -z "$from_log" ]; then
status=0; executed=0
: >"$log"
while read -r filter; do
  # stdin from /dev/null: the loop reads the plan from stdin, and a child that read it would
  # swallow the later batches.
  swift test --filter "$filter" </dev/null >"$log.batch" 2>&1
  s=$?
  [ "$status" -ne 0 ] || status=$s
  cat "$log.batch"
  # The largest "Executed N tests" line is the selected-tests total for the portable bundle in
  # this batch (the Apple-only bundles, present on macOS, report 0). Each floor suite is named in
  # one batch only, so the totals add up. The filter is unanchored, though: a floor that is a
  # prefix of another floor suite's name (RuleFileTests, RuleFileTestsV2Tests) would run that suite
  # in both batches and count it twice here. None is today. The floors stay right either way,
  # because suite_count takes a suite's largest count, and this total only has to be above 0.
  e=$(sed -n 's/.*Executed \([0-9][0-9]*\) tests\{0,1\},.*/\1/p' "$log.batch" | sort -n | tail -n 1)
  executed=$((executed + ${e:-0}))
  cat "$log.batch" >>"$log"
done <"$log.plan"
fi

# XCTest names the case "-[Module.GoldenTests testGoldenCases]" on macOS and
# "GoldenTests.testGoldenCases" on Windows and Linux; accept both.
if [ "$parallel" = yes ]; then read_parallel_log "$log" GoldenTests.testGoldenCases || exit 1; fi
if grep -Eq "Test Case '.*GoldenTests[ .]testGoldenCases\]?' passed" "$log"; then golden=yes; else golden=no; fi
counts=$(floors_short "$floors" "$log" scripts/test-floors/redaction)
printf '%s\n' "$counts" | sed '$d'
short=$(printf '%s\n' "$counts" | sed -n '$s/^short://p')

echo "== redaction tests: exit $status, executed $executed, testGoldenCases passed: $golden"
[ "$status" -eq 0 ] || { echo "FAIL: swift test exited $status"; exit 1; }
[ "$executed" -gt 0 ] || { echo "FAIL: no tests ran"; exit 1; }
[ -z "$short" ] || { echo "FAIL: suites under their floor:$short"; exit 1; }
[ "$golden" = yes ] || { echo "FAIL: testGoldenCases did not pass"; exit 1; }
if [ -n "$from_log" ]; then
  echo "ok: every redaction suite in $from_log at its floor, golden cases among them"
else
  echo "ok: ${executed} redaction tests ran and passed, every suite at its floor, golden cases among them"
fi
