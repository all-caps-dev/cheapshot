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
printf '#!/bin/sh\ncat "$STUB_LOG"\nexit "${STUB_EXIT:-0}"\n' >"$stub/swift"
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

fail=0
# expect <pass|fail> <label> <script and its arguments, split on spaces> [exit status of swift]
expect() {
  if STUB_LOG="$stub/log" STUB_EXIT="${4:-0}" PATH="$stub:$PATH" sh $3 >"$stub/out" 2>&1; then got=pass; else got=fail; fi
  [ "$got" = "$1" ] || { echo "FAIL: $2 ($3): want $1, got $got"; sed 's/^/    /' "$stub/out" | tail -n 5; fail=1; }
}

r=scripts/check-redaction-tests.sh
golden="-[CheapshotPortableTests.GoldenTests testGoldenCases]"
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

# --log (macOS test-core): the same checks against a saved swift test log, with no swift test of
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
