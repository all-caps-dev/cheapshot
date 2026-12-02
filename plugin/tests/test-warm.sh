#!/bin/sh
# Runs the warm-up hook (hooks/cheapshot-warm.sh) against the fake binary. No Vision.
# HOOK_SH picks the shell that runs the hook (HOOK_SH=dash sh plugin/tests/test-warm.sh).
set -u
here=$(cd "$(dirname "$0")" && pwd)
hook="$here/../hooks/cheapshot-warm.sh"
fake="$here/fake-bin"
fails=0
ROOT=$(mktemp -d)
trap 'rm -rf "$ROOT"' EXIT
pass() { echo "ok  $1"; }
fail() { echo "FAIL $1"; fails=$((fails + 1)); }

fresh() {
  # New TMPDIR per case, so each case starts with no stamp.
  T=$(mktemp -d "$ROOT/case.XXXXXX")
  export TMPDIR="$T"
  export FAKE_LOG="$T/argv.log"
  : > "$FAKE_LOG"
  stamp="$T/cheapshot-$(id -u)/warm.stamp"
}
prompt() { printf '{"session_id":"s1","hook_event_name":"UserPromptSubmit","prompt":"%s"}' "$1"; }
session() { printf '{"session_id":"s1","hook_event_name":"SessionStart","source":"startup"}'; }
# $1 the event, $2 the hook JSON, then any VAR=value for the hook's environment. Not run in a
# pipeline, so $out (stdout and stderr together) and $code stay set in this shell.
run() {
  ev=$1; json=$2; shift 2
  out=$(printf '%s' "$json" | env PATH="$fake:$PATH" "$@" ${HOOK_SH:-sh} "$hook" "$ev" 2>&1); code=$?
}
# The binary runs in the background: wait up to 5 s for the log to reach $1 lines.
calls() { wc -l < "$FAKE_LOG" | tr -d ' '; }
await_calls() {
  i=0
  while [ "$(calls)" -lt "$1" ] && [ "$i" -lt 50 ]; do sleep 0.1; i=$((i + 1)); done
}
# A case that expects no call still waits a moment, so a late background run would be seen.
settle() { sleep 0.5; }

# 1. a prompt with no image starts one warm-up: --json --no-ledger on the bundled PNG
fresh
run prompt "$(prompt "fix the build")"
await_calls 1
[ "$code" = 0 ] && [ -z "$out" ] && pass "prompt: exit 0, no output" || fail "prompt: exit 0, no output (code=$code out=$out)"
line=$(head -1 "$FAKE_LOG")
case "$line" in
  "--json --no-ledger "*/hooks/warm-up.png) pass "prompt: runs --json --no-ledger on warm-up.png" ;;
  *) fail "prompt: runs --json --no-ledger on warm-up.png, got: $line" ;;
esac
[ -f "$here/../hooks/warm-up.png" ] && pass "warm-up.png is bundled" || fail "warm-up.png is bundled"
[ -s "$stamp" ] && pass "prompt: writes the stamp" || fail "prompt: writes the stamp ($stamp)"
m=$(stat -c %a "$(dirname "$stamp")" 2>/dev/null || stat -f %Lp "$(dirname "$stamp")")
[ "$m" = 700 ] && pass "stamp folder is 0700" || fail "stamp folder is 0700 (got $m)"

# 2. a second prompt inside 90 s does not start another
run prompt "$(prompt "and the tests")"
settle
[ "$(calls)" = 1 ] && [ -z "$out" ] && pass "throttle: no second warm-up inside 90 s" || fail "throttle: no second warm-up inside 90 s ($(calls) calls)"

# 3. a stamp older than 90 s starts one again
echo $(($(date +%s) - 91)) > "$stamp"
run prompt "$(prompt "next")"
await_calls 2
[ "$(calls)" = 2 ] && pass "throttle: warms again after 90 s" || fail "throttle: warms again after 90 s ($(calls) calls)"

# 4. a stamp from the future (the clock went back) is stale
echo $(($(date +%s) + 3600)) > "$stamp"
run prompt "$(prompt "next")"
await_calls 3
[ "$(calls)" = 3 ] && pass "throttle: a future stamp is stale" || fail "throttle: a future stamp is stale ($(calls) calls)"

# 5. a garbage stamp is stale
fresh
mkdir -m 700 "$(dirname "$stamp")" && echo "x1" > "$stamp"
run prompt "$(prompt "next")"
await_calls 1
[ "$(calls)" = 1 ] && pass "throttle: a garbage stamp is stale" || fail "throttle: a garbage stamp is stale ($(calls) calls)"

# 6. a prompt with a pasted image is skipped, and leaves the stamp alone
fresh
run prompt "$(prompt "what does [Image #1] say")"
settle
[ "$(calls)" = 0 ] && [ -z "$out" ] && [ "$code" = 0 ] && pass "image prompt: skipped" || fail "image prompt: skipped ($(calls) calls, out=$out)"
[ ! -e "$stamp" ] && pass "image prompt: no stamp" || fail "image prompt: no stamp"

# 7. a T3 attachment line counts as an image (quotes are JSON-escaped in the raw input)
fresh
run prompt "$(prompt 'look\n[Attached image \"shot.png\" is saved at: /tmp/shot.png]')"
settle
[ "$(calls)" = 0 ] && pass "T3 attachment line: skipped" || fail "T3 attachment line: skipped ($(calls) calls)"

# 7b. a prompt that names an image or PDF file is skipped, whatever the case (PR #109 review)
for p in 'read ~/Desktop/shot.png' 'what is in Scan.PDF' 'open /tmp/a.JPEG please' 'see x.tiff' 'y.heif'; do
  fresh
  run prompt "$(prompt "$p")"
  settle
  [ "$(calls)" = 0 ] && [ ! -e "$stamp" ] && pass "file prompt: skipped ($p)" || fail "file prompt: skipped ($p: $(calls) calls)"
done

# 8. session start warms, and shares the throttle with prompts
fresh
run session "$(session)"
await_calls 1
[ "$code" = 0 ] && [ -z "$out" ] && [ "$(calls)" = 1 ] && pass "session start: warms, no output" || fail "session start: warms, no output (code=$code calls=$(calls) out=$out)"
run prompt "$(prompt "first prompt")"
settle
[ "$(calls)" = 1 ] && pass "session start and prompt share the throttle" || fail "session start and prompt share the throttle ($(calls) calls)"

# 9. session start ignores image text (only prompts are checked)
fresh
run session "$(printf '{"hook_event_name":"SessionStart","x":"[Image #1]"}')"
await_calls 1
[ "$(calls)" = 1 ] && pass "session start: no image check" || fail "session start: no image check ($(calls) calls)"

# 10. returns fast while the binary is still running
fresh
t0=$(date +%s)
run prompt "$(prompt "slow")" FAKE_SLEEP=5
t1=$(date +%s)
[ $((t1 - t0)) -le 1 ] && [ -z "$out" ] && pass "returns at once while the binary runs" || fail "returns at once while the binary runs ($((t1 - t0)) s, out=$out)"

# 11. a failing binary is silent too
fresh
run prompt "$(prompt "x")" FAKE_EXIT=1 FAKE_STDERR="cheapshot: boom"
await_calls 1
[ "$code" = 0 ] && [ -z "$out" ] && pass "failing binary: exit 0, no output" || fail "failing binary: exit 0, no output (code=$code out=$out)"

# 11b. a failing warm-up removes the stamp, so the next prompt tries again
fresh
run prompt "$(prompt "x")" FAKE_EXIT=1
await_calls 1
i=0; while [ -e "$stamp" ] && [ "$i" -lt 50 ]; do sleep 0.1; i=$((i + 1)); done
[ ! -e "$stamp" ] && pass "failing binary: stamp removed" || fail "failing binary: stamp removed"
run prompt "$(prompt "again")"
await_calls 2
[ "$(calls)" = 2 ] && pass "failing binary: next prompt warms again" || fail "failing binary: next prompt warms again ($(calls) calls)"

# 11c. a stamp with a leading zero (08 is bad octal to $(( ))) is stale and silent
fresh
mkdir -m 700 "$(dirname "$stamp")" && echo "08" > "$stamp"
run prompt "$(prompt "x")"
await_calls 1
[ "$code" = 0 ] && [ -z "$out" ] && [ "$(calls)" = 1 ] && pass "throttle: a 0-led stamp is stale, no output" || fail "throttle: a 0-led stamp is stale, no output (code=$code calls=$(calls) out=$out)"

# 12. CHEAPSHOT_NO_WARM=1 turns it off
fresh
run prompt "$(prompt "x")" CHEAPSHOT_NO_WARM=1
settle
[ "$(calls)" = 0 ] && [ -z "$out" ] && pass "CHEAPSHOT_NO_WARM=1: off" || fail "CHEAPSHOT_NO_WARM=1: off ($(calls) calls)"

# 12b. CHEAPSHOT_PASSTHROUGH=1 turns it off too (the Read hook steps aside, so nothing would use it)
fresh
run prompt "$(prompt "x")" CHEAPSHOT_PASSTHROUGH=1
settle
[ "$(calls)" = 0 ] && [ -z "$out" ] && pass "CHEAPSHOT_PASSTHROUGH=1: off" || fail "CHEAPSHOT_PASSTHROUGH=1: off ($(calls) calls)"

# 12c. a stamp that cannot be written (it is a folder) skips the warm-up and stays silent
fresh
mkdir -p -m 700 "$stamp"
run prompt "$(prompt "x")"
settle
[ "$code" = 0 ] && [ -z "$out" ] && [ "$(calls)" = 0 ] && pass "unwritable stamp: exit 0, no output, no run" || fail "unwritable stamp: exit 0, no output, no run (code=$code calls=$(calls) out=$out)"

# 13. no cheapshot on PATH: exit 0, no output, no stamp
fresh
out=$(prompt "x" | PATH="/usr/bin:/bin" ${HOOK_SH:-sh} "$hook" prompt 2>&1); code=$?
[ "$code" = 0 ] && [ -z "$out" ] && [ ! -e "$stamp" ] && pass "no binary: exit 0, no output, no stamp" || fail "no binary: exit 0, no output, no stamp (code=$code out=$out)"

# 14. a stamp folder that is a symlink is never written through
fresh
mkdir "$T/elsewhere"
ln -s "$T/elsewhere" "$(dirname "$stamp")"
run prompt "$(prompt "x")"
settle
[ "$(calls)" = 0 ] && [ ! -e "$T/elsewhere/warm.stamp" ] && pass "symlinked stamp folder: off, nothing written" || fail "symlinked stamp folder: off, nothing written ($(calls) calls)"

# 15. hooks.json wires both events to this script, with a numeric timeout
hj="$here/../hooks/hooks.json"
for ev in SessionStart:session UserPromptSubmit:prompt; do
  name=${ev%%:*}; arg=${ev#*:}
  c=$(jq -r --arg e "$name" '.hooks[$e][0].hooks[0].command // empty' "$hj")
  t=$(jq -r --arg e "$name" '.hooks[$e][0].hooks[0].timeout | type' "$hj")
  case "$c" in
    *'${CLAUDE_PLUGIN_ROOT}'*"/hooks/cheapshot-warm.sh $arg") [ "$t" = number ] && pass "hooks.json: $name runs cheapshot-warm.sh $arg" || fail "hooks.json: $name timeout is $t" ;;
    *) fail "hooks.json: $name runs cheapshot-warm.sh $arg, got: $c" ;;
  esac
done
[ -x "$hook" ] && pass "warm-up hook is executable" || fail "warm-up hook is executable"

echo "$fails failure(s)"
[ "$fails" = 0 ]
