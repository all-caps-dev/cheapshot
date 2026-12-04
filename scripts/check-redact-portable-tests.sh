#!/bin/sh
# Runs the redact engine's portable tests (decision table, blank check, image formats, defaults,
# the JPEG and PNG scrubbers, the JPEG scan verifier, output naming) and fails unless they really ran:
# swift test exits 0 when a filter matches nothing, so the exit code alone proves nothing.
# Each suite has its own floor, so a whole suite going missing fails even when the total looks
# fine. Suites that have not landed yet have floor 0; the PR that adds one raises its floor.
# Gates the macOS test job and the windows-core job in ci.yml (CHE-136).
#
# Usage: scripts/check-redact-portable-tests.sh [filter]
# The filter argument exists only to prove the guard: a filter that matches nothing must fail.
cd "$(dirname "$0")/.." || exit 1
filter="${1:-CheapshotPortableTests.(RedactOutcome|BlankCheck|ImageFormat|RedactDefaults|MetadataScrubJPEG|MetadataScrubPNG|OutputNaming|JPEGScanVerifier|FlatPDFWriter|FlatPDFCheck|CookieChainDifferential)Tests}"
# Suite:floor pairs. Raise a floor when tests are added to that suite. A floor counts only the
# tests that build on every platform this runs on (Windows included): MetadataScrubJPEGTests has
# 26 on macOS, but testRealImageIOEncodesStripCleanly is #if canImport(ImageIO), so the floor is 25.
# JPEGScanVerifierTests has 31 on macOS; 9 need ImageIO (real encodes, tamper sweep), so 22.
# CookieChainDifferentialTests (CHE-204): the Cookie rule's differential fuzz against the frozen
# copies of main, 4 tests on every platform; about 7 minutes on macOS, the slowest suite here.
# FlatPDFWriterTests (CHE-54) has 24 on macOS; testPDFKitRoundTrip is #if canImport(PDFKit), so 23.
# FlatPDFCheckTests (CHE-55) has 33 on macOS; testPDFKitReadsTheTableSizes is #if canImport(PDFKit), so 32.
floors="RedactOutcomeTests:10 BlankCheckTests:5 ImageFormatTests:1 RedactDefaultsTests:1
MetadataScrubJPEGTests:25 MetadataScrubPNGTests:19 OutputNamingTests:15 JPEGScanVerifierTests:22
FlatPDFWriterTests:23 FlatPDFCheckTests:32
CookieChainDifferentialTests:4"
# On Windows the Cookie differential fuzz takes about 21 minutes (CHE-180 grew its inputs), which
# pushed windows-core past its 30-minute limit, so there it runs in its own windows-cookie-fuzz job
# through scripts/run-slow-suite.sh (CHE-251). macOS still runs it here. Only the default filter
# changes; a filter given on the command line is used as is.
if [ -z "${1:-}" ]; then
  case "$(uname -s)" in
    MINGW*|MSYS*|CYGWIN*)
      filter=$(printf '%s' "$filter" | sed 's/|CookieChainDifferential//')
      floors=$(printf '%s\n' "$floors" | sed 's/CookieChainDifferentialTests:[0-9]*//') ;;
  esac
fi
log="${TMPDIR:-/tmp}/cheapshot-redact-portable-tests.$$.log"

swift test --filter "$filter" >"$log" 2>&1
status=$?
cat "$log"

# How many tests one suite ran: the "Executed N tests" line right after "Test Suite '<name>'
# passed|failed", less its "with M tests skipped" (CHE-204): XCTest counts a skipped test as
# executed, so a test that XCTSkips (CookieChainDifferentialTests' repo sweep, when the repo is not
# next to the sources) would otherwise meet the floor without running. 0 when the suite never ran.
# XCTest prints the same lines on macOS and Windows.
suite_count() {
  awk -v name="$1" '
    $0 ~ ("Test Suite .?" name "\047 (passed|failed)") { want = 1; next }
    want && /Executed [0-9]+ tests?,/ { match($0, /Executed [0-9]+/); n = substr($0, RSTART + 9, RLENGTH - 9) + 0
                                        if (match($0, /with [0-9]+ tests? skipped/)) { k = substr($0, RSTART + 5); sub(/ .*/, "", k); n -= k + 0 }
                                        if (n > best) best = n; want = 0 }
    END { print best + 0 }' "$log"
}

# The largest "Executed N tests" line is the selected-tests total for the portable bundle
# (the Apple-only bundles, present on macOS, report 0).
executed=$(sed -n 's/.*Executed \([0-9][0-9]*\) tests\{0,1\},.*/\1/p' "$log" | sort -n | tail -n 1)
# The fail-closed property itself must be among the tests that passed, by name. XCTest names the
# case "-[Module.Suite test]" on macOS and "Suite.test" on Windows and Linux; accept both.
if grep -Eq "Test Case '.*RedactOutcomeTests[ .]testNoWritableOutcomeWithoutAllThreeGates\]?' passed" "$log"; then gate=yes; else gate=no; fi

short=""
for pair in $floors; do
  suite="${pair%%:*}"; floor="${pair##*:}"
  ran=$(suite_count "$suite")
  echo "   $suite: ran $ran, floor $floor"
  [ "$ran" -ge "$floor" ] || short="$short $suite($ran<$floor)"
done
rm -f "$log"

echo "== redact portable tests: exit $status, executed ${executed:-0}, testNoWritableOutcomeWithoutAllThreeGates passed: $gate"
[ "$status" -eq 0 ] || { echo "FAIL: swift test exited $status"; exit 1; }
[ "${executed:-0}" -gt 0 ] || { echo "FAIL: no tests ran"; exit 1; }
[ -z "$short" ] || { echo "FAIL: suites under their floor:$short"; exit 1; }
[ "$gate" = yes ] || { echo "FAIL: testNoWritableOutcomeWithoutAllThreeGates did not pass"; exit 1; }
echo "ok: ${executed} redact portable tests ran and passed, every suite at its floor, the three-gate test among them"
