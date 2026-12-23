#!/bin/sh
# Tests for scripts/check-redaction-tests.sh and scripts/check-redact-portable-tests.sh: each suite
# in scripts/test-floors/<group>/ is a minimum, read from its own file, so parallel PRs that raise
# different suites never edit the same line. Runs both scripts against a stub swift that prints a
# canned XCTest log built from the real floor files; no Swift build needed.
set -e
cd "$(dirname "$0")/.."

stub=$(mktemp -d "${TMPDIR:-/tmp}/test-check-test-floors.XXXXXX")
# Floor files this test writes into the real tree go too, even when the run is interrupted.
bad=scripts/test-floors/redaction/ZZTypoTests
misnamed=scripts/test-floors/redaction/ZZMisnamedTest
trap 'rm -rf "${stub:?}"; rm -f "${bad:?}" "${misnamed:?}"' EXIT
# dash (/bin/sh on Ubuntu) skips the EXIT trap when a signal kills it; turn signals into an exit.
trap 'exit 129' HUP; trap 'exit 130' INT; trap 'exit 143' TERM
# The stub swift prints $STUB_LOG and exits $STUB_EXIT; the stub uname reports Darwin.
# With $STUB_LIST set (the redaction gate's cases), it acts like Windows SwiftPM for the batched
# runs: "swift test list" prints $STUB_LIST and exits $STUB_LIST_EXIT, and "swift test --filter F"
# fails with error 206 when the names F matches in $STUB_LIST, one separator each, pass 32,767
# characters, else prints only the $STUB_LOG blocks of the suites named in F, with their own total.
# Each --filter is appended to $STUB_CALLS when that is set. A --filter naming $STUB_FAIL_SUITE
# exits 1, so one batch can fail while the others pass.
cat >"$stub/swift" <<'STUB'
#!/bin/sh
if [ "$1 $2" = "test list" ]; then
  [ -z "${STUB_LIST:-}" ] || cat "$STUB_LIST"
  exit "${STUB_LIST_EXIT:-0}"
fi
filter=; prev=
for a in "$@"; do [ "$prev" != --filter ] || filter=$a; prev=$a; done
[ -z "${STUB_CALLS:-}" ] || printf '%s\n' "$filter" >>"$STUB_CALLS"
[ -n "${STUB_LIST:-}" ] || { cat "$STUB_LOG"; exit "${STUB_EXIT:-0}"; }
chars=$(/usr/bin/grep -E -e "$filter" "$STUB_LIST" | awk '{ n += length($0) + 1 } END { print n + 0 }')
if [ "$chars" -gt 32767 ]; then
  echo "error: Error Domain=NSCocoaErrorDomain Code=258 \"The file name is invalid.\" (WindowsError Code=206, $chars characters)"
  exit 1
fi
suites=$(printf '%s' "$filter" | sed -n 's/^[^(]*(\(.*\))$/\1/p')
awk -v want="|$suites|" '
  function keep(s) { return index(want, "|" s "|") > 0 }
  /^Test Suite / { s = $0; sub(/^Test Suite .?/, "", s); sub(/\047.*/, "", s); on = keep(s); after = 1; if (on) print; next }
  /Executed [0-9]+ tests?,/ { if (after && on) { print; match($0, /Executed [0-9]+/); total += substr($0, RSTART + 9, RLENGTH - 9) }
                              after = 0; next }
  /^Test Case / { c = $0; sub(/^Test Case .(-\[)?/, "", c); sub(/^CheapshotPortableTests\./, "", c); sub(/[ .].*/, "", c)
                  if (keep(c)) print; next }
  { print }
  END { printf "\t Executed %d tests, with 0 failures (0 unexpected) in 9.0 (9.0) seconds\n", total }' "$STUB_LOG"
case "|$suites|" in *"|${STUB_FAIL_SUITE:-}|"*) [ -z "${STUB_FAIL_SUITE:-}" ] || exit 1 ;; esac
exit "${STUB_EXIT:-0}"
STUB
printf '#!/bin/sh\necho Darwin\n' >"$stub/uname"
chmod +x "$stub/swift" "$stub/uname"

# floor_of <file>: the number in a floor file, comments dropped.
floor_of() { sed 's/#.*//' "$1" | tr -d ' \t\r\n'; }

# make_log <group> <named case> <adjust>: one passing suite block per floor file, each with exactly
# its floor of tests, plus the named test case passing. <adjust> changes one suite:
# "Suite:+N" or "Suite:-N" changes its count, "Suite:drop" leaves it out, "Suite:skip" reports one
# of its floor's tests as skipped (so it really ran one under), "none" changes nothing.
make_log() {
  group="$1"; named="$2"; adjust="$3"; total=0
  : >"$stub/log"
  for f in scripts/test-floors/"$group"/*Tests; do
    s=$(basename "$f"); n=$(floor_of "$f"); skipped=0
    case "$adjust" in
      "$s:drop") continue ;;
      "$s:skip") skipped=1 ;;
      "$s:+"*) n=$((n + ${adjust#*:+})) ;;
      "$s:-"*) n=$((n - ${adjust#*:-})) ;;
    esac
    total=$((total + n))
    printf "Test Suite '%s' started at 2026-12-03 00:00:00.000\n" "$s" >>"$stub/log"
    printf "Test Suite '%s' passed at 2026-12-03 00:00:01.000.\n" "$s" >>"$stub/log"
    printf '\t Executed %s tests, with %s tests skipped and 0 failures (0 unexpected) in 1.0 (1.0) seconds\n' "$n" "$skipped" >>"$stub/log"
  done
  printf "Test Case '%s' passed (0.001 seconds).\n" "$named" >>"$stub/log"
  printf '\t Executed %s tests, with 0 failures (0 unexpected) in 9.0 (9.0) seconds\n' "$total" >>"$stub/log"
}

# make_list: what "swift test list" prints for the redaction floor files, each suite its floor of
# test names, padded so that one filter over them all passes the Windows limit (the real list did
# at 32,969 characters, CHE-807) and the stub fails it with error 206.
make_list() {
  : >"$stub/list"
  for f in scripts/test-floors/redaction/*Tests; do
    s=$(basename "$f"); n=$(floor_of "$f"); i=0
    while [ "$i" -lt "$n" ]; do
      i=$((i + 1))
      printf 'CheapshotPortableTests.%s/testAWindowsCommandLineHoldsEveryMatchedTestName%04d\n' "$s" "$i" >>"$stub/list"
    done
  done
  printf 'CheapshotPortableTests.NotAFloorSuiteTests/testNotInAnyBatch\nCheapshotCoreTests.OtherTests/testOther\n' >>"$stub/list"
}

fail=0
# Settings the cases below set for themselves: one left in the caller's environment would skew them.
unset CHEAPSHOT_REDACTION_BATCH_CHARS STUB_LIST_EXIT STUB_FAIL_SUITE STUB_CALLS
# expect <pass|fail> <label> <script and its arguments, split on spaces> [exit status of swift]
# $list, when set, is the stub's swift test list output (the redaction gate's cases).
expect() {
  if STUB_LOG="$stub/log" STUB_EXIT="${4:-0}" STUB_LIST="${list:-}" STUB_CALLS="$stub/calls" PATH="$stub:$PATH" sh $3 >"$stub/out" 2>&1; then got=pass; else got=fail; fi
  [ "$got" = "$1" ] || { echo "FAIL: $2 ($3): want $1, got $got"; sed 's/^/    /' "$stub/out" | tail -n 5; fail=1; }
}

r=scripts/check-redaction-tests.sh
golden="-[CheapshotPortableTests.GoldenTests testGoldenCases]"
make_list; list="$stub/list"
chars=$(awk '/^CheapshotPortableTests\./ { n += length($0) + 1 } END { print n }' "$list")
[ "$chars" -gt 32767 ] || { echo "FAIL: the stub list is $chars characters, not past the Windows limit"; fail=1; }
make_log redaction "$golden" none;                     expect pass "every suite at its floor" $r
make_log redaction "$golden" RedactorTests:+3;          expect pass "a suite over its floor (floors are minimums)" $r
rf=$(floor_of scripts/test-floors/redaction/RedactorTests)   # read, not written in, so raising that floor never breaks this test
/usr/bin/grep -q "^::warning::RedactorTests ran $((rf + 3)) tests, floor $rf\\. .*scripts/test-floors/redaction/RedactorTests" "$stub/out" || { echo "FAIL: a redaction suite over its floor printed no ::warning::"; fail=1; }
make_log redaction "$golden" none;                     expect pass "every suite at its floor, again" $r
if /usr/bin/grep -q '::warning::' "$stub/out"; then echo "FAIL: a ::warning:: with every suite at its floor"; fail=1; fi
make_log redaction "$golden" RedactorTests:-1;          expect fail "a suite one under its floor" $r
make_log redaction "$golden" IPAddressTests:drop;       expect fail "a whole suite missing" $r
make_log redaction "$golden" none;                      expect fail "swift test exited 1" $r 1
make_log redaction "GoldenTests.testOther" none;        expect fail "testGoldenCases did not pass" $r
make_log redaction "GoldenTests.testGoldenCases" none;  expect pass "Windows/Linux case naming" $r

# Batches (CHE-807): Windows SwiftPM puts every matched test name on one command line, capped at
# 32,767 characters. One filter over every suite fails there, as the stub shows; the batches pass,
# each under the budget, and between them run every floor suite exactly once.
make_log redaction "$golden" none
all=$(. scripts/lib-test-floors.sh; floors_filter CheapshotPortableTests "$(floors_list scripts/test-floors/redaction)")
expect fail "one filter over every suite (error 206)" "$r $all"
/usr/bin/grep -q 'WindowsError Code=206' "$stub/out" || { echo "FAIL: one filter over every suite failed for another reason"; fail=1; }
# check_batches <budget> <label>: the last run's batches each stay under <budget> (unless one suite
# is bigger alone), number more than one, and name each floor suite exactly once.
check_batches() {
  awk -v budget="$1" -v label="$2" '/^== batch: / { b++; if ($3 + 0 > budget + 0 && index($NF, "|")) { print "FAIL: " label ": batch over budget: " $0; bad = 1 } }
    END { if (b < 2) { print "FAIL: " label ": " b + 0 " batch(es), want 2 or more"; bad = 1 }; exit bad }' "$stub/out" || fail=1
  want=$(ls scripts/test-floors/redaction | sort | paste -sd ' ' -)
  got=$(sed -n 's/^CheapshotPortableTests\.(\(.*\))$/\1/p' "$stub/calls" | tr '|' '\n' | sort | paste -sd ' ' -)
  [ "$got" = "$want" ] || { echo "FAIL: $2: the batches ran [$got], want each floor suite once [$want]"; fail=1; }
}
: >"$stub/calls"; expect pass "every suite at its floor, in batches" $r
check_batches 16000 "default budget"
# The batch totals add up to every suite's floor (the stub runs each suite at exactly its floor).
total=$(cat scripts/test-floors/redaction/* | sed 's/#.*//' | awk '{ n += $1 } END { print n }')
/usr/bin/grep -q "executed $total," "$stub/out" || { echo "FAIL: the batches did not add up to executed $total"; fail=1; }
# swift test failing in one batch fails the run, whichever batch it is.
for s in CookieChainTests ValidatorsTests; do
  export STUB_FAIL_SUITE=$s; expect fail "swift test failed in the batch with $s only" $r; unset STUB_FAIL_SUITE
done
: >"$stub/calls"
# Exported, not prefixed: sh may keep or drop an assignment written before a function call.
export CHEAPSHOT_REDACTION_BATCH_CHARS=2500
expect pass "a small budget: more batches, still every suite" $r
check_batches 2500 "budget 2500"
CHEAPSHOT_REDACTION_BATCH_CHARS=0; expect fail "a budget of 0" $r
unset CHEAPSHOT_REDACTION_BATCH_CHARS
make_log redaction "$golden" RuleFileTests:-1;          expect fail "a suite one under its floor, in a later batch" $r
make_log redaction "$golden" none
export STUB_LIST_EXIT=1; expect fail "swift test list failed" $r; unset STUB_LIST_EXIT
: >"$stub/empty-list"; list="$stub/empty-list"
expect fail "swift test list named no tests" $r
/usr/bin/grep -q 'named no CheapshotPortableTests tests' "$stub/out" || { echo "FAIL: an empty test list failed for another reason"; fail=1; }
list=
# --log (linux-portable): the floors against the Portable tests step's log. The stub swift fails,
# so a pass proves no second swift test ran.
make_log redaction "GoldenTests.testGoldenCases" none
if STUB_LOG=/dev/null STUB_EXIT=1 PATH="$stub:$PATH" sh $r --log "$stub/log" >"$stub/out" 2>&1; then :; else echo "FAIL: redaction --log: every suite at its floor failed"; sed 's/^/    /' "$stub/out" | tail -n 5; fail=1; fi
make_log redaction "GoldenTests.testGoldenCases" IPAddressTests:drop
if STUB_LOG=/dev/null STUB_EXIT=1 PATH="$stub:$PATH" sh $r --log "$stub/log" >"$stub/out" 2>&1; then echo "FAIL: redaction --log: a whole suite missing passed"; fail=1; fi

p=scripts/check-redact-portable-tests.sh
gate="-[CheapshotPortableTests.RedactOutcomeTests testNoWritableOutcomeWithoutAllThreeGates]"
make_log redact-portable "$gate" none;                        expect pass "every suite at its floor" $p
make_log redact-portable "$gate" OutputNamingTests:+2;        expect pass "a suite over its floor (floors are minimums)" $p
# On macOS (the stub uname) the portable floors leave out the Apple-only tests: no warning there.
if /usr/bin/grep -q '::warning::' "$stub/out"; then echo "FAIL: the portable gate warned on macOS"; fail=1; fi
make_log redact-portable "$gate" OutputNamingTests:-1;        expect fail "a suite one under its floor" $p
make_log redact-portable "$gate" FlatPDFWriterTests:drop;     expect fail "a whole suite missing" $p
make_log redact-portable "$gate" none;                        expect fail "swift test exited 1" $p 1
make_log redact-portable "RedactOutcomeTests.testOther" none; expect fail "the three-gate test did not pass" $p
# A skipped test does not count toward a floor: XCTest reports floor tests executed, one skipped.
make_log redact-portable "$gate" BlankCheckTests:skip
expect fail "a skipped test counted toward a floor" $p

# --log (macOS test-portable): the same checks against a saved swift test log, with no swift test of
# its own. The stub swift exits 1 here, so a run that called it would fail every case.
expect_log() {
  if STUB_LOG=/dev/null STUB_EXIT=1 PATH="$stub:$PATH" sh $p --log "$3" >"$stub/out" 2>&1; then got=pass; else got=fail; fi
  [ "$got" = "$1" ] || { echo "FAIL: --log $2: want $1, got $got"; sed 's/^/    /' "$stub/out" | tail -n 5; fail=1; }
}
make_log redact-portable "$gate" none;                        expect_log pass "every suite at its floor" "$stub/log"
make_log redact-portable "$gate" FlatPDFWriterTests:drop;     expect_log fail "a whole suite missing" "$stub/log"
make_log redact-portable "$gate" OutputNamingTests:-1;        expect_log fail "a suite one under its floor" "$stub/log"
make_log redact-portable "RedactOutcomeTests.testOther" none; expect_log fail "the three-gate test did not pass" "$stub/log"
make_log redact-portable "$gate" BlankCheckTests:skip;        expect_log fail "a skipped test counted toward a floor" "$stub/log"
expect_log fail "no log file" "$stub/no-such.log"
: >"$stub/empty.log"; expect_log fail "an empty log" "$stub/empty.log"
# A failed test case fails --log even when every suite reaches its floor (failed suites still count).
make_log redact-portable "$gate" none
printf "Test Case '-[CheapshotPortableTests.BlankCheckTests testBlank]' failed (0.001 seconds).\n" >>"$stub/log"
expect_log fail "a failed test case in the log" "$stub/log"
make_log redact-portable "$gate" none
printf "Test Suite 'CheapshotCoreTests.xctest' failed at 2026-12-03 00:00:02.000.\n" >>"$stub/log"
expect_log fail "a failed suite in the log" "$stub/log"
make_log redact-portable "$gate" none
printf "error: Exited with unexpected signal code 6\n" >>"$stub/log"
expect_log fail "a test process killed by a signal" "$stub/log"
make_log redact-portable "$gate" none
printf '\t Executed 3 tests, with 1 failure (1 unexpected) in 1.0 (1.0) seconds\n' >>"$stub/log"
expect_log fail "an unexpected failure in a summary line" "$stub/log"
# An XCTExpectFailure elsewhere in the run counts in the failure total but prints no failed-case
# line, so it passes. An ordinary assertion failure prints the same summary plus a failed-case
# line, which the "a failed test case in the log" case above already fails on.
make_log redact-portable "$gate" none
printf '\t Executed 3 tests, with 1 failure (0 unexpected) in 1.0 (1.0) seconds\n' >>"$stub/log"
expect_log pass "an expected failure (summary count, no failed-case line)" "$stub/log"
# A class whose name only ends in RedactOutcomeTests does not stand in for the three-gate test.
make_log redact-portable "-[CheapshotCoreTests.LegacyRedactOutcomeTests testNoWritableOutcomeWithoutAllThreeGates]" none
expect_log fail "the three-gate test from a look-alike class" "$stub/log"
# A relative --log path is read from the caller's directory.
make_log redact-portable "$gate" none
if (cd "$stub" && STUB_LOG=/dev/null STUB_EXIT=1 PATH="$stub:$PATH" sh "$OLDPWD/$p" --log log >"$stub/out" 2>&1); then :; else echo "FAIL: --log with a relative path"; sed 's/^/    /' "$stub/out" | tail -n 5; fail=1; fi
if STUB_LOG=/dev/null PATH="$stub:$PATH" sh $p --log >"$stub/out" 2>&1; then echo "FAIL: --log with no file passed"; fail=1; fi
make_log redact-portable "$gate" none
STUB_LOG=/dev/null STUB_EXIT=1 PATH="$stub:$PATH" sh $p --log "$stub/log" >/dev/null 2>&1 || true
[ -f "$stub/log" ] || { echo "FAIL: --log deleted the log it read"; fail=1; }

# Windows and Linux XCTest (swift-corelibs) say "1 test" and "1 test skipped" in the singular
# (CHE-330): the skip still comes off the count. BlankCheckTests reports its floor executed, one
# of them skipped, in that phrasing.
make_log redact-portable "$gate" none
bf=$(floor_of scripts/test-floors/redact-portable/BlankCheckTests)
sed "/Suite 'BlankCheckTests' passed/{n;s/with 0 tests skipped/with 1 test skipped/;}" "$stub/log" >"$stub/log.1" && mv "$stub/log.1" "$stub/log"
expect fail "a skipped test in singular phrasing counted toward a floor" $p
/usr/bin/grep -q "BlankCheckTests: ran $((bf - 1)), floor $bf" "$stub/out" || { echo "FAIL: singular skip phrasing was not subtracted"; fail=1; }
printf "Test Suite 'OneTests' passed at 2026-12-03 00:00:01.000.\n\t Executed 1 test, with 1 test skipped and 0 failures (0 unexpected) in 0.1 (0.1) seconds\n" >"$stub/one"
( . scripts/lib-test-floors.sh; [ "$(suite_count OneTests "$stub/one")" = 0 ] ) || { echo "FAIL: suite_count kept a test skipped as \"1 test, with 1 test skipped\""; fail=1; }

# The slow suites' floors (CHE-389): scripts/run-slow-suite.sh <Suite> reads its floor from
# scripts/test-floors/slow/<Suite>, so ci.yml and ios-core.yml carry no floor of their own.
rs=scripts/run-slow-suite.sh
# slow_log <Suite> <count> [skipped]: one suite block, as XCTest prints it.
slow_log() {
  printf "Test Suite '%s' passed at 2026-12-03 00:00:01.000.\n\t Executed %s tests, with %s tests skipped and 0 failures (0 unexpected) in 1.0 (1.0) seconds\n" "$1" "$2" "${3:-0}" >"$stub/log"
}
for f in scripts/test-floors/slow/*Tests; do
  n=$(floor_of "$f"); suite=$(basename "$f")
  slow_log "$suite" "$n";             expect pass "$suite at its floor file's $n" "$rs $suite"
  STUB_LOG="$stub/log" PATH="$stub:$PATH" sh $rs "$suite" >"$stub/out" 2>&1 || true
  /usr/bin/grep -q "floor $n\$" "$stub/out" || { echo "FAIL: $rs $suite did not take its floor from $f"; fail=1; }
  slow_log "$suite" $((n - 1));       expect fail "$suite one under its floor file" "$rs $suite"
  slow_log "$suite" "$n" 1;           expect fail "$suite with a skipped test counted toward its floor file" "$rs $suite"
done
slow_log OCRBandingTests 1
expect pass "an explicit floor still wins (windows-cookie-fuzz)" "$rs OCRBandingTests 1"
expect fail "a suite with no floor file" "$rs ZZNoFloorFileTests"
/usr/bin/grep -q 'no floor file' "$stub/out" || { echo "FAIL: a suite with no floor file failed for another reason"; fail=1; }
expect fail "a module given without a floor" "$rs OCRBandingTests CheapshotPortableTests"

# Linux SwiftPM --parallel --verbose reports one method at a time. Exercise both
# gates, including the two named methods, using the actual floors.
parallel_fixture() {
  ( . scripts/lib-test-floors.sh; floors_list "scripts/test-floors/$1" ) | awk -v named="$2" -v mode="$3" '
    function report(s, m) {
      print "Test Suite \047Selected tests\047 started at 00:00"
      print "Test Suite \047" s "\047 started at 00:00"
      print "Test Case \047" s "." m "\047 started at 00:00"
      print "Test Case \047" s "." m "\047 passed (0.001 seconds)"
      print "Test Suite \047" s "\047 passed at 00:01"
      skipped = ((m == "test1" && mode == "skip") || (s "." m == named && mode == "sentinel")) ? "1 test skipped and " : ""
      summary = "\t Executed 1 test, with " skipped "0 failures (0 unexpected) in 0.001 (0.001) seconds"
      if (m != "test1" || mode != "partial") print summary
      print "Test Suite \047Selected tests\047 passed at 00:01"
      print summary
      if (s "." m == named && mode == "sentinel") {
        print "Test Suite \047" s "\047 passed at 00:02"
        print "  Executed 1 test, with 0 failures (0 unexpected) in 0.001 seconds"
      }
    }
    $1 == "CookieChainDifferentialTests" { next }
    { for (i = 1; i <= $2; i++) report($1, "test" i)
      if (mode == "repeat") report($1, "test1") }
    END { split(named, parts, /[.]/); if (mode != "missing") report(parts[1], parts[2]) }
  ' >"$stub/log"
}
printf '#!/bin/sh\necho Linux\n' >"$stub/uname"
for group in redaction redact-portable; do
  script=$r; named=GoldenTests.testGoldenCases
  if [ "$group" = redact-portable ]; then script=$p; named=RedactOutcomeTests.testNoWritableOutcomeWithoutAllThreeGates; fi
  for mode in repeat skip partial missing sentinel; do
    parallel_fixture "$group" "$named" "$mode"
    want=fail; [ "$mode" != repeat ] || want=pass
    expect "$want" "parallel $group $mode" "$script --parallel-log $stub/log" 1
    case $mode in
      skip|partial) grep -q 'suites under their floor' "$stub/out" || { echo "FAIL: $mode did not fail a floor"; fail=1; } ;;
      missing|sentinel) grep -q 'no completed parallel report' "$stub/out" || { echo "FAIL: missing named report not caught"; fail=1; } ;;
    esac
    if [ "$mode" = repeat ]; then
      if grep '^::warning::' "$stub/out" | grep -v "^::warning::${named%%.*} "; then
        echo "FAIL: repeated methods counted twice"; fail=1
      fi
      printf "Test Suite 'OtherTests' failed at 00:02\n" >>"$stub/log"
      expect fail "parallel $group failed suite" "$script --parallel-log $stub/log" 1
    fi
  done
done
# Counts from one parallel log must not answer for another, and an unreadable format says so.
parallel_fixture redaction GoldenTests.testGoldenCases repeat
got=$( . scripts/lib-test-floors.sh; read_parallel_log "$stub/log" GoldenTests.testGoldenCases
  echo "$(suite_count GoldenTests "$stub/log") $(suite_count GoldenTests "$stub/other" 2>/dev/null)" )
case $got in [1-9]*" 0") ;; *) echo "FAIL: parallel counts for the log read and another log: $got"; fail=1 ;; esac
printf "Test Case 'GoldenTests.testGoldenCases' passed (0.001 seconds)\n" >"$stub/log"
expect fail "parallel format not understood" "$r --parallel-log $stub/log" 1
grep -q 'no parallel report could be read' "$stub/out" || { echo "FAIL: unread parallel format not named"; fail=1; }
printf '#!/bin/sh\necho Darwin\n' >"$stub/uname"

# A floor file must hold one whole number, so a typo cannot turn a floor into 0.
make_log redaction "$golden" none
printf "Test Suite 'ZZTypoTests' passed at 2026-12-03 00:00:01.000.\n\t Executed 10 tests, with 0 failures (0 unexpected) in 1.0 (1.0) seconds\n" >>"$stub/log"
for v in 1O '' '-3' '1 5' '1\n5'; do
  printf '%b\n' "$v" >"$bad"
  expect fail "a floor file holding '$v'" $r
done
rm -f "${bad:?}"

# A floor file whose name does not end in Tests fails instead of dropping its suite silently. The
# log runs that suite in full, so only the name check can fail it.
make_log redaction "$golden" none
printf "Test Suite 'ZZMisnamedTest' passed at 2026-12-03 00:00:01.000.\n\t Executed 10 tests, with 0 failures (0 unexpected) in 1.0 (1.0) seconds\n" >>"$stub/log"
printf '5\n' >"$misnamed"
expect fail "a floor file named without the Tests ending" $r
/usr/bin/grep -q 'not a test class name ending in Tests' "$stub/out" || { echo "FAIL: misnamed floor file failed for another reason"; fail=1; }
rm -f "${misnamed:?}"

[ "$fail" -eq 0 ] || exit 1
echo "ok: test floors are per-suite minimums from scripts/test-floors/"
