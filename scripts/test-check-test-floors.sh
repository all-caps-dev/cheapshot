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
# expect <pass|fail> <label> <script> [exit status of swift]
expect() {
  if STUB_LOG="$stub/log" STUB_EXIT="${4:-0}" PATH="$stub:$PATH" sh "$3" >"$stub/out" 2>&1; then got=pass; else got=fail; fi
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
