#!/bin/sh
# Offline tests for the agy SessionStart hook (scripts/cheapshot-warm-agy.sh) against the Claude
# plugin's fake binary. No agy, no Vision.
# HOOK_SH picks the shell that runs the hook: HOOK_SH=dash dash agy-plugin/tests/test-warm-agy.sh
# pass and fail always return 0, so "A && pass || fail" is safe here.
# shellcheck disable=SC2015,SC2016
set -u
here=$(cd "$(dirname "$0")" && pwd)
hook="$here/../scripts/cheapshot-warm-agy.sh"
fake="$here/../../plugin/tests/fake-bin"
fx="$here/fixtures"
HOOK_SH=${HOOK_SH:-sh}
fails=0
count=0
ROOT=$(mktemp -d)
trap 'rm -rf "$ROOT"' EXIT
pass() { count=$((count + 1)); echo "ok  $1"; }
fail() { count=$((count + 1)); echo "FAIL $1"; fails=$((fails + 1)); }
command -v jq >/dev/null 2>&1 || { echo "FAIL jq is needed to run these tests"; exit 1; }

jqdir="$ROOT/jq-only"; mkdir "$jqdir"; ln -s "$(command -v jq)" "$jqdir/jq"
# A PATH with the fake binary and the system folders but no jq.
nojq="$ROOT/no-jq"; mkdir "$nojq"
for d in /bin /usr/bin; do
  for c in "$d"/*; do
    n=${c##*/}
    [ "$n" = jq ] && continue
    [ -e "$nojq/$n" ] || ln -s "$c" "$nojq/$n" 2>/dev/null
  done
done

fresh() {
  T=$(mktemp -d "$ROOT/case.XXXXXX")
  export TMPDIR="$T"
  export FAKE_LOG="$T/argv.log"
  : > "$FAKE_LOG"
  stamp="$T/cheapshot-$(id -u)/warm.stamp"
}
# $1 the PATH, the rest VAR=value. Sets $out, $code and $secs.
run_with() {
  p=$1; shift
  t0=$(date +%s)
  out=$(env -u CHEAPSHOT_BIN PATH="$p" CHEAPSHOT_TEST_NO_BREW=1 "$@" "$HOOK_SH" "$hook" < "$fx/sessionstart.json" 2>"$T/stderr"); code=$?
  secs=$(( $(date +%s) - t0 ))
}
run() { run_with "$fake:$PATH" "$@"; }

# Exit 0, back within 2 s, and one JSON object: {} when all is well, or exactly one systemMessage
# step in the hooks.md example shape (a non-empty systemMessage string, no metadata) on a problem.
# No metadata.user_markdown: agy 1.5.28 panicked on it (live test, 2026-12-10).
contract() {
  [ "$code" = 0 ] || { fail "$1: exit $code"; return 1; }
  printf '%s' "$out" | jq -s -e '
    length == 1 and (.[0] | type) == "object"
    and ((.[0] | keys) == [] or
         ((.[0] | keys) == ["injectSteps"]
          and (.[0].injectSteps | length) == 1
          and (.[0].injectSteps[0] | keys) == ["systemMessage"]
          and (.[0].injectSteps[0].systemMessage | keys) == ["systemMessage"]
          and (.[0].injectSteps[0].systemMessage.systemMessage | type) == "string"
          and (.[0].injectSteps[0].systemMessage.systemMessage | length) > 0))' >/dev/null 2>&1 ||
    { fail "$1: output breaks the contract: $out"; return 1; }
  [ "$secs" -le 2 ] || { fail "$1: took ${secs}s"; return 1; }
  return 0
}
# All is well: {} and nothing else.
want_ok() {
  contract "$1" || return
  [ "$out" = "{}" ] && pass "$1" || fail "$1: want {}, got $out"
}
line() { printf '%s' "$out" | jq -r '.injectSteps[0].systemMessage.systemMessage // empty'; }
want_problem() {
  contract "$1" || return
  case "$(line)" in *"$2"*) pass "$1" ;; *) fail "$1: message lacks \"$2\": $out" ;; esac
}
calls() { wc -l < "$FAKE_LOG" | tr -d ' '; }
await_calls() {
  i=0
  while [ "$(calls)" -lt "$1" ] && [ "$i" -lt 50 ]; do sleep 0.1; i=$((i + 1)); done
}

fresh
run
want_ok "session start replies {}"
await_calls 1
grep -qx warm "$FAKE_LOG" && pass "warm-up ran cheapshot warm in the background" || fail "warm-up argv: $(cat "$FAKE_LOG")"
[ -s "$stamp" ] && pass "stamp written" || fail "no stamp"

run
want_ok "second start within 90 s still replies"
sleep 0.5
[ "$(calls)" = 1 ] && pass "second start within 90 s is throttled" || fail "throttle: $(calls) calls"

fresh
run FAKE_SLEEP=5
want_ok "a slow warm-up does not hold the hook"

# warm.pid, as in the Claude plugin's warm-up hook: while the run is going it holds
# "<pid> <stamp epoch>" for a live process, so the Claude Read hook (which shares the stamp)
# waits for an agy-started warm-up; the run removes it when it ends.
fresh
pidf="$(dirname "$stamp")/warm.pid"
run FAKE_SLEEP=2
want_ok "a warm-up with warm.pid still replies"
i=0; while [ ! -s "$pidf" ] && [ "$i" -lt 50 ]; do sleep 0.1; i=$((i + 1)); done
pl=$(cat "$pidf" 2>/dev/null)
wpid=${pl%% *}
case "$pl" in
  *' '*) [ "${pl#* }" = "$(cat "$stamp" 2>/dev/null)" ] && kill -0 "$wpid" 2>/dev/null \
           && pass "warm.pid holds a live pid and the stamp's epoch" || fail "warm.pid: '$pl', stamp '$(cat "$stamp" 2>/dev/null)'" ;;
  *) fail "warm.pid not written: '$pl'" ;;
esac
i=0; while [ -e "$pidf" ] && [ "$i" -lt 60 ]; do sleep 0.1; i=$((i + 1)); done
[ ! -e "$pidf" ] && pass "warm.pid removed when the run ends" || fail "warm.pid left behind"

fresh
run FAKE_EXIT=1
want_ok "a failing warm-up still replies"
i=0; while [ -e "$stamp" ] && [ "$i" -lt 50 ]; do sleep 0.1; i=$((i + 1)); done
[ -e "$stamp" ] && fail "a failed warm-up keeps its stamp" || pass "a failed warm-up removes its stamp"

fresh
run FAKE_EXIT=3
want_ok "a cold-start exit 3 still replies"
await_calls 2
[ "$(calls)" = 2 ] && pass "a fast exit 3 is retried once" || fail "exit 3 retry: $(calls) calls"

fresh
mkdir -m 700 "$T/cheapshot-$(id -u)"
printf '%s\n' "$(( $(date +%s) - 100 ))" > "$stamp"
old_stamp=$(cat "$stamp")
run
want_ok "a stale stamp still replies"
await_calls 1
[ "$(calls)" = 1 ] && pass "a stamp older than 90 s lets the warm-up run" || fail "stale stamp: $(calls) calls"
[ "$(cat "$stamp" 2>/dev/null)" != "$old_stamp" ] && pass "a stale stamp is rewritten" || fail "stale stamp kept"

fresh
run CHEAPSHOT_NO_WARM=1
want_ok "CHEAPSHOT_NO_WARM=1 still replies {}"
sleep 0.5
[ "$(calls)" = 0 ] && pass "CHEAPSHOT_NO_WARM=1 skips the warm-up" || fail "NO_WARM ran the binary"

fresh
run_with "$jqdir:/usr/bin:/bin"
want_problem "no binary: the agent is told so" "binary was not found"

fresh
run_with "$jqdir:/usr/bin:/bin" CHEAPSHOT_BIN="$fake/cheapshot"
want_ok "CHEAPSHOT_BIN is used"

fresh
cp "$fake/cheapshot" "$T/cheapshot"
here_was=$PWD; cd "$T" || exit 1
run_with "$jqdir:/usr/bin:/bin" CHEAPSHOT_BIN=cheapshot
cd "$here_was" || exit 1
want_problem "a relative CHEAPSHOT_BIN is ignored" "binary was not found"

fresh
run_with "$nojq:$fake"
want_problem "no jq: the agent is told reads are blocked" "jq was not found"

fresh
ln -s "$ROOT" "$T/cheapshot-$(id -u)"
run
want_ok "a linked stamp folder still replies"
sleep 0.5
[ "$(calls)" = 0 ] && pass "a linked stamp folder skips the warm-up" || fail "linked folder: binary ran"

echo "$count checks, $fails failure(s) (hook shell: $HOOK_SH)"
[ "$fails" = 0 ]
