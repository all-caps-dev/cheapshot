#!/bin/sh
# The status line reads Claude Code's status JSON on stdin (ignored) and prints one line from the ledger.
set -u
here=$(cd "$(dirname "$0")" && pwd)
script="$here/../scripts/cheapshot-statusline.sh"
fake="$here/fake-bin"
fails=0
pass() { echo "ok  $1"; }
fail() { echo "FAIL $1"; fails=$((fails + 1)); }

out=$(printf '{"model":{"display_name":"Fable"}}' | PATH="$fake:$PATH" sh "$script" 2>/dev/null)
[ "$out" = "cheapshot: 41.2k saved" ] && pass "formats thousands with one decimal" || fail "formats thousands: got '$out'"

# CHE-271: a binary with the split shows saved_real (pixels really kept from the model), not saved,
# which also counts text added beside a pasted image. An older binary has no saved_real: saved then.
out=$(printf '{}' | PATH="$fake:$PATH" FAKE_SPLIT=1 sh "$script" 2>/dev/null)
[ "$out" = "cheapshot: 30.0k saved" ] && pass "shows saved_real when the binary prints it" || fail "shows saved_real: got '$out'"
# A CHE-94 binary from before CHE-271 prints saved_real but no percent_real: show saved, the same
# pair rule cheapshot_ledger uses, so the two surfaces agree.
out=$(printf '{}' | PATH="$fake:$PATH" FAKE_SPLIT=2 sh "$script" 2>/dev/null)
[ "$out" = "cheapshot: 41.2k saved" ] && pass "shows saved when percent_real is missing" || fail "saved without percent_real: got '$out'"

log=$(mktemp)
printf '{}' | PATH="$fake:$PATH" FAKE_LOG="$log" sh "$script" >/dev/null 2>&1
grep -q -- '--ledger --json --days 7' "$log" && pass "asks for a 7 day window" || fail "asks for a 7 day window: $(cat "$log")"
rm -f "$log"

nobin=$(mktemp -d); ln -s "$(command -v jq)" "$nobin/jq"
out=$(printf '{}' | PATH="$nobin:/usr/bin:/bin" sh "$script" 2>/dev/null); code=$?
[ "$code" = 0 ] && [ -z "$out" ] && pass "missing binary prints nothing" || fail "missing binary prints nothing (code=$code out='$out')"
rm -rf "$nobin"

out=$(printf '{}' | PATH="$fake:$PATH" FAKE_EXIT=1 sh "$script" 2>/dev/null); code=$?
[ "$code" = 0 ] && [ -z "$out" ] && pass "binary failure prints nothing" || fail "binary failure prints nothing"

# A stuck binary is stopped by the script's 2 s limit: nothing printed, on either stream, and no
# process left. The stand-in would run for 20 s.
slow=$(mktemp -d)
printf '#!/bin/sh\necho $$ > "%s/pid"\nexec sleep 20\n' "$slow" > "$slow/cheapshot"; chmod +x "$slow/cheapshot"
t0=$(date +%s)
out=$(printf '{}' | PATH="$slow:$PATH" sh "$script" 2>&1); code=$?
el=$(($(date +%s) - t0))
[ "$code" = 0 ] && [ -z "$out" ] && [ "$el" -lt 10 ] && pass "stuck binary prints nothing, in ${el}s" || fail "stuck binary (code=$code after ${el}s out='$out')"
pid=$(cat "$slow/pid" 2>/dev/null)
if [ -z "$pid" ]; then fail "stuck binary: it never ran"
elif kill -0 "$pid" 2>/dev/null; then fail "stuck binary: still running"; kill "$pid"
else pass "stuck binary: no process left"; fi
rm -rf "$slow"

# format helper: exact under 1000, k with one decimal to 999.9k, M above
for pair in "0:0" "999:999" "1000:1.0k" "41200:41.2k" "999949:999.9k" "1500000:1.5M"; do
  n=${pair%%:*}; want=${pair##*:}
  got=$(sh "$script" --format "$n" 2>/dev/null)
  [ "$got" = "$want" ] && pass "format $n" || fail "format $n: want $want got $got"
done

echo "$fails failure(s)"
[ "$fails" = 0 ]
