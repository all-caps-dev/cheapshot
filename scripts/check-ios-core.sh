#!/bin/sh
# CheapshotCore on iOS (native app plan, step 1): build Core and its tests for the iOS Simulator
# and for a device, then run the Core tests (the 66 golden redaction cases among them) on an
# iPhone Simulator. Since the Windows split the golden cases sit in CheapshotPortableTests,
# which the scheme runs too. NSRegularExpression comes from the OS, so redaction on iOS is
# measured here, not assumed.
#
# The Simulator is chosen on purpose and printed: the newest available iOS runtime that is 17 or
# later (Core's iOS floor), and the first iPhone on it. The test run must report at least
# MIN_TESTS tests run (executed less skipped), so a run that builds but runs nothing (a scheme or filter mistake)
# fails instead of passing quietly. All golden cases run inside one method,
# GoldenTests.testGoldenCases, which no count can see, so the log must also show it passed.
#
# CI (CI=true) fails when no iOS 17+ iPhone Simulator is available. Locally, with none
# installed, it builds everything and says the tests were not run, then exits 0.
#
# The run is split (CHE-182), like ci.yml's test-slow jobs on macOS (CHE-226): in one run the slow
# suites pushed the job past its timeout. Usage:
#   scripts/check-ios-core.sh [--skip <Suite>]...   every test but those suites; the floor and the
#                                                   golden check below apply
#   scripts/check-ios-core.sh --suite <Suite> [floor]   only that suite, Simulator build only;
#                                                   fails unless at least <floor> of its tests ran,
#                                                   skipped tests not counted. With no floor, it is
#                                                   scripts/test-floors/slow/<Suite> (CHE-389), the
#                                                   file ci.yml's test-slow jobs read too
# A suite is a class in CheapshotCoreTests. scripts/check-workflows.sh keeps the --skip list in
# ios-core.yml and its ios-slow jobs the same.
#
# scripts/test-check-ios-core.sh tests this script with fake xcodebuild and xcrun.
set -e
usage() { echo "usage: $0 [--skip <Suite>]... | --suite <Suite> [floor from 1]"; exit 2; }
valid_suite() { case "$1" in ''|*[!A-Za-z0-9_]*) usage ;; esac; }
suite=""; floor=""; skips=""; skip_names=""
while [ $# -gt 0 ]; do
  case "$1" in
    --skip) [ $# -ge 2 ] || usage; valid_suite "$2"; skips="$skips -skip-testing:CheapshotCoreTests/$2"; skip_names="$skip_names $2"; shift 2 ;;
    --suite)
      [ $# -ge 2 ] && [ -z "$suite" ] || usage
      valid_suite "$2"; suite=$2
      case "${3:-}" in
        0*) usage ;;
        [1-9]*) case "$3" in *[!0-9]*) usage ;; esac; floor=$3; shift 3 ;;
        *) shift 2 ;;
      esac ;;
    *) usage ;;
  esac
done
[ -z "$suite" ] || [ -z "$skips" ] || usage
cd "$(dirname "$0")/.."
if [ -n "$suite" ] && [ -z "$floor" ]; then
  . scripts/lib-test-floors.sh
  floor=$(floor_for scripts/test-floors/slow "$suite") || exit 1
fi
# The canImport(AppKit) guard (CS-12, PR #51); it also runs on every pull request in ci.yml.
sh scripts/check-no-canimport-appkit.sh
dd="${DERIVED_DATA:-.build/xcode-ios}"
scheme=CheapshotCore-iOS
# The scheme runs two bundles, CheapshotCoreTests and CheapshotPortableTests (macOS-only Core
# tests such as ffmpeg and the AppKit NSImage comparisons do not build for iOS). The scheduled
# ios-core run 47555975885 on main's 170ab690 ran 1176 (Core 571 less 3 skipped + Portable 609
# less 1); 187, set at 190 on PR #23, had fallen far behind (CHE-247). 1166 leaves room for a
# test removed on purpose, while still failing on a run that left out, or skipped all of, a whole
# bundle or any suite of 11 or more. Raise it when tests are added.
min_tests="${MIN_TESTS:-1166}"

# The main run proves the device build; a --suite job only needs the Simulator one.
if [ -z "$suite" ]; then
  echo "== build: CheapshotCore for an iOS device"
  xcodebuild build -quiet -scheme "$scheme" -destination 'generic/platform=iOS' \
    -derivedDataPath "$dd" CODE_SIGNING_ALLOWED=NO
fi

echo "== build: CheapshotCore and CheapshotCoreTests for the iOS Simulator"
xcodebuild build-for-testing -quiet -scheme "$scheme" -destination 'generic/platform=iOS Simulator' \
  -derivedDataPath "$dd" CODE_SIGNING_ALLOWED=NO

# Newest iOS runtime at 17 or later. simctl prints lines like
#   iOS 18.2 (18.2 - 22C150) - com.apple.CoreSimulator.SimRuntime.iOS-18-2
# The awk keeps the version with the highest major*1000+minor.
runtime="$(xcrun simctl list runtimes available 2>/dev/null | awk '
  /^iOS [0-9]+\.[0-9]+/ {
    split($2, v, "."); key = v[1] * 1000 + v[2]
    if (v[1] >= 17 && key > best) { best = key; ver = $2 }
  }
  END { if (ver != "") print ver }')"

not_available() {
  if [ "${CI:-}" = "true" ]; then echo "$1"; exit 1; fi
  echo "not run: $1 (builds above passed)"
  exit 0
}
[ -n "$runtime" ] || not_available "no iOS 17 or later Simulator runtime on this Mac"

# First iPhone listed under that runtime's "-- iOS x.y --" heading, by its 36-character UDID.
udid="$(xcrun simctl list devices available 2>/dev/null | awk -v head="-- iOS $runtime --" '
  $0 == head { inside = 1; next }
  /^-- / { inside = 0 }
  inside && /^ *iPhone/ { print; exit }' \
  | sed -En 's/.*\(([0-9A-F-]{36})\) \((Shutdown|Booted)\).*/\1/p')"
[ -n "$udid" ] || not_available "no iPhone Simulator on iOS $runtime"

if [ -n "$suite" ]; then
  echo "== test: $suite on iOS $runtime, iPhone Simulator $udid (need at least $floor tests)"
  filter="-only-testing:CheapshotCoreTests/$suite"
else
  echo "== test: CheapshotCoreTests on iOS $runtime, iPhone Simulator $udid (need at least $min_tests tests)"
  filter="$skips"
fi
log="$dd/ios-core-test.log"
mkdir -p "$dd"
# The output streams to the job log as the tests run, through tee (PR #113, run 47122863634):
# writing to a file and printing it at the end showed nothing when the job hit its time limit, so
# the log could not name the slow suite. POSIX sh has no pipefail, so xcodebuild's own exit code
# goes through a file. $filter is unquoted on purpose: it holds zero or more
# -skip-testing/-only-testing words, checked above to have no spaces or glob characters.
rcfile="$dd/ios-core-test.rc"
rm -f "$rcfile"
set +e
# shellcheck disable=SC2086
{ xcodebuild test-without-building -scheme "$scheme" -destination "id=$udid" -derivedDataPath "$dd" $filter 2>&1; echo "$?" > "$rcfile"; } | tee "$log"
set -e
rc="$(cat "$rcfile" 2>/dev/null || echo 1)"
[ "$rc" -eq 0 ] || { echo "xcodebuild test failed (exit $rc)"; exit 1; }

if [ -n "$suite" ]; then
  # The "Executed N tests" line right after "Test Suite '<Suite>' passed|failed", less its
  # "with M tests skipped", as scripts/run-slow-suite.sh counts on macOS: -only-testing with a
  # renamed suite runs nothing and exits 0, and a skipped test is not a run test. 0 when absent.
  ran="$(awk -v name="$suite" '
    $0 ~ ("Test Suite .?" name "\047 (passed|failed)") { want = 1; next }
    /Test Suite / { want = 0 }
    want && /Executed [0-9]+ tests?,/ {
      match($0, /Executed [0-9]+/); n = substr($0, RSTART + 9, RLENGTH - 9) + 0
      if (match($0, /with [0-9]+ tests? skipped/)) { k = substr($0, RSTART + 5); sub(/ .*/, "", k); n -= k + 0 }
      if (n > best) best = n; want = 0 }
    END { print best + 0 }' "$log")"
  [ "$ran" -ge "$floor" ] || { echo "$suite ran $ran tests, under its floor of $floor"; exit 1; }
  echo "ok: $suite ran $ran tests on iOS $runtime and passed"
  exit 0
fi

# xcodebuild ignores a -skip-testing identifier that matches nothing, so a wrong one would quietly
# run the slow suite here too (PR #113 review). The floor cannot see that (it only raises the
# count), so each skipped suite must not have started.
# Positive control (PR #113 second review): with parallel testing XCTest prints "Test suite 'X'
# started on 'Clone ...'", so first require GoldenTests' line in the form the check expects.
if [ -n "$skip_names" ]; then
  grep -q "Test Suite 'GoldenTests' started" "$log" || { echo "no Test Suite lines in the expected form; cannot check --skip"; exit 1; }
fi
for n in $skip_names; do
  if grep -q "Test Suite '$n' started" "$log"; then echo "$n ran although it was passed to --skip"; exit 1; fi
done

# XCTest prints "Executed N tests, ..." per suite, per bundle and sometimes once for the whole
# run. With two bundles there may be no whole-run line, so add up the line that follows each
# "Test Suite '<bundle>.xctest' passed|failed". With no bundle lines, fall back to the largest
# N. No Executed line at all counts as 0. Each N is less its "with M tests skipped", as in the
# per-suite and slow-suite floors (PR #210 review): XCTest counts a skipped test as executed.
ran="$(awk '
  function ran_on(line,   n, k) { match(line, /Executed [0-9]+/); n = substr(line, RSTART + 9, RLENGTH - 9) + 0
    if (match(line, /with [0-9]+ tests? skipped/)) { k = substr(line, RSTART + 5); sub(/ .*/, "", k); n -= k + 0 }
    return n }
  /Test Suite .*\.xctest. (passed|failed)/ { want = 1; next }
  /Executed [0-9]+ tests?,/ { n = ran_on($0); if (n > best) best = n; any = 1 }
  want && /Executed [0-9]+ tests?,/ { sum += n; seen = 1; want = 0 }
  END { if (seen) print sum; else if (any) print best }' "$log")"
ran="${ran:-0}"
[ "$ran" -ge "$min_tests" ] || { echo "ran $ran tests on iOS $runtime, expected at least $min_tests"; exit 1; }
# The golden redaction cases, by name: the whole point of this run (PR #22 review).
grep -q "GoldenTests testGoldenCases\]' passed" "$log" || { echo "golden redaction cases did not run on iOS $runtime"; exit 1; }
echo "ok: CheapshotCore builds for iOS and $ran Core tests pass on iOS $runtime"
