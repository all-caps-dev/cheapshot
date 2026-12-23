#!/bin/sh
# POSIX sh. Tests scripts/lib-parallel.sh: a failing or killed run fails the whole set, every log is
# printed in start order, and nothing is left behind.
set -u
cd "$(dirname "$0")/.." || exit 1
T=$(mktemp -d "${TMPDIR:-/tmp}/test-lib-parallel.XXXXXX"); trap 'rm -rf "${T:?}"' EXIT
fails=0
want() { if [ "$2" = "$3" ]; then echo "ok  $1"; else echo "FAIL $1: want [$3], got [$2]"; fails=1; fi; }
# $1 is a script body run after the library is sourced; prints its output, then its status.
run() { TMPDIR="$T" sh -ec ". scripts/lib-parallel.sh; $1" 2>&1; echo "status $?"; }

want "all pass, in start order" "$(run 'start one sh -c "sleep 1; echo a"; start two echo b; finish')" "== one
a
== two
b
status 0"
want "one failure fails the set, and the rest still report" "$(run 'start one sh -c "echo a; exit 3"; start two echo b; finish || exit 1; echo not reached')" "== one
a
FAIL: one ended with status 3
== two
b
status 1"
want "a bare finish fails under set -e" "$(run 'start one false; finish; echo not reached')" "== one
FAIL: one ended with status 1
status 1"
want "a run with no status file fails" "$(run 'start one true; wait; rm "$par_dir/1.rc"; finish')" "== one
FAIL: one ended with status none
status 1"
want "a run cut off before its log and status fails, and the rest still report" "$(run 'start one true; start two echo b; wait; rm "$par_dir/1.rc" "$par_dir/1.log"; finish')" "== one
FAIL: one ended with status none
== two
b
status 1"
# Run two ends only once its name is in the output (or after 20 s), so a slow machine cannot fail this.
want "a run that hangs is the last one named" "$(run 'start one echo a
start two sh -c "i=0; until [ -f \"\$TMPDIR/mid\" ] || [ \$i -ge 20 ]; do sleep 1; i=\$((i + 1)); done"; start three echo c
( i=0; until grep -q "^== two" "$TMPDIR/out" 2>/dev/null || [ $i -ge 30 ]; do sleep 1; i=$((i + 1)); done; cp "$TMPDIR/out" "$TMPDIR/mid" ) & snap=$!
finish >"$TMPDIR/out"; wait $snap; cat "$TMPDIR/mid"; rm "$TMPDIR/out" "$TMPDIR/mid"')" "== one
a
== two
status 0"
want "a killed run fails" "$(run 'start one sh -c "kill -9 \$\$"; finish || exit 1' | grep -c '^FAIL: one ended with status 137$')" 1
want "a label with no command is refused" "$(run 'start one; finish; echo not reached')" "start: want a label and a command, got: one
status 2"
want "no temp folder left" "$(find "$T" -mindepth 1 | wc -l | tr -d ' ')" 0
exit "$fails"
