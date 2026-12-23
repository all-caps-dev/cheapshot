# Shared by scripts/check-redaction-tests.sh and scripts/check-redact-portable-tests.sh (sourced,
# POSIX sh). Each suite's floor lives in its own file, scripts/test-floors/<group>/<Suite>: one
# whole number from 1, the fewest tests that suite may run, plus optional # comment lines. One file
# per suite means two PRs that raise different suites, or add new ones, never edit the same line,
# so a merge to main does not make the open PRs conflict. A floor is a minimum: adding tests
# without raising it still passes; raise it when you want the new tests guarded too.

# floors_list <dir>: prints "Suite floor" per floor file, sorted by suite. Fails on a file name
# that is not a test class name or a floor that is not a whole number from 1.
floors_list() {
  for f in "$1"/*; do
    [ -f "$f" ] || { echo "FAIL: no floor files in $1" >&2; return 1; }
    s=$(basename "$f")
    # Every file here is a floor: a misnamed one (RuleFileV3Test, Foo.txt) fails instead of
    # leaving its suite out of the filter unnoticed.
    case "$s" in
      *[!A-Za-z0-9_]*|Tests|[!A-Za-z]*) bad=1 ;;
      *Tests) bad= ;;
      *) bad=1 ;;
    esac
    [ -z "$bad" ] || { echo "FAIL: floor file name $s is not a test class name ending in Tests" >&2; return 1; }
    # Blanks between two numbers stay as one space, so "1 5" or two number lines fail below
    # instead of reading as 15.
    n=$(sed 's/#.*//' "$f" | tr -s ' \t\r\n' '    ' | sed 's/^ //; s/ $//')
    case "$n" in ''|0*|*[!0-9]*) echo "FAIL: $f must hold one whole number from 1, holds '$n'" >&2; return 1 ;; esac
    echo "$s $n"
  done
}

# floor_for <dir> <suite>: prints that suite's floor from <dir>, or fails with "no floor file". Used
# by scripts/run-slow-suite.sh and scripts/check-ios-core.sh --suite, which both read
# scripts/test-floors/slow (CHE-389), so the macOS and iOS slow jobs share one floor per suite.
floor_for() {
  l=$(floors_list "$1") || return 1
  n=$(printf '%s\n' "$l" | awk -v s="$2" '$1==s {print $2}')
  [ -n "$n" ] || { echo "FAIL: no floor file $1/$2" >&2; return 1; }
  echo "$n"
}

# floors_filter <module> <floors list>: the swift test --filter regex for every suite in the list.
floors_filter() {
  printf '%s.(%s)' "$1" "$(printf '%s\n' "$2" | sed 's/ .*//' | paste -sd '|' -)"
}

# Both Linux gates need the set of completed methods, including their named
# sentinel. Serial XCTest summary counts remain the authority on other paths.
# Sets executed to the unique pass count, and parallel_cases and parallel_log for suite_count.
parallel_cases=
parallel_log=
read_parallel_log() {
  parallel_log=$1
  parallel_cases=$(awk '
    # Linux SwiftPM --parallel --verbose emits one complete XCTest report per method.
    # Count a unique method only after the matching suite finishes with one non-skipped test.
    # Ignore progress indicators, arbitrary test output and duplicate reports.
    # Only the immediately following summary can close a matching report.
    # Discard stale state even if that summary is missing or reports a skip.
    finished {
        if (/^[[:space:]]+Executed 1 test, with 0 failures \(0 unexpected\) in / &&
            index(passed, "\047" suite ".") == 1 && !seen[passed]++) {
            gsub(/\047/, "", passed)
            print passed
        }
        suite = started = passed = finished = ""
    }
    /^Test Suite \047[^ ]+\047 started at / {
        suite = $3
        gsub(/\047/, "", suite)
        started = passed = finished = ""
        next
    }
    /^Test Case \047[A-Za-z0-9_]+\.test[A-Za-z0-9_]+\047 started at / {
        started = $3
        passed = finished = ""
        next
    }
    /^Test Case \047[A-Za-z0-9_]+\.test[A-Za-z0-9_]+\047 passed \(/ && $3 == started {
        passed = $3
        next
    }
    /^Test Suite \047[^ ]+\047 passed at / {
        finished = ($3 == "\047" suite "\047" && passed != "")
        next
    }
  ' "$1") || return 1
  executed=$(printf '%s\n' "$parallel_cases" | awk 'NF { n++ } END {print n+0}')
  if [ "$executed" -eq 0 ] && grep -q "Test Case '.*' passed" "$1"; then
    echo "FAIL: tests passed, but no parallel report could be read: has swift test --parallel --verbose changed its output?"
    return 1
  fi
  printf '%s\n' "$parallel_cases" | grep -Fxq "$2" || {
    echo "FAIL: no completed parallel report for $2"
    return 1
  }
}

# suite_count <suite> <log>: how many tests one suite ran: the "Executed N tests" line right after
# "Test Suite '<name>' passed|failed", less its "with M tests skipped" (CHE-204): XCTest counts a
# skipped test as executed, so a suite whose tests XCTSkip would otherwise meet its floor without
# running. 0 when the suite never ran. XCTest prints the same lines on macOS, Linux and Windows.
suite_count() {
  # A successful parallel parse always contains at least the named method.
  if [ -n "$parallel_cases" ]; then
    # Counts from one log say nothing about another, so a different log counts as no tests.
    [ "$2" = "$parallel_log" ] || { echo "FAIL: $2 is not the parallel log that was read" >&2; echo 0; return; }
    printf '%s\n' "$parallel_cases" | awk -F '[.]' -v name="$1" '$1 == name { n++ } END {print n+0}'
    return
  fi
  awk -v name="$1" '
    $0 ~ ("Test Suite .?" name "\047 (passed|failed)") { want = 1; next }
    want && /Executed [0-9]+ tests?,/ { match($0, /Executed [0-9]+/); n = substr($0, RSTART + 9, RLENGTH - 9) + 0
                                        if (match($0, /with [0-9]+ tests? skipped/)) { k = substr($0, RSTART + 5); sub(/ .*/, "", k); n -= k + 0 }
                                        if (n > best) best = n; want = 0 }
    END { print best + 0 }' "$2"
}

# floors_short <floors list> <log> [<floor dir>]: prints each suite's count against its floor, then
# a last line "short: <suites under their floor>" (empty after the colon when none is). With a
# floor dir, a suite over its floor also prints a GitHub ::warning:: (shown on the PR's checks
# page): until the floor is raised, its extra tests can be deleted without failing the gate. A
# caller passes no dir where its floors are not this platform's count (the portable gate on macOS).
floors_short() {
  short=""
  while read -r suite floor; do
    [ -n "$suite" ] || continue
    ran=$(suite_count "$suite" "$2")
    echo "   $suite: ran $ran, floor $floor"
    if [ -n "${3:-}" ] && [ "$ran" -gt "$floor" ]; then
      echo "::warning::$suite ran $ran tests, floor $floor. If this PR added tests to it, raise $3/$suite to guard them."
    fi
    [ "$ran" -ge "$floor" ] || short="$short $suite($ran<$floor)"
  done <<EOF
$1
EOF
  echo "short:$short"
}
