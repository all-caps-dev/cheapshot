#!/bin/sh
# Tests for scripts/run-slow-suite.sh (CHE-768): the floor counting, offline.
# A fake swift on PATH prints a canned XCTest log (a "Test Suite 'X' passed" line plus the
# "Executed N tests" line after it) and exits with a chosen status, so scripts/run-slow-suite.sh
# is pinned without a real swift test. Every call passes an explicit floor, so run-slow-suite.sh
# never reads scripts/test-floors here. Model: scripts/test-ci-test-gate.sh.
set -e
cd "$(dirname "$0")/.."
# An empty lock name makes scripts/vision-lock.sh exec its command directly (CHE-730).
CHEAPSHOT_VISION_LOCK=

d=$(mktemp -d)
# Remove the temp dir on every exit, not only the last line: set -e or a signal would leak it.
trap 'rm -rf "${d:?}"' EXIT
# dash (/bin/sh on Ubuntu) skips the EXIT trap when a signal kills it; turn signals into an exit.
trap 'exit 129' HUP; trap 'exit 130' INT; trap 'exit 143' TERM
fail=0

# check <want exit status> <label> <substring in output, or -> <args for run-slow-suite.sh...>
check() {
  want=$1; label=$2; needle=$3; shift 3
  got=0
  out=$(PATH="$d:$PATH" sh scripts/run-slow-suite.sh "$@" 2>&1) || got=$?
  [ "$got" -eq "$want" ] || { echo "FAIL: $label: want exit $want, got $got"; fail=1; }
  if [ "$needle" != "-" ]; then
    case $out in
      *"$needle"*) : ;;
      *) echo "FAIL: $label: no '$needle' in output"; fail=1 ;;
    esac
  fi
}

# A. Floor met passes: 5 executed, 0 skipped, floor 3, swift exit 0.
cat >"$d/swift" <<'EOF'
#!/bin/sh
cat <<'LOG'
Test Suite 'GoldenTests' started at 2026-12-09 07:00:00.001.
Test Suite 'GoldenTests' passed at 2026-12-09 07:00:00.004.
	 Executed 5 tests, with 0 tests skipped and 0 failures (0 unexpected) in 0.004 (0.004) seconds
Test Suite 'Selected tests' passed at 2026-12-09 07:00:00.005.
	 Executed 5 tests, with 0 tests skipped and 0 failures (0 unexpected) in 0.004 (0.004) seconds
LOG
exit 0
EOF
chmod +x "$d/swift"
check 0 "floor met passes" "ran 5," GoldenTests 3

# B. Ran under the floor fails: same log, floor 6.
check 1 "ran under floor fails" "ran 5 tests, under its floor of 6" GoldenTests 6

# C. "with K tests skipped" is subtracted: 5 executed, 2 skipped counts as 3, floor 3 passes.
cat >"$d/swift" <<'EOF'
#!/bin/sh
cat <<'LOG'
Test Suite 'MaskTests' passed at 2026-12-09 07:00:00.004.
	 Executed 5 tests, with 2 tests skipped and 0 failures (0 unexpected) in 0.004 (0.004) seconds
LOG
exit 0
EOF
chmod +x "$d/swift"
check 0 "skipped subtracted, meets floor" "ran 3," MaskTests 3

# D. The same log against floor 4 fails only because the 2 skipped were subtracted (5 alone would pass).
check 1 "skipped subtracted, under floor" "ran 3 tests, under its floor of 4" MaskTests 4

# E. A longer class name starting with the suite name is not counted: GoldenTestsExtra's 100
# must not lift the count, so with the real 3 and floor 4 the run still fails. If the parser
# matched the prefix, best would be 100 and the case would pass, which this pins against.
cat >"$d/swift" <<'EOF'
#!/bin/sh
cat <<'LOG'
Test Suite 'GoldenTests' passed at 2026-12-09 07:00:00.004.
	 Executed 3 tests, with 0 tests skipped and 0 failures (0 unexpected) in 0.003 (0.003) seconds
Test Suite 'GoldenTestsExtra' passed at 2026-12-09 07:00:00.008.
	 Executed 100 tests, with 0 tests skipped and 0 failures (0 unexpected) in 0.090 (0.090) seconds
LOG
exit 0
EOF
chmod +x "$d/swift"
check 1 "longer class not counted" "ran 3," GoldenTests 4

# F. swift exit 1 fails even with a log that meets the floor.
cat >"$d/swift" <<'EOF'
#!/bin/sh
cat <<'LOG'
Test Suite 'GoldenTests' passed at 2026-12-09 07:00:00.004.
	 Executed 5 tests, with 0 tests skipped and 0 failures (0 unexpected) in 0.004 (0.004) seconds
LOG
exit 1
EOF
chmod +x "$d/swift"
check 1 "swift exit 1 fails" "swift test exit 1" GoldenTests 3

# F2. Exit 74 is scripts/check-vision-disk.sh, run by vision-lock.sh before swift test (CHE-393):
# named as the disk check, not read as a test count.
printf '#!/bin/sh\nexit 74\n' >"$d/swift"
chmod +x "$d/swift"
check 1 "disk check exit 74 is named" "too little free disk for Vision" GoldenTests 3

# I. The filter run-slow-suite.sh hands swift: the trailing "/" is what keeps a longer class name out of
# a real run (the awk in case E is only the second line of defence), and Module defaults to
# CheapshotCoreTests. The fake records its arguments so both are pinned, then once more with Module.
cat >"$d/swift" <<EOF
#!/bin/sh
printf '%s\n' "\$*" >"$d/args"
cat <<'LOG'
Test Suite 'GoldenTests' passed at 2026-12-09 07:00:00.004.
	 Executed 5 tests, with 0 tests skipped and 0 failures (0 unexpected) in 0.004 (0.004) seconds
LOG
exit 0
EOF
chmod +x "$d/swift"
args() {
  want=$1; label=$2
  got=$(cat "$d/args" 2>/dev/null || true)
  [ "$got" = "$want" ] || { echo "FAIL: $label: swift got '$got', want '$want'"; fail=1; }
}
check 0 "default Module" "ran 5," GoldenTests 3
args 'test --filter CheapshotCoreTests\.GoldenTests/' "default Module filter"
check 0 "explicit Module" "ran 5," GoldenTests 3 CheapshotPortableTests
args 'test --filter CheapshotPortableTests\.GoldenTests/' "explicit Module filter"

# G and H. Usage errors exit 2: a bad suite name, and a floor of 0. No fake output is read.
check 2 "bad suite name exits 2" "usage:" 'Golden-Tests' 3
check 2 "floor 0 exits 2" "floor a whole number from 1" GoldenTests 0

[ "$fail" -eq 0 ] || exit 1
echo "ok: run-slow-suite.sh counts executed minus skipped, ignores longer class names, and fails on a miss or a bad swift exit"
