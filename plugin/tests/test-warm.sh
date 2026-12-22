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
# BIN, when set, is the folder whose cheapshot the hook finds first (the stubs below); else the
# shared fake, which answers `warm` like a new binary (exit FAKE_EXIT, default 0).
run() {
  ev=$1; json=$2; shift 2
  out=$(printf '%s' "$json" | env PATH="${BIN:-$fake}:$PATH" "$@" ${HOOK_SH:-sh} "$hook" "$ev" 2>&1); code=$?
}
# The binary runs in the background: wait up to 5 s for the log to reach $1 lines.
calls() { wc -l < "$FAKE_LOG" | tr -d ' '; }
await_calls() {
  i=0
  while [ "$(calls)" -lt "$1" ] && [ "$i" -lt 50 ]; do sleep 0.1; i=$((i + 1)); done
}
# A case that expects no call still waits a moment, so a late background run would be seen.
settle() { sleep 0.5; }

# 1. a prompt with no image starts one warm-up: `cheapshot warm`, nothing else on a binary that
# knows it (#109 follow-up)
fresh
run prompt "$(prompt "fix the build")"
await_calls 1
[ "$code" = 0 ] && [ -z "$out" ] && pass "prompt: exit 0, no output" || fail "prompt: exit 0, no output (code=$code out=$out)"
settle
[ "$(cat "$FAKE_LOG")" = warm ] && pass "prompt: runs cheapshot warm, once" || fail "prompt: runs cheapshot warm, once, got: $(cat "$FAKE_LOG")"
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
await_calls 2
[ "$code" = 0 ] && [ -z "$out" ] && [ "$(calls)" = 2 ] && pass "session start: warms, no output" || fail "session start: warms, no output (code=$code calls=$(calls) out=$out)"
run prompt "$(prompt "first prompt")"
settle
[ "$(calls)" = 2 ] && pass "session start and prompt share the throttle" || fail "session start and prompt share the throttle ($(calls) calls)"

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

# 11b. a failing warm-up removes the stamp, so the next prompt tries again. The shared fake's exit 1
# reads as an older binary, so the failing warm-up is `warm` plus the fallback read (two calls);
# the next one succeeds at `warm` (one call).
fresh
run prompt "$(prompt "x")" FAKE_EXIT=1
await_calls 2
i=0; while [ -e "$stamp" ] && [ "$i" -lt 50 ]; do sleep 0.1; i=$((i + 1)); done
[ ! -e "$stamp" ] && pass "failing binary: stamp removed" || fail "failing binary: stamp removed"
run prompt "$(prompt "again")"
await_calls 3
[ "$(calls)" = 3 ] && [ "$(tail -n 1 "$FAKE_LOG")" = warm ] && pass "failing binary: next prompt warms again" || fail "failing binary: next prompt warms again ($(calls) calls)"

# 11c. a stamp with a leading zero (08 is bad octal to $(( ))) is stale and silent
fresh
mkdir -m 700 "$(dirname "$stamp")" && echo "08" > "$stamp"
run prompt "$(prompt "x")"
await_calls 1
[ "$code" = 0 ] && [ -z "$out" ] && [ "$(calls)" = 1 ] && pass "throttle: a 0-led stamp is stale, no output" || fail "throttle: a 0-led stamp is stale, no output (code=$code calls=$(calls) out=$out)"

# 12. CHEAPSHOT_NO_WARM=1 turns it off (and leaves the temp folder uncreated on prompt events)
fresh
run prompt "$(prompt "x")" CHEAPSHOT_NO_WARM=1
settle
[ "$(calls)" = 0 ] && [ -z "$out" ] && [ ! -e "$(dirname "$stamp")" ] && pass "CHEAPSHOT_NO_WARM=1: off" || fail "CHEAPSHOT_NO_WARM=1: off ($(calls) calls)"

# 12b. CHEAPSHOT_PASSTHROUGH=1 turns it off too (the Read hook steps aside, so nothing would use it)
fresh
run prompt "$(prompt "x")" CHEAPSHOT_PASSTHROUGH=1
settle
[ "$(calls)" = 0 ] && [ -z "$out" ] && [ ! -e "$(dirname "$stamp")" ] && pass "CHEAPSHOT_PASSTHROUGH=1: off" || fail "CHEAPSHOT_PASSTHROUGH=1: off ($(calls) calls)"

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

# 16 to 21: `cheapshot warm` and the fallback for an older binary (#109 follow-up), with two stubs.
# "new" knows `warm`: it refuses any argument after it (exit 2) and exits WARM_EXIT (3 is the
# binary's "warm-up failed"). "old" predates it: like the real older binary it reads `warm` as a
# file name, says "no such file" and exits 1, and runs any other read with exit FAKE_EXIT. Both log
# argv to FAKE_LOG and their working folder to FAKE_LOG.pwd, and sleep FAKE_SLEEP on `warm` (new)
# or on every call (old). "retry" (see below) fails the first `warm` and passes the later ones,
# for the CHE-364 retry cases 19b and 19c.
mkdir "$ROOT/new" "$ROOT/old" "$ROOT/retry"
cat > "$ROOT/new/cheapshot" <<'STUB'
#!/bin/sh
printf '%s\n' "$*" >> "$FAKE_LOG"; pwd -P >> "$FAKE_LOG.pwd"
case "${1:-}" in
  warm)
    [ "$#" = 1 ] || { echo "cheapshot: warm takes no arguments" >&2; exit 2; }
    [ -n "${FAKE_SLEEP:-}" ] && sleep "$FAKE_SLEEP"
    exit "${WARM_EXIT:-0}" ;;
esac
exit "${FAKE_EXIT:-0}"
STUB
cat > "$ROOT/old/cheapshot" <<'STUB'
#!/bin/sh
printf '%s\n' "$*" >> "$FAKE_LOG"; pwd -P >> "$FAKE_LOG.pwd"
[ -n "${FAKE_SLEEP:-}" ] && sleep "$FAKE_SLEEP"
for a; do
  case "$a" in -*) ;; *) [ -e "$a" ] || { echo "cheapshot: no such file $a" >&2; exit 1; } ;; esac
done
exit "${FAKE_EXIT:-0}"
STUB
# "retry" is the fail-then-pass stub for the CHE-364 retry: `warm` exits WARM_EXIT (default 3) on
# the first call and 0 on every later one. The call number lives in a counter file under $T
# (FAKE_LOG plus .n), which fresh() recreates per case, so no state leaks between cases. With
# FAKE_SKEW set, the first `warm` moves the fake clock forward that many seconds (FAKE_LOG plus
# .skew) instead of sleeping, so case 19c can model a slow try without a real 20 s wait.
cat > "$ROOT/retry/cheapshot" <<'STUB'
#!/bin/sh
printf '%s\n' "$*" >> "$FAKE_LOG"; pwd -P >> "$FAKE_LOG.pwd"
n=0; [ -f "$FAKE_LOG.n" ] && n=$(cat "$FAKE_LOG.n")
n=$((n + 1)); printf '%s\n' "$n" > "$FAKE_LOG.n"
case "${1:-}" in
  warm)
    [ "$#" = 1 ] || exit 2
    [ -n "${FAKE_SLEEP:-}" ] && sleep "$FAKE_SLEEP"
    [ "$n" = 1 ] && [ -n "${FAKE_SKEW:-}" ] && printf '%s\n' "$FAKE_SKEW" > "$FAKE_LOG.skew"
    [ "$n" = 1 ] && exit "${WARM_EXIT:-3}"
    exit 0 ;;
esac
exit 0
STUB
# The retry folder's date: `date +%s` is the real clock plus the seconds in FAKE_LOG.skew (none
# until the stub writes it); anything else goes to the real date. The hook finds it first on PATH.
realdate=$(command -v date)
cat > "$ROOT/retry/date" <<STUB
#!/bin/sh
[ "\$*" = +%s ] || exec "$realdate" "\$@"
s=0; [ -f "\$FAKE_LOG.skew" ] && s=\$(cat "\$FAKE_LOG.skew")
echo \$(( \$("$realdate" +%s) + s ))
STUB
chmod +x "$ROOT/new/cheapshot" "$ROOT/old/cheapshot" "$ROOT/retry/cheapshot" "$ROOT/retry/date"

# 16. a binary that knows `warm`: one call, no arguments, run from the private stamp folder
fresh
BIN="$ROOT/new" run prompt "$(prompt "x")"
await_calls 1; settle
[ "$(cat "$FAKE_LOG")" = warm ] && pass "new binary: one call, cheapshot warm" || fail "new binary: one call, cheapshot warm, got: $(cat "$FAKE_LOG")"
[ "$(cat "$FAKE_LOG.pwd")" = "$(cd "$(dirname "$stamp")" && pwd -P)" ] && pass "new binary: runs in the private stamp folder" || fail "new binary: runs in $(cat "$FAKE_LOG.pwd")"
[ -s "$stamp" ] && pass "new binary: stamp kept" || fail "new binary: stamp kept"

# 17. an older binary: `warm` fails with its "no such file" exit 1, then today's read of the PNG
fresh
BIN="$ROOT/old" run prompt "$(prompt "x")"
await_calls 2; settle
l1=$(sed -n 1p "$FAKE_LOG"); l2=$(sed -n 2p "$FAKE_LOG")
[ "$l1" = warm ] && pass "old binary: tries cheapshot warm first" || fail "old binary: first call: $l1"
case "$l2" in "--json --no-ledger "*/hooks/warm-up.png) pass "old binary: falls back to --json --no-ledger warm-up.png" ;; *) fail "old binary: fallback call: $l2" ;; esac
[ "$(calls)" = 2 ] && [ -s "$stamp" ] && [ -z "$out" ] && pass "old binary: two calls, stamp kept, silent" || fail "old binary: $(calls) calls, out=$out"

# 18. an older binary whose fallback read fails: the stamp is removed
fresh
BIN="$ROOT/old" run prompt "$(prompt "x")" FAKE_EXIT=1
await_calls 2
i=0; while [ -e "$stamp" ] && [ "$i" -lt 50 ]; do sleep 0.1; i=$((i + 1)); done
[ ! -e "$stamp" ] && pass "old binary, failed fallback: stamp removed" || fail "old binary, failed fallback: stamp removed"

# 19. `warm` itself fails (exit 3) on both tries: retried once after 2 s, stamp removed, and no
# fallback read after exit 3. Two calls, both `warm`.
fresh
BIN="$ROOT/new" run prompt "$(prompt "x")" WARM_EXIT=3
await_calls 2
i=0; while [ -e "$stamp" ] && [ "$i" -lt 50 ]; do sleep 0.1; i=$((i + 1)); done
settle
[ ! -e "$stamp" ] && pass "warm exit 3 both tries: stamp removed" || fail "warm exit 3 both tries: stamp removed"
[ "$(calls)" = 2 ] && [ "$(sort "$FAKE_LOG" | uniq | tr '\n' ' ')" = "warm " ] \
  && pass "warm exit 3: retried once, no fallback read" || fail "warm exit 3: retried once, no fallback read ($(calls) calls: $(cat "$FAKE_LOG"))"

# 19b. warm exit 3 then 0: retried. The first `warm` exits 3 fast, the hook sleeps 2 s and tries
# once more, the second try passes, so the stamp is kept. Two calls, both `warm`, no fallback read.
# The stamp is checked only once the run has ended (warm.pid gone), and the run must take the
# 2 s pause, so a retry with no pause fails here.
fresh
pidf="$(dirname "$stamp")/warm.pid"
t0=$(date +%s)
BIN="$ROOT/retry" run prompt "$(prompt "x")"
await_calls 2
i=0; while [ -e "$pidf" ] && [ "$i" -lt 100 ]; do sleep 0.1; i=$((i + 1)); done
el=$(( $(date +%s) - t0 ))
[ "$(calls)" = 2 ] && [ "$(sed -n 1p "$FAKE_LOG")" = warm ] && [ "$(sed -n 2p "$FAKE_LOG")" = warm ] \
  && pass "warm exit 3 then 0: retried" || fail "warm exit 3 then 0: retried ($(calls) calls: $(cat "$FAKE_LOG"))"
[ "$el" -ge 2 ] && pass "warm exit 3 then 0: paused 2 s before the retry" || fail "warm exit 3 then 0: paused 2 s before the retry (run took ${el} s)"
[ ! -e "$pidf" ] && [ -s "$stamp" ] && pass "warm exit 3 then 0: stamp kept" || fail "warm exit 3 then 0: stamp kept"

# 19c. a try that exits 3 after 20 s or more is not retried: one call, stamp removed. The 2 s pause
# and a second 60 s try would push the run toward the 90 s warm_stale the Read hook waits on. The
# first try takes 25 s on the fake clock (FAKE_SKEW), not in real time.
fresh
pidf="$(dirname "$stamp")/warm.pid"
BIN="$ROOT/retry" run prompt "$(prompt "x")" WARM_EXIT=3 FAKE_SKEW=25
await_calls 1
# warm.pid is written before the first call and removed when the run ends, so waiting on it also
# covers a wrong retry (the 2 s pause, then a second call).
i=0; while [ -e "$pidf" ] && [ "$i" -lt 100 ]; do sleep 0.1; i=$((i + 1)); done
[ "$(calls)" = 1 ] && pass "warm exit 3 after 20 s: not retried" || fail "warm exit 3 after 20 s: not retried ($(calls) calls: $(cat "$FAKE_LOG"))"
[ ! -e "$stamp" ] && pass "warm exit 3 after 20 s: stamp removed" || fail "warm exit 3 after 20 s: stamp removed"

# 19d. a later run's stamp is not removed: both tries exit 3, but during the 2 s pause a later
# prompt's warm-up (simulated) rewrites the stamp, so the failed run leaves that stamp alone.
fresh
pidf="$(dirname "$stamp")/warm.pid"
BIN="$ROOT/new" run prompt "$(prompt "x")" WARM_EXIT=3
await_calls 1
later=$(( $(cat "$stamp") + 1 ))
echo "$later" > "$stamp"
i=0; while [ -e "$pidf" ] && [ "$i" -lt 100 ]; do sleep 0.1; i=$((i + 1)); done
[ "$(calls)" = 2 ] && [ ! -e "$pidf" ] && [ "$(cat "$stamp" 2>/dev/null)" = "$later" ] \
  && pass "warm exit 3 both tries: a later run's stamp is kept" || fail "warm exit 3 both tries: a later run's stamp is kept ($(calls) calls, stamp $(cat "$stamp" 2>/dev/null))"

# 20. the pid file: "<pid> <start epoch>" of a live process while the warm-up runs, gone after
fresh
pidf="$(dirname "$stamp")/warm.pid"
BIN="$ROOT/new" run prompt "$(prompt "x")" FAKE_SLEEP=2
# The background run writes the file itself, a moment after the hook returns.
i=0; while [ ! -s "$pidf" ] && [ "$i" -lt 20 ]; do sleep 0.05; i=$((i + 1)); done
now=$(date +%s)
pl=$(cat "$pidf" 2>/dev/null)
pp=${pl%% *}; pa=${pl#* }
case "$pp:$pa" in
  *[!0-9:]*|:*|*:) fail "pid file: \"<pid> <epoch>\", got: $pl" ;;
  *) kill -0 "$pp" 2>/dev/null && [ $((now - pa)) -le 1 ] && [ "$pa" = "$(cat "$stamp")" ] \
       && pass "pid file: a live pid and the start epoch while it runs" || fail "pid file: pid $pp dead or epoch $pa off (now $now)" ;;
esac
m=$(stat -c %a "$(dirname "$pidf")" 2>/dev/null || stat -f %Lp "$(dirname "$pidf")")
[ "$m" = 700 ] && pass "pid file: in the 0700 stamp folder" || fail "pid file: folder mode $m"
i=0; while [ -e "$pidf" ] && [ "$i" -lt 60 ]; do sleep 0.1; i=$((i + 1)); done
[ ! -e "$pidf" ] && pass "pid file: removed when the warm-up ends" || fail "pid file: still there after the run"
# The run removes the file a moment before it exits (cheapshot-warm.sh: rm of warm.pid, then the
# subshell ends), so a slow runner can still find the process here after the file is gone (CHE-857:
# PR 324 failed this once). Wait for the process the same bounded way, instead of checking once.
i=0; while [ -n "$pp" ] && kill -0 "$pp" 2>/dev/null && [ "$i" -lt 60 ]; do sleep 0.1; i=$((i + 1)); done
[ -n "$pp" ] && kill -0 "$pp" 2>/dev/null && fail "pid file: warm-up still running" || pass "pid file: the warm-up process has ended"

# 21. a pid file a later warm-up took over is not removed by the earlier one
fresh
pidf="$(dirname "$stamp")/warm.pid"
BIN="$ROOT/new" run prompt "$(prompt "x")" FAKE_SLEEP=1
i=0; while [ ! -s "$pidf" ] && [ "$i" -lt 20 ]; do sleep 0.05; i=$((i + 1)); done
printf '1 %s\n' "$(date +%s)" > "$pidf"
sleep 2
[ "$(cut -d' ' -f1 "$pidf" 2>/dev/null)" = 1 ] && pass "pid file: another run's entry is left alone" || fail "pid file: another run's entry was removed or changed"

# 22. CHEAPSHOT_READ_BUDGET (CHE-287 follow-up) is CLI-only: neither `warm` nor the older-binary
# fallback read sees it. The shared fake (BIN set, since case 21 left BIN on its stub) exits 1, so
# the run takes the fallback (two calls).
fresh
export FAKE_ENV_LOG="$T/env.log"; : > "$FAKE_ENV_LOG"
BIN="$fake" run prompt "$(prompt "x")" FAKE_EXIT=1 CHEAPSHOT_READ_BUDGET=100
await_calls 2; settle
if [ "$(wc -l < "$FAKE_ENV_LOG" | tr -d ' ')" = 2 ] && ! grep -qv '^unset$' "$FAKE_ENV_LOG"; then pass "warm and fallback run with CHEAPSHOT_READ_BUDGET unset"
else fail "warm and fallback run with CHEAPSHOT_READ_BUDGET unset: $(cat "$FAKE_ENV_LOG")"; fi
unset FAKE_ENV_LOG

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

# 23. the #pixels marker probe is bounded (pre-push review): a `--help` slower than help_wait is
# killed, so SessionStart ends inside its 10 s timeout with no marker, and the warm-up still runs.
mkdir -p "$ROOT/slowhelp"
cat > "$ROOT/slowhelp/cheapshot" <<'STUB'
#!/bin/sh
printf '%s\n' "$*" >> "$FAKE_LOG"
case "${1:-}" in
  --help) sleep "${HELP_SLEEP:-8}"; echo 'cheapshot prompt-pixels [--cwd <dir>]'; echo 'cheapshot mask --redeem <path> [--sha256] [--sealed]'; exit 0 ;;
esac
exit 0
STUB
chmod +x "$ROOT/slowhelp/cheapshot"
marker() { printf '%s' "$T/cheapshot-$(id -u)/pixels.s1"; }
fresh
t0=$(date +%s); BIN="$ROOT/slowhelp" run session "$(session)"; el=$(($(date +%s) - t0))
await_calls 2
[ "$code" = 0 ] && [ -z "$out" ] && [ "$el" -le 6 ] && pass "slow --help: hook ends in ${el}s, inside the 10 s SessionStart timeout" || fail "slow --help: took ${el}s (code=$code out=$out)"
[ ! -e "$(marker)" ] && pass "slow --help: no #pixels marker" || fail "slow --help: wrote a marker"
grep -qx warm "$FAKE_LOG" && pass "slow --help: the warm-up still runs" || fail "slow --help: no warm-up ($(cat "$FAKE_LOG"))"
[ -z "$(find "$(dirname "$(marker)")" -name 'help.*' 2>/dev/null)" ] && pass "slow --help: no probe file left" || fail "slow --help: probe file left"
# A --help that answers inside the bound still writes the marker.
fresh
BIN="$ROOT/slowhelp" run session "$(session)" HELP_SLEEP=1
[ -f "$(marker)" ] && pass "--help in 1 s: marker written" || fail "--help in 1 s: no marker"
# A sleep that refuses fractions must not collapse the probe budget to nothing.
mkdir -p "$ROOT/wholesleep"
printf '#!/bin/sh\ncase "$1" in *.*) exit 1 ;; esac\nexec /bin/sleep "$@"\n' > "$ROOT/wholesleep/sleep"
chmod +x "$ROOT/wholesleep/sleep"
cp "$ROOT/slowhelp/cheapshot" "$ROOT/wholesleep/cheapshot"
fresh
BIN="$ROOT/wholesleep" run session "$(session)" HELP_SLEEP=1
[ -f "$(marker)" ] && pass "whole-second sleep: marker written" || fail "whole-second sleep: no marker"
# CHE-916: a binary whose --help shows prompt-pixels but not the --sha256 redeem gets no marker,
# so #pixels stays off rather than masking and then having every view refused.
fresh
BIN="$fake" run session "$(session)" FAKE_NO_SHA256=1
settle
[ ! -e "$(marker)" ] && pass "CHE-916: a binary without --sha256 gets no #pixels marker" || fail "CHE-916: marker written for a binary without --sha256"
fresh
BIN="$fake" run session "$(session)" FAKE_NO_SEALED=1
settle
[ ! -e "$(marker)" ] && pass "a binary without --sealed gets no #pixels marker" || fail "marker written for a binary without --sealed"
# Both switches keep the marker on purpose (it names the #pixels handler, D1) and start no warm-up.
for sw in CHEAPSHOT_PASSTHROUGH=1 CHEAPSHOT_NO_WARM=1; do
  fresh
  # BIN set before a function call stays set in some shells, so name the shared fake.
  BIN="$fake" run session "$(session)" "$sw"
  settle
  [ -f "$(marker)" ] && pass "$sw: session start keeps the #pixels marker" || fail "$sw: no marker"
  grep -qx warm "$FAKE_LOG" && fail "$sw: warmed anyway" || pass "$sw: no warm-up"
done

echo "$fails failure(s)"
[ "$fails" = 0 ]
