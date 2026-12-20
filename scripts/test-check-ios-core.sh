#!/bin/sh
# Tests for scripts/check-ios-core.sh, with fake `xcodebuild` and `xcrun` first on PATH, so it
# runs on any Mac (or Linux) with no Simulator runtime. Each case sets what the fakes print and
# checks the script's exit code and output. Proves, among other things, that a run where
# xcodebuild reports 0 tests fails.
set -u
cd "$(dirname "$0")/.."
root="$(pwd)"
work="$(mktemp -d)"
trap 'rm -rf "${work:?}"' EXIT
mkdir -p "$work/bin"

# Fake xcrun: only `xcrun simctl list runtimes|devices available` is used by the script.
cat > "$work/bin/xcrun" <<'EOF'
#!/bin/sh
case "$*" in
  "simctl list runtimes available") cat "$FAKE_DIR/runtimes" ;;
  "simctl list devices available")  cat "$FAKE_DIR/devices" ;;
  *) echo "fake xcrun: unexpected: $*" >&2; exit 9 ;;
esac
EOF
# Fake xcodebuild: builds succeed; `test-without-building` prints $FAKE_DIR/test-out, exits
# with $FAKE_DIR/test-rc, and records its arguments so a case can check the destination.
cat > "$work/bin/xcodebuild" <<'EOF'
#!/bin/sh
case "$1" in
  build|build-for-testing) echo "$*" >> "$FAKE_DIR/build-args"; exit 0 ;;
  test-without-building)
    echo "$*" > "$FAKE_DIR/test-args"
    cat "$FAKE_DIR/test-out"
    exit "$(cat "$FAKE_DIR/test-rc")" ;;
  *) echo "fake xcodebuild: unexpected: $*" >&2; exit 9 ;;
esac
EOF
# Fake grep: for the canImport(AppKit) guard only, exits $FAKE_GREP_RC when it is set; every
# other call (and the guard when it is unset) goes to the real grep.
cat > "$work/bin/grep" <<'FAKEGREP'
#!/bin/sh
case "$*" in
  *"canImport(AppKit)"*) [ -n "${FAKE_GREP_RC:-}" ] && exit "$FAKE_GREP_RC" ;;
esac
exec /usr/bin/grep "$@"
FAKEGREP
chmod +x "$work/bin/xcrun" "$work/bin/xcodebuild" "$work/bin/grep"

U17=11111111-1111-1111-1111-111111111111
U18=22222222-2222-2222-2222-222222222222
UPAD=33333333-3333-3333-3333-333333333333
U16=44444444-4444-4444-4444-444444444444
runtimes_17_18='== Runtimes ==
iOS 17.5 (17.5 - 21F79) - com.apple.CoreSimulator.SimRuntime.iOS-17-5
iOS 18.2 (18.2 - 22C150) - com.apple.CoreSimulator.SimRuntime.iOS-18-2
watchOS 11.2 (11.2 - 22S99) - com.apple.CoreSimulator.SimRuntime.watchOS-11-2'
devices_17_18="== Devices ==
-- iOS 17.5 --
    iPhone 15 ($U17) (Shutdown)
-- iOS 18.2 --
    iPad Air 13-inch (M2) ($UPAD) (Shutdown)
    iPhone 16 Pro ($U18) (Shutdown)
-- watchOS 11.2 --
    Apple Watch Series 10 (46mm) (55555555-5555-5555-5555-555555555555) (Shutdown) "
golden_line='Test Case '"'"'-[CheapshotPortableTests.GoldenTests testGoldenCases]'"'"' passed (0.412 seconds).'
ok_out="Test Suite 'MaskSpanTests' started at 2026-11-25 15:59:59.000.
$golden_line"'
Test Suite '"'"'All tests'"'"' passed at 2026-11-25 16:00:00.000.
	 Executed 1180 tests, with 0 failures (0 unexpected) in 3.1 (3.2) seconds
** TEST EXECUTE SUCCEEDED **'

two_bundles="$golden_line"'
Test Suite '"'"'CheapshotPortableTests.xctest'"'"' passed at 2026-11-27 16:00:00.000.
	 Executed 609 tests, with 0 failures (0 unexpected) in 2.0 (2.0) seconds
Test Suite '"'"'CheapshotCoreTests.xctest'"'"' passed at 2026-11-27 16:00:03.000.
	 Executed 571 tests, with 0 failures (0 unexpected) in 1.0 (1.0) seconds
** TEST EXECUTE SUCCEEDED **'
one_bundle="Test Suite 'GoldenTests' started at 2026-11-27 15:59:59.000.
$golden_line"'
Test Suite '"'"'CheapshotPortableTests.xctest'"'"' passed at 2026-11-27 16:00:00.000.
	 Executed 609 tests, with 0 failures (0 unexpected) in 2.0 (2.0) seconds
** TEST EXECUTE SUCCEEDED **'

pass=0; fail=0
# case <name> <want exit: 0 or nonzero> <CI value> <runtimes> <devices> <test-out> <test-rc> <grep for in output>
case_() {
  name=$1; want=$2; ci=$3
  d="$work/$pass-$fail"; mkdir -p "$d"
  printf '%s\n' "$4" > "$d/runtimes"; printf '%s\n' "$5" > "$d/devices"
  printf '%s\n' "$6" > "$d/test-out"; printf '%s\n' "$7" > "$d/test-rc"
  # $ARGS is word-split on purpose: it holds the flags a case passes (CHE-182).
  # shellcheck disable=SC2086
  out="$(FAKE_DIR="$d" CI="$ci" PATH="$work/bin:$PATH" DERIVED_DATA="$d/dd" sh "$root/scripts/check-ios-core.sh" ${ARGS:-} 2>&1)"
  code=$?
  okcode=0
  if [ "$want" = 0 ]; then [ "$code" -eq 0 ] || okcode=1; else [ "$code" -ne 0 ] || okcode=1; fi
  if [ "$okcode" -eq 0 ] && printf '%s' "$out" | grep -q -- "$8"; then
    pass=$((pass+1)); echo "ok    $name (exit $code)"
  else
    fail=$((fail+1)); echo "FAIL  $name (exit $code, wanted $want, looked for: $8)"; printf '%s\n' "$out" | sed 's/^/      /'
  fi
  LAST_DIR="$d"
}

case_ "1180 tests on iOS 18.2 passes" 0 true "$runtimes_17_18" "$devices_17_18" "$ok_out" 0 "ok: CheapshotCore builds for iOS"
grep -q "id=$U18" "$LAST_DIR/test-args" && { pass=$((pass+1)); echo "ok    picks the iPhone under the newest iOS 17+ runtime"; } \
  || { fail=$((fail+1)); echo "FAIL  destination was: $(cat "$LAST_DIR/test-args")"; }
case_ "the chosen runtime and device are printed" 0 true "$runtimes_17_18" "$devices_17_18" "$ok_out" 0 "iOS 18.2.*$U18"
case_ "0 tests executed fails" 1 true "$runtimes_17_18" "$devices_17_18" \
  "	 Executed 0 tests, with 0 failures (0 unexpected) in 0.000 (0.000) seconds
** TEST EXECUTE SUCCEEDED **" 0 "ran 0 tests"
case_ "no Executed line fails" 1 true "$runtimes_17_18" "$devices_17_18" "** TEST EXECUTE SUCCEEDED **" 0 "ran 0 tests"
case_ "too few tests fails" 1 true "$runtimes_17_18" "$devices_17_18" \
  "	 Executed 12 tests, with 0 failures (0 unexpected) in 0.1 (0.1) seconds" 0 "ran 12 tests"
case_ "xcodebuild failure fails even with a big count" 1 true "$runtimes_17_18" "$devices_17_18" \
  "	 Executed 1180 tests, with 2 failures (0 unexpected) in 3.1 (3.2) seconds
** TEST EXECUTE FAILED **" 65 "exit 65"
# CHE-247: the floor was 187 while about 1180 tests ran, so a mid-sized suite could drop out.
case_ "the old floor of 187 now fails" 1 true "$runtimes_17_18" "$devices_17_18" \
  "$golden_line
	 Executed 190 tests, with 0 failures (0 unexpected) in 3.1 (3.2) seconds" 0 "ran 190 tests"
case_ "the old floor of 140 now fails" 1 true "$runtimes_17_18" "$devices_17_18" \
  "$golden_line
	 Executed 143 tests, with 0 failures (0 unexpected) in 3.1 (3.2) seconds" 0 "ran 143 tests"
case_ "only iOS 16 on CI fails" 1 true "== Runtimes ==
iOS 16.4 (16.4 - 20E247) - com.apple.CoreSimulator.SimRuntime.iOS-16-4" "== Devices ==
-- iOS 16.4 --
    iPhone 14 ($U16) (Shutdown) " "$ok_out" 0 "no iOS 17 or later"
case_ "no runtime on CI fails" 1 true "== Runtimes ==" "== Devices ==" "$ok_out" 0 "no iOS 17 or later"
case_ "no runtime locally builds and says not run" 0 "" "== Runtimes ==" "== Devices ==" "$ok_out" 0 "not run"
case_ "runtime with no iPhone on CI fails" 1 true "$runtimes_17_18" "== Devices ==
-- iOS 18.2 --
    iPad Air 13-inch (M2) ($UPAD) (Shutdown) " "$ok_out" 0 "no iPhone Simulator"

case_ "two bundles with no whole-run line are added up" 0 true "$runtimes_17_18" "$devices_17_18" "$two_bundles" 0 "1180 Core tests pass"
# PR #210 review: skipped tests do not count toward the whole-run floor either, as in the
# per-suite and slow-suite floors. Run 47555975885's sizes: Portable 609 (1 skipped) + Core 571
# (3 skipped) = 1176 that ran.
skip_bundles=$(printf '%s\n' "$two_bundles" | sed 's/Executed 609 tests, with 0 failures/Executed 609 tests, with 1 test skipped and 0 failures/; s/Executed 571 tests, with 0 failures/Executed 571 tests, with 3 tests skipped and 0 failures/')
case_ "skipped tests are left out of the bundle sum" 0 true "$runtimes_17_18" "$devices_17_18" "$skip_bundles" 0 "1176 Core tests pass"
many_skips=$(printf '%s\n' "$two_bundles" | sed 's/Executed 571 tests, with 0 failures/Executed 571 tests, with 200 tests skipped and 0 failures/')
case_ "a run whose skips take it under the floor fails" 1 true "$runtimes_17_18" "$devices_17_18" "$many_skips" 0 "ran 980 tests"
whole_skips="$golden_line
	 Executed 1180 tests, with 200 tests skipped and 0 failures (0 unexpected) in 3.1 (3.2) seconds"
case_ "with no bundle lines, skips are left out too" 1 true "$runtimes_17_18" "$devices_17_18" "$whole_skips" 0 "ran 980 tests"
case_ "one bundle alone is too few" 1 true "$runtimes_17_18" "$devices_17_18" "$one_bundle" 0 "ran 609 tests"

# The canImport(AppKit) guard (PR #51) fails closed: only grep's "no match" (1) passes.
export FAKE_GREP_RC=0
case_ "a canImport(AppKit) match fails" 1 true "$runtimes_17_18" "$devices_17_18" "$ok_out" 0 "not canImport(AppKit)"
export FAKE_GREP_RC=2
case_ "a grep error in the AppKit guard fails" 1 true "$runtimes_17_18" "$devices_17_18" "$ok_out" 0 "guard could not run (grep exit 2)"
export FAKE_GREP_RC=1
case_ "no canImport(AppKit) match passes" 0 true "$runtimes_17_18" "$devices_17_18" "$ok_out" 0 "ok: CheapshotCore builds for iOS"
unset FAKE_GREP_RC

# CHE-182: the split run. --skip leaves slow suites to their own jobs; --suite runs one of them
# against a floor, skipped tests not counted, like scripts/run-slow-suite.sh on macOS.
ARGS="--skip OCRBandingTests --skip MaskDifferentialTests"
case_ "--skip still needs the floor" 0 true "$runtimes_17_18" "$devices_17_18" "$ok_out" 0 "ok: CheapshotCore builds for iOS"
if grep -q -- "-skip-testing:CheapshotPortableTests -skip-testing:CheapshotCoreTests/OCRBandingTests -skip-testing:CheapshotCoreTests/MaskDifferentialTests" "$LAST_DIR/test-args"; then
  pass=$((pass+1)); echo "ok    --skip passes the Portable bundle and each suite to xcodebuild as -skip-testing"
else fail=$((fail+1)); echo "FAIL  --skip test args were: $(cat "$LAST_DIR/test-args")"; fi
case_ "--skip with too few tests still fails" 1 true "$runtimes_17_18" "$devices_17_18" "Test Suite 'MaskSpanTests' started at 2026-11-27 15:59:58.000.
$one_bundle" 0 "ran 609 tests"
ran_anyway="Test Suite 'OCRBandingTests' started at 2026-12-02 23:00:00.000.
$ok_out"
case_ "--skip fails when a skipped suite ran anyway" 1 true "$runtimes_17_18" "$devices_17_18" "$ran_anyway" 0 "OCRBandingTests ran although it was passed to --skip"
ARGS="--skip MaskDifferentialTests"
case_ "--skip passes when another suite ran" 0 true "$runtimes_17_18" "$devices_17_18" "$ran_anyway" 0 "ok: CheapshotCore builds for iOS"
ARGS="--skip OCRBandingTests"
parallel_out="Test suite 'MaskSpanTests' started on 'Clone 1 of iPhone 16 Pro'
$(printf '%s\n' "$ok_out" | sed 1d)"
case_ "--skip fails when the log has no Test Suite lines in the expected form" 1 true "$runtimes_17_18" "$devices_17_18" "$parallel_out" 0 "cannot check --skip"
portable_too="Test Suite 'CheapshotPortableTests.xctest' started at 2026-12-18 16:57:33.000.
$ok_out"
case_ "default mode fails when the Portable bundle ran too" 1 true "$runtimes_17_18" "$devices_17_18" "$portable_too" 0 "a bundle other than CheapshotCoreTests ran here"
ARGS="--skip Bad.Name"
case_ "--skip with a bad suite name is a usage error" 1 true "$runtimes_17_18" "$devices_17_18" "$ok_out" 0 "usage"

# CHE-919: --portable runs only CheapshotPortableTests against its own floor, and the golden cases
# must still pass by name (PR #22 review: a high count is not enough).
ARGS="--portable"
# A real -only-testing:CheapshotPortableTests log names its bundle as it starts (PR #387 review).
portable_ok="Test Suite 'CheapshotPortableTests.xctest' started at 2026-12-18 16:57:33.000.
$(printf '%s\n' "$one_bundle" | sed 's/Executed 609 tests/Executed 1077 tests/')"
case_ "--portable passes with the golden line and enough tests" 0 true "$runtimes_17_18" "$devices_17_18" "$portable_ok" 0 "ok: 1077 CheapshotPortableTests tests pass"
if grep -q -- "-only-testing:CheapshotPortableTests" "$LAST_DIR/test-args"; then
  pass=$((pass+1)); echo "ok    --portable passes the bundle to xcodebuild as -only-testing"
else fail=$((fail+1)); echo "FAIL  --portable test args were: $(cat "$LAST_DIR/test-args")"; fi
no_golden=$(printf '%s\n' "$portable_ok" | grep -v 'testGoldenCases')
case_ "--portable without the golden line fails" 1 true "$runtimes_17_18" "$devices_17_18" "$no_golden" 0 "golden redaction cases did not run"

suite_out="Test Case '-[CheapshotCoreTests.OCRBandingTests testMenlo1920x1080]' passed (40.1 seconds).
Test Suite 'OCRBandingTests' passed at 2026-12-02 23:30:00.000.
	 Executed 8 tests, with 0 failures (0 unexpected) in 1200.0 (1200.1) seconds
Test Suite 'CheapshotCoreTests.xctest' passed at 2026-12-02 23:30:00.001.
	 Executed 8 tests, with 0 failures (0 unexpected) in 1200.0 (1200.1) seconds
** TEST EXECUTE SUCCEEDED **"
skipped_out="Test Suite 'MaskDifferentialTests' passed at 2026-12-02 23:30:00.000.
	 Executed 7 tests, with 4 tests skipped and 0 failures (0 unexpected) in 600.0 (600.1) seconds
** TEST EXECUTE SUCCEEDED **"
ARGS="--suite OCRBandingTests 8"
case_ "--suite at its floor passes with no golden line" 0 true "$runtimes_17_18" "$devices_17_18" "$suite_out" 0 "ok: OCRBandingTests ran 8 tests on iOS 18.2"
if grep -q -- "-only-testing:CheapshotCoreTests/OCRBandingTests" "$LAST_DIR/test-args"; then
  pass=$((pass+1)); echo "ok    --suite passes the suite to xcodebuild as -only-testing"
else fail=$((fail+1)); echo "FAIL  --suite test args were: $(cat "$LAST_DIR/test-args")"; fi
if grep -q "generic/platform=iOS Simulator" "$LAST_DIR/build-args" && ! grep -q "generic/platform=iOS -" "$LAST_DIR/build-args"; then
  pass=$((pass+1)); echo "ok    --suite builds for the Simulator only, not for a device"
else fail=$((fail+1)); echo "FAIL  --suite builds were: $(cat "$LAST_DIR/build-args")"; fi
ARGS="--suite OCRBandingTests 9"
case_ "--suite under its floor fails" 1 true "$runtimes_17_18" "$devices_17_18" "$suite_out" 0 "ran 8 tests, under its floor of 9"
ARGS="--suite MaskDifferentialTests 4"
case_ "--suite does not count skipped tests" 1 true "$runtimes_17_18" "$devices_17_18" "$skipped_out" 0 "ran 3 tests, under its floor of 4"
ARGS="--suite MaskDifferentialTests 1"
case_ "--suite that never ran fails" 1 true "$runtimes_17_18" "$devices_17_18" "$suite_out" 0 "ran 0 tests"
ARGS="--suite OCRBandingTests 8"
case_ "--suite with xcodebuild failing fails" 1 true "$runtimes_17_18" "$devices_17_18" "$suite_out" 65 "exit 65"
ARGS="--suite OCRBandingTests 0"
case_ "--suite with floor 0 is a usage error" 1 true "$runtimes_17_18" "$devices_17_18" "$suite_out" 0 "usage"
ARGS="--suite OCRBandingTests 00"
case_ "--suite with floor 00 is a usage error" 1 true "$runtimes_17_18" "$devices_17_18" "$suite_out" 0 "usage"
# A later suite's count is never credited to <Suite> when its own Executed line is missing.
no_exec="Test Suite 'OCRBandingTests' passed at 2026-12-02 23:30:00.000.
Test Suite 'CheapshotCoreTests.xctest' passed at 2026-12-02 23:30:00.001.
	 Executed 8 tests, with 0 failures (0 unexpected) in 1200.0 (1200.1) seconds
** TEST EXECUTE SUCCEEDED **"
ARGS="--suite OCRBandingTests 8"
case_ "--suite does not take a later suite's count" 1 true "$runtimes_17_18" "$devices_17_18" "$no_exec" 0 "ran 0 tests"
ARGS="--suite OCRBandingTests 8 --skip MaskDifferentialTests"
case_ "--suite and --skip together is a usage error" 1 true "$runtimes_17_18" "$devices_17_18" "$suite_out" 0 "usage"
# CHE-389: with no floor after the suite, the floor is scripts/test-floors/slow/<Suite>, the same
# file scripts/run-slow-suite.sh reads for ci.yml, so the iOS and macOS floors cannot drift apart.
bf=$(sed 's/#.*//' "$root/scripts/test-floors/slow/OCRBandingTests" | tr -d ' \t\r\n')
band_at() { printf "Test Suite 'OCRBandingTests' passed at 2026-12-02 23:30:00.000.\n\t Executed %s tests, with 0 failures (0 unexpected) in 1.0 (1.0) seconds\n** TEST EXECUTE SUCCEEDED **" "$1"; }
ARGS="--suite OCRBandingTests"
case_ "--suite with no floor takes it from the floor file" 0 true "$runtimes_17_18" "$devices_17_18" "$(band_at "$bf")" 0 "ok: OCRBandingTests ran $bf tests"
case_ "--suite with no floor fails one under the floor file" 1 true "$runtimes_17_18" "$devices_17_18" "$(band_at $((bf - 1)))" 0 "under its floor of $bf"
ARGS="--suite ZZNoFloorFileTests"
case_ "--suite with no floor and no floor file fails" 1 true "$runtimes_17_18" "$devices_17_18" "$suite_out" 0 "no floor file"
unset ARGS

echo "passed: $pass  failed: $fail"
[ "$fail" -eq 0 ]
