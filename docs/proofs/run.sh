#!/bin/sh
# POSIX sh. Checks every proof in this folder. Needs `lean` (4.37), `python3` with z3-solver (5.5) and
# `tlc` (TLA+ tools) on PATH. Takes about a minute. Not part of CI, whose runners do not have the tools.
set -u
cd "$(dirname "$0")" || exit 1
T=$(mktemp -d "${TMPDIR:-/tmp}/cheapshot-proofs.XXXXXX") || exit 1; trap 'rm -rf "${T:?}"' EXIT
for t in lean python3 tlc; do command -v "$t" >/dev/null || { echo "missing: $t"; exit 2; }; done

# gate <name> <request ids> <one at a time?> <invariants>: one TLC run on VisionGate.tla
gate() {
  mkdir "$T/$1"; cp VisionGate.tla "$T/$1/"
  printf 'SPECIFICATION Spec\nCONSTANTS Req = {%s} WedgeRun = 2 StuckCap = 4 Serial = %s\nINVARIANTS %s\nCHECK_DEADLOCK FALSE\n' \
    "$2" "$3" "$4" >"$T/$1/VisionGate.cfg"
  ( cd "$T/$1" && tlc -workers 2 VisionGate.tla >"$T/$1.out" 2>&1 )
}
ALL="NeverNegative StuckIsExact RunOutIsExact RefusalHasOneOut NoValueAfterDeadline"
lean Cheapshot.lean >"$T/lean1.out" 2>&1 & p1=$!
lean SortOrder.lean >"$T/lean2.out" 2>&1 & p2=$!
python3 MaskerGeometry.py >"$T/z3.out" 2>&1 & p3=$!
gate one-at-a-time "1, 2, 3, 4, 5, 6" TRUE "$ALL CapSerial" & p4=$!
gate together "1, 2, 3, 4, 5" FALSE "$ALL" & p5=$!
gate together-cap "1, 2, 3, 4, 5" FALSE CapSerial & p6=$!

bad=0
say() { if [ "$2" = 0 ]; then echo "ok    $1"; else echo "FAIL  $1"; bad=1; cat "$3"; fi; }
wait $p1; r=$?; /usr/bin/grep -q 'sorryAx' "$T/lean1.out" && r=1; say "Cheapshot.lean" $r "$T/lean1.out"
wait $p2; r=$?; /usr/bin/grep -q 'sorryAx' "$T/lean2.out" && r=1; say "SortOrder.lean" $r "$T/lean2.out"
wait $p3; cat "$T/z3.out"
# Exactly one of the Z3 claims is known to be false: the padded box with the half pixel of slack.
[ "$(/usr/bin/grep -c ': PROVED$' "$T/z3.out")" = 5 ] && [ "$(/usr/bin/grep -c ': COUNTEREXAMPLE$' "$T/z3.out")" = 1 ]
say "MaskerGeometry.py: 5 proved, 1 known counterexample" $? "$T/z3.out"
wait $p4; say "VisionGate.tla, 6 requests one at a time" $? "$T/one-at-a-time.out"
wait $p5; say "VisionGate.tla, 5 requests together" $? "$T/together.out"
wait $p6; /usr/bin/grep -q 'Invariant CapSerial is violated' "$T/together-cap.out"
say "VisionGate.tla, the cap with requests together: the known counterexample" $? "$T/together-cap.out"
exit "$bad"
